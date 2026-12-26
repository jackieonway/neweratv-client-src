import 'dart:convert';

/// 仅过滤有限、无加密的独立媒体清单。复用站点的保守规则：
/// 同一个短分段必须重复出现，且清单内存在更长的不同正片段。
/// 无法证明支持的结构一律不改写；调用方继续使用原媒体 URL。
class VodAdManifest {
  static String? filter(String input, Uri source) {
    if (input.length > 512 * 1024 ||
        !source.hasAuthority ||
        source.userInfo.isNotEmpty ||
        !const {'https', 'http'}.contains(source.scheme)) {
      return null;
    }
    final lines = const LineSplitter()
        .convert(input)
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .toList();
    if (lines.length < 6 ||
        lines.first != '#EXTM3U' ||
        lines.last != '#EXT-X-ENDLIST') {
      return null;
    }

    final headers = <String>['#EXTM3U'];
    final groups = <_Group>[_Group()];
    String? extinf;
    double? seconds;
    var contentStarted = false;
    final headerPattern = RegExp(
      r'^#EXT-X-(VERSION|TARGETDURATION|MEDIA-SEQUENCE):[0-9]+$',
    );
    for (final line in lines.getRange(1, lines.length - 1)) {
      if (line == '#EXT-X-DISCONTINUITY') {
        if (extinf != null || groups.last.segments.isEmpty) return null;
        groups.add(_Group());
      } else if (line.startsWith('#EXTINF:')) {
        if (extinf != null) return null;
        seconds = double.tryParse(line.substring(8).split(',').first);
        if (seconds == null || !seconds.isFinite || seconds <= 0) return null;
        extinf = line;
        contentStarted = true;
      } else if (headerPattern.hasMatch(line) ||
          line == '#EXT-X-PLAYLIST-TYPE:VOD' ||
          line == '#EXT-X-INDEPENDENT-SEGMENTS') {
        if (contentStarted) return null;
        headers.add(line);
      } else if (line.startsWith('#')) {
        // 包含密钥、字节范围、初始化片段、子清单或未知指令时保留原样。
        return null;
      } else {
        if (extinf == null || seconds == null) return null;
        final relative = Uri.tryParse(line);
        if (relative == null) return null;
        final uri = source.resolveUri(relative);
        if (uri.scheme != source.scheme ||
            !uri.hasAuthority ||
            uri.host.isEmpty ||
            uri.origin != source.origin ||
            uri.userInfo.isNotEmpty ||
            uri.hasFragment) {
          return null;
        }
        groups.last.segments.add((extinf, uri));
        groups.last.duration += seconds;
        extinf = null;
        seconds = null;
      }
    }
    if (extinf != null || groups.any((g) => g.segments.isEmpty)) return null;
    final repeats = <String, int>{};
    for (final group in groups) {
      repeats.update(group.fingerprint, (n) => n + 1, ifAbsent: () => 1);
    }
    final longest = groups
        .map((group) => group.duration)
        .reduce((a, b) => a > b ? a : b);
    final retained = groups
        .where(
          (group) =>
              group.duration > 60 ||
              group.duration * 2 >= longest ||
              (repeats[group.fingerprint] ?? 0) < 2,
        )
        .toList();
    if (retained.isEmpty || retained.length == groups.length) return null;
    return [
      ...headers,
      for (var i = 0; i < retained.length; i++) ...[
        if (i > 0) '#EXT-X-DISCONTINUITY',
        for (final (tag, uri) in retained[i].segments) ...[tag, uri.toString()],
      ],
      '#EXT-X-ENDLIST',
      '',
    ].join('\n');
  }
}

class _Group {
  final segments = <(String, Uri)>[];
  double duration = 0;
  String get fingerprint => jsonEncode([
    for (final (tag, uri) in segments) [tag, uri.toString()],
  ]);
}

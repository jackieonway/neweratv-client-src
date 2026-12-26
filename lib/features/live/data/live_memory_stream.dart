part of 'live_hls_session.dart';

/// Windows 的 libmpv 回调只接收经过验证的 MPEG-TS，清单、地址和凭据
/// 始终由当前站点会话持有。鉴权失败、切台、格式不支持时停止供给。
extension LiveMemoryStream on LiveHlsSession {
  Uri _resource(Uri parent, String value, String kind) {
    final uri = parent.resolve(value);
    if (uri.userInfo.isNotEmpty ||
        uri.origin != site.origin ||
        uri.path != '/api/proxy/$kind' ||
        uri.fragment.isNotEmpty) {
      throw const FormatException('直播资源不属于本站代理');
    }
    return uri.removeFragment();
  }

  Future<List<int>> _readBytes(Uri uri, {required bool segment}) async {
    final cached = segment ? await _prefetch.consume(uri) : null;
    final response = cached ?? await _fetch(uri, null);
    if (_cancel.isCancelled) throw const FormatException('已切换频道');
    if (response.statusCode == 401 || response.statusCode == 403) {
      authorizationRejected = true;
      _prefetch.close();
      throw const FormatException('登录已失效，请重新登录');
    }
    if (response.statusCode != 200 ||
        response.bodyBytes.isEmpty ||
        response.bodyBytes.length > (segment ? 4 << 20 : 1 << 20)) {
      throw const FormatException('直播资源读取失败');
    }
    return response.bodyBytes;
  }

  Stream<List<int>> transportStream(Uri playlist) async* {
    try {
      var current = _resource(site, playlist.toString(), 'm3u8');
      int? next;
      var depth = 0;
      while (!_cancel.isCancelled) {
        final text = utf8.decode(await _readBytes(current, segment: false));
        final lines = const LineSplitter()
            .convert(text)
            .map((s) => s.trim())
            .where((s) => s.isNotEmpty)
            .toList();
        if (lines.isEmpty || lines.first != '#EXTM3U') {
          throw const FormatException('无效直播清单');
        }
        if (lines.any((s) => s.startsWith('#EXT-X-STREAM-INF:'))) {
          if (++depth > 2 || next != null || text.contains('#EXT-X-MEDIA:')) {
            throw const FormatException('暂不支持此多轨直播清单');
          }
          // 先选低码率线路，避免同时下载多个清晰度的分片。
          Uri? selected;
          int? rate;
          for (var i = 0; i + 1 < lines.length; i++) {
            if (!lines[i].startsWith('#EXT-X-STREAM-INF:') ||
                lines[i + 1].startsWith('#')) {
              continue;
            }
            final target = _resource(current, lines[i + 1], 'm3u8');
            final bandwidth = int.tryParse(
              RegExp(r'[:,]BANDWIDTH=(\d+)').firstMatch(lines[i])?[1] ?? '',
            );
            if (bandwidth != null &&
                bandwidth > 0 &&
                (rate == null || bandwidth < rate)) {
              selected = target;
              rate = bandwidth;
            }
          }
          if (selected == null) throw const FormatException('没有可用直播线路');
          current = selected;
          continue;
        }
        if (RegExp(r'#EXT-X-(KEY|MAP|BYTERANGE|PART|SKIP|SESSION-KEY|GAP)[:\s]')
            .hasMatch(text)) {
          throw const FormatException('此线路暂不支持内存播放，请切换频道');
        }
        final seq = int.tryParse(
          RegExp(r'#EXT-X-MEDIA-SEQUENCE:\s*(\d+)').firstMatch(text)?[1] ?? '',
        );
        final segments = <Uri>[];
        for (var i = 0; i < lines.length; i++) {
          if (lines[i].startsWith('#')) continue;
          if (i == 0 || !lines[i - 1].startsWith('#EXTINF:')) {
            throw const FormatException('分片清单格式不支持');
          }
          segments.add(_resource(current, lines[i], 'segment'));
        }
        if (seq == null || segments.isEmpty) {
          throw const FormatException('直播清单缺少分片序号');
        }
        final now = DateTime.now();
        final previous = _blocked[current];
        if (previous != null && !previous.observe(text, now)) {
          throw const FormatException('此线路暂时没有新画面');
        }
        _blocked.remove(current);
        final window = _windows.putIfAbsent(current, LiveWindow.new)
          ..observe(text, now);
        if (window.frozen) throw const FormatException('此线路已停止更新');
        _prefetch.update(current, segments, sequence: seq);
        final start = next == null
            ? max(0, segments.length - 3)
            : max(0, next - seq);
        for (var i = start; i < segments.length; i++) {
          final bytes = await _readBytes(segments[i], segment: true);
          if (bytes.length % 188 != 0) throw const FormatException('不支持的直播分片');
          for (var offset = 0; offset < bytes.length; offset += 188) {
            if (bytes[offset] != 0x47) throw const FormatException('无效直播分片');
          }
          next = seq + i + 1;
          yield bytes;
          if (_cancel.isCancelled) return;
        }
        if (text.contains('#EXT-X-ENDLIST')) return;
        if (start >= segments.length) {
          await Future<void>.delayed(const Duration(seconds: 1));
        }
      }
    } on Object catch (e) {
      if (_cancel.isCancelled) return;
      failure =
          e is FormatException && e.source == null && !e.message.contains('://')
          ? e.message
          : '直播资源读取失败';
      throw StateError(failure!);
    }
  }
}

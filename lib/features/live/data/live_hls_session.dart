import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import '../../../core/network/api_transport.dart';
import '../../../core/network/api_failure.dart';
import 'live_playback_trace.dart';
import 'live_segment_prefetch.dart';

part 'live_memory_stream.dart';

/// 只在选中站点 HLS 后启动。播放器只能读取这一轮清单已登记的资源，
/// 不接收任意上游地址，也不把站点 Cookie 交给原生播放器或外部媒体。
class LiveHlsSession {
  LiveHlsSession(
    this.transport,
    this.site,
    this.cookie, {
    Map<Uri, LiveWindow> blocked = const {},
    this.onMediaTransfer,
  }) : _blocked = Map.of(blocked);
  final Map<Uri, LiveWindow> _blocked;
  Map<Uri, LiveWindow> get recoveryWindows => {..._blocked, ..._windows};
  final void Function(int bytes, Duration elapsed)? onMediaTransfer;
  final ApiTransport transport;
  final Uri site;
  final String? Function() cookie;
  final _routes = <String, Uri>{};
  final _paths = <Uri, String>{};
  final _random = Random.secure();
  final _cancel = CancelToken();
  late final LiveSegmentPrefetch _prefetch = LiveSegmentPrefetch(
    identity: cookie,
    fetch: (target) => _fetch(target, null, speculative: true),
  );
  HttpServer? _server;
  String? failure;
  bool authorizationRejected = false;
  final _windows = <Uri, LiveWindow>{};
  bool get frozen => _windows.values.any((window) => window.frozen);

  int _resourceKind(Uri target) => switch (target.path) {
    '/api/proxy/m3u8' => 0,
    '/api/proxy/segment' => 1,
    '/api/proxy/key' => 2,
    _ => -1,
  };

  // 对短暂网关故障只重试一次 GET，每次重取当前 Cookie，绝不重试鉴权拒绝。
  Future<ApiResponse> _fetch(
    Uri target,
    String? range, {
    bool speculative = false,
  }) async {
    // 站点凭据只发往本站代理入口，绝不随清单或跳转发往上游。
    if (target.userInfo.isNotEmpty ||
        target.origin != site.origin ||
        !const {'/api/proxy/m3u8', '/api/proxy/segment', '/api/proxy/key'}
            .contains(target.path)) {
      throw const FormatException('非本站代理资源');
    }
    for (var attempt = 0; ; attempt++) {
      final identity = cookie();
      if (_cancel.isCancelled ||
          authorizationRejected ||
          identity == null ||
          identity.isEmpty) {
        throw const ApiException(
          kind: ApiFailureKind.cancelled,
          message: '直播会话已结束',
        );
      }
      final segment = _resourceKind(target) == 1;
      final elapsed =
          segment && (LivePlaybackTrace.enabled || onMediaTransfer != null)
          ? (Stopwatch()..start())
          : null;
      try {
        final result = await transport.send(
          ApiRequest(
            method: 'GET',
            url: target,
            headers: {
              'Cookie': identity,
              'Range': ?range,
              if (target.path.endsWith('/m3u8')) 'Cache-Control': 'no-cache',
            },
          ),
          cancelToken: _cancel,
        );
        if (elapsed != null) {
          if (!_cancel.isCancelled &&
              (result.statusCode == 200 || result.statusCode == 206) &&
              result.bodyBytes.isNotEmpty &&
              elapsed.elapsedMicroseconds > 0) {
            onMediaTransfer?.call(result.bodyBytes.length, elapsed.elapsed);
          }
          LivePlaybackTrace.event(
            LiveTraceEvent.segmentLatency,
            value: elapsed.elapsedMilliseconds,
            detail: speculative ? 1 : 0,
          );
        }
        if (result.statusCode >= 400) {
          LivePlaybackTrace.event(
            LiveTraceEvent.sourceHttp,
            value: result.statusCode,
            detail: _resourceKind(target),
          );
        }
        if (speculative ||
            attempt > 0 ||
            !const {500, 502, 503, 504}.contains(result.statusCode)) {
          return result;
        }
      } on ApiException catch (error) {
        if (!_cancel.isCancelled) {
          LivePlaybackTrace.event(
            LiveTraceEvent.sourceFailure,
            value: error.kind.index,
            detail: _resourceKind(target),
          );
        }
        if (speculative ||
            error.kind != ApiFailureKind.network ||
            attempt > 0) {
          rethrow;
        }
      }
      LivePlaybackTrace.event(
        LiveTraceEvent.sourceRetry,
        value: _resourceKind(target),
      );
      await Future<void>.delayed(const Duration(milliseconds: 350));
    }
  }

  Future<Uri> open(Uri playlist) async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    if (_cancel.isCancelled) {
      await server.close(force: true);
      throw StateError('已切换频道');
    }
    _server = server;
    server.listen(_serve);
    return _register(playlist);
  }

  Uri _register(Uri target) {
    const paths = {'/api/proxy/m3u8', '/api/proxy/segment', '/api/proxy/key'};
    if (target.userInfo.isNotEmpty ||
        target.origin != site.origin ||
        !paths.contains(target.path)) {
      throw const FormatException('非本站代理资源');
    }
    if (_paths[target] case final existing?) {
      return Uri.http('127.0.0.1:${_server!.port}', existing);
    }
    final id = base64Url.encode(List.generate(18, (_) => _random.nextInt(256)));
    // 原生播放器按路径识别清单和分片容器，只保留白名单扩展名。
    final upstream = Uri.tryParse(target.queryParameters['url'] ?? '');
    final extension = upstream?.path.toLowerCase().split('.').last;
    const formats = {
      'ts',
      'm4s',
      'mp4',
      'aac',
      'vtt',
      'mp3',
      'webvtt',
      'm4a',
      'ac3',
    };
    final suffix = switch (target.path) {
      '/api/proxy/m3u8' => 'm3u8',
      '/api/proxy/key' => 'key',
      _ => formats.contains(extension) ? extension : 'ts',
    };
    final path = '/$id.$suffix';
    if (_routes.length >= 4096) {
      final expired = _routes.keys.firstWhere(
        (p) => !p.endsWith('.m3u8'),
        orElse: () => throw const FormatException('清单过大'),
      );
      _paths.remove(_routes.remove(expired));
    }
    _routes[path] = target;
    _paths[target] = path;
    return Uri.http('127.0.0.1:${_server!.port}', path);
  }

  String _rewrite(Uri base, String text) {
    if (!text.trimLeft().startsWith('#EXTM3U')) {
      throw const FormatException('无效清单');
    }
    if (text.contains('#EXTINF:') && !text.contains('#EXT-X-ENDLIST')) {
      // 重连不能把同一段过期直播当成新节目再次播放。
      final prior = _blocked[base];
      if (prior != null) {
        if (!prior.observe(text, DateTime.now())) {
          throw const _UnchangedPlaylist();
        }
        _blocked.remove(base);
      }
      final window = _windows.putIfAbsent(base, LiveWindow.new);
      window.observe(text, DateTime.now());
      if (LivePlaybackTrace.enabled) {
        final raw = RegExp(
          r'^#EXT-X-MEDIA-SEQUENCE:\s*(\d+)',
          multiLine: true,
        ).firstMatch(text)?[1];
        final sequence = raw == null ? null : int.tryParse(raw);
        if (sequence != null) {
          LivePlaybackTrace.event(
            LiveTraceEvent.manifestSequence,
            value: sequence,
          );
        }
      }
    }
    final lines = const LineSplitter().convert(text);
    final rawSequence = RegExp(
      r'^#EXT-X-MEDIA-SEQUENCE:\s*(\d+)',
      multiLine: true,
    ).firstMatch(text)?[1];
    final seq = rawSequence == null ? null : int.tryParse(rawSequence);
    final prefetchable =
        seq != null &&
        !text.contains('#EXT-X-ENDLIST') &&
        !text.contains('#EXT-X-BYTERANGE') &&
        !text.contains('#EXT-X-SKIP') &&
        !text.contains('#EXT-X-PART:');
    final segments = <Uri>[];
    var expectsSegment = false;
    String route(String value) => _register(base.resolve(value)).toString();
    final rewritten = lines
        .map((raw) {
          final line = raw.trim();
          if (line.isEmpty) return '';
          if (!line.startsWith('#')) {
            final resolved = base.resolve(line);
            if (prefetchable &&
                expectsSegment &&
                resolved.path == '/api/proxy/segment') {
              segments.add(resolved);
            }
            expectsSegment = false;
            return _register(resolved).toString();
          }
          if (line.startsWith('#EXTINF:')) expectsSegment = true;
          return line.replaceAllMapped(
            RegExp(r'URI="([^"]+)"'),
            (match) => 'URI="${route(match[1]!)}"',
          );
        })
        .join('\n');
    _prefetch.update(base, segments, sequence: seq);
    return rewritten;
  }

  Future<void> _serve(HttpRequest request) async {
    final out = request.response;
    final target = _routes[request.uri.path];
    try {
      if (request.method != 'GET' ||
          target == null ||
          request.uri.hasQuery ||
          request.headers.value('host') != '127.0.0.1:${_server?.port}') {
        out.statusCode = 404;
        return;
      }
      if (authorizationRejected) {
        out.statusCode = 502;
        return;
      }
      final range = request.headers.value('range');
      final cached = target.path == '/api/proxy/segment'
          ? await _prefetch.consume(target, range: range)
          : null;
      if (cached != null) LivePlaybackTrace.event(LiveTraceEvent.prefetchHit);
      final response = cached ?? await _fetch(target, range);
      if (_cancel.isCancelled) return;
      // 并发的成功响应不得冲掉该直播会话已确认的鉴权拒绝。
      if (authorizationRejected) {
        out.statusCode = 502;
        return;
      }
      final manifest = target.path.endsWith('/m3u8');
      if (response.statusCode != 200 && response.statusCode != 206) {
        final resource = manifest
            ? '清单'
            : target.path.endsWith('/key')
            ? '密钥'
            : '分片';
        authorizationRejected =
            response.statusCode == 401 || response.statusCode == 403;
        if (authorizationRejected) _prefetch.close();
        failure = authorizationRejected
            ? '登录已失效，请重新登录'
            : '直播$resource读取失败（HTTP ${response.statusCode}）';
        out.statusCode = 502;
        return;
      }
      failure = null;
      final bytes = manifest
          ? utf8.encode(_rewrite(target, utf8.decode(response.bodyBytes)))
          : response.bodyBytes;
      out.headers.set('Cache-Control', 'no-store');
      out.headers.set(
        'Content-Type',
        manifest
            ? 'application/vnd.apple.mpegurl'
            : response.headers['content-type'] ?? 'application/octet-stream',
      );
      if (!manifest && response.statusCode == 206) {
        out.statusCode = 206;
        if (response.headers['content-range'] case final range?) {
          out.headers.set('Content-Range', range);
        }
      }
      out.contentLength = bytes.length;
      out.add(bytes);
    } on _UnchangedPlaylist {
      LivePlaybackTrace.event(LiveTraceEvent.staleManifest);
      failure = '此线路仍未更新，请切换线路或稍后重试';
      out.statusCode = 503;
    } on Object {
      if (!_cancel.isCancelled) {
        LivePlaybackTrace.event(
          LiveTraceEvent.sourceFailure,
          value: -1,
          detail: target == null ? -1 : _resourceKind(target),
        );
        if (!authorizationRejected) {
          failure = '直播资源不可用，请切换频道或稍后重试';
        }
        out.statusCode = 502;
      }
    } finally {
      try {
        await out.close();
      } on IOException {
        /* 播放器已切台。 */
      }
    }
  }

  Future<void> close() async {
    _prefetch.close();
    _cancel.cancel();
    _routes.clear();
    _paths.clear();
    _windows.clear();
    await _server?.close(force: true);
    _server = null;
  }
}

class _UnchangedPlaylist implements Exception {
  const _UnchangedPlaylist();
}

/// 只比较媒体窗口，不把 HTTP 200、主清单或重复请求当作新分片。
class LiveWindow {
  String? _last;
  DateTime? _advanced;
  bool frozen = false;
  int? _sequence;
  bool observe(String manifest, DateTime now) {
    final lines = const LineSplitter().convert(manifest).map((s) => s.trim());
    final current = lines
        .where(
          (line) =>
              line.startsWith('#EXT-X-MEDIA-SEQUENCE:') ||
              (line.isNotEmpty && !line.startsWith('#')),
        )
        .join('\n');
    final sequence = int.tryParse(
      RegExp(
            r'^#EXT-X-MEDIA-SEQUENCE:\s*(\d+)',
            multiLine: true,
          ).firstMatch(manifest)?[1] ??
          '',
    );
    final previousSequence = _sequence;
    if (current != _last &&
        (previousSequence == null ||
            sequence == null ||
            sequence >= previousSequence)) {
      _last = current;
      _sequence = sequence;
      _advanced = now;
      frozen = false;
      return true;
    }
    final target =
        int.tryParse(
          RegExp(r'#EXT-X-TARGETDURATION:\s*(\d+)').firstMatch(manifest)?[1] ??
              '',
        ) ??
        8;
    frozen =
        now.difference(_advanced!) >= Duration(seconds: max(20, target * 3));
    return false;
  }
}

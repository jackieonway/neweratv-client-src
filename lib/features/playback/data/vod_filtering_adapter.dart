import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/widgets.dart';

import 'media_player_adapter.dart';
import 'vod_ad_manifest.dart';

/// 新播放器按账号偏好选择清单。只代理本机内存中的改写清单，
/// 原生解码器仍直接读取原站分片，不转交站点会话凭据。
class VodFilteringAdapter implements MediaPlayerAdapter {
  VodFilteringAdapter(this._inner, {required this.enabled});

  final MediaPlayerAdapter _inner;
  final bool Function() enabled;
  _VodManifestEndpoint? _endpoint;
  int _generation = 0;

  @override
  Future<Duration?> prepare(String url) async {
    final generation = ++_generation;
    final previous = _endpoint;
    _endpoint = null;
    await previous?.close();
    final source = Uri.tryParse(url);
    final candidate = enabled() && source != null
        ? await _VodManifestEndpoint.tryOpen(source)
        : null;
    if (generation != _generation) {
      await candidate?.close();
      throw const MediaFailureException(
        MediaFailure(kind: MediaFailureKind.network, message: '播放已取消'),
      );
    }
    _endpoint = candidate;
    try {
      return await _inner.prepare(candidate?.url.toString() ?? url);
    } on Object {
      if (identical(_endpoint, candidate)) {
        _endpoint = null;
        await candidate?.close();
      }
      rethrow;
    }
  }

  @override
  Widget? get surface => _inner.surface;
  @override
  Future<void> setVolume(double level) => _inner.setVolume(level);

  @override
  Future<void> play() => _inner.play();
  @override
  Future<void> pause() => _inner.pause();
  @override
  Future<void> setSpeed(double speed) => _inner.setSpeed(speed);
  @override
  Future<void> seekTo(Duration position) => _inner.seekTo(position);
  @override
  Duration position() => _inner.position();
  @override
  Stream<PlaybackTick> get ticks => _inner.ticks;
  @override
  Stream<MediaFailure> get failures => _inner.failures;
  @override
  Future<void> release() async {
    _generation++;
    final endpoint = _endpoint;
    _endpoint = null;
    try {
      await _inner.release();
    } finally {
      await endpoint?.close();
    }
  }
}

class _VodManifestEndpoint {
  _VodManifestEndpoint(this._server, this.url);
  final HttpServer _server;
  final Uri url;

  Future<void> close() async => _server.close(force: true);

  static Future<_VodManifestEndpoint?> tryOpen(Uri source) async {
    if (!source.path.toLowerCase().endsWith('.m3u8') ||
        source.userInfo.isNotEmpty ||
        source.host.isEmpty ||
        (source.scheme != 'https' &&
            !(source.scheme == 'http' && source.host == '127.0.0.1'))) {
      return null;
    }
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 3);
    try {
      final manifest = await (() async {
        final req = await client.getUrl(source);
        req.followRedirects = false;
        final response = await req.close();
        if (response.statusCode != HttpStatus.ok) return null;
        final data = <int>[];
        await for (final chunk in response) {
          if (data.length + chunk.length > 512 * 1024) return null;
          data.addAll(chunk);
        }
        return VodAdManifest.filter(utf8.decode(data), source);
      })().timeout(const Duration(seconds: 5));
      if (manifest == null) return null;
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final random = Random.secure();
      final token = List.generate(18, (_) => random.nextInt(256));
      final url = Uri.http(
        '127.0.0.1:${server.port}',
        '/${base64Url.encode(token)}.m3u8',
      );
      server.listen((request) async {
        final response = request.response;
        if (request.method != 'GET' ||
            request.uri.path != url.path ||
            request.uri.hasQuery ||
            request.headers.value(HttpHeaders.hostHeader) != url.authority) {
          response.statusCode = HttpStatus.notFound;
        } else {
          response.headers.contentType = ContentType(
            'application',
            'vnd.apple.mpegurl',
          );
          response.headers.set(HttpHeaders.cacheControlHeader, 'no-store');
          response.write(manifest);
        }
        await response.close();
      });
      return _VodManifestEndpoint(server, url);
    } on Object {
      return null;
    } finally {
      client.close(force: true);
    }
  }
}

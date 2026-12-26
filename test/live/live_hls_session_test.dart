import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:neweratv/core/network/api_transport.dart';
import 'package:neweratv/features/live/data/live_hls_session.dart';

import '../support/fake_transport.dart' show FakeTransport;
import '../support/session_fixtures.dart';

ApiResponse response(String value, {int status = 200}) => ApiResponse(
  statusCode: status,
  headers: const {},
  body: value,
  bodyBytes: utf8.encode(value),
);

void main() {
  test('连续三个目标时长清单未推进才判定停更，新分片解除', () {
    final window = LiveWindow();
    final now = DateTime.utc(2026);
    const body =
        '#EXTM3U\n#EXT-X-TARGETDURATION:10\n#EXT-X-MEDIA-SEQUENCE:17\n#EXTINF:10,\n17.ts';
    window.observe(body, now);
    window.observe(body, now.add(const Duration(seconds: 29)));
    expect(window.frozen, isFalse);
    window.observe(body, now.add(const Duration(seconds: 30)));
    expect(window.frozen, isTrue);
    window.observe(
      body.replaceAll('17', '18'),
      now.add(const Duration(seconds: 32)),
    );
    expect(window.frozen, isFalse);
  });
  test('早于停更阈值重连不重播旧窗口，回退序号不算推进', () async {
    var body =
        '#EXTM3U\n#EXT-X-TARGETDURATION:6\n#EXT-X-MEDIA-SEQUENCE:17\n#EXTINF:6,\n/api/proxy/segment?url=17.ts';
    final original = body;
    final window = LiveWindow()..observe(body, DateTime.now());
    expect(window.frozen, isFalse);
    final base = Uri.parse('https://qa.example');
    final target = base.resolve('/api/proxy/m3u8?url=master');
    final relay = LiveHlsSession(
      FakeTransport(handler: (req, _) async => response(body)),
      base,
      () => testSessionCookie,
      blocked: {target: window},
    );
    final client = HttpClient()..findProxy = (_) => 'DIRECT';
    addTearDown(() async {
      client.close(force: true);
      await relay.close();
    });
    final url = await relay.open(target);
    Future<int> read() async {
      final r = await (await client.getUrl(url)).close();
      await r.drain<void>();
      return r.statusCode;
    }

    expect(await read(), 503);
    body = original.replaceAll('17', '16');
    expect(await read(), 503);
    body = original.replaceAll('17', '18');
    expect(await read(), 200);
  });
  test('先到的鉴权拒绝不会被并发成功覆盖，也不继续读取', () async {
    final base = Uri.parse('https://qa.example');
    final pending = Completer<ApiResponse>();
    final started = Completer<void>();
    var calls = 0;
    final relay = LiveHlsSession(
      FakeTransport(
        handler: (_, _) async {
          if (++calls == 1) {
            started.complete();
            return pending.future;
          }
          return response('', status: 403);
        },
      ),
      base,
      () => testSessionCookie,
    );
    final client = HttpClient()..findProxy = (_) => 'DIRECT';
    addTearDown(() async {
      client.close(force: true);
      await relay.close();
    });
    final url = await relay.open(base.resolve('/api/proxy/m3u8?url=master'));
    Future<int> read() async {
      final reply = await (await client.getUrl(url)).close();
      await reply.drain<void>();
      return reply.statusCode;
    }

    final late = read();
    await started.future;
    expect(await read(), 502);
    pending.complete(response('#EXTM3U'));
    expect(await late, 502);
    expect(await read(), 502);
    expect(calls, 2);
    expect(relay.authorizationRejected, isTrue);
    expect(relay.failure, '登录已失效，请重新登录');
  });
  test('短暂 502 补拉一次，拒绝登录不重试', () async {
    var count = 0;
    final fake = FakeTransport(
      handler: (req, _) async => switch (++count) {
        1 => response('', status: 502),
        2 => response('#EXTM3U\n#EXTINF:6,\n/api/proxy/segment?url=chunk'),
        _ => response('', status: 401),
      },
    );
    final base = Uri.parse('https://qa.example');
    final relay = LiveHlsSession(fake, base, () => testSessionCookie);
    final client = HttpClient()..findProxy = (_) => 'DIRECT';
    addTearDown(() async {
      client.close(force: true);
      await relay.close();
    });
    final url = await relay.open(base.resolve('/api/proxy/m3u8?url=master'));
    final playlist = await (await client.getUrl(url)).close();
    expect(playlist.statusCode, 200);
    final chunk = Uri.parse(
      (await playlist.transform(utf8.decoder).join()).split('\n').last,
    );
    final result = await (await client.getUrl(chunk)).close();
    await result.drain<void>();
    expect(result.statusCode, 502);
    expect(count, 3);
    expect(relay.failure, contains('登录'));
  });
  final base = Uri.parse('https://qa.example');
  test('原生 HLS 子清单、初始化分片、密钥与媒体分片使用站点身份，播放器不获取身份', () async {
    final fake = FakeTransport(
      handler: (req, _) async {
        expect(req.url.origin, base.origin);
        expect(req.headers['Cookie'], testSessionCookie);
        return switch (req.url.queryParameters['url']) {
          'master' => response(
            '#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=800000\n/api/proxy/m3u8?url=child&native=1',
          ),
          'child' => response(
            '#EXTM3U\n#EXT-X-KEY:METHOD=AES-128,URI="/api/proxy/key?url=key"\n#EXT-X-MAP:URI="/api/proxy/segment?url=init"\n#EXTINF:6,\n/api/proxy/segment?url=chunk',
          ),
          'bad' => response(
            '#EXTM3U\nhttps://external.example/api/proxy/segment?url=test',
          ),
          _ => response('bytes'),
        };
      },
    );
    final relay = LiveHlsSession(fake, base, () => testSessionCookie);
    final client = HttpClient()..findProxy = (_) => 'DIRECT';
    addTearDown(() async {
      client.close(force: true);
      await relay.close();
    });
    Future<String> fetch(Uri url, {int status = 200}) async {
      expect(url.host, '127.0.0.1');
      final response = await (await client.getUrl(url)).close();
      expect(response.statusCode, status);
      return response.transform(utf8.decoder).join();
    }

    final root = await relay.open(
      base.resolve('/api/proxy/m3u8?url=master&native=1'),
    );
    final master = await fetch(root);
    final child = await fetch(Uri.parse(master.split('\n').last));
    expect(child, isNot(contains('ntv_session=')));
    expect(child, isNot(contains('ntv_refresh=')));
    expect(child, isNot(contains('qa.example')));
    final resources = RegExp(r'http://127\.0\.0\.1:[0-9]+/[\w-]+\.(?:ts|key)')
        .allMatches(child);
    expect(resources, hasLength(3));
    for (final match in resources) {
      expect(await fetch(Uri.parse(match[0]!)), 'bytes');
    }
    await fetch(root.replace(path: '/unknown'), status: 404);
    expect(fake.requests, hasLength(5));
    final other = LiveHlsSession(fake, base, () => testSessionCookie);
    addTearDown(other.close);
    await fetch(
      await other.open(base.resolve('/api/proxy/m3u8?url=bad')),
      status: 502,
    );
    expect(fake.requests, hasLength(6));
  });
}

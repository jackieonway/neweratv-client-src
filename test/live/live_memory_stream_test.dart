import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:neweratv/core/network/api_transport.dart';
import 'package:neweratv/features/live/data/live_hls_session.dart';

import '../support/fake_transport.dart' show FakeTransport;

void main() {
  final site = Uri.parse('https://qa.example');
  final start = site.resolve('/api/proxy/m3u8');
  const manifest = '#EXTM3U\n#EXT-X-MEDIA-SEQUENCE:42\n#EXTINF:5,\n';
  ApiResponse reply(List<int> bytes, {int status = 200}) => ApiResponse(
    statusCode: status,
    headers: const {},
    body: '',
    bodyBytes: bytes,
  );
  test('内存直播只取同源低码率子清单，滑动窗口不重复分片', () async {
    var sequence = 42;
    final fake = FakeTransport(
      handler: (r, _) async {
        expect(r.url.origin, site.origin);
        expect(r.headers['Cookie'], 'fixture');
        if (r.url == start) {
          return reply(
            utf8.encode(
              '#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=5000\n/api/proxy/m3u8?high\n#EXT-X-STREAM-INF:BANDWIDTH=900\n/api/proxy/m3u8?low',
            ),
          );
        }
        if (r.url.path.endsWith('m3u8')) {
          expect(r.url.query, 'low');
          final n = sequence++;
          return reply(
            utf8.encode(
              '#EXTM3U\n#EXT-X-MEDIA-SEQUENCE:$n\n#EXTINF:5,\n/api/proxy/segment?$n\n#EXTINF:5,\n/api/proxy/segment?${n + 1}',
            ),
          );
        }
        return reply([0x47, int.parse(r.url.query), ...List.filled(186, 0)]);
      },
    );
    final session = LiveHlsSession(fake, site, () => 'fixture');
    addTearDown(session.close);
    expect(
      await session
          .transportStream(start.replace(fragment: ''))
          .take(3)
          .map((e) => e[1])
          .toList(),
      [42, 43, 44],
    );
  });
  for (final path in [
    'https://other.invalid/api/proxy/segment',
    '/api/admin/config',
    '/api/proxy/key',
    '/api/proxy/segment#unexpected',
  ]) {
    test('内存直播拒绝清单中非本站分片 $path', () async {
      final fake = FakeTransport(
        handler: (_, _) async => reply(utf8.encode('$manifest$path')),
      );
      final session = LiveHlsSession(fake, site, () => 'fixture');
      addTearDown(session.close);
      await expectLater(
        session.transportStream(start.replace(fragment: '')).first,
        throwsStateError,
      );
      expect(fake.requests, hasLength(1));
      expect(session.failure, isNot(contains(path)));
    });
  }
  test('401 后结束，不转交响应正文或重复请求', () async {
    final fake = FakeTransport(
      handler: (_, _) async => reply([1], status: 401),
    );
    final session = LiveHlsSession(fake, site, () => 'fixture');
    addTearDown(session.close);
    await expectLater(
      session.transportStream(start.replace(fragment: '')).first,
      throwsStateError,
    );
    expect(session.authorizationRejected, isTrue);
    expect(fake.requests, hasLength(1));
  });
}

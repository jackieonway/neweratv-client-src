import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:neweratv/core/network/api_transport.dart';
import 'package:neweratv/features/live/data/live_hls_session.dart';
import 'package:neweratv/features/live/data/live_segment_prefetch.dart';

import '../support/fake_transport.dart' show FakeTransport;
import '../support/session_fixtures.dart';

ApiResponse _body(String text, {int status = 200}) => ApiResponse(
  statusCode: status,
  headers: const {},
  body: text,
  bodyBytes: utf8.encode(text),
);

void main() {
  final base = Uri.parse('https://player-v2.fixture');
  final root = base.resolve('/api/proxy/m3u8?url=list');
  Uri token(int n) => base.resolve('/api/proxy/segment?url=$n.ts');
  final window = List.generate(8, token);

  test('限量三条预读、Range 不复用、超时和会话变化不交付缓存', () async {
    final calls = <Uri>[];
    final jobs = <Uri, Completer<ApiResponse>>{};
    var cookie = 'ntv_session=first; ntv_refresh=refresh-first';
    var now = DateTime.utc(2026, 1, 1);
    final warm = LiveSegmentPrefetch(
      identity: () => cookie,
      now: () => now,
      fetch: (uri) {
        calls.add(uri);
        return (jobs[uri] = Completer<ApiResponse>()).future;
      },
    )..update(root, window, sequence: 0);
    addTearDown(warm.close);
    expect(await warm.consume(token(0)), isNull);
    expect(calls, [token(1), token(2), token(3)]);
    expect(await warm.consume(token(1), range: 'bytes=1-8'), isNull);
    expect(calls, hasLength(3));
    final waiting = warm.consume(token(1));
    cookie = 'ntv_session=second; ntv_refresh=refresh-second';
    jobs[token(1)]!.complete(_body('不可跨会话返回的数据'));
    jobs[token(2)]!.complete(_body('旧分片'));
    jobs[token(3)]!.complete(_body('旧分片'));
    expect(await waiting, isNull);
    await Future<void>.delayed(Duration.zero);
    expect(await warm.consume(token(2)), isNull);
    expect(calls, [token(1), token(2), token(3), token(3), token(4), token(5)]);
    jobs[token(3)]!.complete(_body('过时分片'));
    jobs[token(4)]!.complete(_body('', status: 403));
    now = now.add(const Duration(seconds: 9));
    expect(await warm.consume(token(3)), isNull);
    warm.close();
    expect(await warm.consume(token(4)), isNull);
    for (final job in jobs.values.where((job) => !job.isCompleted)) {
      job.complete(_body('忽略'));
    }
  });

  test('已接管的慢分片超过缓存期限后仍可交付，不重拉同一序号', () async {
    var now = DateTime.utc(2026, 1, 1);
    final pending = Completer<ApiResponse>();
    final warm = LiveSegmentPrefetch(
      identity: () => testSessionCookie,
      now: () => now,
      fetch: (_) => pending.future,
    )..update(root, [token(0), token(1)], sequence: 0);
    addTearDown(warm.close);
    expect(await warm.consume(token(0)), isNull);
    now = now.add(const Duration(seconds: 7));
    final read = warm.consume(token(1));
    now = now.add(const Duration(seconds: 2));
    pending.complete(_body('刚完成的分片'));
    expect((await read)?.body, '刚完成的分片');
  });

  test('清单拓展时补齐已请求分片的后续，不在首个真实请求前预读', () async {
    final calls = <Uri>[];
    final warm = LiveSegmentPrefetch(
      identity: () => testSessionCookie,
      fetch: (uri) async {
        calls.add(uri);
        return _body('分片');
      },
    )..update(root, [token(0)], sequence: 0);
    addTearDown(warm.close);
    expect(calls, isEmpty);
    expect(await warm.consume(token(0)), isNull);
    warm.update(root, [token(0), token(1), token(2)], sequence: 0);
    expect(calls, [token(1), token(2)]);
    expect((await warm.consume(token(1)))?.body, '分片');
  });

  test('同一 URI 被清单赋予新序号时不会交付旧预读分片', () async {
    final pending = Completer<ApiResponse>();
    final warm = LiveSegmentPrefetch(
      identity: () => testSessionCookie,
      fetch: (_) => pending.future,
    )..update(root, [token(10), token(11)], sequence: 10);
    addTearDown(warm.close);
    expect(await warm.consume(token(10)), isNull);
    final read = warm.consume(token(11));
    warm.update(root, [token(10), token(11)], sequence: 30);
    pending.complete(_body('不再对应请求序号'));
    expect(await read, isNull);
  });

  test('真实环回清单只预读后继，播放器读取时不重复上游请求', () async {
    final calls = <String>[];
    final transport = FakeTransport(
      handler: (request, _) async {
        expect(request.url.origin, base.origin);
        expect(request.headers['Cookie'], testSessionCookie);
        final key = request.url.queryParameters['url']!;
        calls.add(key);
        if (key == 'list') {
          return _body(
            '#EXTM3U\n#EXT-X-MEDIA-SEQUENCE:15\n'
            '#EXT-X-TARGETDURATION:2\n'
            '#EXTINF:2,\n/api/proxy/segment?url=15.ts\n'
            '#EXTINF:2,\n/api/proxy/segment?url=16.ts\n'
            '#EXTINF:2,\n/api/proxy/segment?url=17.ts',
          );
        }
        return _body(key);
      },
    );
    final measured = <(int, Duration)>[];
    final relay = LiveHlsSession(
      transport,
      base,
      () => testSessionCookie,
      onMediaTransfer: (bytes, elapsed) => measured.add((bytes, elapsed)),
    );
    final client = HttpClient()..findProxy = (_) => 'DIRECT';
    addTearDown(() async {
      client.close(force: true);
      await relay.close();
    });
    Future<String> read(Uri uri) async {
      final reply = await (await client.getUrl(uri)).close();
      expect(reply.statusCode, 200);
      return reply.transform(utf8.decoder).join();
    }

    final manifest = await read(await relay.open(root));
    final segments = manifest
        .split('\n')
        .where((line) => line.startsWith('http'))
        .map(Uri.parse)
        .toList();
    expect(calls, ['list']);
    expect(measured, isEmpty);
    expect(await read(segments[0]), '15.ts');
    expect(await read(segments[1]), '16.ts');
    expect(await read(segments[2]), '17.ts');
    expect(calls, unorderedEquals(['list', '15.ts', '16.ts', '17.ts']));
    expect(measured, hasLength(3));
    expect(measured.every((e) => e.$1 == 5 && e.$2 > Duration.zero), isTrue);
  });
}

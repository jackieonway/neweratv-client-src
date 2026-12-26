import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:neweratv/features/playback/data/vod_ad_manifest.dart';
import 'package:neweratv/features/playback/data/vod_filtering_adapter.dart';

import '../support/media_fixtures.dart' show FakeMediaAdapter;

const sample = '''#EXTM3U
#EXT-X-VERSION:3
#EXT-X-TARGETDURATION:30
#EXT-X-PLAYLIST-TYPE:VOD
#EXTINF:5,
repeat.ts
#EXT-X-DISCONTINUITY
#EXTINF:30,
main-one.ts
#EXT-X-DISCONTINUITY
#EXTINF:5,
repeat.ts
#EXT-X-DISCONTINUITY
#EXTINF:30,
main-two.ts
#EXT-X-ENDLIST
''';

void main() {
  test('保护直播、加密、字节范围、跨源分片和无法确认的短段', () {
    final uri = Uri.parse('https://qa.example/path/clip.m3u8');
    final out = VodAdManifest.filter(sample, uri);
    expect(out, isNotNull);
    expect(out, isNot(contains('repeat.ts')));
    expect(out, contains('https://qa.example/path/main-one.ts'));
    expect(out, contains('https://qa.example/path/main-two.ts'));
    for (final unsupported in [
      sample.replaceAll('#EXT-X-ENDLIST', ''),
      sample.replaceFirst(
        '#EXTM3U',
        '#EXTM3U\n#EXT-X-KEY:METHOD=AES-128,URI="key"',
      ),
      sample.replaceFirst('#EXTM3U', '#EXTM3U\n#EXT-X-BYTERANGE:10'),
      sample.replaceFirst('repeat.ts', 'unique.ts'),
      sample.replaceFirst('main-one.ts', 'https://outside.example/main.ts'),
      sample.replaceFirst('main-one.ts', 'data:text/plain,not-video'),
    ]) {
      expect(VodAdManifest.filter(unsupported, uri), isNull);
    }
  });

  test('同一上游清单对照：关闭交给原播放器，开启只移除重复短段', () async {
    final upstream = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    var probes = 0;
    upstream.listen((request) async {
      probes++;
      expect(request.headers.value(HttpHeaders.cookieHeader), isNull);
      request.response.write(sample);
      await request.response.close();
    });
    addTearDown(() async => upstream.close(force: true));
    final source = Uri.http('127.0.0.1:${upstream.port}', '/clip.m3u8');
    final inner = FakeMediaAdapter();
    var enabled = false;
    final adapter = VodFilteringAdapter(inner, enabled: () => enabled);
    addTearDown(adapter.release);
    await adapter.prepare(source.toString());
    expect(inner.prepared.last, source.toString());
    expect(probes, 0);
    enabled = true;
    await adapter.prepare(source.toString());
    expect(probes, 1);
    final filtered = Uri.parse(inner.prepared.last);
    expect(filtered.host, '127.0.0.1');
    expect(filtered.port, isNot(upstream.port));
    final client = HttpClient()..findProxy = (_) => 'DIRECT';
    addTearDown(() => client.close(force: true));
    final response = await (await client.getUrl(filtered)).close();
    expect(response.statusCode, 200);
    final manifest = await utf8.decoder.bind(response).join();
    expect(manifest, isNot(contains('repeat.ts')));
    expect(manifest, contains(source.resolve('main-one.ts').toString()));
    expect(manifest, contains(source.resolve('main-two.ts').toString()));
    final rejected = await (await client.getUrl(
      filtered.replace(path: '/arbitrary.m3u8'),
    )).close();
    expect(rejected.statusCode, 404);
    await rejected.drain<void>();
    await adapter.release();
    await expectLater(
      Socket.connect(filtered.host, filtered.port),
      throwsA(isA<SocketException>()),
    );
  });
}

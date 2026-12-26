import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:neweratv/features/playback/data/dlna_renderer.dart';
import 'package:neweratv/features/playback/ui/playback_output.dart';

void main() {
  const service = 'urn:schemas-upnp-org:service:AVTransport:1';
  const source = 'https://example.invalid/one.m3u8?a=1&b=2';
  test('回环接收器验证 SOAP 顺序、转义、定位与暂停时机', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final calls = <String>[];
    final bodies = <String>[];
    server.listen((r) async {
      final a = r.headers
          .value('soapaction')!
          .split('#')
          .last
          .replaceAll('"', '');
      calls.add(a);
      expect(r.headers.value('cookie'), isNull);
      bodies.add(await utf8.decoder.bind(r).join());
      r.response.write('<u:${a}Response xmlns:u="$service"/>');
      await r.response.close();
    });
    final tv = DlnaRenderer(
      '客厅',
      Uri.parse('http://127.0.0.1:${server.port}/control'),
      service,
    );
    final output = PlaybackOutput(
      url: () => source,
      pause: () async {
        calls.add('本地暂停');
      },
      isPlaying: () => true,
      position: () => const Duration(seconds: 65),
    );
    addTearDown(output.dispose);
    await output.start(tv, Uri.parse(source));
    await tv.pause();
    await tv.play();
    await tv.stop();
    expect(calls, [
      'SetAVTransportURI',
      'Play',
      '本地暂停',
      'Seek',
      'Pause',
      'Play',
      'Stop',
    ]);
    expect(bodies.first, contains('a=1&amp;b=2'));
    expect(bodies[2], contains('00:01:05'));
  });
}

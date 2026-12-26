import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:neweratv/features/playback/data/dlna_renderer.dart';
import 'package:neweratv/features/playback/ui/playback_output.dart';
import 'package:neweratv/features/playback/ui/video_stage.dart';

void main() {
  const service = 'urn:schemas-upnp-org:service:AVTransport:1';
  const source = 'https://example.invalid/one.m3u8?a=1&b=2';
  test('解析设备描述，只允许同机控制地址，拒绝本地转发与带凭据媒体', () {
    final location = Uri.parse('http://192.168.1.5:1234/desc.xml');
    const xml =
        '<root xmlns="urn:schemas-upnp-org:device-1-0"><device><deviceType>urn:schemas-upnp-org:device:MediaRenderer:1</deviceType><friendlyName>客厅</friendlyName><serviceList><service><serviceType>$service</serviceType><controlURL>/control</controlURL></service></serviceList></device></root>';
    expect(
      DlnaRenderer.parse(location, xml)!.control,
      location.resolve('/control'),
    );
    expect(
      DlnaRenderer.parse(
        location,
        xml.replaceFirst('/control', 'http://example.invalid/remote'),
      ),
      isNull,
    );
    for (final s in [
      'http://127.0.0.1/stream',
      'file:///test',
      'https://u:p@example.invalid/',
      'https://demo.invalid/api/proxy/m3u8',
    ]) {
      expect(PlaybackOutput.mediaUri(s), isNull);
    }
  });
  testWidgets('普通播放按钮进入和退出画中画，投屏可选择同网电视', (t) async {
    final messenger = t.binding.defaultBinaryMessenger;
    const channel = PlaybackOutput.channel;
    messenger.setMockMethodCallHandler(
      channel,
      (call) async => call.method == 'enter',
    );
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final output = PlaybackOutput(
      url: () => source,
      pause: () async {},
      isPlaying: () => true,
      discover: () async => [
        DlnaRenderer('客厅电视', Uri.parse('http://example.invalid'), service),
      ],
    );
    addTearDown(output.dispose);
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: VideoStage(
            output: output,
            surface: null,
            title: '测试',
            back: () {},
            settings: () {},
            bottom: const SizedBox.shrink(),
            playing: true,
            toggle: () {},
          ),
        ),
      ),
    );
    await t.tap(find.byTooltip('画中画'));
    await t.pumpAndSettle();
    expect(output.pip, isTrue);
    await messenger.handlePlatformMessage(
      channel.name,
      const StandardMethodCodec().encodeMethodCall(
        const MethodCall('changed', false),
      ),
      (_) {},
    );
    await t.pump();
    expect(output.pip, isFalse);
    await t.tap(find.byTooltip('投屏'));
    await t.pumpAndSettle();
    expect(find.text('客厅电视'), findsOneWidget);
    await t.tap(find.text('关闭'));
    await t.pumpAndSettle();
  });
}

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:neweratv/features/playback/data/dlna_renderer.dart';
import 'package:neweratv/features/playback/ui/playback_output.dart';

class _Receiver extends DlnaRenderer {
  _Receiver()
    : super('测试接收端', Uri.parse('http://example.invalid/'), 'AVTransport');
  final calls = <String>[];
  void Function()? onPlay;
  bool failPlay = false;

  @override
  Future<void> setMedia(Uri uri) async {
    calls.add('set');
  }

  @override
  Future<void> play() async {
    calls.add('play');
    if (failPlay) throw StateError('设备断开');
    onPlay?.call();
  }

  @override
  Future<void> stop() async {
    calls.add('stop');
  }

  @override
  Future<void> seek(Duration position) async {
    throw UnsupportedError('直播不能定位');
  }
}

void main() {
  const url = 'https://example.invalid/film.m3u8';
  test('接收端未接受播放时保留本机，过期回执停止旧设备', () async {
    var current = url;
    var pauses = 0;
    final output = PlaybackOutput(
      url: () => current,
      isPlaying: () => true,
      pause: () async {
        pauses++;
      },
    );
    addTearDown(output.dispose);
    final tv = _Receiver()..failPlay = true;
    await expectLater(output.start(tv, Uri.parse(url)), throwsStateError);
    expect(output.renderer, isNull);
    tv.failPlay = false;
    tv.onPlay = () {
      current = 'https://example.invalid/next.m3u8';
    };
    expect(await output.start(tv, Uri.parse(url)), contains('已改变'));
    expect(tv.calls, ['set', 'play', 'set', 'play', 'stop']);
    expect(pauses, 0);
    expect(output.renderer, isNull);
  });

  test('远端不支持定位时明确反馈，保留已启动会话', () async {
    var paused = false;
    final output = PlaybackOutput(
      url: () => url,
      isPlaying: () => true,
      pause: () async {
        paused = true;
      },
      position: () => const Duration(seconds: 50),
    );
    addTearDown(output.dispose);
    final tv = _Receiver();
    expect(await output.start(tv, Uri.parse(url)), contains('不支持定位'));
    expect(output.renderer, same(tv));
    expect(paused, isTrue);
  });

  testWidgets('系统拒绝画中画时回到原会话，不暂停播放', (t) async {
    final messenger = t.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      PlaybackOutput.channel,
      (_) async => false,
    );
    addTearDown(
      () => messenger.setMockMethodCallHandler(PlaybackOutput.channel, null),
    );
    final output = PlaybackOutput(
      url: () => url,
      isPlaying: () => true,
      pause: () async => fail('不应暂停'),
    );
    addTearDown(output.dispose);
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => output.enter(context),
              child: const Text('进入'),
            ),
          ),
        ),
      ),
    );
    await t.tap(find.text('进入'));
    await t.pumpAndSettle();
    expect(output.pip, isFalse);
    expect(find.textContaining('无法开启小窗'), findsOneWidget);
  });
}

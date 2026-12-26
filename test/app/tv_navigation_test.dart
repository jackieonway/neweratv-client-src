import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:neweratv/core/navigation/tv_navigation.dart';
import 'package:neweratv/features/live/data/live_models.dart';
import 'package:neweratv/features/live/domain/live_controller.dart';
import 'package:neweratv/features/live/ui/live_page.dart';
import 'package:neweratv/features/playback/ui/video_stage.dart';

import '../support/media_fixtures.dart' show FakeMediaAdapter;

Widget tv(Widget child) => MaterialApp(
  builder: (context, navigator) => TvNavigation(child: navigator!),
  home: Scaffold(body: child),
);
Future<void> key(WidgetTester t, LogicalKeyboardKey key) async {
  await t.sendKeyEvent(key);
  await t.pumpAndSettle();
}

void main() {
  testWidgets('电视首按只唤醒，确认单次执行，媒体键不重复换台', (t) async {
    var toggles = 0, steps = 0;
    await t.pumpWidget(
      tv(
        VideoStage(
          surface: null,
          title: '直播',
          playing: true,
          back: () {},
          settings: () {},
          toggle: () => toggles++,
          remoteStep: (n) => steps += n,
          bottom: const SizedBox.shrink(),
        ),
      ),
    );
    await t.pumpAndSettle();
    await t.pump(const Duration(seconds: 7));
    await key(t, LogicalKeyboardKey.select);
    expect(toggles, 0);
    await key(t, LogicalKeyboardKey.select);
    expect(toggles, 1);
    await t.sendKeyDownEvent(LogicalKeyboardKey.channelUp);
    await t.sendKeyRepeatEvent(LogicalKeyboardKey.channelUp);
    await t.sendKeyUpEvent(LogicalKeyboardKey.channelUp);
    expect(steps, 1);
    await t.pump(const Duration(seconds: 7));
    await key(t, LogicalKeyboardKey.channelDown);
    expect(steps, 1);
    await key(t, LogicalKeyboardKey.channelDown);
    expect(steps, 0);
    await t.pumpWidget(const SizedBox.shrink());
  });
  testWidgets('电视编辑框向下可离开，弹层返回原焦点，长按只确认一次', (t) async {
    final open = FocusNode();
    addTearDown(open.dispose);
    var opened = 0;
    await t.pumpWidget(
      tv(
        Builder(
          builder: (context) => Column(
            children: [
              const TextField(autofocus: true),
              FilledButton(
                focusNode: open,
                onPressed: () {
                  opened++;
                  showDialog<void>(
                    context: context,
                    builder: (context) => AlertDialog(
                      actions: [
                        TextButton(
                          autofocus: true,
                          onPressed: () => Navigator.pop(context),
                          child: const Text('关闭'),
                        ),
                      ],
                    ),
                  );
                },
                child: const Text('打开设置'),
              ),
            ],
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    await key(t, LogicalKeyboardKey.arrowDown);
    expect(open.hasPrimaryFocus, isTrue);
    await t.sendKeyDownEvent(LogicalKeyboardKey.select);
    await t.sendKeyRepeatEvent(LogicalKeyboardKey.select);
    await t.sendKeyUpEvent(LogicalKeyboardKey.select);
    await t.pumpAndSettle();
    expect(opened, 1);
    expect(find.text('关闭'), findsOneWidget);
    await key(t, LogicalKeyboardKey.select);
    expect(open.hasPrimaryFocus, isTrue);
  });
  testWidgets('直播浏览不切流，按确认起播，返回保留频道焦点', (t) async {
    t.view.physicalSize = const Size(1280, 720);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final media = <FakeMediaAdapter>[];
    final c = LiveController(
      adapterFactory: () {
        final a = FakeMediaAdapter();
        media.add(a);
        return a;
      },
      cookieResolver: () => null,
      localResolver: LocalLiveResolver(
        sources: () => [
          const LiveSourceEntry(
            key: 'test',
            name: '测试',
            url: 'https://example.invalid/tv',
          ),
        ],
        fetchContent: (_) async => '#EXTM3U\n#EXTINF:-1,甲频道\nhttps://example.invalid/1.m3u8\n#EXTINF:-1,乙频道\nhttps://example.invalid/2.m3u8',
      ),
    )..bind(localMode: true);
    addTearDown(c.dispose);
    await t.pumpWidget(tv(LivePage(controller: c)));
    await t.pumpAndSettle();
    final first = find.text('甲频道');
    Focus.of(t.element(first)).requestFocus();
    await t.pumpAndSettle();
    await key(t, LogicalKeyboardKey.arrowRight);
    expect(Focus.of(t.element(find.text('乙频道'))).hasFocus, isTrue);
    expect(media, isEmpty);
    await key(t, LogicalKeyboardKey.select);
    expect(c.currentChannel?.name, '乙频道');
    await key(t, LogicalKeyboardKey.channelUp);
    expect(c.currentChannel?.name, '甲频道');
    expect(media, hasLength(2));
    await c.stop();
    await t.pumpAndSettle();
    expect(Focus.of(t.element(first)).hasFocus, isTrue);
  });
}

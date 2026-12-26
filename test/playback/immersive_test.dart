import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:neweratv/core/theme/app_theme.dart';
import 'package:neweratv/features/live/data/live_models.dart';
import 'package:neweratv/features/live/domain/live_controller.dart';
import 'package:neweratv/features/live/ui/live_page.dart';
import 'package:neweratv/features/live/ui/live_playback_back_scope.dart';
import 'package:neweratv/features/playback/data/media_player_adapter.dart';
import 'package:neweratv/features/playback/data/playback_preferences.dart';
import 'package:neweratv/features/playback/ui/immersive_playback.dart';

import '../support/media_fixtures.dart' show FakeMediaAdapter;

class _Platform implements ImmersivePlatform {
  _Platform({this.failEnter = false});

  final bool failEnter;
  final events = <String>[];

  @override
  Future<void> enter() async {
    events.add('enter');
    if (failEnter) throw PlatformException(code: 'rejected');
  }

  @override
  Future<void> leave() async => events.add('leave');

  @override
  Future<void> adjust({required bool brightness, required double delta}) async {
    events.add(brightness ? 'brightness' : 'volume');
    expect(delta, greaterThan(0));
  }
}

void main() {
  test('自动全屏偏好可往返保存，旧数据保持关闭', () {
    final previous = PlaybackPreferences.fromJson({'autoNext': false});
    expect(previous.autoFullscreen, isFalse);
    final persisted = previous.copyWith(autoFullscreen: true).toJson();
    final restored = PlaybackPreferences.fromJson(persisted);
    expect(restored.autoFullscreen, isTrue);
    expect(restored.autoNext, isFalse);
  });
  testWidgets('直播全屏往返十次不重建会话，锁定拦截手势和返回', (tester) async {
    const portrait = Size(390, 844);
    const landscape = Size(844, 390);
    await tester.binding.setSurfaceSize(portrait);
    addTearDown(() => tester.binding.setSurfaceSize(null));
    addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
    final platform = _Platform();
    final auto = ValueNotifier(false);
    addTearDown(auto.dispose);
    final adapters = <FakeMediaAdapter>[];
    final live = LiveController(
      adapterFactory: () {
        final adapter = FakeMediaAdapter();
        adapters.add(adapter);
        return adapter;
      },
      cookieResolver: () => null,
      localResolver: LocalLiveResolver(
        sources: () => const [
          LiveSourceEntry(
            key: 's',
            name: '测试源',
            url: 'https://example.test/s.m3u',
          ),
        ],
        fetchContent: (_) async =>
            '#EXTM3U\n#EXTINF:-1 tvg-id="same",同一台\nhttps://example.test/c.m3u8\n'
            '#EXTINF:-1 tvg-id="same",同台备用\nhttps://example.test/b.m3u8\n',
      ),
    )..bind(localMode: true);
    addTearDown(live.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        darkTheme: AppTheme.dark(),
        home: Scaffold(
          body: LivePlaybackBackScope(
            controller: live,
            active: true,
            canLeaveLobby: true,
            onLeaveLobby: () {},
            child: ValueListenableBuilder(
              valueListenable: auto,
              builder: (_, value, _) => LivePage(
                controller: live,
                immersivePlatform: platform,
                autoFullscreen: value,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('同一台'));
    await tester.pumpAndSettle();
    final channel = live.currentChannel;
    expect(channel, isNotNull);
    final adapter = adapters.single;
    for (var i = 0; i < 10; i++) {
      tester.platformDispatcher.platformBrightnessTestValue = i.isEven
          ? Brightness.light
          : Brightness.dark;
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('进入全屏'));
      await tester.pumpAndSettle();
      // 每个尺寸相邻两轮各切换一次实际主题，包含模拟器默认横屏。
      final fullscreenSize = [
        landscape,
        portrait,
        const Size(1180, 820),
        const Size(640, 360),
      ][(i ~/ 2) % 4];
      await tester.binding.setSurfaceSize(fullscreenSize);
      await tester.pumpAndSettle();
      expect(find.byTooltip('退出全屏').hitTestable(), findsOneWidget);
      if (i == 0) {
        await tester.tap(find.byTooltip('锁定画面'));
        await tester.pumpAndSettle();
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        await tester.dragFrom(const Offset(180, 260), const Offset(0, -130));
        expect(platform.events, ['enter']);
        expect(find.byTooltip('退出全屏'), findsNothing);
        await tester.tap(find.byTooltip('解锁画面'));
        await tester.pumpAndSettle();
        await tester.dragFrom(const Offset(180, 260), const Offset(0, -130));
        await tester.dragFrom(const Offset(680, 260), const Offset(0, -130));
        await tester.pumpAndSettle();
        expect(platform.events, ['enter', 'brightness', 'volume']);
      }
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await tester.binding.setSurfaceSize(portrait);
      await tester.pumpAndSettle();
      expect(live.currentChannel, same(channel));
      expect(adapters, [adapter]);
      expect(adapter.released, isFalse);
      expect(adapter.pauseCount, 0);
      expect(tester.takeException(), isNull);
    }
    expect(platform.events.where((e) => e == 'enter'), hasLength(10));
    expect(platform.events.where((e) => e == 'leave'), hasLength(10));
    expect(adapter.playCount, 1);
    auto.value = true;
    await tester.binding.setSurfaceSize(landscape);
    await tester.pumpAndSettle();
    expect(find.byTooltip('退出全屏'), findsOneWidget);
    await tester.tap(find.byTooltip('暂停'));
    await tester.pumpAndSettle();
    live.setForeground(false);
    await tester.pump(const Duration(seconds: 30));
    live.setForeground(true);
    await tester.pumpAndSettle();
    expect(live.phase, LivePhase.paused);
    expect(adapter.playCount, 1);
    expect(adapters, [adapter]);
    await tester.tapAt(const Offset(440, 200));
    await tester.pump(const Duration(milliseconds: 70));
    await tester.tapAt(const Offset(440, 200));
    await tester.pumpAndSettle();
    expect(live.phase, LivePhase.playing);
    expect(adapter.playCount, 2);
    adapter.emitFailure(
      const MediaFailure(kind: MediaFailureKind.network, message: '模拟断网'),
    );
    await tester.pump();
    expect(live.reconnecting, isTrue);
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(adapter.released, isTrue);
    final backup = adapters.last;
    expect(adapters, hasLength(2));
    expect(backup.prepared.single, 'https://example.test/b.m3u8');
    expect(backup.playCount, 1);
    expect(find.byTooltip('退出全屏'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byTooltip('退出全屏'), findsNothing);
    expect(backup.released, isFalse);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(backup.released, isTrue);
    expect(live.currentChannel, isNull);
  });

  testWidgets('平台进场报错后被外部移除仍尝试恢复一次', (tester) async {
    final platform = _Platform(failEnter: true);
    final state = ChangeNotifier();
    addTearDown(state.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: ImmersivePlayback(
          listenable: state,
          surface: () => const SizedBox(),
          title: () => '测试',
          isPlaying: () => true,
          togglePlayback: () async {},
          platform: platform,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(platform.events, ['enter']);
    await tester.pumpWidget(const SizedBox());
    await tester.pumpAndSettle();
    expect(platform.events, ['enter', 'leave']);
    expect(tester.takeException(), isNull);
  });
}

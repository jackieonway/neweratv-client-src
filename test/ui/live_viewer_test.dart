import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:neweratv/core/theme/player_v2.dart';
import 'package:neweratv/features/live/data/live_models.dart';
import 'package:neweratv/features/live/domain/live_controller.dart';
import 'package:neweratv/features/live/ui/live_page.dart';
import 'package:neweratv/features/playback/data/media_player_adapter.dart';
import 'package:neweratv/features/playback/data/playback_preferences.dart';
import 'package:neweratv/features/playback/domain/playback_preferences_controller.dart';

import '../support/media_fixtures.dart' show FakeMediaAdapter;
import '../support/ui_capture.dart';

class _Preview extends FakeMediaAdapter {
  @override
  Widget get surface => const ColoredBox(color: Colors.black);
}

class _Schedule extends LiveController {
  _Schedule({
    required super.adapterFactory,
    required super.cookieResolver,
    required super.localResolver,
  });
  // 仅为界面夹具提供冻结原因；实际重连次数与重试由控制器驱动。
  @override
  String? get error =>
      phase == LivePhase.failed ? '此线路已停止更新，请切换线路或稍后重试' : super.error;
  @override
  final epg = [
    for (int i = 0; i < 8; i++)
      EpgProgramEntry(
        start: '2099-01-01T${16 + i}:30:00',
        end: '2099-01-01T${17 + i}:30:00',
        title: ['新闻', '纪录片', '浙江新闻联播', '天气预报', '电视剧', '晚间新闻', '夜间新闻', '纪录片'][i],
      ),
  ];
  @override
  EpgProgramEntry get nowProgram => epg[2];
}

void main() {
  setUpAll(loadUiFonts);
  for (final size in uiSizes) {
    for (final day in [false, true]) {
      final name = '${size.width.toInt()}-${day ? 'day' : 'night'}';
      testWidgets(name, (t) async {
        const window = MethodChannel('neweratv/immersive_playback');
        final messenger = t.binding.defaultBinaryMessenger;
        messenger.setMockMethodCallHandler(window, (_) async => null);
        addTearDown(() => messenger.setMockMethodCallHandler(window, null));
        t.view.devicePixelRatio = 1;
        t.view.physicalSize = size;
        addTearDown(t.view.reset);
        final key = GlobalKey();
        const names = [
          '浙江卫视',
          'CCTV-1',
          'CCTV-4',
          '湖南卫视',
          'CCTV-5',
          'CGTN',
          'CCTV-9',
          '东方卫视',
          'CCTV-13',
          '江苏卫视',
        ];
        final adapters = <_Preview>[];
        final controller = _Schedule(
          adapterFactory: () {
            final a = _Preview();
            adapters.add(a);
            return a;
          },
          cookieResolver: () => null,
          localResolver: LocalLiveResolver(
            sources: () => [
              const LiveSourceEntry(
                key: 'main',
                name: '中国频道',
                url: 'https://example.invalid/main',
              ),
              const LiveSourceEntry(
                key: 'other',
                name: '备用',
                url: 'https://example.invalid/other',
              ),
            ],
            fetchContent: (url) async =>
                '#EXTM3U\n${[for (final (i, n) in names.indexed) '#EXTINF:-1 group-title="${n.startsWith('CCTV')
                      ? '央视'
                      : n == 'CGTN'
                      ? '国际'
                      : '卫视'}",${url.endsWith('other') ? '备用' : ''}$n\nhttps://example.invalid/$i.m3u8'].join('\n')}',
          ),
        )..bind(localMode: true);
        addTearDown(controller.dispose);
        final pref = PlaybackPreferencesController(
          repository: InMemoryPlaybackPreferencesRepository(),
          spaceKey: 'qa',
        );
        await pref.load();
        addTearDown(pref.dispose);
        await t.pumpWidget(
          RepaintBoundary(
            key: key,
            child: MaterialApp(
              debugShowCheckedModeBanner: false,
              theme: reviewTheme(day),
              home: Scaffold(
                backgroundColor: PlayerPalette(day).background,
                body: Padding(
                  padding: EdgeInsets.only(top: size.width == 390 ? 29 : 0),
                  child: LivePage(controller: controller, preferences: pref),
                ),
              ),
            ),
          ),
        );
        Future<void> tap(Finder f) async {
          await t.tap(f);
          await t.pumpAndSettle();
        }

        Future<void> snap(String state) async {
          expect(t.takeException(), isNull);
          await captureUi(t, key, 'live/$state-$name');
        }

        await t.pumpAndSettle();
        await tap(find.text('浙江卫视'));
        await tap(find.byTooltip('进入全屏'));
        if (size.width == 390) {
          t.view.physicalSize = const Size(844, 390);
          await t.pumpAndSettle();
        }
        expect(find.byTooltip('退出全屏'), findsOneWidget);
        await captureUi(t, key, 'fullscreen/tvfull-$name');
        await tap(find.byTooltip('退出全屏'));
        await t.pump(const Duration(milliseconds: 500));
        await t.pumpAndSettle();
        expect(find.byTooltip("退出全屏"), findsNothing);
        t.view.physicalSize = size;
        await t.pumpAndSettle();
        expect(adapters.single.released, false);
        await snap('tv');
        await tap(find.byKey(const ValueKey('live-source-picker')));
        await captureUi(t, key, 'live_viewer/providers-$name');
        await tap(find.byTooltip('关闭'));
        await tap(find.text('频道').first);
        expect(find.byTooltip('刷新'), findsNWidgets(2));
        await captureUi(t, key, 'live_viewer/channels-$name');
        await tap(find.byTooltip('关闭'));
        await tap(find.byTooltip('播放设置'));
        await captureUi(t, key, 'live_viewer/liveprefs-$name');
        await tap(find.text('画面比例'));
        expect(find.text('16 : 9'), findsOneWidget);
        await tap(find.text('4 : 3'));
        expect(find.textContaining('4 : 3'), findsOneWidget);
        await tap(find.text('画面比例'));
        await tap(find.text('适应屏幕'));
        expect(adapters.single.released, false);
        await tap(find.byTooltip('关闭'));
        await tap(find.byKey(const ValueKey('live-guide')));
        await snap('guide');
        expect(find.text('今日节目单'), findsOneWidget);
        await tap(find.byTooltip('关闭'));
        await tap(find.byKey(const ValueKey('live-group-picker')));
        await snap('stations');
        await tap(find.byTooltip('关闭'));
        final refresh = find.byTooltip('刷新');
        await t.ensureVisible(refresh);
        await t.pumpAndSettle();
        await tap(refresh);
        expect(adapters.single.released, false);
        await t.pump(const Duration(seconds: 5));
        await t.pumpAndSettle();
        await tap(find.byTooltip('下一台'));
        expect(controller.currentChannel?.name, 'CCTV-1');
        await tap(find.byTooltip('上一台'));
        const failure = MediaFailure(
          kind: MediaFailureKind.network,
          message: '中断',
        );
        for (int i = 0; i < 4; i++) {
          adapters.last.emitFailure(failure);
          await t.pump();
          await t.pump();
          if (i == 0) {
            expect(controller.reconnecting, true);
            await snap('reconnect');
          }
          if (i < 3) {
            await t.pump(Duration(seconds: 1 << i));
            await t.pump();
          }
        }
        expect(controller.phase, LivePhase.failed);
        await snap('stall');
        expect(find.byTooltip('返回').hitTestable(), findsOneWidget);
        await tap(find.text('重试'));
        expect(controller.phase, LivePhase.playing);

        // 起播前失败不能进入全屏。先播放再断流，验证两层返回均可用。
        await tap(find.byTooltip('进入全屏'));
        if (size.width == 390) {
          t.view.physicalSize = const Size(844, 390);
          await t.pumpAndSettle();
        }
        adapters.last.emitFailure(failure);
        await t.pump();
        await t.pump();
        expect(find.text('重试'), findsOneWidget);
        await tap(find.byTooltip('返回').hitTestable());
        expect(find.byTooltip('退出全屏'), findsNothing);
        t.view.physicalSize = size;
        await t.pumpAndSettle();
        await tap(find.byTooltip('返回').hitTestable());
        expect(controller.phase, LivePhase.ready);
        await t.pumpWidget(const SizedBox.shrink());
      });
    }
  }
}

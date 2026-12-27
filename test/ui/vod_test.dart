import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:neweratv/core/network/api_transport.dart';
import 'package:neweratv/features/discovery/data/discovery_api.dart';
import 'package:neweratv/features/discovery/data/discovery_models.dart';
import 'package:neweratv/features/discovery/domain/discovery_controller.dart';
import 'package:neweratv/features/playback/data/media_player_adapter.dart';
import 'package:neweratv/features/playback/data/playback_models.dart';
import 'package:neweratv/features/playback/data/playback_preferences.dart';
import 'package:neweratv/features/playback/data/preferences_api.dart';
import 'package:neweratv/features/playback/domain/playback_controller.dart';
import 'package:neweratv/features/playback/domain/playback_preferences_controller.dart';
import 'package:neweratv/features/playback/ui/detail_page.dart';
import 'package:neweratv/features/playback/ui/vod_panels.dart';
import 'package:neweratv/features/profile/data/personal_models.dart';
import 'package:neweratv/features/profile/data/personal_repository.dart';
import 'package:neweratv/features/profile/domain/personal_controller.dart';
import 'package:neweratv/features/shell/workspace.dart';

import '../support/fake_transport.dart' show FakeTransport;
import '../support/media_fixtures.dart' show FakeMediaAdapter, FnTestLoader;
import '../support/ui_capture.dart';

class _Picks extends DiscoveryController {
  _Picks()
    : super(
        siteId: 'fixture',
        api: DiscoveryApi(
          FakeTransport(
            handler: (request, _) async {
              expect(request.url.path, '/api/douban/recommends');
              return const ApiResponse(
                statusCode: 200,
                headers: {},
                body: '{"list":[]}',
              );
            },
          ),
          Uri.parse('https://example.invalid'),
        ),
      );
  @override
  List<DiscoveryItem> get featured => [
    for (final t in ['潮汐之境', '星海'])
      DiscoveryItem(
        id: t,
        title: t,
        poster: '',
        rate: '9.1',
        year: '2025',
        category: '纪录片',
      ),
  ];
}

void main() {
  setUpAll(loadUiFonts);
  for (final size in uiSizes) {
    for (final day in [false, true]) {
      final name = '${size.width.toInt()}-${day ? 'day' : 'night'}';
      testWidgets('点播 $name', (t) async {
        const window = MethodChannel('neweratv/immersive_playback');
        final messenger = t.binding.defaultBinaryMessenger;
        double? volume;
        messenger.setMockMethodCallHandler(window, (call) async {
          if (call.method == 'setVolume') {
            return volume = call.arguments as double;
          }
          return call.method == 'volume' ? 0.7 : null;
        });
        addTearDown(() => messenger.setMockMethodCallHandler(window, null));
        t.view.devicePixelRatio = 1;
        t.view.physicalSize = size;
        addTearDown(t.view.reset);
        final key = GlobalKey();
        final personal = PersonalController(
          repository: InMemoryPersonalRepository(),
          spaceKey: 'ui',
          accountId: 'ui',
        );
        await personal.restore();
        addTearDown(personal.dispose);
        final prefs = PlaybackPreferencesController(
          repository: InMemoryPlaybackPreferencesRepository(),
          spaceKey: 'ui',
        );
        await prefs.load();
        prefs.api = PreferencesApi(
          FakeTransport(handler: (_, _) async => throw StateError('离线')),
          Uri.parse('https://example.invalid'),
        );
        addTearDown(prefs.dispose);
        final adapters = <FakeMediaAdapter>[];
        final discovery = _Picks();
        addTearDown(discovery.dispose);
        final targets = [
          for (final (i, n) in ['晴空影视', '海湾片库', '星河视频', '拾光影院'].indexed)
            PlaybackTarget(
              source: 's$i',
              id: 'm$i',
              title: '山海之间',
              sourceName: n,
              episodeCount: 24,
              year: "2026",
              searchTitle: '山海之间',
              episode: 5,
            ),
        ];
        final c = PlaybackController(
          loader: FnTestLoader(
            (x) async => PlaybackMedia(
              source: x.source,
              id: x.id,
              title: x.title,
              sourceName: x.sourceName,
              year: '2026',
              category: '纪录片',
              score: '9.3',
              poster: '',
              doubanId: x.source == 's2' ? 2 : 1,
              desc: '沿着海岸线，穿过晨雾中的群山，寻找潮汐与山林的交汇。',
              episodes: [
                for (int i = 1; i <= 24; i++) 'https://example.invalid/$i.m3u8',
              ],
              episodeTitles: [for (int i = 1; i <= 24; i++) '第 $i 集'],
            ),
          ),
          personal: personal,
          preferences: prefs,
          sourceCandidates: (_, _) => targets,
          adapterFactory: () {
            final a = FakeMediaAdapter(
              duration: const Duration(minutes: 58, seconds: 8),
            );
            adapters.add(a);
            return a;
          },
        );
        await t.pumpWidget(
          RepaintBoundary(
            key: key,
            child: WorkspaceNavigation(
              account: '测试',
              navigate: (_, _) {},
              child: MaterialApp(
                debugShowCheckedModeBanner: false,
                theme: reviewTheme(day),
                builder: (context, child) => MediaQuery(
                  data: MediaQuery.of(context).copyWith(
                    padding: EdgeInsets.only(
                      top: MediaQuery.sizeOf(context).width == 390 ? 29 : 0,
                    ),
                  ),
                  child: child!,
                ),
                home: DetailPage(
                  controller: c,
                  target: targets.first,
                  discovery: discovery,
                ),
              ),
            ),
          ),
        );
        await t.pumpAndSettle();
        adapters.last.emitTick(const Duration(minutes: 18, seconds: 36));
        await t.pumpAndSettle();
        Future<void> snap(String state) async {
          expect(t.takeException(), isNull);
          await captureUi(t, key, 'vod/$state-$name');
        }

        Future<void> tap(Finder f) async {
          await t.ensureVisible(f);
          await t.pumpAndSettle();
          await t.tap(f);
          await t.pumpAndSettle();
        }

        final before = c.position;
        await tap(find.byTooltip('全屏'));
        if (size.width == 390) {
          t.view.physicalSize = const Size(844, 390);
          await t.pumpAndSettle();
        }
        expect(find.byTooltip('退出全屏'), findsOneWidget);
        await captureUi(t, key, 'fullscreen/full-$name');
        await tap(find.byTooltip('锁定画面'));
        await captureUi(t, key, 'vod/locked-$name');
        await tap(find.byTooltip('解锁画面'));
        await tap(find.text('选集').first);
        await captureUi(t, key, 'panels/episodes-$name');
        await tap(find.byKey(const ValueKey('sheet-order')));
        expect(prefs.preferences.reverseOrder, true);
        await tap(find.byKey(const ValueKey('sheet-order')));
        await tap(find.byTooltip('关闭'));
        await tap(find.byTooltip('音量'));
        expect(find.byType(Slider), findsWidgets);
        await captureUi(t, key, 'vod/sound-$name');
        final slider = find.byKey(const ValueKey('fullscreen-volume'));
        expect(t.getSize(slider).height, greaterThan(t.getSize(slider).width));
        await t.tapAt(t.getCenter(slider));
        await t.pumpAndSettle();
        expect(volume, closeTo(.5, .05));
        await t.drag(slider, const Offset(0, -60));
        await t.pumpAndSettle();
        expect(volume, greaterThan(.7));
        await t.drag(slider, const Offset(0, 60));
        await t.pumpAndSettle();
        expect(volume, lessThan(.35));
        await t.tapAt(const Offset(25, 25));
        await t.pumpAndSettle();
        expect(slider, findsNothing);
        const zone = Offset(218, 135);
        await t.tapAt(zone);
        await t.pump(const Duration(milliseconds: 350));
        await t.pumpAndSettle();
        expect(find.textContaining('长按临时倍速'), findsOneWidget);
        await captureUi(t, key, 'fullscreen/gestures-$name');
        await t.tapAt(zone);
        await t.pump(const Duration(milliseconds: 350));
        await t.pumpAndSettle();
        final hold = await t.startGesture(zone);
        await t.pump(const Duration(milliseconds: 700));
        expect(adapters.single.speeds.last, 2);
        await hold.up();
        await t.pumpAndSettle();
        expect(adapters.single.speeds.last, 1);
        expect(c.speed, 1);
        await t.dragFrom(zone, const Offset(85, 0));
        await t.pumpAndSettle();
        expect(c.position, greaterThan(before));
        await c.seekByUser(before);
        await t.pumpAndSettle();
        await tap(find.byTooltip('退出全屏'));
        t.view.physicalSize = size;
        await t.pumpAndSettle();
        expect(c.position, before);
        expect(adapters.single.released, false);
        await snap('vod');
        if (size.width == 390) {
          expect(find.textContaining('纪录片'), findsWidgets);
          expect(find.text('9.3 分'), findsOneWidget);
        }
        Future<void> panel(String id) async {
          expect(t.takeException(), isNull);
          await captureUi(t, key, 'panels/$id-$name');
        }

        Future<void> back() async {
          await t.binding.handlePopRoute();
          await t.pumpAndSettle();
        }

        expect(find.text('跳过片头片尾'), findsNothing);
        expect(find.text('播放设置'), findsNothing);
        expect(find.text('选集'), findsOneWidget);
        if (size.width > size.height) {
          await tap(find.text('片源'));
          await captureUi(t, key, 'vod/rails-$name');
          expect(
            find.byKey(const ValueKey(('source-sheet', 's1', 'm1'))),
            findsOneWidget,
          );
        } else {
          await tap(find.text('全部 4 个'));
        }
        if (size.width > size.height) {
          openVodSources(
            t.element(find.byKey(const ValueKey('player-toggle'))),
            c,
          );
          await t.pumpAndSettle();
          await panel('sources');
          await back();
        } else {
          await panel('sources');
        }
        await tap(find.byKey(const ValueKey('vod-measure')));
        expect(find.textContaining(' ms'), findsNWidgets(4));
        expect(adapters, hasLength(1));
        if (size.width > size.height) {
          await tap(find.text('简介').last);
          await captureUi(t, key, 'vod/raili-$name');

          await tap(find.text('选集').last);
        } else {
          await back();
        }
        await c.saveSkipConfiguration(
          const SkipConfigEntry(enable: true, introTime: 90, outroTime: 120),
        );
        await t.pumpAndSettle();
        await tap(find.byKey(const ValueKey('player-prefs')));
        await panel('prefs');
        await tap(find.text('播放手势').last);
        await captureUi(t, key, 'vod/tips-$name');
        await back();
        await tap(find.text('画面比例').last);
        await captureUi(t, key, 'vod/aspect-$name');
        await tap(find.text('4 : 3'));
        expect(prefs.preferences.pictureMode, PictureMode.classic);
        expect(
          PlaybackPreferences.fromJson(prefs.preferences.toJson()).pictureMode,
          PictureMode.classic,
        );
        await tap(find.text('画面比例').last);
        await tap(find.text('适应屏幕'));
        expect(prefs.preferences.pictureMode, PictureMode.contain);
        await tap(find.byKey(const ValueKey('pref-auto-next')));
        expect(c.autoNextEnabled, false);
        await back();
        await tap(find.byKey(const ValueKey('player-prefs')));
        expect(
          t.widget<Switch>(find.byKey(const ValueKey('pref-auto-next'))).value,
          false,
        );
        await tap(find.byKey(const ValueKey('pref-auto-next')));
        await tap(find.byKey(const ValueKey('vod-skip')));
        await panel('skip');
        await tap(find.byKey(const ValueKey('intro-plus')));
        await tap(find.text('保存设置'));
        expect(c.skipConfiguration?.introTime, 95);
        await tap(find.byKey(const ValueKey('vod-skip')));
        expect(find.text('01:35'), findsOneWidget);
        await back();
        await back();
        await tap(find.byKey(const ValueKey('player-speed')));
        await panel('speed');
        await tap(find.text('1.5×'));
        expect(c.speed, 1.5);
        await tap(find.byKey(const ValueKey('player-speed')));
        await tap(find.text('1.0×'));
        expect(c.speed, 1.0);

        final toggle = find.byKey(const ValueKey('player-toggle'));
        final center = t.getCenter(toggle);
        for (final id in ['player-seek', 'player-next', 'player-speed']) {
          expect(
            t.getCenter(find.byKey(ValueKey(id))).dy,
            greaterThan(center.dy),
          );
        }
        if (size.width == 390) {
          await tap(find.byKey(const ValueKey('switch-s2-m2')));
          expect(c.media?.source, 's0');
          await tap(find.byKey(const ValueKey('switch-s1-m1')));
          expect(c.media?.source, 's1');
        }
        await t.drag(
          find.byKey(const ValueKey('player-details-scroll')),
          const Offset(0, -200),
        );
        await t.pumpAndSettle();
        expect(t.getCenter(toggle), center);
        await t.drag(
          find.byKey(const ValueKey('player-details-scroll')),
          const Offset(0, 500),
        );
        await t.pumpAndSettle();
        adapters.last.emitFailure(
          const MediaFailure(kind: MediaFailureKind.network, message: '中断'),
        );
        await t.pumpAndSettle();
        await snap('error');
        await tap(find.text('重试'));
        await tap(find.byKey(const ValueKey('player-back')));
        await snap('detail');
        await t.pumpWidget(const SizedBox());
        await t.pumpAndSettle();
      });
    }
  }
}

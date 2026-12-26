import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:neweratv/app.dart';
import 'package:neweratv/core/network/api_transport.dart';
import 'package:neweratv/core/theme/app_theme.dart';
import 'package:neweratv/core/theme/theme_mode_controller.dart';
import 'package:neweratv/features/admin/data/admin_api.dart';
import 'package:neweratv/features/admin/domain/admin_controller.dart';
import 'package:neweratv/features/admin/ui/admin_shell_page.dart';
import 'package:neweratv/features/calendar/data/calendar_models.dart';
import 'package:neweratv/features/calendar/domain/beijing_clock.dart';
import 'package:neweratv/features/calendar/domain/calendar_controller.dart';
import 'package:neweratv/features/discovery/data/discovery_api.dart';
import 'package:neweratv/features/discovery/domain/discovery_controller.dart';
import 'package:neweratv/features/discovery/ui/scene_art.dart';
import 'package:neweratv/features/discovery/ui/spotlight.dart';
import 'package:neweratv/features/live/domain/live_controller.dart';
import 'package:neweratv/features/local/data/local_repository.dart';
import 'package:neweratv/features/local/domain/local_space_controller.dart';
import 'package:neweratv/features/local/domain/subscription_fetcher.dart';
import 'package:neweratv/features/playback/data/playback_models.dart';
import 'package:neweratv/features/playback/data/playback_preferences.dart';
import 'package:neweratv/features/playback/domain/playback_controller.dart';
import 'package:neweratv/features/playback/domain/playback_preferences_controller.dart';
import 'package:neweratv/features/playback/ui/player_page.dart';
import 'package:neweratv/features/profile/data/personal_models.dart';
import 'package:neweratv/features/profile/data/personal_repository.dart';
import 'package:neweratv/features/profile/domain/personal_controller.dart';
import 'package:neweratv/features/search/domain/search_controller.dart';
import 'package:neweratv/features/session/data/auth_api.dart';
import 'package:neweratv/features/session/domain/session_controller.dart';
import 'package:neweratv/features/session/models/session_snapshot.dart';
import 'package:neweratv/features/shell/app_shell.dart';
import 'package:neweratv/features/shell/workspace.dart';

import '../support/admin_navigation.dart';
import '../support/fake_transport.dart' show FakeTransport;
import '../support/media_fixtures.dart' show FakeMediaAdapter, FnTestLoader;
import '../support/session_fixtures.dart';
import '../support/ui_capture.dart';

const _boundary = ValueKey('review-capture-root');
Future<void> _capture(WidgetTester t, String name) async {
  await t.pumpAndSettle();
  expect(t.takeException(), isNull, reason: name);
  if (!uiCaptureEnabled) return;
  // pumpAndSettle 不等待引擎异步解码图片，取证前显式预热本地场景。
  final context = t.element(find.byType(Scaffold).first);
  await t.runAsync(
    () => Future.wait([
      for (final name in scenes)
        precacheImage(AssetImage('assets/scenes/$name.png'), context),
    ]),
  );
  await t.pumpAndSettle();
  await captureUi(t, _boundary, 'overview/$name');
}

class _ReviewSession extends SessionController {
  _ReviewSession(AuthApi api) : super(authApi: api);
  @override
  bool get isAuthenticated => true;
  @override
  SessionSnapshot get snapshot => const SessionSnapshot(
    siteId: 'review',
    loggedIn: true,
    cookie: testSessionCookie,
    baseUrl: 'https://review.invalid',
    capabilities: UserCapabilities(
      role: UserRole.owner,
      enabledApis: {},
      canAccessAdmin: true,
    ),
  );
}

// 验证画面布局的静态测试帧；不用于证明解码、播放或站点可用。
class _Still extends FakeMediaAdapter {
  _Still() : super(duration: const Duration(minutes: 45));
  @override
  Widget get surface => Image.asset(
    'assets/scenes/train.png',
    fit: BoxFit.cover,
    width: double.infinity,
    height: double.infinity,
  );
}

const titles = ['潮汐来信', '雪线以北', '落日列车', '海岛夜航'];
final site = Uri.parse('https://review.invalid');
final transport = FakeTransport(
  handler: (req, _) async {
    final body = req.url.path == '/api/admin/config'
        ? {
            'Role': 'owner',
            'Actor': 'review',
            'Version': '1',
            'Config': {
              'AdminPermissions': [],
              'SiteConfig': {
                'SiteName': '家庭影院',
                'Announcement': '',
                'EnableRegister': true,
                'FluidSearch': true,
                'SearchDownstreamMaxPage': 5,
                'SiteInterfaceCacheTime': 1800,
                'DoubanProxyType': 'direct',
                'DoubanProxy': '',
                'DoubanImageProxyType': 'server',
                'DoubanImageProxy': '',
                'EnableWebLive': true,
                'DisableYellowFilter': false,
              },
            },
          }
        : {
            'list': [
              for (final (i, title) in titles.indexed)
                {'title': title, 'id': '$i', 'year': '2024'},
            ],
          };
    return ApiResponse(
      statusCode: 200,
      headers: const {},
      body: jsonEncode(body),
    );
  },
);
CalendarController<T> calendar<T>() => CalendarController<T>(
  load: () async => throw CalendarHttpException(503),
  clock: BeijingClock(() => DateTime.utc(2026, 12, 23)),
  scheduler: (_, _) {},
);
PersonalController personal() => PersonalController(
  repository: InMemoryPersonalRepository(),
  spaceKey: 'local',
  accountId: 'local',
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadUiFonts);
  for (final width in [360, 820, 1440, 1920]) {
    testWidgets('夜幕首页与首启 $width', (t) async {
      t.view.physicalSize = Size(width.toDouble(), width == 360 ? 800 : 900);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final data = personal();
      for (final (i, title) in titles.indexed) {
        await data.upsertRecord(
          PlayRecordEntry(
            key: 's+$i',
            title: title,
            sourceName: '灯塔',
            cover: '',
            year: ['2026', '2025', '2024', '2026'][i],
            index: [3, 1, 5, 2][i],
            totalEpisodes: 12,
            playTime: [18, 32, 9, 23][i] * 60,
            totalTime: 2700,
            saveTime: 4 - i,
            searchTitle: title,
          ),
        );
      }
      await t.pumpWidget(
        RepaintBoundary(
          key: _boundary,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: AppTheme.dark(),
            home: AppShell(
              themeController: ThemeModeController(),
              sessionController: _ReviewSession(AuthApi(transport)),
              localSpaceController: LocalSpaceController(
                fetcher: HttpSubscriptionFetcher(transport),
                repository: InMemoryLocalRepository(),
              ),
              personalController: data,
              discoveryController: DiscoveryController(
                api: DiscoveryApi(transport, site),
                siteId: 'review',
              ),
              animeCalendarController: calendar<AnimeLoad>(),
              bangumiCalendarController: calendar<BangumiLoad>(),
              searchController: SearchCoordinator(
                sourcesResolver: () => [],
                cookieResolver: () => null,
              ),
              liveController: LiveController(
                adapterFactory: _Still.new,
                cookieResolver: () => null,
              ),
            ),
          ),
        ),
      );
      await _capture(t, 'home-$width');
      expect(t.getSize(find.byType(Spotlight)).width, greaterThan(width * .75));
      expect(find.byType(ResumeCard), findsNWidgets(2));
      final rect = t.getRect(find.byType(Spotlight));
      final wide = width > 900;
      expect(rect.top, wide ? 82 : 68);
      expect(rect.height, wide ? 355 : 300);
      expect(rect.left, wide ? 28 : 18);
      final cards = find.byType(ResumeCard);
      final firstRow = cards.evaluate().where(
        (e) =>
            t.getTopLeft(find.byWidget(e.widget)).dy ==
            t.getTopLeft(cards.first).dy,
      );
      expect(firstRow.length, 2);
      expect(
        t.getTopLeft(find.byType(Spotlight)).dy,
        lessThan(t.getTopLeft(find.text('继续播放')).dy),
      );
      await t.pumpWidget(
        const RepaintBoundary(key: _boundary, child: NewEraTVApp()),
      );
      await _capture(t, 'guest-$width');
      expect(find.text('连接站点'), findsOneWidget);
      expect(find.text('继续播放'), findsNothing);
      for (final page in ['片库', '搜索', '直播', '设置', '我的']) {
        await t.tap(find.bySemanticsLabel('$page导航项').first);
        await t.pumpAndSettle();
        expect(t.takeException(), isNull, reason: '$width $page');
        if (width == 360 || width == 1440) await _capture(t, '$page-$width');
      }
    });
  }
  for (final width in [360, 1440]) {
    testWidgets('选集工作区与后台 $width', (t) async {
      t.view.physicalSize = Size(width.toDouble(), width == 360 ? 800 : 900);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final controller = PlaybackController(
        personal: personal(),
        preferences: PlaybackPreferencesController(
          repository: InMemoryPlaybackPreferencesRepository(),
          spaceKey: 'local',
        ),
        adapterFactory: _Still.new,
        loader: FnTestLoader(
          (target) async => PlaybackMedia(
            source: target.source,
            id: '1',
            title: target.title,
            sourceName: '海湾',
            year: '2024',
            poster: '',
            desc: '这班列车只在日落时停靠。',
            episodes: List.filled(12, 'fixture'),
            episodeTitles: List.generate(12, (i) => '第 ${i + 1} 集'),
          ),
        ),
        sourceCandidates: (title, _) => [
          PlaybackTarget(
            source: 's',
            sourceName: '灯塔',
            id: '2',
            title: title,
            searchTitle: title,
          ),
        ],
      );
      await controller.open(
        const PlaybackTarget(
          source: 'b',
          id: '1',
          title: '落日列车',
          episode: 6,
          searchTitle: '落日列车',
        ),
      );
      await t.pumpWidget(
        RepaintBoundary(
          key: _boundary,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: AppTheme.dark(),
            home: WorkspaceNavigation(
              navigate: (_, _) {},
              account: '站长',
              child: PlayerPage(controller: controller),
            ),
          ),
        ),
      );
      await _capture(t, 'player-$width');
      expect(find.text('选集'), findsNWidgets(2));
      await t.pumpWidget(const SizedBox());
      await controller.close();
      final admin = AdminController(
        api: AdminApi(transport, site),
        cookieResolver: () => null,
        roleResolver: () => UserRole.owner,
        actorResolver: () => 'review',
      );
      await t.pumpWidget(
        RepaintBoundary(
          key: _boundary,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: AppTheme.dark(),
            home: WorkspaceNavigation(
              navigate: (_, _) {},
              account: '站长',
              child: AdminShellPage(controller: admin),
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
      await openAdminForm(t, 'site');
      await _capture(t, 'admin-$width');
      expect(find.byKey(const ValueKey('admin-site-name')), findsOneWidget);
    });
  }
}

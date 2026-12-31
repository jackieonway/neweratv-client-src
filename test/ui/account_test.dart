import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:neweratv/core/navigation/app_destination.dart';
import 'package:neweratv/core/network/api_transport.dart';
import 'package:neweratv/core/theme/player_v2.dart';
import 'package:neweratv/core/theme/theme_mode_controller.dart';
import 'package:neweratv/features/calendar/data/calendar_models.dart';
import 'package:neweratv/features/calendar/domain/beijing_clock.dart';
import 'package:neweratv/features/calendar/domain/calendar_controller.dart';
import 'package:neweratv/features/discovery/data/discovery_api.dart';
import 'package:neweratv/features/discovery/data/discovery_models.dart';
import 'package:neweratv/features/discovery/domain/discovery_controller.dart';
import 'package:neweratv/features/discovery/ui/home_page.dart';
import 'package:neweratv/features/discovery/ui/library_page.dart';
import 'package:neweratv/features/playback/data/playback_models.dart';
import 'package:neweratv/features/playback/data/playback_preferences.dart';
import 'package:neweratv/features/playback/domain/playback_preferences_controller.dart';
import 'package:neweratv/features/playback/ui/vod_recommendations.dart';
import 'package:neweratv/features/profile/data/personal_models.dart';
import 'package:neweratv/features/profile/data/personal_repository.dart';
import 'package:neweratv/features/profile/domain/personal_controller.dart';
import 'package:neweratv/features/profile/ui/personal_data_page.dart';
import 'package:neweratv/features/session/data/auth_api.dart';
import 'package:neweratv/features/session/data/session_store.dart';
import 'package:neweratv/features/session/devices/device_sessions_api.dart';
import 'package:neweratv/features/session/devices/device_sessions_page.dart';
import 'package:neweratv/features/session/domain/session_controller.dart';
import 'package:neweratv/features/session/ui/account_page.dart';
import 'package:neweratv/features/settings/settings_page.dart';
import 'package:neweratv/features/shell/player_navigation.dart';
import 'package:neweratv/features/shell/workspace.dart';

import '../support/account_transport.dart' show AccountTransport;
import '../support/fake_transport.dart' show FakeTransport;
import '../support/ui_capture.dart';

class _Picks extends DiscoveryController {
  _Picks()
    : super(
        siteId: 'fixture',
        api: DiscoveryApi(
          FakeTransport(handler: (_, _) async => throw StateError('禁止联网')),
          Uri.parse('https://example.invalid'),
        ),
      );
  @override
  List<DiscoveryItem> get featured => [
    for (final t in ['山海之间', '潮汐来信', '城市脉搏', '蓝色海岸', '远方', '星河'])
      DiscoveryItem(
        id: t,
        sourceId: 'provider',
        title: t,
        poster: '',
        rate: '9.1',
        year: '2025',
        category: '电影',
      ),
  ];
  @override
  List<DiscoveryItem> shelf(HomeShelf row) => [
    for (final m in featured)
      DiscoveryItem(
        id: m.id,
        title: m.title,
        poster: '',
        rate: m.rate,
        year: m.year,
        category: row.label,
      ),
  ];
  @override
  Future<void> loadShelf(HomeShelf row, {bool refresh = false}) async {}
  @override
  List<DiscoveryItem> get items => [...featured, ...featured];
  @override
  Future<void> loadFeatured({bool forceNetwork = false}) async {}
  @override
  Future<void> loadPage({
    bool refresh = false,
    bool forceNetwork = false,
  }) async {}
}

void main() {
  testWidgets('片库和相关推荐以真实片源进入详情，不经过搜索页', (t) async {
    final picks = _Picks();
    addTearDown(picks.dispose);
    PlaybackTarget? target;
    bool stopped = false;
    Future<void> pump(Widget body) async {
      await t.pumpWidget(
        WorkspaceNavigation(
          account: '测试',
          navigate: (_, _) => fail('不应跳到搜索'),
          openDetail: (_, value) => target = value,
          child: MaterialApp(home: Scaffold(body: body)),
        ),
      );
      await t.pumpAndSettle();
    }

    await pump(LibraryPage(controller: picks, onSearch: (_) => fail('不应搜索')));
    await t.tap(find.text('山海之间').first);
    await t.pumpAndSettle();
    expect(target?.source, 'provider');
    expect(target?.id, '山海之间');
    await pump(
      VodRecommendations(
        discovery: picks,
        currentTitle: '山海之间',
        beforeSearch: () async {
          stopped = true;
          return true;
        },
      ),
    );
    await t.tap(find.text('潮汐来信').first);
    await t.pumpAndSettle();
    expect(stopped, true);
    expect(target?.id, '潮汐来信');
  });
  setUpAll(loadUiFonts);
  for (final size in uiSizes) {
    for (final day in [false, true]) {
      final name = '${size.width.toInt()}-${day ? 'day' : 'night'}';
      testWidgets('普通账号页面 $name', (t) async {
        t.view.devicePixelRatio = 1;
        t.view.physicalSize = size;
        addTearDown(t.view.reset);
        final key = GlobalKey();
        final personal = PersonalController(
          repository: InMemoryPersonalRepository(),
          spaceKey: 'fixture',
          accountId: 'fixture',
        );
        addTearDown(personal.dispose);
        final session = SessionController(
          authApi: AuthApi(
            AccountTransport(registerEnabled: true, role: 'user'),
          ),
          store: InMemorySessionStore(),
        );
        addTearDown(session.dispose);
        Future<void> snap(
          String state,
          Widget page, [
          AppDestination? dest,
        ]) async {
          await t.pumpWidget(
            RepaintBoundary(
              key: key,
              child: MaterialApp(
                debugShowCheckedModeBanner: false,
                theme: reviewTheme(day),
                builder: (context, child) => MediaQuery(
                  data: MediaQuery.of(context).copyWith(
                    padding: EdgeInsets.only(top: size.width == 390 ? 29 : 0),
                  ),
                  child: child!,
                ),
                home: Scaffold(
                  backgroundColor: PlayerPalette(day).background,
                  body: SafeArea(child: page),
                  bottomNavigationBar: dest == null
                      ? null
                      : PlayerNavigation(selected: dest, onSelect: (_) {}),
                ),
              ),
            ),
          );
          await t.pumpAndSettle();
          if (state == "guest") {
            await t.runAsync(() async {
              await precacheImage(
                const AssetImage("assets/brand/dawn-mark.png"),
                t.element(find.byType(MaterialApp)),
              );
            });
            await t.pumpAndSettle();
          }
          expect(t.takeException(), isNull);
          await captureUi(t, key, 'account/$state-$name');
        }

        String? query;
        final account = AccountPage(
          onSearch: (q) => query = q,
          controller: session,
          personalController: personal,
          openDevices: (_) {},
        );
        await snap('guest', account);
        await session.connect('https://demo.example');
        await snap('login', account);
        await t.ensureVisible(find.text("注册"));
        await t.pumpAndSettle();
        await t.tap(find.text('注册'));
        await t.pumpAndSettle();
        Scrollable.of(t.element(find.byType(Image).first)).position.jumpTo(0);
        await t.pumpAndSettle();
        expect(
          find.byKey(const ValueKey("account-register-button")),
          findsOneWidget,
        );
        await snap('register', account);
        await session.login('星海', 'fixture');
        final picks = _Picks();
        addTearDown(picks.dispose);
        for (final (i, m) in picks.featured.take(5).indexed) {
          final id = resourceKey('site', 'm$i');
          if (i < 4) {
            await personal.upsertRecord(
              PlayRecordEntry(
                key: id,
                title: m.title,
                sourceName: '晴空影视',
                cover: '',
                year: '2025',
                index: i + 1,
                totalEpisodes: 12,
                playTime: 120,
                totalTime: 600,
                saveTime: 1700000000 + i,
                searchTitle: m.title,
              ),
            );
          }

          await personal.addFavorite(
            FavoriteEntry(
              key: id,
              origin: i == 4 ? FavoriteOrigin.live : FavoriteOrigin.vod,
              title: m.title,
              sourceName: '晴空影视',
              year: '2025',
              cover: '',
              saveTime: 1700000000 + i,
            ),
          );
        }
        await snap('me', account, AppDestination.profile);
        expect(find.byIcon(Icons.settings_outlined), findsNothing);
        expect(find.text('账号与站点'), findsOneWidget);
        expect(find.text('设备管理'), findsOneWidget);
        expect(find.text('站点管理'), findsNothing);
        Future<void> tapText(String label) async {
          final f = find.text(label);
          await t.ensureVisible(f);
          await t.pumpAndSettle();
          await t.tap(f);
          await t.pumpAndSettle();
        }

        await tapText('搜索历史');
        await tapText('搜索影片');
        expect(query, '');
        await tapText('退出登录');
        expect(session.isAuthenticated, true);
        await captureUi(t, key, 'account/logout-$name');
        await tapText('取消');
        for (final section in PersonalSection.values) {
          await snap(
            section.name,
            PersonalDataPage(
              controller: personal,
              section: section,
              discovery: picks,
            ),
          );
        }
        final prefs = PlaybackPreferencesController(
          repository: InMemoryPlaybackPreferencesRepository(),
          spaceKey: 'ui',
        );
        await prefs.load();
        addTearDown(prefs.dispose);
        await snap(
          'settings',
          SettingsPage(
            themeController: ThemeModeController(
              initial: day ? ThemeMode.light : ThemeMode.dark,
            ),
            preferences: prefs,
          ),
          AppDestination.settings,
        );
        for (final label in ['账号与站点', '设备管理', '站点管理', '账号与服务', '更多播放设置']) {
          expect(find.text(label), findsNothing);
        }
        for (final label in ['外观', '点播设置', '直播设置', '关于 NewEraTV']) {
          expect(find.text(label), findsOneWidget);
        }
        await tapText('关于 NewEraTV');
        expect(find.text('版本 1.1.1'), findsOneWidget);
        expect(find.textContaining('电视直播'), findsOneWidget);
        expect(find.byType(AboutDialog), findsNothing);
        expect(find.text('View licenses'), findsNothing);
        expect(find.text('Close'), findsNothing);
        await captureUi(t, key, 'account/about-$name');
        await tapText('关闭');
        expect(find.byType(AlertDialog), findsNothing);
        final transport = FakeTransport(
          handler: (_, _) async => ApiResponse(
            statusCode: 200,
            headers: {'content-type': 'application/json'},
            body: jsonEncode({
              'sessions': [
                for (final (i, d) in ['Android', 'Windows', '平板'].indexed)
                  {
                    'id': 'd$i',
                    'device': d,
                    'browser': '客户端',
                    'current': i == 0,
                    'status': 'active',
                  },
              ],
              'has_more': false,
            }),
          ),
        );
        await snap(
          'devices',
          DeviceSessionsPage(
            api: DeviceSessionsApi(
              transport,
              Uri.parse('https://demo.example'),
            ),
            scope: session,
            cookie: () => session.snapshot?.cookie,
            logout: () async {},
          ),
        );
        await tapText('退出其他设备');
        await captureUi(t, key, 'account/revoke-$name');
        await tapText('取消');
        CalendarController<T> empty<T>() => CalendarController<T>(
          clock: BeijingClock(DateTime.now),
          load: () async => throw StateError('离线'),
          scheduler: (_, _) {},
        );
        await snap(
          'home',
          HomePage(
            controller: picks,
            personalController: personal,
            animeCalendarController: empty<AnimeLoad>(),
            bangumiCalendarController: empty<BangumiLoad>(),
            openSearch: () {},
            openLibrary: () {},
          ),
          AppDestination.home,
        );
        await snap(
          'library',
          LibraryPage(controller: picks, calendar: empty<AnimeLoad>()),
          AppDestination.library,
        );
      });
    }
  }
}

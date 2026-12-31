import 'package:flutter/material.dart';

import 'dart:async';

import 'core/app_name.dart';
import 'core/navigation/tv_navigation.dart';
import 'core/network/api_transport.dart';
import 'core/network/session_refresh_transport.dart';
import 'features/session/devices/device_sessions_api.dart';
import 'features/session/devices/device_sessions_page.dart';
import 'core/theme/app_theme.dart';
import 'core/theme/theme_mode_controller.dart';
import 'features/session/data/auth_api.dart';
import 'features/session/data/session_store.dart';
import 'features/calendar/data/calendar_api.dart';
import 'features/calendar/data/calendar_models.dart';
import 'features/calendar/domain/beijing_clock.dart';
import 'features/calendar/domain/calendar_controller.dart';
import 'features/discovery/data/discovery_api.dart';
import 'features/discovery/data/discovery_models.dart';
import 'features/discovery/domain/discovery_controller.dart';
import 'features/admin/data/admin_api.dart';
import 'features/admin/domain/admin_controller.dart';
import 'features/admin/ui/admin_shell_page.dart';
import 'features/live/data/live_api.dart';
import 'features/live/domain/live_controller.dart';
import 'features/playback/data/detail_api.dart';
import 'features/playback/data/playback_models.dart';
import 'features/playback/data/playback_preferences.dart';
import 'features/playback/data/preferences_api.dart';
import 'features/playback/data/video_player_adapter.dart';
import 'features/playback/data/linux_media_adapter.dart';
import 'features/live/data/desktop_live_adapter.dart';
import 'core/platform/app_platform.dart';
import 'features/playback/data/vod_filtering_adapter.dart';
import 'features/playback/domain/playback_controller.dart';
import 'features/playback/domain/playback_preferences_controller.dart';
import 'features/playback/ui/detail_page.dart';
import 'features/profile/data/personal_api.dart';
import 'features/profile/data/personal_repository.dart';
import 'features/profile/domain/personal_controller.dart';
import 'features/search/data/search_api.dart';
import 'features/search/domain/search_controller.dart';
import 'features/session/domain/session_controller.dart';
import 'features/session/models/session_snapshot.dart';
import 'features/shell/app_shell.dart';
import 'features/shell/workspace.dart';

/// 应用根部件。装配主题、主题控制器、会话控制器与顶层外壳，不含业务逻辑。
class NewEraTVApp extends StatefulWidget {
  const NewEraTVApp({
    super.key,
    this.playbackRepository,
    this.sessionController,
    this.themeModeStore,
    this.apiTransport,
    this.personalController,
    this.discoveryController,
    this.animeCalendarController,
    this.bangumiCalendarController,
    this.searchController,
  });

  /// 测试或入口可注入受控会话；缺省时用内存仓储，避免测试触发平台插件。
  final PlaybackPreferencesRepository? playbackRepository;
  final SessionController? sessionController;
  final ThemeModeStore? themeModeStore;
  final ApiTransport? apiTransport;
  final PersonalController? personalController;
  final DiscoveryController? discoveryController;
  final CalendarController<AnimeLoad>? animeCalendarController;
  final CalendarController<BangumiLoad>? bangumiCalendarController;
  final SearchCoordinator? searchController;

  @override
  State<NewEraTVApp> createState() => _NewEraTVAppState();
}

class _NewEraTVAppState extends State<NewEraTVApp> {
  late final SessionController _session;
  late final PersonalController _personal;
  late final DiscoveryController _discovery;
  late final CalendarController<AnimeLoad> _animeCalendar;
  late final CalendarController<BangumiLoad> _bangumiCalendar;
  late final SearchCoordinator _search;
  late final PlaybackPreferencesController _playbackPrefs;
  late final LiveController _live;
  late final AppLifecycleListener _liveLifecycle;
  late final bool _ownsSession;
  late final bool _ownsPersonal;
  late final bool _ownsDiscovery;
  late final bool _ownsAnimeCalendar;
  late final bool _ownsBangumiCalendar;
  late final bool _ownsSearch;
  CalendarApi? _calendarApi;
  String? _calendarCookie;
  String _calendarSignature = '';
  late final BeijingClock _calendarClock;
  late final ApiTransport _transport;
  final _shellKey = GlobalKey<AppShellState>();
  late final ThemeModeController _themeController;

  @override
  void initState() {
    super.initState();
    _themeController = ThemeModeController(store: widget.themeModeStore);
    unawaited(_themeController.restore());
    final transport = widget.apiTransport ?? HttpApiTransport();
    final sessionProvided = widget.sessionController;
    _ownsSession = sessionProvided == null;
    _session =
        sessionProvided ??
        SessionController(
          authApi: AuthApi(transport),
          store: InMemorySessionStore(),
        );
    // 业务请求可续期一次。AuthApi 直接使用底层传输，避免递归刷新。
    _transport = SessionRefreshTransport(
      inner: transport,
      refresher: _session.refreshSessionCookie,
      isCurrent: (url, cookie) =>
          _session.isAuthenticated &&
          url.origin == _session.base?.origin &&
          cookie == _session.snapshot?.cookie,
    );

    final personalProvided = widget.personalController;
    _ownsPersonal = personalProvided == null;
    _personal =
        personalProvided ??
        PersonalController(
          repository: InMemoryPersonalRepository(),
          spaceKey: 'guest',
          accountId: 'guest',
          onUnauthorized: _session.handleUnauthorized,
        );
    final discoveryProvided = widget.discoveryController;
    _ownsDiscovery = discoveryProvided == null;
    _discovery =
        discoveryProvided ??
        DiscoveryController(
          siteId: 'guest',
          customCategories: const <MediaCategory>[],
        );

    final clock = BeijingClock(() => DateTime.now().toUtc());
    _calendarClock = clock;
    final animeProvided = widget.animeCalendarController;
    _ownsAnimeCalendar = animeProvided == null;
    _animeCalendar =
        animeProvided ??
        CalendarController<AnimeLoad>(
          load: () => _loadCalendar(
            () => _calendarApi?.loadAnime(cookie: _calendarCookie),
          ),
          clock: clock,
        );
    final bangumiProvided = widget.bangumiCalendarController;
    _ownsBangumiCalendar = bangumiProvided == null;
    _bangumiCalendar =
        bangumiProvided ??
        CalendarController<BangumiLoad>(
          load: () => _loadCalendar(
            () => _calendarApi?.loadBangumi(cookie: _calendarCookie),
          ),
          clock: clock,
        );

    final searchProvided = widget.searchController;
    _ownsSearch = searchProvided == null;
    _search =
        searchProvided ??
        SearchCoordinator(cookieResolver: () => _session.snapshot?.cookie);

    _session.addListener(_syncPersonalBinding);
    _playbackPrefs = PlaybackPreferencesController(
      repository:
          widget.playbackRepository ?? InMemoryPlaybackPreferencesRepository(),
      cookieResolver: () => _session.snapshot?.cookie,
      spaceKey: 'guest',
    );
    _live = LiveController(
      hlsTransport: _transport,
      monitorPlayback: true,
      adapterFactory: () =>
          AppPlatformInfo.current == AppPlatform.windows ||
              AppPlatformInfo.current == AppPlatform.linux
          ? DesktopLiveAdapter()
          : VideoPlayerMediaAdapter(),
      personal: _personal,
      cookieResolver: () => _session.snapshot?.cookie,
      proxyBaseResolver: () => _session.base,
      initialPlaybackMode: _playbackPrefs.preferences.livePlaybackMode,
    );
    _playbackPrefs.addListener(_syncLiveRecoveryPreference);
    _liveLifecycle = AppLifecycleListener(
      onPause: () => _live.setForeground(false),
      onResume: () {
        _live.setForeground(true);
        unawaited(_personal.refresh());
      },
    );
    _syncPersonalBinding();
  }

  String? _activeSpace;
  void _syncPersonalBinding() {
    final session = _session.isAuthenticated ? _session.snapshot : null;
    if (session != null && session.loggedIn && session.hasCookie) {
      final base = _session.base;
      _personal.setApi(base == null ? null : PersonalApi(_transport, base));
      _personal.bind(
        spaceKey:
            'site:${session.siteId}:${Uri.encodeComponent(session.username ?? '')}',
        accountId: session.username ?? 'unknown',
        cookie: session.cookie,
      );
    } else {
      _personal.setApi(null);
      _personal.bind(spaceKey: 'guest', accountId: 'guest', cookie: null);
    }

    final changed = _activeSpace != _personal.spaceKey;
    if (changed) {
      _activeSpace = _personal.spaceKey;
      unawaited(_personal.startAutoSync());
    }
    final base = session == null ? null : _session.base;
    final config = base == null ? null : _session.config;
    _discovery.bind(
      api: base == null
          ? null
          : DiscoveryApi(
              _transport,
              base,
              cookie: session?.cookie,
              imageProxy: config?.publicConfig.doubanImageProxy ?? '',
            ),
      siteId: _personal.spaceKey,
      customCategories: (config?.publicConfig.customCategories ?? const [])
          .map(
            (item) => MediaCategory(
              key: 'custom-${item.name}',
              label: item.name,
              type: item.type,
              query: item.query,
              custom: true,
            ),
          )
          .toList(),
      proxyType: config?.publicConfig.doubanImageProxyType ?? '',
    );

    // 日历绑定：签名（站点+Cookie）变化才刷新，避免重复请求。
    final calendarApi = base == null
        ? null
        : CalendarApi(_transport, base, _calendarClock);
    final cookie = session?.cookie;
    final signature = '${base?.toString() ?? 'guest'}|${cookie ?? ''}';
    _calendarApi = calendarApi;
    _calendarCookie = cookie;
    if (signature != _calendarSignature) {
      _calendarSignature = signature;
      unawaited(_animeCalendar.refresh());
      unawaited(_bangumiCalendar.refresh());
    }

    _search.siteApi = base == null ? null : SearchApi(_transport, base);
    if (changed) {
      // 账号或站点变化时清空旧结果。
      _search.clear();
    }

    // 播放偏好绑定：仅去广告开关在站点模式同步 /api/user/preferences。
    final prefsSpaceKey = _personal.spaceKey;
    _playbackPrefs.bind(
      nextSpaceKey: prefsSpaceKey,
      nextApi: base == null ? null : PreferencesApi(_transport, base),
    );
    if (!_playbackPrefs.loaded) {
      unawaited(_playbackPrefs.load());
    }

    _live.api = base == null ? null : LiveApi(_transport, base);
    if (changed) _live.reset();
  }

  /// 无站点/未登录时 api 为 null：抛鉴权异常走「登录后可查看」分支。
  Future<CalendarResult<T>> _loadCalendar<T extends CalendarLoad>(
    Future<T>? Function() request,
  ) async {
    final future = request();
    if (future == null) throw CalendarHttpException(401);
    final value = await future;
    return CalendarResult<T>(
      value: value,
      week: value.week,
      deadline: value.deadline,
    );
  }

  void _syncLiveRecoveryPreference() {
    _live.setAutoReconnect(_playbackPrefs.preferences.liveAutoReconnect);
    _live.setGlobalPlaybackMode(_playbackPrefs.preferences.livePlaybackMode);
  }

  @override
  void dispose() {
    _session.removeListener(_syncPersonalBinding);
    if (_ownsSession) _session.dispose();
    _personal.stopAutoSync();
    if (_ownsPersonal) _personal.dispose();
    if (_ownsDiscovery) _discovery.dispose();
    if (_ownsAnimeCalendar) _animeCalendar.dispose();
    if (_ownsBangumiCalendar) _bangumiCalendar.dispose();
    if (_ownsSearch) _search.dispose();
    _playbackPrefs.removeListener(_syncLiveRecoveryPreference);
    _liveLifecycle.dispose();
    unawaited(_live.close());
    _playbackPrefs.dispose();
    _themeController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _themeController,
      builder: (context, _) => MaterialApp(
        title: AppName.fallback,
        debugShowCheckedModeBanner: false,
        theme: AppTheme.light(),
        darkTheme: AppTheme.dark(),
        themeMode: _themeController.mode,
        builder: (context, child) => ListenableBuilder(
          listenable: _session,
          child: child,
          builder: (context, navigator) => WorkspaceNavigation(
            openDetail: (ctx, target) =>
                _openPlayback(ctx, target, autoPlay: false),
            account: _session.snapshot?.capabilities.role.label ?? '登录',
            navigate: (dest, query) =>
                _shellKey.currentState?.navigate(dest, query),
            child: AppName(
              name: AppName.resolve(_session.activeSiteName),
              child: AppPlatformInfo.isTvLikely
                  ? TvNavigation(child: navigator!)
                  : navigator!,
            ),
          ),
        ),
        home: AppShell(
          key: _shellKey,
          preferences: _playbackPrefs,
          themeController: _themeController,
          sessionController: _session,
          personalController: _personal,
          discoveryController: _discovery,
          animeCalendarController: _animeCalendar,
          bangumiCalendarController: _bangumiCalendar,
          searchController: _search,
          liveController: _live,
          playbackLauncher: _openPlayback,
          adminLauncher: _openAdmin,
          canOpenDevices: _canOpenDevices,
          devicesLauncher: _openDevices,
        ),
      ),
    );
  }

  /// 打开详情/播放路由：每次打开创建独立的站点详情控制器。
  void _openPlayback(
    BuildContext context,
    PlaybackTarget target, {
    bool autoPlay = true,
  }) {
    final playbackScope = _personal.spaceKey;
    final playbackSite = _session.base;
    bool isPlaybackScopeCurrent() =>
        mounted &&
        _session.base == playbackSite &&
        playbackScope == _personal.spaceKey &&
        _session.isAuthenticated;
    void onPlaybackUnauthorized() {
      if (isPlaybackScopeCurrent()) _session.handleUnauthorized();
    }

    final base = playbackSite;
    final loader = SiteDetailLoader(
      base == null ? null : DetailApi(_transport, base),
      () => isPlaybackScopeCurrent() ? _session.snapshot?.cookie : null,
      onUnauthorized: onPlaybackUnauthorized,
    );
    final controller = PlaybackController(
      loader: loader,
      canWriteProgress: isPlaybackScopeCurrent,
      lookupSourceCandidates: (title) async {
        if (playbackSite == null || !isPlaybackScopeCurrent()) {
          return const [];
        }
        if (target.alternatives != null && title == target.title) {
          return [target, ...target.alternatives!];
        }
        final results = await SearchApi(
          _transport,
          playbackSite,
        ).aggregate(title, _session.snapshot?.cookie);
        if (!isPlaybackScopeCurrent()) return const [];
        return results
            .map((item) => PlaybackTarget.fromResult(item, searchTitle: title))
            .toList(growable: false);
      },
      personal: _personal,
      adapterFactory: () => VodFilteringAdapter(
        AppPlatformInfo.current == AppPlatform.linux
            ? LinuxMediaAdapter()
            : VideoPlayerMediaAdapter(),
        enabled: () =>
            isPlaybackScopeCurrent() &&
            _playbackPrefs.preferences.blockAdEnabled == true,
      ),
      preferences: _playbackPrefs,
      onUnauthorized: onPlaybackUnauthorized,
      sourceCandidates: (title, excludeSource) => _search.results
          .where((item) => item.title == title && item.source != excludeSource)
          .map(
            (item) => PlaybackTarget.fromResult(
              item,
              searchTitle: _search.query.isEmpty ? title : _search.query,
            ),
          )
          .toList(),
    );
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => DetailPage(
          autoPlay: autoPlay,
          controller: controller,
          target: target,
          discovery: _discovery,
          scopeChanges: Listenable.merge([_session, _personal]),
          isScopeCurrent: isPlaybackScopeCurrent,
        ),
      ),
    );
  }

  bool _canOpenDevices() {
    final snapshot = _session.snapshot;
    return _session.isAuthenticated &&
        _personal.spaceKey.startsWith('site:') &&
        snapshot != null &&
        snapshot.hasCookie &&
        snapshot.capabilities.canUse(DeviceSessionsApi.path);
  }

  void _openDevices(BuildContext context) {
    final base = _session.base;
    if (base == null || !_canOpenDevices()) return;
    final key = _personal.spaceKey;
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => DeviceSessionsPage(
          api: DeviceSessionsApi(_transport, base),
          scope: Listenable.merge([_session, _personal]),
          cookie: () =>
              _session.base == base &&
                  _personal.spaceKey == key &&
                  _canOpenDevices()
              ? _session.snapshot?.cookie
              : null,
          logout: _session.logout,
        ),
      ),
    );
  }

  /// 打开管理后台：仅站点模式且 owner/admin 可进；控制器随路由释放。
  void _openAdmin(BuildContext context) {
    final base = _session.base;
    final snapshot = _session.snapshot;
    if (base == null ||
        snapshot == null ||
        !snapshot.loggedIn ||
        !snapshot.capabilities.canAccessAdmin) {
      return;
    }
    final scope = _personal.spaceKey;
    bool current() =>
        mounted &&
        _session.isAuthenticated &&
        (_session.snapshot?.capabilities.canAccessAdmin ?? false) &&
        _session.base == base &&
        _personal.spaceKey == scope;
    final controller = AdminController(
      api: AdminApi(_transport, base),
      cookieResolver: () => current() ? _session.snapshot?.cookie : null,
      actorResolver: () => current() ? (_session.snapshot?.username ?? '') : '',
      roleResolver: () => current()
          ? (_session.snapshot?.capabilities.role ?? UserRole.user)
          : UserRole.user,
    );
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => AdminShellPage(
          controller: controller,
          serverVersion: snapshot.serverVersion,
          scopeChanges: Listenable.merge([_session, _personal]),
        ),
      ),
    );
  }
}

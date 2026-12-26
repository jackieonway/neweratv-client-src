import '../../core/navigation/tv_navigation.dart';

import 'package:flutter/material.dart';

import '../../core/navigation/app_destination.dart';
import '../../core/navigation/responsive_layout.dart';
import 'workspace.dart';
import 'player_navigation.dart';
import '../../core/theme/theme_mode_controller.dart';
import '../calendar/data/calendar_models.dart';
import '../calendar/domain/calendar_controller.dart';
import '../discovery/domain/discovery_controller.dart';
import '../discovery/ui/home_page.dart';
import '../discovery/ui/library_page.dart';
import '../live/domain/live_controller.dart';
import '../live/ui/live_page.dart';
import '../live/ui/live_playback_back_scope.dart';
import '../local/domain/local_space_controller.dart';
import '../local/ui/local_space_page.dart';
import '../playback/playback_launcher.dart';
import '../playback/domain/playback_preferences_controller.dart';
import '../profile/domain/personal_controller.dart';
import '../search/domain/search_controller.dart';
import '../search/ui/search_page.dart';
import '../session/domain/session_controller.dart';
import '../session/models/session_snapshot.dart';
import '../local/data/space_mode.dart';
import '../session/ui/account_page.dart';
import '../settings/settings_page.dart';
import 'destination_header.dart';

/// 应用外壳：统一六入口与返回焦点。
/// ≤800 底栏；801–1100 窄侧栏；>1100 宽侧栏。焦点态与选中态分离。
class AppShell extends StatefulWidget {
  const AppShell({
    super.key,
    required this.themeController,
    required this.sessionController,
    required this.localSpaceController,
    required this.personalController,
    required this.discoveryController,
    required this.animeCalendarController,
    required this.bangumiCalendarController,
    required this.searchController,
    required this.liveController,
    this.preferences,
    this.playbackLauncher,
    this.adminLauncher,
    this.canOpenDevices,
    this.devicesLauncher,
  });

  final ThemeModeController themeController;
  final SessionController sessionController;
  final LocalSpaceController localSpaceController;
  final PersonalController personalController;
  final DiscoveryController discoveryController;
  final CalendarController<AnimeLoad> animeCalendarController;
  final CalendarController<BangumiLoad> bangumiCalendarController;
  final SearchCoordinator searchController;
  final LiveController liveController;
  final PlaybackPreferencesController? preferences;
  final PlaybackLauncher? playbackLauncher;

  /// 打开管理后台（账号页在 owner/admin 且站点模式显示入口）。
  final void Function(BuildContext context)? adminLauncher;
  final bool Function()? canOpenDevices;
  final ValueChanged<BuildContext>? devicesLauncher;

  @override
  State<AppShell> createState() => AppShellState();
}

class AppShellState extends State<AppShell> {
  AppDestination _selected = AppDestination.home;
  final _backTrail = <AppDestination>[];

  void navigate(AppDestination dest, String query) {
    if (dest == AppDestination.search && query.isNotEmpty) {
      _search(query);
    } else {
      _select(dest);
    }
  }

  void _select(AppDestination dest) {
    if (_selected == dest) return;
    setState(() {
      // 每个一级入口最多留一份，重复切换不会让返回栈无限增长。
      if (dest == AppDestination.home) {
        _backTrail.clear();
      } else {
        _backTrail.remove(dest);
        _backTrail.add(_selected);
      }
      _selected = dest;
    });
  }

  @override
  Widget build(BuildContext context) {
    return LivePlaybackBackScope(
      controller: widget.liveController,
      active: _selected == AppDestination.live,
      canLeaveLobby: _backTrail.isEmpty,
      onLeaveLobby: () {
        if (_backTrail.isNotEmpty) {
          setState(() => _selected = _backTrail.removeLast());
        }
      },
      child: ListenableBuilder(
        listenable: widget.sessionController,
        builder: (context, _) => LayoutBuilder(
          builder: (context, constraints) {
            final width = constraints.maxWidth;
            final layout = ResponsiveLayout.of(width);
            final content = _buildContent();
            if (_selected == AppDestination.profile &&
                !widget.sessionController.isAuthenticated) {
              return Scaffold(body: SafeArea(child: content));
            }

            if (TvNavigation.enabled(context)) {
              Widget page(bool playback) => Scaffold(
                body: SafeArea(
                  child: Row(
                    children: [
                      if (!playback)
                        SideNav(
                          selected: _selected,
                          onSelect: _select,
                          wide: width > 1100,
                        ),
                      Expanded(child: content),
                    ],
                  ),
                ),
              );
              if (_selected == AppDestination.live) {
                return ListenableBuilder(
                  listenable: widget.liveController,
                  builder: (context, _) =>
                      page(widget.liveController.inPlayback),
                );
              }
              return page(false);
            }
            if (_selected == AppDestination.search ||
                (_selected != AppDestination.live &&
                    widget.sessionController.isAuthenticated)) {
              return Scaffold(
                body: SafeArea(bottom: false, child: content),
                bottomNavigationBar: PlayerNavigation(
                  selected: _selected,
                  onSelect: _select,
                ),
              );
            }
            if (_selected == AppDestination.live) {
              return ListenableBuilder(
                listenable: widget.liveController,
                child: content,
                builder: (context, body) => Scaffold(
                  body: SafeArea(
                    bottom: widget.liveController.inPlayback,
                    child: body!,
                  ),
                  bottomNavigationBar: widget.liveController.inPlayback
                      ? null
                      : PlayerNavigation(
                          selected: _selected,
                          onSelect: _select,
                        ),
                ),
              );
            }
            if (layout == ShellLayout.compact) {
              return Scaffold(
                body: SafeArea(child: content),
                bottomNavigationBar: SafeArea(
                  child: BottomNav(selected: _selected, onSelect: _select),
                ),
              );
            }

            return Scaffold(
              body: SafeArea(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    SideNav(
                      selected: _selected,
                      onSelect: _select,
                      wide: layout == ShellLayout.wide,
                    ),
                    Expanded(child: content),
                  ],
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  Future<void> _search(String text) async {
    _select(AppDestination.search);
    if (!widget.sessionController.isAuthenticated) return;
    final query = text.trim();
    if (query.isEmpty) return;
    final personal = widget.personalController;
    final key = personal.spaceKey;
    final search = widget.searchController;
    await search.submit(query);
    if (mounted &&
        key == personal.spaceKey &&
        search.query == query &&
        search.results.isNotEmpty) {
      await personal.addHistory(query);
    }
  }

  Widget _loginPrompt(String title) => Center(
    child: SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.lock_outline_rounded, size: 40),
          const SizedBox(height: 14),
          Text(title, style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 18),
          FilledButton(
            onPressed: () => _select(AppDestination.profile),
            child: const Text('前往登录'),
          ),
        ],
      ),
    ),
  );

  Widget _buildContent() => ListenableBuilder(
    listenable: Listenable.merge([
      widget.sessionController,
      widget.localSpaceController,
    ]),
    builder: (context, _) {
      final authenticated = widget.sessionController.isAuthenticated;
      final local =
          authenticated &&
          widget.localSpaceController.mode == AppSpaceMode.local;
      final role = widget.sessionController.isAuthenticated
          ? widget.sessionController.snapshot?.capabilities.role.label
          : null;
      final canManage =
          !local &&
          role != null &&
          (widget.sessionController.snapshot?.capabilities.canAccessAdmin ??
              false);
      final openDevices = !local && widget.canOpenDevices?.call() == true
          ? widget.devicesLauncher
          : null;
      final page = switch (_selected) {
        AppDestination.home => HomePage(
          key: ValueKey(widget.discoveryController.siteId),
          connect: () =>
              _select(local ? AppDestination.search : AppDestination.profile),
          openSearch: authenticated
              ? () => _select(AppDestination.search)
              : null,
          openLibrary: authenticated
              ? () => _select(AppDestination.library)
              : null,
          onLive: (item) {
            _select(AppDestination.live);
            widget.liveController.openFavorite(item);
          },
          onSearch: _search,
          controller: widget.discoveryController,
          personalController: widget.personalController,
          animeCalendarController: widget.animeCalendarController,
          bangumiCalendarController: widget.bangumiCalendarController,
          playbackLauncher: widget.playbackLauncher,
        ),
        AppDestination.library =>
          !authenticated
              ? _loginPrompt('登录后浏览片库')
              : LibraryPage(
                  onSearch: _search,
                  calendar: widget.animeCalendarController,
                  controller: widget.discoveryController,
                ),
        AppDestination.search =>
          !authenticated
              ? _loginPrompt('登录后搜索影片')
              : SearchPage(
                  controller: widget.searchController,
                  discovery: widget.discoveryController,
                  personalController: widget.personalController,
                  playbackLauncher: widget.playbackLauncher,
                ),
        AppDestination.live =>
          !authenticated
              ? _loginPrompt('登录后观看直播')
              : ListenableBuilder(
                  listenable: Listenable.merge([widget.preferences]),
                  builder: (context, _) => LivePage(
                    controller: widget.liveController,
                    preferences: widget.preferences,
                    autoFullscreen:
                        widget.preferences?.preferences.autoFullscreen ?? false,
                  ),
                ),
        AppDestination.profile => AccountPage(
          discovery: widget.discoveryController,
          live: widget.liveController,
          openSettings: () => _select(AppDestination.settings),
          playbackLauncher: widget.playbackLauncher,
          onSearch: _search,
          onLive: (item) {
            _select(AppDestination.live);
            widget.liveController.openFavorite(item);
          },
          controller: widget.sessionController,
          personalController: widget.personalController,
          openAdmin: canManage ? widget.adminLauncher : null,
          openDevices: openDevices,
        ),
        AppDestination.settings => SettingsPage(
          openSpace: authenticated
              ? () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) =>
                        LocalSpacePage(controller: widget.localSpaceController),
                  ),
                )
              : null,
          preferences: widget.preferences,
          openAdmin: canManage ? widget.adminLauncher : null,
          openDevices: openDevices,
          openAccount: local ? null : () => _select(AppDestination.profile),
          themeController: widget.themeController,
        ),
      };
      if (authenticated ||
          _selected == AppDestination.profile ||
          _selected == AppDestination.settings) {
        return KeyedSubtree(
          key: ValueKey(widget.personalController.spaceKey),
          child: page,
        );
      }
      return DestinationHeader(
        title: _selected.label,
        account: role ?? '登录',
        onAccount: () => _select(AppDestination.profile),
        onSearch: _search,
        child: KeyedSubtree(
          key: ValueKey(widget.personalController.spaceKey),
          child: page,
        ),
      );
    },
  );
}

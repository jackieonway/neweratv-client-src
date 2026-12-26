import '../../core/navigation/tv_navigation.dart';

import 'package:neweratv/features/playback/playback_launcher.dart';
import 'package:flutter/material.dart';

import '../../core/navigation/app_destination.dart';
import '../../core/navigation/responsive_layout.dart';
import '../../core/theme/app_colors.dart';
import 'destination_header.dart';

/// 路由共享外壳。离开播放或编辑页时，先由页面完成进度补写或草稿确认。
class WorkspaceNavigation extends InheritedWidget {
  const WorkspaceNavigation({
    super.key,
    required super.child,
    required this.account,
    required this.navigate,
    this.openDetail,
  });
  final PlaybackLauncher? openDetail;
  final String account;
  final void Function(AppDestination, String) navigate;
  @override
  bool updateShouldNotify(WorkspaceNavigation oldWidget) =>
      openDetail != oldWidget.openDetail ||
      account != oldWidget.account ||
      navigate != oldWidget.navigate;
}

class WorkspaceFrame extends StatelessWidget {
  const WorkspaceFrame({
    super.key,
    required this.child,
    required this.title,
    required this.beforeExit,
    this.hideSearch = false,
    this.fullscreen = false,
  });
  final Widget child;
  final String title;
  final bool hideSearch, fullscreen;
  final Future<bool> Function() beforeExit;
  @override
  Widget build(BuildContext context) {
    final links = context
        .dependOnInheritedWidgetOfExactType<WorkspaceNavigation>();
    final layout = ResponsiveLayout.of(MediaQuery.sizeOf(context).width);
    if (links == null || layout == ShellLayout.compact || fullscreen) {
      return child;
    }
    Future<void> go(AppDestination dest, [String query = '']) async {
      if (!await beforeExit() || !context.mounted) return;
      Navigator.of(context).popUntil((route) => route.isFirst);
      links.navigate(dest, query);
    }

    return Material(
      color: Theme.of(context).scaffoldBackgroundColor,
      child: SafeArea(
        child: Row(
          children: [
            SideNav(
              selected: null,
              onSelect: go,
              wide: layout == ShellLayout.wide,
            ),
            Expanded(
              child: DestinationHeader(
                title: title,
                account: links.account,
                hideSearch: hideSearch,
                onAccount: () => go(AppDestination.profile),
                onSearch: (q) => go(AppDestination.search, q),
                child: child,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 底栏导航。选中态用暖橙图标+背景，焦点态用 3px 外环，二者独立。
class BottomNav extends StatelessWidget {
  const BottomNav({super.key, required this.selected, required this.onSelect});

  final AppDestination? selected;
  final ValueChanged<AppDestination> onSelect;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Container(
      decoration: BoxDecoration(
        color: theme.scaffoldBackgroundColor,
        border: Border(
          top: BorderSide(color: theme.colorScheme.outlineVariant),
        ),
      ),
      padding: const EdgeInsets.symmetric(vertical: 5, horizontal: 3),
      child: Row(
        children: [
          for (final dest in kAppDestinations)
            Expanded(
              child: _NavItem(
                dest: dest,
                selected: dest == selected,
                compact: true,
                onSelect: () => onSelect(dest),
              ),
            ),
        ],
      ),
    );
  }
}

class SideNav extends StatelessWidget {
  const SideNav({
    super.key,
    required this.selected,
    required this.onSelect,
    required this.wide,
  });

  final AppDestination? selected;
  final ValueChanged<AppDestination> onSelect;
  final bool wide;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    final width = MediaQuery.sizeOf(context).width >= 1700
        ? 142.0
        : ResponsiveLayout.railWidth(
            wide ? ShellLayout.wide : ShellLayout.narrow,
          );
    return Container(
      width: width,
      decoration: BoxDecoration(
        color: theme.scaffoldBackgroundColor,
        border: Border(
          right: BorderSide(color: theme.colorScheme.outlineVariant),
        ),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final preferredHeight = MediaQuery.sizeOf(context).width >= 1700
              ? 96.0
              : 78.0;
          final roomy =
              constraints.maxHeight >=
              (preferredHeight + 12) * kAppDestinations.length;
          final spacing = roomy ? 6.0 : 3.0;
          final itemHeight =
              (constraints.maxHeight / kAppDestinations.length - spacing * 2)
                  .clamp(ResponsiveLayout.minTouchTarget, preferredHeight);
          return Center(
            child: SingleChildScrollView(
              padding: EdgeInsets.symmetric(horizontal: wide ? 14 : 8),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (final dest in kAppDestinations)
                    Padding(
                      padding: EdgeInsets.symmetric(vertical: spacing),
                      child: _NavItem(
                        dest: dest,
                        selected: dest == selected,
                        compact: false,
                        height: itemHeight,
                        onSelect: () => onSelect(dest),
                      ),
                    ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

class _NavItem extends StatelessWidget {
  const _NavItem({
    required this.dest,
    required this.selected,
    required this.compact,
    required this.onSelect,
    this.height,
  });
  final AppDestination dest;
  final bool selected;
  final bool compact;
  final VoidCallback onSelect;
  final double? height;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final large = MediaQuery.sizeOf(context).width >= 1700;
    final ink = selected ? colors.primary : colors.onSurface;
    return Semantics(
      label: dest.semanticLabel,
      excludeSemantics: true,
      onTap: onSelect,
      selected: selected,
      button: true,
      child: Focus(
        canRequestFocus: false,
        child: Builder(
          builder: (context) {
            final focused =
                Focus.of(context).hasFocus && !TvNavigation.enabled(context);
            return ConstrainedBox(
              constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
              child: InkWell(
                autofocus: selected && TvNavigation.enabled(context),
                onTap: onSelect,
                borderRadius: BorderRadius.circular(12),
                child: Container(
                  width: double.infinity,
                  height: height ?? (compact ? 60 : (large ? 96 : 78)),
                  decoration: BoxDecoration(
                    color: selected ? colors.surfaceContainer : null,
                    borderRadius: BorderRadius.circular(12),
                    border: focused
                        ? Border.all(color: AppColors.focusRing, width: 3)
                        : null,
                  ),
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          dest.icon,
                          size: compact
                              ? 20
                              : large
                              ? 29
                              : 23,
                          color: ink,
                        ),
                        const SizedBox(height: 5),
                        Text(
                          dest.label,
                          style: TextStyle(
                            color: ink,
                            fontSize: compact
                                ? 14
                                : large
                                ? 21
                                : 15,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

import 'package:flutter/material.dart';

/// 底栏与侧栏共用六个一级入口。账号和站点管理归入「我的」。
enum AppDestination {
  home,
  library,
  search,
  live,
  profile,
  settings;

  String get label => switch (this) {
    AppDestination.home => '首页',
    AppDestination.library => '片库',
    AppDestination.search => '搜索',
    AppDestination.live => '直播',
    AppDestination.profile => '我的',
    AppDestination.settings => '设置',
  };

  IconData get icon => switch (this) {
    AppDestination.home => Icons.home_outlined,
    AppDestination.library => Icons.grid_view_outlined,
    AppDestination.search => Icons.search_rounded,
    AppDestination.live => Icons.live_tv_outlined,
    AppDestination.profile => Icons.person_outline,
    AppDestination.settings => Icons.tune,
  };

  String get semanticLabel => '$label导航项';
}

/// 有序列表，供底栏与侧栏共用，保证入口顺序一致。
const List<AppDestination> kAppDestinations = AppDestination.values;

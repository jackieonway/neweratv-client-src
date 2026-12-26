import 'package:flutter/material.dart';

import '../shell/section_placeholder.dart';

/// 首页占位：精选轮换、继续观看、分类推荐在阶段 6/7 接入。
class HomePlaceholder extends StatelessWidget {
  const HomePlaceholder({super.key});

  @override
  Widget build(BuildContext context) => const SectionPlaceholder(
    title: '首页',
    description: '精选、继续观看与分类推荐将在阶段 6（发现）、阶段 7（放送日历）接入真实数据。',
    icon: Icons.home_rounded,
  );
}

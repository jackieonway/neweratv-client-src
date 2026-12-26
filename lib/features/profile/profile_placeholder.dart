import 'package:flutter/material.dart';

import '../shell/section_placeholder.dart';

/// 我的占位：观看记录、点播/直播收藏、搜索历史在阶段 5 接入；管理入口在此收拢。
class ProfilePlaceholder extends StatelessWidget {
  const ProfilePlaceholder({super.key});

  @override
  Widget build(BuildContext context) => const SectionPlaceholder(
    title: '我的',
    description: '观看记录、点播收藏、直播收藏与搜索历史将在阶段 5 接入；管理后台入口在阶段 12 接入。',
    icon: Icons.person_rounded,
  );
}

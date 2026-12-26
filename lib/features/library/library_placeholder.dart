import 'package:flutter/material.dart';

import '../shell/section_placeholder.dart';

/// 片库占位：四类基础分类、自定义分类与周放送表在阶段 6/7 接入。
class LibraryPlaceholder extends StatelessWidget {
  const LibraryPlaceholder({super.key});

  @override
  Widget build(BuildContext context) => const SectionPlaceholder(
    title: '片库',
    description: '电影、剧集、动漫、综艺与自定义分类将在阶段 6/7 接入真实数据源。',
    icon: Icons.video_library_rounded,
  );
}

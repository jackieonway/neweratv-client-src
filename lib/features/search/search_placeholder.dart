import 'package:flutter/material.dart';

import '../shell/section_placeholder.dart';

/// 搜索占位：联想、历史、聚合与逐源搜索在阶段 8 接入。
class SearchPlaceholder extends StatelessWidget {
  const SearchPlaceholder({super.key});

  @override
  Widget build(BuildContext context) => const SectionPlaceholder(
    title: '搜索',
    description: '搜索建议、历史、聚合与逐源搜索将在阶段 8 接入，含 SSE 流式事件处理。',
    icon: Icons.search_rounded,
    showSkeleton: false,
  );
}

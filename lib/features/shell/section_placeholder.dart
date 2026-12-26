import 'package:flutter/material.dart';

import '../../core/navigation/responsive_layout.dart';
import '../../core/widgets/state_views.dart';

/// 阶段 2 的一级页占位：明确标注“待后续阶段接入”，不伪造数据、不放置无响应按钮。
/// 用响应式网格展示骨架卡片，验证四档宽度下的布局与溢出。
class SectionPlaceholder extends StatelessWidget {
  const SectionPlaceholder({
    super.key,
    required this.title,
    required this.description,
    required this.icon,
    this.showSkeleton = true,
  });

  final String title;
  final String description;
  final IconData icon;
  final bool showSkeleton;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final layout = ResponsiveLayout.of(constraints.maxWidth);
        final columns = ResponsiveLayout.gridColumns(layout);
        return SingleChildScrollView(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              AppEmptyView(icon: icon, title: title, message: description),
              if (showSkeleton) ...[
                const SizedBox(height: 8),
                GridView.builder(
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  itemCount: columns * 2,
                  gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: columns,
                    mainAxisSpacing: 12,
                    crossAxisSpacing: 12,
                    childAspectRatio: 1.5,
                  ),
                  itemBuilder: (context, index) => const _SkeletonCard(),
                ),
              ],
            ],
          ),
        );
      },
    );
  }
}

class _SkeletonCard extends StatelessWidget {
  const _SkeletonCard();

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(12),
      child: Container(
        color: Theme.of(context).colorScheme.surfaceContainerHighest
            .withValues(alpha: 0.5),
      ),
    );
  }
}

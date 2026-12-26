import 'package:neweratv/core/widgets/dawn_layout.dart';
import 'package:flutter/material.dart';

import '../../../core/widgets/state_views.dart';
import '../../../core/theme/player_v2.dart';
import '../../profile/domain/personal_controller.dart';

/// 旧站只有关键词，缺少日期的条目归到「更早」，不补造时间。
class SearchHistoryView extends StatelessWidget {
  const SearchHistoryView({
    super.key,
    required this.controller,
    this.onSearch,
    this.standalone = false,
    this.openSearch,
  });
  final bool standalone;
  final VoidCallback? openSearch;

  final PersonalController controller;
  final ValueChanged<String>? onSearch;

  Future<void> _clear(BuildContext context) async {
    final space = controller.spaceKey;
    final account = controller.accountId;
    final confirmed = await confirmAction(
      context,
      '清空搜索历史？',
      '所有搜索词将被删除，观看记录不受影响。',
      '确认清空',
    );
    if (!context.mounted ||
        confirmed != true ||
        controller.spaceKey != space ||
        controller.accountId != account) {
      return;
    }
    await _apply(context, controller.clearHistory);
  }

  Future<void> _apply(
    BuildContext context,
    Future<bool> Function() mutate,
  ) async {
    final ok = await mutate();
    if (context.mounted && !ok) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('搜索历史未更新，请重试')));
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: controller,
    builder: (context, _) {
      final snapshot = controller.snapshot;
      if (snapshot == null && controller.loadError != null) {
        return AppErrorView(message: '无法读取搜索历史', onRetry: controller.restore);
      }

      final history = snapshot?.history ?? const <String>[];
      final now = DateTime.now();
      final today = <String>[];
      final earlier = <String>[];
      for (final keyword in history) {
        final time = snapshot?.historySearchedAt[keyword];
        final date = time == null
            ? null
            : DateTime.fromMillisecondsSinceEpoch(time);
        (date != null && DateUtils.isSameDay(date, now) ? today : earlier).add(
          keyword,
        );
      }
      final p = PlayerPalette.of(context);
      final wide = MediaQuery.orientationOf(context) == Orientation.landscape;
      return SafeArea(
        child: Column(
          children: [
            Padding(
              padding: EdgeInsets.fromLTRB(
                wide ? 23 : 13,
                wide ? 19 : 14,
                wide ? 28 : 18,
                wide ? 19 : 5,
              ),
              child: Row(
                children: [
                  if (standalone)
                    IconButton(
                      tooltip: '返回',
                      onPressed: () => Navigator.pop(context),
                      icon: Icon(Icons.chevron_left, color: p.ink),
                    ),
                  Expanded(
                    child: Text(
                      standalone ? '搜索历史' : '',
                      style: TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 25,
                        color: p.ink,
                      ),
                    ),
                  ),
                  if (history.isNotEmpty)
                    TextButton(
                      style: TextButton.styleFrom(
                        backgroundColor: p.surface,
                        foregroundColor: p.ink,
                        minimumSize: const Size(54, 44),
                      ),
                      onPressed: controller.isBusy
                          ? null
                          : () => _clear(context),
                      child: Text(standalone ? '清空' : '清空搜索历史'),
                    ),
                ],
              ),
            ),
            Expanded(
              child: Align(
                alignment: Alignment.topCenter,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 650),
                  child: SingleChildScrollView(
                    padding: EdgeInsets.symmetric(horizontal: wide ? 28 : 18),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (history.isEmpty) const Text('暂无搜索历史'),
                        for (final (label, entries) in [
                          ('今天', today),
                          ('更早', earlier),
                        ])
                          if (entries.isNotEmpty) ...[
                            Padding(
                              padding: const EdgeInsets.only(
                                top: 22,
                                bottom: 14,
                              ),
                              child: Text(
                                label,
                                style: TextStyle(
                                  fontSize: 19,
                                  fontWeight: FontWeight.bold,
                                  color: p.ink,
                                ),
                              ),
                            ),
                            Material(
                              color: p.surface,
                              borderRadius: BorderRadius.circular(15),
                              child: Column(
                                children: [
                                  for (final keyword in entries)
                                    ListTile(
                                      key: ValueKey('recent-$keyword'),
                                      minLeadingWidth: 18,
                                      shape: Border(
                                        bottom: BorderSide(
                                          color: keyword == entries.last
                                              ? Colors.transparent
                                              : p.line,
                                        ),
                                      ),
                                      contentPadding:
                                          const EdgeInsets.symmetric(
                                            horizontal: 22,
                                          ),
                                      onTap: onSearch == null
                                          ? null
                                          : () => onSearch!(keyword),
                                      leading: Icon(
                                        Icons.search,
                                        color: p.muted,
                                        size: 18,
                                      ),
                                      title: Text(
                                        keyword,
                                        style: TextStyle(
                                          fontSize: 14,
                                          color: p.ink,
                                        ),
                                      ),
                                      trailing: IconButton(
                                        tooltip: '删除 $keyword',
                                        onPressed: controller.isBusy
                                            ? null
                                            : () => _apply(
                                                context,
                                                () => controller.removeHistory(
                                                  keyword,
                                                ),
                                              ),
                                        icon: Icon(
                                          Icons.close,
                                          color: p.muted,
                                          size: 18,
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          ],
                        if (standalone) const SizedBox(height: 12),
                        if (standalone)
                          FilledButton(
                            style: dawnAction(),
                            onPressed:
                                openSearch ?? () => Navigator.pop(context),
                            child: const Text('搜索影片'),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      );
    },
  );
}

import 'package:neweratv/features/discovery/data/discovery_models.dart';
import 'package:neweratv/features/shell/workspace.dart';
import 'package:flutter/material.dart';

import '../../../core/widgets/dawn_layout.dart';
import '../../playback/ui/vod_info.dart';
import 'dawn_poster.dart';
import '../../../core/widgets/state_views.dart';
import '../domain/discovery_controller.dart';
import 'discovery_widgets.dart';
import '../../calendar/data/calendar_models.dart';
import '../../calendar/domain/calendar_controller.dart';
import '../../calendar/ui/schedule_page.dart';

/// 片库：分类 + 组合筛选 + 分页。筛选状态保存在控制器，返回本页时保留。
class LibraryPage extends StatefulWidget {
  const LibraryPage({
    super.key,
    required this.controller,
    this.calendar,
    this.onSearch,
  });
  final CalendarController<AnimeLoad>? calendar;
  final ValueChanged<String>? onSearch;

  final DiscoveryController controller;

  @override
  State<LibraryPage> createState() => _LibraryPageState();
}

class _LibraryPageState extends State<LibraryPage> {
  final ScrollController _scroll = ScrollController();

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onChanged);
    _scroll.addListener(_onScroll);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (widget.controller.selected == null) {
        widget.controller.selectCategory(widget.controller.categories.first);
      } else {
        widget.controller.loadPage(refresh: true);
      }
    });
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onChanged);
    _scroll.dispose();
    super.dispose();
  }

  bool _resolving = false;
  Future<void> _detail(DiscoveryItem item) async {
    if (_resolving) return;
    final controller = widget.controller;
    final launch = context
        .getInheritedWidgetOfExactType<WorkspaceNavigation>()
        ?.openDetail;
    if (launch == null) {
      controller.emitFromRecommendation(item);
      widget.onSearch?.call(item.title);
      return;
    }
    _resolving = true;
    final site = controller.siteId;
    try {
      final target = await controller.resolveHome(item);
      if (!mounted ||
          site != controller.siteId ||
          ModalRoute.isCurrentOf(context) == false) {
        return;
      }
      if (target == null) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('暂无匹配的播放源')));
        return;
      }
      launch(context, target);
    } on Exception {
      if (mounted && site == controller.siteId) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('片源查询失败，请重试')));
      }
    } finally {
      _resolving = false;
    }
  }

  void _onChanged() {
    if (mounted) setState(() {});
  }

  void _onScroll() {
    if (_scroll.position.extentAfter < 240) {
      widget.controller.loadPage();
    }
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    return DawnPage(
      title: '片库',
      scroll: _scroll,
      narrow: false,
      action: widget.calendar != null && controller.api != null
          ? VodPill('放送表', () async {
              final calendar = widget.calendar!;
              final site = controller.siteId;
              final keyword = await Navigator.push<String>(
                context,
                MaterialPageRoute(
                  builder: (_) => SchedulePage(
                    controller: calendar,
                    api: controller.api,
                    proxyType: controller.proxyType,
                  ),
                ),
              );
              if (mounted && site == controller.siteId && keyword != null) {
                widget.onSearch?.call(keyword);
              }
            }, icon: Icons.calendar_month_outlined)
          : null,
      children: [
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            spacing: 8,
            children: [
              for (final category in controller.categories)
                VodPill(
                  category.label,
                  () => controller.selectCategory(category),
                  key: ValueKey('library-category-${category.key}'),
                  selected:
                      (controller.selected ?? controller.categories.firstOrNull)
                          ?.key ==
                      category.key,
                ),
            ],
          ),
        ),
        DawnSection(
          '热门${controller.selected?.label ?? controller.categories.firstOrNull?.label ?? ''}',
          action: _LibraryFilterBar(
            key: ValueKey(controller.selected?.key),
            filters: controller.facets,
            onApply: controller.applyFacets,
          ),
        ),
        const SizedBox(height: 12),
        if (controller.itemsError != null)
          SectionIssue(
            message: controller.itemsError!,
            onRetry: controller.refresh,
          )
        else if (controller.items.isEmpty && !controller.isItemsLoading)
          const AppEmptyView(title: '该分类暂无内容', icon: Icons.grid_view_rounded)
        else
          DawnGrid([
            for (final item in controller.items)
              DawnPoster(
                title: item.title,
                url: item.poster,
                caption: item.caption,
                api: controller.api,
                proxyType: controller.proxyType,
                tap: () => _detail(item),
              ),
          ]),
        if (controller.isItemsLoading)
          const Padding(
            padding: EdgeInsets.all(16),
            child: Center(child: CircularProgressIndicator()),
          ),
      ],
    );
  }
}

class _LibraryFilterBar extends StatelessWidget {
  const _LibraryFilterBar({
    super.key,
    required this.filters,
    required this.onApply,
  });

  final LibraryFilters filters;
  final ValueChanged<LibraryFilters> onApply;

  @override
  Widget build(BuildContext context) {
    final values = [
      filters.genre,
      filters.year,
      filters.region,
      switch (filters.sort) {
        'T' => '综合',
        'R' => '最新',
        'S' => '评分',
        _ => null,
      },
    ].nonNulls.join(' · ');
    return Align(
      alignment: Alignment.centerLeft,
      child: IconButton(
        icon: const Icon(Icons.tune),
        tooltip: values.isEmpty ? '组合筛选' : '筛选：$values',
        onPressed: () async {
          final result = await showDialog<LibraryFilters>(
            context: context,
            builder: (_) => _LibraryFilterDialog(filters: filters),
          );
          if (context.mounted && result != null) onApply(result);
        },
      ),
    );
  }
}

class _LibraryFilterDialog extends StatefulWidget {
  const _LibraryFilterDialog({required this.filters});
  final LibraryFilters filters;

  @override
  State<_LibraryFilterDialog> createState() => _LibraryFilterDialogState();
}

class _LibraryFilterDialogState extends State<_LibraryFilterDialog> {
  final _form = GlobalKey<FormState>();
  String? _genre, _year, _region, _sort;

  @override
  void initState() {
    super.initState();
    _sort = widget.filters.sort;
  }

  String? _value(String? raw) {
    final value = raw?.trim();
    return value == null || value.isEmpty ? null : value;
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('组合筛选'),
    scrollable: true,
    content: Form(
      key: _form,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextFormField(
            initialValue: widget.filters.genre,
            decoration: const InputDecoration(labelText: '类型（如科幻）'),
            onSaved: (v) => _genre = _value(v),
          ),
          TextFormField(
            initialValue: widget.filters.year,
            decoration: const InputDecoration(labelText: '年份'),
            keyboardType: TextInputType.number,
            validator: (v) =>
                _value(v) == null || RegExp(r'^\d{4}$').hasMatch(v!.trim())
                ? null
                : '请输入四位年份',
            onSaved: (v) => _year = _value(v),
          ),
          TextFormField(
            initialValue: widget.filters.region,
            decoration: const InputDecoration(labelText: '地区（如日本）'),
            onSaved: (v) => _region = _value(v),
          ),
          DropdownButtonFormField<String>(
            initialValue: _sort ?? '',
            decoration: const InputDecoration(labelText: '排序'),
            items: const [
              DropdownMenuItem(value: '', child: Text('默认')),
              DropdownMenuItem(value: 'T', child: Text('综合')),
              DropdownMenuItem(value: 'R', child: Text('最新')),
              DropdownMenuItem(value: 'S', child: Text('评分')),
            ],
            onChanged: (value) => _sort = _value(value),
          ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context, emptyLibraryFilters),
        child: const Text('清空'),
      ),
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('取消'),
      ),
      FilledButton(
        onPressed: () {
          if (!_form.currentState!.validate()) return;
          _form.currentState!.save();
          Navigator.pop(context, (
            genre: _genre,
            year: _year,
            region: _region,
            sort: _sort,
          ));
        },
        child: const Text('应用'),
      ),
    ],
  );
}

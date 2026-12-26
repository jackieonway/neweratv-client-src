import 'dart:async';

import 'package:flutter/material.dart';

import 'search_history_view.dart';
import '../../../core/theme/player_v2.dart';
import '../../discovery/domain/discovery_controller.dart';
import '../../../core/widgets/state_views.dart';
import '../../playback/playback_launcher.dart';
import '../../profile/domain/personal_controller.dart';
import '../domain/search_controller.dart';
import 'search_result_card.dart';

/// 双模式搜索页：站点模式走 SSE 聚合，本地模式直查订阅源。
/// 焦点在结果更新后保留；筛选与排序不重新请求。
class SearchPage extends StatefulWidget {
  const SearchPage({
    super.key,
    required this.controller,
    required this.personalController,
    this.playbackLauncher,
    this.discovery,
  });

  final SearchCoordinator controller;
  final PersonalController personalController;
  final PlaybackLauncher? playbackLauncher;
  final DiscoveryController? discovery;

  @override
  State<SearchPage> createState() => _SearchPageState();
}

class _SearchPageState extends State<SearchPage> {
  late final TextEditingController _field, _title;
  late String _shownQuery;
  Timer? _debounce;
  final FocusNode _focus = FocusNode();

  @override
  void initState() {
    super.initState();
    _shownQuery = widget.controller.query;
    _field = TextEditingController(text: _shownQuery);
    _title = TextEditingController(text: widget.controller.titleFilter);

    widget.controller.addListener(_onChanged);
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onChanged);
    _debounce?.cancel();
    _field.dispose();
    _title.dispose();

    _focus.dispose();
    super.dispose();
  }

  void _onChanged() {
    if (!mounted) return;
    final query = widget.controller.query;
    if (_shownQuery != query) {
      _shownQuery = query;
      _debounce?.cancel();
      if (_field.text.trim() != query) {
        _field.value = TextEditingValue(
          text: query,
          selection: TextSelection.collapsed(offset: query.length),
        );
      }
    }
    if (_title.text.trim() != widget.controller.titleFilter) {
      _title.text = widget.controller.titleFilter;
    }
    setState(() {});
  }

  Future<void> _submit(String text) async {
    _debounce?.cancel();
    _focus.requestFocus(); // 保留焦点，结果更新后继续输入。
    final controller = widget.controller;
    final personal = widget.personalController;
    final space = personal.spaceKey;
    await controller.submit(text);
    if (!mounted ||
        personal.spaceKey != space ||
        controller.query != text.trim()) {
      return;
    }
    // 成功产生结果的查询进入历史（本地仓储，无站点请求）。
    if (controller.results.isNotEmpty) {
      await widget.personalController.addHistory(controller.query);
    }
  }

  Future<void> _openHistory() async {
    final personal = widget.personalController;
    final space = personal.spaceKey;
    final account = personal.accountId;
    final keyword = await Navigator.of(context).push<String>(
      MaterialPageRoute(
        builder: (context) => Scaffold(
          backgroundColor: PlayerPalette.of(context).background,
          body: SearchHistoryView(
            controller: personal,
            standalone: true,
            onSearch: (keyword) => Navigator.pop(context, keyword),
          ),
        ),
      ),
    );
    if (!mounted ||
        keyword == null ||
        personal.spaceKey != space ||
        personal.accountId != account) {
      return;
    }
    _field.text = keyword;
    await _submit(keyword);
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    final theme = Theme.of(context);
    final history =
        widget.personalController.snapshot?.history ?? const <String>[];
    final wide = MediaQuery.orientationOf(context) == Orientation.landscape;
    final inset = wide ? 28.0 : 18.0;
    final p = PlayerPalette.of(context);
    final ready =
        controller.phase == SearchPhase.streaming ||
        controller.phase == SearchPhase.done;
    return ColoredBox(
      color: p.background,
      child: CustomScrollView(
        slivers: [
          SliverToBoxAdapter(
            child: Padding(
              padding: EdgeInsets.fromLTRB(
                inset,
                wide ? 19 : 15,
                inset,
                wide ? 19 : 9,
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      '搜索',
                      style: TextStyle(
                        color: p.ink,
                        fontWeight: FontWeight.bold,
                        fontSize: 25,
                      ),
                    ),
                  ),
                  TextButton.icon(
                    key: const ValueKey('search-recent'),
                    style: TextButton.styleFrom(
                      backgroundColor: p.surface,
                      foregroundColor: p.ink,
                      minimumSize: const Size(105, 44),
                    ),
                    onPressed: _openHistory,
                    iconAlignment: IconAlignment.end,
                    icon: const Icon(Icons.chevron_right, size: 18),
                    label: const Text('搜索历史', style: TextStyle(fontSize: 13)),
                  ),
                ],
              ),
            ),
          ),
          SliverPadding(
            padding: EdgeInsets.symmetric(horizontal: inset),
            sliver: SliverList.list(
              children: [
                const SizedBox(height: 8),
                TextField(
                  key: const ValueKey<String>('search-field'),
                  controller: _field,
                  focusNode: _focus,
                  textInputAction: TextInputAction.search,
                  onSubmitted: _submit,
                  onChanged: (value) {
                    _debounce?.cancel();
                    controller.loadSuggestions('');
                    if (value.trim().length >= 2) {
                      _debounce = Timer(
                        const Duration(milliseconds: 250),
                        () => controller.loadSuggestions(value),
                      );
                    }
                  },
                  decoration: InputDecoration(
                    hintText: '搜索影片 / 剧名 / 动漫',
                    filled: true,
                    fillColor: p.surface,
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: BorderSide.none,
                    ),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: BorderSide.none,
                    ),
                    isDense: true,
                    suffixIcon: IconButton(
                      tooltip: '清除搜索',
                      icon: const Icon(Icons.close),
                      onPressed: () {
                        _debounce?.cancel();
                        _field.clear();
                        controller.clear();
                        _focus.requestFocus();
                      },
                    ),
                    prefixIcon: IconButton(
                      key: const ValueKey<String>('search-submit'),
                      icon: const Icon(Icons.search_rounded),
                      onPressed: () => _submit(_field.text),
                    ),
                  ),
                ),
                if (controller.suggestions.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    children: [
                      for (final suggestion in controller.suggestions.take(8))
                        ActionChip(
                          key: ValueKey<String>(
                            'suggestion-${suggestion.text}',
                          ),
                          label: Text(suggestion.text),
                          onPressed: () {
                            _field.text = suggestion.text;
                            _submit(suggestion.text);
                          },
                        ),
                    ],
                  ),
                ],
                if (history.isNotEmpty &&
                    controller.phase == SearchPhase.idle) ...[
                  const SizedBox(height: 8),
                  Text('搜索历史', style: theme.textTheme.titleSmall),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 8,
                    children: [
                      for (final keyword in history.take(10))
                        ActionChip(
                          key: ValueKey<String>('history-$keyword'),
                          label: Text(keyword),
                          onPressed: () {
                            _field.text = keyword;
                            _submit(keyword);
                          },
                        ),
                    ],
                  ),
                ],
                const SizedBox(height: 14),
                if (ready) ...[
                  _buildFilters(context, controller),
                  const SizedBox(height: 12),
                  _buildOutcomeBanner(context, controller),
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            '搜索结果',
                            style: TextStyle(
                              fontSize: 19,
                              fontWeight: FontWeight.bold,
                              color: p.ink,
                            ),
                          ),
                        ),
                        Text(
                          '${controller.results.length} 条',
                          style: TextStyle(fontSize: 12, color: p.muted),
                        ),
                      ],
                    ),
                  ),
                  if (controller.results.isEmpty && controller.seenTotal > 0)
                    const Text('没有符合筛选条件的影片。'),
                ] else
                  _buildBody(context, controller),
              ],
            ),
          ),
          if (ready)
            SliverPadding(
              padding: EdgeInsets.fromLTRB(inset, 14, inset, 32),
              sliver: _buildResults(context, controller),
            ),
        ],
      ),
    );
  }

  Widget _buildFilters(BuildContext context, SearchCoordinator controller) {
    final sourceOptions = [
      for (final source in controller.sources)
        if (source.results.isNotEmpty)
          DropdownMenuItem(
            value: source.source,
            child: Text(source.sourceName),
          ),
    ];
    final fields = <Widget>[
      TextField(
        key: const ValueKey('search-title-filter'),
        controller: _title,
        decoration: const InputDecoration(
          isDense: true,
          hintText: '标题筛选',
          filled: false,
          contentPadding: EdgeInsets.zero,
          enabledBorder: InputBorder.none,
          focusedBorder: InputBorder.none,
          border: InputBorder.none,
        ),
        onChanged: controller.setTitleFilter,
      ),
      DropdownButton<String>(
        key: const ValueKey('search-year-filter'),
        isExpanded: true,
        icon: const Icon(Icons.keyboard_arrow_down, size: 18),
        style: Theme.of(context).textTheme.bodyMedium!
            .copyWith(fontSize: 14, color: PlayerPalette.of(context).ink),
        value: controller.yearFilter,
        items: [
          const DropdownMenuItem(value: '', child: Text('年份')),
          for (final year in ({
            if (controller.yearFilter.isNotEmpty) controller.yearFilter,
            for (final src in controller.sources)
              for (final item in src.results)
                if (item.year.isNotEmpty) item.year,
          }.toList()..sort((a, b) => b.compareTo(a))))
            DropdownMenuItem(value: year, child: Text(year)),
        ],
        onChanged: (v) => controller.setYearFilter(v ?? ''),
      ),
      DropdownButton<String>(
        isExpanded: true,
        icon: const Icon(Icons.keyboard_arrow_down, size: 18),
        style: Theme.of(context).textTheme.bodyMedium!
            .copyWith(fontSize: 14, color: PlayerPalette.of(context).ink),
        key: const ValueKey('search-source-filter'),
        value: sourceOptions.any((v) => v.value == controller.sourceFilter)
            ? controller.sourceFilter
            : '',
        items: [
          const DropdownMenuItem(value: '', child: Text('全部来源')),
          ...sourceOptions,
        ],
        onChanged: (v) => controller.setSourceFilter(v ?? ''),
      ),
      DropdownButton<SearchSort>(
        isExpanded: true,
        icon: const Icon(Icons.keyboard_arrow_down, size: 18),
        style: Theme.of(context).textTheme.bodyMedium!
            .copyWith(fontSize: 14, color: PlayerPalette.of(context).ink),
        key: const ValueKey('search-sort'),
        value: controller.sort,
        items: const [
          DropdownMenuItem(value: SearchSort.relevance, child: Text('相关度')),
          DropdownMenuItem(value: SearchSort.yearDesc, child: Text('年份新→旧')),
          DropdownMenuItem(
            value: SearchSort.episodesDesc,
            child: Text('集数多→少'),
          ),
        ],
        onChanged: (v) {
          if (v != null) controller.setSort(v);
        },
      ),
    ];
    return LayoutBuilder(
      builder: (context, box) {
        final n = box.maxWidth >= 640 ? 4 : 2;
        final p = PlayerPalette.of(context);
        return Wrap(
          spacing: 12,
          runSpacing: 10,
          children: [
            for (final field in fields)
              Container(
                width: (box.maxWidth + 12) / n - 12,
                height: 44,
                padding: const EdgeInsets.symmetric(horizontal: 10),
                decoration: BoxDecoration(
                  color: p.surface,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: p.line),
                ),
                child: DropdownButtonHideUnderline(child: field),
              ),
          ],
        );
      },
    );
  }

  Widget _buildBody(BuildContext context, SearchCoordinator controller) =>
      switch (controller.phase) {
        SearchPhase.idle => const AppEmptyView(
          title: '输入关键词开始搜索',

          icon: Icons.travel_explore_rounded,
        ),
        SearchPhase.loading => const AppLoadingView(label: '正在发起搜索…'),
        SearchPhase.failed => AppErrorView(
          message: '暂时无法完成搜索，请稍后重试。',
          onRetry: () => controller.submit(controller.query),
        ),
        SearchPhase.streaming || SearchPhase.done => const SizedBox.shrink(),
      };

  Widget _buildResults(BuildContext context, SearchCoordinator controller) {
    final results = controller.results;
    final wide = MediaQuery.orientationOf(context) == Orientation.landscape;
    final columns = wide
        ? (MediaQuery.sizeOf(context).width >= 1024 ? 4 : 3)
        : 2;
    final w =
        (MediaQuery.sizeOf(context).width -
            (wide ? 56 : 36) -
            12 * (columns - 1)) /
        columns;
    return SliverGrid.builder(
      key: const PageStorageKey('search-results'),
      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: columns,
        crossAxisSpacing: 12,
        mainAxisSpacing: 14,
        mainAxisExtent: w / 1.9 + 45,
      ),
      itemCount: results.length,
      itemBuilder: (context, i) => SearchResultCard(
        key: ValueKey(results[i].identity),
        item: results[i],
        discovery: widget.discovery,
        onOpen: widget.playbackLauncher == null
            ? null
            : (target) => widget.playbackLauncher!(context, target),
      ),
    );
  }

  Widget _buildOutcomeBanner(
    BuildContext context,
    SearchCoordinator controller,
  ) {
    if (controller.phase == SearchPhase.streaming) {
      return const LinearProgressIndicator(minHeight: 2);
    }
    final text = switch (controller.outcome) {
      SearchOutcome.zeroHits => '没有找到影片，换个关键词试试。',
      SearchOutcome.noSources => '暂时没有可用搜索来源。',
      SearchOutcome.aborted => '已取消搜索。',
      _ => null,
    };
    if (text == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Text(text, style: Theme.of(context).textTheme.bodySmall),
    );
  }
}

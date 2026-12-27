import 'package:flutter/material.dart';

import '../../../core/widgets/state_views.dart';
import '../../discovery/data/discovery_api.dart';
import '../../discovery/ui/content_poster.dart';
import '../data/calendar_models.dart';
import '../domain/calendar_controller.dart';

/// 动漫放送周视图：七个星期标签 + 当日卡片 + 待定与不完整说明。
/// 切换星期标签仅改本地选中，不重新请求（聚合接口一次返回整周）。
class CalendarPanel<T> extends StatefulWidget {
  const CalendarPanel({
    super.key,
    required this.controller,
    required this.asAnime,
    this.title = '新番放送',
    this.onSearch,
    this.artworkApi,
    this.artworkProxyType = '',
    this.unavailableHint,
  });

  /// anime=true 渲染聚合整周视图；false 渲染首页 Bangumi 七组平铺。
  final bool asAnime;
  final CalendarController<T> controller;
  final String title;
  final ValueChanged<String>? onSearch;
  final DiscoveryApi? artworkApi;
  final String artworkProxyType;
  final String? unavailableHint;

  @override
  State<CalendarPanel<T>> createState() => _CalendarPanelState<T>();
}

class _CalendarPanelState<T> extends State<CalendarPanel<T>> {
  int _selectedDay = 0;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onChanged);
    // 无已装载数据时主动加载一次（宿主也可提前 refresh）。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted &&
          widget.controller.value == null &&
          !widget.controller.auth) {
        widget.controller.refresh();
      }
    });
  }

  @override
  void didUpdateWidget(CalendarPanel<T> oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_onChanged);
      widget.controller.addListener(_onChanged);
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onChanged);
    super.dispose();
  }

  void _onChanged() {
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final state = widget.controller.state;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                widget.title,
                style: theme.textTheme.headlineMedium?.copyWith(
                  fontSize: MediaQuery.sizeOf(context).width <= 800 ? 20 : 26,
                ),
              ),
            ),
            if (state.auth)
              Text('登录后可查看排期', style: theme.textTheme.labelSmall)
            else if (state.error && state.value == null)
              TextButton(
                onPressed: widget.controller.refresh,
                child: const Text('重试'),
              ),
          ],
        ),
        const SizedBox(height: 8),
        if (state.loading && state.value == null)
          const AppLoadingView(label: '正在读取放送排期')
        else if (state.auth)
          const AppEmptyView(
            title: '排期需要登录',
            message: '登录后即可查看本周放送。',
            icon: Icons.calendar_month_rounded,
          )
        else if (state.error &&
            state.value == null &&
            widget.unavailableHint != null)
          Text(widget.unavailableHint!, style: theme.textTheme.bodySmall)
        else if (state.value == null)
          AppErrorView(
            message: '排期快照读取失败，稍后会自动重试。',
            onRetry: widget.controller.refresh,
          )
        else if (widget.asAnime)
          _buildWeek(context, state.value as CalendarResult<AnimeLoad>)
        else
          _buildBangumi(context, state.value as CalendarResult<BangumiLoad>),
      ],
    );
  }

  Widget _buildWeek(BuildContext context, CalendarResult<AnimeLoad> result) {
    final calendar = result.value.calendar;
    if (calendar.days.isEmpty) return const AppEmptyView(title: '本周暂无放送');
    final day = calendar.days[_selectedDay.clamp(0, calendar.days.length - 1)];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          height: 48,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: calendar.days.length,
            separatorBuilder: (_, _) => const SizedBox(width: 8),
            itemBuilder: (context, index) {
              final d = calendar.days[index];
              final selected = index == _selectedDay;
              return ChoiceChip(
                key: ValueKey<String>('calendar-day-${d.weekday}'),
                label: Text(
                  switch (d.weekday) {
                    'Mon' => '周一',
                    'Tue' => '周二',
                    'Wed' => '周三',
                    'Thu' => '周四',
                    'Fri' => '周五',
                    'Sat' => '周六',
                    'Sun' => '周日',
                    _ => d.weekday,
                  },
                  style: TextStyle(
                    color: d.complete || selected ? null : Colors.orangeAccent,
                  ),
                ),
                selected: selected,
                onSelected: (_) => setState(() => _selectedDay = index),
              );
            },
          ),
        ),
        const SizedBox(height: 8),
        if (calendar.partial || !day.complete)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Text(
              _incompleteText(calendar, day),
              style: Theme.of(context).textTheme.labelSmall,
            ),
          ),
        if (day.items.isEmpty)
          const AppEmptyView(title: '当日暂无放送', icon: Icons.event_busy_rounded)
        else
          _CalendarGrid(
            cards: day.items,
            onSearch: widget.onSearch,
            api: widget.artworkApi,
            proxyType: widget.artworkProxyType,
          ),
        if (calendar.pending.isNotEmpty) ...[
          const SizedBox(height: 8),
          Text('待定', style: Theme.of(context).textTheme.titleSmall),
          _CalendarGrid(
            cards: calendar.pending,
            api: widget.artworkApi,
            proxyType: widget.artworkProxyType,
            onSearch: widget.onSearch,
            pending: true,
          ),
        ],
      ],
    );
  }

  String _incompleteText(AnimeCalendar calendar, AnimeDay day) {
    final parts = <String>[];
    if (day.missingSources.isNotEmpty) {
      parts.add('缺失来源：${day.missingSources.join('、')}');
    }
    if (day.staleSources.isNotEmpty) {
      parts.add('证据过期：${day.staleSources.join('、')}');
    }
    if (day.conflict) parts.add('当日存在冲突事件');
    if (calendar.partial && parts.isEmpty) parts.add('本周排期不完整');
    return parts.join('；');
  }

  Widget _buildBangumi(
    BuildContext context,
    CalendarResult<BangumiLoad> result,
  ) {
    final groups = result.value.groups;
    return SizedBox(
      height: 253,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: groups.length,
        separatorBuilder: (_, _) => const SizedBox(width: 12),
        itemBuilder: (context, index) {
          final group = groups[index];
          return SizedBox(
            width: 200,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  group.weekdayEn,
                  style: Theme.of(context).textTheme.titleSmall,
                ),
                const SizedBox(height: 6),
                if (group.items.isEmpty)
                  const Text('暂无')
                else
                  Expanded(
                    child: ListView.builder(
                      itemCount: group.items.length,
                      itemBuilder: (context, i) {
                        final title = group.items[i].displayName;
                        return Padding(
                          padding: const EdgeInsets.only(bottom: 5),
                          child: OutlinedButton(
                            onPressed: widget.onSearch == null
                                ? null
                                : () => widget.onSearch!(title),
                            child: Align(
                              alignment: Alignment.centerLeft,
                              child: Text(
                                title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                  ),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _CalendarGrid extends StatelessWidget {
  const _CalendarGrid({
    required this.cards,
    this.onSearch,
    this.pending = false,
    required this.api,
    required this.proxyType,
  });

  final List<AnimeCard> cards;
  final ValueChanged<String>? onSearch;
  final bool pending;
  final DiscoveryApi? api;
  final String proxyType;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final columns = constraints.maxWidth >= 960
          ? 5
          : constraints.maxWidth >= 600
          ? 3
          : 2;
      const gap = 12.0;
      final width = (constraints.maxWidth - (columns - 1) * gap) / columns;
      return Wrap(
        spacing: gap,
        runSpacing: gap,
        children: [
          for (final card in cards)
            SizedBox(
              width: width,
              child: _CalendarTile(
                card: card,
                onSearch: onSearch,
                pending: pending,
                api: api,
                proxyType: proxyType,
              ),
            ),
        ],
      );
    },
  );
}

class _CalendarTile extends StatelessWidget {
  const _CalendarTile({
    required this.card,
    required this.pending,
    required this.api,
    required this.proxyType,
    this.onSearch,
  });
  final ValueChanged<String>? onSearch;
  final AnimeCard card;
  final bool pending;
  final DiscoveryApi? api;
  final String proxyType;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final details = {
      for (final event in card.events)
        [
          if (event.source.isNotEmpty) event.source,
          if (event.episode?.isNotEmpty ?? false) event.episode!,
          if (!pending) ?broadcastTime(event.time),
          if (event.stale) '排期可能有变',
        ].join(' · '),
    }..remove('');
    return Card(
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onSearch == null ? null : () => onSearch!(card.title),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            AspectRatio(
              aspectRatio: 2 / 3,
              child: ContentPoster(
                url: card.poster ?? '',
                api: api,
                proxyType: proxyType,
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    card.title,
                    style: theme.textTheme.titleSmall,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  if (card.rating != null)
                    Text(
                      '评分 ${card.rating!.toStringAsFixed(1)}',
                      style: theme.textTheme.labelSmall,
                    ),
                  for (final detail in details)
                    Text(detail, style: theme.textTheme.labelSmall),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 只展示确切的播出时刻，带时区的时间戳转换为北京时间。
String? broadcastTime(String? raw) {
  final value = raw?.trim() ?? '';
  final clock = RegExp(r'^([01]?\d|2[0-3]):([0-5]\d)(?::[0-5]\d)?$')
      .firstMatch(value);
  if (clock != null) return '${clock[1]!.padLeft(2, '0')}:${clock[2]}';
  if (!value.contains(':')) return null;
  final parsed = DateTime.tryParse(value);
  if (parsed == null) return null;
  final time = parsed.isUtc ? parsed.add(const Duration(hours: 8)) : parsed;
  return '${time.hour.toString().padLeft(2, '0')}:${time.minute.toString().padLeft(2, '0')}';
}

import 'package:flutter/material.dart';

import '../../../core/theme/player_v2.dart';
import '../../discovery/ui/content_poster.dart';
import '../../discovery/data/discovery_api.dart';
import '../domain/calendar_controller.dart';
import '../data/calendar_models.dart';
import 'calendar_panel.dart';

class SchedulePage extends StatefulWidget {
  const SchedulePage({
    super.key,
    required this.controller,
    this.api,
    this.proxyType = '',
  });
  final CalendarController<AnimeLoad> controller;
  final DiscoveryApi? api;
  final String proxyType;
  @override
  State<SchedulePage> createState() => _SchedulePageState();
}

class _SchedulePageState extends State<SchedulePage> {
  int? selected;
  static const ids = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
  static const labels = ['周一', '周二', '周三', '周四', '周五', '周六', '周日', '待定'];
  String time(AnimeCard card) {
    for (final event in card.events) {
      final v = event.time;
      if (v == null || v.isEmpty) continue;
      final t = DateTime.tryParse(v);
      if (t == null || !t.isUtc) return v;
      final d = t.add(const Duration(hours: 8));
      return '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
    }
    return '时间待定';
  }

  @override
  Widget build(BuildContext context) {
    final p = PlayerPalette.of(context);
    final wide = MediaQuery.orientationOf(context) == Orientation.landscape;
    return Scaffold(
      backgroundColor: p.background,
      body: SafeArea(
        child: ListenableBuilder(
          listenable: widget.controller,
          builder: (ctx, _) {
            final data = widget.controller.value?.value.calendar;
            if (data == null) {
              return SingleChildScrollView(
                child: Column(
                  children: [
                    const BackButton(),
                    CalendarPanel<AnimeLoad>(
                      controller: widget.controller,
                      title: '放送表',
                      asAnime: true,
                    ),
                  ],
                ),
              );
            }
            final today =
                data.asOf.toUtc().add(const Duration(hours: 8)).weekday - 1;
            final i = selected ?? today;
            final day = i == 7
                ? null
                : data.days.where((d) => d.weekday == ids[i]).firstOrNull;
            final items = i == 7
                ? data.pending
                : day?.items ?? const <AnimeCard>[];
            return ListView(
              padding: EdgeInsets.symmetric(horizontal: wide ? 28 : 18),
              children: [
                Padding(
                  padding: EdgeInsets.only(
                    top: wide ? 19 : 16,
                    bottom: wide ? 19 : 9,
                  ),
                  child: Row(
                    children: [
                      SizedBox.square(
                        dimension: 44,
                        child: IconButton(
                          tooltip: '返回',
                          onPressed: () => Navigator.pop(context),
                          icon: Icon(Icons.chevron_left, color: p.ink),
                        ),
                      ),
                      Text(
                        '放送表',
                        style: TextStyle(
                          color: p.ink,
                          fontSize: 25,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ],
                  ),
                ),
                LayoutBuilder(
                  builder: (_, b) => SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Container(
                      width: b.maxWidth.clamp(352, double.infinity),
                      height: 44,
                      decoration: BoxDecoration(
                        color: p.surface,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Row(
                        children: [
                          for (final (j, label) in labels.indexed)
                            Expanded(
                              child: Semantics(
                                selected: i == j,
                                child: InkWell(
                                  key: ValueKey('schedule-$j'),
                                  onTap: () => setState(() => selected = j),
                                  child: Container(
                                    alignment: Alignment.center,
                                    decoration: BoxDecoration(
                                      color: i == j ? p.accent : null,
                                      borderRadius: BorderRadius.circular(12),
                                    ),
                                    child: Text(
                                      label,
                                      style: TextStyle(
                                        color: i == j ? p.background : p.ink,
                                        fontSize: 13,
                                        fontWeight: i == j
                                            ? FontWeight.bold
                                            : FontWeight.normal,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.only(top: 20, bottom: 12),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          i == today ? '今日更新' : '${labels[i]}排期',
                          style: TextStyle(
                            color: p.ink,
                            fontSize: 19,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                      Text(
                        '${items.length} 部',
                        style: TextStyle(color: p.muted, fontSize: 12),
                      ),
                    ],
                  ),
                ),
                if (data.partial || day?.complete == false)
                  Text(
                    '排期可能不完整 ${day?.missingSources.join('、') ?? ''}',
                    style: TextStyle(color: p.muted),
                  ),
                if (items.isEmpty) const Text('暂无放送'),
                LayoutBuilder(
                  builder: (ctx, b) {
                    final columns = wide
                        ? (MediaQuery.sizeOf(ctx).width >= 1024 ? 5 : 4)
                        : 2;
                    final w = (b.maxWidth - 12 * (columns - 1)) / columns;
                    return Wrap(
                      spacing: 12,
                      runSpacing: 22,
                      children: [
                        for (final card in items)
                          SizedBox(
                            width: w,
                            child: InkWell(
                              key: ValueKey('schedule-${card.workId}'),
                              onTap: () => Navigator.pop(context, card.title),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  ClipRRect(
                                    borderRadius: BorderRadius.circular(12),
                                    child: AspectRatio(
                                      aspectRatio: 2 / 3,
                                      child: Stack(
                                        fit: StackFit.expand,
                                        children: [
                                          ContentPoster(
                                            url: card.poster ?? '',
                                            api: widget.api,
                                            proxyType: widget.proxyType,
                                          ),
                                          const DecoratedBox(
                                            decoration: BoxDecoration(
                                              gradient: LinearGradient(
                                                begin: Alignment.center,
                                                end: Alignment.bottomCenter,
                                                colors: [
                                                  Colors.transparent,
                                                  Colors.black54,
                                                ],
                                              ),
                                            ),
                                          ),
                                          if (card.rating case final score?)
                                            Positioned(
                                              right: 8,
                                              top: 8,
                                              child: Container(
                                                decoration: BoxDecoration(
                                                  color: Colors.black87,
                                                  borderRadius:
                                                      BorderRadius.circular(5),
                                                ),
                                                padding:
                                                    const EdgeInsets.symmetric(
                                                      vertical: 3,
                                                      horizontal: 7,
                                                    ),
                                                child: Text(
                                                  score.toStringAsFixed(1),
                                                  style: const TextStyle(
                                                    color: Color(0xffffd38c),
                                                    fontWeight: FontWeight.bold,
                                                  ),
                                                ),
                                              ),
                                            ),
                                          Positioned(
                                            left: 13,
                                            bottom: 10,
                                            child: Text(
                                              i == 7 ? '时间待定' : time(card),
                                              style: const TextStyle(
                                                fontSize: 22,
                                                color: Colors.white,
                                                fontWeight: FontWeight.bold,
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                  const SizedBox(height: 6),
                                  Row(
                                    children: [
                                      Expanded(
                                        child: Text(
                                          card.title,
                                          style: TextStyle(
                                            color: p.ink,
                                            fontWeight: FontWeight.bold,
                                            fontSize: 16,
                                          ),
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                      ),
                                      Icon(
                                        Icons.search,
                                        size: 17,
                                        color: p.muted,
                                      ),
                                    ],
                                  ),
                                  Text(
                                    card.events
                                        .map(
                                          (e) => [
                                            e.source,
                                            ?e.episode,
                                            if (e.stale) '排期可能有变',
                                          ].join(' · '),
                                        )
                                        .join(' / '),
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 12,
                                      color: p.muted,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                      ],
                    );
                  },
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

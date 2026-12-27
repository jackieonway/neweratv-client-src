import '../../profile/data/personal_models.dart';

import 'package:flutter/material.dart';

import '../../../core/theme/player_v2.dart';
import '../../discovery/domain/discovery_controller.dart';
import '../data/playback_models.dart';
import '../domain/playback_controller.dart';
import 'vod_recommendations.dart';

class VodInfo extends StatefulWidget {
  const VodInfo({
    super.key,
    required this.controller,
    required this.onEpisode,
    required this.beforeSearch,
    required this.settings,
    required this.sources,
    required this.episodes,
    this.discovery,
    this.wide = false,
    this.detail = false,
  });
  final PlaybackController controller;
  final DiscoveryController? discovery;
  final ValueChanged<int> onEpisode;
  final Future<bool> Function() beforeSearch;
  final VoidCallback settings, sources, episodes;
  final bool wide, detail;
  @override
  State<VodInfo> createState() => _VodInfoState();
}

class _VodInfoState extends State<VodInfo> {
  PlaybackController get c => widget.controller;
  late final choices = c.availableSources(c.media!);
  @override
  Widget build(BuildContext context) {
    final p = PlayerPalette.of(context), m = c.media!;
    Widget heading(
      String title,
      String count,
      String more,
      VoidCallback action,
    ) => Padding(
      padding: EdgeInsets.only(top: title == '播放源' ? 14 : 9, bottom: 6),
      child: Row(
        children: [
          Text(
            title,
            style: TextStyle(
              color: p.ink,
              fontSize: 19,
              fontWeight: FontWeight.bold,
            ),
          ),
          Expanded(
            child: Center(
              child: Text(
                count,
                style: TextStyle(color: p.muted, fontSize: 12),
              ),
            ),
          ),
          InkWell(
            onTap: action,
            child: Container(
              height: 44,
              constraints: const BoxConstraints(minWidth: 50),
              child: Row(
                children: [
                  Text(more, style: TextStyle(color: p.muted, fontSize: 13)),
                  Icon(Icons.chevron_right, color: p.muted, size: 18),
                ],
              ),
            ),
          ),
        ],
      ),
    );
    return Padding(
      padding: EdgeInsets.fromLTRB(
        widget.wide ? 26 : 17,
        11,
        widget.wide ? 26 : 17,
        20,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  widget.detail ? '影片简介' : m.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: p.ink,
                    fontWeight: FontWeight.bold,
                    fontSize: widget.detail ? 19 : 22,
                  ),
                ),
              ),
              if (!widget.detail) VodFavorite(controller: c, media: m),
            ],
          ),
          if (widget.detail) const SizedBox(height: 6),
          ListenableBuilder(
            listenable: widget.discovery ?? c,
            builder: (context, _) {
              final meta = widget.discovery?.metadata(m);
              final category = m.category.isEmpty
                  ? meta?.category ?? ''
                  : m.category;
              final score = m.score.isEmpty ? meta?.rate ?? '' : m.score;
              final labels = {
                if (m.year.isNotEmpty) m.year,
                if (category.isNotEmpty) category,
                if (m.genres.isNotEmpty) m.genres,
                if (!widget.detail) '全 ${m.episodeCount} 集',
              };
              return Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 14,
                children: [
                  if (labels.isNotEmpty)
                    Text(
                      labels.join('　·　'),
                      style: TextStyle(color: p.muted, fontSize: 13),
                    ),
                  if (!widget.detail && score.isNotEmpty)
                    Text(
                      '$score 分',
                      style: TextStyle(
                        color: p.accent,
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                ],
              );
            },
          ),
          if (!widget.wide) _Synopsis(text: m.desc, key: ValueKey(m.key)),
          if (widget.detail) ...[
            const SizedBox(height: 10),
            VodPill('播放设置', widget.settings, icon: Icons.tune),
          ],
          if (c.switching) const LinearProgressIndicator(),
          if (c.switchMessage case final message?)
            Text(message, style: TextStyle(color: p.accent)),
          if (!widget.wide) ...[
            heading('选集', '${m.episodeCount} 集', '全部', widget.episodes),
            VodEpisodes(
              controller: c,
              select: widget.onEpisode,
              detail: widget.detail,
            ),
            FutureBuilder<List<PlaybackTarget>>(
              future: choices,
              builder: (context, state) {
                final targets = state.data ?? const <PlaybackTarget>[];
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    heading(
                      '播放源',
                      '',
                      '全部 ${targets.length + 1} 个',
                      widget.sources,
                    ),
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        children: [
                          VodPill(
                            m.sourceName.isEmpty ? m.source : m.sourceName,
                            null,
                            selected: true,
                          ),
                          for (final t in targets)
                            Padding(
                              padding: const EdgeInsets.only(left: 8),
                              child: VodPill(
                                t.sourceName.isEmpty ? t.source : t.sourceName,
                                c.switching ? null : () => c.switchSource(t),
                                key: ValueKey('switch-${t.source}-${t.id}'),
                              ),
                            ),
                          if (state.hasError) VodPill('重试', widget.sources),
                        ],
                      ),
                    ),
                  ],
                );
              },
            ),
          ],
          if (widget.discovery != null)
            Padding(
              padding: const EdgeInsets.only(top: 18),
              child: VodRecommendations(
                discovery: widget.discovery!,
                currentTitle: m.title,
                year: m.year,
                category: m.category.isNotEmpty
                    ? m.category
                    : widget.discovery?.metadata(m)?.category ?? '',
                genres: m.genres,
                doubanId: m.doubanId,
                beforeSearch: widget.beforeSearch,
              ),
            ),
        ],
      ),
    );
  }
}

class _Synopsis extends StatefulWidget {
  const _Synopsis({required this.text, super.key});
  final String text;

  @override
  State<_Synopsis> createState() => _SynopsisState();
}

class _SynopsisState extends State<_Synopsis> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final p = PlayerPalette.of(context);
    final text = widget.text.trim();
    final style = DefaultTextStyle.of(context).style
        .copyWith(color: p.muted, fontSize: 14, height: 1.6);
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: LayoutBuilder(
        builder: (context, bounds) {
          const lines = 3;
          final measure = TextPainter(
            text: TextSpan(text: text, style: style),
            textDirection: Directionality.of(context),
            textScaler: MediaQuery.textScalerOf(context),
            maxLines: lines,
          )..layout(maxWidth: bounds.maxWidth);
          final long = measure.didExceedMaxLines;
          measure.dispose();
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                text.isEmpty ? '暂无简介' : text,
                style: style,
                maxLines: _expanded ? null : lines,
                overflow: _expanded
                    ? TextOverflow.visible
                    : TextOverflow.ellipsis,
              ),
              if (long)
                TextButton(
                  onPressed: () => setState(() => _expanded = !_expanded),
                  style: TextButton.styleFrom(
                    foregroundColor: p.accent,
                    padding: EdgeInsets.zero,
                  ),
                  child: Text(_expanded ? '收起简介' : '展开简介'),
                ),
            ],
          );
        },
      ),
    );
  }
}

class VodPill extends StatelessWidget {
  const VodPill(
    this.label,
    this.action, {
    super.key,
    this.selected = false,
    this.icon,
  });
  final String label;
  final VoidCallback? action;
  final bool selected;
  final IconData? icon;
  @override
  Widget build(BuildContext context) {
    final p = PlayerPalette.of(context);
    final color = selected ? p.accent : p.ink;
    return Semantics(
      selected: selected,
      button: action != null,
      child: InkWell(
        onTap: action,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 3),
          child: Container(
            height: 38,
            constraints: const BoxConstraints(minWidth: 44),
            padding: const EdgeInsets.symmetric(horizontal: 14),
            decoration: BoxDecoration(
              color: selected ? p.soft : p.surface,
              borderRadius: BorderRadius.circular(30),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (icon != null) ...[
                  Icon(icon, size: 18, color: color),
                  const SizedBox(width: 7),
                ],
                Flexible(
                  child: Text(
                    label,
                    style: TextStyle(
                      color: color,
                      fontSize: 13,
                      letterSpacing: 0,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class VodEpisodes extends StatelessWidget {
  const VodEpisodes({
    super.key,
    required this.controller,
    required this.select,
    this.detail = false,
    this.grid = false,
    this.activeKey,
    this.reverseOverride,
  });
  final PlaybackController controller;
  final ValueChanged<int> select;
  final bool detail, grid;
  final Key? activeKey;
  final bool? reverseOverride;
  @override
  Widget build(BuildContext context) {
    final p = PlayerPalette.of(context);
    final m = controller.media!;
    final reverse =
        reverseOverride ??
        controller.preferences?.preferences.reverseOrder ??
        false;
    return LayoutBuilder(
      builder: (context, box) {
        final columns = box.maxWidth >= 252
            ? 5
            : box.maxWidth >= 200
            ? 4
            : 3;
        final cellWidth = grid
            ? (box.maxWidth - (columns - 1) * 8) / columns
            : 51.0;
        final cells =
            [
              for (var n = 0; n < m.episodeCount; n++)
                reverse ? m.episodeCount - 1 - n : n,
            ].map((i) {
              final active = i == controller.selectedEpisode;
              return Semantics(
                key: active ? activeKey : null,
                selected: active,
                label: m.episodeTitle(i),
                button: true,
                child: InkWell(
                  key: ValueKey('${detail ? '' : 'player-'}episode-$i'),
                  onTap: controller.switching ? null : () => select(i),
                  child: Container(
                    width: cellWidth,
                    height: 44,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: active ? p.soft : p.surface,
                      borderRadius: BorderRadius.circular(11),
                    ),
                    child: FittedBox(
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (active)
                            Icon(Icons.play_arrow, color: p.accent, size: 14),
                          Text(
                            '${i + 1}',
                            style: TextStyle(
                              color: active ? p.accent : p.ink,
                              fontSize: 15,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              );
            }).toList();
        return grid
            ? Wrap(spacing: 8, runSpacing: 8, children: cells)
            : SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(spacing: 8, children: cells),
              );
      },
    );
  }
}

class VodFavorite extends StatelessWidget {
  const VodFavorite({super.key, required this.controller, required this.media});
  final PlaybackController controller;
  final PlaybackMedia media;
  @override
  Widget build(BuildContext context) {
    final personal = controller.personal;
    return ListenableBuilder(
      listenable: personal,
      builder: (context, _) {
        final saved =
            personal.snapshot?.favorites.containsKey(media.key) ?? false;
        return IconButton(
          tooltip: saved ? '取消收藏' : '收藏',
          onPressed: personal.isBusy
              ? null
              : () async {
                  final ok = saved
                      ? await personal.removeFavorite(media.key)
                      : await personal.addFavorite(
                          FavoriteEntry(
                            key: media.key,
                            origin: FavoriteOrigin.vod,
                            title: media.title,
                            sourceName: media.sourceName,
                            year: media.year,
                            cover: media.poster,
                            saveTime: DateTime.now().millisecondsSinceEpoch,
                            searchTitle: media.title,
                            totalEpisodes: media.episodeCount,
                          ),
                        );
                  if (!ok && context.mounted) {
                    ScaffoldMessenger.of(
                      context,
                    ).showSnackBar(const SnackBar(content: Text('收藏更新失败，请重试')));
                  }
                },
          icon: Icon(
            saved ? Icons.star : Icons.star_border,
            color: saved
                ? PlayerPalette.of(context).accent
                : PlayerPalette.of(context).ink,
          ),
        );
      },
    );
  }
}

class VodAbout extends StatelessWidget {
  const VodAbout(this.controller, this.discovery, {super.key});
  final PlaybackController controller;
  final DiscoveryController? discovery;
  @override
  Widget build(BuildContext context) {
    final m = controller.media!;
    final p = PlayerPalette.of(context);
    final category = m.category.isNotEmpty
        ? m.category
        : discovery?.metadata(m)?.category ?? '';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          m.title,
          style: TextStyle(
            fontSize: 21,
            fontWeight: FontWeight.bold,
            color: p.ink,
          ),
        ),
        const SizedBox(height: 12),
        Text(
          [
            [
              if (category.isNotEmpty) category,
              if (m.year.isNotEmpty) m.year,
              '${m.episodeCount} 集',
            ].join('　/　'),
            m.desc.isEmpty ? '暂无简介' : m.desc,
            '当前播放：${m.episodeTitle(controller.selectedEpisode)}\n来源：${m.sourceName.isEmpty ? m.source : m.sourceName}',
          ].join('\n\n'),
          style: TextStyle(color: p.muted, height: 1.65),
        ),
      ],
    );
  }
}

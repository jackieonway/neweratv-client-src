import 'package:neweratv/features/playback/data/playback_preferences.dart';
import 'package:neweratv/core/widgets/dawn_layout.dart';
import 'package:flutter/material.dart';

import '../../../core/theme/player_v2.dart';
import '../../../core/widgets/player_sheet.dart';
import '../data/playback_models.dart';
import '../domain/playback_controller.dart';
import 'vod_info.dart';
import 'vod_skip_settings.dart';

Future<void> openVodEpisodes(
  BuildContext context,
  PlaybackController c,
  ValueChanged<int> select,
) async {
  final m = c.media;
  if (m == null) return;
  final prefs = c.preferences;
  final active = GlobalKey();
  bool reverse = prefs?.preferences.reverseOrder ?? false;
  void locate() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final ctx = active.currentContext;
      if (ctx != null) {
        Scrollable.ensureVisible(
          ctx,
          alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
        );
        Scrollable.ensureVisible(
          ctx,
          alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtStart,
        );
      }
    });
  }

  locate();
  final chosen = await showPlayerSheet<int>(
    context,
    '选集',
    StatefulBuilder(
      builder: (sheet, update) => Column(
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  '共 ${m.episodeCount} 集',
                  style: TextStyle(color: PlayerPalette.of(sheet).muted),
                ),
              ),
              TextButton.icon(
                key: const ValueKey('sheet-order'),
                style: TextButton.styleFrom(
                  foregroundColor: PlayerPalette.of(sheet).ink,
                ),
                onPressed: () async {
                  reverse = !reverse;
                  await prefs?.setReverseOrder(reverse);
                  if (sheet.mounted) {
                    update(
                      () =>
                          reverse = prefs?.preferences.reverseOrder ?? reverse,
                    );
                    locate();
                  }
                },
                icon: const Icon(Icons.swap_vert),
                label: Text(reverse ? '倒序' : '正序'),
              ),
            ],
          ),
          VodEpisodes(
            controller: c,
            grid: true,
            reverseOverride: reverse,
            activeKey: active,
            select: (i) => Navigator.pop(sheet, i),
          ),
        ],
      ),
    ),
  );
  if (context.mounted && identical(m, c.media) && chosen != null) {
    select(chosen);
  }
}

Future<void> openVodSources(BuildContext context, PlaybackController c) async {
  final m = c.media;
  if (m == null) return;
  final result = await showPlayerSheet<PlaybackTarget>(
    context,
    '切换片源',
    VodSources(controller: c),
  );
  if (context.mounted && identical(m, c.media) && result != null) {
    await c.switchSource(result);
  }
}

class VodSources extends StatefulWidget {
  const VodSources({super.key, required this.controller, this.inline = false});
  final PlaybackController controller;
  final bool inline;
  @override
  State<VodSources> createState() => _VodSourcesState();
}

class _VodSourcesState extends State<VodSources> {
  PlaybackController get c => widget.controller;
  late final media = c.media!;
  late final scope = c.personal.spaceKey;
  late Future<List<PlaybackTarget>> request = c.availableSources(media);
  final timings = <(String, String), String>{};
  bool busy = false;
  bool get valid =>
      mounted && scope == c.personal.spaceKey && identical(media, c.media);
  Future<void> measure(List<PlaybackTarget> list) async {
    if (busy || !valid) return;
    setState(() {
      busy = true;
      timings.clear();
    });
    for (final item in list) {
      if (!valid) break;
      final key = (item.source, item.id);
      final result = await c.measureSource(item);
      if (!valid) break;
      setState(
        () => timings[key] = result == null
            ? '暂不可用'
            : '${result.inMilliseconds} ms',
      );
    }
    if (mounted) setState(() => busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final p = PlayerPalette.of(context);
    return FutureBuilder<List<PlaybackTarget>>(
      future: request,
      builder: (ctx, state) {
        final all = [
          PlaybackTarget(
            source: media.source,
            id: media.id,
            title: media.title,
            searchTitle: media.title,
            sourceName: media.sourceName,
            year: media.year,
          ),
          ...?state.data,
        ];
        final header = Row(
          children: [
            Expanded(
              child: Text(
                '同名影片 · ${all.length} 个来源',
                style: TextStyle(color: p.muted, fontSize: 13),
              ),
            ),
            TextButton.icon(
              key: const ValueKey('vod-measure'),
              style: TextButton.styleFrom(foregroundColor: p.accent),
              onPressed: busy || state.connectionState != ConnectionState.done
                  ? null
                  : () => measure(all),
              icon: const Icon(Icons.refresh, size: 18),
              label: Text(busy ? '测速中' : '重新测速'),
            ),
          ],
        );
        return Column(
          children: [
            if (!widget.inline) header,
            if (state.connectionState == ConnectionState.waiting)
              const LinearProgressIndicator(),
            if (state.hasError)
              TextButton(
                onPressed: () =>
                    setState(() => request = c.availableSources(media)),
                child: const Text('获取来源失败，重试查询'),
              ),
            for (final (i, t) in all.indexed)
              PanelRow(
                key: ValueKey(('source-sheet', t.source, t.id)),
                title: t.sourceName.isEmpty ? t.source : t.sourceName,
                subtitle: [
                  if (t.year.isNotEmpty) t.year,
                  if (i == 0)
                    '${media.episodeCount} 集'
                  else if (t.episodeCount != null)
                    '${t.episodeCount} 集',
                ].join(' · '),
                active: i == 0,
                trailing: Text(
                  timings[(t.source, t.id)] ?? (i == 0 ? '当前源' : '—'),
                  style: TextStyle(
                    color: timings[(t.source, t.id)]?.endsWith(' ms') == true
                        ? const Color(0xff34b68b)
                        : i == 0
                        ? p.accent
                        : p.muted,
                    fontSize: 12,
                  ),
                ),
                tap: i == 0 || c.switching
                    ? null
                    : () {
                        if (!valid) return;
                        if (widget.inline) {
                          c.switchSource(t);
                        } else {
                          Navigator.pop(context, t);
                        }
                      },
              ),
            if (widget.inline) header,
            if (timings.isNotEmpty)
              Text(
                '耗时为详情接口响应时间',
                style: TextStyle(color: p.muted, fontSize: 12),
              ),
          ],
        );
      },
    );
  }
}

class PanelRow extends StatelessWidget {
  const PanelRow({
    super.key,
    required this.title,
    this.subtitle,
    this.active = false,
    this.trailing,
    this.tap,
  });
  final String title;
  final String? subtitle;
  final bool active;
  final Widget? trailing;
  final VoidCallback? tap;
  @override
  Widget build(BuildContext context) {
    final p = PlayerPalette.of(context);
    return Semantics(
      selected: active,
      child: InkWell(
        onTap: tap,
        child: Container(
          constraints: const BoxConstraints(minHeight: 57),
          padding: EdgeInsets.symmetric(
            vertical: 4,
            horizontal: active ? 10 : 0,
          ),
          decoration: BoxDecoration(
            color: active ? p.soft : null,
            border: Border(bottom: BorderSide(color: p.line)),
            borderRadius: BorderRadius.circular(active ? 9 : 0),
          ),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: TextStyle(
                        color: active ? p.accent : p.ink,
                        fontSize: 14,
                        fontWeight: active ? FontWeight.w600 : FontWeight.w500,
                      ),
                    ),
                    if (subtitle?.isNotEmpty == true)
                      Text(
                        subtitle!,
                        style: TextStyle(color: p.muted, fontSize: 12),
                      ),
                  ],
                ),
              ),
              trailing ?? Icon(Icons.chevron_right, size: 18, color: p.muted),
            ],
          ),
        ),
      ),
    );
  }
}

Future<void> openVodSpeed(BuildContext context, PlaybackController c) async {
  final scope = c.personal.spaceKey;
  final result = await showPlayerSheet<double>(
    context,
    '播放速度',
    Builder(
      builder: (sheet) => Column(
        children: [
          for (final v in [0.5, 0.75, 1.0, 1.25, 1.5, 2.0, 3.0])
            PanelRow(
              title: '$v×',
              active: v == c.speed,
              trailing: v == c.speed
                  ? Icon(
                      Icons.check,
                      color: PlayerPalette.of(context).accent,
                      size: 18,
                    )
                  : const SizedBox.shrink(),
              tap: () => Navigator.pop(sheet, v),
            ),
        ],
      ),
    ),
  );
  if (context.mounted && scope == c.personal.spaceKey && result != null) {
    await c.setSpeed(result);
  }
}

void openVodPreferences(BuildContext context, PlaybackController c) {
  final prefs = c.preferences;
  if (prefs == null) {
    openSkip(context, c);
    return;
  }
  showPlayerSheet<void>(
    context,
    '播放设置',
    ListenableBuilder(
      listenable: Listenable.merge([prefs, c, c.personal]),
      builder: (sheet, _) {
        final p = PlayerPalette.of(sheet);
        final v = prefs.preferences;
        final skip = c.skipConfiguration;
        Widget toggle(
          String id,
          String title,
          bool value,
          ValueChanged<bool> change,
        ) => PanelRow(
          title: title,
          tap: () => change(!value),
          trailing: dawnSwitch(
            controlKey: ValueKey(id),
            value: value,
            onChanged: change,
          ),
        );
        return Column(
          children: [
            toggle('pref-auto-next', '自动连播', v.autoNext, prefs.setAutoNext),
            if (prefs.api != null)
              toggle(
                'pref-block-ad',
                '去广告',
                v.blockAdEnabled ?? false,
                prefs.setBlockAdEnabled,
              ),
            PanelRow(
              key: const ValueKey('vod-skip'),
              title: '跳过片头与片尾',
              subtitle: skip?.enable == true
                  ? '片头 ${skipStamp(skip!.introTime)}　片尾 ${skipStamp(skip.outroTime)}'
                  : '关闭',
              tap: () => openSkip(sheet, c),
            ),
            PanelRow(
              title: '播放速度',
              trailing: Text(
                '${v.speed}×  ›',
                style: TextStyle(color: p.muted),
              ),
              tap: () => openVodSpeed(sheet, c),
            ),
            PanelRow(
              title: '画面比例',
              trailing: Text(
                '${v.pictureMode.label}  ›',
                style: TextStyle(color: p.muted),
              ),
              tap: () async {
                final mode = await choosePictureMode(sheet, v.pictureMode);
                if (sheet.mounted && mode != null && c.preferences == prefs) {
                  await prefs.setPictureMode(mode);
                }
              },
            ),
            PanelRow(title: '播放手势', tap: () => showGestureTips(sheet)),
            if (prefs.message case final message?) Text(message),
          ],
        );
      },
    ),
  );
}

Future<PictureMode?> choosePictureMode(
  BuildContext context,
  PictureMode current,
) => showPlayerSheet<PictureMode>(
  context,
  '画面比例',
  Builder(
    builder: (sheet) => Column(
      children: [
        for (final mode in PictureMode.values)
          Semantics(
            selected: mode == current,
            child: PanelRow(
              title: mode.label,
              trailing: const SizedBox.shrink(),
              tap: () => Navigator.pop(sheet, mode),
            ),
          ),
      ],
    ),
  ),
);
void showGestureTips(BuildContext context) => showPlayerSheet<void>(
  context,
  '播放手势',
  const Align(
    alignment: Alignment.centerLeft,
    child: Text(
      '双击画面播放或暂停\n全屏左侧上下滑动调节亮度\n全屏右侧上下滑动调节音量\n全屏可锁定手势',
      style: TextStyle(height: 1.8),
    ),
  ),
);

import 'package:neweratv/core/widgets/dawn_layout.dart';
import 'package:neweratv/features/playback/ui/vod_panels.dart';
import 'package:neweratv/features/playback/data/playback_preferences.dart';

import '../../playback/ui/playback_output.dart';

import 'package:flutter/material.dart';

import '../../../core/theme/player_v2.dart';
import '../../../core/widgets/player_sheet.dart';
import '../../playback/domain/playback_preferences_controller.dart';
import '../../playback/ui/video_stage.dart';
import '../../profile/data/personal_models.dart';
import '../data/live_models.dart';
import '../domain/live_controller.dart';
import 'live_lobby.dart';
import 'live_mode_picker.dart';

class LiveViewer extends StatefulWidget {
  const LiveViewer({
    super.key,
    required this.controller,
    required this.fullscreen,
    this.preferences,
    this.output,
    this.initialGroup,
  });
  final LiveController controller;
  final PlaybackOutput? output;
  final PlaybackPreferencesController? preferences;
  final VoidCallback fullscreen;
  final String? initialGroup;
  @override
  State<LiveViewer> createState() => LiveViewerState();
}

class LiveViewerState extends State<LiveViewer> {
  LiveController get c => widget.controller;
  LiveChannelEntry? get channel =>
      c.currentChannel ?? c.pendingChannel ?? c.failedChannel;
  late String? group = widget.initialGroup;
  final scroll = ScrollController();
  final picture = ValueNotifier(PictureMode.contain);
  Widget? get pictureSurface => fitVideo(c.surface, picture.value);
  @override
  void dispose() {
    picture.dispose();
    scroll.dispose();
    super.dispose();
  }

  static const saved = '\u0000saved';
  List<LiveChannelEntry> get entries => group == saved
      ? c.channels
            .where(
              (ch) =>
                  c.personal?.snapshot?.favorites.containsKey(
                    'live:${resourceKey(c.selectedSource ?? '', ch.id)}',
                  ) ??
                  false,
            )
            .toList()
      : group == null
      ? c.channels
      : c.groups[group] ?? c.channels;
  bool current(LiveChannelEntry ch) =>
      ch.id == channel?.id && ch.url == channel?.url;
  String get source =>
      c.sources.where((s) => s.key == c.selectedSource).firstOrNull?.name ?? '';
  void step(int delta) {
    final list = entries;
    if (list.isEmpty) return;
    final i = list.indexWhere(current);
    c.tune(list[i < 0 ? 0 : (i + delta) % list.length]);
  }

  Future<void> refresh() async {
    final result = await c.refreshChannels();
    if (!mounted || result == null) return;
    if (result && group != saved && !c.groups.containsKey(group)) {
      setState(() => group = null);
    }
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(content: Text(result ? '已刷新频道列表' : '刷新失败，已保留原列表')),
      );
  }

  void locate() {
    setState(() => group = null);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !scroll.hasClients) return;
      final index = c.channels.indexWhere(current);
      scroll.animateTo(
        (index * 64.0 + 70 - scroll.position.viewportDimension / 2).clamp(
          0,
          scroll.position.maxScrollExtent,
        ),
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOut,
      );
    });
  }

  void settings() {
    final prefs = widget.preferences;
    showPlayerSheet<void>(
      context,
      '直播设置',
      ListenableBuilder(
        listenable: Listenable.merge([picture, prefs]),
        builder: (sheet, _) => Column(
          children: [
            if (prefs != null)
              PanelRow(
                title: '断流自动重连',
                trailing: dawnSwitch(
                  value: prefs.preferences.liveAutoReconnect,
                  onChanged: prefs.setLiveAutoReconnect,
                ),
                tap: () => prefs.setLiveAutoReconnect(
                  !prefs.preferences.liveAutoReconnect,
                ),
              ),
            PanelRow(
              title: '本源播放模式',
              trailing: Text('${c.effectiveMode.label}  ›'),
              tap: () async {
                final mode = await chooseLivePlaybackMode(
                  sheet,
                  current: c.effectiveMode,
                  policy: c.policy,
                );
                if (mounted && sheet.mounted && mode != null) {
                  final source = c.selectedSource;
                  if (source != null && source.isNotEmpty) {
                    await c.setSourcePlaybackMode(source, mode);
                  } else {
                    c.setTemporaryPlaybackMode(mode);
                  }
                }
              },
            ),
            PanelRow(
              title: '画面比例',
              trailing: Text('${picture.value.label}  ›'),
              tap: () async {
                final mode = await choosePictureMode(sheet, picture.value);
                if (mounted && sheet.mounted && mode != null) {
                  setState(() => picture.value = mode);
                }
              },
            ),
            PanelRow(title: '播放手势', tap: () => showGestureTips(sheet)),
          ],
        ),
      ),
    );
  }

  String time(EpgProgramEntry e) {
    final d = e.startAt?.toLocal();
    return d == null
        ? '--:--'
        : '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
  }

  void guide() {
    final p = PlayerPalette.of(context);
    showPlayerSheet<void>(
      context,
      '今日节目单',
      ListenableBuilder(
        key: const ValueKey('live-guide-sheet'),
        listenable: c,
        builder: (_, _) => Column(
          children: [
            if (channel case final ch?)
              Row(children: [ChannelLogo(ch), Text(ch.name)]),
            if (c.epg.isEmpty) const ListTile(title: Text('该频道暂无节目单')),
            for (final e in c.epg)
              Container(
                constraints: const BoxConstraints(minHeight: 57),
                decoration: BoxDecoration(
                  color: e == c.nowProgram ? p.soft : null,
                  borderRadius: BorderRadius.circular(9),
                  border: Border(bottom: BorderSide(color: p.line)),
                ),
                padding: EdgeInsets.symmetric(
                  horizontal: e == c.nowProgram ? 10 : 0,
                ),
                child: Row(
                  children: [
                    Text(
                      time(e),
                      style: TextStyle(color: p.muted, fontSize: 13),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        e.title,
                        style: TextStyle(
                          fontWeight: FontWeight.bold,
                          color: e == c.nowProgram ? p.accent : p.ink,
                        ),
                      ),
                    ),
                    if (e == c.nowProgram)
                      Text(
                        '正在播放',
                        style: TextStyle(fontSize: 12, color: p.accent),
                      ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }

  void channels() {
    final anchor = GlobalKey();
    showPlayerSheet<void>(
      context,
      '切换频道',
      StatefulBuilder(
        builder: (sheet, update) => ListenableBuilder(
          listenable: c,
          builder: (_, _) {
            if (!mounted) return const SizedBox.shrink();
            void sync() {
              if (sheet.mounted) update(() {});
            }

            final list = entries;
            final selected = list.indexWhere(current);
            return Column(
              children: [
                filters(
                  sync: sync,
                  close: () => Navigator.pop(sheet),
                  onLocate: () {
                    locate();
                    sync();
                    WidgetsBinding.instance.addPostFrameCallback((_) {
                      final target = anchor.currentContext;
                      if (target != null) {
                        Scrollable.ensureVisible(target, alignment: .5);
                      }
                    });
                  },
                ),
                for (final (i, ch) in list.indexed)
                  KeyedSubtree(
                    key: i == selected ? anchor : null,
                    child: row(ch, () => Navigator.pop(sheet)),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget row(LiveChannelEntry ch, [VoidCallback? close]) {
    final p = PlayerPalette.of(context);
    final active = current(ch);
    return InkWell(
      key: ValueKey(ch.id),
      onTap: () {
        close?.call();
        c.tune(ch);
      },
      child: Container(
        height: 64,
        padding: const EdgeInsets.symmetric(horizontal: 10),
        decoration: BoxDecoration(
          color: active ? p.soft : null,
          borderRadius: BorderRadius.circular(11),
          border: Border(bottom: BorderSide(color: p.line)),
        ),
        child: Row(
          children: [
            SizedBox(width: 74, child: ChannelLogo(ch)),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text(
                    ch.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontWeight: FontWeight.w600,
                      color: active ? p.accent : p.ink,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    active ? c.nowProgram?.title ?? '暂无节目信息' : ch.groupKey,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12,
                      color: active ? p.accent : p.muted,
                    ),
                  ),
                ],
              ),
            ),
            Icon(
              active ? Icons.graphic_eq : Icons.play_circle_outline,
              color: active ? p.accent : p.ink,
              size: 22,
            ),
          ],
        ),
      ),
    );
  }

  Widget filters({
    VoidCallback? sync,
    VoidCallback? close,
    VoidCallback? onLocate,
  }) {
    final p = PlayerPalette.of(context);
    return LayoutBuilder(
      builder: (context, box) => SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: SizedBox(
          width: box.maxWidth.clamp(248, double.infinity),
          child: Row(
            children: [
              Expanded(
                child: Row(
                  children: [
                    Flexible(
                      child: LivePicker(
                        compact: box.maxWidth < 314,
                        id: 'source',
                        label: source,
                        items: {for (final s in c.sources) s.key: s.name},
                        selected: c.selectedSource,
                        choose: (key) {
                          if (key != c.selectedSource) {
                            close?.call();
                            c.selectSource(key);
                          }
                        },
                      ),
                    ),
                    const SizedBox(width: 8),
                    Flexible(
                      child: LivePicker(
                        compact: box.maxWidth < 314,
                        id: 'group',
                        label: group == saved ? '收藏' : group ?? '全部分组',
                        items: {
                          '': '全部',
                          for (final g in c.groups.keys) g: g,
                          saved: '收藏',
                        },
                        selected: group ?? '',
                        choose: (g) {
                          if (!mounted) return;
                          setState(() => group = g.isEmpty ? null : g);
                          sync?.call();
                        },
                      ),
                    ),
                  ],
                ),
              ),
              for (final a in [
                (
                  Icons.refresh,
                  '刷新',
                  () async {
                    await refresh();
                    sync?.call();
                  },
                ),
                (Icons.my_location, '定位当前频道', onLocate ?? locate),
              ])
                SizedBox.square(
                  dimension: 44,
                  child: IconButton(
                    color: p.ink,
                    tooltip: a.$2,
                    onPressed: a.$3,
                    icon: Icon(a.$1, size: 21),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget meta(bool wide) {
    final p = PlayerPalette.of(context);
    final ch = channel;
    return Padding(
      padding: wide
          ? const EdgeInsets.fromLTRB(26, 14, 26, 14)
          : const EdgeInsets.fromLTRB(17, 10, 17, 13),
      child: Column(
        children: [
          Row(
            children: [
              if (ch != null) ChannelLogo(ch, fallbackName: true),
              Expanded(
                child: Text(
                  ' · ${ch?.groupKey ?? ''}　$source',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: p.muted),
                ),
              ),
              SizedBox.square(
                dimension: 44,
                child: IconButton(
                  key: const ValueKey('live-favorite'),
                  tooltip: c.hasFavorite ? '取消收藏' : '收藏本台',
                  onPressed: c.currentChannel == null ? null : c.toggleFavorite,
                  icon: Icon(
                    c.hasFavorite ? Icons.star : Icons.star_border,
                    color: c.hasFavorite ? p.accent : p.ink,
                  ),
                ),
              ),
            ],
          ),
          if (!wide)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: InkWell(
                key: const ValueKey('live-guide'),
                onTap: guide,
                child: Container(
                  height: 46,
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  decoration: BoxDecoration(
                    color: p.surface,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Row(
                    children: [
                      Text(
                        '正播  ',
                        style: TextStyle(color: p.accent, fontSize: 13),
                      ),
                      Expanded(
                        child: Text(
                          c.nowProgram?.title ?? '节目单暂无当前节目',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(color: p.ink, fontSize: 13),
                        ),
                      ),
                      Text(
                        '节目单',
                        style: TextStyle(color: p.muted, fontSize: 13),
                      ),
                      Icon(Icons.keyboard_arrow_down, color: p.muted, size: 18),
                    ],
                  ),
                ),
              ),
            )
          else ...[
            Row(
              children: [
                Expanded(
                  child: Text(
                    '节目单',
                    style: TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 19,
                      color: p.ink,
                    ),
                  ),
                ),
                TextButton(
                  key: const ValueKey('live-guide'),
                  style: TextButton.styleFrom(foregroundColor: p.muted),
                  onPressed: guide,
                  child: const Text('全天 ›'),
                ),
              ],
            ),
            if (c.nowProgram == null) const Text('节目单暂无当前节目'),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  for (final e in c.epg.where(
                    (e) =>
                        e == c.nowProgram ||
                        (e.startAt?.isAfter(DateTime.now()) ?? false),
                  ))
                    Padding(
                      padding: const EdgeInsets.only(right: 11),
                      child: TextButton(
                        onPressed: guide,
                        style: TextButton.styleFrom(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 20,
                            vertical: 13,
                          ),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(11),
                          ),
                          backgroundColor: e == c.nowProgram
                              ? p.soft
                              : p.surface,
                          foregroundColor: e == c.nowProgram ? p.accent : p.ink,
                        ),
                        child: Text(
                          '${time(e)} ${e == c.nowProgram ? '· 正播' : ''}\n${e.title}',
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ],
          if (!c.reconnecting && c.message != null)
            Text(c.message!, style: TextStyle(color: p.muted)),
        ],
      ),
    );
  }

  Widget rail(bool wide) {
    final list = entries;
    return ListView.builder(
      controller: scroll,
      key: const PageStorageKey<String>('live-channels'),
      padding: const EdgeInsets.symmetric(horizontal: 18),
      itemCount: list.isEmpty ? 2 : list.length + 1,
      findChildIndexCallback: (key) {
        final index = list.indexWhere((ch) => ValueKey(ch.id) == key);
        return index < 0 ? null : index + 1;
      },
      itemBuilder: (_, i) => i == 0
          ? Padding(
              padding: EdgeInsets.only(
                top: wide ? 14 : 0,
                bottom: wide ? 7 : 0,
              ),
              child: filters(),
            )
          : list.isEmpty
          ? const Center(child: Text('暂无收藏'))
          : row(list[i - 1]),
    );
  }

  Widget? failure() {
    final target = c.failedChannel ?? c.pendingChannel;
    if (target == null) return null;
    if (c.error == null && !c.reconnecting) {
      return const Center(child: CircularProgressIndicator());
    }
    final lines = c.alternativesFor(target);
    return ColoredBox(
      color: const Color(0xdf05080c),
      child: Center(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (c.reconnecting)
                const Icon(Icons.refresh, color: Color(0xffffab60)),
              Text(
                c.error == null
                    ? c.message ?? '正在连接'
                    : (c.error!.contains('停止更新') ? '此线路暂时没有新画面' : '直播连接中断'),
                style: const TextStyle(fontWeight: FontWeight.bold),
                textAlign: TextAlign.center,
              ),
              if (c.error != null)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                    c.error!,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      color: Color(0xffc2c6d0),
                      fontSize: 12,
                    ),
                  ),
                ),
              if (c.reconnecting)
                const Text('暂时失去连接，正在追赶直播进度', style: TextStyle(fontSize: 12)),
              const SizedBox(height: 10),
              Wrap(
                alignment: WrapAlignment.center,
                spacing: 8,
                children: [
                  TextButton(
                    style: TextButton.styleFrom(
                      backgroundColor: PlayerPalette.of(context).surface,
                      foregroundColor: PlayerPalette.of(context).ink,
                      minimumSize: const Size(54, 44),
                    ),
                    onPressed: () => c.tune(target),
                    child: const Text('重试'),
                  ),
                  FilledButton(
                    style: dawnAction(),
                    onPressed: channels,
                    child: const Text('切换频道'),
                  ),
                  if (lines.isNotEmpty)
                    PopupMenuButton<LiveChannelEntry>(
                      key: const ValueKey('live-change-line'),
                      tooltip: '切换同台线路',
                      onSelected: c.tune,
                      itemBuilder: (_) => [
                        for (final (i, line) in lines.indexed)
                          PopupMenuItem(
                            value: line,
                            child: Text('备选 ${i + 1} · ${line.name}'),
                          ),
                      ],
                      child: const SizedBox(
                        height: 44,
                        child: Center(widthFactor: 1, child: Text('切换线路')),
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget transport({VoidCallback? exit, VoidCallback? volume}) => Row(
    children: [
      Container(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 4),
        decoration: BoxDecoration(
          color: const Color(0xffee5035),
          borderRadius: BorderRadius.circular(5),
        ),
        child: const Text('直播', style: TextStyle(fontSize: 11)),
      ),
      stageButton(Icons.skip_previous, '上一台', () => step(-1)),
      stageButton(Icons.skip_next, '下一台', () => step(1)),
      if (c.transferMbps case final rate?)
        Expanded(
          child: Text(
            '${rate.toStringAsFixed(1)} Mbps',
            key: const ValueKey('live-transfer-rate'),
            textAlign: TextAlign.end,
            maxLines: 1,
            style: const TextStyle(fontSize: 10),
          ),
        )
      else
        const Spacer(),
      if (volume != null) stageButton(Icons.volume_up_outlined, '音量', volume),
      if (exit != null) ...[
        stageAction('频道', channels),
        stageAction('节目单', guide),
      ],
      if (exit != null)
        stageButton(Icons.fullscreen_exit, '退出全屏', exit)
      else
        stageButton(Icons.fullscreen, '进入全屏', widget.fullscreen),
    ],
  );
  Widget video({double? height}) {
    final playing = c.phase == LivePhase.playing;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (c.requiresUpgrade)
          Container(
            width: double.infinity,
            color: const Color(0xFFB45309),
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
            child: const Text(
              '当前直播源需要更新客户端版本，部分播放方式不可用',
              textAlign: TextAlign.center,
              style: TextStyle(color: Colors.white, fontSize: 12),
            ),
          ),
        SizedBox(
          height: height ?? MediaQuery.sizeOf(context).width * 9 / 16,
          child: VideoStage(
            output: widget.output,
            surface: pictureSurface,
            remoteStep: step,
            playKey: const ValueKey('live-pause'),
            title: channel?.name ?? '直播',
            back: c.stop,
            settings: settings,
            playing: playing,
            toggle: playing ? c.pause : c.play,
            obstruction: failure(),
            bottom: transport(),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, box) {
        final wide = box.maxWidth > box.maxHeight && box.maxWidth >= 600;
        final p = PlayerPalette.of(context);
        return ColoredBox(
          color: p.background,
          child: wide
              ? Row(
                  children: [
                    Expanded(
                      flex: 65,
                      child: Column(
                        children: [
                          video(
                            height: (box.maxWidth * .65 * 9 / 16).clamp(
                              0,
                              box.maxHeight * .76,
                            ),
                          ),
                          Expanded(
                            child: SingleChildScrollView(child: meta(true)),
                          ),
                        ],
                      ),
                    ),
                    Expanded(flex: 35, child: rail(true)),
                  ],
                )
              : Column(
                  children: [
                    video(height: box.maxWidth * 9 / 16),
                    meta(false),
                    Expanded(child: rail(false)),
                  ],
                ),
        );
      },
    );
  }
}

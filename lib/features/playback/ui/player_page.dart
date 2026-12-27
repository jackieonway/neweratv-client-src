import 'package:neweratv/core/widgets/dawn_layout.dart';
import 'package:neweratv/features/playback/data/playback_preferences.dart';

import 'playback_output.dart';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/theme/player_v2.dart';
import 'vod_info.dart';
import 'video_stage.dart';
import '../../discovery/domain/discovery_controller.dart';
import '../data/playback_models.dart';
import '../domain/playback_controller.dart';
import 'detail_page.dart' show formatPlaybackTime;
import 'immersive_playback.dart';
import 'vod_panels.dart';
import 'vod_scrub.dart';

/// 播放页：画面、播放/暂停、可定位进度条、上下集、倍速、换源与偏好面板。
/// 切后台与离开前补写由生命周期观察与 PopScope 完成。
class PlayerPage extends StatefulWidget {
  const PlayerPage({
    super.key,
    required this.controller,
    this.discovery,
    this.immersivePlatform = const AndroidImmersivePlatform(),
  });

  final PlaybackController controller;
  final DiscoveryController? discovery;
  final ImmersivePlatform immersivePlatform;

  @override
  State<PlayerPage> createState() => _PlayerPageState();
}

class _PlayerPageState extends State<PlayerPage> with WidgetsBindingObserver {
  late final _scrub = VodScrub(widget.controller);
  late final output = PlaybackOutput(
    url: () {
      final c = widget.controller;
      final m = c.media;
      return m != null && m.hasEpisode(c.selectedEpisode)
          ? m.episodes[c.selectedEpisode]
          : null;
    },
    pause: () => widget.controller.pause(),
    isPlaying: () => widget.controller.phase == PlaybackPhase.playing,
    position: () => widget.controller.position,
  );
  @override
  void initState() {
    super.initState();
    output.addListener(_onChanged);
    WidgetsBinding.instance.addObserver(this);
    widget.controller.addListener(_onChanged);
    widget.controller.preferences?.addListener(_onChanged);
  }

  @override
  void dispose() {
    _scrub.dispose();
    WidgetsBinding.instance.removeObserver(this);
    widget.controller.removeListener(_onChanged);
    widget.controller.preferences?.removeListener(_onChanged);
    output.dispose();
    super.dispose();
  }

  void _onChanged() {
    if (mounted) setState(() {});
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // 切后台补写：paused/inactive 都算离开前台。
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive) {
      widget.controller.onAppLifecyclePaused();
    }
  }

  bool _immersiveOpen = false, _leaving = false;
  void _step(int delta) {
    final c = widget.controller;
    if (c.switching) return;
    if (delta > 0) {
      c.nextEpisode();
    } else {
      c.previousEpisode();
    }
  }

  void _seek(int seconds) {
    final c = widget.controller;
    c.seekByUser(c.position + Duration(seconds: seconds));
  }

  Widget? _videoSurface() {
    final controller = widget.controller;
    return fitVideo(
      controller.adapterSurface(),
      controller.preferences?.preferences.pictureMode ?? PictureMode.contain,
    );
  }

  Future<void> _fullscreen() async {
    if (_immersiveOpen || _leaving) return;
    final controller = widget.controller;
    setState(() => _immersiveOpen = true);
    await WidgetsBinding.instance.endOfFrame;
    if (!mounted) return;
    try {
      await ImmersivePlayback.open(
        context,
        ImmersivePlayback(
          playerVolume: controller.volume,
          output: output,
          listenable: Listenable.merge([controller, controller.preferences]),
          surface: _videoSurface,
          title: () =>
              '${controller.media?.title ?? '点播'} · ${controller.media?.episodeTitle(controller.selectedEpisode) ?? ''}',
          remoteStep: _step,
          remoteSeek: _seek,
          isPlaying: () => controller.phase == PlaybackPhase.playing,
          togglePlayback: () => controller.phase == PlaybackPhase.playing
              ? controller.pause()
              : controller.play(),
          settings: (ctx) => openVodPreferences(ctx, controller),
          scrub: _scrub,
          hold: controller.temporarySpeed,
          controls: (ctx, exit, volume) => VodTransport(
            controller: controller,
            scrub: _scrub,
            fullscreen: exit,
            volume: volume,
            episodes: () =>
                openVodEpisodes(ctx, controller, controller.selectEpisode),
          ),
          platform: widget.immersivePlatform,
        ),
      );
    } finally {
      if (mounted) setState(() => _immersiveOpen = false);
    }
  }

  Future<bool> _stop() async {
    if (_leaving) return false;
    final controller = widget.controller;
    setState(() => _leaving = true);
    // 先提交一个不引用视频纹理的画面，再释放原生适配器。
    // 直接在尚未摘除纹理时释放，退出动画仍可能采样旧 Surface。
    await WidgetsBinding.instance.endOfFrame;
    if (!mounted) return false;
    await controller.stopPlayback();
    return mounted;
  }

  Future<void> _leave() async {
    if (!await _stop()) return;
    if (mounted && Navigator.of(context).canPop()) {
      Navigator.of(context).pop();
    }
  }

  int tab = 0;
  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final m = c.media;
    final p = PlayerPalette.of(context);
    final playing = c.phase == PlaybackPhase.playing;
    if (m == null) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    void prefs() => openVodPreferences(context, c);
    void sources() => openVodSources(context, c);
    void episodes() => openVodEpisodes(context, c, c.selectEpisode);
    if (output.pip && !_immersiveOpen) {
      return ColoredBox(
        color: Colors.black,
        child: Center(child: _videoSurface()),
      );
    }
    final stage = VideoStage(
      remoteStep: _step,
      remoteSeek: _seek,
      output: output,
      surface: _leaving || _immersiveOpen ? null : _videoSurface(),
      title: '${m.title} · ${m.episodeTitle(c.selectedEpisode)}',
      back: _leave,
      backLabel: '返回（自动保存进度）',
      backKey: const ValueKey('player-back'),
      settingsKey: const ValueKey('player-prefs'),
      settings: prefs,
      playing: playing,
      playKey: const ValueKey('player-toggle'),
      toggle: playing ? c.pause : c.play,
      bottom: ListenableBuilder(
        listenable: _scrub,
        builder: (_, _) => VodTransport(
          controller: c,
          scrub: _scrub,
          fullscreen: _fullscreen,
          episodes: episodes,
        ),
      ),
      obstruction: switch (c.phase) {
        PlaybackPhase.loadingMedia => const Center(
          child: CircularProgressIndicator(),
        ),
        PlaybackPhase.failed => ColoredBox(
          color: const Color(0xe005080c),
          child: Center(
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text(
                    '当前片源暂时不可用',
                    style: TextStyle(fontWeight: FontWeight.bold),
                  ),
                  if (c.position > Duration.zero)
                    Text(
                      '已保留${m.episodeTitle(c.selectedEpisode)} · ${formatPlaybackTime(c.position)} 的播放位置',
                      style: const TextStyle(
                        fontSize: 12,
                        color: Colors.white70,
                      ),
                    ),
                  const SizedBox(height: 6),
                  Text(
                    c.error?.kind == PlaybackErrorKind.network
                        ? '网络错误：媒体加载失败'
                        : '解码失败：请重试或切换片源',
                    style: const TextStyle(fontSize: 12, color: Colors.white70),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      VodPill('重试', c.retryPlayback),
                      const SizedBox(width: 10),
                      FilledButton(
                        style: dawnAction(),
                        onPressed: sources,
                        child: const Text('切换片源'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
        _ => null,
      },
    );
    final page = PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _leave();
      },
      child: Scaffold(
        backgroundColor: p.background,
        body: SafeArea(
          child: LayoutBuilder(
            builder: (context, bounds) {
              final wide =
                  bounds.maxWidth > bounds.maxHeight && bounds.maxWidth >= 600;
              final left = Column(
                children: [
                  SizedBox(
                    height: (bounds.maxWidth * (wide ? 0.65 : 1) * 9 / 16)
                        .clamp(0, bounds.maxHeight * (wide ? 0.76 : .58)),
                    child: stage,
                  ),
                  Expanded(
                    child: SingleChildScrollView(
                      key: const ValueKey('player-details-scroll'),
                      child: VodInfo(
                        key: ValueKey(m.key),
                        controller: c,
                        wide: wide,
                        onEpisode: c.selectEpisode,
                        beforeSearch: _stop,
                        discovery: widget.discovery,
                        settings: prefs,
                        sources: sources,
                        episodes: episodes,
                      ),
                    ),
                  ),
                ],
              );
              if (!wide) return left;
              return Row(
                children: [
                  Expanded(flex: 65, child: left),
                  Expanded(
                    flex: 35,
                    child: ListView(
                      padding: const EdgeInsets.fromLTRB(18, 12, 18, 20),
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            for (final (i, label) in ['选集', '片源', '简介'].indexed)
                              Flexible(
                                child: VodPill(
                                  label,
                                  () => setState(() => tab = i),
                                  selected: tab == i,
                                ),
                              ),
                          ],
                        ),
                        if (tab == 0) ...[
                          const SizedBox(height: 8),
                          Row(
                            children: [
                              Expanded(
                                child: Text(
                                  '全 ${m.episodeCount} 集',
                                  style: TextStyle(
                                    color: p.ink,
                                    fontWeight: FontWeight.bold,
                                    fontSize: 19,
                                  ),
                                ),
                              ),
                              if (c.preferences case final prefs?)
                                TextButton.icon(
                                  style: TextButton.styleFrom(
                                    foregroundColor: p.muted,
                                  ),
                                  icon: const Icon(Icons.swap_vert, size: 18),
                                  onPressed: () => prefs.setReverseOrder(
                                    !prefs.preferences.reverseOrder,
                                  ),
                                  label: Text(
                                    prefs.preferences.reverseOrder
                                        ? '倒序'
                                        : '正序',
                                  ),
                                ),
                            ],
                          ),
                          VodEpisodes(
                            controller: c,
                            select: c.selectEpisode,
                            grid: true,
                          ),
                        ] else if (tab == 1) ...[
                          VodSources(
                            key: ObjectKey(m),
                            controller: c,
                            inline: true,
                          ),
                        ] else
                          VodAbout(c, widget.discovery),
                      ],
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
    if (Theme.of(context).platform != TargetPlatform.windows) return page;
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): _leave,
        const SingleActivator(LogicalKeyboardKey.keyF): _fullscreen,
        if (playing || c.phase == PlaybackPhase.paused) ...{
          const SingleActivator(LogicalKeyboardKey.space): playing
              ? c.pause
              : c.play,
          const SingleActivator(LogicalKeyboardKey.arrowLeft): () =>
              c.seekByUser(c.position - const Duration(seconds: 10)),
          const SingleActivator(LogicalKeyboardKey.arrowRight): () =>
              c.seekByUser(c.position + const Duration(seconds: 10)),
        },
      },
      child: Focus(autofocus: true, child: page),
    );
  }
}

class VodTransport extends StatelessWidget {
  const VodTransport({
    super.key,
    required this.controller,
    required this.scrub,
    required this.fullscreen,
    required this.episodes,
    this.volume,
  });
  final PlaybackController controller;
  final VodScrub scrub;
  final VoidCallback fullscreen, episodes;
  final VoidCallback? volume;
  @override
  Widget build(BuildContext context) {
    final c = controller;
    final duration = c.duration ?? Duration.zero;
    final ms = duration.inMilliseconds;
    final position = scrub.target ?? c.position;
    final current = position.inMilliseconds.clamp(0, ms);
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(
          height: 44,
          child: Transform.translate(
            offset: const Offset(0, 12),
            transformHitTests: false,
            child: SliderTheme(
              data: SliderTheme.of(context).copyWith(
                trackHeight: 4,
                showValueIndicator: volume == null
                    ? ShowValueIndicator.onDrag
                    : ShowValueIndicator.never,
                padding: EdgeInsets.zero,
                thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 5),
                overlayShape: SliderComponentShape.noOverlay,
              ),
              child: Listener(
                onPointerCancel: (_) => scrub.cancel(),
                child: Slider(
                  key: const ValueKey('player-seek'),
                  label: formatPlaybackTime(position),
                  activeColor: const Color(0xffffab60),
                  inactiveColor: Colors.white30,
                  value: ms == 0 ? 0 : current / ms,
                  onChangeStart: (_) => scrub.begin(),
                  onChanged: ms <= 0 ? null : scrub.moveTo,
                  onChangeEnd: (_) => scrub.commit(),
                ),
              ),
            ),
          ),
        ),
        Row(
          children: [
            stageButton(
              Icons.skip_next,
              '下一集',
              c.selectedEpisode + 1 < c.media!.episodeCount
                  ? c.nextEpisode
                  : null,
              key: const ValueKey('player-next'),
            ),
            Expanded(
              child: Align(
                alignment: Alignment.centerLeft,
                child: FittedBox(
                  child: Text(
                    '${formatPlaybackTime(position)} / ${formatPlaybackTime(duration)}',
                    style: const TextStyle(fontSize: 12),
                  ),
                ),
              ),
            ),
            if (volume != null)
              stageButton(Icons.volume_up_outlined, '音量', volume),
            stageAction(
              '${c.speed}×',
              () => openVodSpeed(context, c),
              key: const ValueKey('player-speed'),
            ),
            if (volume != null) stageAction('选集', episodes),
            if (volume == null)
              stageButton(Icons.fullscreen, '全屏', fullscreen)
            else
              stageButton(Icons.fullscreen_exit, '退出全屏', fullscreen),
          ],
        ),
      ],
    );
  }
}

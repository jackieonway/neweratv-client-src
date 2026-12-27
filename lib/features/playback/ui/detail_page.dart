import 'package:neweratv/core/widgets/dawn_layout.dart';

import 'dart:async';

import 'package:flutter/material.dart';

import '../../../core/theme/player_v2.dart';
import '../../discovery/ui/content_poster.dart';
import '../../discovery/ui/open_content.dart';

import '../data/playback_models.dart';
import '../../discovery/domain/discovery_controller.dart';
import '../domain/playback_controller.dart';
import 'player_page.dart';
import 'vod_info.dart';
import 'vod_panels.dart';

/// 详情页：海报、元信息、简介、分集列表与续看横幅。
/// 认证失败与解码失败分别提示；缺集请求不覆盖旧进度。
class DetailPage extends StatefulWidget {
  const DetailPage({
    super.key,
    required this.controller,
    required this.target,
    this.autoPlay = true,
    this.discovery,
    this.scopeChanges,
    this.isScopeCurrent,
  });

  final PlaybackController controller;
  final bool autoPlay;
  final PlaybackTarget target;
  final DiscoveryController? discovery;
  final Listenable? scopeChanges;
  final bool Function()? isScopeCurrent;

  @override
  State<DetailPage> createState() => _DetailPageState();
}

class _DetailPageState extends State<DetailPage> {
  bool _playerOpened = false;
  bool _scopeClosed = false;
  Route<void>? _playerRoute;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onChanged);
    widget.scopeChanges?.addListener(_onScopeChanged);
    // 延迟到微任务再 open：open 的首个通知不得发生在构建期间。
    scheduleMicrotask(() {
      if (!mounted) return;
      _onScopeChanged();
      if (!_scopeClosed) {
        unawaited(
          widget.controller.open(widget.target, autoPlay: widget.autoPlay),
        );
      }
    });
  }

  @override
  void dispose() {
    widget.scopeChanges?.removeListener(_onScopeChanged);
    widget.controller.removeListener(_onChanged);
    // 离开前补写并释放播放器；close 内部有幂等保护。
    widget.controller.close();
    super.dispose();
  }

  void _onScopeChanged() {
    if (!mounted || _scopeClosed || widget.isScopeCurrent?.call() != false) {
      return;
    }
    _scopeClosed = true;
    unawaited(widget.controller.stopPlayback());
    final navigator = Navigator.of(context);
    final detailRoute = ModalRoute.of(context);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!navigator.mounted) return;
      final playerRoute = _playerRoute;
      if (playerRoute != null && playerRoute.isActive) {
        navigator.removeRoute(playerRoute);
      }
      if (detailRoute != null && detailRoute.isActive) {
        navigator.removeRoute(detailRoute);
      }
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  void _onChanged() {
    if (!mounted || _scopeClosed) return;
    setState(() {});
    // 首帧开始后自动进入播放页：续看意图直达恢复现场。
    final phase = widget.controller.phase;
    if (!_playerOpened &&
        (phase == PlaybackPhase.playing || phase == PlaybackPhase.paused)) {
      _openPlayerAndSelect(-1);
    }
  }

  Future<void> _openPlayerAndSelect(int index) async {
    if (_playerOpened) return;
    _playerOpened = true;
    if (index >= 0) {
      await widget.controller.selectEpisode(index);
    }
    if (!mounted || _scopeClosed) return;
    final route = MaterialPageRoute<void>(
      builder: (_) => PlayerPage(
        controller: widget.controller,
        discovery: widget.discovery,
      ),
    );
    _playerRoute = route;
    await Navigator.of(context).push(route);
    _playerRoute = null;
    _playerOpened = false;
  }

  void _openEpisode(int index) {
    // 显式选集永远生效，不被自动逻辑替换。
    _openPlayerAndSelect(index);
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    final phase = controller.phase;

    final p = PlayerPalette.of(context);
    final m = controller.media;
    final wide = MediaQuery.orientationOf(context) == Orientation.landscape;
    if (m == null ||
        phase == PlaybackPhase.loadingDetail ||
        phase == PlaybackPhase.failed) {
      return Scaffold(
        appBar: AppBar(title: const Text('影片详情')),
        body: phase == PlaybackPhase.failed
            ? _FailureView(
                controller: controller,
                target: widget.target,
                autoPlay: widget.autoPlay,
              )
            : Center(
                child: Padding(
                  padding: const EdgeInsets.all(20),
                  child: ContentLoading(
                    title: widget.target.title,
                    label: '正在加载影片详情…',
                  ),
                ),
              ),
      );
    }
    final score = m.score.isNotEmpty
        ? m.score
        : widget.discovery?.metadata(m)?.rate ?? '';
    final preparing = phase == PlaybackPhase.loadingMedia;
    final canResume =
        controller.recordExists &&
        controller.recordEpisode >= 1 &&
        controller.recordEpisode <= m.episodeCount;
    return Scaffold(
      backgroundColor: p.background,
      body: SafeArea(
        child: SingleChildScrollView(
          child: Column(
            children: [
              Padding(
                padding: EdgeInsets.fromLTRB(
                  wide ? 23 : 13,
                  wide ? 17 : 12,
                  wide ? 23 : 13,
                  wide ? 17 : 9,
                ),
                child: Row(
                  children: [
                    IconButton(
                      onPressed: () => Navigator.maybePop(context),
                      icon: Icon(Icons.chevron_left, color: p.ink),
                    ),
                    Expanded(
                      child: Text(
                        '影片详情',
                        style: TextStyle(
                          color: p.ink,
                          fontWeight: FontWeight.bold,
                          fontSize: 25,
                        ),
                      ),
                    ),
                    VodFavorite(controller: controller, media: m),
                  ],
                ),
              ),
              Padding(
                padding: EdgeInsets.symmetric(horizontal: wide ? 28 : 18),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(19),
                  child: SizedBox(
                    height: wide ? 355 : 300,
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        ContentPoster(
                          placeholderAlignment: const Alignment(0, -.7),
                          url: m.poster,
                          api: widget.discovery?.api,
                          proxyType: widget.discovery?.proxyType ?? '',
                        ),
                        Container(
                          decoration: const BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                              colors: [Colors.black26, Colors.black87],
                            ),
                          ),
                          padding: const EdgeInsets.all(23),
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.end,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                [
                                  if (score.isNotEmpty) '$score 分',
                                  '全 ${m.episodeCount} 集',
                                ].join('　/　'),
                                style: const TextStyle(color: Colors.white),
                              ),
                              Text(
                                m.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: Colors.white,
                                  fontSize: wide ? 40 : 30,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                              const SizedBox(height: 14),
                              FilledButton.icon(
                                key: const ValueKey('resume-button'),
                                style: dawnAction(),
                                onPressed: preparing
                                    ? null
                                    : canResume
                                    ? controller.resumeFromRecord
                                    : () => _openEpisode(
                                        controller.selectedEpisode,
                                      ),
                                icon: preparing
                                    ? const SizedBox.square(
                                        dimension: 18,
                                        child: CircularProgressIndicator(
                                          strokeWidth: 2,
                                        ),
                                      )
                                    : const Icon(Icons.play_arrow_outlined),
                                label: Text(
                                  preparing
                                      ? '正在准备播放…'
                                      : canResume
                                      ? '续看第 ${controller.recordEpisode} 集'
                                      : '立即播放',
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              SizedBox(height: wide ? 28 : 20),
              VodInfo(
                key: ValueKey(m.key),
                detail: true,
                controller: controller,
                onEpisode: _openEpisode,
                beforeSearch: () async {
                  await controller.stopPlayback();
                  return mounted;
                },
                settings: () => openVodPreferences(context, controller),
                sources: () => openVodSources(context, controller),
                episodes: () =>
                    openVodEpisodes(context, controller, _openEpisode),
                discovery: widget.discovery,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _FailureView extends StatelessWidget {
  const _FailureView({
    required this.controller,
    required this.target,
    required this.autoPlay,
  });
  final bool autoPlay;

  final PlaybackController controller;
  final PlaybackTarget target;

  @override
  Widget build(BuildContext context) {
    final error = controller.error;
    final kind = error?.kind ?? PlaybackErrorKind.parse;
    final icon = switch (kind) {
      PlaybackErrorKind.auth => Icons.lock_rounded,
      PlaybackErrorKind.siteWarning => Icons.warning_amber_rounded,
      PlaybackErrorKind.decode => Icons.motion_photos_off_rounded,
      PlaybackErrorKind.missingEpisode => Icons.filter_none_rounded,
      _ => Icons.wifi_off_rounded,
    };
    final hint = switch (kind) {
      PlaybackErrorKind.auth => '请重新登录后再试',
      PlaybackErrorKind.decode => '该媒体格式可能不受当前设备支持',
      PlaybackErrorKind.missingEpisode => '旧进度未受影响，可从其他集继续',
      _ => '请检查网络后重试',
    };
    final theme = Theme.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              icon,
              size: 52,
              color: theme.colorScheme.onSurface.withValues(alpha: 0.6),
            ),
            const SizedBox(height: 16),
            Text(playbackErrorTitle(kind), style: theme.textTheme.titleMedium),
            const SizedBox(height: 8),
            Text(
              '${error?.message ?? '未知错误'}\n$hint',
              style: theme.textTheme.bodyMedium,
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 20),
            FilledButton.icon(
              onPressed: () => controller.open(target, autoPlay: autoPlay),
              icon: const Icon(Icons.refresh_rounded),
              label: const Text('重试'),
            ),
          ],
        ),
      ),
    );
  }
}

String playbackErrorTitle(PlaybackErrorKind kind) => switch (kind) {
  PlaybackErrorKind.auth => '登录状态已失效',
  PlaybackErrorKind.siteWarning => '站点访问受限',
  PlaybackErrorKind.decode => '解码失败',
  PlaybackErrorKind.missingEpisode => '该集已失效',
  PlaybackErrorKind.emptySource => '无可播放分集',
  PlaybackErrorKind.parse => '详情解析失败',
  PlaybackErrorKind.network => '网络错误',
  PlaybackErrorKind.cancelled => '已取消',
};

/// 播放时间格式：分:秒 / 时:分:秒。
String formatPlaybackTime(Duration value) {
  final total = value.inSeconds;
  final hours = total ~/ 3600;
  final minutes = (total % 3600) ~/ 60;
  final seconds = total % 60;
  String two(int value) => value.toString().padLeft(2, '0');
  return hours > 0
      ? '$hours:${two(minutes)}:${two(seconds)}'
      : '${two(minutes)}:${two(seconds)}';
}

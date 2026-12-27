import '../../playback/ui/playback_output.dart';

import 'dart:async';

import 'package:flutter/material.dart';

import '../../playback/domain/playback_preferences_controller.dart';
import 'live_viewer.dart';
import '../../../core/widgets/state_views.dart';
import '../../playback/ui/immersive_playback.dart';

import 'live_lobby.dart';
import '../domain/live_controller.dart';

/// 直播页：来源选择、分组频道列表、当前台、节目单与收藏。
/// 直播不写点播进度；预检成功才替换画面。
class LivePage extends StatefulWidget {
  const LivePage({
    super.key,
    required this.controller,
    this.autoFullscreen = false,
    this.preferences,
    this.immersivePlatform = const AndroidImmersivePlatform(),
  });

  final LiveController controller;
  final PlaybackPreferencesController? preferences;
  final ImmersivePlatform immersivePlatform;
  final bool autoFullscreen;

  @override
  State<LivePage> createState() => _LivePageState();
}

class _LivePageState extends State<LivePage> {
  final viewer = GlobalKey<LiveViewerState>();
  String? _group;
  String? _groupSource, _lastId, _lastSource;
  bool _immersiveOpen = false;
  bool _autoEnteredLandscape = false;

  bool _followingRotation = false;

  void _followRotation(bool enabled) {
    if (_followingRotation == enabled) return;
    _followingRotation = enabled;
    final platform = widget.immersivePlatform;
    if (platform is AndroidImmersivePlatform) {
      unawaited(platform.followLiveRotation(enabled));
    }
  }

  Future<void> _openImmersive({bool automatic = false}) async {
    final controller = widget.controller;
    if (_immersiveOpen || controller.currentChannel == null) return;
    _immersiveOpen = true;
    _autoEnteredLandscape = true;
    try {
      await ImmersivePlayback.open(
        context,
        ImmersivePlayback(
          playerVolume: controller.volume,
          followRotation: automatic,
          output: output,
          listenable: Listenable.merge([
            controller,
            viewer.currentState?.picture,
          ]),
          surface: () => viewer.currentState?.pictureSurface,
          title: () =>
              controller.currentChannel?.name ??
              controller.failedChannel?.name ??
              '直播',
          remoteStep: (delta) => viewer.currentState?.step(delta),
          isPlaying: () => controller.phase == LivePhase.playing,
          togglePlayback: () => controller.phase == LivePhase.playing
              ? controller.pause()
              : controller.play(),
          settings: (_) => viewer.currentState?.settings(),
          obstruction: () => viewer.currentState?.failure(),
          controls: (ctx, exit, volume) =>
              viewer.currentState?.transport(exit: exit, volume: volume) ??
              const SizedBox.shrink(),
          platform: widget.immersivePlatform,
        ),
      );
    } finally {
      if (mounted) setState(() => _immersiveOpen = false);
    }
  }

  late final output = PlaybackOutput(
    url: () => widget.controller.currentChannel?.url,
    pause: () => widget.controller.pause(),
    isPlaying: () => widget.controller.phase == LivePhase.playing,
  );
  @override
  void initState() {
    super.initState();
    output.addListener(_onChanged);
    widget.controller.addListener(_onChanged);
    _followRotation(widget.autoFullscreen && widget.controller.inPlayback);
    // 避免构建期同步 notify 触发 setState 断言。
    scheduleMicrotask(() {
      if (!mounted) return;
      if (widget.controller.sources.isEmpty) {
        widget.controller.loadSources();
      }
    });
  }

  @override
  void didUpdateWidget(LivePage oldWidget) {
    super.didUpdateWidget(oldWidget);
    _followRotation(widget.autoFullscreen && widget.controller.inPlayback);
  }

  @override
  void dispose() {
    _followRotation(false);
    widget.controller.removeListener(_onChanged);
    output.dispose();
    super.dispose();
  }

  void _onChanged() {
    final c = widget.controller;
    _followRotation(widget.autoFullscreen && c.inPlayback);
    if (c.currentChannel != null) {
      _lastId = c.currentChannel!.id;
      _lastSource = c.selectedSource;
    }
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    if (output.pip && !_immersiveOpen) {
      return ColoredBox(
        color: Colors.black,
        child: Center(child: controller.surface),
      );
    }
    final landscape =
        MediaQuery.orientationOf(context) == Orientation.landscape;
    if (!_immersiveOpen &&
        (!landscape || !controller.inPlayback || !widget.autoFullscreen)) {
      _autoEnteredLandscape = false;
    }
    if (widget.autoFullscreen &&
        landscape &&
        !_immersiveOpen &&
        !_autoEnteredLandscape &&
        controller.phase == LivePhase.playing &&
        ModalRoute.isCurrentOf(context) == true) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted &&
            widget.autoFullscreen &&
            !output.pip &&
            ModalRoute.isCurrentOf(context) == true &&
            MediaQuery.orientationOf(context) == Orientation.landscape &&
            controller.phase == LivePhase.playing) {
          unawaited(_openImmersive(automatic: true));
        }
      });
    }
    if (controller.phase == LivePhase.ready &&
        controller.currentChannel == null &&
        controller.sources.isNotEmpty) {
      return LiveLobby(
        key: ValueKey(controller.selectedSource),
        controller: controller,
        lastId: _lastSource == controller.selectedSource ? _lastId : null,
        onTune: (channel, group) {
          _group = group;
          _groupSource = controller.selectedSource;
          controller.tune(channel);
        },
      );
    }
    if (controller.inPlayback) {
      return LiveViewer(
        output: output,
        key: viewer,
        controller: controller,
        initialGroup: _groupSource == controller.selectedSource ? _group : null,
        preferences: widget.preferences,
        fullscreen: _openImmersive,
      );
    }
    if (controller.phase == LivePhase.failed) {
      return AppErrorView(
        message: controller.error ?? '直播加载失败',
        onRetry: controller.loadSources,
      );
    }
    if (controller.phase == LivePhase.ready) {
      return const AppEmptyView(
        title: '暂无直播来源',
        message: '请联系站点管理员配置直播源。',
        icon: Icons.live_tv_rounded,
      );
    }
    return const AppLoadingView(label: '正在加载直播…');
  }
}

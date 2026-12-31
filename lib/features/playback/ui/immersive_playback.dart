import '../../../core/navigation/tv_navigation.dart';
import 'playback_output.dart';

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'video_stage.dart';
import 'playback_indicators.dart';
import 'vod_scrub.dart';
import '../data/media_player_adapter.dart';
import 'volume_popup.dart';

/// 仅管理展示和系统窗口，不拥有媒体适配器或播放会话。
abstract interface class ImmersivePlatform {
  Future<void> enter({bool followRotation = false});
  Future<void> leave();
  Future<void> adjust({required bool brightness, required double delta});
}

class AndroidImmersivePlatform implements ImmersivePlatform {
  const AndroidImmersivePlatform();
  static const _channel = MethodChannel('neweratv/immersive_playback');

  Future<double?> readLevel(bool brightness) =>
      _channel.invokeMethod<double>(brightness ? 'brightness' : 'volume');

  Future<double?> writeLevel(bool brightness, double level) => _channel
      .invokeMethod<double>(brightness ? 'setBrightness' : 'setVolume', level);
  Future<void> _invoke(String method, [Object? arguments]) async {
    if (kIsWeb ||
        !<TargetPlatform>{
          TargetPlatform.android,
          TargetPlatform.iOS,
          TargetPlatform.macOS,
          TargetPlatform.linux,
        }.contains(defaultTargetPlatform)) {
      return;
    }
    await _channel.invokeMethod<void>(method, arguments);
  }

  Future<void> followLiveRotation(bool enabled) async {
    try {
      await _invoke('followLiveRotation', enabled);
    } on PlatformException {
      // 窗口不允许更改方向时仍可根据系统旋转进入全屏。
    } on MissingPluginException {
      // 测试宿主可能没有 Android 窗口通道。
    }
  }

  @override
  Future<void> enter({bool followRotation = false}) =>
      _invoke('enter', followRotation);

  @override
  Future<void> leave() => _invoke('leave');

  @override
  Future<void> adjust({required bool brightness, required double delta}) =>
      _invoke('adjust', {'brightness': brightness, 'delta': delta});
}

class ImmersivePlayback extends StatefulWidget {
  const ImmersivePlayback({
    super.key,
    required this.listenable,
    required this.surface,
    this.output,
    this.playerVolume,
    this.followRotation = false,
    required this.title,
    required this.isPlaying,
    required this.togglePlayback,
    this.controls,
    this.settings,
    this.scrub,
    this.hold,
    this.remoteStep,
    this.remoteSeek,
    this.obstruction,
    this.platform = const AndroidImmersivePlatform(),
  });

  final PlaybackOutput? output;
  final PlaybackVolume? playerVolume;
  final bool followRotation;
  final Listenable listenable;
  final Widget? Function() surface;
  final String Function() title;
  final bool Function() isPlaying;
  final Future<void> Function() togglePlayback;
  final ImmersivePlatform platform;
  final Widget Function(BuildContext, VoidCallback, VoidCallback)? controls;
  final ValueChanged<BuildContext>? settings;
  final VodScrub? scrub;
  final Future<void> Function(bool)? hold;
  final ValueChanged<int>? remoteStep, remoteSeek;
  final Widget? Function()? obstruction;

  static Future<void> open(BuildContext context, ImmersivePlayback screen) =>
      Navigator.of(context).push<void>(
        MaterialPageRoute<void>(builder: (_) => screen, fullscreenDialog: true),
      );

  @override
  State<ImmersivePlayback> createState() => _ImmersivePlaybackState();
}

class _LevelDrag {
  _LevelDrag(this.brightness);

  final bool brightness;
  double delta = 0;
  double? origin, level;
  bool unavailable = false, queued = false;
}

class _ImmersivePlaybackState extends State<ImmersivePlayback> {
  bool _locked = false, _hint = false, _holding = false;
  bool _closing = false;
  _LevelDrag? _level;
  Timer? _hideLevel;
  Timer? _hideControls;
  bool _controlsHidden = false;
  bool _wasPlaying = false;
  late Future<void> _operations;
  Future<void>? _restoration;

  @override
  void initState() {
    super.initState();
    _wasPlaying = widget.isPlaying();
    _armControlsHide();
    _operations = _run(
      () => widget.platform.enter(followRotation: widget.followRotation),
    );
  }

  Future<void> _run(Future<void> Function() operation) async {
    try {
      await operation();
    } on PlatformException {
      // 平台拒绝不应中断媒体会话；退出仍尝试恢复窗口。
    } on MissingPluginException {
      // 非 Android 测试宿主不提供窗口通道。
    }
  }

  Future<void> _restore() =>
      _restoration ??= _operations.then((_) => _run(widget.platform.leave));

  Future<void> _exit() async {
    if (_closing || _locked) return;
    _closing = true;
    _clearGestures();
    await _restore();
    if (mounted) Navigator.of(context).pop();
  }

  @override
  void dispose() {
    _hideLevel?.cancel();
    _hideControls?.cancel();
    if (_holding) widget.hold?.call(false);
    unawaited(_restore());
    super.dispose();
  }

  void _dismissIndicators() {
    _hideLevel?.cancel();
    _level = null;
    _hint = false;
  }

  void _armControlsHide() {
    _hideControls?.cancel();
    if (!widget.isPlaying() || _closing || _locked) return;
    _hideControls = Timer(const Duration(seconds: 5), () {
      if (!mounted || !widget.isPlaying() || _holding) return;
      setState(() => _controlsHidden = true);
    });
  }

  void _showControls() {
    if (_controlsHidden) setState(() => _controlsHidden = false);
    _armControlsHide();
  }

  void _clearGestures() {
    _dismissIndicators();
    widget.scrub?.cancel();
    _hold(false);
    _hideControls?.cancel();
  }

  void _startLevel(bool brightness) {
    if (_closing || _locked) return;
    final drag = _LevelDrag(brightness);
    setState(() {
      _dismissIndicators();
      _level = drag;
    });
    final platform = widget.platform;
    if (platform is! AndroidImmersivePlatform) {
      drag.unavailable = true;
      return;
    }
    _operations = _operations.then((_) async {
      await _run(() async {
        drag.origin = await platform.readLevel(brightness);
      });
      if (!mounted || _level != drag) return;
      setState(() {
        drag.level = drag.origin;
        drag.unavailable = drag.origin == null;
      });
    });
  }

  void _changeLevel(double delta) {
    final drag = _level;
    if (drag == null || _locked || _closing) return;
    drag.delta += delta;
    final platform = widget.platform;
    if (platform is! AndroidImmersivePlatform ||
        drag.queued ||
        drag.unavailable) {
      return;
    }
    // 合并等待平台响应期间的移动事件，始终从手势起点计算，避免逐帧取整丢失音量变化。
    drag.queued = true;
    _operations = _operations.then((_) async {
      drag.queued = false;
      final origin = drag.origin;
      if (origin == null || drag.unavailable) return;
      final target = (origin + drag.delta)
          .clamp(drag.brightness ? .05 : 0.0, 1.0)
          .toDouble();
      double? applied;
      await _run(() async {
        applied = await platform.writeLevel(drag.brightness, target);
      });
      if (!mounted || _level != drag) return;
      setState(() {
        drag.level = applied;
        drag.unavailable = applied == null;
      });
    });
  }

  void _finishLevel({bool cancelled = false}) {
    final drag = _level;
    if (drag == null) return;
    if (cancelled) {
      setState(() => _level = null);
      return;
    }
    if (widget.platform is! AndroidImmersivePlatform &&
        drag.delta.abs() >= .02) {
      _operations = _operations.then(
        (_) => _run(
          () => widget.platform.adjust(
            brightness: drag.brightness,
            delta: drag.delta,
          ),
        ),
      );
    }
    _hideLevel?.cancel();
    _hideLevel = Timer(const Duration(seconds: 2), () {
      if (mounted && _level == drag) setState(() => _level = null);
    });
  }

  bool _volumeOpen = false;
  Future<void> _volume() async {
    if (_volumeOpen || _closing || _locked) return;
    _volumeOpen = true;
    setState(_dismissIndicators);
    try {
      final platform = widget.platform;
      double? systemLevel;
      if (platform is AndroidImmersivePlatform) {
        await _run(() async {
          systemLevel = await platform.readLevel(false);
        });
      }
      if (!mounted ||
          _closing ||
          _locked ||
          ModalRoute.isCurrentOf(context) == false) {
        return;
      }
      final player = widget.playerVolume;
      final initial = systemLevel ?? player?.level;
      if (initial == null) return;
      await showGeneralDialog<void>(
        context: context,
        barrierColor: Colors.transparent,
        barrierDismissible: true,
        barrierLabel: '关闭音量调节',
        transitionDuration: const Duration(milliseconds: 140),
        pageBuilder: (ctx, _, _) => VolumePopup(
          initial: initial.clamp(0.0, 1.0),
          write: (value) async {
            double? result;
            _operations = _operations.then(
              (_) => _run(() async {
                if (systemLevel != null &&
                    platform is AndroidImmersivePlatform) {
                  result = await platform.writeLevel(false, value);
                } else {
                  result = await player?.set(value);
                }
              }),
            );
            await _operations;
            return result;
          },
        ),
      );
    } finally {
      _volumeOpen = false;
    }
  }

  void _hold(bool value) {
    if (_holding == value) return;
    if (value) {
      if (_closing || _locked || !widget.isPlaying()) return;
      _dismissIndicators();
    }
    setState(() => _holding = value);
    widget.hold?.call(value);
  }

  @override
  Widget build(BuildContext context) => PopScope<void>(
    canPop: false,
    onPopInvokedWithResult: (didPop, _) {
      if (!didPop) unawaited(_exit());
    },
    child: Scaffold(
      backgroundColor: Colors.black,
      body: SafeArea(
        child: ListenableBuilder(
          listenable: Listenable.merge([
            widget.listenable,
            widget.output,
            widget.scrub,
          ]),
          builder: (context, _) => LayoutBuilder(
            builder: (ctx, bounds) {
              if (widget.output?.pip == true) {
                return Center(child: widget.surface());
              }
              if (widget.followRotation &&
                  !_locked &&
                  MediaQuery.orientationOf(context) == Orientation.portrait &&
                  ModalRoute.isCurrentOf(context) == true) {
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  if (mounted &&
                      widget.output?.pip != true &&
                      ModalRoute.isCurrentOf(context) == true &&
                      MediaQuery.orientationOf(context) ==
                          Orientation.portrait) {
                    unawaited(_exit());
                  }
                });
              }
              final width = bounds.maxWidth;
              final scrub = widget.scrub;
              final vod = scrub != null;
              final target = scrub?.target;
              final obstruction = widget.obstruction?.call();
              final playing = widget.isPlaying();
              if (playing != _wasPlaying) {
                _wasPlaying = playing;
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  if (!mounted) return;
                  if (playing) {
                    _armControlsHide();
                  } else if (_controlsHidden) {
                    setState(() => _controlsHidden = false);
                  }
                });
              }
              return DefaultTextStyle(
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 14,
                  fontFamily: Theme.of(context)
                      .textTheme
                      .bodyMedium
                      ?.fontFamily,
                ),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    Center(child: widget.surface()),
                    TvControls(
                      playing: widget.isPlaying(),
                      blocked: obstruction != null || _locked,
                      toggle: widget.togglePlayback,
                      step: widget.remoteStep,
                      seek: widget.remoteSeek,
                      child: Opacity(
                        opacity: _controlsHidden ? 0 : 1,
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            if (!_locked) ...[
                              Listener(
                                // 已识别的拖动在系统取消触摸时也可能触发 onEnd。
                                onPointerCancel: (_) {
                                  scrub?.cancel();
                                  _hold(false);
                                  _finishLevel(cancelled: true);
                                },
                                child: GestureDetector(
                                  behavior: HitTestBehavior.opaque,
                                  onTap: () {
                                    _showControls();
                                    setState(() => _hint = !_hint);
                                  },
                                  onDoubleTap: widget.togglePlayback,
                                  onLongPressStart: widget.hold == null
                                      ? null
                                      : (_) => _hold(true),
                                  onLongPressEnd: widget.hold == null
                                      ? null
                                      : (_) => _hold(false),
                                  onLongPressCancel: widget.hold == null
                                      ? null
                                      : () => _hold(false),
                                  onHorizontalDragStart: scrub == null
                                      ? null
                                      : (_) {
                                          setState(_dismissIndicators);
                                          scrub.begin();
                                        },
                                  onHorizontalDragUpdate: scrub == null
                                      ? null
                                      : (d) => scrub.moveBy(d.delta.dx / width),
                                  onHorizontalDragEnd: scrub == null
                                      ? null
                                      : (_) => scrub.commit(),
                                  onHorizontalDragCancel: scrub?.cancel,
                                  onVerticalDragStart: (d) => _startLevel(
                                    d.localPosition.dx < width / 2,
                                  ),
                                  onVerticalDragUpdate: (d) => _changeLevel(
                                    -d.delta.dy / bounds.maxHeight,
                                  ),
                                  onVerticalDragEnd: (_) => _finishLevel(),
                                  onVerticalDragCancel: () =>
                                      _finishLevel(cancelled: true),
                                  child:
                                      obstruction != null ||
                                          _holding ||
                                          target != null
                                      ? null
                                      : Center(
                                          child: TvNavigation.enabled(context)
                                              ? IconButton(
                                                  autofocus: true,
                                                  tooltip: widget.isPlaying()
                                                      ? '暂停'
                                                      : '播放',
                                                  onPressed:
                                                      widget.togglePlayback,
                                                  iconSize: 35,
                                                  color: Colors.white,
                                                  icon: Icon(
                                                    widget.isPlaying()
                                                        ? Icons.pause
                                                        : Icons.play_arrow,
                                                  ),
                                                )
                                              : Tooltip(
                                                  triggerMode:
                                                      TooltipTriggerMode.manual,
                                                  message: widget.isPlaying()
                                                      ? '暂停'
                                                      : '播放',
                                                  child: GestureDetector(
                                                    onTap:
                                                        widget.togglePlayback,
                                                    onDoubleTap:
                                                        widget.togglePlayback,
                                                    child: Container(
                                                      width: 75,
                                                      height: 75,
                                                      decoration:
                                                          const BoxDecoration(
                                                            shape:
                                                                BoxShape.circle,
                                                            color: Color(
                                                              0x77000000,
                                                            ),
                                                          ),
                                                      child: Icon(
                                                        widget.isPlaying()
                                                            ? Icons.pause
                                                            : Icons.play_arrow,
                                                        color: Colors.white,
                                                        size: 35,
                                                      ),
                                                    ),
                                                  ),
                                                ),
                                        ),
                                ),
                              ),
                              ?obstruction,
                              if (!_holding)
                                Positioned(
                                  top: 14,
                                  left: 14,
                                  right: 18,
                                  child: Row(
                                    children: [
                                      stageButton(
                                        Icons.chevron_left,
                                        '返回',
                                        _exit,
                                      ),
                                      const SizedBox(width: 12),
                                      Expanded(
                                        child: Text(
                                          widget.title(),
                                          style: const TextStyle(
                                            fontSize: 17,
                                            fontWeight: FontWeight.bold,
                                          ),
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                      ),
                                      stageButton(
                                        Icons.picture_in_picture_alt_outlined,
                                        '画中画',
                                        widget.output == null
                                            ? null
                                            : () =>
                                                  widget.output!.enter(context),
                                      ),
                                      stageButton(
                                        Icons.cast,
                                        '投屏',
                                        widget.output == null
                                            ? null
                                            : () =>
                                                  widget.output!.cast(context),
                                      ),
                                      stageButton(
                                        Icons.settings_outlined,
                                        '播放设置',
                                        () => widget.settings?.call(context),
                                      ),
                                    ],
                                  ),
                                ),
                              if (!_holding)
                                Positioned(
                                  left: width < 430 ? 10 : 26,
                                  right: width < 430 ? 10 : 22,
                                  bottom: 19,
                                  child:
                                      widget.controls?.call(
                                        context,
                                        _exit,
                                        _volume,
                                      ) ??
                                      stageButton(
                                        Icons.fullscreen_exit,
                                        '退出全屏',
                                        _exit,
                                      ),
                                ),
                              if (_hint && obstruction == null)
                                Positioned(
                                  top: bounds.maxHeight * .23,
                                  bottom: bounds.maxHeight * .27,
                                  left: width * .09,
                                  right: width * .09,
                                  child: IgnorePointer(
                                    child: Container(
                                      decoration: BoxDecoration(
                                        color: const Color(0xbe101419),
                                        borderRadius: BorderRadius.circular(20),
                                      ),
                                      child: Row(
                                        mainAxisAlignment:
                                            MainAxisAlignment.spaceAround,
                                        children: [
                                          for (final hint in [
                                            (
                                              Icons.light_mode_outlined,
                                              '上下滑动调亮度',
                                            ),
                                            if (vod)
                                              (
                                                Icons.swap_horiz,
                                                '左右滑动调进度\n长按临时倍速',
                                              ),
                                            (
                                              Icons.volume_up_outlined,
                                              '上下滑动调音量',
                                            ),
                                          ])
                                            Flexible(
                                              child: Column(
                                                mainAxisAlignment:
                                                    MainAxisAlignment.center,
                                                children: [
                                                  Icon(
                                                    hint.$1,
                                                    color: Colors.white,
                                                    size: 16,
                                                  ),
                                                  Text(
                                                    hint.$2,
                                                    textAlign: TextAlign.center,
                                                    style: const TextStyle(
                                                      height: 2.2,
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
                              if (_holding) const PlaybackSpeedIndicator(),
                              if (target != null)
                                Center(
                                  child: VodSeekIndicator(
                                    target,
                                    scrub!.controller.duration ?? Duration.zero,
                                  ),
                                ),
                              if (_level case final drag?)
                                Positioned.fill(
                                  top: 60,
                                  bottom: 78,
                                  child: PlaybackLevelIndicator(
                                    brightness: drag.brightness,
                                    level: drag.level,
                                    unavailable: drag.unavailable,
                                  ),
                                ),
                            ],
                          ],
                        ),
                      ),
                    ),
                    if (!_holding && _level?.brightness != true)
                      Positioned(
                        left: 20,
                        top: bounds.maxHeight / 2 - 22,
                        child: Material(
                          color: const Color(0x551c1f25),
                          borderRadius: BorderRadius.circular(24),
                          child: SizedBox(
                            width: 54,
                            height: 44,
                            child: IconButton(
                              autofocus:
                                  _locked && TvNavigation.enabled(context),
                              tooltip: _locked ? '解锁画面' : '锁定画面',
                              color: Colors.white,
                              onPressed: () => setState(() {
                                _clearGestures();
                                _locked = !_locked;
                              }),
                              icon: Icon(
                                _locked ? Icons.lock_outline : Icons.lock_open,
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              );
            },
          ),
        ),
      ),
    ),
  );
}

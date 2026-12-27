import 'dart:async';

import 'package:flutter/material.dart';
import 'package:video_player/video_player.dart';

import '../../../core/platform/app_platform.dart';
import '../../live/data/live_playback_trace.dart';

import 'media_player_adapter.dart';

/// 基于 `video_player`（Android 走 Media3 ExoPlayer）的真实适配实现。
/// 仅在运行时使用；测试注入假适配器，不触发平台插件。
class VideoPlayerMediaAdapter implements MediaPlayerAdapter {
  static MediaFailure classifyFailure(String description, String url) {
    final text = description.toLowerCase();
    if (text.contains('source error') ||
        text.contains('network') ||
        text.contains('cleartext') ||
        text.contains('timeout')) {
      return MediaFailure(
        kind: MediaFailureKind.network,
        message: url.startsWith('http://')
            ? '无法读取 HTTP 媒体，设备可能限制明文连接。请尝试 HTTPS 线路。'
            : '无法读取媒体流，请重试或切换线路。',
      );
    }
    return const MediaFailure(
      kind: MediaFailureKind.decode,
      message: '播放器无法处理此媒体格式',
    );
  }

  VideoPlayerController? _controller;
  final StreamController<PlaybackTick> _ticks =
      StreamController<PlaybackTick>.broadcast();
  final StreamController<MediaFailure> _failures =
      StreamController<MediaFailure>.broadcast();
  void Function()? _listener;
  bool _reportedFailure = false;

  @override
  Widget? get surface {
    final controller = _controller;
    if (controller == null) return null;
    return AspectRatio(
      aspectRatio: controller.value.aspectRatio == 0
          ? 16 / 9
          : controller.value.aspectRatio,
      child: VideoPlayer(controller, key: ObjectKey(controller)),
    );
  }

  @override
  Future<Duration?> prepare(String url) async {
    await release();
    final VideoPlayerController controller;
    if (url.startsWith('http://') || url.startsWith('https://')) {
      final uri = Uri.parse(url);
      controller = VideoPlayerController.networkUrl(
        uri,
        viewType: AppPlatformInfo.useNativeVideoView
            ? VideoViewType.platformView
            : VideoViewType.textureView,
        formatHint: uri.path.endsWith('/api/proxy/m3u8')
            ? VideoFormat.hls
            : null,
      );
    } else {
      controller = VideoPlayerController.asset(url);
    }
    _controller = controller;
    _reportedFailure = false;
    final target = LivePlaybackTrace.enabled ? Uri.tryParse(url) : null;
    final traceLive =
        target?.host == '127.0.0.1' &&
        (target?.path.endsWith('.m3u8') ?? false);
    final traceClock = Stopwatch()..start();
    var nextSample = 0;
    bool? wasBuffering;
    _listener = () {
      final value = controller.value;
      if (value.hasError && !_reportedFailure) {
        _reportedFailure = true;
        final failure = classifyFailure(value.errorDescription ?? '', url);
        if (traceLive) {
          LivePlaybackTrace.event(
            LiveTraceEvent.decoderFailure,
            value: failure.kind.index,
          );
        }
        _failures.add(failure);
      }
      if (traceLive) {
        if (value.isBuffering != wasBuffering) {
          wasBuffering = value.isBuffering;
          LivePlaybackTrace.event(
            LiveTraceEvent.buffering,
            value: value.isBuffering ? 1 : 0,
          );
        }
        if (value.isInitialized &&
            traceClock.elapsedMilliseconds >= nextSample) {
          nextSample = traceClock.elapsedMilliseconds + 5000;
          LivePlaybackTrace.event(
            LiveTraceEvent.position,
            value: value.position.inMilliseconds,
            detail: value.isPlaying ? 1 : 0,
          );
        }
      }
      _ticks.add(
        PlaybackTick(position: value.position, duration: value.duration),
      );
    };
    controller.addListener(_listener!);
    try {
      await controller.initialize();
      if (controller.value.hasError) {
        throw MediaFailureException(
          classifyFailure(controller.value.errorDescription ?? '', url),
        );
      }
      return controller.value.duration;
    } on MediaFailureException {
      rethrow;
    } on Object catch (error) {
      throw MediaFailureException(classifyFailure(error.toString(), url));
    }
  }

  @override
  Future<void> setVolume(double level) async {
    final controller = _controller;
    if (controller == null || !controller.value.isInitialized) {
      throw const MediaFailureException(
        MediaFailure(kind: MediaFailureKind.decode, message: '播放器未就绪'),
      );
    }
    await controller.setVolume(level);
  }

  @override
  Future<void> play() async {
    final controller = _controller;
    if (controller == null || !controller.value.isInitialized) return;
    await controller.play();
  }

  @override
  Future<void> pause() async {
    final controller = _controller;
    if (controller == null || !controller.value.isInitialized) return;
    await controller.pause();
  }

  @override
  Future<void> setSpeed(double speed) async {
    final controller = _controller;
    if (controller == null || !controller.value.isInitialized) return;
    await controller.setPlaybackSpeed(speed);
  }

  @override
  Future<void> seekTo(Duration position) async {
    final controller = _controller;
    if (controller == null || !controller.value.isInitialized) return;
    await controller.seekTo(position);
  }

  @override
  Duration position() => _controller?.value.position ?? Duration.zero;

  @override
  Stream<PlaybackTick> get ticks => _ticks.stream;

  @override
  Stream<MediaFailure> get failures => _failures.stream;

  @override
  Future<void> release() async {
    final controller = _controller;
    _controller = null;
    final listener = _listener;
    _listener = null;
    if (controller != null) {
      if (listener != null) controller.removeListener(listener);
      await controller.dispose();
    }
  }
}

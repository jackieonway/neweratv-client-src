import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import 'media_player_adapter.dart';

/// GTK 直接订阅 libmpv 时间轴。点播等待可定位后再交给控制器。
class LinuxMediaAdapter extends MediaPlayerAdapter {
  final _player = Player();
  // Ubuntu 的 libmpv 会将不可用硬解器的探测失败上报为播放错误。
  // auto-safe 仅尝试安全的硬解路径，保留软件回退和真实解码错误。
  static const videoConfiguration = VideoControllerConfiguration(
    hwdec: 'auto-safe',
  );
  late final _video = VideoController(
    _player,
    configuration: videoConfiguration,
  );
  final _closed = Completer<void>();

  static MediaFailure failure(String error) {
    final decode = RegExp(
      'decoder|codec|unsupported format',
      caseSensitive: false,
    ).hasMatch(error);
    return decode
        ? const MediaFailure(
            kind: MediaFailureKind.decode,
            message: '解码失败，请检查 libmpv2 与 FFmpeg 解码器，或切换兼容线路。',
          )
        : const MediaFailure(
            kind: MediaFailureKind.network,
            message: '媒体加载失败，请检查网络或切换线路。',
          );
  }

  @override
  Future<Duration?> prepare(String url) async {
    final video = _video;
    if (_player.platform case NativePlayer native) {
      await native.setProperty('network-timeout', '25');
      await native.setProperty('cache-on-disk', 'no');
    }
    if (_closed.isCompleted) return null;
    // GTK 可能先建立一个占位纹理，不能据此判断点播已可定位。
    final ready = Completer<void>();
    final videoSub = _player.stream.videoParams.listen((params) {
      if ((params.dw ?? 0) > 1 && (params.dh ?? 0) > 1 && !ready.isCompleted) {
        ready.complete();
      }
    });
    final durationReady = Completer<void>();
    final durationSub = _player.stream.duration.listen((duration) {
      if (duration > Duration.zero && !durationReady.isCompleted) {
        durationReady.complete();
      }
    });
    final error = Completer<void>();
    final sub = _player.stream.error.listen((message) {
      if (!error.isCompleted) {
        error.completeError(MediaFailureException(failure(message)));
      }
    });
    try {
      await Future.any([
        _closed.future,
        error.future,
        _player.open(Media(url), play: false).then((_) async {
          await video.waitUntilFirstFrameRendered;
          await ready.future;
          await durationReady.future;
        }),
      ]).timeout(const Duration(seconds: 30));
      final duration = _player.state.duration;
      return duration > Duration.zero ? duration : null;
    } on MediaFailureException {
      rethrow;
    } on Object catch (e) {
      throw MediaFailureException(failure(e.toString()));
    } finally {
      await Future.wait([
        sub.cancel(),
        videoSub.cancel(),
        durationSub.cancel(),
      ]);
    }
  }

  @override
  Widget get surface {
    final params = _player.state.videoParams;
    final w = params.dw ?? 0, h = params.dh ?? 0;
    return AspectRatio(
      aspectRatio: w > 0 && h > 0 ? w / h : 16 / 9,
      child: Video(
        key: ObjectKey(_video),
        controller: _video,
        fit: BoxFit.fill,
        controls: NoVideoControls,
        pauseUponEnteringBackgroundMode: false,
        resumeUponEnteringForegroundMode: false,
      ),
    );
  }

  @override
  Stream<PlaybackTick> get ticks => _player.stream.position.map(
    (p) => PlaybackTick(position: p, duration: _player.state.duration),
  );
  @override
  Stream<MediaFailure> get failures => _player.stream.error.map(failure);
  @override
  Duration position() => _player.state.position;
  @override
  Future<void> setVolume(double level) => _player.setVolume(level * 100);

  @override
  Future<void> play() => _player.play();
  @override
  Future<void> pause() => _player.pause();
  @override
  Future<void> setSpeed(double speed) => _player.setRate(speed);
  @override
  Future<void> seekTo(Duration position) => _player.seek(position);
  @override
  Future<void> release() async {
    if (_closed.isCompleted) return;
    _closed.complete();
    await _player.dispose();
  }
}

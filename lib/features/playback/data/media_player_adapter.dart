import 'package:flutter/widgets.dart';

/// 媒体失败类别：解码失败与网络失败分开提示，不合并成“播放出错”。
enum MediaFailureKind { decode, network }

class MediaFailure {
  const MediaFailure({required this.kind, required this.message});

  final MediaFailureKind kind;
  final String message;
}

/// 供调用方捕获的媒体失败异常。
class MediaFailureException implements Exception {
  const MediaFailureException(this.failure);

  final MediaFailure failure;

  @override
  String toString() =>
      'MediaFailureException(${failure.kind.name}, ${failure.message})';
}

/// 播放器位置/时长心跳。
class PlaybackTick {
  const PlaybackTick({required this.position, this.duration});

  final Duration position;
  final Duration? duration;
}

/// 媒体播放适配接口。页面与状态机只依赖此接口；
/// 测试注入假实现，Android 上由 [VideoPlayerMediaAdapter] 提供真实解码。
abstract class MediaPlayerAdapter {
  /// 播放画面；假实现返回 null，页面据此显示占位。
  Widget? get surface => null;

  /// 加载并准备媒体。成功返回总时长（未知时 null）；
  /// 失败抛 [MediaFailureException]，不再让页面感知具体播放器实现。
  Future<Duration?> prepare(String url);

  Future<void> setVolume(double level);
  Future<void> play();
  Future<void> pause();

  /// 播放倍速；实现可拒绝（如直播流），不影响状态。
  Future<void> setSpeed(double speed) async {}

  /// 仅当已可定位（时长已知）后才允许调用；实现内部可安全拒绝。
  Future<void> seekTo(Duration position);

  Duration position() => Duration.zero;

  Stream<PlaybackTick> get ticks;
  Stream<MediaFailure> get failures;

  Future<void> release();
}

typedef MediaPlayerAdapterFactory = MediaPlayerAdapter Function();

/// 可直接消费内存传输流的直播后端。
abstract class TransportStreamAdapter extends MediaPlayerAdapter {
  Future<Duration?> prepareStream(Stream<List<int>> chunks);
}

/// 无系统音量接口时控制播放器，换源和换集后沿用本次设置。
class PlaybackVolume {
  PlaybackVolume(this._current);
  final MediaPlayerAdapter? Function() _current;
  double? _level;

  double get level => _level ?? 1.0;

  Future<double?> set(double value) async {
    final adapter = _current();
    if (adapter == null) return null;
    try {
      await adapter.setVolume(value);
      _level = value;
      return value;
    } on Exception {
      return null;
    }
  }

  Future<void> restore(MediaPlayerAdapter adapter) async {
    try {
      if (_level case final value?) await adapter.setVolume(value);
    } on Exception {
      // 部分后端不支持音量控制，继续用默认音量播放。
    }
  }
}

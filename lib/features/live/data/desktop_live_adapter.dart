import 'dart:async';
import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';

import 'package:flutter/widgets.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../../playback/data/linux_media_adapter.dart';
import '../../playback/data/media_player_adapter.dart';

/// 直播可以没有正时长，直接等 桌面视频输出的第一帧。
/// 认证、清单重写和断流重连仍由 LiveController 管理。
class DesktopLiveAdapter extends TransportStreamAdapter {
  final _player = Player();
  late final _video = VideoController(
    _player,
    configuration: Platform.isLinux
        ? LinuxMediaAdapter.videoConfiguration
        : const VideoControllerConfiguration(),
  );
  bool _released = false;
  int _id = 0;
  static final _library = DynamicLibrary.executable();
  static final _attach = _library
      .lookupFunction<UintPtr Function(UintPtr), int Function(int)>(
        'ntv_live_attach',
      );
  static final _write = _library
      .lookupFunction<
        Int32 Function(UintPtr, Pointer<Uint8>, UintPtr),
        int Function(int, Pointer<Uint8>, int)
      >('ntv_live_write');
  static final _close = _library
      .lookupFunction<Void Function(UintPtr), void Function(int)>(
        'ntv_live_close',
      );
  final _ended = Completer<void>();

  @override
  Future<Duration?> prepareStream(Stream<List<int>> chunks) async {
    final handle = await _player.handle;
    if (_released) return null;
    _id = _attach(handle);
    if (_id == 0) throw StateError('无法创建直播内存流');
    final native = _player.platform as NativePlayer;
    await native.setProperty('demuxer-lavf-format', 'mpegts');
    await native.setProperty('cache-on-disk', 'no');
    await native.setProperty('cache-pause-initial', 'no');
    if (_released) return null;
    final video = _video;
    unawaited(_feed(chunks));
    // 该地址仅存在于本播放器的只读回调，不能通过临时播放列表加载。
    await native.command(['loadfile', 'ntvlive://stream.ts', 'replace']);
    if (_released) return null;
    await _player.play();
    await Future.any([video.waitUntilFirstFrameRendered, _ended.future]);
    if (_ended.isCompleted && !_released) throw StateError('直播流中断');
    return null;
  }

  Future<void> _feed(Stream<List<int>> chunks) async {
    try {
      await for (final bytes in chunks) {
        if (_released) break;
        final data = malloc<Uint8>(bytes.length);
        try {
          data.asTypedList(bytes.length).setAll(0, bytes);
          while (!_released) {
            final result = _write(_id, data, bytes.length);
            if (result < 0) return;
            if (result > 0) break;
            await Future<void>.delayed(const Duration(milliseconds: 75));
          }
        } finally {
          malloc.free(data);
        }
        if (_released) break;
      }
    } on Object {
      // 清单会话保留脱敏的失败原因，关闭流唤醒 mpv 的读取线程。
    } finally {
      _endStream();
    }
  }

  void _endStream() {
    if (_id != 0) _close(_id);
    _id = 0;
    if (!_ended.isCompleted) _ended.complete();
  }

  @override
  Widget get surface => Video(
    controller: _video,
    controls: NoVideoControls,
    pauseUponEnteringBackgroundMode: false,
  );

  @override
  Stream<PlaybackTick> get ticks =>
      _player.stream.position.map((p) => PlaybackTick(position: p));

  @override
  Stream<MediaFailure> get failures => _player.stream.error.map(
    (_) =>
        const MediaFailure(kind: MediaFailureKind.network, message: '直播连接中断'),
  );

  @override
  Future<Duration?> prepare(String url) async {
    final video = _video;
    // 本地转发仍需等待上游分片，mpv 默认的 5 秒可能先于站点超时。
    if (_player.platform case NativePlayer native) {
      await native.setProperty('network-timeout', '25');
      await native.setProperty('cache-pause-initial', 'no');
      await native.setProperty('cache-on-disk', 'no');
      await native.setProperty('hls-bitrate', 'min');
    }
    if (_released) return null;
    await _player.open(Media(url));
    if (!_released) await video.waitUntilFirstFrameRendered;
    return null;
  }

  @override
  Future<void> setVolume(double level) => _player.setVolume(level * 100);

  @override
  Future<void> play() => _player.play();

  @override
  Future<void> pause() => _player.pause();

  @override
  Future<void> seekTo(Duration position) async {}

  @override
  Future<void> release() async {
    if (_released) return;
    _released = true;
    _endStream();
    await _player.dispose();
  }
}

import 'package:flutter/material.dart';

import '../domain/playback_controller.dart';
import 'detail_page.dart' show formatPlaybackTime;

/// 画面横滑与进度条共用一次拖动的起点，播放时钟继续走也不改变预览。
class VodScrub extends ChangeNotifier {
  VodScrub(this.controller);

  final PlaybackController controller;
  Duration _origin = Duration.zero;
  Duration? _target;
  double _offset = 0;
  Object? _media;
  int? _episode;

  Duration? get target =>
      identical(controller.media, _media) &&
          controller.selectedEpisode == _episode
      ? _target
      : null;

  void begin() {
    _media = controller.media;
    _episode = controller.selectedEpisode;
    _origin = controller.position;
    _offset = 0;
    _target = null;
  }

  void moveBy(double fraction) {
    final duration = controller.duration;
    if (duration == null || duration <= Duration.zero) return;
    _offset += fraction;
    _preview(_origin + duration * _offset, duration);
  }

  void moveTo(double fraction) {
    final duration = controller.duration;
    if (duration == null || duration <= Duration.zero) return;
    _preview(duration * fraction, duration);
  }

  void _preview(Duration value, Duration duration) {
    if (_episode == null) return;
    final next = value < Duration.zero
        ? Duration.zero
        : value > duration
        ? duration
        : value;
    if (_target == next) return;
    _target = next;
    notifyListeners();
  }

  void commit() {
    final position = target;
    cancel();
    if (position != null) controller.seekByUser(position);
  }

  void cancel() {
    _media = null;
    _episode = null;
    if (_target == null) return;
    _target = null;
    notifyListeners();
  }
}

class VodSeekIndicator extends StatelessWidget {
  const VodSeekIndicator(this.target, this.duration, {super.key});

  final Duration target, duration;

  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: DecoratedBox(
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: .76),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
        child: Text.rich(
          TextSpan(
            children: [
              TextSpan(
                text: formatPlaybackTime(target),
                style: const TextStyle(color: Color(0xffffab60)),
              ),
              TextSpan(text: ' / ${formatPlaybackTime(duration)}'),
            ],
          ),
          style: const TextStyle(
            color: Colors.white,
            fontSize: 20,
            fontWeight: FontWeight.bold,
            fontFeatures: [FontFeature.tabularFigures()],
          ),
        ),
      ),
    ),
  );
}

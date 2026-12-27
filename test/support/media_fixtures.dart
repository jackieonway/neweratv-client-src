import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:neweratv/features/playback/data/detail_api.dart';
import 'package:neweratv/features/playback/data/media_player_adapter.dart';
import 'package:neweratv/features/playback/data/playback_models.dart';

PlaybackMedia testMedia({int count = 6}) => PlaybackMedia(
  source: 's1',
  id: 'm1',
  title: '示例剧',
  poster: '',
  sourceName: '源一',
  year: '2024',
  doubanId: 1234,
  episodes: List<String>.generate(count, (i) => 'https://cdn/${i + 1}.m3u8'),
  episodeTitles: List<String>.generate(count, (i) => '第${i + 1}集'),
);

PlaybackTarget testTarget({int? episode}) => PlaybackTarget(
  source: 's1',
  id: 'm1',
  title: '示例剧',
  searchTitle: '示例剧',
  episode: episode,
);

class FnTestLoader implements DetailLoader {
  FnTestLoader(this.fn);

  final Future<PlaybackMedia> Function(PlaybackTarget target) fn;

  @override
  Future<PlaybackMedia> load(PlaybackTarget target) => fn(target);
}

class FakeMediaAdapter implements MediaPlayerAdapter {
  FakeMediaAdapter({this.duration, this.prepareError});

  final Duration? duration;
  final MediaFailureException? prepareError;
  final List<String> prepared = <String>[];
  final List<Duration> seeks = <Duration>[];
  int playCount = 0;
  int pauseCount = 0;
  bool released = false;
  Duration _position = Duration.zero;
  final StreamController<PlaybackTick> _ticks =
      StreamController<PlaybackTick>.broadcast();
  final StreamController<MediaFailure> _failures =
      StreamController<MediaFailure>.broadcast();

  void emitTick(Duration position) {
    _position = position;
    _ticks.add(PlaybackTick(position: position, duration: duration));
  }

  void emitFailure(MediaFailure failure) => _failures.add(failure);

  @override
  Widget? get surface => null;

  @override
  Future<Duration?> prepare(String url) async {
    prepared.add(url);
    final error = prepareError;
    if (error != null) throw error;
    return duration;
  }

  double volume = 1;
  @override
  Future<void> setVolume(double level) async {
    volume = level;
  }

  @override
  Future<void> play() async => playCount++;

  @override
  Future<void> pause() async => pauseCount++;

  @override
  Future<void> setSpeed(double speed) async => speeds.add(speed);

  final List<double> speeds = <double>[];

  @override
  Future<void> seekTo(Duration position) async => seeks.add(position);

  @override
  Duration position() => _position;

  @override
  Stream<PlaybackTick> get ticks => _ticks.stream;

  @override
  Stream<MediaFailure> get failures => _failures.stream;

  @override
  Future<void> release() async => released = true;
}

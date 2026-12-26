import 'package:flutter/foundation.dart';

/// 实机验收专用。默认不输出；字段只允许枚举和数字，避免带入地址或凭据。
abstract final class LivePlaybackTrace {
  static const enabled = bool.fromEnvironment('NEWERATV_LIVE_TRACE');
  static final Stopwatch _clock = Stopwatch()..start();

  static void event(LiveTraceEvent event, {int? value, int? detail}) {
    if (!enabled) return;
    debugPrint(
      'NTV_LIVE ${_clock.elapsedMilliseconds} ${event.name}'
      '${value == null ? '' : ' v=$value'}'
      '${detail == null ? '' : ' d=$detail'}',
    );
  }
}

enum LiveTraceEvent {
  sourceHttp,
  sourceRetry,
  segmentLatency,
  prefetchHit,
  sourceFailure,
  staleManifest,
  manifestSequence,
  decoderFailure,
  position,
  buffering,
  recovery,
}

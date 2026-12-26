import 'dart:async';

import '../../../core/network/api_transport.dart';

/// 仅在播放器实际读取分片时，预读同一媒体清单中接下来的有限分片。
/// 不修改清单或播放位置；缓存不跨会话、鉴权身份或 Range 请求。
final class LiveSegmentPrefetch {
  LiveSegmentPrefetch({
    required this.fetch,
    required this.identity,
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;

  final Future<ApiResponse> Function(Uri) fetch;
  final String? Function() identity;
  final DateTime Function() _now;
  final _windows = <Uri, ({int sequence, List<Uri> segments})>{};
  final _entries = <Uri, _Entry>{};
  final _inFlight = <Uri>{};
  ({Uri segment, String owner, DateTime time})? _lastDemand;
  bool _closed = false;

  static const _ttl = Duration(seconds: 8);
  static const _ahead = 3;
  static const _maxSegmentSize = 4 * 1024 * 1024;

  void update(Uri playlist, List<Uri> segments, {required int? sequence}) {
    if (_closed) return;
    _windows.remove(playlist);
    if (sequence != null &&
        segments.isNotEmpty &&
        segments.toSet().length == segments.length) {
      _windows[playlist] = (sequence: sequence, segments: List.of(segments));
    }
    while (_windows.length > 8) {
      _windows.remove(_windows.keys.first);
    }
    _entries.removeWhere((uri, e) => _sequenceOf(uri) != e.sequence);
    // 拉到新清单时可补齐播放器已经表达的顺序读取需求；
    // 最近读取期限已过或当前片段已滑出时，不自行延伸请求。
    final demand = _lastDemand;
    if (demand != null && identity() == demand.owner) {
      final now = _now();
      if (now.difference(demand.time) <= _ttl) {
        _fill(demand.segment, demand.owner, now);
      }
    }
  }

  int? _sequenceOf(Uri uri) {
    for (final window in _windows.values.toList().reversed) {
      final index = window.segments.indexOf(uri);
      if (index >= 0) return window.sequence + index;
    }
    return null;
  }

  Future<ApiResponse?> consume(Uri segment, {String? range}) async {
    if (_closed || range != null) return null;
    final owner = identity();
    if (owner == null || owner.isEmpty) return null;
    final now = _now();
    _entries.removeWhere(
      (_, e) => e.identity != owner || now.difference(e.created) > _ttl,
    );
    final queued = _entries.remove(segment);
    final seq = _sequenceOf(segment);
    _lastDemand = (segment: segment, owner: owner, time: now);
    // 先排后续分片，再等待当前分片；请求串行的播放器也可以吃到流水线收益。
    _fill(segment, owner, now);
    if (queued == null || queued.sequence != seq) return null;
    // TTL 只决定能否接管预读。实际读取已接管后，只要账号和序号
    // 仍然一致，就不要丢弃刚完成的响应并重复下载同一分片。
    final ready = await queued.response;
    return !_closed && identity() == owner && _sequenceOf(segment) == seq
        ? ready
        : null;
  }

  void _fill(Uri segment, String owner, DateTime now) {
    for (final window in _windows.values.toList().reversed) {
      final list = window.segments;
      final index = list.indexOf(segment);
      if (index < 0) continue;
      final upcoming = list.skip(index + 1).take(_ahead).toSet();
      _entries.removeWhere(
        (uri, e) =>
            !upcoming.contains(uri) ||
            e.identity != owner ||
            now.difference(e.created) > _ttl,
      );
      for (final next in upcoming) {
        if (_inFlight.length >= _ahead || _entries.length >= _ahead) break;
        if (_entries.containsKey(next) || !_inFlight.add(next)) continue;
        _entries[next] = _Entry(owner, now, _sequenceOf(next)!, _warm(next));
      }
      break;
    }
  }

  Future<ApiResponse?> _warm(Uri uri) async {
    try {
      final reply = await fetch(uri);
      if (reply.statusCode != 200 ||
          reply.bodyBytes.isEmpty ||
          reply.bodyBytes.length > _maxSegmentSize) {
        return null;
      }
      return reply;
    } catch (_) {
      // 预读失败不冒充播放器失败；实际读取仍走正常鉴权及重试策略。
      return null;
    } finally {
      _inFlight.remove(uri);
    }
  }

  void close() {
    _closed = true;
    _lastDemand = null;
    _entries.clear();
    _windows.clear();
  }
}

final class _Entry {
  const _Entry(this.identity, this.created, this.sequence, this.response);

  final String identity;
  final DateTime created;
  final int sequence;
  final Future<ApiResponse?> response;
}

import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';

import '../data/calendar_models.dart';
import 'beijing_clock.dart';

/// 单次日历加载结果：数据、重取期限、响应所属周。
class CalendarResult<T> {
  const CalendarResult({
    required this.value,
    required this.week,
    required this.deadline,
  });

  final T value;
  final String week;
  final DateTime deadline;
}

class CalendarState<T> {
  const CalendarState({
    this.value,
    this.loading = false,
    this.error = false,
    this.auth = false,
  });

  final CalendarResult<T>? value;
  final bool loading;
  final bool error;
  final bool auth;

  CalendarState<T> copyWith({
    CalendarResult<T>? value,
    bool? loading,
    bool? error,
    bool? auth,
  }) => CalendarState<T>(
    value: value ?? this.value,
    loading: loading ?? this.loading,
    error: error ?? this.error,
    auth: auth ?? this.auth,
  );
}

/// 移植服务端前端 `useCalendar` 的周界与退避语义：
/// - 鉴权失败（401/403/307）清空并停止一切重试；
/// - 503 清空并按 [retryDelays] 退避重读本站快照；
/// - 其他网络失败保留未过期数据，在下一个北京零点重读；
/// - 旧响应（跨周、迟到、已过期）不得覆盖新周数据。
class CalendarController<T> extends ChangeNotifier {
  CalendarController({
    required Future<CalendarResult<T>> Function() load,
    required BeijingClock clock,
    this.retryDelays = const <Duration>[
      Duration(seconds: 3),
      Duration(seconds: 12),
      Duration(seconds: 90),
      Duration(minutes: 5),
    ],
    void Function(Duration delay, void Function() callback)? scheduler,
  }) : _schedule = scheduler {
    _load = load;
    _clock = clock;
  }

  late final Future<CalendarResult<T>> Function() _load;
  late final BeijingClock _clock;
  final List<Duration> retryDelays;
  final void Function(Duration delay, void Function() callback)? _schedule;
  Timer? _retryTimer;

  CalendarState<T> _state = CalendarState<T>(loading: true);
  int _seq = 0;
  int _unavailableCount = 0;
  DateTime? _nextRetryAt;
  bool _disposed = false;

  CalendarState<T> get state => _state;
  CalendarResult<T>? get value => _state.value;
  bool get loading => _state.loading;
  bool get error => _state.error;
  bool get auth => _state.auth;
  DateTime? get nextRetryAt => _nextRetryAt;

  // 快照可能在零点前生成，首页按当前北京时间取当天的分组。
  String? get currentWeekday => _current(value) == null
      ? null
      : kCalendarWeekdays[_clock.weekdayIndex(_clock.now())];

  void loadIfNeeded() {
    if (_seq == 0) unawaited(refresh());
  }

  CalendarResult<T>? _current(CalendarResult<T>? candidate) {
    if (candidate == null) return null;
    final now = _clock.now();
    final expired = !candidate.deadline.isAfter(now);
    final wrongWeek = candidate.week != _clock.weekOf(now);
    if (expired || wrongWeek) return null;
    return candidate;
  }

  void _setState(CalendarState<T> next) {
    if (_disposed) return;
    _state = next;
    notifyListeners();
  }

  /// 首次加载与恢复可见/手动重试共用。
  Future<void> refresh() async {
    if (_disposed) return;
    _retryTimer?.cancel();
    _retryTimer = null;
    final seq = ++_seq;
    final targetWeek = _clock.weekOf(_clock.now());
    _nextRetryAt = null;
    final kept = _current(_state.value);
    // 后台重试保留错误说明与旧数据，不反复切换骨架屏。
    _setState(
      kept != null
          ? CalendarState<T>(
              value: kept,
              loading: false,
              error: false,
              auth: false,
            )
          : CalendarState<T>(loading: true, error: false, auth: false),
    );

    try {
      final result = await _load();
      if (seq != _seq || _disposed) return;
      // 响应期间跨周：丢弃本次结果，立即按新周重取。
      if (targetWeek != _clock.weekOf(_clock.now())) {
        unawaited(refresh());
        return;
      }
      if (_current(result) == null) {
        throw const CalendarFormatException('排期已失效');
      }
      _unavailableCount = 0;
      _setState(
        CalendarState<T>(
          value: result,
          loading: false,
          error: false,
          auth: false,
        ),
      );
      _scheduleRetryAt(result.deadline);
    } on Object catch (error) {
      if (seq != _seq || _disposed) return;
      final auth = error is CalendarHttpException && error.auth;
      final clear =
          auth || (error is CalendarHttpException && error.unavailable);
      _setState(
        CalendarState<T>(
          value: clear ? null : _current(_state.value),
          loading: false,
          error: !auth,
          auth: auth,
        ),
      );
      if (auth) {
        // 鉴权失败：停止一切定时重读，等待用户重新登录后手动刷新。
        _nextRetryAt = null;
      } else if (clear) {
        final delay =
            retryDelays[min(_unavailableCount++, retryDelays.length - 1)];
        _scheduleRetryAfter(delay);
      } else if (_nextRetryAt == null) {
        _scheduleRetryAt(_clock.nextMidnight(_clock.now()));
      }
    }
  }

  void _scheduleRetryAt(DateTime at) =>
      _scheduleRetryAfter(at.difference(_clock.now()));

  void _scheduleRetryAfter(Duration delay) {
    final clamped = delay < const Duration(milliseconds: 1)
        ? const Duration(milliseconds: 1)
        : delay;
    // 北京零点前必须重读一次，避免跨周后拿着过期周数据再等一轮。
    final untilMidnight = _clock
        .nextMidnight(_clock.now())
        .difference(_clock.now());
    final effective = clamped <= untilMidnight ? clamped : untilMidnight;
    _nextRetryAt = _clock.now().add(effective);
    final seq = _seq;
    void retry() {
      if (_disposed || seq != _seq) return;
      _nextRetryAt = null;
      unawaited(refresh());
    }

    final schedule = _schedule;
    _retryTimer?.cancel();
    if (schedule == null) {
      _retryTimer = Timer(effective, retry);
    } else {
      schedule(effective, retry);
    }
  }

  /// 宿主恢复可见时调用（对应前端 visibilitychange）。
  Future<void> resume() => refresh();

  @override
  void dispose() {
    _disposed = true;
    _retryTimer?.cancel();
    _retryTimer = null;
    _seq++;
    super.dispose();
  }
}

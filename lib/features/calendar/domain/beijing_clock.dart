/// 北京时间周界与重取时限计算。
///
/// 与服务端/前端约定一致：周界按 `Asia/Shanghai` 周一零点切分，
/// 返回格式为 `YYYY-MM-DD` 的周一日期。
class BeijingClock {
  BeijingClock(this.nowFn);

  final DateTime Function() nowFn;

  DateTime now() => nowFn();

  /// 转成北京墙钟（UTC+8）后再按 UTC 字段取日期。
  DateTime _beijingWall(DateTime at) =>
      at.toUtc().add(const Duration(hours: 8));

  /// 0=周一 … 6=周日。
  int weekdayIndex(DateTime at) => _beijingWall(at).weekday - 1;

  /// 北京时间下一个零点（UTC 时刻）。
  DateTime nextMidnight(DateTime at) {
    final b = _beijingWall(at);
    final midnightBeijing = DateTime.utc(b.year, b.month, b.day + 1);
    return midnightBeijing.subtract(const Duration(hours: 8));
  }

  /// `at` 所在周的周一日期（北京时区）。
  String weekOf(DateTime at) {
    final b = _beijingWall(at);
    final monday = DateTime.utc(b.year, b.month, b.day - (b.weekday - 1));
    return formatDay(monday);
  }

  static String formatDay(DateTime utcDay) {
    final month = utcDay.month.toString().padLeft(2, '0');
    final day = utcDay.day.toString().padLeft(2, '0');
    return '${utcDay.year}-$month-$day';
  }
}

/// 日历七个星期分组的标准键（与服务端一致）。
const List<String> kCalendarWeekdays = <String>[
  'Mon',
  'Tue',
  'Wed',
  'Thu',
  'Fri',
  'Sat',
  'Sun',
];

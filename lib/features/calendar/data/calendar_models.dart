import '../domain/beijing_clock.dart';

/// 日历异常：携带 HTTP 状态，401/403/307 视为鉴权失败并停止重试。
class CalendarHttpException implements Exception {
  CalendarHttpException(this.status);

  final int status;

  bool get auth => const <int>[401, 403, 307].contains(status);
  bool get unavailable => status == 503;

  @override
  String toString() => 'CalendarHttpException($status)';
}

/// 响应结构校验失败。
class CalendarFormatException implements Exception {
  const CalendarFormatException(this.reason);

  final String reason;

  @override
  String toString() => '排期结构错误：$reason';
}

class BangumiItem {
  const BangumiItem({
    required this.id,
    required this.name,
    required this.nameCn,
    required this.score,
    required this.image,
    this.year = '',
  });

  final int id;
  final String name;
  final String nameCn;
  final double? score;
  final String image;
  final String year;

  String get displayName => nameCn.trim().isEmpty ? name.trim() : nameCn.trim();

  static BangumiItem fromJson(Map<String, dynamic> json) => BangumiItem(
    id: (json['id'] as num?)?.toInt() ?? 0,
    name: json['name'] is String ? json['name'] as String : '',
    nameCn: json['name_cn'] is String ? json['name_cn'] as String : '',
    score: (json['rating']?['score'] as num?)?.toDouble(),
    image:
        ['large', 'common', 'medium', 'small', 'grid']
            .map((size) => json['images']?[size])
            .whereType<String>()
            .where((url) => url.trim().isNotEmpty)
            .firstOrNull ??
        '',
    year:
        DateTime.tryParse(json['air_date']?.toString() ?? '')?.year
            .toString() ??
        '',
  );
}

class BangumiGroup {
  const BangumiGroup({required this.weekdayEn, required this.items});

  final String weekdayEn;
  final List<BangumiItem> items;

  static BangumiGroup fromJson(Map<String, dynamic> json) => BangumiGroup(
    weekdayEn: json['weekday']?['en'] is String
        ? json['weekday']['en'] as String
        : '',
    items: (json['items'] as List? ?? const [])
        .whereType<Map>()
        .map((item) => BangumiItem.fromJson(Map<String, dynamic>.from(item)))
        .toList(),
  );
}

/// 两种日历加载结果的公共字段，供泛型控制器取周与重取时限。
abstract class CalendarLoad {
  String get week;
  DateTime get deadline;
}

/// 首页旧客户端契约：本周有效的 Bangumi 七组数组，整周平铺。
class BangumiLoad implements CalendarLoad {
  const BangumiLoad({
    required this.groups,
    required this.deadline,
    required this.week,
    required this.asOf,
  });

  final List<BangumiGroup> groups;
  @override
  final DateTime deadline;
  @override
  final String week;
  final DateTime asOf;

  static BangumiLoad parse(
    dynamic json,
    String? revalidateHeader,
    DateTime asOf,
    BeijingClock clock,
  ) {
    final deadline = DateTime.tryParse(revalidateHeader ?? '')?.toUtc();
    if (deadline == null) {
      throw const CalendarFormatException('缺少 X-Calendar-Revalidate-At');
    }
    if (json is! List) {
      throw const CalendarFormatException('顶层不是数组');
    }
    if (json.length != 7) {
      throw const CalendarFormatException('分组数量不是 7');
    }
    final groups = <BangumiGroup>[];
    for (final entry in json) {
      if (entry is! Map) throw const CalendarFormatException('分组不是对象');
      final group = BangumiGroup.fromJson(Map<String, dynamic>.from(entry));
      if (group.weekdayEn.isEmpty) {
        throw const CalendarFormatException('分组缺少 weekday.en');
      }
      groups.add(group);
    }
    return BangumiLoad(
      groups: groups,
      deadline: deadline,
      week: clock.weekOf(asOf),
      asOf: asOf,
    );
  }
}

class AnimeEvent {
  const AnimeEvent({
    required this.eventId,
    required this.source,
    required this.kind,
    required this.episode,
    required this.time,
    required this.status,
    required this.fetchedAt,
    required this.stale,
  });

  final String eventId;
  final String source;
  final String kind;
  final String? episode;
  final String? time;
  final String status;
  final DateTime fetchedAt;
  final bool stale;

  static AnimeEvent fromJson(Map<String, dynamic> json) => AnimeEvent(
    eventId: json['event_id'] is String ? json['event_id'] as String : '',
    source: json['source'] is String ? json['source'] as String : '',
    kind: json['kind'] is String ? json['kind'] as String : '',
    episode: json['episode'] is String ? json['episode'] as String : null,
    time: json['time'] is String ? json['time'] as String : null,
    status: json['status'] is String ? json['status'] as String : 'unknown',
    fetchedAt:
        DateTime.tryParse(json['fetched_at']?.toString() ?? '') ??
        DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
    stale: json['stale'] == true,
  );
}

class AnimeCard {
  const AnimeCard({
    required this.workId,
    required this.title,
    required this.poster,
    this.year = '',
    required this.rating,
    required this.links,
    required this.events,
  });

  final String workId;
  final String title;
  final String? poster;
  final String year;
  final double? rating;
  final List<String> links;
  final List<AnimeEvent> events;

  bool get valid => title.isNotEmpty && events.isNotEmpty && links.isNotEmpty;

  static AnimeCard fromJson(Map<String, dynamic> json) => AnimeCard(
    workId: json['work_id']?.toString() ?? '',
    title: json['title'] is String ? json['title'] as String : '',
    poster: json['poster'] is String ? json['poster'] as String : null,
    year: json['year']?.toString() ?? '',
    rating: (json['rating'] as num?)?.toDouble(),
    links: (json['links'] as List? ?? const [])
        .whereType<Map>()
        .map((link) => '${link['site'] ?? ''}|${link['id'] ?? ''}')
        .toList(),
    events: (json['events'] as List? ?? const [])
        .whereType<Map>()
        .map((event) => AnimeEvent.fromJson(Map<String, dynamic>.from(event)))
        .toList(),
  );
}

class AnimeDay {
  const AnimeDay({
    required this.date,
    required this.weekday,
    required this.missingSources,
    required this.staleSources,
    required this.conflict,
    required this.items,
  });

  final String date;
  final String weekday;
  final List<String> missingSources;
  final List<String> staleSources;
  final bool conflict;
  final List<AnimeCard> items;

  bool get complete =>
      missingSources.isEmpty && staleSources.isEmpty && !conflict;

  static AnimeDay fromJson(Map<String, dynamic> json) => AnimeDay(
    date: json['date'] is String ? json['date'] as String : '',
    weekday: json['weekday'] is String ? json['weekday'] as String : '',
    missingSources: (json['missing_sources'] as List? ?? const [])
        .whereType<String>()
        .toList(),
    staleSources: (json['stale_sources'] as List? ?? const [])
        .whereType<String>()
        .toList(),
    conflict: json['conflict'] == true,
    items: (json['items'] as List? ?? const [])
        .whereType<Map>()
        .map((item) => AnimeCard.fromJson(Map<String, dynamic>.from(item)))
        .toList(),
  );
}

class CalendarSource {
  const CalendarSource({
    required this.id,
    required this.state,
    required this.lastSuccessAt,
  });

  final String id;
  final String state;
  final DateTime? lastSuccessAt;

  static CalendarSource fromJson(Map<String, dynamic> json) => CalendarSource(
    id: json['id'] is String ? json['id'] as String : '',
    state: json['state'] is String ? json['state'] as String : '',
    lastSuccessAt: DateTime.tryParse(json['last_success_at']?.toString() ?? ''),
  );
}

/// 动漫页聚合契约：days、pending、sources、partial、as_of、revalidate_at。
class AnimeCalendar {
  const AnimeCalendar({
    required this.partial,
    required this.weekStart,
    required this.asOf,
    required this.revalidateAt,
    required this.sources,
    required this.days,
    required this.pending,
  });

  final bool partial;
  final String weekStart;
  final DateTime asOf;
  final DateTime revalidateAt;
  final List<CalendarSource> sources;
  final List<AnimeDay> days;
  final List<AnimeCard> pending;

  static AnimeCalendar parse(Map<String, dynamic> json, BeijingClock clock) {
    final asOf = DateTime.tryParse(json['as_of']?.toString() ?? '')?.toUtc();
    final revalidateAt = DateTime.tryParse(
      json['revalidate_at']?.toString() ?? '',
    )?.toUtc();
    if (asOf == null || revalidateAt == null || !revalidateAt.isAfter(asOf)) {
      throw const CalendarFormatException('as_of / revalidate_at 无效');
    }
    if (json['timezone'] != 'Asia/Shanghai') {
      throw const CalendarFormatException('timezone 不是 Asia/Shanghai');
    }
    final weekStart = json['week_start'] is String
        ? json['week_start'] as String
        : '';
    if (weekStart != clock.weekOf(asOf)) {
      throw const CalendarFormatException('week_start 与 as_of 不同周');
    }
    final sources = (json['sources'] as List? ?? const [])
        .whereType<Map>()
        .map(
          (source) =>
              CalendarSource.fromJson(Map<String, dynamic>.from(source)),
        )
        .toList();
    final pending = _validCards(json['pending']);
    final rawDays = json['days'];
    if (rawDays is! List || rawDays.length != 7) {
      throw const CalendarFormatException('days 不是 7 天');
    }
    final days = <AnimeDay>[];
    for (var i = 0; i < 7; i++) {
      final entry = rawDays[i];
      if (entry is! Map) throw const CalendarFormatException('day 不是对象');
      final day = AnimeDay.fromJson(Map<String, dynamic>.from(entry));
      final expectedWeekday = kCalendarWeekdays[i];
      // 第 i 天日期 = week_start + i 天（北京日期串直接按 UTC 日期推进）。
      final expectedDate = BeijingClock.formatDay(
        DateTime.utc(
          int.parse(weekStart.substring(0, 4)),
          int.parse(weekStart.substring(5, 7)),
          int.parse(weekStart.substring(8, 10)),
        ).add(Duration(days: i)),
      );
      if (day.weekday != expectedWeekday || day.date != expectedDate) {
        throw CalendarFormatException('第 $i 天日期或星期不符');
      }
      days.add(day);
    }
    return AnimeCalendar(
      partial: json['partial'] == true,
      weekStart: weekStart,
      asOf: asOf,
      revalidateAt: revalidateAt,
      sources: sources,
      days: days,
      pending: pending,
    );
  }

  static List<AnimeCard> _validCards(Object? raw) {
    if (raw is! List) throw const CalendarFormatException('待定列表无效');
    final cards = raw
        .whereType<Map>()
        .map((card) => AnimeCard.fromJson(Map<String, dynamic>.from(card)))
        .toList();
    if (cards.any((card) => !card.valid)) {
      throw const CalendarFormatException('存在缺事件的卡片');
    }
    return cards;
  }
}

class AnimeLoad implements CalendarLoad {
  const AnimeLoad({
    required this.calendar,
    required this.week,
    required this.deadline,
    required this.asOf,
  });

  factory AnimeLoad.of(AnimeCalendar calendar) => AnimeLoad(
    calendar: calendar,
    week: calendar.weekStart,
    deadline: calendar.revalidateAt,
    asOf: calendar.asOf,
  );

  final AnimeCalendar calendar;
  @override
  final String week;
  @override
  final DateTime deadline;
  final DateTime asOf;
}

/// 直播域模型。与站点 `LiveSource` / `LiveChannel` / `EpgProgram` 契约一致。
class LiveSourceEntry {
  const LiveSourceEntry({
    required this.key,
    required this.name,
    required this.url,
    this.ua = '',
    this.epg = '',
    this.from = '',
    this.disabled = false,
    this.playbackPolicy,
  });

  final String key;
  final String name;
  final String url;
  final String ua;
  final String epg;
  final String from;
  final bool disabled;
  final Map<String, dynamic>? playbackPolicy;

  static LiveSourceEntry fromJson(Map<String, dynamic> json) => LiveSourceEntry(
    key: json['key'] is String ? json['key'] as String : '',
    name: json['name'] is String ? json['name'] as String : '',
    url: json['url'] is String ? json['url'] as String : '',
    ua: json['ua'] is String ? json['ua'] as String : '',
    epg: json['epg'] is String ? json['epg'] as String : '',
    from: json['from'] is String ? json['from'] as String : '',
    disabled: json['disabled'] is bool ? json['disabled'] as bool : false,
    playbackPolicy: json['playbackPolicy'] is Map
        ? Map<String, dynamic>.from(json['playbackPolicy'] as Map)
        : null,
  );
}

class LiveChannelEntry {
  const LiveChannelEntry({
    required this.id,
    required this.tvgId,
    required this.name,
    required this.logo,
    required this.group,
    required this.url,
    this.lineId,
  });

  final String id;
  final String tvgId;
  final String name;
  final String logo;
  final String group;
  final String url;
  final String? lineId;

  String get groupKey => group.isEmpty ? '未分组' : group;
}

class EpgProgramEntry {
  const EpgProgramEntry({
    required this.start,
    required this.end,
    required this.title,
  });

  /// 站点契约：ISO 时间字符串（含时区）。
  final String start;
  final String end;
  final String title;

  DateTime? get startAt => DateTime.tryParse(start);
  DateTime? get endAt => DateTime.tryParse(end);

  bool isLive(DateTime now) {
    final from = startAt;
    final to = endAt;
    if (from == null || to == null) return false;
    return !now.isBefore(from) && now.isBefore(to);
  }

  static EpgProgramEntry fromJson(Map<String, dynamic> json) => EpgProgramEntry(
    start: json['start'] is String ? json['start'] as String : '',
    end: json['end'] is String ? json['end'] as String : '',
    title: json['title'] is String ? json['title'] as String : '',
  );
}

/// 预检结果：决定媒体路径（m3u8 走代理或直连，mp4/flv 直连）。
enum LiveStreamKind { m3u8, mp4, flv, unknown }

class PrecheckOutcome {
  const PrecheckOutcome({required this.kind, this.message});

  final LiveStreamKind kind;
  final String? message;
}

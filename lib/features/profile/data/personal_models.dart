import 'dart:convert';

/// 资源键：`source + id`。播放记录按此键隔离，同名跨源不互相覆盖。
String resourceKey(String source, String id) => '$source+$id';

// 旧客户端以秒保存，服务端和桌面端以毫秒保存。
int _savedMillis(int value) =>
    value >= 1000000000 && value < 10000000000 ? value * 1000 : value;

class PlayRecordEntry {
  const PlayRecordEntry({
    required this.key,
    required this.title,
    required this.sourceName,
    required this.cover,
    required this.year,
    required this.index,
    required this.totalEpisodes,
    required this.playTime,
    required this.totalTime,
    required this.saveTime,
    required this.searchTitle,
  });

  final String key;
  final String title;
  final String sourceName;
  final String cover;
  final String year;
  final int index;
  final int totalEpisodes;
  final int playTime;
  final int totalTime;
  final int saveTime;
  final String searchTitle;

  factory PlayRecordEntry.fromJson(String key, Map<String, dynamic> json) =>
      PlayRecordEntry(
        key: key,
        title: _string(json['title']),
        sourceName: _string(json['source_name']),
        cover: _string(json['cover']),
        year: _string(json['year']),
        index: _int(json['index'], fallback: 1),
        totalEpisodes: _int(json['total_episodes']),
        playTime: _int(json['play_time']),
        totalTime: _int(json['total_time']),
        saveTime: _savedMillis(_int(json['save_time'])),
        searchTitle: _string(json['search_title']),
      );

  Map<String, dynamic> toJson() => <String, dynamic>{
    'title': title,
    'source_name': sourceName,
    'cover': cover,
    'year': year,
    'index': index,
    'total_episodes': totalEpisodes,
    'play_time': playTime,
    'total_time': totalTime,
    'save_time': saveTime,
    'search_title': searchTitle,
  };

  static String _string(Object? value) => value is String ? value : '';
  static int _int(Object? value, {int fallback = 0}) =>
      value is num ? value.toInt() : fallback;
}

enum FavoriteOrigin { vod, live }

extension FavoriteOriginX on FavoriteOrigin {
  String get wireName => this == FavoriteOrigin.vod ? 'vod' : 'live';
  String get label => this == FavoriteOrigin.vod ? '点播' : '直播';

  static FavoriteOrigin parse(Object? value) =>
      value == 'live' ? FavoriteOrigin.live : FavoriteOrigin.vod;
}

class FavoriteEntry {
  const FavoriteEntry({
    required this.key,
    required this.origin,
    required this.title,
    required this.sourceName,
    required this.year,
    required this.cover,
    required this.saveTime,
    this.searchTitle = '',
    this.totalEpisodes = 0,
  });

  final String key;
  final FavoriteOrigin origin;
  final String title;
  final String sourceName;
  final String year;
  final String cover;
  final int saveTime;
  final String searchTitle;
  final int totalEpisodes;

  factory FavoriteEntry.fromJson(String key, Map<String, dynamic> json) =>
      FavoriteEntry(
        key: key,
        origin: FavoriteOriginX.parse(json['origin']),
        title: PlayRecordEntry._string(json['title']),
        sourceName: PlayRecordEntry._string(json['source_name']),
        year: PlayRecordEntry._string(json['year']),
        cover: PlayRecordEntry._string(json['cover']),
        saveTime: _savedMillis(PlayRecordEntry._int(json['save_time'])),
        searchTitle: PlayRecordEntry._string(json['search_title']),
        totalEpisodes: PlayRecordEntry._int(json['total_episodes']),
      );

  Map<String, dynamic> toJson() => <String, dynamic>{
    'origin': origin.wireName,
    'title': title,
    'source_name': sourceName,
    'year': year,
    'cover': cover,
    'save_time': saveTime,
    'search_title': searchTitle,
    'total_episodes': totalEpisodes,
  };
}

class SkipConfigEntry {
  const SkipConfigEntry({
    required this.enable,
    required this.introTime,
    required this.outroTime,
  });

  final bool enable;
  final int introTime;
  final int outroTime;

  factory SkipConfigEntry.fromJson(Map<String, dynamic> json) =>
      SkipConfigEntry(
        enable: json['enable'] is bool ? json['enable'] as bool : false,
        introTime: PlayRecordEntry._int(json['intro_time']),
        outroTime: PlayRecordEntry._int(json['outro_time']),
      );

  Map<String, dynamic> toJson() => <String, dynamic>{
    'enable': enable,
    'intro_time': introTime,
    'outro_time': outroTime,
  };
}

/// 单个空间的个人资料快照。
class PersonalSnapshot {
  // 集合快照版本及本机后来成功写入的单项版本。
  final Map<String, String> versions;
  String? versionFor(String path, String key) =>
      versions['$path/$key'] ?? versions[path];

  const PersonalSnapshot({
    this.versions = const {},
    this.records = const <String, PlayRecordEntry>{},
    this.favorites = const <String, FavoriteEntry>{},
    this.history = const <String>[],
    this.historySearchedAt = const <String, int>{},
    this.skipConfigs = const <String, SkipConfigEntry>{},
  });

  final Map<String, PlayRecordEntry> records;
  final Map<String, FavoriteEntry> favorites;
  final List<String> history;
  final Map<String, int> historySearchedAt;
  final Map<String, SkipConfigEntry> skipConfigs;

  PersonalSnapshot copyWith({
    Map<String, String>? versions,
    Map<String, PlayRecordEntry>? records,
    Map<String, FavoriteEntry>? favorites,
    List<String>? history,
    Map<String, int>? historySearchedAt,
    Map<String, SkipConfigEntry>? skipConfigs,
  }) => PersonalSnapshot(
    versions: versions ?? this.versions,
    records: records ?? this.records,
    favorites: favorites ?? this.favorites,
    history: history ?? this.history,
    historySearchedAt: historySearchedAt ?? this.historySearchedAt,
    skipConfigs: skipConfigs ?? this.skipConfigs,
  );

  Map<String, dynamic> toJson() => <String, dynamic>{
    if (versions.isNotEmpty) 'versions': versions,
    'records': records.map((key, value) => MapEntry(key, value.toJson())),
    'favorites': favorites.map((key, value) => MapEntry(key, value.toJson())),
    'history': history,
    if (historySearchedAt.isNotEmpty) 'historySearchedAt': historySearchedAt,
    'skipConfigs': skipConfigs.map(
      (key, value) => MapEntry(key, value.toJson()),
    ),
  };

  factory PersonalSnapshot.fromJson(Map<String, dynamic> json) {
    final records = <String, PlayRecordEntry>{};
    final favorites = <String, FavoriteEntry>{};
    final skips = <String, SkipConfigEntry>{};
    final rawRecords = json['records'];
    final rawFavorites = json['favorites'];
    final rawSkips = json['skipConfigs'];
    if (rawRecords is Map) {
      rawRecords.forEach((key, value) {
        if (value is Map) {
          records[key.toString()] = PlayRecordEntry.fromJson(
            key.toString(),
            Map<String, dynamic>.from(value),
          );
        }
      });
    }
    if (rawFavorites is Map) {
      rawFavorites.forEach((key, value) {
        if (value is Map) {
          favorites[key.toString()] = FavoriteEntry.fromJson(
            key.toString(),
            Map<String, dynamic>.from(value),
          );
        }
      });
    }
    if (rawSkips is Map) {
      rawSkips.forEach((key, value) {
        if (value is Map) {
          skips[key.toString()] = SkipConfigEntry.fromJson(
            Map<String, dynamic>.from(value),
          );
        }
      });
    }
    final rawHistory = json['history'];
    final history = rawHistory is List
        ? rawHistory.whereType<String>().toList()
        : <String>[];
    final timestamps = json['historySearchedAt'];
    return PersonalSnapshot(
      versions: Map<String, String>.from(json['versions'] as Map? ?? const {}),
      records: records,
      favorites: favorites,
      history: history,
      historySearchedAt: {
        if (timestamps is Map)
          for (final keyword in history)
            if (timestamps[keyword] case final int stamp when stamp > 0)
              keyword: stamp,
      },
      skipConfigs: skips,
    );
  }

  @override
  String toString() => 'PersonalSnapshot(${jsonEncode(toJson())})';
}

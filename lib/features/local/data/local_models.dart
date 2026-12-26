import 'dart:convert';

/// 本地源条目。只保存解析所得字段，不携带账号 Cookie 或真实凭据。
class LocalSearchSource {
  const LocalSearchSource({
    required this.key,
    required this.name,
    required this.api,
    this.detail = '',
    this.from = '',
    this.disabled = false,
  });

  final String key;
  final String name;
  final String api;
  final String detail;
  final String from;
  final bool disabled;

  factory LocalSearchSource.fromJson(
    Map<String, dynamic> json,
    String mapKey,
  ) => LocalSearchSource(
    key: _string(json['key'], fallback: mapKey),
    name: _string(json['name']),
    api: _string(json['api']),
    detail: _string(json['detail']),
    from: _string(json['from']),
    disabled: json['disabled'] is bool ? json['disabled'] as bool : false,
  );

  Map<String, dynamic> toJson() => <String, dynamic>{
    'key': key,
    'name': name,
    'api': api,
    'detail': detail,
    'from': from,
    'disabled': disabled,
  };

  static String _string(Object? value, {String fallback = ''}) =>
      value is String && value.isNotEmpty ? value : fallback;
}

class LocalLiveSource {
  const LocalLiveSource({
    required this.key,
    required this.name,
    required this.url,
    this.ua = '',
    this.epg = '',
    this.from = '',
    this.disabled = false,
  });

  final String key;
  final String name;
  final String url;
  final String ua;
  final String epg;
  final String from;
  final bool disabled;

  factory LocalLiveSource.fromJson(Map<String, dynamic> json, String mapKey) =>
      LocalLiveSource(
        key: _string(json['key'], fallback: mapKey),
        name: _string(json['name']),
        url: _string(json['url']),
        ua: _string(json['ua']),
        epg: _string(json['epg']),
        from: _string(json['from']),
        disabled: json['disabled'] is bool ? json['disabled'] as bool : false,
      );

  Map<String, dynamic> toJson() => <String, dynamic>{
    'key': key,
    'name': name,
    'url': url,
    'ua': ua,
    'epg': epg,
    'from': from,
    'disabled': disabled,
  };

  static String _string(Object? value, {String fallback = ''}) =>
      value is String && value.isNotEmpty ? value : fallback;
}

/// 已成功提交到本地空间的订阅快照。
class LocalSnapshot {
  const LocalSnapshot({
    required this.sources,
    required this.liveSources,
    required this.fingerprint,
    this.name,
    this.url,
    this.fetchedAtMs,
  });

  final List<LocalSearchSource> sources;
  final List<LocalLiveSource> liveSources;
  final String fingerprint;
  final String? name;
  final String? url;
  final int? fetchedAtMs;

  bool get isEmpty => sources.isEmpty && liveSources.isEmpty;

  LocalSnapshot copyWith({String? url, int? fetchedAtMs}) => LocalSnapshot(
    sources: sources,
    liveSources: liveSources,
    fingerprint: fingerprint,
    name: name,
    url: url ?? this.url,
    fetchedAtMs: fetchedAtMs ?? this.fetchedAtMs,
  );

  Map<String, dynamic> toJson() => <String, dynamic>{
    'sources': sources.map((item) => item.toJson()).toList(),
    'liveSources': liveSources.map((item) => item.toJson()).toList(),
    'fingerprint': fingerprint,
    if (name != null) 'name': name,
    'url': url,
    'fetchedAtMs': fetchedAtMs,
  };

  factory LocalSnapshot.fromJson(Map<String, dynamic> json) {
    final rawSources = json['sources'];
    final rawLive = json['liveSources'];
    return LocalSnapshot(
      name: json['name'] is String ? json['name'] as String : null,
      sources: rawSources is List
          ? rawSources
                .whereType<Map>()
                .map(
                  (item) => LocalSearchSource.fromJson(
                    Map<String, dynamic>.from(item),
                    '',
                  ),
                )
                .toList()
          : <LocalSearchSource>[],
      liveSources: rawLive is List
          ? rawLive
                .whereType<Map>()
                .map(
                  (item) => LocalLiveSource.fromJson(
                    Map<String, dynamic>.from(item),
                    '',
                  ),
                )
                .toList()
          : <LocalLiveSource>[],
      fingerprint: json['fingerprint'] is String
          ? json['fingerprint'] as String
          : '',
      url: json['url'] is String ? json['url'] as String : null,
      fetchedAtMs: json['fetchedAtMs'] is int
          ? json['fetchedAtMs'] as int
          : null,
    );
  }
}

/// 差异预览：只列出键级变化，不直接覆盖旧快照。
class SubscriptionDiff {
  const SubscriptionDiff({
    required this.addedSources,
    required this.removedSources,
    required this.changedSources,
    required this.addedLive,
    required this.removedLive,
    required this.changedLive,
  });

  final List<String> addedSources;
  final List<String> removedSources;
  final List<String> changedSources;
  final List<String> addedLive;
  final List<String> removedLive;
  final List<String> changedLive;

  bool get hasChanges =>
      addedSources.isNotEmpty ||
      removedSources.isNotEmpty ||
      changedSources.isNotEmpty ||
      addedLive.isNotEmpty ||
      removedLive.isNotEmpty ||
      changedLive.isNotEmpty;

  static SubscriptionDiff between(LocalSnapshot? old, LocalSnapshot next) {
    final oldSources = <String, String>{};
    final oldLive = <String, String>{};
    if (old != null) {
      for (final item in old.sources) {
        oldSources[item.key] = jsonEncode(item.toJson());
      }
      for (final item in old.liveSources) {
        oldLive[item.key] = jsonEncode(item.toJson());
      }
    }
    final nextSources = <String, String>{};
    final nextLive = <String, String>{};
    for (final item in next.sources) {
      nextSources[item.key] = jsonEncode(item.toJson());
    }
    for (final item in next.liveSources) {
      nextLive[item.key] = jsonEncode(item.toJson());
    }

    List<String> added(Iterable<String> keys, Map<String, String> target) =>
        keys.where((key) => !target.containsKey(key)).toList()..sort();
    List<String> removed(Map<String, String> source, Iterable<String> keys) =>
        source.keys.where((key) => !keys.contains(key)).toList()..sort();
    List<String> changed(
      Map<String, String> before,
      Map<String, String> after,
    ) =>
        before.keys
            .where((key) => after.containsKey(key) && before[key] != after[key])
            .toList()
          ..sort();

    return SubscriptionDiff(
      addedSources: added(nextSources.keys, oldSources),
      removedSources: removed(oldSources, nextSources.keys),
      changedSources: changed(oldSources, nextSources),
      addedLive: added(nextLive.keys, oldLive),
      removedLive: removed(oldLive, nextLive.keys),
      changedLive: changed(oldLive, nextLive),
    );
  }
}

import 'dart:convert';
import 'dart:typed_data';

import '../data/local_models.dart';
import 'base58_check.dart';

class SubscriptionParseException implements Exception {
  const SubscriptionParseException(this.message);

  final String message;

  @override
  String toString() => 'SubscriptionParseException: $message';
}

/// 订阅解析。只读解析为临时快照，调用方决定是否提交到本地空间。
abstract final class SubscriptionParser {
  static LocalSnapshot parse(String text) {
    final bytes = Base58Check.decodeRaw(text);
    final json = _decodeJson(bytes);
    if (json is! Map<String, dynamic>) {
      throw const SubscriptionParseException('订阅根节点必须是对象');
    }

    final sources = _entries(json['api_site'])
        .map((entry) => LocalSearchSource.fromJson(entry.value, entry.key))
        .toList();
    final live = _entries(json['lives'])
        .map((entry) => LocalLiveSource.fromJson(entry.value, entry.key))
        .toList();

    if (sources.isEmpty && live.isEmpty) {
      throw const SubscriptionParseException('订阅中没有可用的搜索源或直播源');
    }

    final names = [json['name'], json['SiteName']].whereType<String>();
    return LocalSnapshot(
      name: names
          .map((value) => value.trim())
          .where((value) => value.isNotEmpty)
          .firstOrNull,
      sources: sources,
      liveSources: live,
      fingerprint: _fingerprint(sources, live),
      fetchedAtMs: DateTime.now().millisecondsSinceEpoch,
    );
  }

  static Object? _decodeJson(Uint8List bytes) {
    List<int> payload;
    try {
      payload = Base58Check.verify(bytes);
    } on FormatException catch (checksumError) {
      // NewEraTV 使用普通 Base58。只接受完整 JSON，不能丢弃损坏的校验尾部。
      try {
        return jsonDecode(utf8.decode(bytes));
      } on FormatException {
        throw checksumError;
      }
    }
    try {
      return jsonDecode(utf8.decode(payload));
    } on FormatException {
      throw const SubscriptionParseException('订阅 JSON 格式无效');
    }
  }

  static Iterable<MapEntry<String, Map<String, dynamic>>> _entries(
    Object? raw,
  ) {
    if (raw is! Map) return const <MapEntry<String, Map<String, dynamic>>>[];
    return raw.entries
        .where((entry) => entry.value is Map)
        .map(
          (entry) => MapEntry<String, Map<String, dynamic>>(
            entry.key.toString(),
            Map<String, dynamic>.from(entry.value as Map),
          ),
        );
  }

  static String _fingerprint(
    List<LocalSearchSource> sources,
    List<LocalLiveSource> live,
  ) {
    final payload = <String, dynamic>{
      'sources': sources.map((item) => item.toJson()).toList()
        ..sort((a, b) => a['key'].toString().compareTo(b['key'].toString())),
      'live': live.map((item) => item.toJson()).toList()
        ..sort((a, b) => a['key'].toString().compareTo(b['key'].toString())),
    };
    return jsonEncode(payload);
  }
}

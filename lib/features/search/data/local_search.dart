import 'dart:convert';

import '../../../core/network/api_transport.dart';
import '../../local/data/local_models.dart';
import 'search_models.dart';

/// 本地模式搜索：直接请求订阅来源的公开接口，
/// 不访问任何站点私有 `/api/*` 路径。
class LocalSearchClient {
  LocalSearchClient(this._transport);

  final ApiTransport _transport;

  Future<List<SearchResult>> searchSource(
    LocalSearchSource site,
    String query,
  ) async {
    final url = Uri.parse(
      '${site.api}?ac=videolist&wd=${Uri.encodeQueryComponent(query)}',
    );
    final response = await _transport.send(
      ApiRequest(
        method: 'GET',
        url: url,
        headers: const <String, String>{'Accept': 'application/json'},
      ),
    );
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw LocalSearchException(site.key, 'HTTP ${response.statusCode}');
    }
    return parseVodList(response.body, site);
  }

  /// 解析源接口 `list` 字段（vod_* 键名约定）。
  List<SearchResult> parseVodList(String body, LocalSearchSource site) {
    final dynamic decoded;
    try {
      decoded = jsonDecode(body);
    } on FormatException {
      throw LocalSearchException(site.key, '返回不是 JSON');
    }
    final list = decoded is Map ? decoded['list'] : null;
    if (list is! List) return const <SearchResult>[];
    return list
        .whereType<Map>()
        .map(
          (item) => SearchResult(
            id: item['vod_id']?.toString() ?? '',
            title: item['vod_name'] is String ? item['vod_name'] as String : '',
            poster: item['vod_pic'] is String ? item['vod_pic'] as String : '',
            episodes: const <String>[],
            source: site.key,
            sourceName: site.name,
            year: item['vod_year'] is String ? item['vod_year'] as String : '',
            className: item['vod_class'] is String
                ? item['vod_class'] as String
                : null,
            typeName: item['type_name'] is String
                ? item['type_name'] as String
                : null,
          ),
        )
        .where((item) => item.title.isNotEmpty && item.id.isNotEmpty)
        .toList();
  }
}

class LocalSearchException implements Exception {
  LocalSearchException(this.sourceKey, this.message);

  final String sourceKey;
  final String message;

  @override
  String toString() => '来源 $sourceKey 搜索失败：$message';
}

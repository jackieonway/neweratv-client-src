import 'dart:typed_data';

import '../../../core/network/api_failure.dart';
import '../../../core/network/api_transport.dart';
import '../../../core/network/site_url.dart';
import 'discovery_models.dart';
import '../../search/data/search_api.dart';
import '../../search/data/search_models.dart';

/// 发现页接口契约。分页使用 `pageStart/pageSize`（`/api/douban`）或
/// `start/limit`（categories/recommends），与服务端保持一致。
class DiscoveryApi {
  DiscoveryApi(
    this._transport,
    this._base, {
    this.cookie,
    this.imageProxy = '',
  });
  final String? cookie;
  final String imageProxy;
  final ApiTransport _transport;
  final Uri _base;

  Future<List<SearchResult>> resolve(String title) =>
      SearchApi(_transport, _base).aggregate(title, cookie);
  Future<List<DiscoveryItem>> _list(
    String path,
    Map<String, String> params, [
    String fallback = '',
  ]) async {
    final query = Uri(queryParameters: params).query;
    final response = await _transport.send(
      ApiRequest(
        method: 'GET',
        url: SiteUrl.endpoint(_base, '$path?$query'),
        headers: {'Cookie': ?cookie},
      ),
    );
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw ApiException(
        kind: ApiFailureKind.http,
        status: response.statusCode,
        message: '获取发现数据失败：HTTP ${response.statusCode}',
        path: path,
      );
    }
    final json = response.jsonBody;
    final list = json?['list'];
    if (list is! List ||
        (json?['code'] != null && json?['code'].toString() != '200')) {
      throw const ApiException(
        kind: ApiFailureKind.parse,
        message: '发现数据返回格式无效',
      );
    }
    return list
        .whereType<Map>()
        .map((item) {
          final pic = item['pic'];
          final rating = item['rating'];
          final subtitle = _string(item['card_subtitle']);
          final genres = {
            for (final value in [item['genre'], item['class'], item['genres']])
              if (value is String)
                value.trim()
              else if (value is List)
                ...value.whereType<String>().map((v) => v.trim()),
          }..remove('');
          final category = [item['type_name'], item['category'], fallback]
              .whereType<String>()
              .map((v) => v.trim())
              .firstWhere((v) => v.isNotEmpty, orElse: () => '');
          return DiscoveryItem(
            category: category.isEmpty ? genres.join(' / ') : category,
            genres: genres.join(' / '),
            id: _string(item['id']),
            title: _string(item['title']),
            poster: _string(
              item['poster'] ??
                  item['cover'] ??
                  (pic is Map ? pic['normal'] ?? pic['large'] : null),
            ),
            rate: validScore(
              item['rate'] ?? (rating is Map ? rating['value'] : null),
            ),
            year: _string(
              item['year'] ??
                  RegExp(r'\b\d{4}\b').firstMatch(subtitle)?.group(0),
            ),
          );
        })
        .where((item) => item.title.isNotEmpty)
        .toList();
  }

  static String _string(Object? value) =>
      value is String || value is num ? value.toString() : '';

  Future<List<DiscoveryItem>> recommends(
    String kind, {
    int start = 0,
    int limit = 20,
    String? category,
    String? format,
    String? region,
    String? year,
    String? sort,
    String? label,
  }) => _list(
    '/api/douban/recommends',
    <String, String>{
      'kind': kind,
      'start': '$start',
      'limit': '$limit',
      'category': ?category,
      'format': ?format,
      'region': ?region,
      'year': ?year,
      'sort': ?sort,
      'label': ?label,
    },
    [
      if (category != null && category != 'show') category,
      if (category != '动画')
        kind == 'movie'
            ? '电影'
            : format == '综艺' || category == 'show'
            ? '综艺'
            : '剧集',
    ].join(' / '),
  );

  Future<List<DiscoveryItem>> categories(
    String kind,
    String category,
    String type, {
    int start = 0,
    int limit = 20,
  }) => _list(
    '/api/douban/categories',
    <String, String>{
      'kind': kind,
      'category': category,
      'type': type,
      'start': '$start',
      'limit': '$limit',
    },
    kind == 'movie'
        ? '电影'
        : category == 'show'
        ? '综艺'
        : category == 'tv'
        ? '剧集'
        : '',
  );

  Future<List<DiscoveryItem>> douban(
    String type,
    String tag, {
    int pageStart = 0,
    int pageSize = 16,
  }) => _list('/api/douban', <String, String>{
    'type': type,
    'tag': tag,
    'pageStart': '$pageStart',
    'pageSize': '$pageSize',
  });

  /// 仅本站图片代理可使用站点身份。外部海报、CDN、用户配置的图片服务均匿名。
  Uri? imageUri(String raw, String proxyType) {
    final value = raw.trim();
    if (value.isEmpty) return null;
    final original = Uri.tryParse(
      value.startsWith('//') ? 'https:$value' : value,
    );
    if (original == null || original.userInfo.isNotEmpty) return null;
    if (value.startsWith('/') && !value.startsWith('//')) {
      return _base.resolveUri(original);
    }
    if (!{'http', 'https'}.contains(original.scheme) || original.host.isEmpty) {
      return null;
    }
    final douban = original.host.endsWith('.doubanio.com');
    if (!douban && original.host != 'lain.bgm.tv') return original;
    final secure = original.replace(scheme: 'https');
    if (douban) {
      if (proxyType == 'origin') return secure;
      if (proxyType == 'cmliussss-cdn-tencent') {
        return secure.replace(host: 'img.doubanio.cmliussss.net');
      }
      if (proxyType == 'cmliussss-cdn-ali') {
        return secure.replace(host: 'img.doubanio.cmliussss.com');
      }
      if (proxyType == 'custom' && imageProxy.isNotEmpty) {
        final custom = Uri.tryParse(
          '$imageProxy${Uri.encodeComponent(secure.toString())}',
        );
        if (custom != null &&
            custom.scheme == 'https' &&
            custom.host.isNotEmpty &&
            custom.userInfo.isEmpty) {
          return custom;
        }
      }
    }
    return SiteUrl.endpoint(
      _base,
      '/api/image-proxy?url=${Uri.encodeQueryComponent(secure.toString())}',
    );
  }

  bool isImageProxy(Uri uri) =>
      uri.origin == _base.origin && uri.path == '/api/image-proxy';

  Future<Uint8List> fetchPoster(Uri uri) async {
    if (!isImageProxy(uri) || cookie == null || cookie!.isEmpty) {
      throw StateError('图片代理不可用');
    }
    final response = await _transport.send(
      ApiRequest(
        method: 'GET',
        url: uri,
        headers: {'Cookie': cookie!, 'Accept': 'image/*'},
      ),
    );
    if (response.statusCode != 200 || response.bodyBytes.isEmpty) {
      throw StateError('图片加载失败');
    }
    return Uint8List.fromList(response.bodyBytes);
  }
}

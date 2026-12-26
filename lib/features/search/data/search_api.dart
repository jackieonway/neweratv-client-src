import '../../../core/network/api_failure.dart';
import '../../../core/network/api_transport.dart';
import '../../../core/network/site_url.dart';
import 'search_models.dart';
import 'sse_client.dart';

/// 站点搜索接口契约：suggestions、聚合 JSON、单源重试。
/// SSE 流走 [SearchEventSource]，不经过缓冲式传输层。
class SearchApi {
  SearchApi(this._transport, this._base, {SearchEventSource? eventSource})
    : eventSource = eventSource ?? SseSearchEventSource();

  final ApiTransport _transport;
  final Uri _base;
  final SearchEventSource eventSource;

  Future<ApiResponse> _get(String path, String? cookie) => _transport.send(
    ApiRequest(
      method: 'GET',
      url: SiteUrl.endpoint(_base, path),
      headers: <String, String>{
        'Accept': 'application/json',
        if (cookie != null && cookie.isNotEmpty) 'Cookie': cookie,
      },
    ),
  );

  void _assertOk(ApiResponse response) {
    if (response.statusCode >= 200 && response.statusCode < 300) return;
    throw ApiException(
      kind: ApiFailureKind.http,
      status: response.statusCode,
      message: '搜索请求失败：HTTP ${response.statusCode}',
    );
  }

  Future<List<SearchSuggestion>> suggestions(
    String query,
    String? cookie,
  ) async {
    final response = await _get(
      '/api/search/suggestions?q=${Uri.encodeQueryComponent(query)}',
      cookie,
    );
    _assertOk(response);
    final json = response.jsonBody;
    final list = json?['suggestions'];
    if (list is! List) return const <SearchSuggestion>[];
    return list
        .whereType<Map>()
        .map(
          (item) => SearchSuggestion.fromJson(Map<String, dynamic>.from(item)),
        )
        .toList();
  }

  /// 聚合 JSON 搜索（一次性全量返回，非流式）。
  Future<List<SearchResult>> aggregate(String query, String? cookie) async {
    final response = await _get(
      '/api/search?q=${Uri.encodeQueryComponent(query)}',
      cookie,
    );
    _assertOk(response);
    final json = response.jsonBody;
    final list = json?['results'];
    if (list is! List) return const <SearchResult>[];
    return list
        .whereType<Map>()
        .map((item) => SearchResult.fromJson(Map<String, dynamic>.from(item)))
        .toList();
  }

  /// 单源重试：只请求指定资源，失败返回 null（区别于 404 无源）。
  Future<List<SearchResult>?> retryOne(
    String query,
    String resourceId,
    String? cookie,
  ) async {
    final response = await _get(
      '/api/search/one?q=${Uri.encodeQueryComponent(query)}'
      '&resourceId=${Uri.encodeQueryComponent(resourceId)}',
      cookie,
    );
    _assertOk(response);
    final json = response.jsonBody;
    if (json == null || json['result'] == null) return const <SearchResult>[];
    final result = json['result'];
    if (result is! Map) return const <SearchResult>[];
    return <SearchResult>[
      SearchResult.fromJson(Map<String, dynamic>.from(result)),
    ];
  }

  /// SSE 聚合搜索流。
  Stream<SearchEvent> stream(String query, String? cookie) {
    final url = SiteUrl.endpoint(
      _base,
      '/api/search/ws?q=${Uri.encodeQueryComponent(query)}',
    );
    return eventSource.events(url, <String, String>{
      if (cookie != null && cookie.isNotEmpty) 'Cookie': cookie,
      'Accept': 'text/event-stream',
    });
  }
}

import 'dart:convert';

import '../../../core/network/api_failure.dart';
import '../../../core/network/api_transport.dart';
import '../../../core/network/site_url.dart';
import 'personal_models.dart';

/// 四条个人数据接口的 HTTP 契约。所有写操作必须携带明确的资源键，
/// 不构造无键的全量删除请求。
class PersonalApi {
  PersonalApi(this._transport, this._base);

  final ApiTransport _transport;
  final Uri _base;

  Future<ApiResponse> _send(
    String method,
    String path, {
    String? cookie,
    String? body,
    String? version,
  }) => _transport.send(
    ApiRequest(
      method: method,
      url: SiteUrl.endpoint(_base, path),
      headers: <String, String>{
        'X-Personal-Version': ?version,
        'Accept': 'application/json',
        if (cookie != null && cookie.isNotEmpty) 'Cookie': cookie,
        if (body != null) 'Content-Type': 'application/json',
      },
      body: body,
    ),
  );

  void _ensureSuccess(ApiResponse response, String path) {
    if (response.statusCode >= 200 && response.statusCode < 300) return;
    final json = response.jsonBody;
    final message =
        json?['error'] is String && (json!['error'] as String).isNotEmpty
        ? json['error'] as String
        : '请求失败：HTTP ${response.statusCode}';
    throw ApiException(
      kind: ApiFailureKind.http,
      status: response.statusCode,
      message: message,
      path: path,
    );
  }

  String? _version(ApiResponse response) {
    for (final header in response.headers.entries) {
      if (header.key.toLowerCase() == 'x-personal-version') return header.value;
    }
    return null;
  }

  Future<Map<String, dynamic>> _fetchMap(
    String path,
    String cookie, [
    void Function(String?)? onVersion,
  ]) async {
    final response = await _send('GET', path, cookie: cookie);
    _ensureSuccess(response, path);
    final json = response.jsonBody;
    if (json is! Map<String, dynamic>) {
      throw const ApiException(
        kind: ApiFailureKind.parse,
        message: '个人数据返回格式无效',
      );
    }
    onVersion?.call(_version(response));
    return json;
  }

  Future<List<String>> _fetchList(String path, String cookie) async {
    final response = await _send('GET', path, cookie: cookie);
    _ensureSuccess(response, path);
    Object? decoded;
    try {
      decoded = jsonDecode(response.body);
    } on FormatException {
      // 交给统一的搜索历史格式错误分支。
    }
    if (decoded is! List) {
      throw const ApiException(
        kind: ApiFailureKind.parse,
        message: '搜索历史返回格式无效',
      );
    }
    return decoded.whereType<String>().toList();
  }

  Future<void> _write(
    String path,
    String cookie,
    Map<String, dynamic> payload, {
    String? version,
    void Function(String?)? confirmed,
  }) async {
    final response = await _send(
      'POST',
      path,
      cookie: cookie,
      body: jsonEncode(payload),
      version: version,
    );
    _ensureSuccess(response, path);
    confirmed?.call(_version(response));
  }

  Future<void> _delete(
    String path,
    String cookie, {
    String? version,
    void Function(String?)? confirmed,
  }) async {
    final response = await _send(
      'DELETE',
      path,
      cookie: cookie,
      version: version,
    );
    _ensureSuccess(response, path);
    confirmed?.call(_version(response));
  }

  Future<Map<String, PlayRecordEntry>> fetchRecords(
    String cookie, {
    void Function(String?)? onVersion,
  }) async {
    final raw = await _fetchMap('/api/playrecords', cookie, onVersion);
    return raw.map(
      (key, value) => MapEntry<String, PlayRecordEntry>(
        key,
        PlayRecordEntry.fromJson(key, Map<String, dynamic>.from(value as Map)),
      ),
    );
  }

  Future<void> writeRecord(
    String cookie,
    String key,
    PlayRecordEntry record, {
    String? version,
    void Function(String?)? confirmed,
  }) => _write(
    '/api/playrecords',
    cookie,
    <String, dynamic>{'key': key, 'record': record.toJson()},
    version: version,
    confirmed: confirmed,
  );

  Future<void> deleteRecord(
    String cookie,
    String key, {
    String? version,
    void Function(String?)? confirmed,
  }) => _delete(
    '/api/playrecords?key=${Uri.encodeComponent(key)}',
    cookie,
    version: version,
    confirmed: confirmed,
  );

  /// 仅播放记录支持无键整栏清空；收藏不提供此操作。
  Future<void> clearRecords(
    String cookie, {
    String? version,
    void Function(String?)? confirmed,
  }) => _delete(
    '/api/playrecords',
    cookie,
    version: version,
    confirmed: confirmed,
  );

  Future<Map<String, FavoriteEntry>> fetchFavorites(
    String cookie, {
    void Function(String?)? onVersion,
  }) async {
    final raw = await _fetchMap('/api/favorites', cookie, onVersion);
    return raw.map(
      (key, value) => MapEntry<String, FavoriteEntry>(
        key,
        FavoriteEntry.fromJson(key, Map<String, dynamic>.from(value as Map)),
      ),
    );
  }

  Future<void> writeFavorite(
    String cookie,
    String key,
    FavoriteEntry favorite, {
    String? version,
    void Function(String?)? confirmed,
  }) => _write(
    '/api/favorites',
    cookie,
    <String, dynamic>{'key': key, 'favorite': favorite.toJson()},
    version: version,
    confirmed: confirmed,
  );

  Future<void> deleteFavorite(
    String cookie,
    String key, {
    String? version,
    void Function(String?)? confirmed,
  }) => _delete(
    '/api/favorites?key=${Uri.encodeComponent(key)}',
    cookie,
    version: version,
    confirmed: confirmed,
  );

  Future<List<String>> fetchHistory(String cookie) =>
      _fetchList('/api/searchhistory', cookie);

  Future<void> addHistory(String cookie, String keyword) => _write(
    '/api/searchhistory',
    cookie,
    <String, dynamic>{'keyword': keyword},
  );

  Future<void> deleteHistory(String cookie, String keyword) => _delete(
    '/api/searchhistory?keyword=${Uri.encodeComponent(keyword)}',
    cookie,
  );

  Future<Map<String, SkipConfigEntry>> fetchSkipConfigs(String cookie) async {
    final raw = await _fetchMap('/api/skipconfigs', cookie);
    return raw.map(
      (key, value) => MapEntry<String, SkipConfigEntry>(
        key,
        SkipConfigEntry.fromJson(Map<String, dynamic>.from(value as Map)),
      ),
    );
  }

  Future<void> writeSkipConfig(
    String cookie,
    String key,
    SkipConfigEntry config,
  ) => _write('/api/skipconfigs', cookie, <String, dynamic>{
    'key': key,
    'config': config.toJson(),
  });

  Future<void> deleteSkipConfig(String cookie, String key) =>
      _delete('/api/skipconfigs?key=${Uri.encodeComponent(key)}', cookie);
}

import 'api_failure.dart';
import 'api_transport.dart';
import 'session_cookies.dart';

/// 仅当前站点的完整会话收到 ACCESS_EXPIRED 时刷新，并重试一次。
/// 同一站点同一会话的并发请求共用一次刷新。
class SessionRefreshTransport implements ApiTransport {
  SessionRefreshTransport({
    required this.inner,
    this.refresher,
    this.isCurrent,
  });

  final ApiTransport inner;
  final Future<String?> Function()? refresher;
  final bool Function(Uri, String)? isCurrent;
  final _inFlight = <(String, String), Future<String?>>{};

  bool _isAccessExpired(ApiResponse response) {
    if (response.statusCode != 401) return false;
    final json = response.jsonBody;
    return json != null && json['code'] == 'ACCESS_EXPIRED';
  }

  Future<String?> _refreshOnce(String origin, String cookie) {
    final key = (origin, cookie);
    return _inFlight.putIfAbsent(
      key,
      () => _refresh().whenComplete(() {
        _inFlight.remove(key);
      }),
    );
  }

  Future<String?> _refresh() async {
    final localRefresher = refresher;
    if (localRefresher == null) return null;
    try {
      return await localRefresher();
    } on ApiException {
      return null;
    }
  }

  @override
  Future<ApiResponse> send(
    ApiRequest request, {
    CancelToken? cancelToken,
  }) async {
    final response = await inner.send(request, cancelToken: cancelToken);
    if (!_isAccessExpired(response)) return response;
    final cookie = request.headers['Cookie'];
    if (cookie == null ||
        SessionCookies.parse(cookie) == null ||
        isCurrent?.call(request.url, cookie) == false) {
      return response;
    }
    final refreshed = await _refreshOnce(request.url.origin, cookie);
    if (refreshed == null ||
        SessionCookies.parse(refreshed) == null ||
        isCurrent?.call(request.url, refreshed) == false) {
      return response;
    }
    final headers = Map<String, String>.from(request.headers);
    headers['Cookie'] = refreshed;
    final retry = ApiRequest(
      method: request.method,
      url: request.url,
      headers: headers,
      body: request.body,
      bodyBytes: request.bodyBytes,
      timeout: request.timeout,
    );
    return inner.send(retry, cancelToken: cancelToken);
  }

  @override
  Stream<String> sendStream(ApiRequest request, {CancelToken? cancelToken}) =>
      inner.sendStream(request, cancelToken: cancelToken);
}

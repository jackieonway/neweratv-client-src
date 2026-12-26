import 'package:neweratv/core/network/api_transport.dart';

class AccountTransport implements ApiTransport {
  @override
  Stream<String> sendStream(ApiRequest request, {CancelToken? cancelToken}) =>
      throw UnsupportedError('no stream in test');

  AccountTransport({
    required this.registerEnabled,
    required this.role,
    this.warning = false,
    this.loginStatus = 200,
  });

  final bool registerEnabled;
  final String role;
  final bool warning;
  final int loginStatus;

  @override
  Future<ApiResponse> send(
    ApiRequest request, {
    CancelToken? cancelToken,
  }) async {
    if (request.url.path == '/api/login' && loginStatus != 200) {
      return ApiResponse(
        statusCode: loginStatus,
        headers: const {},
        body: '<html>gateway</html>',
      );
    }
    final body = switch (request.url.path) {
      '/api/server-config' =>
        '{"SiteName":"QA站","StorageType":"postgresql","Version":"9",'
            '"PublicConfig":{"SiteName":"QA站","Announcement":"公告","DoubanProxyType":"none",'
            '"DoubanProxy":"","DoubanImageProxyType":"none","DoubanImageProxy":"",'
            '"DisableYellowFilter":false,"FluidSearch":false,"EnableWebLive":false,'
            '"EnableRegister":$registerEnabled,"CustomCategories":[]}}',
      '/api/admin/config' =>
        '{"Actor":"qa","Version":"9","Role":"$role","Config":{}}',
      '/api/login' => '{"ok":true}',
      _ => '{"ok":true}',
    };
    final headers = request.url.path == '/api/login'
        ? <String, String>{
            'set-cookie': 'ntv_session=TOKEN; Path=/; HttpOnly, ntv_refresh=refresh-TOKEN; Path=/; HttpOnly',
          }
        : <String, String>{};
    return ApiResponse(
      statusCode: warning && request.url.path == '/api/playrecords' ? 307 : 200,
      headers: <String, String>{
        'content-type': 'application/json',
        ...headers,
        if (warning && request.url.path == '/api/playrecords')
          'location': '/warning',
      },
      body: body,
    );
  }
}

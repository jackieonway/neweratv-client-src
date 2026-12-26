import 'dart:convert';

import '../../../core/network/api_failure.dart';
import '../../../core/network/api_transport.dart';
import '../../../core/network/session_cookies.dart';
import '../../../core/network/site_url.dart';
import '../models/public_config.dart';
import '../models/session_snapshot.dart';

/// 登录与注册的会话凭据按站点隔离。
class AuthResult {
  const AuthResult({
    required this.cookie,
    required this.username,
    this.role = UserRole.user,
  });

  final String cookie;
  final String username;
  final UserRole role;
}

/// 账号、站点公开配置和会话校验。
class AuthApi {
  AuthApi(this._transport);

  final ApiTransport _transport;

  Future<ApiResponse> _send(
    Uri base,
    String path,
    String method, {
    Map<String, String> headers = const <String, String>{},
    String? body,
    CancelToken? cancel,
  }) => _transport.send(
    ApiRequest(
      method: method,
      url: SiteUrl.endpoint(base, path),
      headers: headers,
      body: body,
    ),
    cancelToken: cancel,
  );

  Future<ApiResponse> _sendJson(
    Uri base,
    String path,
    Map<String, dynamic> payload, {
    String? cookie,
    CancelToken? cancel,
  }) {
    final headers = <String, String>{
      'Content-Type': 'application/json',
      'Accept': 'application/json',
    };
    if (cookie != null && cookie.isNotEmpty) {
      headers['Cookie'] = cookie;
    }
    return _send(
      base,
      path,
      'POST',
      headers: headers,
      body: jsonEncode(payload),
      cancel: cancel,
    );
  }

  /// 必须先于任何凭据请求完成。
  Future<ServerConfig> fetchServerConfig(
    Uri base, {
    CancelToken? cancel,
  }) async {
    final response = await _send(
      base,
      '/api/server-config',
      'GET',
      headers: const <String, String>{'Accept': 'application/json'},
      cancel: cancel,
    );
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw _httpFailure(response, '/api/server-config');
    }
    final json = response.jsonBody;
    if (json == null) {
      throw const ApiException(
        kind: ApiFailureKind.parse,
        message: '站点配置返回格式无效',
        path: '/api/server-config',
      );
    }
    try {
      return ServerConfig.fromJson(json);
    } on FormatException catch (error) {
      throw ApiException(
        kind: ApiFailureKind.parse,
        message: error.message,
        path: '/api/server-config',
      );
    }
  }

  /// 站点未配置 `NEWERATV_PASSWORD` 时，网关把受保护 API 重定向到 `/warning`。
  /// 这里用一个只读探测请求识别该状态；不进入任何业务页。
  Future<bool> probeSecurityWarning(Uri base, {CancelToken? cancel}) async {
    final response = await _send(
      base,
      '/api/playrecords',
      'GET',
      headers: const <String, String>{'Accept': 'application/json'},
      cancel: cancel,
    );
    final location = response.location ?? '';
    if ((response.statusCode == 307 || response.statusCode == 302) &&
        location.contains('/warning')) {
      return true;
    }
    // 401/403/200 都表示网关正常工作；其他状态按失败处理。
    if (response.statusCode == 401 ||
        response.statusCode == 403 ||
        (response.statusCode >= 200 && response.statusCode < 300)) {
      return false;
    }
    throw _httpFailure(response, '/api/playrecords');
  }

  Future<AuthResult> login(
    Uri base,
    String username,
    String password, {
    CancelToken? cancel,
  }) => _authenticate(
    base,
    '/api/login',
    username,
    password,
    fallback: '用户名或密码错误',
    cancel: cancel,
  );

  Future<AuthResult> register(
    Uri base,
    String username,
    String password, {
    CancelToken? cancel,
  }) => _authenticate(
    base,
    '/api/register',
    username,
    password,
    fallback: '注册失败',
    cancel: cancel,
  );

  Future<AuthResult> _authenticate(
    Uri base,
    String path,
    String username,
    String password, {
    required String fallback,
    CancelToken? cancel,
  }) async {
    final response = await _sendJson(base, path, <String, dynamic>{
      'username': username,
      'password': password,
    }, cancel: cancel);
    _ensureSuccess(response, path, fallback: fallback);
    final cookie = SessionCookies.fromResponse(response)?.header;
    if (cookie == null) {
      throw ApiException(
        kind: ApiFailureKind.parse,
        message: '站点未返回完整会话凭据，请检查服务端版本',
        path: path,
      );
    }
    return AuthResult(cookie: cookie, username: username);
  }

  /// 刷新成功后使用服务端轮换的整对凭据。
  Future<String?> refreshSession(
    Uri base,
    String refreshValue, {
    CancelToken? cancel,
  }) async {
    const path = '/api/auth/refresh';
    final response = await _send(
      base,
      path,
      'POST',
      headers: <String, String>{
        'Accept': 'application/json',
        'Content-Type': 'application/json',
        'Cookie': 'ntv_refresh=$refreshValue',
      },
      body: '{}',
      cancel: cancel,
    );
    if (response.statusCode < 200 || response.statusCode >= 300) return null;
    return SessionCookies.fromResponse(response)?.header;
  }

  Future<void> logout(Uri base, String cookie, {CancelToken? cancel}) async {
    const path = '/api/logout';
    final response = await _sendJson(
      base,
      path,
      const <String, dynamic>{},
      cookie: cookie,
      cancel: cancel,
    );
    if (response.statusCode != 200 &&
        response.statusCode != 204 &&
        response.statusCode != 401) {
      throw _httpFailure(response, path);
    }
  }

  Future<void> changePassword(
    Uri base,
    String cookie,
    String oldPassword,
    String newPassword, {
    CancelToken? cancel,
  }) async {
    const path = '/api/change-password';
    final response = await _sendJson(
      base,
      path,
      <String, dynamic>{'oldPassword': oldPassword, 'newPassword': newPassword},
      cookie: cookie,
      cancel: cancel,
    );
    _ensureSuccess(response, path, fallback: '修改密码失败');
  }

  /// 普通账号与无效会话在管理接口都可能得到 401，用只读私有接口区分。
  Future<String?> validateSession(
    Uri base,
    String cookie, {
    CancelToken? cancel,
  }) async {
    final pair = SessionCookies.parse(cookie);
    if (pair == null) return null;
    const path = '/api/playrecords';
    final response = await _send(
      base,
      path,
      'GET',
      headers: {'Cookie': pair.header, 'Accept': 'application/json'},
      cancel: cancel,
    );
    if (response.statusCode == 401 &&
        response.jsonBody?['code'] == 'ACCESS_EXPIRED') {
      if (cancel?.isCancelled ?? false) return null;
      return refreshSession(base, pair.refresh, cancel: cancel);
    }
    if (response.statusCode == 401 || response.statusCode == 403) return null;
    _ensureSuccess(response, path, fallback: '无法验证登录状态');
    return pair.header;
  }

  /// 只读角色探测。普通用户对 `/api/admin/config` 得到 401，按 user 处理，
  /// 不作为登录失效；这样站长才能隐藏改密入口，而普通用户不被误踢。
  Future<UserRole> probeRole(
    Uri base,
    String cookie, {
    CancelToken? cancel,
  }) async {
    final response = await _send(
      base,
      '/api/admin/config',
      'GET',
      headers: <String, String>{'Accept': 'application/json', 'Cookie': cookie},
      cancel: cancel,
    );
    if (response.statusCode == 401 || response.statusCode == 403) {
      if (await validateSession(base, cookie, cancel: cancel) != null) {
        return UserRole.user;
      }
      throw const ApiException(
        kind: ApiFailureKind.http,
        status: 401,
        message: '站点未接受登录会话，请重新登录',
      );
    }
    if (response.statusCode != 200) {
      throw _httpFailure(response, '/api/admin/config', fallback: '无法读取账号权限');
    }
    final role = response.jsonBody?['Role'];
    return UserRoleX.parse(role);
  }

  void _ensureSuccess(
    ApiResponse response,
    String path, {
    required String fallback,
  }) {
    if (response.statusCode >= 200 && response.statusCode < 300) return;
    throw _httpFailure(response, path, fallback: fallback);
  }

  ApiException _httpFailure(
    ApiResponse response,
    String path, {
    String fallback = '请求失败',
  }) {
    final login = path == '/api/login';
    var message = login
        ? switch (response.statusCode) {
            401 => '用户名或密码错误，请确认账号属于当前站点',
            403 => '站点拒绝登录，请联系站点管理员',
            429 => '尝试次数过多，请稍后再试',
            _ => '站点返回 HTTP ${response.statusCode}，请检查服务状态',
          }
        : response.statusCode == 401
        ? 'Unauthorized'
        : fallback;
    var details = '';
    final json = response.jsonBody;
    if (json != null) {
      final reason = json['error'] ?? json['message'];
      if (reason is String &&
          reason.trim().isNotEmpty &&
          !(login &&
              [
                'unauthorized',
                'forbidden',
              ].contains(reason.trim().toLowerCase()))) {
        message = reason;
      }
      if (json['details'] is String) details = json['details'] as String;
    } else if (!login &&
        response.body.isNotEmpty &&
        response.statusCode != 401 &&
        response.statusCode != 307) {
      message = response.body.trim();
    }
    return ApiException(
      kind: ApiFailureKind.http,
      status: response.statusCode,
      message: message.isEmpty ? fallback : message,
      details: details.isEmpty ? null : details,
      path: path,
    );
  }
}

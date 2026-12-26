import 'api_transport.dart';

/// 访问与刷新凭据必须成对签发、存储和轮换。
final class SessionCookies {
  const SessionCookies._(this.access, this.refresh);

  final String access;
  final String refresh;

  String get header => 'ntv_session=$access; ntv_refresh=$refresh';

  // RFC 6265 的 cookie-octet，排除空白、控制字符和分隔符。
  static final _value = RegExp(
    r'^[\x21\x23-\x2b\x2d-\x3a\x3c-\x5b\x5d-\x7e]+$',
  );

  static SessionCookies? _pair(String? access, String? refresh) {
    if (access == null ||
        !_value.hasMatch(access) ||
        refresh == null ||
        !_value.hasMatch(refresh)) {
      return null;
    }
    return SessionCookies._(access, refresh);
  }

  static SessionCookies? fromResponse(ApiResponse response) => _pair(
    response.setCookieNamed('ntv_session'),
    response.setCookieNamed('ntv_refresh'),
  );

  /// 持久化的请求头只允许包含两个会话字段，禁止转发额外凭据。
  static SessionCookies? parse(String? header) {
    if (header == null) return null;
    final parts = header.split(';');
    if (parts.length != 2) return null;
    final values = <String, String>{};
    for (final part in parts) {
      final i = part.indexOf('=');
      if (i <= 0) return null;
      values[part.substring(0, i).trim()] = part.substring(i + 1).trim();
    }
    return _pair(values['ntv_session'], values['ntv_refresh']);
  }
}

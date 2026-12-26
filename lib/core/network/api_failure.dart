/// 网络层失败分类。
///
/// 证书错误单独成类：客户端任何路径都不得通过忽略证书错误来“修复”连接。
enum ApiFailureKind { network, tls, cancelled, http, parse, storage }

/// 统一网络异常。HTTP 非 2xx 由调用方按 `status` 解释，不在这里抛出；
/// 这里只承载传输层失败与由业务层主动构造的语义异常。
class ApiException implements Exception {
  const ApiException({
    required this.kind,
    required this.message,
    this.status,
    this.details,
    this.path,
  });

  final ApiFailureKind kind;
  final String message;
  final int? status;
  final String? details;
  final String? path;

  bool get isUnauthorized => status == 401;
  bool get isForbidden => status == 403;
  bool get isTls => kind == ApiFailureKind.tls;
  bool get isCancelled => kind == ApiFailureKind.cancelled;

  @override
  String toString() =>
      'ApiException(kind: $kind, status: $status, path: $path, message: $message)';
}

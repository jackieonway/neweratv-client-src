import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import 'api_failure.dart';

/// 与具体 HTTP 实现解耦的请求描述，便于契约测试注入假传输。
class ApiRequest {
  const ApiRequest({
    required this.method,
    required this.url,
    this.headers = const <String, String>{},
    this.body,
    this.bodyBytes,
    this.timeout = const Duration(seconds: 15),
  });

  final String method;
  final Uri url;
  final Map<String, String> headers;
  // v1.2.0 校验变更请求的来源。仅为本站 API 构造同源头，不转发给外部媒体。
  bool get requiresOrigin =>
      url.path.startsWith('/api/') &&
      (const {
            'POST',
            'PUT',
            'PATCH',
            'DELETE',
          }.contains(method.toUpperCase()) ||
          url.path == '/api/admin/source/validate');

  Map<String, String> get wireHeaders => {
    ...headers,
    if (requiresOrigin) 'Origin': url.origin,
    // 1 是设备标识格式版本。只向会话接口提供平台，不包含设备唯一标识。
    if (const {
      '/api/login',
      '/api/register',
      '/api/auth/refresh',
    }.contains(url.path))
      'User-Agent': 'NewEraTV/1 (${Platform.operatingSystem})',
  };

  final String? body;

  /// 二进制请求体（multipart 上传备份文件等）。
  final List<int>? bodyBytes;
  final Duration timeout;
}

/// 与具体 HTTP 实现解耦的响应描述。
class ApiResponse {
  const ApiResponse({
    required this.statusCode,
    required this.headers,
    required this.body,
    this.bodyBytes = const <int>[],
  });

  final int statusCode;
  final Map<String, String> headers;
  final String body;

  /// 二进制响应体（备份导出下载等）。
  final List<int> bodyBytes;

  Map<String, dynamic>? get jsonBody {
    if (body.isEmpty) return null;
    try {
      final decoded = jsonDecode(body);
      return decoded is Map<String, dynamic> ? decoded : null;
    } on FormatException {
      return null;
    }
  }

  /// 网关在站点缺少访问密码时返回 307 + `Location: /warning`。
  String? get location {
    final value = headers.entries.where(
      (entry) => entry.key.toLowerCase() == 'location',
    );
    return value.isEmpty ? null : value.first.value;
  }

  /// 解析响应中的全部 Set-Cookie 头。
  ///
  /// 响应头经 Map 合并后，多枚 Cookie 会以逗号拼接（且 Expires 日期内部
  /// 也含逗号），因此按「逗号后紧跟 cookie 名 =」的模式切分。
  List<String> get setCookieHeaders {
    final merged = headers.entries
        .where((entry) => entry.key.toLowerCase() == 'set-cookie')
        .map((entry) => entry.value)
        .join(',\n');
    if (merged.isEmpty) return const <String>[];
    return merged.split(RegExp(r',(?=\s*[A-Za-z][A-Za-z0-9_-]*\s*=)'));
  }

  /// 返回指定名称 Cookie 的值（在全部 Set-Cookie 头中查找）。
  String? setCookieNamed(String name) {
    for (final entry in setCookieHeaders) {
      final first = entry.split(';').first.trim();
      final separator = first.indexOf('=');
      if (separator <= 0) continue;
      if (first.substring(0, separator).trim() != name) continue;
      return first.substring(separator + 1).trim();
    }
    return null;
  }
}

/// 取消令牌：切站或新登录开始时终止旧请求。
class CancelToken {
  bool _cancelled = false;

  bool get isCancelled => _cancelled;

  void cancel() => _cancelled = true;
}

/// 可替换的请求传输层。
abstract class ApiTransport {
  Future<ApiResponse> send(ApiRequest request, {CancelToken? cancelToken});

  /// 流式文本响应（SSE 等）。解码为 UTF-8 文本块流；
  /// [cancelToken] 取消后立即关闭连接。不支持时抛 [UnsupportedError]。
  Stream<String> sendStream(ApiRequest request, {CancelToken? cancelToken}) =>
      throw UnsupportedError('当前传输层不支持流式请求');
}

/// 生产实现。使用 `package:http` 的默认客户端，不注册任何
/// `badCertificateCallback`，因此证书校验失败会原样抛出。
class HttpApiTransport implements ApiTransport {
  HttpApiTransport({http.Client? client}) : _client = client ?? http.Client();

  final http.Client _client;

  @override
  Future<ApiResponse> send(
    ApiRequest request, {
    CancelToken? cancelToken,
  }) async {
    if (cancelToken?.isCancelled ?? false) {
      throw const ApiException(
        kind: ApiFailureKind.cancelled,
        message: '请求已取消',
      );
    }

    try {
      final baseRequest = http.Request(request.method, request.url)
        ..followRedirects =
            !request.requiresOrigin &&
            !request.headers.keys.any((k) => k.toLowerCase() == 'cookie')
        ..headers.addAll(request.wireHeaders);
      if (request.body != null) {
        baseRequest.body = request.body!;
      } else if (request.bodyBytes != null) {
        baseRequest.bodyBytes = request.bodyBytes!;
      }

      final streamed = await _client.send(baseRequest).timeout(request.timeout);
      // 响应头到达不代表分片下载完成；停在半包时也要释放订阅，供直播层重试。
      final bounded = http.ByteStream(
        streamed.stream.timeout(
          request.timeout,
          onTimeout: (sink) {
            sink.addError(TimeoutException('响应数据超时'));
            sink.close();
          },
        ),
      );
      final bytes = await bounded.toBytes();
      final response = http.Response.bytes(
        bytes,
        streamed.statusCode,
        headers: streamed.headers,
      );
      if (cancelToken?.isCancelled ?? false) {
        throw const ApiException(
          kind: ApiFailureKind.cancelled,
          message: '请求已取消',
        );
      }
      return ApiResponse(
        statusCode: response.statusCode,
        headers: Map<String, String>.from(response.headers),
        body: response.body,
        bodyBytes: response.bodyBytes,
      );
    } on ApiException {
      rethrow;
    } on TimeoutException {
      throw const ApiException(
        kind: ApiFailureKind.network,
        message: '连接超时，请检查站点地址与网络',
      );
    } on HandshakeException {
      throw const ApiException(
        kind: ApiFailureKind.tls,
        message: '证书校验失败，未建立连接；请核实站点证书，客户端不会跳过校验',
      );
    } on TlsException {
      throw const ApiException(
        kind: ApiFailureKind.tls,
        message: '证书校验失败，未建立连接；请核实站点证书，客户端不会跳过校验',
      );
    } on SocketException catch (error) {
      final text = error.message.toLowerCase();
      final tlsLike =
          text.contains('certificate') ||
          text.contains('handshake') ||
          text.contains('tls');
      throw ApiException(
        kind: tlsLike ? ApiFailureKind.tls : ApiFailureKind.network,
        message: tlsLike
            ? '证书校验失败，未建立连接；请核实站点证书，客户端不会跳过校验'
            : '网络不可达，请检查站点地址与网络',
      );
    } on http.ClientException catch (error) {
      final text = error.message.toLowerCase();
      final tlsLike =
          text.contains('certificate') ||
          text.contains('handshake') ||
          text.contains('tls');
      throw ApiException(
        kind: tlsLike ? ApiFailureKind.tls : ApiFailureKind.network,
        message: tlsLike ? '证书校验失败，未建立连接；请核实站点证书，客户端不会跳过校验' : '请求失败，请稍后重试',
      );
    } catch (error) {
      throw ApiException(
        kind: ApiFailureKind.network,
        message: '请求失败：${error.toString()}',
      );
    }
  }

  @override
  Stream<String> sendStream(ApiRequest request, {CancelToken? cancelToken}) {
    late final StreamController<String> controller;
    StreamSubscription<String>? subscription;

    Future<void> pump() async {
      try {
        if (cancelToken?.isCancelled ?? false) {
          throw const ApiException(
            kind: ApiFailureKind.cancelled,
            message: '请求已取消',
          );
        }
        final baseRequest = http.Request(request.method, request.url)
          ..followRedirects =
              !request.requiresOrigin &&
              !request.headers.keys.any((k) => k.toLowerCase() == 'cookie')
          ..headers.addAll(request.wireHeaders);
        if (request.body != null) {
          baseRequest.body = request.body!;
        }
        final streamed = await _client
            .send(baseRequest)
            .timeout(request.timeout);
        if (cancelToken?.isCancelled ?? false) {
          throw const ApiException(
            kind: ApiFailureKind.cancelled,
            message: '请求已取消',
          );
        }
        if (streamed.statusCode < 200 || streamed.statusCode >= 300) {
          final body = await streamed.stream
              .transform(utf8.decoder)
              .fold<String>('', (a, b) => a + b);
          throw ApiException(
            kind: ApiFailureKind.http,
            status: streamed.statusCode,
            message: body.length < 200 && body.isNotEmpty
                ? '请求失败（${streamed.statusCode}）：$body'
                : '请求失败（${streamed.statusCode}）',
          );
        }
        subscription = streamed.stream
            .transform(utf8.decoder)
            .listen(
              controller.add,
              onError: (Object error, StackTrace stackTrace) {
                if (!controller.isClosed) {
                  controller.addError(error, stackTrace);
                }
              },
              onDone: () => controller.close(),
              cancelOnError: true,
            );
      } catch (error, stackTrace) {
        if (!controller.isClosed) {
          controller.addError(error, stackTrace);
          await controller.close();
        }
      }
    }

    controller = StreamController<String>(
      onListen: pump,
      onPause: () => subscription?.pause(),
      onResume: () => subscription?.resume(),
      onCancel: () => subscription?.cancel(),
    );
    return controller.stream;
  }
}

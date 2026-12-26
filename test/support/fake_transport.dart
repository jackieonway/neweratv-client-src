import 'package:neweratv/core/network/api_failure.dart';
import 'package:neweratv/core/network/api_transport.dart';

class FakeTransport implements ApiTransport {
  @override
  Stream<String> sendStream(ApiRequest request, {CancelToken? cancelToken}) =>
      throw UnsupportedError('no stream in test');

  FakeTransport({required this.handler});

  final Future<ApiResponse> Function(ApiRequest request, CancelToken? token)
  handler;
  final List<ApiRequest> requests = <ApiRequest>[];

  List<String> get paths =>
      requests.map((request) => request.url.path).toList();

  @override
  Future<ApiResponse> send(
    ApiRequest request, {
    CancelToken? cancelToken,
  }) async {
    requests.add(request);
    if (cancelToken?.isCancelled ?? false) {
      throw const ApiException(
        kind: ApiFailureKind.cancelled,
        message: '请求已取消',
      );
    }
    return handler(request, cancelToken);
  }
}

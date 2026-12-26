import '../../../core/network/api_failure.dart';
import '../../../core/network/api_transport.dart';

class SubscriptionFetchException implements Exception {
  const SubscriptionFetchException(this.message);

  final String message;

  @override
  String toString() => 'SubscriptionFetchException: $message';
}

/// 订阅文本获取抽象。测试注入假实现，不需要真实网络。
abstract class SubscriptionFetcher {
  Future<String> fetch(String url);
}

class HttpSubscriptionFetcher implements SubscriptionFetcher {
  HttpSubscriptionFetcher(this._transport);

  final ApiTransport _transport;

  @override
  Future<String> fetch(String url) async {
    final trimmed = url.trim();
    final uri = Uri.tryParse(trimmed);
    if (uri == null ||
        (uri.scheme != 'http' && uri.scheme != 'https') ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty) {
      throw const SubscriptionFetchException('订阅地址需为不含凭据的 http(s) 地址');
    }

    try {
      final response = await _transport.send(
        ApiRequest(
          method: 'GET',
          url: uri,
          headers: const <String, String>{
            'Accept': 'text/plain, application/json',
          },
          timeout: const Duration(seconds: 15),
        ),
      );
      if (response.statusCode != 200) {
        throw SubscriptionFetchException('订阅请求失败：HTTP ${response.statusCode}');
      }
      if (response.body.trim().isEmpty) {
        throw const SubscriptionFetchException('订阅内容为空');
      }
      return response.body;
    } on ApiException catch (error) {
      throw SubscriptionFetchException(error.message);
    }
  }
}

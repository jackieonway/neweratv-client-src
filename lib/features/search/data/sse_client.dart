import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import 'search_models.dart';

/// 可替换的搜索事件源：测试注入夹具，生产走流式 SSE。
abstract class SearchEventSource {
  Stream<SearchEvent> events(Uri url, Map<String, String> headers);
}

/// 生产实现：`package:http` 流式响应逐块解析 SSE。
/// 不缓冲整个响应，source_result 到达即可渲染。
class SseSearchEventSource implements SearchEventSource {
  SseSearchEventSource({http.Client? client})
    : _client = client ?? http.Client();

  final http.Client _client;

  @override
  Stream<SearchEvent> events(Uri url, Map<String, String> headers) async* {
    final request = http.Request('GET', url)
      ..headers.addAll(headers)
      ..headers['Accept'] = 'text/event-stream';
    final response = await _client.send(request);
    if (response.statusCode != 200) {
      throw SearchHttpException(response.statusCode);
    }
    var buffer = '';
    await for (final chunk in response.stream.transform(const Utf8Decoder())) {
      buffer += chunk;
      while (true) {
        final separator = buffer.indexOf('\n\n');
        if (separator < 0) break;
        final block = buffer.substring(0, separator);
        buffer = buffer.substring(separator + 2);
        yield* Stream<SearchEvent>.fromIterable(parseSseBlock(block));
      }
    }
    if (buffer.trim().isNotEmpty) {
      yield* Stream<SearchEvent>.fromIterable(parseSseBlock(buffer));
    }
  }
}

class SearchHttpException implements Exception {
  SearchHttpException(this.status);

  final int status;

  @override
  String toString() => 'SearchHttpException($status)';
}

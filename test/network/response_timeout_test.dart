import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:neweratv/core/network/api_failure.dart';
import 'package:neweratv/core/network/api_transport.dart';

void main() {
  test('响应头后分片停在半包会超时并取消订阅', () async {
    final body = StreamController<List<int>>()..add([1, 2]);
    addTearDown(body.close);
    final client = MockClient.streaming(
      (_, _) async => http.StreamedResponse(body.stream, 200),
    );
    addTearDown(client.close);
    final request = ApiRequest(
      method: 'GET',
      url: Uri.parse('https://fixture.invalid/part.ts'),
      timeout: const Duration(milliseconds: 80),
    );
    await expectLater(
      HttpApiTransport(client: client).send(request),
      throwsA(
        isA<ApiException>().having(
          (e) => e.kind,
          'kind',
          ApiFailureKind.network,
        ),
      ),
    );
    expect(body.hasListener, isFalse);
  });
}

import 'package:flutter_test/flutter_test.dart';
import 'package:neweratv/core/network/api_transport.dart';
import 'package:neweratv/features/discovery/data/discovery_api.dart';

import '../support/fake_transport.dart' show FakeTransport;
import '../support/session_fixtures.dart';

void main() {
  test('发现请求携带本站会话并解析嵌套推荐字段', () async {
    final transport = FakeTransport(
      handler: (request, _) async => const ApiResponse(
        statusCode: 200,
        headers: {},
        body: '{"list":[{"id":42,"title":"示例影片","pic":{"normal":"https://img1.doubanio.com/a.jpg"},"rating":{"value":8.4},"card_subtitle":"2024 / 科幻"}]}',
      ),
    );
    final api = DiscoveryApi(
      transport,
      Uri.parse('https://site.example'),
      cookie: testSessionCookie,
    );
    final result = (await api.recommends('movie')).single;
    expect(transport.requests.single.url.origin, 'https://site.example');
    expect(transport.requests.single.headers['Cookie'], testSessionCookie);
    expect(result.id, '42');
    expect(result.poster, 'https://img1.doubanio.com/a.jpg');
    expect(result.rate, '8.4');
    expect(result.year, '2024');
  });

  test('只给同源图片代理发送会话，拒绝将其转发到其他源', () async {
    final transport = FakeTransport(
      handler: (request, _) async => const ApiResponse(
        statusCode: 200,
        headers: {},
        body: '',
        bodyBytes: [1, 2, 3],
      ),
    );
    final api = DiscoveryApi(
      transport,
      Uri.parse('https://site.example'),
      cookie: testSessionCookie,
    );
    const poster = 'https://img1.doubanio.com/a.jpg?x=1&y=2';
    final proxy = api.imageUri(poster, 'server')!;
    expect(proxy.origin, 'https://site.example');
    expect(proxy.path, '/api/image-proxy');
    expect(proxy.queryParameters['url'], poster);
    expect(await api.fetchPoster(proxy), [1, 2, 3]);
    expect(transport.requests.single.headers['Cookie'], testSessionCookie);
    final external = proxy.replace(host: 'other.example');
    await expectLater(api.fetchPoster(external), throwsStateError);
    await expectLater(api.fetchPoster(Uri.parse(poster)), throwsStateError);
    expect(transport.requests, hasLength(1));
  });
}

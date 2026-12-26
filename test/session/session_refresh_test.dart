import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:neweratv/core/network/api_failure.dart';
import 'package:neweratv/core/network/api_transport.dart';
import 'package:neweratv/core/network/session_cookies.dart';
import 'package:neweratv/core/network/session_refresh_transport.dart';
import 'package:neweratv/features/session/data/auth_api.dart';

import '../support/fake_transport.dart';

FakeTransport _scriptedTransport(List<ApiResponse> responses) => FakeTransport(
  handler: (request, _) async {
    if (responses.isEmpty) fail('意外请求 ${request.url.path}');
    return responses.removeAt(0);
  },
);

ApiResponse _response(
  int status, {
  Map<String, String> headers = const <String, String>{},
  String body = '',
}) => ApiResponse(statusCode: status, headers: headers, body: body);

void main() {
  test('实际 HTTP 请求携带带端口的同源 Origin；跨域重定向不跟随', () async {
    final transport = HttpApiTransport(
      client: MockClient((req) async {
        expect(req.headers['origin'], 'https://qa.example:8443');
        expect(req.followRedirects, isFalse);
        return http.Response(
          '{"ok":true}',
          200,
          headers: {
            'set-cookie': 'ntv_session=acc; Path=/, ntv_refresh=ref; Path=/',
          },
        );
      }),
    );
    final result = await AuthApi(transport)
        .login(Uri.parse('https://qa.example:8443'), 'qa', 'test-only');
    expect(result.cookie, 'ntv_session=acc; ntv_refresh=ref');
  });
  test('无有效凭据或非当前站点的响应不触发刷新', () async {
    final inner = _scriptedTransport(
      List.generate(
        3,
        (_) => _response(401, body: '{"code":"ACCESS_EXPIRED"}'),
      ),
    );
    final transport = SessionRefreshTransport(
      inner: inner,
      isCurrent: (url, _) => url.host == 'a.example',
      refresher: () async => fail('不得刷新'),
    );
    for (final (host, cookie) in [
      ('a', 'auth=old'),
      ('a', ''),
      ('b', 'ntv_session=foreign; ntv_refresh=foreign'),
    ]) {
      final response = await transport.send(
        ApiRequest(
          method: 'GET',
          url: Uri.parse('https://$host.example/api/playrecords'),
          headers: {'Cookie': cookie},
        ),
      );
      expect(response.statusCode, 401);
    }
  });
  group('ApiResponse 多 Set-Cookie 解析', () {
    test('双 Cookie 同名头合并（Expires 含逗号）仍可按名解析', () {
      // package:http / dart:io 会把多个同名头以逗号拼接。
      const merged =
          'ntv_session=tok1; Path=/; Expires=Wed, 30 Dec 2026 01:00:00 GMT; '
          'HttpOnly, ntv_refresh=tok2; Path=/; Expires=Thu, 29 Jan 2027 01:00:00 GMT; HttpOnly';
      final response = _response(
        200,
        headers: <String, String>{'set-cookie': merged},
      );
      expect(response.setCookieNamed('ntv_session'), 'tok1');
      expect(response.setCookieNamed('ntv_refresh'), 'tok2');
      expect(response.setCookieNamed('auth'), isNull);
    });

    test('响应中清除旧凭据时只保存当前会话', () {
      final response = _response(
        200,
        headers: {
          'set-cookie': 'auth=; Max-Age=0; Path=/, ntv_session=a; Path=/, ntv_refresh=b; Path=/',
        },
      );
      expect(
        SessionCookies.fromResponse(response)?.header,
        'ntv_session=a; ntv_refresh=b',
      );
    });
  });

  group('AuthApi 双凭据', () {
    test('解析 ntv_session + ntv_refresh 并拼 Cookie 头', () async {
      final transport = _scriptedTransport(<ApiResponse>[
        _response(
          200,
          headers: <String, String>{
            'set-cookie':
                'ntv_session=acc; Path=/; Expires=Wed, 30 Dec 2026 01:00:00 GMT; HttpOnly, '
                'ntv_refresh=ref; Path=/; Expires=Thu, 29 Jan 2027 01:00:00 GMT; HttpOnly',
          },
          body: '{"ok":true}',
        ),
      ]);
      final api = AuthApi(transport);
      final result = await api.login(
        Uri.parse('https://site.example'),
        'alice',
        'secret123',
      );
      expect(result.cookie, 'ntv_session=acc; ntv_refresh=ref');
      expect(result.username, 'alice');
    });

    for (final incomplete in [
      '',
      'auth=legacy; Path=/',
      'ntv_session=only; Path=/',
      'ntv_refresh=only; Path=/',
      'ntv_session=; Path=/, ntv_refresh=ref; Path=/',
    ]) {
      test('登录、注册和刷新均拒绝不完整的凭据 [$incomplete]', () async {
        final api = AuthApi(
          _scriptedTransport(
            List.generate(
              3,
              (_) => _response(
                200,
                headers: {'set-cookie': incomplete},
                body: '{"ok":true}',
              ),
            ),
          ),
        );
        final base = Uri.parse('https://site.example');
        final rejected = throwsA(
          isA<ApiException>().having(
            (e) => e.kind,
            'kind',
            ApiFailureKind.parse,
          ),
        );
        await expectLater(api.login(base, 'alice', 'secret123'), rejected);
        await expectLater(api.register(base, 'alice', 'secret123'), rejected);
        expect(await api.refreshSession(base, 'ref'), isNull);
      });
    }

    test('refreshSession 成功返回新 Cookie 头', () async {
      final transport = _scriptedTransport(<ApiResponse>[
        _response(
          200,
          headers: <String, String>{
            'set-cookie': 'ntv_session=acc2; Path=/, ntv_refresh=ref2; Path=/',
          },
          body: '{"ok":true}',
        ),
      ]);
      final api = AuthApi(transport);
      final header = await api.refreshSession(
        Uri.parse('https://site.example'),
        'ref-old',
      );
      expect(header, 'ntv_session=acc2; ntv_refresh=ref2');
      expect(
        transport.requests.single.headers['Cookie'],
        'ntv_refresh=ref-old',
      );
    });

    test('刷新接口不可达时不建立会话', () async {
      final transport = _scriptedTransport(<ApiResponse>[
        _response(404, body: '{"error":"Not Found"}'),
      ]);
      final api = AuthApi(transport);
      expect(
        await api.refreshSession(Uri.parse('https://site.example'), 'ref'),
        isNull,
      );
    });

    test('refreshSession 凭据失效 401 返回 null', () async {
      final transport = _scriptedTransport(<ApiResponse>[
        _response(401, body: '{"error":"登录状态已失效"}'),
      ]);
      final api = AuthApi(transport);
      expect(
        await api.refreshSession(Uri.parse('https://site.example'), 'ref'),
        isNull,
      );
    });
  });

  group('SessionRefreshTransport', () {
    test('401 + ACCESS_EXPIRED：刷新成功并用新 Cookie 头重试原请求', () async {
      final inner = _scriptedTransport(<ApiResponse>[
        _response(401, body: '{"error":"访问凭据已过期","code":"ACCESS_EXPIRED"}'),
        _response(200, body: '{"ok":true}'),
      ]);
      final transport = SessionRefreshTransport(
        inner: inner,
        refresher: () async => 'ntv_session=new; ntv_refresh=new2',
      );
      final response = await transport.send(
        ApiRequest(
          method: 'GET',
          url: Uri.parse('https://site.example/api/playrecords'),
          headers: <String, String>{
            'Cookie': 'ntv_session=old; ntv_refresh=old2',
          },
        ),
      );
      expect(response.statusCode, 200);
      expect(inner.requests, hasLength(2));
      expect(
        inner.requests[1].headers['Cookie'],
        'ntv_session=new; ntv_refresh=new2',
      );
    });

    test('普通 401（无错误码）原样返回不刷新', () async {
      final inner = _scriptedTransport(<ApiResponse>[
        _response(401, body: '{"error":"用户名或密码错误"}'),
      ]);
      final transport = SessionRefreshTransport(
        inner: inner,
        refresher: () async => fail('普通 401 不得刷新'),
      );
      final response = await transport.send(
        ApiRequest(
          method: 'GET',
          headers: const {'Cookie': 'ntv_session=a; ntv_refresh=b'},
          url: Uri.parse('https://site.example/api/admin/config'),
        ),
      );
      expect(response.statusCode, 401);
      expect(inner.requests, hasLength(1));
    });

    test('刷新失败返回原 401', () async {
      final inner = _scriptedTransport(<ApiResponse>[
        _response(401, body: '{"error":"访问凭据已过期","code":"ACCESS_EXPIRED"}'),
      ]);
      var refreshCalls = 0;
      final transport = SessionRefreshTransport(
        inner: inner,
        refresher: () async {
          refreshCalls++;
          return null;
        },
      );
      final response = await transport.send(
        ApiRequest(
          method: 'GET',
          headers: const {'Cookie': 'ntv_session=a; ntv_refresh=b'},
          url: Uri.parse('https://site.example/api/playrecords'),
        ),
      );
      expect(refreshCalls, 1);
      expect(response.statusCode, 401);
      expect(inner.requests, hasLength(1));
    });

    test('未配置刷新回调时保留 401', () async {
      final inner = _scriptedTransport(<ApiResponse>[
        _response(401, body: '{"error":"访问凭据已过期","code":"ACCESS_EXPIRED"}'),
      ]);
      final transport = SessionRefreshTransport(inner: inner);
      final response = await transport.send(
        ApiRequest(
          method: 'GET',
          headers: const {'Cookie': 'ntv_session=a; ntv_refresh=b'},
          url: Uri.parse('https://site.example/api/playrecords'),
        ),
      );
      expect(response.statusCode, 401);
      expect(inner.requests, hasLength(1));
    });

    test('并发多个 401 只触发一次刷新（单飞）', () async {
      final inner = _scriptedTransport(<ApiResponse>[
        _response(401, body: '{"error":"访问凭据已过期","code":"ACCESS_EXPIRED"}'),
        _response(401, body: '{"error":"访问凭据已过期","code":"ACCESS_EXPIRED"}'),
        _response(200, body: '{"a":true}'),
        _response(200, body: '{"b":true}'),
      ]);
      var refreshCalls = 0;
      final transport = SessionRefreshTransport(
        inner: inner,
        refresher: () async {
          refreshCalls++;
          // 模拟刷新耗时，让两个请求的 401 都到达后再返回。
          await Future<void>.delayed(const Duration(milliseconds: 10));
          return 'ntv_session=new; ntv_refresh=new2';
        },
      );
      final request = ApiRequest(
        method: 'GET',
        url: Uri.parse('https://site.example/api/playrecords'),
        headers: <String, String>{
          'Cookie': 'ntv_session=old; ntv_refresh=old2',
        },
      );
      final results = await Future.wait(<Future<ApiResponse>>[
        transport.send(request),
        transport.send(request),
      ]);
      expect(refreshCalls, 1);
      expect(results[0].statusCode, 200);
      expect(results[1].statusCode, 200);
      expect(inner.requests, hasLength(4)); // 2 次 401 + 2 次重试
    });
  });

  test('解析会话时按名称取值并拒绝重复字段', () {
    final pair = SessionCookies.parse('ntv_refresh=b; ntv_session=a=');
    expect(pair?.header, 'ntv_session=a=; ntv_refresh=b');
    for (final invalid in [
      null,
      '',
      'ntv_session=a; ntv_session=b',
      'ntv_session=a; ntv_refresh=',
      'ntv_session=a,auth=old; ntv_refresh=b',
      'ntv_session=a; ntv_refresh=b c',
    ]) {
      expect(SessionCookies.parse(invalid), isNull);
    }
  });
}

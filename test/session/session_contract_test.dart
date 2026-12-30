import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:neweratv/core/network/api_failure.dart';
import 'package:neweratv/core/network/api_transport.dart';
import 'package:neweratv/core/network/site_url.dart';
import 'package:neweratv/features/session/data/auth_api.dart';
import 'package:neweratv/features/session/data/session_store.dart';
import 'package:neweratv/features/session/domain/register_username.dart';
import 'package:neweratv/features/session/domain/session_controller.dart';
import 'package:neweratv/features/session/models/session_snapshot.dart';

import '../support/fake_transport.dart';

const String _siteA = 'https://site-a.example';
const String _siteB = 'https://site-b.example';

String _configBody({
  bool enableRegister = true,
  String announcement = '夜间场次',
}) =>
    '{"SiteName":"NewEraTVClient-QA","StorageType":"postgresql","Version":"1.2.3",'
    '"PublicConfig":{"SiteName":"NewEraTVClient-QA","Announcement":"$announcement",'
    '"DoubanProxyType":"none","DoubanProxy":"","DoubanImageProxyType":"none",'
    '"DoubanImageProxy":"","DisableYellowFilter":false,"FluidSearch":true,'
    '"EnableWebLive":true,"EnableRegister":$enableRegister,"CustomCategories":[]}}';

ApiResponse _json(
  int status,
  String body, {
  Map<String, String> headers = const <String, String>{},
}) => ApiResponse(
  statusCode: status,
  headers: <String, String>{'content-type': 'application/json', ...headers},
  body: body,
);

Future<ApiResponse> _normalHandler(
  ApiRequest request,
  CancelToken? token,
) async {
  final path = request.url.path;
  switch (path) {
    case '/api/server-config':
      return _json(200, _configBody());
    case '/api/playrecords':
      if (request.headers.containsKey('Cookie')) return _json(200, '{}');
      return _json(401, 'Unauthorized');
    case '/api/login':
      return _json(
        200,
        '{"ok":true}',
        headers: <String, String>{
          'set-cookie': 'ntv_session=TOKEN-A; Path=/; HttpOnly, ntv_refresh=refresh-TOKEN-A; Path=/; HttpOnly; SameSite=Lax',
        },
      );
    case '/api/register':
      return _json(
        200,
        '{"ok":true}',
        headers: <String, String>{
          'set-cookie': 'ntv_session=TOKEN-NEW; Path=/; HttpOnly, ntv_refresh=refresh-TOKEN-NEW; Path=/; HttpOnly; SameSite=Lax',
        },
      );
    case '/api/admin/config':
      return _json(
        200,
        '{"Actor":"qa","Version":"1.2.3","Role":"user","Config":{}}',
      );
    case '/api/logout':
    case '/api/change-password':
      return _json(200, '{"ok":true}');
    default:
      return _json(404, '{"error":"not found"}');
  }
}

SessionController _controller(FakeTransport transport, {SessionStore? store}) =>
    SessionController(
      authApi: AuthApi(transport),
      store: store ?? InMemorySessionStore(),
    );

void main() {
  test('冷启动只恢复明确保存的站点及其双凭据', () async {
    final store = InMemorySessionStore();
    final transport = FakeTransport(handler: _normalHandler);
    final first = _controller(transport, store: store);
    await first.connect('https://tv.example');
    expect(await first.login('qa', 'password'), isTrue);

    first.dispose();
    transport.requests.clear();
    final restarted = _controller(transport, store: store);
    addTearDown(restarted.dispose);
    await restarted.restoreLastSite();

    expect(restarted.status, SessionStatus.authenticated);
    expect(restarted.base.toString(), 'https://tv.example');
    expect(await store.loadLastSite(), 'https://tv.example');
    expect(transport.paths, [
      '/api/server-config',
      '/api/playrecords',
      '/api/playrecords',
    ]);
  });

  test('会话失效后保留站点，再次冷启动仍可直接登录', () async {
    final store = InMemorySessionStore();
    final first = _controller(
      FakeTransport(handler: _normalHandler),
      store: store,
    );
    await first.connect('https://tv.example');
    expect(await first.login('qa', 'password'), isTrue);
    first.dispose();
    final transport = FakeTransport(
      handler: (request, token) async {
        if (request.url.path == '/api/playrecords') {
          return _json(401, 'Unauthorized');
        }
        return _normalHandler(request, token);
      },
    );

    for (var restart = 0; restart < 2; restart++) {
      final controller = _controller(transport, store: store);
      await controller.restoreLastSite();
      expect(controller.status, SessionStatus.needLogin);
      expect(controller.connectionTarget.toString(), 'https://tv.example');
      expect(controller.snapshot, isNull);
      expect(await store.loadAll(), isEmpty);
      if (restart == 1) {
        expect(await controller.login('qa', 'password'), isTrue);
        expect(controller.status, SessionStatus.authenticated);
        expect(
          controller.snapshot?.cookie,
          'ntv_session=TOKEN-A; ntv_refresh=refresh-TOKEN-A',
        );
      }
      controller.dispose();
    }
    expect(transport.paths, isNot(contains('/api/auth/refresh')));
    expect(transport.paths.where((path) => path == '/api/login'), hasLength(1));
  });

  test('没有保存站点地址时不扫描历史快照或自动联网', () async {
    final store = InMemorySessionStore();
    await store.save(
      const SessionSnapshot(
        siteId: _siteA,
        baseUrl: _siteA,
        loggedIn: true,
        cookie: 'ntv_session=previous; ntv_refresh=token',
      ),
    );
    final transport = FakeTransport(handler: _normalHandler);
    final controller = _controller(transport, store: store);
    addTearDown(controller.dispose);
    await controller.restoreLastSite();
    expect(transport.requests, isEmpty);
    expect(controller.status, SessionStatus.idle);
  });

  test('过期协议和残缺凭据在本地清除，保留站点且不向服务器发送', () async {
    for (final cookie in [
      'auth=old',
      'ntv_session=only',
      'ntv_refresh=only',
      'auth=old; ntv_session=a; ntv_refresh=b',
    ]) {
      final store = InMemorySessionStore();
      await store.saveLastSite(_siteA);
      await store.save(
        SessionSnapshot(
          siteId: _siteA,
          baseUrl: _siteA,
          loggedIn: true,
          cookie: cookie,
        ),
      );
      final transport = FakeTransport(handler: _normalHandler);
      final controller = _controller(transport, store: store);
      addTearDown(controller.dispose);
      await controller.restoreLastSite();
      expect(controller.status, SessionStatus.needLogin);
      expect(controller.snapshot, isNull);
      expect(await store.load(_siteA), isNull);
      expect(await store.loadLastSite(), _siteA);
      expect(transport.paths, ['/api/server-config', '/api/playrecords']);
      expect(
        transport.requests.every((r) => !r.headers.containsKey('Cookie')),
        isTrue,
      );
    }
  });

  test('注册上报客户端平台，媒体请求不附加平台标识', () {
    ApiRequest request(String path) =>
        ApiRequest(method: 'POST', url: Uri.parse('https://qa.example$path'));
    expect(
      request('/api/register').wireHeaders['User-Agent'],
      'NewEraTV/1 (${Platform.operatingSystem})',
    );
    expect(request('/media').wireHeaders, isNot(contains('User-Agent')));
  });

  test('登录和刷新携带同源 Origin，轮换后的凭据按站点保存', () async {
    final store = InMemorySessionStore();
    final transport = FakeTransport(
      handler: (request, token) async {
        switch (request.url.path) {
          case '/api/login':
            expect(request.wireHeaders['Origin'], request.url.origin);
            expect(
              request.wireHeaders['User-Agent'],
              'NewEraTV/1 (${Platform.operatingSystem})',
            );
            return _normalHandler(request, token);
          case '/api/admin/config':
            return _json(401, 'Unauthorized');
          case '/api/auth/refresh':
            expect(request.wireHeaders['Origin'], request.url.origin);
            expect(
              request.wireHeaders['User-Agent'],
              'NewEraTV/1 (${Platform.operatingSystem})',
            );
            expect(request.headers['Cookie'], 'ntv_refresh=refresh-TOKEN-A');
            return _json(
              200,
              '{}',
              headers: {
                'set-cookie':
                    'ntv_session=rotated; Path=/, ntv_refresh=next2; Path=/',
              },
            );
        }
        return _normalHandler(request, token);
      },
    );
    final controller = _controller(transport, store: store);
    addTearDown(controller.dispose);
    await controller.connect(_siteA);
    expect(await controller.login('viewer', 'test-only'), isTrue);
    const expected = 'ntv_session=rotated; ntv_refresh=next2';
    expect(await controller.refreshSessionCookie(), expected);
    expect((await store.load(_siteA))?.cookie, expected);
    expect(transport.paths.where((p) => p == '/api/login'), hasLength(1));
  });

  test('端点拼接保留查询参数，不把 ? 编码进路径', () {
    final uri = SiteUrl.endpoint(
      Uri.parse('https://qa.example'),
      '/api/favorites?key=source-a%2Bv1',
    );
    expect(uri.path, '/api/favorites');
    expect(uri.queryParameters['key'], 'source-a+v1');
  });

  group('鉴权契约', () {
    test('先读公开配置再发送凭据', () async {
      final transport = FakeTransport(handler: _normalHandler);
      final controller = _controller(transport);

      await controller.connect(_siteA);
      await controller.login('13800138000', 'secret');

      expect(transport.paths.take(2), <String>[
        '/api/server-config',
        '/api/playrecords',
      ], reason: '配置读取必须早于凭据请求');
      expect(transport.paths, contains('/api/login'));
      final configIndex = transport.paths.indexOf('/api/server-config');
      final loginIndex = transport.paths.indexOf('/api/login');
      expect(configIndex, lessThan(loginIndex));
      final loginBody = transport.requests[loginIndex].body ?? '';
      expect(loginBody, contains('password'));
    });

    test('合法配置可登录并注销，Cookie 按站点发送', () async {
      final transport = FakeTransport(
        handler: (request, token) async {
          if (request.url.path == '/api/admin/config') {
            return _json(
              200,
              '{"Actor":"qa","Version":"1.2.3","Role":"owner","Config":{}}',
            );
          }
          return _normalHandler(request, token);
        },
      );
      final controller = _controller(transport);

      expect(await controller.connect(_siteA), isTrue);
      expect(controller.status, SessionStatus.needLogin);
      expect(await controller.login('qa-user', 'secret'), isTrue);
      expect(controller.status, SessionStatus.authenticated);
      expect(controller.snapshot?.username, 'qa-user');
      expect(controller.snapshot?.capabilities.role, UserRole.owner);

      await controller.logout();
      expect(controller.status, SessionStatus.needLogin);
      expect(controller.snapshot?.loggedIn, isFalse);
      final logout = transport.requests.lastWhere(
        (request) => request.url.path == '/api/logout',
      );
      expect(
        logout.headers['Cookie'],
        'ntv_session=TOKEN-A; ntv_refresh=refresh-TOKEN-A',
      );
    });

    test('禁注册时不发起注册请求', () async {
      final transport = FakeTransport(
        handler: (request, token) async {
          if (request.url.path == '/api/server-config') {
            return _json(200, _configBody(enableRegister: false));
          }
          return _normalHandler(request, token);
        },
      );
      final controller = _controller(transport);

      await controller.connect(_siteA);
      final ok = await controller.register('13800138000', 'secret');

      expect(ok, isFalse);
      expect(controller.message, '当前站点未开放注册');
      expect(transport.paths, isNot(contains('/api/register')));
    });

    test('注册用户名在客户端按手机号/QQ邮箱规则拦截', () async {
      final transport = FakeTransport(handler: _normalHandler);
      final controller = _controller(transport);
      await controller.connect(_siteA);

      expect(RegisterUsername.isValid('13800138000'), isTrue);
      expect(RegisterUsername.isValid('123456@qq.com'), isTrue);
      expect(RegisterUsername.isValid('1234@qq.com'), isFalse);
      expect(RegisterUsername.isValid('abc@example.com'), isFalse);

      expect(await controller.register('abc@example.com', 'secret'), isFalse);
      expect(controller.message, RegisterUsername.hint);
      expect(transport.paths, isNot(contains('/api/register')));

      expect(await controller.register('13800138000', 'secret'), isTrue);
      expect(controller.status, SessionStatus.authenticated);
    });

    test('安全警告阻止进入业务页和登录', () async {
      final transport = FakeTransport(
        handler: (request, token) async {
          if (request.url.path == '/api/playrecords') {
            return _json(
              307,
              '',
              headers: <String, String>{'location': '/warning'},
            );
          }
          return _normalHandler(request, token);
        },
      );
      final controller = _controller(transport);

      await controller.connect(_siteA);
      expect(controller.status, SessionStatus.securityWarning);
      expect(controller.message, contains('NEWERATV_PASSWORD'));

      expect(await controller.login('qa-user', 'secret'), isFalse);
      expect(transport.paths, isNot(contains('/api/login')));
    });

    test('证书错误阻断连接且绝不发送凭据', () async {
      final transport = FakeTransport(
        handler: (request, token) async {
          if (request.url.path == '/api/server-config') {
            throw const ApiException(
              kind: ApiFailureKind.tls,
              message: '证书校验失败，未建立连接；请核实站点证书，客户端不会跳过校验',
            );
          }
          return _normalHandler(request, token);
        },
      );
      final controller = _controller(transport);

      await controller.connect(_siteA);
      expect(controller.status, SessionStatus.blocked);
      expect(transport.paths, <String>['/api/server-config']);

      expect(await controller.login('qa-user', 'secret'), isFalse);
      expect(transport.paths, isNot(contains('/api/login')));
    });

    test('401 清理私有视图并回到登录态', () async {
      final transport = FakeTransport(handler: _normalHandler);
      final controller = _controller(transport);
      await controller.connect(_siteA);
      await controller.login('qa-user', 'secret');
      final before = controller.privateViewGeneration;

      // 受保护业务接口统一走此入口：401 表示会话失效，而非密码输入错误。
      await controller.handleUnauthorized();

      expect(controller.status, SessionStatus.needLogin);
      expect(controller.snapshot?.username, isNull);
      expect(controller.snapshot?.cookie, isNull);
      expect(controller.privateViewGeneration, greaterThan(before));
    });

    test('旧密码错误只提示、不清空会话', () async {
      final transport = FakeTransport(
        handler: (request, token) async {
          if (request.url.path == '/api/change-password') {
            return _json(401, '{"error":"旧密码错误"}');
          }
          return _normalHandler(request, token);
        },
      );
      final controller = _controller(transport);
      await controller.connect(_siteA);
      await controller.login('qa-user', 'secret');

      expect(await controller.changePassword('wrong', 'new-secret'), isFalse);
      expect(controller.message, contains('旧密码错误'));
      expect(controller.status, SessionStatus.authenticated);
    });

    test('403 触发能力刷新且不清空登录态', () async {
      var forbiddenSent = false;
      final transport = FakeTransport(
        handler: (request, token) async {
          if (request.url.path == '/api/change-password' && !forbiddenSent) {
            forbiddenSent = true;
            return _json(403, '{"error":"无权限"}');
          }
          if (request.url.path == '/api/server-config') {
            return _json(200, _configBody(announcement: '能力已刷新'));
          }
          if (request.url.path == '/api/admin/config') {
            return _json(
              200,
              '{"Actor":"qa","Version":"1.2.3","Role":"admin","Config":{}}',
            );
          }
          return _normalHandler(request, token);
        },
      );
      final controller = _controller(transport);
      await controller.connect(_siteA);
      await controller.login('qa-user', 'secret');

      final ok = await controller.changePassword('old', 'new-secret');
      expect(ok, isFalse);
      expect(controller.status, SessionStatus.authenticated);
      expect(controller.config?.publicConfig.announcement, '能力已刷新');
      expect(controller.snapshot?.capabilities.role, UserRole.admin);
      expect(transport.paths.where((p) => p == '/api/server-config').length, 2);
    });

    test('切站后旧站点的迟到响应不生效', () async {
      final transport = FakeTransport(
        handler: (request, token) async {
          if (request.url.host == 'site-a.example' &&
              request.url.path == '/api/server-config') {
            await Future<void>.delayed(const Duration(milliseconds: 250));
            return _json(200, _configBody(announcement: '旧站点配置'));
          }
          if (request.url.path == '/api/server-config') {
            return _json(200, _configBody(announcement: '新站点配置'));
          }
          return _normalHandler(request, token);
        },
      );
      final controller = _controller(transport);

      final oldConnect = controller.connect(_siteA);
      await controller.connect(_siteB);
      await oldConnect;
      await Future<void>.delayed(const Duration(milliseconds: 100));

      expect(controller.base?.host, 'site-b.example');
      expect(controller.config?.publicConfig.announcement, '新站点配置');
      expect(controller.status, SessionStatus.needLogin);
    });

    test('按站点保存 Cookie，切站回读不串站', () async {
      final store = InMemorySessionStore();
      final transport = FakeTransport(
        handler: (request, token) async {
          if (request.url.path == '/api/login') {
            final tag = request.url.host == 'site-a.example' ? 'A' : 'B';
            return _json(
              200,
              '{"ok":true}',
              headers: <String, String>{
                'set-cookie':
                    'ntv_session=TOKEN-$tag; Path=/; HttpOnly, ntv_refresh=refresh-TOKEN-$tag; Path=/; HttpOnly',
              },
            );
          }
          return _normalHandler(request, token);
        },
      );
      final controller = _controller(transport, store: store);

      await controller.connect(_siteA);
      await controller.login('user-a', 'secret');
      await controller.connect(_siteB);
      await controller.login('user-b', 'secret');

      final all = await store.loadAll();
      expect(all.length, 2);
      expect(
        all['https://site-a.example']?.cookie,
        'ntv_session=TOKEN-A; ntv_refresh=refresh-TOKEN-A',
      );
      expect(
        all['https://site-b.example']?.cookie,
        'ntv_session=TOKEN-B; ntv_refresh=refresh-TOKEN-B',
      );

      await controller.switchSite(_siteA);
      expect(controller.snapshot?.username, 'user-a');
      expect(
        controller.snapshot?.cookie,
        'ntv_session=TOKEN-A; ntv_refresh=refresh-TOKEN-A',
      );
    });

    test('站长不提供改密入口且不发起改密请求', () async {
      final transport = FakeTransport(
        handler: (request, token) async {
          if (request.url.path == '/api/admin/config') {
            return _json(
              200,
              '{"Actor":"qa","Version":"1.2.3","Role":"owner","Config":{}}',
            );
          }
          return _normalHandler(request, token);
        },
      );
      final controller = _controller(transport);
      await controller.connect(_siteA);
      await controller.login('owner', 'secret');

      expect(controller.canChangePassword, isFalse);
      expect(await controller.changePassword('old', 'new-secret'), isFalse);
      expect(controller.message, contains('站长凭据'));
      expect(transport.paths, isNot(contains('/api/change-password')));
    });
  });
}

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:neweratv/app.dart';
import 'package:neweratv/core/app_name.dart';
import 'package:neweratv/core/network/api_transport.dart';
import 'package:neweratv/core/theme/theme_mode_controller.dart';
import 'package:neweratv/features/session/data/auth_api.dart';
import 'package:neweratv/features/session/data/session_store.dart';
import 'package:neweratv/features/session/domain/session_controller.dart';
import 'package:neweratv/features/shell/app_shell.dart';

class _SiteTransport implements ApiTransport {
  _SiteTransport({this.enableRegister = false});

  final bool enableRegister;

  final requests = <ApiRequest>[];
  Completer<ApiResponse>? logoutResponse;
  String cookieFor(Uri url) {
    final value = url.host == 'v2-other.fixture' ? 'other' : 'first';
    return 'ntv_session=$value; ntv_refresh=$value';
  }

  String setCookieFor(Uri url) => cookieFor(url)
      .split('; ')
      .map((part) {
        return '$part; Path=/';
      })
      .join(', ');

  ApiResponse _json(int status, String body, [String? setCookie]) =>
      ApiResponse(
        statusCode: status,
        headers: {'content-type': 'application/json', 'set-cookie': ?setCookie},
        body: body,
      );

  @override
  Future<ApiResponse> send(
    ApiRequest request, {
    CancelToken? cancelToken,
  }) async {
    requests.add(request);
    final pending = logoutResponse;
    if (request.url.path == '/api/logout' && pending != null) {
      return pending.future;
    }
    return switch (request.url.path) {
      '/api/server-config' => _json(
        200,
        '{"SiteName":"测试站","StorageType":"postgresql",'
        '"Version":"1.2.0",'
        '"PublicConfig":{"SiteName":"测试站","EnableWebLive":true,"EnableRegister":$enableRegister}}',
      ),
      '/api/playrecords' =>
        request.headers['Cookie'] == cookieFor(request.url)
            ? _json(200, '{}')
            : _json(401, '{}'),
      '/api/login' => _json(200, '{}', setCookieFor(request.url)),
      '/api/admin/config' => _json(401, '{}'),
      '/api/logout' => _json(200, '{}'),
      _ => _json(200, '{}'),
    };
  }

  @override
  Stream<String> sendStream(ApiRequest request, {CancelToken? cancelToken}) {
    requests.add(request);
    return const Stream.empty();
  }
}

class _FixedTheme implements ThemeModeStore {
  _FixedTheme(this.mode);
  final ThemeMode mode;
  @override
  Future<ThemeMode?> read() async => mode;
  @override
  Future<void> write(ThemeMode mode) async {}
}

void main() {
  for (final size in const [Size(390, 844), Size(844, 390), Size(1180, 820)]) {
    for (final mode in [ThemeMode.light, ThemeMode.dark]) {
      testWidgets('登录与注册入口：$size / $mode', (tester) async {
        final transport = _SiteTransport(enableRegister: true);
        final session = SessionController(
          authApi: AuthApi(transport),
          store: InMemorySessionStore(),
        );
        await tester.binding.setSurfaceSize(size);
        addTearDown(() => tester.binding.setSurfaceSize(null));
        addTearDown(session.dispose);
        await tester.pumpWidget(
          NewEraTVApp(
            sessionController: session,
            apiTransport: transport,
            themeModeStore: _FixedTheme(mode),
          ),
        );
        await tester.pumpAndSettle();
        await session.connect('https://v2-fixture.example');
        await tester.tap(find.bySemanticsLabel('我的导航项').first);
        await tester.pumpAndSettle();
        final login = find.byKey(const ValueKey('account-login-button'));
        await tester.ensureVisible(login);
        expect(tester.getSize(login).height, greaterThanOrEqualTo(44));
        final tab = find.text('注册');
        await tester.ensureVisible(tab);
        await tester.tap(tab);
        await tester.pumpAndSettle();
        final register = find.byKey(const ValueKey('account-register-button'));
        await tester.ensureVisible(register);
        expect(tester.getSize(register).height, greaterThanOrEqualTo(44));
        expect(find.text('手机号或 QQ 邮箱'), findsOneWidget);
        expect(
          transport.requests.where((r) => r.url.path == '/api/register'),
          isEmpty,
        );
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
      });
    }
  }

  testWidgets('访客和退出后无业务请求', (tester) async {
    final transport = _SiteTransport();
    final session = SessionController(
      authApi: AuthApi(transport),
      store: InMemorySessionStore(),
    );
    const host = 'https://v2-fixture.example';
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    addTearDown(session.dispose);
    await tester.pumpWidget(
      NewEraTVApp(sessionController: session, apiTransport: transport),
    );
    await tester.pumpAndSettle();
    String activeName() => AppName.of(tester.element(find.byType(AppShell)));
    expect(activeName(), 'NewEraTV');
    expect(transport.requests, isEmpty, reason: '未选站点的冷启动不得联网');

    Future<void> visitGuestDestinations() async {
      for (final label in ['片库', '搜索', '直播', '设置', '首页']) {
        await tester.tap(find.bySemanticsLabel('$label导航项').first);
        await tester.pumpAndSettle();
      }
    }

    await session.connect(host);
    await tester.pumpAndSettle();
    expect(session.status, SessionStatus.needLogin);
    expect(activeName(), '测试站');
    await visitGuestDestinations();
    expect(transport.requests.map((r) => r.url.path), [
      '/api/server-config',
      '/api/playrecords',
    ], reason: '登录前仅站点配置与匿名安全探测');
    expect(
      transport.requests.every((r) => !r.headers.containsKey('Cookie')),
      isTrue,
    );

    expect(await session.login('viewer', 'fixture-password'), isTrue);
    await tester.pumpAndSettle();
    expect(session.isAuthenticated, isTrue);
    expect(
      transport.requests.any(
        (r) =>
            r.url.path != '/api/login' &&
            r.url.path != '/api/playrecords' &&
            r.url.path != '/api/admin/config' &&
            r.headers['Cookie'] == transport.cookieFor(Uri.parse(host)),
      ),
      isTrue,
      reason: '登录后业务调用才可携带当前账号凭据',
    );
    final pending = transport.logoutResponse = Completer<ApiResponse>();
    final logout = session.logout();
    await tester.pumpAndSettle();
    expect(session.isAuthenticated, isFalse);
    transport.requests.clear();
    await visitGuestDestinations();
    expect(transport.requests, isEmpty, reason: '退出后重新访问业务入口不得触网');
    expect(pending.isCompleted, isFalse);
    const nextHost = 'https://v2-other.fixture';
    expect(await session.switchSite(nextHost), isTrue);
    expect(await session.login('next-viewer', 'fixture-password'), isTrue);
    pending.complete(transport._json(200, '{}'));
    await logout;
    await tester.pumpAndSettle();
    expect(session.base?.origin, nextHost);
    expect(session.isAuthenticated, isTrue, reason: '旧站注销回包不得清掉新站会话');
    expect(session.snapshot?.username, 'next-viewer');
    final authorized = transport.requests.where(
      (r) => r.headers.containsKey('Cookie'),
    );
    expect(authorized, isNotEmpty);
    expect(
      authorized.every(
        (r) =>
            r.url.origin == nextHost &&
            r.headers['Cookie'] == transport.cookieFor(Uri.parse(nextHost)),
      ),
      isTrue,
    );
    expect(activeName(), '测试站');
    await tester.pumpWidget(const SizedBox());
  });
}

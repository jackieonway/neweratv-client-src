import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:neweratv/core/app_name.dart';
import 'package:neweratv/features/profile/data/personal_repository.dart';
import 'package:neweratv/features/profile/domain/personal_controller.dart';
import 'package:neweratv/features/session/data/auth_api.dart';
import 'package:neweratv/features/session/data/session_store.dart';
import 'package:neweratv/features/session/domain/session_controller.dart';
import 'package:neweratv/features/session/ui/account_page.dart';

import '../support/account_transport.dart';

SessionController _controller(AccountTransport transport) => SessionController(
  authApi: AuthApi(transport),
  store: InMemorySessionStore(),
);

void main() {
  test('名称只来自当前可用的配置', () async {
    final controller = _controller(
      AccountTransport(registerEnabled: false, role: 'user'),
    );
    expect(AppName.resolve('  '), 'NewEraTV');
    await controller.connect('https://qa.example');
    expect(controller.activeSiteName, 'QA站');
    await controller.connect('');
    expect(AppName.resolve(controller.activeSiteName), 'NewEraTV');
  });

  for (final status in [401, 403]) {
    testWidgets('登录 $status 显示原因，不把网关页面当提示', (tester) async {
      final controller = _controller(
        AccountTransport(
          registerEnabled: false,
          role: 'user',
          loginStatus: status,
        ),
      );
      await controller.connect('https://qa.example');
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: AccountPage(controller: controller)),
        ),
      );
      await controller.login('qa-user', 'test-only');
      await tester.pumpAndSettle();
      expect(
        find.textContaining(status == 403 ? '登录失败：站点拒绝登录' : '登录失败：用户名或密码错误'),
        findsOneWidget,
      );
      expect(find.textContaining('<html>'), findsNothing);
    });
  }

  testWidgets('关闭注册时不显示注册入口', (tester) async {
    final controller = _controller(
      AccountTransport(registerEnabled: false, role: 'user'),
    );
    await controller.connect('https://qa.example');
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: AccountPage(controller: controller)),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.textContaining('已有账号可直接登录'), findsOneWidget);
    expect(
      find.byKey(const ValueKey<String>('account-register-button')),
      findsNothing,
    );
    expect(
      find.byKey(const ValueKey<String>('account-login-button')),
      findsOneWidget,
    );
  });

  testWidgets('开放注册时可切换登录/注册', (tester) async {
    final controller = _controller(
      AccountTransport(registerEnabled: true, role: 'user'),
    );
    await controller.connect('https://qa.example');
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: AccountPage(controller: controller)),
      ),
    );
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey<String>('account-login-button')),
      findsOneWidget,
    );
    await tester.tap(find.text('注册'));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey<String>('account-register-button')),
      findsOneWidget,
    );
  });

  for (final role in ['user', 'owner']) {
    testWidgets('管理入口只在我的主页按权限显示，账号与站点不再重复显示 $role', (tester) async {
      final session = _controller(
        AccountTransport(registerEnabled: false, role: role),
      );
      addTearDown(session.dispose);
      await session.connect('https://qa.example');
      await session.login('qa', 'secret');
      final personal = PersonalController(
        repository: InMemoryPersonalRepository(),
        spaceKey: 'site:qa',
        accountId: 'qa',
      );
      addTearDown(personal.dispose);
      final opened = <String>[];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: AccountPage(
              controller: session,
              personalController: personal,
              openAdmin: (_) => opened.add('站点管理'),
              openDevices: (_) => opened.add('设备管理'),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      Future<void> tap(Finder target) async {
        await tester.ensureVisible(target);
        await tester.pumpAndSettle();
        await tester.tap(target);
        await tester.pumpAndSettle();
      }

      expect(find.byIcon(Icons.settings_outlined), findsNothing);
      expect(find.text('退出登录'), findsOneWidget);
      await tap(find.text('设备管理'));
      if (role == 'owner') {
        await tap(find.text('站点管理'));
      } else {
        expect(find.text('站点管理'), findsNothing);
      }
      expect(opened, ['设备管理', if (role == 'owner') '站点管理']);
      await tap(find.text('账号与站点'));
      expect(
        find.byKey(const ValueKey('account-server-url-field')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('account-change-password-button')),
        role == 'user' ? findsOneWidget : findsNothing,
      );
      for (final label in ['管理后台', '登录设备', '我的资料库', '退出登录']) {
        expect(find.text(label), findsNothing);
      }
      await tap(find.byTooltip('返回我的'));
      expect(find.text('观看记录'), findsOneWidget);
      expect(find.text('退出登录'), findsOneWidget);
    });
  }

  testWidgets('站长不显示改密入口', (tester) async {
    final controller = _controller(
      AccountTransport(registerEnabled: false, role: 'owner'),
    );
    await controller.connect('https://qa.example');
    await controller.login('owner', 'secret');
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: AccountPage(controller: controller)),
      ),
    );
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey<String>('account-change-password-button')),
      findsNothing,
    );
    expect(find.textContaining('站长凭据由环境维护'), findsOneWidget);
    expect(
      find.byKey(const ValueKey<String>('account-logout-button')),
      findsOneWidget,
    );
  });

  testWidgets('安全警告只显示警告面板，不出现登录表单', (tester) async {
    final controller = _controller(
      AccountTransport(registerEnabled: true, role: 'user', warning: true),
    );
    await controller.connect('https://qa.example');
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: AccountPage(controller: controller)),
      ),
    );
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey<String>('account-security-warning')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey<String>('account-login-button')),
      findsNothing,
    );
  });
}

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:neweratv/app.dart';
import 'package:neweratv/core/network/api_transport.dart';
import 'package:neweratv/features/local/data/local_repository.dart';
import 'package:neweratv/features/local/data/space_mode.dart';
import 'package:neweratv/features/local/domain/base58_check.dart';
import 'package:neweratv/features/local/domain/local_space_controller.dart';
import 'package:neweratv/features/local/domain/subscription_fetcher.dart';
import 'package:neweratv/features/local/ui/local_space_page.dart';
import 'package:neweratv/features/session/data/auth_api.dart';
import 'package:neweratv/features/session/data/session_store.dart';
import 'package:neweratv/features/session/domain/session_controller.dart';

import '../support/fake_transport.dart' show FakeTransport;

class _Fetcher implements SubscriptionFetcher {
  @override
  Future<String> fetch(String url) async =>
      Base58Check.encodeUtf8Json(<String, dynamic>{
        'api_site': <String, dynamic>{
          's1': <String, dynamic>{
            'key': 's1',
            'name': '源一',
            'api': 'https://api.invalid/s1',
            'from': 'custom',
          },
        },
        'lives': <String, dynamic>{},
      });
}

Future<void> _pump(WidgetTester tester, LocalSpaceController controller) =>
    tester.pumpWidget(
      MaterialApp(home: LocalSpacePage(controller: controller)),
    );

void main() {
  testWidgets('访客不显示本地订阅入口，也不清除预先保存的数据', (tester) async {
    final repository = InMemoryLocalRepository();
    final controller = LocalSpaceController(
      fetcher: _Fetcher(),
      repository: repository,
    );
    addTearDown(controller.dispose);
    expect(await controller.preview('https://fixture.invalid/config'), isTrue);
    expect(await controller.applyPreview(), isTrue);
    final saved = await repository.load();
    expect(saved, isNotNull);
    expect(await repository.loadMode(), AppSpaceMode.local);
    await tester.pumpWidget(NewEraTVApp(localSpaceController: controller));
    await tester.pumpAndSettle();
    await tester.tap(find.bySemanticsLabel('我的导航项').first);
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('account-connect-button')),
      findsOneWidget,
    );
    expect(find.text('本地资料库'), findsNothing);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tester.tap(find.bySemanticsLabel('设置导航项').first);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('open-local-space-button')), findsNothing);
    expect(await repository.load(), same(saved));
    expect(await repository.loadMode(), AppSpaceMode.local);
  });
  testWidgets('保留本地模式也能查看站点身份并退出', (tester) async {
    final local = LocalSpaceController(
      fetcher: _Fetcher(),
      repository: InMemoryLocalRepository(),
    );
    addTearDown(local.dispose);
    await local.switchMode(AppSpaceMode.local);
    final transport = FakeTransport(
      handler: (request, _) async {
        final path = request.url.path;
        return ApiResponse(
          statusCode:
              path == '/api/playrecords' &&
                  !request.headers.containsKey('Cookie')
              ? 401
              : 200,
          headers: {
            if (path == '/api/login') 'set-cookie': 'ntv_session=fixture; Path=/; HttpOnly, ntv_refresh=refresh-fixture; Path=/',
          },
          body: path == '/api/server-config'
              ? '{"SiteName":"测试站","StorageType":"postgresql","Version":"1.2.1","PublicConfig":{}}'
              : '{}',
        );
      },
    );
    final session = SessionController(
      authApi: AuthApi(transport),
      store: InMemorySessionStore(),
    );
    addTearDown(session.dispose);
    await tester.pumpWidget(
      NewEraTVApp(
        localSpaceController: local,
        sessionController: session,
        apiTransport: transport,
      ),
    );
    expect(await session.connect('https://fixture.invalid'), isTrue);
    expect(await session.login('viewer', 'fixture'), isTrue);
    await tester.pumpAndSettle();
    await tester.tap(find.bySemanticsLabel('我的导航项').first);
    await tester.pumpAndSettle();
    expect(find.text('本地资料库'), findsNothing);
    expect(find.text('1.2.1'), findsOneWidget);
    final logout = find.text('退出登录');
    await tester.ensureVisible(logout);
    await tester.tap(logout);
    await tester.pumpAndSettle();
    expect(session.isAuthenticated, isTrue);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(session.isAuthenticated, isTrue);
    await tester.tap(logout);
    await tester.pumpAndSettle();
    await tester.tap(find.text('确认退出'));
    await tester.pumpAndSettle();
    expect(session.isAuthenticated, isFalse);
    expect(local.mode, AppSpaceMode.local);
    await tester.pumpWidget(const SizedBox());
  });
  testWidgets('空态不显示应用与清空按钮', (tester) async {
    final controller = LocalSpaceController(
      fetcher: _Fetcher(),
      repository: InMemoryLocalRepository(),
    );
    await _pump(tester, controller);
    await tester.pumpAndSettle();

    expect(find.text('尚无本地快照'), findsOneWidget);
    expect(
      find.byKey(const ValueKey<String>('local-apply-button')),
      findsNothing,
    );
    expect(
      find.byKey(const ValueKey<String>('local-clear-button')),
      findsNothing,
    );
  });

  testWidgets('预览后可应用或取消', (tester) async {
    final controller = LocalSpaceController(
      fetcher: _Fetcher(),
      repository: InMemoryLocalRepository(),
    );
    await _pump(tester, controller);
    await tester.pumpAndSettle();

    await tester.tap(
      find.byKey(const ValueKey<String>('local-preview-button')),
    );
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey<String>('local-apply-button')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey<String>('local-cancel-button')),
      findsOneWidget,
    );

    await tester.tap(find.byKey(const ValueKey<String>('local-apply-button')));
    await tester.pumpAndSettle();
    expect(find.textContaining('搜索源 1 个'), findsOneWidget);
  });

  testWidgets('清空本地空间需要二次确认', (tester) async {
    final repository = InMemoryLocalRepository();
    final controller = LocalSpaceController(
      fetcher: _Fetcher(),
      repository: repository,
    );
    await controller.preview('https://example.invalid/config.txt');
    await controller.applyPreview();
    await _pump(tester, controller);
    await tester.pumpAndSettle();

    final clearButton = find.byKey(
      const ValueKey<String>('local-clear-button'),
    );
    await tester.ensureVisible(clearButton);
    await tester.pumpAndSettle();
    await tester.tap(clearButton);
    await tester.pumpAndSettle();
    expect(find.text('清空本地空间？'), findsOneWidget);

    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(controller.snapshot, isNotNull);

    await tester.ensureVisible(clearButton);
    await tester.pumpAndSettle();
    await tester.tap(clearButton);
    await tester.pumpAndSettle();
    await tester.tap(find.text('确认清空'));
    await tester.pumpAndSettle();
    expect(controller.snapshot, isNull);
  });
}

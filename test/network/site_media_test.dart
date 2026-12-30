import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:neweratv/app.dart';
import 'package:neweratv/core/network/api_transport.dart';
import 'package:neweratv/features/discovery/data/discovery_api.dart';
import 'package:neweratv/features/discovery/ui/content_poster.dart';
import 'package:neweratv/features/profile/data/personal_repository.dart';
import 'package:neweratv/features/profile/domain/personal_controller.dart';
import 'package:neweratv/features/session/data/auth_api.dart';
import 'package:neweratv/features/session/domain/session_controller.dart';

import '../support/fake_transport.dart' show FakeTransport;
import '../support/session_fixtures.dart';

ApiResponse response(String value, {int status = 200}) => ApiResponse(
  statusCode: status,
  headers: const {},
  body: value,
  bodyBytes: utf8.encode(value),
);

void main() {
  final base = Uri.parse('https://qa.example');
  testWidgets('已连接但未登录时，首页及所有导航不请求任何订阅或片库数据', (tester) async {
    final fake = FakeTransport(
      handler: (req, _) async => req.url.path == '/api/server-config'
          ? response('{"SiteName":"测试站","PublicConfig":{}}')
          : response('Unauthorized', status: 401),
    );
    final session = SessionController(authApi: AuthApi(fake));
    await tester.pumpWidget(
      NewEraTVApp(sessionController: session, apiTransport: fake),
    );
    await tester.pumpAndSettle();
    expect(await session.connect(base.toString()), isTrue);
    await tester.pumpAndSettle();
    expect(session.status, SessionStatus.needLogin);
    for (final label in ['片库', '直播', '搜索', '设置', '首页', '我的']) {
      await tester.tap(find.bySemanticsLabel('$label导航项').first);
      await tester.pumpAndSettle();
    }
    expect(fake.paths, ['/api/server-config', '/api/playrecords']);
    expect(find.textContaining('本地订阅'), findsNothing);
  });
  testWidgets('登录和回前台自动拉取资料，搜索历史失败不阻塞观看记录和收藏', (tester) async {
    final personal = PersonalController(
      repository: InMemoryPersonalRepository(),
      spaceKey: 'guest',
      accountId: 'guest',
    );
    addTearDown(personal.dispose);
    var seconds = 88;
    final fake = FakeTransport(
      handler: (req, _) async {
        switch (req.url.path) {
          case '/api/login':
            return ApiResponse(
              statusCode: 200,
              headers: {'Set-Cookie': testSessionCookie.replaceAll('; ', ', ')},
              body: '{}',
            );
          case '/api/server-config':
            return response('{"SiteName":"测试站","PublicConfig":{}}');
          case '/api/searchhistory':
            return response('暂不可用', status: 503);
          case '/api/playrecords':
            return response('{"a+1":{"title":"自动续看","play_time":$seconds}}');
          default:
            return response('{}');
        }
      },
    );
    final session = SessionController(authApi: AuthApi(fake));
    await tester.pumpWidget(
      NewEraTVApp(
        sessionController: session,
        apiTransport: fake,
        personalController: personal,
      ),
    );
    await tester.pumpAndSettle();
    expect(await session.connect(base.toString()), isTrue);
    expect(await session.login('viewer', 'fixture'), isTrue);
    await tester.pumpAndSettle();
    expect(fake.paths.where((p) => p == '/api/favorites'), hasLength(1));
    expect(personal.snapshot!.records['a+1']!.playTime, 88);
    seconds = 100;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(fake.paths.where((p) => p == '/api/favorites'), hasLength(2));
    expect(personal.snapshot!.records['a+1']!.playTime, 100);
    await tester.pumpWidget(const SizedBox.shrink());
    session.dispose();
  });

  test('站点海报由登录会话获取，外部资源不能使用这个请求通道', () async {
    final fake = FakeTransport(handler: (req, _) async => response('poster'));
    final api = DiscoveryApi(fake, base, cookie: testSessionCookie);
    const raw = 'https://img9.doubanio.com/photo/test.jpg';
    final proxy = api.imageUri(raw, 'server')!;
    expect(proxy.queryParameters['url'], raw);
    expect(await api.fetchPoster(proxy), utf8.encode('poster'));
    expect(fake.requests.single.headers['Cookie'], testSessionCookie);
    await expectLater(
      api.fetchPoster(proxy.replace(host: 'cdn.example')),
      throwsStateError,
    );
    expect(fake.requests, hasLength(1));
  });
  testWidgets('缺失海报不使用模拟场景图', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: ContentPoster(url: '')));

    expect(
      find.image(const AssetImage('assets/brand/dawn-mark.png')),
      findsOneWidget,
    );
  });
}

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:neweratv/core/navigation/app_destination.dart';
import 'package:neweratv/core/network/api_transport.dart';
import 'package:neweratv/features/discovery/data/discovery_api.dart';
import 'package:neweratv/features/discovery/domain/discovery_controller.dart';
import 'package:neweratv/features/playback/ui/vod_recommendations.dart';
import 'package:neweratv/features/profile/data/personal_repository.dart';
import 'package:neweratv/features/profile/domain/personal_controller.dart';
import 'package:neweratv/features/search/domain/search_controller.dart';
import 'package:neweratv/features/search/ui/search_page.dart';
import 'package:neweratv/features/shell/workspace.dart';

import '../support/fake_transport.dart' show FakeTransport;

void main() {
  testWidgets('同一播放页更新年份或刷新精选时重排推荐，进度重建不触发查询', (tester) async {
    var first = '旧作';
    final transport = FakeTransport(
      handler: (_, _) async => ApiResponse(
        statusCode: 200,
        headers: const {},
        body:
            '{"list":[{"id":"1","title":"$first","year":"2001"},'
            '{"id":"2","title":"新作","year":"2025"}]}',
      ),
    );
    final discovery = DiscoveryController(
      siteId: 'test',
      api: DiscoveryApi(transport, Uri.parse('https://site.example')),
    );
    addTearDown(discovery.dispose);
    Future<void> showYear(String year) async {
      await tester.pumpWidget(
        MaterialApp(
          home: WorkspaceNavigation(
            account: '测试用户',
            navigate: (_, _) {},
            child: Scaffold(
              body: VodRecommendations(
                discovery: discovery,
                currentTitle: '当前作品',
                category: '电影',
                year: year,
                beforeSearch: () async => true,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    double left(String title) => tester.getTopLeft(find.text(title)).dx;
    await showYear('2000');
    expect(left('旧作'), lessThan(left('新作')));
    await showYear('2000');
    await showYear('2026');
    expect(left('新作'), lessThan(left('旧作')));
    expect(transport.requests, hasLength(1));
    first = '更新作品';
    await discovery.loadFeatured(forceNetwork: true);
    await tester.pumpAndSettle();
    expect(find.text('旧作'), findsNothing);
    expect(find.text('更新作品'), findsOneWidget);
  });

  testWidgets('推荐取自真实发现接口契约，保存结束后按片名打开搜索', (tester) async {
    final transport = FakeTransport(
      handler: (request, _) async {
        expect(request.url.path, '/api/douban/recommends');
        return ApiResponse(
          statusCode: 200,
          headers: const {},
          body:
              '{"list":[{"id":"10","title":"当前作品"},'
              '{"id":"20","title":"其他作品","year":"2024"},'
              '{"id":"30","title":"其他作品"}]}',
        );
      },
    );
    final discovery = DiscoveryController(
      siteId: 'test',
      api: DiscoveryApi(transport, Uri.parse('https://site.example')),
    );
    addTearDown(discovery.dispose);
    final saved = Completer<bool>();
    final destinations = <(AppDestination, String)>[];
    await tester.pumpWidget(
      MaterialApp(
        builder: (_, child) => WorkspaceNavigation(
          account: '测试用户',
          navigate: (dest, query) => destinations.add((dest, query)),
          child: child!,
        ),
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => Scaffold(
                    body: VodRecommendations(
                      discovery: discovery,
                      currentTitle: '当前作品',
                      beforeSearch: () => saved.future,
                    ),
                  ),
                ),
              ),
              child: const Text('打开详情'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开详情'));
    await tester.pumpAndSettle();
    expect(transport.requests, hasLength(1));
    expect(find.text('当前作品'), findsNothing);
    expect(find.text('其他作品'), findsOneWidget);
    await tester.tap(find.text('其他作品'));
    await tester.pump();
    expect(destinations, isEmpty);
    saved.complete(true);
    await tester.pumpAndSettle();
    expect(destinations, [(AppDestination.search, '其他作品')]);
    expect(find.text('打开详情'), findsOneWidget);
  });

  testWidgets('推荐从播放页回到既有搜索页时同步输入框', (tester) async {
    final search = SearchCoordinator(cookieResolver: () => null);
    final personal = PersonalController(
      repository: InMemoryPersonalRepository(),
      spaceKey: 'test',
      accountId: 'test',
    );
    addTearDown(search.dispose);
    addTearDown(personal.dispose);
    await search.submit('旧查询');
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SearchPage(controller: search, personalController: personal),
        ),
      ),
    );
    expect(
      tester
          .widget<EditableText>(find.byType(EditableText).first)
          .controller
          .text,
      '旧查询',
    );
    await search.submit('另一个推荐');
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<EditableText>(find.byType(EditableText).first)
          .controller
          .text,
      '另一个推荐',
    );
  });
}

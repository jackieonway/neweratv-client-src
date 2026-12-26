import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:neweratv/core/network/api_transport.dart';
import 'package:neweratv/features/discovery/data/discovery_api.dart';
import 'package:neweratv/features/discovery/domain/discovery_controller.dart';
import 'package:neweratv/features/discovery/ui/library_page.dart';

import '../support/fake_transport.dart' show FakeTransport;

void main() {
  test('组合筛选独立缓存，旧分类迟到回包不覆盖当前内容', () async {
    final response = Completer<ApiResponse>();
    ApiResponse page(String title) => ApiResponse(
      statusCode: 200,
      headers: const {},
      body: jsonEncode({
        'list': [
          {'id': title, 'title': title},
        ],
      }),
    );
    final transport = FakeTransport(
      handler: (request, _) async {
        final query = request.url.queryParameters;
        if (query['region'] == '日本') return response.future;
        return page(query['region'] ?? query['kind']!);
      },
    );
    final controller = DiscoveryController(
      api: DiscoveryApi(transport, Uri.parse('https://site.example')),
      siteId: 'site',
    );
    addTearDown(controller.dispose);
    final movie = controller.categories.firstWhere(
      (item) => item.key == 'movie',
    );
    final tv = controller.categories.firstWhere((item) => item.key == 'tv');
    await controller.selectCategory(movie);
    const first = (genre: '科幻', year: '2024', region: '日本', sort: 'S');
    final pending = controller.applyFacets(first);
    expect(
      transport.requests.last.url.queryParameters,
      containsPair('label', '科幻'),
    );
    expect(
      transport.requests.last.url.queryParameters,
      containsPair('year', '2024'),
    );
    expect(
      transport.requests.last.url.queryParameters,
      containsPair('region', '日本'),
    );
    expect(
      transport.requests.last.url.queryParameters,
      containsPair('sort', 'S'),
    );
    await controller.selectCategory(tv);
    final current = controller.items.single.title;
    response.complete(page('迟到影片'));
    await pending;
    expect(controller.items.single.title, current);
    expect(controller.facets, emptyLibraryFilters);

    await controller.selectCategory(movie);
    expect(controller.facets, first);
    expect(controller.items.single.title, '迟到影片');
    const second = (genre: '科幻', year: '2024', region: '韩国', sort: 'S');
    await controller.applyFacets(second);
    expect(controller.items.single.title, '韩国');
    final requestsBefore = transport.requests.length;
    await controller.applyFacets(first);
    expect(controller.items.single.title, '迟到影片');
    expect(transport.requests.length, requestsBefore);
  });

  testWidgets('片库能区分加载、失败重试和成功空结果', (tester) async {
    final first = Completer<ApiResponse>();
    var attempts = 0;
    final transport = FakeTransport(
      handler: (request, _) async {
        if (request.url.path == '/api/douban/categories' && attempts++ == 0) {
          return first.future;
        }
        return const ApiResponse(
          statusCode: 200,
          headers: {},
          body: '{"list":[]}',
        );
      },
    );
    final controller = DiscoveryController(
      api: DiscoveryApi(transport, Uri.parse('https://site.example')),
      siteId: 'site',
    );
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: LibraryPage(controller: controller)),
      ),
    );
    await tester.pump();
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(find.text('该分类暂无内容'), findsNothing);
    first.complete(const ApiResponse(statusCode: 503, headers: {}, body: '{}'));
    await tester.pumpAndSettle();
    expect(find.textContaining('列表加载失败'), findsOneWidget);
    expect(find.text('该分类暂无内容'), findsNothing);
    await tester.tap(find.text('重试'));
    await tester.pumpAndSettle();
    expect(attempts, 2);
    expect(find.text('该分类暂无内容'), findsOneWidget);
    expect(find.textContaining('列表加载失败'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final size in const [Size(390, 844), Size(844, 390), Size(1180, 820)]) {
    for (final brightness in Brightness.values) {
      testWidgets('片库筛选可填写和提交 $size $brightness', (tester) async {
        await tester.binding.setSurfaceSize(size);
        addTearDown(() => tester.binding.setSurfaceSize(null));
        final transport = FakeTransport(
          handler: (_, _) async => const ApiResponse(
            statusCode: 200,
            headers: {},
            body: '{"list":[{"id":"1","title":"示例影片"}]}',
          ),
        );
        final controller = DiscoveryController(
          api: DiscoveryApi(transport, Uri.parse('https://site.example')),
          siteId: 'site',
        );
        addTearDown(controller.dispose);
        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData(brightness: brightness),
            home: Scaffold(body: LibraryPage(controller: controller)),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('组合筛选'));
        await tester.pumpAndSettle();
        final fields = find.byType(TextFormField);
        for (final (index, value) in ['科幻', '2024', '日本'].indexed) {
          await tester.ensureVisible(fields.at(index));
          await tester.enterText(fields.at(index), value);
        }
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await tester.pumpAndSettle();
        final sort = find.byType(DropdownButtonFormField<String>);
        await tester.ensureVisible(sort);
        await tester.tap(find.text('默认'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('评分').last);
        await tester.pumpAndSettle();
        await tester.tap(find.text('应用'));
        await tester.pumpAndSettle();
        expect(find.byTooltip('筛选：科幻 · 2024 · 日本 · 评分'), findsOneWidget);
        expect(find.text('示例影片'), findsOneWidget);
        expect(find.byIcon(Icons.image_not_supported_outlined), findsOneWidget);
        expect(find.byType(Image), findsNothing);
        expect(
          transport.requests.last.url.queryParameters,
          containsPair('region', '日本'),
        );
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      });
    }
  }
}

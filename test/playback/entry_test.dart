import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:neweratv/core/network/api_transport.dart';
import 'package:neweratv/features/discovery/data/discovery_api.dart';
import 'package:neweratv/features/discovery/data/discovery_models.dart';
import 'package:neweratv/features/discovery/domain/discovery_controller.dart';
import 'package:neweratv/features/discovery/ui/open_content.dart';
import 'package:neweratv/features/playback/data/detail_api.dart';
import 'package:neweratv/features/playback/data/playback_models.dart';
import 'package:neweratv/features/playback/domain/playback_controller.dart';
import 'package:neweratv/features/playback/ui/detail_page.dart';
import 'package:neweratv/features/profile/data/personal_repository.dart';
import 'package:neweratv/features/profile/domain/personal_controller.dart';
import 'package:neweratv/features/search/data/search_models.dart';

import '../support/fake_transport.dart';
import '../support/media_fixtures.dart';

final base = Uri.parse('https://site.example');

ApiResponse response(Map<String, Object> data) =>
    ApiResponse(statusCode: 200, headers: const {}, body: jsonEncode(data));

void main() {
  testWidgets('片源慢时立即提示，取消和系统返回都能阻止迟到的跳转', (t) async {
    final pending = <Completer<ApiResponse>>[];
    final client = FakeTransport(
      handler: (_, _) {
        final result = Completer<ApiResponse>();
        pending.add(result);
        return result.future;
      },
    );
    final discovery = DiscoveryController(
      siteId: 'a',
      api: DiscoveryApi(client, base),
    );
    addTearDown(discovery.dispose);
    const item = DiscoveryItem(
      id: '1',
      title: '远方',
      poster: '',
      rate: '',
      year: '2026',
    );
    final opened = <PlaybackTarget>[];
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                final target = await resolveContent(context, discovery, item);
                if (target != null) opened.add(target);
              },
              child: const Text('找片'),
            ),
          ),
        ),
      ),
    );
    for (final action in ['取消', '返回', '完成']) {
      await t.tap(find.text('找片'));
      await t.pump();
      await t.pump(const Duration(milliseconds: 300));
      expect(find.text('远方'), findsOneWidget);
      expect(find.text('正在匹配播放源…'), findsOneWidget);
      if (action == '取消') await t.tap(find.text('取消'));
      if (action == '返回') await t.binding.handlePopRoute();
      if (action != '完成') await t.pumpAndSettle();
      pending.last.complete(
        response({
          'results': [
            {
              'id': 'a',
              'source': 's1',
              'title': '远方',
              'year': '2026',
              'episodes': ['video'],
              'desc': '搜索简介',
            },
          ],
        }),
      );
      await t.pumpAndSettle();
      expect(find.text('正在匹配播放源…'), findsNothing);
      expect(opened, hasLength(action == '完成' ? 1 : 0));
    }
    expect(opened.single.description, '搜索简介');
  });

  test('详情无有效简介时使用同片源搜索结果，清理 HTML 并保留段落', () async {
    final client = FakeTransport(
      handler: (_, _) async => response({
        'episodes': ['video'],
        'desc': '<p> &nbsp; </p>',
      }),
    );
    final result = SearchResult.fromJson({
      'id': 'movie',
      'title': '远方',
      'source': 's',
      'desc': '<p>简介 &amp; 第一段</p><p>下一段</p>',
      'class': '科幻',
      'type_name': '电影',
      'year': '2026',
    });
    final loader = SiteDetailLoader(DetailApi(client, base), () => null);
    final media = await loader.load(PlaybackTarget.fromResult(result));
    expect(media.desc, '简介 & 第一段\n下一段');
    expect(media.category, '电影');
    expect(media.genres, '科幻');
    expect(media.year, '2026');
  });

  testWidgets('详情等待时显示片名，竖屏可直接展开和收起完整简介', (t) async {
    await t.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => t.binding.setSurfaceSize(null));
    final pending = Completer<ApiResponse>();
    final transport = FakeTransport(handler: (_, _) => pending.future);
    final personal = PersonalController(
      repository: InMemoryPersonalRepository(),
      spaceKey: 'guest',
      accountId: 'guest',
    );
    addTearDown(personal.dispose);
    final c = PlaybackController(
      loader: SiteDetailLoader(DetailApi(transport, base), () => null),
      personal: personal,
      adapterFactory: FakeMediaAdapter.new,
    );
    await t.pumpWidget(
      MaterialApp(
        home: DetailPage(controller: c, target: testTarget(), autoPlay: false),
      ),
    );
    await t.pump();
    expect(find.text('示例剧'), findsOneWidget);
    expect(find.text('正在加载影片详情…'), findsOneWidget);
    final full = '这是影片的详细剧情介绍。' * 25;
    pending.complete(
      response({
        'episodes': ['video'],
        'desc': '<p>$full</p>',
      }),
    );
    await t.pumpAndSettle();
    expect(find.text('正在加载影片详情…'), findsNothing);
    expect(find.text('影片简介'), findsOneWidget);
    expect(find.byTooltip('收藏'), findsOneWidget);
    expect(t.widget<Text>(find.text(full)).maxLines, 3);
    await t.ensureVisible(find.text('展开简介'));
    await t.tap(find.text('展开简介'));
    await t.pumpAndSettle();
    expect(t.widget<Text>(find.text(full)).maxLines, isNull);
    await t.ensureVisible(find.text('收起简介'));
    await t.tap(find.text('收起简介'));
    await t.pumpAndSettle();
    expect(t.widget<Text>(find.text(full)).maxLines, 3);
    await t.pumpWidget(const SizedBox());
  });
}

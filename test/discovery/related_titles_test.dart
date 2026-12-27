import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:neweratv/core/network/api_transport.dart';
import 'package:neweratv/features/discovery/data/discovery_api.dart';
import 'package:neweratv/features/discovery/data/discovery_models.dart';
import 'package:neweratv/features/discovery/domain/discovery_controller.dart';
import 'package:neweratv/features/discovery/domain/related_titles.dart';

import '../support/fake_transport.dart';

DiscoveryItem item(String title, String category, String year, {String? id}) =>
    DiscoveryItem(
      id: id ?? title,
      title: title,
      poster: '',
      rate: '',
      year: year,
      category: category,
    );

void main() {
  test('多题材按原始次序查询，剧情与喜剧不会误识别为剧集', () {
    expect(relatedQuery('喜剧,剧情', '')?.kind, 'movie');
    expect(relatedQuery('动作片', '剧情,冒险')?.category, '动作');
    expect(relatedQuery('国产剧', '喜剧,剧情')?.kind, 'tv');
    expect(relatedQuery('电影', '动画')?.kind, 'movie');
  });

  test('保留榜单大类和细分题材，题材吻合优先于同年份', () async {
    final transport = FakeTransport(
      handler: (_, _) async => ApiResponse(
        statusCode: 200,
        headers: const {},
        body: jsonEncode({
          'list': [
            {
              'id': '1',
              'title': '同年',
              'type_name': '电影',
              'year': '2025',
              'class': '剧情',
            },
            {
              'id': '2',
              'title': '同题材',
              'type_name': '电影',
              'year': '2020',
              'genres': ['动作', '冒险'],
            },
          ],
        }),
      ),
    );
    final items = await DiscoveryApi(
      transport,
      Uri.parse('https://example.invalid'),
    ).recommends('movie');
    expect(items.last.category, '电影');
    expect(items.last.genres, '动作 / 冒险');
    expect(
      relatedTitles(
        title: '当前',
        category: '电影',
        genres: '动作',
        year: '2025',
        candidates: items,
        featured: [],
      ).first.title,
      '同题材',
    );
  });

  test('前四位类型相关性优先，其次按年份距离和原榜顺序，最后两位保留精选', () {
    final featured = [
      for (final title in ['当前', '精选甲', '精选乙', '精选丙'])
        item(title, '电影', '2025'),
    ];
    final result = relatedTitles(
      title: '当前',
      year: '2025',
      category: '动作片',
      genres: '科幻,冒险',
      doubanId: 42,
      featured: featured,
      candidates: [
        item('当前（国语版）', '动作片', '2025'),
        item('不同译名', '动作片', '2025', id: '42'),
        item('年份未知', '动作片', ''),
        item('同类旧作', '动作片', '2020'),
        item('近年甲', '动作片', '2024'),
        item('近年乙', '动作片', '2026'),
        item('近年甲', '动作片', '2024'),
        item('多类型', '动作 / 科幻 / 冒险电影', '2018'),
        ...featured,
      ],
    );
    expect(result.map((e) => e.title), [
      '多类型',
      '近年甲',
      '近年乙',
      '同类旧作',
      '精选甲',
      '精选乙',
    ]);
  });

  test('不足四个同类时用精选补齐，分类未知时保持原顺序', () {
    final featured = [for (int i = 0; i < 7; i++) item('精选$i', '电影', '2025')];
    final tv = item('同类型', '剧集', '2020');
    for (final category in ['国产剧', '']) {
      final result = relatedTitles(
        title: '当前',
        year: '2025',
        category: category,
        genres: '',
        candidates: [...featured, tv],
        featured: featured,
      );
      expect(result, [
        if (category.isNotEmpty) tv,
        ...featured.take(category.isNotEmpty ? 5 : 6),
      ]);
    }
  });

  test('动漫与综艺按各自分类请求，分类加载不改变用户片库筛选', () async {
    final transport = FakeTransport(
      handler: (req, _) async => ApiResponse(
        statusCode: 200,
        headers: const {},
        body: jsonEncode({
          'list': [
            {'id': '1', 'title': '远年', 'year': '2008'},
            {'id': '2', 'title': '近年', 'year': '2025'},
          ],
        }),
      ),
    );
    final discovery = DiscoveryController(
      siteId: 's',
      api: DiscoveryApi(transport, Uri.parse('https://example.invalid')),
    );
    addTearDown(discovery.dispose);
    for (final type in ['动漫', '综艺']) {
      final query = relatedQuery(type, '')!;
      await discovery.loadRelated(query);
      await discovery.loadRelated(query);
      expect(transport.requests.last.url.queryParameters['kind'], 'tv');
      expect(
        transport.requests.last.url.queryParameters['format'],
        type == '动漫' ? '电视剧' : '综艺',
      );
      final items = discovery.recommendations(
        title: '当前',
        category: type,
        genres: '',
        year: '2026',
      );
      expect(items.map((e) => e.title), ['近年', '远年']);
      expect(discovery.items, isEmpty);
    }
    expect(transport.requests, hasLength(2));
  });

  test('换站丢弃上一站迟到的相关推荐', () async {
    final pending = Completer<ApiResponse>();
    final transport = FakeTransport(handler: (_, _) => pending.future);
    final discovery = DiscoveryController(
      siteId: 'a',
      api: DiscoveryApi(transport, Uri.parse('https://a.example')),
    );
    addTearDown(discovery.dispose);
    final request = discovery.loadRelated(relatedQuery('科幻片', '')!);
    discovery.bind(
      siteId: 'b',
      api: DiscoveryApi(transport, Uri.parse('https://b.example')),
    );
    pending.complete(
      ApiResponse(
        statusCode: 200,
        headers: const {},
        body: '{"list":[{"id":"1","title":"旧站","year":"2025"}]}',
      ),
    );
    await request;
    expect(
      discovery.recommendations(
        title: '当前',
        category: '科幻片',
        genres: '',
        year: '2025',
      ),
      isEmpty,
    );
  });
}

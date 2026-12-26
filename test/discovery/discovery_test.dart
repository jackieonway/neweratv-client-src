import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:neweratv/core/network/api_transport.dart';
import 'package:neweratv/core/widgets/dawn_layout.dart';
import 'package:neweratv/features/calendar/data/calendar_models.dart';
import 'package:neweratv/features/calendar/domain/beijing_clock.dart';
import 'package:neweratv/features/calendar/domain/calendar_controller.dart';
import 'package:neweratv/features/discovery/data/discovery_api.dart';
import 'package:neweratv/features/discovery/data/discovery_models.dart';
import 'package:neweratv/features/discovery/domain/discovery_controller.dart';
import 'package:neweratv/features/discovery/ui/home_page.dart';
import 'package:neweratv/features/playback/data/playback_models.dart';
import 'package:neweratv/features/profile/data/personal_models.dart';
import 'package:neweratv/features/profile/data/personal_repository.dart';
import 'package:neweratv/features/profile/domain/personal_controller.dart';

import '../support/fake_transport.dart' show FakeTransport;

const String _siteA = 'https://site-a.example';
const String _siteB = 'https://site-b.example';

ApiResponse _json(int status, String body) => ApiResponse(
  statusCode: status,
  headers: const <String, String>{'content-type': 'application/json'},
  body: body,
);

String _itemsBody(List<Map<String, String>> items) =>
    '{"list": [${items.map((item) => '{"id":"${item['id']}","title":"${item['title']}","poster":"${item['poster']}","rate":"${item['rate']}","year":"${item['year']}"}').join(',')}]}';

List<Map<String, String>> _page(int from, int count) => List.generate(
  count,
  (index) => <String, String>{
    'id': 'd${from + index}',
    'title': '影片 ${from + index}',
    'poster': 'https://img.example/p${from + index}.jpg',
    'rate': '8.0',
    'year': '2024',
  },
);

/// 豆瓣桩：categories 按请求 start 返回不重叠页；recommends 按筛选返回。
final class DoubanStub {
  DoubanStub({this.failFeatured = false});

  bool failFeatured;
  final List<ApiRequest> recommendsQueries = <ApiRequest>[];

  ApiResponse _doubanResponse(ApiRequest request) {
    final path = request.url.path;
    final params = request.url.queryParameters;
    if (path == '/api/douban/recommends') {
      recommendsQueries.add(request);
      if (failFeatured) {
        return _json(500, '{"error":"douban upstream failed"}');
      }
      final start = int.parse(params['start'] ?? '0');
      return _json(200, _itemsBody(_page(start, 20)));
    }
    if (path == '/api/douban/categories') {
      final start = int.parse(params['start'] ?? '0');
      // 每页 16 条，页间重叠 8 条，用于验证翻页去重。
      return _json(200, _itemsBody(_page(start, start >= 16 ? 8 : 16)));
    }
    return _json(404, '{"error":"not found"}');
  }

  Future<ApiResponse> handler(ApiRequest request, CancelToken? token) async =>
      _doubanResponse(request);
}

DiscoveryController _controller(
  DoubanStub stub, {
  List<MediaCategory> customCategories = const <MediaCategory>[],
  String siteId = 'site-a',
}) => DiscoveryController(
  api: DiscoveryApi(FakeTransport(handler: stub.handler), Uri.parse(_siteA)),
  siteId: siteId,
  customCategories: customCategories,
);

void main() {
  test('站点片库携带本站身份，重绑不丢结果', () async {
    final transport = FakeTransport(
      handler: (request, _) async {
        expect(
          request.headers['Cookie'],
          'ntv_session=qa; ntv_refresh=refresh-qa',
        );
        expect(request.url.queryParameters['category'], '热门');
        expect(request.url.queryParameters['type'], '全部');
        return _json(200, _itemsBody(_page(0, 16)));
      },
    );
    final api = DiscoveryApi(
      transport,
      Uri.parse(_siteA),
      cookie: 'ntv_session=qa; ntv_refresh=refresh-qa',
    );
    final controller = DiscoveryController(siteId: 'a', api: api);
    await controller.selectCategory(controller.categories.first);
    controller.bind(api: api, siteId: 'a');
    expect(controller.items, hasLength(16));
  });
  group('首页与分类发现', () {
    test('四种基础分类与自定义分类均可切换并携带分类参数', () async {
      final stub = DoubanStub();
      final controller = _controller(
        stub,
        customCategories: const [
          MediaCategory(
            key: 'custom-doc',
            label: '纪录片',
            type: 'movie',
            query: '纪录片',
            custom: true,
          ),
        ],
      );
      expect(controller.categories.map((c) => c.key).toList(), <String>[
        'movie',
        'tv',
        'anime',
        'variety',
        'custom-doc',
      ]);

      await controller.selectCategory(
        const MediaCategory(
          key: 'movie',
          label: '电影',
          type: 'movie',
          query: '电影',
        ),
      );
      expect(controller.selected?.key, 'movie');
      expect(controller.items, isNotEmpty);

      await controller.selectCategory(
        const MediaCategory(
          key: 'custom-doc',
          label: '纪录片',
          type: 'movie',
          query: '纪录片',
        ),
      );
      expect(controller.selected?.key, 'custom-doc');
      expect(controller.items, isNotEmpty);
      expect(controller.itemsError, isNull);
    });

    test('翻页去重：重叠页不产生重复条目，末页自动停止', () async {
      final stub = DoubanStub();
      final controller = _controller(stub);
      await controller.selectCategory(
        const MediaCategory(key: 'tv', label: '剧集', type: 'tv', query: '电视剧'),
      );

      // 第二页：start=16 返回 8 条新内容（d16-d23）。
      await controller.loadPage();
      expect(controller.items.length, 24);
      final ids = controller.items.map((item) => item.id).toSet();
      expect(ids.length, controller.items.length, reason: '翻页后不允许出现重复 ID');

      // 第三页：start=24 返回 8 条，仍可继续；再次拉取后返回不足一页则停止。
      await controller.loadPage();
      await controller.loadPage();
      expect(controller.hasMore, isFalse);
      final idsAfter = controller.items.map((item) => item.id).toSet();
      expect(idsAfter.length, controller.items.length);
    });

    test('筛选映射到服务端参数并立即重载，返回原分类保留筛选', () async {
      final stub = DoubanStub();
      final transport = FakeTransport(handler: stub.handler);
      final controller = DiscoveryController(
        api: DiscoveryApi(transport, Uri.parse(_siteA)),
        siteId: 'site-a',
      );
      await controller.selectCategory(
        const MediaCategory(
          key: 'movie',
          label: '电影',
          type: 'movie',
          query: '电影',
        ),
      );
      final before = transport.requests.length;

      await controller.applyFilter('2024');
      expect(controller.filter, '2024');
      expect(
        transport.requests.length,
        greaterThan(before),
        reason: '筛选提交后应立即重载',
      );

      final filtered = transport.requests.last;
      expect(filtered.url.path, '/api/douban/recommends');
      expect(filtered.url.queryParameters['year'], '2024');
      expect(filtered.url.queryParameters['category'], isNull);
      expect(stub.recommendsQueries, isNotEmpty);

      // 非年份、非排序键 → label；排序键 → sort。
      await controller.applyFilter('T');
      expect(transport.requests.last.url.queryParameters['sort'], 'T');
      await controller.applyFilter('科幻');
      expect(transport.requests.last.url.queryParameters['label'], '科幻');

      // 切走再切回，筛选保留。
      await controller.selectCategory(
        const MediaCategory(key: 'tv', label: '剧集', type: 'tv', query: '电视剧'),
      );
      expect(controller.filter, isNull);
      await controller.selectCategory(
        const MediaCategory(
          key: 'movie',
          label: '电影',
          type: 'movie',
          query: '电影',
        ),
      );
      expect(controller.filter, '科幻');
    });

    test('精选失败不阻塞片库列表与续看意图', () async {
      final stub = DoubanStub(failFeatured: true);
      final controller = _controller(stub);
      await controller.loadFeatured();
      expect(controller.featuredError, isNotNull);
      expect(controller.featured, isEmpty);

      // 片库列表明明可用，精选失败不影响它。
      await controller.selectCategory(
        const MediaCategory(
          key: 'movie',
          label: '电影',
          type: 'movie',
          query: '电影',
        ),
      );
      expect(controller.items, isNotEmpty);
      expect(controller.itemsError, isNull);

      // 续看意图与精选无关，失败后仍可发出。
      controller.emitFromResume(
        title: '夜行列车',
        sourceId: 'src1',
        id: 'ep12',
        searchTitle: '夜行列车',
      );
      expect(controller.lastIntent?.kind, MediaIntentKind.resume);
      expect(controller.lastIntent?.sourceId, 'src1');
    });

    test('榜单 ID 与片源 ID 分离：找片意图不带来源', () {
      final controller = _controller(DoubanStub());
      controller.emitFromRecommendation(
        const DiscoveryItem(
          id: 'douban-123',
          title: '雾中灯塔',
          poster: '',
          rate: '9.0',
          year: '2023',
        ),
      );
      final intent = controller.lastIntent;
      expect(intent, isNotNull);
      expect(intent!.kind, MediaIntentKind.search);
      expect(intent.query, '雾中灯塔');
      expect(intent.sourceId, isEmpty, reason: '榜单条目无片源信息，禁止伪造来源');
      expect(intent.id, isEmpty);
    });

    test('缓存按站点隔离：切站后重新拉取', () async {
      final stub = DoubanStub();
      final transport = FakeTransport(handler: stub.handler);
      final controller = DiscoveryController(
        api: DiscoveryApi(transport, Uri.parse(_siteA)),
        siteId: 'site-a',
      );
      await controller.selectCategory(
        const MediaCategory(
          key: 'movie',
          label: '电影',
          type: 'movie',
          query: '电影',
        ),
      );
      final countOnA = transport.requests.length;

      // 相同站点相同筛选 → 缓存命中，无新增请求。
      await controller.selectCategory(
        const MediaCategory(key: 'tv', label: '剧集', type: 'tv', query: '电视剧'),
      );
      await controller.selectCategory(
        const MediaCategory(
          key: 'movie',
          label: '电影',
          type: 'movie',
          query: '电影',
        ),
      );
      expect(
        transport.requests.length,
        countOnA + 1,
        reason: '回切电影分类应命中缓存只发剧集请求',
      );

      // 切站 → 旧站缓存清空，重新拉取。
      controller.bind(
        api: DiscoveryApi(transport, Uri.parse(_siteB)),
        siteId: 'site-b',
      );
      expect(controller.items, isEmpty);
      await controller.selectCategory(
        const MediaCategory(
          key: 'movie',
          label: '电影',
          type: 'movie',
          query: '电影',
        ),
      );
      expect(transport.requests.length, greaterThan(countOnA + 1));
    });
  });

  test('首页三榜独立加载、按豆瓣 ID 关联元数据，同名跨年和空源不直达', () async {
    final tr = FakeTransport(
      handler: (r, _) async {
        if (r.url.path == '/api/search') {
          return _json(
            200,
            '{"results":[{"title":"山海","source":"wrong","id":"wrong","year":"2025","episodes":["a"]},{"title":"山海","source":"wrong","id":"wrong","year":"2026","douban_id":9,"episodes":["b"]},{"title":"山海","source":"ok","id":"real","year":"2026","douban_id":7,"episodes":["c"]}]}',
          );
        }
        return _json(
          200,
          '{"code":200,"list":[{"title":"山海","id":"7","year":"2026","rate":"9.3"}]}',
        );
      },
    );
    final c = DiscoveryController(
      siteId: 'fixture',
      api: DiscoveryApi(tr, Uri.parse(_siteA)),
    );
    addTearDown(c.dispose);
    await Future.wait(HomeShelf.values.map((s) => c.loadShelf(s)));
    expect(tr.requests.map((r) => r.url.queryParameters['type']), [
      '全部',
      'tv',
      'show',
    ]);
    expect(c.shelf(HomeShelf.tv).single.caption, contains('剧集'));
    final target = await c.resolveHome(c.shelf(HomeShelf.movie).first);
    expect(target?.id, 'real');
    expect(target?.alternatives, isEmpty);
    expect(
      c
          .metadata(
            const PlaybackMedia(
              source: 'ok',
              id: 'real',
              title: '山海（粤语）',
              poster: '',
              sourceName: '源',
              year: '2026',
              episodes: [],
              episodeTitles: [],
              doubanId: 7,
            ),
          )
          ?.rate,
      '9.3',
    );
    c.bind(api: null, siteId: 'guest');
    expect(c.shelf(HomeShelf.movie), isEmpty);
  });
  group('首页界面', () {
    Widget wrap(Widget child) => MaterialApp(home: Scaffold(body: child));

    // 日历控制器的空载状态：503 错误态无动画，避免骨架屏卡住 pumpAndSettle。
    CalendarController<T> idleCalendar<T extends CalendarLoad>() =>
        CalendarController<T>(
          load: () async => throw CalendarHttpException(503),
          clock: BeijingClock(
            () => DateTime.parse('2026-12-21T00:00:00+08:00'),
          ),
          scheduler: (_, _) {},
        );

    testWidgets('新番放送与剧集同款双列，按北京时间切日，展开与备用只显示当天', (t) async {
      t.view.physicalSize = const Size(390, 844);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      var now = DateTime.utc(2026, 12, 21, 15, 59);
      final clock = BeijingClock(() => now);
      final deadline = DateTime.utc(2026, 12, 25);
      var fail = false;
      final days = [
        for (var i = 0; i < 7; i++)
          AnimeDay(
            date: '2026-12-${21 + i}',
            weekday: kCalendarWeekdays[i],
            missingSources: const [],
            staleSources: const [],
            conflict: false,
            items: [
              for (var j = 0; j < 8; j++)
                AnimeCard.fromJson({
                  'work_id': 'w$i-$j',
                  'title': '新番 $i-$j',
                  'rating': 7.5,
                  'year': '2025',
                  'links': [
                    {'site': 'bangumi', 'id': '$j'},
                  ],
                  'events': [
                    {'source': 'bangumi'},
                  ],
                }),
            ],
          ),
      ];
      final anime = CalendarController<AnimeLoad>(
        clock: clock,
        scheduler: (_, _) {},
        load: () async {
          if (fail) throw CalendarHttpException(503);
          final calendar = AnimeCalendar(
            partial: false,
            weekStart: '2026-12-21',
            asOf: DateTime.utc(2026, 12, 21),
            revalidateAt: deadline,
            days: days,
            sources: const [],
            pending: [days.last.items.first],
          );
          return CalendarResult(
            value: AnimeLoad.of(calendar),
            week: calendar.weekStart,
            deadline: deadline,
          );
        },
      );
      final backup = CalendarController<BangumiLoad>(
        clock: clock,
        scheduler: (_, _) {},
        load: () async => CalendarResult(
          week: '2026-12-21',
          deadline: deadline,
          value: BangumiLoad(
            week: '2026-12-21',
            deadline: deadline,
            asOf: now,
            groups: [
              for (final day in kCalendarWeekdays)
                BangumiGroup(
                  weekdayEn: day,
                  items: [
                    BangumiItem.fromJson({
                      'name_cn': '备用 $day',
                      'air_date': '2024-05-06',
                    }),
                  ],
                ),
            ],
          ),
        ),
      );
      final c = _controller(DoubanStub());
      final person = PersonalController(
        repository: InMemoryPersonalRepository(),
        spaceKey: 'fixture',
        accountId: 'fixture',
      );
      for (final value in [anime, backup, c, person]) {
        addTearDown(value.dispose);
      }
      String? query;
      await t.pumpWidget(
        wrap(
          HomePage(
            controller: c,
            personalController: person,
            animeCalendarController: anime,
            bangumiCalendarController: backup,
            onSearch: (q) => query = q,
          ),
        ),
      );
      await t.pumpAndSettle();
      final title = find.text('新番放送');
      await t.scrollUntilVisible(
        title,
        250,
        scrollable: find.byType(Scrollable).first,
      );
      await Scrollable.ensureVisible(t.element(title), alignment: .04);
      await t.pumpAndSettle();
      expect(find.text('Mon'), findsNothing);
      expect(find.text('周一'), findsNothing);
      expect(find.text('新番 1-0'), findsNothing);
      expect(find.text('新番 6-0'), findsNothing);
      expect(find.text('2025　动漫　7.5 分'), findsNWidgets(6));
      final first = find.text('新番 0-0');
      expect(t.getCenter(first).dy, t.getCenter(find.text('新番 0-1')).dy);
      expect(
        t.getCenter(first).dy,
        lessThan(t.getCenter(find.text('新番 0-2')).dy),
      );
      await t.tap(first);
      expect(query, '新番 0-0');
      final section = find.ancestor(
        of: title,
        matching: find.byType(DawnSection),
      );
      await t.tap(find.descendant(of: section, matching: find.text('更多')));
      await t.pumpAndSettle();
      expect(find.text('新番 0-7'), findsOneWidget);
      await t.tap(find.descendant(of: section, matching: find.text('收起')));
      await t.pumpAndSettle();
      expect(find.text('新番 0-7'), findsNothing);
      now = now.add(const Duration(minutes: 1));
      await anime.refresh();
      await t.pumpAndSettle();
      expect(first, findsNothing);
      expect(find.text('新番 1-0'), findsOneWidget);
      fail = true;
      await anime.refresh();
      await t.pumpAndSettle();
      expect(find.text('备用 Tue'), findsOneWidget);
      expect(find.text('备用 Mon'), findsNothing);
      expect(find.text('2024　动漫'), findsOneWidget);
    });

    testWidgets('精选手动轮换，榜单只找片、不伪造可播来源', (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      String? query;
      await tester.pumpWidget(
        wrap(
          HomePage(
            controller: _controller(DoubanStub()),
            personalController: PersonalController(
              repository: InMemoryPersonalRepository(),
              spaceKey: 'local',
              accountId: 'local',
            ),
            animeCalendarController: idleCalendar(),
            bangumiCalendarController: idleCalendar(),
            onSearch: (q) => query = q,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('01 / 05'), findsOneWidget);
      await tester.tap(find.byTooltip('下一部'));
      await tester.pumpAndSettle();
      expect(find.text('02 / 05'), findsOneWidget);
      await tester.tap(find.text('立即播放'));
      expect(query, '影片 1');
    });

    testWidgets('首页横幅和热门卡直达真实片源，不打开搜索页或覆盖搜索状态', (t) async {
      final stub = DoubanStub();
      final calls = <PlaybackTarget>[];
      final tr = FakeTransport(
        handler: (request, token) async {
          if (request.url.path == '/api/search') {
            return _json(
              200,
              '{"results":[{"id":"v1","title":"影片 0","year":"2024","source":"s1","episodes":["a"]}]}',
            );
          }
          return stub.handler(request, token);
        },
      );
      final c = DiscoveryController(
        siteId: 'fixture',
        api: DiscoveryApi(tr, Uri.parse(_siteA)),
      );
      addTearDown(c.dispose);
      final person = PersonalController(
        repository: InMemoryPersonalRepository(),
        spaceKey: 'fixture',
        accountId: 'fixture',
      );
      addTearDown(person.dispose);
      await t.pumpWidget(
        wrap(
          HomePage(
            controller: c,
            personalController: person,
            animeCalendarController: idleCalendar(),
            bangumiCalendarController: idleCalendar(),
            onSearch: (_) => fail('不应打开搜索页'),
            playbackLauncher: (_, target) => calls.add(target),
          ),
        ),
      );
      await t.pumpAndSettle();
      await t.tap(find.text('立即播放'));
      await t.pumpAndSettle();
      final card = find.text('影片 0').last;
      await t.ensureVisible(card);
      await t.pumpAndSettle();
      await t.tap(card);
      await t.pumpAndSettle();
      expect(calls.map((e) => e.id), ['v1', 'v1']);
      expect(c.lastIntent, isNull);
      for (final label in ['热门电影', '热门剧集', '新番放送', '热门综艺']) {
        await t.scrollUntilVisible(
          find.text(label),
          180,
          scrollable: find.byType(Scrollable).first,
        );
        await t.pumpAndSettle();
        expect(find.text(label), findsOneWidget);
      }
    });

    testWidgets('空观看记录隐藏整行', (tester) async {
      final personal = PersonalController(
        repository: InMemoryPersonalRepository(),
        spaceKey: 'local',
        accountId: 'local',
      );
      final controller = _controller(DoubanStub());
      await tester.pumpWidget(
        wrap(
          HomePage(
            controller: controller,
            personalController: personal,
            animeCalendarController: idleCalendar(),
            bangumiCalendarController: idleCalendar(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('继续播放'), findsNothing, reason: '无记录时不得渲染空行');
      expect(find.byType(HomePage), findsOneWidget);
    });

    for (final size in const [
      Size(390, 844),
      Size(844, 390),
      Size(1180, 820),
    ]) {
      for (final brightness in Brightness.values) {
        testWidgets('首页续看保留来源、含加号的影片 ID 与集数 $size $brightness', (tester) async {
          tester.view.physicalSize = size;
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.reset);
          final personal = PersonalController(
            repository: InMemoryPersonalRepository(),
            spaceKey: 'local',
            accountId: 'local',
          );
          await personal.upsertRecord(
            const PlayRecordEntry(
              key: 'src1+series+12',
              sourceName: '源一',
              cover: '',
              year: '2024',
              title: '夜行列车',
              index: 12,
              totalEpisodes: 24,
              playTime: 300,
              totalTime: 1200,
              saveTime: 1,
              searchTitle: '夜行列车',
            ),
          );
          final controller = _controller(DoubanStub());
          PlaybackTarget? resumed;
          await tester.pumpWidget(
            MaterialApp(
              theme: ThemeData(brightness: brightness),
              home: Scaffold(
                body: HomePage(
                  controller: controller,
                  personalController: personal,
                  playbackLauncher: (_, target) => resumed = target,
                  animeCalendarController: idleCalendar(),
                  bangumiCalendarController: idleCalendar(),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          expect(find.text('立即播放'), findsOneWidget);
          await tester.scrollUntilVisible(
            find.text('第 12 集 · 已看 5 分钟'),
            240,
            scrollable: find.byType(Scrollable).first,
          );
          await tester.pumpAndSettle();
          final card = find.byKey(const ValueKey('resume-src1+series+12'));
          await tester.ensureVisible(card);
          await tester.pumpAndSettle();
          await tester.tap(card);
          await tester.pumpAndSettle();
          expect(resumed?.source, 'src1');
          expect(resumed?.id, 'series+12');
          expect(resumed?.episode, 12);
          expect(controller.lastIntent, isNull);
          expect(tester.takeException(), isNull);
        });
      }
    }
  });
}

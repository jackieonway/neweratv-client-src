import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:neweratv/core/network/api_transport.dart';
import 'package:neweratv/features/local/data/local_models.dart';
import 'package:neweratv/features/playback/data/playback_models.dart';
import 'package:neweratv/features/profile/data/personal_repository.dart';
import 'package:neweratv/features/profile/domain/personal_controller.dart';
import 'package:neweratv/features/search/data/local_search.dart';
import 'package:neweratv/features/search/data/search_api.dart';
import 'package:neweratv/features/search/data/search_models.dart';
import 'package:neweratv/features/search/data/sse_client.dart';
import 'package:neweratv/features/search/domain/search_controller.dart';
import 'package:neweratv/features/search/ui/search_page.dart';

import '../support/fake_transport.dart' show FakeTransport;
import '../support/search_events.dart';

const String _base = 'https://site-a.example';

Map<String, dynamic> _resultMap(
  String source,
  String sourceName,
  String id,
  String title,
  String year, {
  int episodes = 12,
}) => {
  'id': id,
  'title': title,
  'poster': 'https://img.example/$source-$id.jpg',
  'episodes': List.generate(episodes, (index) => '第${index + 1}集'),
  'source': source,
  'source_name': sourceName,
  'year': year,
};

/// SSE 夹具：完整四类事件。
String _sseFixture({
  int totalSources = 2,
  List<Map<String, dynamic>> sourceA = const [],
  bool sourceBError = true,
}) =>
    'data: {"type":"start","query":"夜行","totalSources":$totalSources,"timestamp":1}\n\n'
    'data: ${jsonEncode({'type': 'source_result', 'source': 'a', 'sourceName': '源A', 'results': sourceA, 'timestamp': 2})}\n\n'
    '${sourceBError ? 'data: {"type":"source_error","source":"b","sourceName":"源B","error":"源B timeout","timestamp":3}\n\n' : 'data: ${jsonEncode({'type': 'source_result', 'source': 'b', 'sourceName': '源B', 'results': [], 'timestamp': 3})}\n\n'}'
    'data: {"type":"complete","totalResults":${sourceA.length},"completedSources":2,"timestamp":4}\n\n';

SearchCoordinator _coordinator({
  SearchApi? siteApi,
  LocalSearchClient? localClient,
  List<LocalSearchSource> Function()? localSources,
  String? Function()? cookie,
}) {
  final coordinator = SearchCoordinator(
    localClient: localClient,
    sourcesResolver: localSources ?? (() => const <LocalSearchSource>[]),
    cookieResolver:
        cookie ?? (() => 'ntv_session=TOKEN; ntv_refresh=refresh-TOKEN'),
  );
  coordinator.siteApi = siteApi;
  return coordinator;
}

SearchResult _result(
  String source,
  String sourceName,
  String id,
  String title,
  String year, {
  int episodes = 12,
}) => SearchResult.fromJson(
  _resultMap(source, sourceName, id, title, year, episodes: episodes),
);

void main() {
  for (final (size, columns) in const [
    (Size(390, 844), 2),
    (Size(844, 390), 3),
    (Size(1180, 820), 4),
  ]) {
    for (final brightness in Brightness.values) {
      testWidgets('同名双源保留准确身份、第三源失败不泄露 $size $brightness', (tester) async {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final api = SearchApi(
          FakeTransport(handler: (_, _) async => throw StateError('筛选不应请求')),
          Uri.parse(_base),
          eventSource: FixtureEventSource([
            _sseFixture(
              totalSources: 3,
              sourceA: [
                _resultMap('a', '源甲', 'movie-a', '同名影片', '2024')
                  ..['poster'] = '',
              ],
            ).replaceFirst(
              'data: {"type":"complete"',
              'data: ${jsonEncode({
                'type': 'source_result',
                'source': 'c',
                'sourceName': '源丙',
                'results': [_resultMap('c', '源丙', 'movie-c', '同名影片', '2024')..['poster'] = ''],
              })}\n\ndata: {"type":"complete"',
            ),
          ]),
        );
        final controller = _coordinator(siteApi: api);
        final personal = PersonalController(
          repository: InMemoryPersonalRepository(),
          spaceKey: 'local',
          accountId: 'local',
        );
        addTearDown(controller.dispose);
        addTearDown(personal.dispose);
        await controller.submit('夜行');
        PlaybackTarget? opened;
        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData(brightness: brightness),
            home: Scaffold(
              body: SearchPage(
                controller: controller,
                personalController: personal,
                playbackLauncher: (_, target) => opened = target,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final grid = tester.widget<SliverGrid>(find.byType(SliverGrid));
        expect(
          (grid.gridDelegate as SliverGridDelegateWithFixedCrossAxisCount)
              .crossAxisCount,
          columns,
        );
        expect(find.textContaining('源B'), findsNothing);
        expect(find.textContaining('重试'), findsNothing);
        final target = find.byKey(const ValueKey('c|movie-c|同名影片|2024'));
        await tester.scrollUntilVisible(
          target,
          150,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();
        await tester.tap(target);
        expect(opened?.source, 'c');
        expect(opened?.id, 'movie-c');
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      });
    }
  }
  group('SSE 解析与搜索 API', () {
    test('parseSseBlock 解析四类事件并跳过坏块', () {
      final text =
          'data: {"type":"start","query":"夜行","totalSources":2}\n\n'
          'data: {broken json\n\n'
          'data: {"type":"source_result","source":"a","sourceName":"源A","results":[{"id":"1","title":"夜行列车","poster":"","episodes":["1"],"source":"a","source_name":"源A","year":"2024"}]}\n\n'
          'data: {"type":"source_error","source":"b","sourceName":"源B","error":"timeout"}\n\n'
          'data: {"type":"complete","totalResults":1,"completedSources":2}\n\n';
      final events = parseSseBlock(text);
      expect(events.length, 4);
      expect(events[0], isA<SearchStarted>());
      final started = events[0] as SearchStarted;
      expect(started.totalSources, 2);
      expect(events[1], isA<SearchSourceResult>());
      final result = events[1] as SearchSourceResult;
      expect(result.results.single.title, '夜行列车');
      expect(events[2], isA<SearchSourceError>());
      expect(events[3], isA<SearchCompleted>());
    });

    test('suggestions / aggregate / retryOne 契约', () async {
      final transport = FakeTransport(
        handler: (request, token) async {
          switch (request.url.path) {
            case '/api/search/suggestions':
              return ApiResponse(
                statusCode: 200,
                headers: const {'content-type': 'application/json'},
                body: '{"suggestions":[{"text":"夜行列车","type":"exact","score":2.0}]}',
              );
            case '/api/search':
              return ApiResponse(
                statusCode: 200,
                headers: const {'content-type': 'application/json'},
                body:
                    '{"results":[${jsonEncode(_resultMap('a', '源A', '1', '夜行列车', '2024'))}]}',
              );
            case '/api/search/one':
              expect(request.url.queryParameters['resourceId'], 'a');
              return ApiResponse(
                statusCode: 200,
                headers: const {'content-type': 'application/json'},
                body:
                    '{"result":${jsonEncode(_resultMap('a', '源A', '9', '夜行列车2', '2025'))}}',
              );
            default:
              return ApiResponse(
                statusCode: 404,
                headers: const {},
                body: '{}',
              );
          }
        },
      );
      final api = SearchApi(
        transport,
        Uri.parse(_base),
        eventSource: FixtureEventSource(const []),
      );
      final suggestions = await api.suggestions(
        '夜行',
        'ntv_session=TOKEN; ntv_refresh=refresh-TOKEN',
      );
      expect(suggestions.single.text, '夜行列车');
      final aggregate = await api.aggregate(
        '夜行',
        'ntv_session=TOKEN; ntv_refresh=refresh-TOKEN',
      );
      expect(aggregate.single.source, 'a');
      final one = await api.retryOne(
        '夜行',
        'a',
        'ntv_session=TOKEN; ntv_refresh=refresh-TOKEN',
      );
      expect(one!.single.id, '9');
    });
  });

  group('搜索状态机', () {
    test('SSE 聚合：结果按源聚合，部分失败与完成可区分', () async {
      final api = SearchApi(
        FakeTransport(
          handler: (request, token) async {
            throw StateError('SSE 不走缓冲传输');
          },
        ),
        Uri.parse(_base),
        eventSource: FixtureEventSource(<String>[
          _sseFixture(
            sourceA: [
              _resultMap('a', '源A', '1', '夜行列车', '2024'),
              _resultMap('a', '源A', '2', '夜行列车', '2025'),
            ],
          ),
        ]),
      );
      final controller = _coordinator(siteApi: api);
      await controller.submit('夜行');
      expect(controller.phase, SearchPhase.done);
      expect(
        controller.outcome,
        SearchOutcome.partial,
        reason: '源B失败 → partial',
      );
      expect(controller.results.length, 2);
      expect(
        controller.sources.singleWhere((s) => s.source == 'b').failed,
        isTrue,
      );
    });

    test('零命中与无源可区分', () async {
      final zero = SearchApi(
        FakeTransport(
          handler: (request, token) async {
            throw StateError('no transport');
          },
        ),
        Uri.parse(_base),
        eventSource: FixtureEventSource(<String>[
          _sseFixture(sourceA: const [], sourceBError: false),
        ]),
      );
      final zeroController = _coordinator(siteApi: zero);
      await zeroController.submit('夜行');
      expect(zeroController.outcome, SearchOutcome.zeroHits);
      expect(zeroController.results, isEmpty);

      final none = SearchApi(
        FakeTransport(
          handler: (request, token) async {
            throw StateError('no transport');
          },
        ),
        Uri.parse(_base),
        eventSource: FixtureEventSource(<String>[
          'data: {"type":"start","query":"夜行","totalSources":0}\n\n'
              'data: {"type":"complete","totalResults":0,"completedSources":0}\n\n',
        ]),
      );
      final noneController = _coordinator(siteApi: none);
      await noneController.submit('夜行');
      expect(noneController.outcome, SearchOutcome.noSources);
    });

    test('同名跨年不合并，同源同条目去重', () async {
      final api = SearchApi(
        FakeTransport(
          handler: (request, token) async {
            throw StateError('no transport');
          },
        ),
        Uri.parse(_base),
        eventSource: FixtureEventSource(<String>[
          _sseFixture(
            sourceA: [
              _resultMap('a', '源A', '1', '夜行列车', '2024'),
              _resultMap('a', '源A', '1', '夜行列车', '2025'),
              _resultMap('a', '源A', '1', '夜行列车', '2024'),
            ],
          ),
        ]),
      );
      final controller = _coordinator(siteApi: api);
      await controller.submit('夜行');
      // 2024/2025 各保留一条，重复的 2024 去重。
      expect(controller.results.length, 2);
      expect(controller.results.map((r) => r.year).toSet().length, 2);
    });

    test('标题、来源、年份筛选与排序', () async {
      final api = SearchApi(
        FakeTransport(
          handler: (request, token) async {
            throw StateError('no transport');
          },
        ),
        Uri.parse(_base),
        eventSource: FixtureEventSource(<String>[
          _sseFixture(
            sourceA: [
              _resultMap('a', '源A', '1', '夜行列车', '2022', episodes: 10),
              _resultMap('a', '源A', '2', '雾中灯塔', '2024', episodes: 24),
              _resultMap('a', '源A', '3', '夜行列车特别篇', '2026', episodes: 4),
            ],
          ),
        ]),
      );
      final controller = _coordinator(siteApi: api);
      await controller.submit('夜行');
      expect(controller.results.length, 3);

      controller.setTitleFilter('夜行');
      expect(controller.results.length, 2);
      expect(controller.results.any((r) => r.title == '雾中灯塔'), isFalse);

      controller.setYearFilter('2022');
      expect(controller.results.single.id, '1');
      controller.setYearFilter('');
      controller.setTitleFilter('');

      controller.setSort(SearchSort.yearDesc);
      expect(controller.results.first.year, '2026');
      controller.setSort(SearchSort.episodesDesc);
      expect(controller.results.first.episodes.length, 24);
    });

    test('新查询取消旧流：旧事件不覆盖新结果', () async {
      // 每次查询一条独立流；旧流在取消后到达的事件必须被丢弃。
      final controllers = <StreamController<SearchEvent>>[];
      final api = SearchApi(
        FakeTransport(
          handler: (request, token) async {
            throw StateError('no transport');
          },
        ),
        Uri.parse(_base),
        eventSource: _MultiStreamSource(controllers),
      );
      final controller = _coordinator(siteApi: api);
      final first = controller.submit('旧查询');
      await Future<void>.delayed(Duration.zero);
      controllers[0].add(
        SearchSourceResult(
          source: 'a',
          sourceName: '源A',
          results: [_result('a', '源A', 'old', '旧查询结果', '2020')],
        ),
      );
      await Future<void>.delayed(Duration.zero);
      expect(controller.results.single.id, 'old');
      controller.setTitleFilter('旧');
      controller.setYearFilter('2020');
      controller.setSourceFilter('a');
      controller.setSort(SearchSort.yearDesc);

      final second = controller.submit('新查询');
      expect(controller.titleFilter, isEmpty);
      expect(controller.yearFilter, isEmpty);
      expect(controller.sourceFilter, isEmpty);
      expect(controller.sort, SearchSort.relevance);
      await Future<void>.delayed(Duration.zero);
      // 旧流迟到事件：订阅已取消，不得影响任何状态。
      await controllers[0].addStream(
        Stream<SearchEvent>.fromIterable([
          SearchSourceResult(
            source: 'a',
            sourceName: '源A',
            results: [_result('a', '源A', 'stale', '迟到旧结果', '2020')],
          ),
        ]),
      );
      await controllers[0].close();
      await first;

      controllers[1].add(
        SearchSourceResult(
          source: 'a',
          sourceName: '源A',
          results: [_result('a', '源A', 'fresh', '新查询结果', '2025')],
        ),
      );
      await Future<void>.delayed(Duration.zero);
      controllers[1].add(
        const SearchCompleted(totalResults: 1, completedSources: 1),
      );
      await controllers[1].close();
      await second;

      expect(controller.query, '新查询');
      expect(controller.results.single.id, 'fresh', reason: '旧流迟到事件必须丢弃');
    });

    test('单源重试不丢已有结果', () async {
      final transport = FakeTransport(
        handler: (request, token) async {
          if (request.url.path == '/api/search/one') {
            return ApiResponse(
              statusCode: 200,
              headers: const {'content-type': 'application/json'},
              body:
                  '{"result":${jsonEncode(_resultMap('b', '源B', 'b1', '夜行列车', '2024', episodes: 30))}}',
            );
          }
          return ApiResponse(statusCode: 404, headers: const {}, body: '{}');
        },
      );
      final api = SearchApi(
        transport,
        Uri.parse(_base),
        eventSource: FixtureEventSource(<String>[
          _sseFixture(sourceA: [_resultMap('a', '源A', 'a1', '夜行列车', '2024')]),
        ]),
      );
      final controller = _coordinator(siteApi: api);
      await controller.submit('夜行');
      expect(controller.results.length, 1);
      expect(
        controller.sources.singleWhere((s) => s.source == 'b').failed,
        isTrue,
      );

      await controller.retrySource('b');
      final resultB = controller.sources.singleWhere((s) => s.source == 'b');
      expect(resultB.failed, isFalse);
      expect(resultB.results.single.id, 'b1');
      // 源A结果原样保留。
      expect(
        controller.sources
            .singleWhere((s) => s.source == 'a')
            .results
            .single
            .id,
        'a1',
      );
      expect(controller.results.length, 2);
    });

    test('站点配置清空后搜索无源，不回退本地订阅', () async {
      final remote = SearchApi(
        FakeTransport(handler: (_, _) async => throw StateError('只读取事件流')),
        Uri.parse(_base),
        eventSource: FixtureEventSource([
          'data: {"type":"start","query":"验收","totalSources":0,"timestamp":1}\n\n'
              'data: {"type":"complete","totalResults":0,"completedSources":0,"timestamp":2}\n\n',
        ]),
      );
      var localReads = 0;
      final coordinator = _coordinator(
        siteApi: remote,
        localSources: () {
          ++localReads;
          return const [];
        },
      );
      addTearDown(coordinator.dispose);
      await coordinator.submit('验收');
      expect(coordinator.outcome, SearchOutcome.noSources);
      expect(coordinator.results, isEmpty);
      expect(localReads, 0);
    });
    test('本地模式不请求站点私有接口，直查订阅源', () async {
      final transport = FakeTransport(
        handler: (request, token) async {
          // 本地源接口路径不是站点 /api/*。
          expect(request.url.host, contains('local-source.example'));
          expect(request.url.queryParameters['wd'], '夜行');
          return ApiResponse(
            statusCode: 200,
            headers: const {'content-type': 'application/json'},
            body: '{"list":[{"vod_id":"9","vod_name":"夜行列车","vod_pic":"https://p.example/9.jpg","vod_year":"2024"}]}',
          );
        },
      );
      final controller = _coordinator(
        localClient: LocalSearchClient(transport),
        localSources: () => const [
          LocalSearchSource(
            key: 'loc1',
            name: '本地源一',
            api: 'https://local-source.example/api.php',
          ),
        ],
      );
      controller.localMode = true;
      await controller.submit('夜行');
      expect(controller.phase, SearchPhase.done);
      expect(controller.outcome, SearchOutcome.none);
      expect(controller.results.single.source, 'loc1');
      expect(controller.results.single.title, '夜行列车');
      // 断言整次搜索没有任何站点私有路径请求。
      expect(
        transport.requests.any((r) => r.url.path.startsWith('/api/')),
        isFalse,
      );
    });

    test('大列表：2000 条结果筛选与排序不失控', () async {
      final events = <SearchEvent>[];
      events.add(const SearchStarted(query: '夜行', totalSources: 1));
      events.add(
        SearchSourceResult(
          source: 'a',
          sourceName: '源A',
          results: List.generate(2000, (index) {
            final year = '${2000 + (index % 25)}';
            return SearchResult(
              id: 'v$index',
              title: index % 2 == 0 ? '夜行列车 $index' : '其他 $index',
              poster: '',
              episodes: List.generate(index % 20, (e) => 'e$e'),
              source: 'a',
              sourceName: '源A',
              year: year,
            );
          }),
        ),
      );
      events.add(
        const SearchCompleted(totalResults: 2000, completedSources: 1),
      );
      final api = SearchApi(
        FakeTransport(
          handler: (request, token) async {
            throw StateError('no transport');
          },
        ),
        Uri.parse(_base),
        eventSource: _ListEventSource(events),
      );
      final controller = _coordinator(siteApi: api);
      await controller.submit('夜行');
      expect(controller.results.length, 2000);

      controller.setTitleFilter('夜行列车');
      expect(controller.results.length, 1000);
      controller.setSort(SearchSort.episodesDesc);
      // 偶数下标（标题含「夜行列车」）的最大集数为 index 1998 → 18 集。
      expect(controller.results.first.episodes.length, 18);
      expect(controller.results.map((r) => r.identity).toSet().length, 1000);
    });
  });
}

/// 每次调用返回一条新的独立流，模拟逐次请求的服务端 SSE。
class _MultiStreamSource implements SearchEventSource {
  _MultiStreamSource(this.sink);

  final List<StreamController<SearchEvent>> sink;

  @override
  Stream<SearchEvent> events(Uri url, Map<String, String> headers) {
    final controller = StreamController<SearchEvent>();
    sink.add(controller);
    return controller.stream;
  }
}

class _ListEventSource implements SearchEventSource {
  _ListEventSource(this.list);

  final List<SearchEvent> list;

  @override
  Stream<SearchEvent> events(Uri url, Map<String, String> headers) =>
      Stream<SearchEvent>.fromIterable(list);
}

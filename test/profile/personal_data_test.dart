import 'package:flutter_test/flutter_test.dart';
import 'package:neweratv/core/network/api_failure.dart';
import 'package:neweratv/core/network/api_transport.dart';
import 'package:neweratv/features/profile/data/personal_api.dart';
import 'package:neweratv/features/profile/data/personal_models.dart';
import 'package:neweratv/features/profile/data/personal_repository.dart';
import 'package:neweratv/features/profile/domain/personal_controller.dart';

import '../support/session_fixtures.dart';

class _Transport implements ApiTransport {
  @override
  Stream<String> sendStream(ApiRequest request, {CancelToken? cancelToken}) =>
      throw UnsupportedError('no stream in test');

  _Transport({this.unauthorized = false, this.responses = const {}});

  final bool unauthorized;
  final Map<String, String> responses;
  final List<ApiRequest> requests = <ApiRequest>[];

  @override
  Future<ApiResponse> send(
    ApiRequest request, {
    CancelToken? cancelToken,
  }) async {
    requests.add(request);
    if (unauthorized) {
      throw ApiException(
        kind: ApiFailureKind.http,
        status: 401,
        message: 'Unauthorized',
        path: request.url.path,
      );
    }
    return ApiResponse(
      statusCode: 200,
      headers: const <String, String>{'content-type': 'application/json'},
      body: request.method == 'GET'
          ? responses[request.url.path] ?? '{}'
          : '{"ok":true}',
    );
  }
}

class _FailingRepository extends InMemoryPersonalRepository {
  @override
  Future<void> save(String spaceKey, PersonalSnapshot snapshot) async {
    throw StateError('磁盘写入失败');
  }
}

class _FailingReadRepository extends InMemoryPersonalRepository {
  @override
  Future<PersonalSnapshot?> load(String spaceKey) async {
    throw StateError('磁盘读取失败');
  }
}

PlayRecordEntry _record(String source, String id, {String title = '同一部片'}) =>
    PlayRecordEntry(
      key: resourceKey(source, id),
      title: title,
      sourceName: source,
      cover: '',
      year: '2024',
      index: 1,
      totalEpisodes: 12,
      playTime: 120,
      totalTime: 2400,
      saveTime: 1700000000000,
      searchTitle: title,
    );

FavoriteEntry _favorite(
  String source,
  String id,
  FavoriteOrigin origin,
) => FavoriteEntry(
  key:
      '${origin == FavoriteOrigin.live ? 'live:' : ''}${resourceKey(source, id)}',
  origin: origin,
  title: '收藏 $id',
  sourceName: source,
  year: '2024',
  cover: '',
  saveTime: 1700000000000,
);

PersonalController _controller(
  PersonalRepository repository, {
  ApiTransport? transport,
  String accountId = 'user-a',
  void Function()? onUnauthorized,
}) => PersonalController(
  repository: repository,
  api: transport == null
      ? null
      : PersonalApi(transport, Uri.parse('https://qa.example')),
  spaceKey: 'site:qa',
  accountId: accountId,
  cookie: 'ntv_session=TOKEN-A; ntv_refresh=refresh-TOKEN-A',
  onUnauthorized: onUnauthorized,
);

void main() {
  test('历史时间持久化，清空按原关键词删除并阻止旧服务器列表回流', () async {
    final repository = InMemoryPersonalRepository();
    final transport = _Transport(
      responses: {'/api/searchhistory': '["甲", "乙", "站点旧词"]'},
    );
    final first = _controller(repository, transport: transport);
    final stamp = DateTime(2026, 12, 24, 8);
    await Future.wait([
      first.addHistory('甲', searchedAt: stamp),
      first.addHistory('乙', searchedAt: stamp),
    ]);
    expect(first.snapshot?.history, ['乙', '甲']);
    final restored = _controller(repository, transport: transport);
    await restored.restore();
    expect(
      restored.snapshot?.historySearchedAt['甲'],
      stamp.millisecondsSinceEpoch,
    );
    await restored.clearHistory();
    await restored.syncFromServer();
    expect(restored.snapshot?.history, ['站点旧词']);
    expect(restored.snapshot?.historySearchedAt, isEmpty);
    await restored.replayPending();
    expect(
      transport.requests
          .where((request) => request.method == 'DELETE')
          .map((request) => request.url.queryParameters['keyword']),
      containsAll(['甲', '乙']),
    );
    first.dispose();
    restored.dispose();
  });

  test('站点搜索历史数组不会中断首页续看记录同步', () async {
    final transport = _Transport(
      responses: {
        '/api/playrecords':
            '{"source+id":{"title":"示例影片","index":2,"play_time":14}}',
        '/api/searchhistory': '["示例影片"]',
      },
    );
    final api = PersonalApi(transport, Uri.parse('https://qa.example'));
    final controller = PersonalController(
      repository: InMemoryPersonalRepository(),
      spaceKey: 'site:qa:viewer',
      accountId: 'viewer',
      api: api,
      cookie: testSessionCookie,
    );
    addTearDown(controller.dispose);
    await controller.syncFromServer();
    expect(controller.loadError, isNull);
    expect(controller.snapshot?.records['source+id']?.index, 2);
    expect(controller.snapshot?.records['source+id']?.playTime, 14);
    expect(controller.snapshot?.history, ['示例影片']);
  });

  group('个人资料库与记录同步', () {
    test('同名跨源记录互不覆盖', () async {
      final controller = _controller(InMemoryPersonalRepository());
      await controller.restore();
      await controller.upsertRecord(_record('source-a', 'id-1'));
      await controller.upsertRecord(_record('source-b', 'id-1'));

      final records = controller.snapshot!.records;
      expect(records.length, 2);
      expect(records[resourceKey('source-a', 'id-1')]?.sourceName, 'source-a');
      expect(records[resourceKey('source-b', 'id-1')]?.sourceName, 'source-b');
      expect(
        controller.pending
            .where((write) => write.operation == 'record.write')
            .length,
        2,
      );
    });

    test('清空点播收藏不删除直播收藏，且不发无键删除', () async {
      final transport = _Transport();
      final controller = _controller(
        InMemoryPersonalRepository(),
        transport: transport,
      );
      await controller.restore();
      await controller.addFavorite(
        _favorite('source-a', 'v1', FavoriteOrigin.vod),
      );
      await controller.addFavorite(
        _favorite('source-a', 'l1', FavoriteOrigin.live),
      );

      expect(await controller.clearFavorites(FavoriteOrigin.vod), isTrue);
      expect(controller.snapshot!.favorites.length, 1);
      expect(
        controller.snapshot!.favorites.values.single.origin,
        FavoriteOrigin.live,
      );

      await controller.replayPending();
      final deletes = transport.requests.where((r) => r.method == 'DELETE');
      expect(deletes, isNotEmpty);
      for (final request in deletes) {
        expect(request.url.queryParameters.containsKey('key'), isTrue);
        expect(request.url.queryParameters['key'], isNotEmpty);
      }
      expect(controller.pending, isEmpty);
    });

    test('写入失败回滚且不产生待同步项', () async {
      final controller = _controller(_FailingRepository());
      await controller.restore();
      expect(
        await controller.upsertRecord(_record('source-a', 'id-1')),
        isFalse,
      );
      expect(controller.snapshot?.records, isNull);
      expect(controller.pending, isEmpty);
      expect(controller.message, contains('已回滚'));
    });

    test('读取错误显示错误态而非空资料库', () async {
      final controller = _controller(_FailingReadRepository());
      await controller.restore();
      expect(controller.loadError, isNotNull);
      expect(controller.snapshot, isNull);
    });

    test('旧资料回读或保存晚于切换时不得覆盖本地空间', () async {
      final repo = InMemoryPersonalRepository();
      final controller = _controller(repo);
      await controller.upsertRecord(_record('a', '1'));
      final oldRead = controller.restore();
      final oldWrite = controller.upsertRecord(_record('a', '2'));
      controller.bind(spaceKey: 'local', accountId: 'local');
      expect(controller.snapshot, isNull);
      await oldRead;
      await oldWrite;
      await controller.restore();
      expect(controller.snapshot, isNull);
      await controller.upsertRecord(_record('b', '3'));
      expect(controller.snapshot!.records.keys, ['b+3']);
      expect(controller.pending, isEmpty);
    });

    test('跨端冲突取消后保留队列，选择服务器时不发送旧进度', () async {
      final transport = _Transport(
        responses: {
          '/api/playrecords':
              '{"a+1":{"index":6,"play_time":851,"save_time":1700000001}}',
        },
      );
      final controller = _controller(
        InMemoryPersonalRepository(),
        transport: transport,
      );
      addTearDown(controller.dispose);
      await controller.upsertRecord(_record('a', '1'));
      await controller.replayPending();
      expect(controller.pending, hasLength(1));
      expect(controller.snapshot!.records['a+1']!.index, 1);
      await controller.replayPending(
        resolve: (_, server) async {
          expect(server.saveTime, 1700000001000);
          return ProgressChoice.server;
        },
      );
      expect(controller.snapshot!.records['a+1']!.playTime, 851);
      expect(controller.pending, isEmpty);
      expect(transport.requests.every((r) => r.method == 'GET'), isTrue);
    });

    test('确认覆盖期间服务端再次更新则拒绝过期确认', () async {
      final responses = {
        '/api/playrecords': '{"a+1":{"index":6,"save_time":1700000001000}}',
      };
      final transport = _Transport(responses: responses);
      final controller = _controller(
        InMemoryPersonalRepository(),
        transport: transport,
      );
      addTearDown(controller.dispose);
      await controller.upsertRecord(_record('a', '1'));
      await controller.replayPending(
        resolve: (_, _) async {
          responses['/api/playrecords'] =
              '{"a+1":{"index":7,"save_time":1700000002000}}';
          return ProgressChoice.local;
        },
      );
      expect(controller.pending, hasLength(1));
      expect(transport.requests.every((r) => r.method == 'GET'), isTrue);
      await controller.replayPending(
        resolve: (_, _) async => ProgressChoice.local,
      );
      expect(transport.requests.last.method, 'POST');
      expect(controller.pending, isEmpty);
    });

    test('换账号后旧账号待同步写入不重放', () async {
      final transport = _Transport();
      final controller = _controller(
        InMemoryPersonalRepository(),
        transport: transport,
      );
      await controller.restore();
      await controller.upsertRecord(_record('source-a', 'id-1'));
      expect(controller.pending.length, 1);

      controller.bind(
        spaceKey: 'site:qa',
        accountId: 'user-b',
        cookie: 'ntv_session=TOKEN-B; ntv_refresh=refresh-TOKEN-B',
      );
      expect(controller.pending, isEmpty);

      await controller.replayPending();
      expect(transport.requests, isEmpty);

      await controller.upsertRecord(_record('source-b', 'id-2'));
      await controller.replayPending();
      expect(transport.requests.map((r) => r.method), ['GET', 'POST']);
      expect(
        transport.requests.every(
          (r) =>
              r.url.path == '/api/playrecords' &&
              r.headers['Cookie'] ==
                  'ntv_session=TOKEN-B; ntv_refresh=refresh-TOKEN-B',
        ),
        isTrue,
      );
    });

    test('同步返回 401 时丢弃待同步并触发会话失效回调', () async {
      var unauthorizedCalls = 0;
      final transport = _Transport(unauthorized: true);
      final controller = _controller(
        InMemoryPersonalRepository(),
        transport: transport,
        onUnauthorized: () => unauthorizedCalls++,
      );
      await controller.restore();
      await controller.upsertRecord(_record('source-a', 'id-1'));

      await controller.syncFromServer();
      expect(unauthorizedCalls, 1);
      expect(controller.pending, isEmpty);
      expect(controller.message, contains('登录状态已失效'));
    });

    test('搜索历史仅在明确提交时写入并去重', () async {
      final controller = _controller(InMemoryPersonalRepository());
      await controller.restore();
      await controller.addHistory('  片名  ');
      await controller.addHistory('片名');
      expect(controller.snapshot!.history, <String>['片名']);
      expect(
        controller.pending
            .where((write) => write.operation == 'history.write')
            .length,
        2,
      );
    });
  });
}

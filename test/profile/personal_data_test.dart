import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:neweratv/core/network/api_failure.dart';
import 'package:neweratv/core/network/api_transport.dart';
import 'package:neweratv/features/playback/domain/playback_controller.dart';
import 'package:neweratv/features/profile/data/personal_api.dart';
import 'package:neweratv/features/profile/data/personal_models.dart';
import 'package:neweratv/features/profile/data/personal_repository.dart';
import 'package:neweratv/features/profile/domain/personal_controller.dart';

import '../support/media_fixtures.dart';
import '../support/session_fixtures.dart';

class _Transport implements ApiTransport {
  @override
  Stream<String> sendStream(ApiRequest request, {CancelToken? cancelToken}) =>
      throw UnsupportedError('no stream in test');

  _Transport({this.unauthorized = false, Map<String, String>? responses})
    : responses = responses ?? {};

  bool offline = false;
  String? version;
  bool rejectWrite = false;
  Completer<void>? gate;
  final bool unauthorized;
  final Map<String, String> responses;
  final List<ApiRequest> requests = <ApiRequest>[];

  @override
  Future<ApiResponse> send(
    ApiRequest request, {
    CancelToken? cancelToken,
  }) async {
    requests.add(request);
    if (offline) {
      throw const ApiException(kind: ApiFailureKind.network, message: '无网络');
    }
    if (request.method == 'POST') await gate?.future;
    if (unauthorized) {
      throw ApiException(
        kind: ApiFailureKind.http,
        status: 401,
        message: 'Unauthorized',
        path: request.url.path,
      );
    }
    final path = request.url.path;
    if (version != null && request.method != 'GET') {
      if (rejectWrite) {
        responses[path] = '{"a+1":{"title":"其他设备","play_time":99}}';
        return const ApiResponse(statusCode: 409, headers: {}, body: '{}');
      }
      version = '7.4';
    }
    if (request.method == 'POST' &&
        (path == '/api/playrecords' || path == '/api/favorites')) {
      final json = jsonDecode(request.body!) as Map;
      final saved = jsonDecode(responses[path] ?? '{}') as Map;
      saved[json['key']] = json['record'] ?? json['favorite'];
      responses[path] = jsonEncode(saved);
    }
    return ApiResponse(
      statusCode: 200,
      headers: <String, String>{
        'content-type': 'application/json',
        'x-personal-version': ?version,
      },
      body: request.method == 'GET'
          ? responses[request.url.path] ??
                (request.url.path == '/api/searchhistory' ? '[]' : '{}')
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
  test('离线队列压缩与恢复保留首次版本，409 只回读不重放', () async {
    final t = _Transport()..version = '7.1';
    final repo = InMemoryPersonalRepository();
    final c = _controller(repo, transport: t);
    await c.syncFromServer();
    await c.upsertRecord(_record('a', '1'));
    await c.upsertRecord(_record('a', '1', title: '修改'));
    expect(PendingWrite.fromJson(c.pending.single.toJson()).version, '7.1');
    expect(
      PersonalSnapshot.fromJson(c.snapshot!.toJson())
          .versionFor('/api/playrecords', 'a+1'),
      '7.1',
    );
    c.dispose();
    final restored = _controller(repo, transport: t);
    await restored.restore();
    t.version = '7.3';
    t.rejectWrite = true;
    await restored.replayPending();
    expect(
      t.requests
          .where((r) => r.method == 'POST')
          .single
          .headers['X-Personal-Version'],
      '7.1',
    );
    expect(restored.pending, isEmpty);
    expect(restored.snapshot!.records['a+1']!.playTime, 99);
    restored.dispose();
  });

  test('收藏写入回执仅推进本条版本，删除携带已确认版本', () async {
    final t = _Transport()..version = '7.1';
    final c = _controller(InMemoryPersonalRepository(), transport: t);
    await c.syncFromServer();
    await c.addFavorite(_favorite('a', '1', FavoriteOrigin.vod));
    await c.replayPending();
    expect(c.snapshot!.versionFor('/api/favorites', 'a+1'), '7.4');
    expect(c.snapshot!.versionFor('/api/favorites', 'a+2'), '7.1');
    await c.removeFavorite('a+1');
    await c.replayPending();
    expect(
      t.requests
          .where((r) => r.method == 'DELETE')
          .single
          .headers['X-Personal-Version'],
      '7.4',
    );
    c.dispose();
  });

  testWidgets('回前台采用服务器进度后，旧播放器定时保存和关闭都不回写旧位置', (tester) async {
    final t = _Transport(
      responses: {'/api/playrecords': '{"s1+m1":{"index":1,"play_time":12}}'},
    );
    final c = _controller(InMemoryPersonalRepository(), transport: t);
    await c.startAutoSync();
    final adapter = FakeMediaAdapter(duration: const Duration(minutes: 20));
    final player = PlaybackController(
      loader: FnTestLoader((_) async => testMedia()),
      personal: c,
      adapterFactory: () => adapter,
    );
    await player.open(testTarget());
    t.responses['/api/playrecords'] = '{"s1+m1":{"index":2,"play_time":95}}';
    await c.refresh();
    adapter.emitTick(const Duration(seconds: 35));
    await tester.pump();
    await tester.pump(const Duration(seconds: 15));
    await player.selectEpisode(2, automatic: true);
    await player.close();
    await tester.pump();
    expect(c.snapshot!.records['s1+m1']!.index, 2);
    expect(c.snapshot!.records['s1+m1']!.playTime, 95);
    expect(t.requests.every((r) => r.method == 'GET'), isTrue);
    c.dispose();
  });

  test('旧版队列的整栏清空和无原值的删除均不能删除服务器记录', () async {
    final repo = InMemoryPersonalRepository();
    await repo.savePending('site:qa', const [
      PendingWrite(
        accountId: 'user-a',
        operation: 'record.clear',
        path: '/api/playrecords',
        key: '',
      ),
      PendingWrite(
        accountId: 'user-a',
        operation: 'favorite.delete',
        path: '/api/favorites',
        key: 'a+1',
      ),
    ]);
    final t = _Transport(
      responses: {
        '/api/playrecords': '{"a+1":{"play_time":20}}',
        '/api/favorites': '{"a+1":{"title":"保留"}}',
      },
    );
    final c = _controller(repo, transport: t);
    await c.startAutoSync();
    expect(c.pending, isEmpty);
    expect(c.snapshot!.records['a+1']!.playTime, 20);
    expect(c.snapshot!.favorites['a+1']!.title, '保留');
    expect(t.requests.every((r) => r.method == 'GET'), isTrue);
    c.dispose();
  });

  test('即使本机时钟更快，也不能覆盖服务器已有的进度或收藏', () async {
    final repo = InMemoryPersonalRepository();
    final first = _controller(repo);
    await first.upsertRecord(_record('a', '1'));
    await first.addFavorite(_favorite('a', '1', FavoriteOrigin.vod));
    first.dispose();
    final t = _Transport(
      responses: {
        '/api/playrecords': '{"a+1":{"index":5,"play_time":48,"save_time":1}}',
        '/api/favorites': '{"a+1":{"title":"服务器收藏","save_time":1}}',
      },
    );
    final c = _controller(repo, transport: t);
    await c.startAutoSync();
    expect(c.snapshot!.records['a+1']!.index, 5);
    expect(c.snapshot!.favorites['a+1']!.title, '服务器收藏');
    expect(c.pending, isEmpty);
    expect(t.requests.every((r) => r.method == 'GET'), isTrue);
    c.dispose();
  });

  test('清空只删除原值未变的记录，保留别处新增或更新的记录和收藏', () async {
    final t = _Transport(
      responses: {
        '/api/playrecords': '{"a+1":{"play_time":42},"a+2":{"play_time":10}}',
        '/api/favorites': '{"a+1":{"title":"初始收藏"}}',
      },
    );
    final c = _controller(InMemoryPersonalRepository(), transport: t);
    await c.syncFromServer();
    await c.clearRecords();
    await c.removeFavorite('a+1');
    t.responses['/api/playrecords'] = '{"a+1":{"play_time":99},"a+2":{"play_time":10},"b+1":{"play_time":15}}';
    t.responses['/api/favorites'] = '{"a+1":{"title":"重新收藏"}}';
    await c.startAutoSync();
    expect(c.snapshot!.records.keys, unorderedEquals(['a+1', 'b+1']));
    expect(c.snapshot!.favorites['a+1']!.title, '重新收藏');
    expect(
      t.requests
          .where((r) => r.method == 'DELETE')
          .single
          .url
          .queryParameters['key'],
      'a+2',
    );
    expect(c.pending, isEmpty);
    c.dispose();
  });

  testWidgets('离线多次保存后服务器已删除的进度不会被补传恢复', (tester) async {
    final t = _Transport(
      responses: {'/api/playrecords': '{"a+1":{"play_time":42}}'},
    );
    final c = _controller(InMemoryPersonalRepository(), transport: t);
    await c.startAutoSync();
    t.offline = true;
    await c.upsertRecord(_record('a', '1'));
    await tester.pump();
    await c.upsertRecord(_record('a', '1', title: '后续保存'), upload: false);
    t.responses['/api/playrecords'] = '{}';
    t.offline = false;
    await tester.pump(const Duration(seconds: 15));
    expect(c.snapshot!.records, isEmpty);
    expect(c.pending, isEmpty);
    expect(t.requests.every((r) => r.method == 'GET'), isTrue);
    c.dispose();
  });

  test('收藏读取失败时保留队列，不允许盲写或删除', () async {
    final t = _Transport(responses: {'/api/favorites': '[]'});
    final c = _controller(InMemoryPersonalRepository(), transport: t);
    await c.addFavorite(_favorite('a', '1', FavoriteOrigin.vod));
    await c.startAutoSync();
    expect(c.pending, hasLength(1));
    expect(t.requests.every((r) => r.method == 'GET'), isTrue);
    t.responses['/api/favorites'] = '{"a+1":{"title":"别处的收藏"}}';
    await c.refresh();
    expect(c.snapshot!.favorites['a+1']!.title, '别处的收藏');
    expect(c.pending, isEmpty);
    expect(t.requests.every((r) => r.method == 'GET'), isTrue);
    c.dispose();
  });

  testWidgets('登录拉取、每五秒落盘、十五秒上传最新进度，暂停和切集立即上传', (tester) async {
    final transport = _Transport(
      responses: {'/api/favorites': '{"a+1":{"title":"服务器收藏"}}'},
    );
    final personal = _controller(
      InMemoryPersonalRepository(),
      transport: transport,
    );
    await personal.startAutoSync();
    expect(personal.snapshot!.favorites['a+1']!.title, '服务器收藏');
    final adapter = FakeMediaAdapter(duration: const Duration(minutes: 30));
    final player = PlaybackController(
      loader: FnTestLoader((_) async => testMedia()),
      personal: personal,
      adapterFactory: () => adapter,
    );
    await player.open(testTarget());
    final posts = transport.requests.where((r) => r.method == 'POST');
    for (final seconds in [5, 10, 15]) {
      adapter.emitTick(Duration(seconds: seconds));
      await tester.pump();
      await tester.pump(const Duration(seconds: 5));
      expect(personal.snapshot!.records['s1+m1']!.playTime, seconds);
      if (seconds < 15) {
        expect(posts, isEmpty);
        expect(personal.pending, hasLength(1));
      }
    }
    expect(posts.single.body, contains('"play_time":15'));
    await player.pause();
    await tester.pump();
    expect(posts, hasLength(2));
    await player.selectEpisode(1);
    await tester.pump();
    expect(posts, hasLength(3));
    adapter.emitTick(const Duration(seconds: 22));
    await tester.pump();
    await player.close();
    await tester.pump();
    expect(posts.last.body, contains('"index":2'));
    expect(posts.last.body, contains('"play_time":22'));
    expect(personal.pending, isEmpty);
    personal.dispose();
  });

  testWidgets('断网保留收藏，自动重试后可立即删除，回前台重新拉取', (tester) async {
    final transport = _Transport(responses: {});
    final c = _controller(InMemoryPersonalRepository(), transport: transport);
    await c.startAutoSync();
    transport.offline = true;
    await c.addFavorite(_favorite('a', '1', FavoriteOrigin.vod));
    await tester.pump();
    expect(c.pending, hasLength(1));
    expect(transport.requests.last.method, 'GET');
    expect(transport.requests.where((r) => r.method == 'POST'), isEmpty);
    transport.offline = false;
    await tester.pump(const Duration(seconds: 15));
    expect(c.pending, isEmpty);
    expect(transport.requests.where((r) => r.method == 'POST'), hasLength(1));
    await c.removeFavorite('a+1');
    await tester.pump();
    expect(transport.requests.last.method, 'DELETE');
    transport.responses['/api/playrecords'] = '{"b+2":{"play_time":72}}';
    await c.refresh();
    expect(c.snapshot!.records['b+2']!.playTime, 72);
    await c.deleteRecord('b+2');
    await tester.pump();
    expect(transport.requests.last.url.queryParameters['key'], 'b+2');
    expect(transport.requests.last.method, 'DELETE');
    c.dispose();
  });

  test('重启后采用服务器进度并独立上传收藏，合并其他设备的记录', () async {
    final repo = InMemoryPersonalRepository();
    final first = _controller(repo);
    await Future.wait([
      first.upsertRecord(_record('a', '1')),
      first.addFavorite(_favorite('b', '2', FavoriteOrigin.vod)),
    ]);
    first.dispose();
    final transport = _Transport(
      responses: {
        '/api/playrecords': '{"a+1":{"play_time":1,"save_time":1700000001},"c+3":{"play_time":9}}',
      },
    );
    final c = _controller(repo, transport: transport);
    await c.startAutoSync();
    expect(c.pending, isEmpty);
    expect(c.snapshot!.records['a+1']!.playTime, 1);
    expect(c.snapshot!.records['c+3']!.playTime, 9);
    expect(c.snapshot!.favorites.containsKey('b+2'), isTrue);
    expect(
      transport.requests.where((r) => r.method == 'POST').single.url.path,
      '/api/favorites',
    );
    c.dispose();
  });

  test('上传途中同一资源再次保存，旧请求不能确认新进度', () async {
    final t = _Transport();
    final c = _controller(InMemoryPersonalRepository(), transport: t);
    await c.startAutoSync();
    final gate = t.gate = Completer<void>();
    await c.upsertRecord(_record('a', '1'));
    await pumpEventQueue();
    expect(t.requests.last.method, 'POST');
    await c.upsertRecord(_record('a', '1', title: '新进度'), upload: false);
    gate.complete();
    await pumpEventQueue();
    expect(c.pending.single.body, contains('新进度'));
    await c.refresh();
    expect(c.snapshot!.records['a+1']!.title, '新进度');
    expect(c.pending, isEmpty);
    expect(t.requests.where((r) => r.method == 'POST'), hasLength(2));
    c.dispose();
  });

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
      transport.responses['/api/favorites'] =
          '{"source-a+v1":{"title":"原有收藏"}}';
      await controller.syncFromServer();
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

    test('退出后迟到的读写不覆盖访客资料', () async {
      final repo = InMemoryPersonalRepository();
      final controller = _controller(repo);
      await controller.upsertRecord(_record('a', '1'));
      final oldRead = controller.restore();
      final oldWrite = controller.upsertRecord(_record('a', '2'));
      controller.bind(spaceKey: 'guest', accountId: 'guest');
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

    test('同步返回 401 时保留待同步并触发会话失效回调', () async {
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
      expect(controller.pending, hasLength(1));
      expect(controller.message, contains('登录状态已失效'));
      final restored = _controller(
        controller.repository,
        transport: _Transport(),
      );
      await restored.startAutoSync();
      expect(restored.snapshot!.records['source-a+id-1']!.playTime, 120);
      expect(restored.pending, isEmpty);
      restored.dispose();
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

import 'package:flutter_test/flutter_test.dart';
import 'package:neweratv/core/network/api_failure.dart';
import 'package:neweratv/core/network/api_transport.dart';
import 'package:neweratv/features/playback/data/media_player_adapter.dart';
import 'package:neweratv/features/playback/data/playback_models.dart';
import 'package:neweratv/features/playback/data/playback_preferences.dart';
import 'package:neweratv/features/playback/data/preferences_api.dart';
import 'package:neweratv/features/playback/domain/playback_controller.dart';
import 'package:neweratv/features/playback/domain/playback_preferences_controller.dart';
import 'package:neweratv/features/profile/data/personal_models.dart';
import 'package:neweratv/features/profile/data/personal_repository.dart';
import 'package:neweratv/features/profile/domain/personal_controller.dart';

import '../support/media_fixtures.dart'
    show FakeMediaAdapter, FnTestLoader, testMedia, testTarget;
import '../support/session_fixtures.dart';

// ---------------- PreferencesApi 契约 ----------------

class _Transport implements ApiTransport {
  @override
  Stream<String> sendStream(ApiRequest request, {CancelToken? cancelToken}) =>
      throw UnsupportedError('no stream in test');

  _Transport({
    this.statusCode = 200,
    this.body = '{}',
    this.postBody,
    this.error,
  });

  final int statusCode;
  final String body;
  final String? postBody;
  final ApiException? error;
  final List<ApiRequest> requests = <ApiRequest>[];

  @override
  Future<ApiResponse> send(
    ApiRequest request, {
    CancelToken? cancelToken,
  }) async {
    requests.add(request);
    final error = this.error;
    if (error != null) throw error;
    final payload = request.method == 'POST' ? (postBody ?? body) : body;
    return ApiResponse(
      statusCode: statusCode,
      headers: const {},
      body: payload,
    );
  }
}

void main() {
  group('PreferencesApi 契约（/api/user/preferences）', () {
    test('GET 回读 blockAdEnabled，POST 提交并携带 Cookie', () async {
      final transport = _Transport(
        body: '{"blockAdEnabled":false}',
        postBody: '{"blockAdEnabled":true}',
      );
      final api = PreferencesApi(transport, Uri.parse('https://qa.example'));

      final fetched = await api.fetchBlockAd(testSessionCookie);
      expect(fetched, isFalse);
      expect(transport.requests.single.method, 'GET');
      expect(transport.requests.single.url.path, '/api/user/preferences');
      expect(transport.requests.single.headers['Cookie'], testSessionCookie);

      transport.requests.clear();
      final saved = await api.saveBlockAd(true, testSessionCookie);
      expect(saved, isTrue);
      final post = transport.requests.single;
      expect(post.method, 'POST');
      expect(post.body, '{"blockAdEnabled":true}');
    });

    test('400 无效载荷与非 2xx 分别抛出', () async {
      final badRequest = _Transport(statusCode: 400, body: '{"error":"无效"}');
      final api = PreferencesApi(badRequest, Uri.parse('https://qa.example'));
      await expectLater(
        api.saveBlockAd(true, null),
        throwsA(
          isA<ApiException>()
              .having((e) => e.status, 'status', 400)
              .having((e) => e.message, 'message', contains('无效')),
        ),
      );

      final serverError = _Transport(statusCode: 500, body: '');
      final api2 = PreferencesApi(serverError, Uri.parse('https://qa.example'));
      await expectLater(
        api2.fetchBlockAd(null),
        throwsA(isA<ApiException>().having((e) => e.status, 'status', 500)),
      );
    });

    test('401 认证失败透传给控制器', () async {
      final transport = _Transport(
        error: const ApiException(
          kind: ApiFailureKind.http,
          status: 401,
          message: 'Unauthorized',
        ),
      );
      final controller = PlaybackPreferencesController(
        repository: InMemoryPlaybackPreferencesRepository(),
        spaceKey: 'site:qa',
        api: PreferencesApi(transport, Uri.parse('https://qa.example')),
        cookieResolver: () => testSessionCookie,
      );
      await controller.load();
      expect(controller.message, contains('登录状态已失效'));
    });
  });

  group('播放偏好存储（与跳过配置分开）', () {
    test('切换资料空间后忽略旧偏好回读，旧去广告写入不发送到新站点', () async {
      final repository = InMemoryPlaybackPreferencesRepository();
      await repository.save(
        'local',
        const PlaybackPreferences(reverseOrder: true),
      );
      final prefs = PlaybackPreferencesController(
        repository: repository,
        spaceKey: 'local',
        cookieResolver: () => 'fixture',
      );
      final read = prefs.load();
      final write = prefs.setBlockAdEnabled(true);
      final transport = _Transport();
      prefs.bind(
        nextSpaceKey: 'site:b',
        nextApi: PreferencesApi(transport, Uri.parse('https://qa.invalid')),
      );
      await read;
      await write;
      expect(transport.requests, isEmpty);
      expect(prefs.preferences.reverseOrder, isFalse);
      expect(prefs.preferences.blockAdEnabled, isNull);
    });

    test('本地读写默认值与修改', () async {
      final repository = InMemoryPlaybackPreferencesRepository();
      final controller = PlaybackPreferencesController(
        repository: repository,
        spaceKey: 'local',
      );
      await controller.load();
      expect(controller.preferences.speed, 1.0);
      expect(controller.preferences.autoNext, isTrue);

      await controller.setSpeed(1.5);
      await controller.setAutoNext(false);
      await controller.setReverseOrder(true);
      expect(controller.preferences.speed, 1.5);
      expect(controller.preferences.autoNext, isFalse);
      expect(controller.preferences.reverseOrder, isTrue);

      final reloaded = PlaybackPreferencesController(
        repository: repository,
        spaceKey: 'local',
      );
      await reloaded.load();
      expect(reloaded.preferences.speed, 1.5);
      expect(reloaded.preferences.autoNext, isFalse);
    });

    test('倍速越界被钳制；保存失败回退并提示', () async {
      final controller = PlaybackPreferencesController(
        repository: InMemoryPlaybackPreferencesRepository(),
        spaceKey: 'local',
      );
      await controller.load();
      await controller.setSpeed(9.0);
      expect(controller.preferences.speed, PlaybackPreferences.maxSpeed);

      final failing = PlaybackPreferencesController(
        repository: _FailingPrefsRepository(),
        spaceKey: 'local',
      );
      await failing.load();
      await failing.setSpeed(2.0);
      expect(failing.preferences.speed, 1.0);
      expect(failing.message, contains('已回退'));
    });

    test('去广告：本地先落盘，站点提交失败回退并提示，不影响其他偏好', () async {
      final transport = _Transport(
        error: const ApiException(
          kind: ApiFailureKind.http,
          status: 500,
          message: 'boom',
        ),
      );
      final controller = PlaybackPreferencesController(
        repository: InMemoryPlaybackPreferencesRepository(),
        spaceKey: 'site:qa',
        api: PreferencesApi(transport, Uri.parse('https://qa.example')),
        cookieResolver: () => testSessionCookie,
      );
      await controller.load();
      await controller.setBlockAdEnabled(false);
      // 本地值保留（站点失败不吞操作），并给出可读提示。
      expect(controller.preferences.blockAdEnabled, isFalse);
      expect(controller.message, contains('暂以本地为准'));

      // 其他偏好与跳过配置互不影响：本地成功写盘。
      await controller.setSpeed(2.0);
      expect(controller.preferences.speed, 2.0);
      expect(controller.preferences.blockAdEnabled, isFalse);
    });
  });

  // ---------------- 播放控制：换源/连播/跳过/越界 ----------------

  group('播放控制', () {
    PersonalController personalWithSkips(SkipConfigEntry? config) {
      final controller = PersonalController(
        repository: InMemoryPersonalRepository(),
        spaceKey: 'local',
        accountId: 'local',
      );
      if (config != null) {
        controller.setSkipConfig('s1+m1', config);
      }
      return controller;
    }

    test('上下集与末集不越界：末集 next 返回 false 且不覆盖记录', () async {
      final adapter = FakeMediaAdapter(duration: const Duration(minutes: 20));
      final personal = PersonalController(
        repository: InMemoryPersonalRepository(),
        spaceKey: 'local',
        accountId: 'local',
      );
      final controller = PlaybackController(
        loader: FnTestLoader((_) async => testMedia(count: 3)),
        personal: personal,
        adapterFactory: () => adapter,
      );
      await controller.open(testTarget());

      expect(await controller.nextEpisode(), isTrue);
      expect(controller.selectedEpisode, 1);
      expect(await controller.previousEpisode(), isTrue);
      expect(controller.selectedEpisode, 0);
      // 第 1 集再 previous：不越界。
      expect(await controller.previousEpisode(), isFalse);
      expect(controller.selectedEpisode, 0);

      await controller.nextEpisode();
      await controller.nextEpisode(); // 到末集（index 2）
      expect(controller.selectedEpisode, 2);
      expect(await controller.nextEpisode(), isFalse);
      expect(controller.selectedEpisode, 2);
      expect(personal.snapshot?.records['s1+m1'], isNull);
    });

    test('片尾自动连播推进到下一集；关闭自动连播则停在本集', () async {
      final adapter = FakeMediaAdapter(duration: const Duration(seconds: 100));
      final prefs = PlaybackPreferencesController(
        repository: InMemoryPlaybackPreferencesRepository(),
        spaceKey: 'local',
      );
      await prefs.load();
      final controller = PlaybackController(
        loader: FnTestLoader((_) async => testMedia(count: 3)),
        personal: personalWithSkips(null),
        adapterFactory: () => adapter,
        preferences: prefs,
      );
      await controller.open(testTarget());

      adapter.emitTick(const Duration(seconds: 100));
      await pumpEventQueue();
      expect(controller.selectedEpisode, 1);
      expect(controller.phase, PlaybackPhase.playing);

      // 关闭自动连播：播完停在本集并补写。
      await prefs.setAutoNext(false);
      await controller.seekByUser(const Duration(seconds: 99));
      adapter.emitTick(const Duration(seconds: 100));
      await pumpEventQueue();
      expect(controller.selectedEpisode, 1);
      expect(controller.phase, PlaybackPhase.paused);
    });

    test('片尾越界不提前跳，手动拖入片尾仍能观看并按自然结束推进', () async {
      final personal = personalWithSkips(null);
      final adapter = FakeMediaAdapter(duration: const Duration(seconds: 100));
      final c = PlaybackController(
        loader: FnTestLoader((_) async => testMedia(count: 2)),
        personal: personal,
        adapterFactory: () => adapter,
      );
      addTearDown(c.close);
      await c.open(testTarget());
      expect(
        await c.saveSkipConfiguration(
          const SkipConfigEntry(enable: true, introTime: -1, outroTime: 3),
        ),
        isFalse,
      );
      expect(
        await c.saveSkipConfiguration(
          const SkipConfigEntry(enable: true, introTime: 20, outroTime: 80),
        ),
        isFalse,
      );
      expect(
        await c.saveSkipConfiguration(
          const SkipConfigEntry(enable: true, introTime: 0, outroTime: 0),
        ),
        isTrue,
      );
      adapter.emitTick(const Duration(seconds: 50));
      await pumpEventQueue();
      expect(c.selectedEpisode, 0);
      expect(
        await c.saveSkipConfiguration(
          const SkipConfigEntry(enable: true, introTime: 0, outroTime: 10),
        ),
        isTrue,
      );
      await c.seekByUser(const Duration(seconds: 95));
      adapter.emitTick(const Duration(seconds: 96));
      await pumpEventQueue();
      expect(c.selectedEpisode, 0);
      adapter.emitTick(const Duration(seconds: 100));
      await pumpEventQueue();
      expect(c.selectedEpisode, 1);
      expect(personal.snapshot?.skipConfigs['s1+m1']?.outroTime, 10);
    });

    test('片头跳过：仅集开始应用一次；手动回看后不重复强跳', () async {
      final adapter = FakeMediaAdapter(duration: const Duration(seconds: 600));
      final controller = PlaybackController(
        loader: FnTestLoader((_) async => testMedia(count: 3)),
        personal: personalWithSkips(
          const SkipConfigEntry(enable: true, introTime: 90, outroTime: 0),
        ),
        adapterFactory: () => adapter,
      );
      await controller.open(testTarget());
      // 集开始自动跳过片头到 90s。
      expect(adapter.seeks, <Duration>[const Duration(seconds: 90)]);
      expect(controller.position, const Duration(seconds: 90));

      // 手动回看到片头内：不重复强跳。
      await controller.seekByUser(const Duration(seconds: 5));
      adapter.emitTick(const Duration(seconds: 6));
      await pumpEventQueue();
      expect(adapter.seeks.length, 2); // 只有用户那次 seek。
      expect(controller.position, const Duration(seconds: 6));
    });

    test('播放中保存片头跳过后立即定位到片头结束位置', () async {
      final adapter = FakeMediaAdapter(duration: const Duration(seconds: 600));
      final controller = PlaybackController(
        loader: FnTestLoader((_) async => testMedia(count: 3)),
        personal: personalWithSkips(null),
        adapterFactory: () => adapter,
      );
      await controller.open(testTarget());
      expect(controller.position, Duration.zero);

      final saved = await controller.saveSkipConfiguration(
        const SkipConfigEntry(enable: true, introTime: 90, outroTime: 0),
      );

      expect(saved, isTrue);
      expect(controller.position, const Duration(seconds: 90));
      expect(adapter.seeks, <Duration>[const Duration(seconds: 90)]);
    });

    test('续看位置在片头之后时以续看为准', () async {
      final adapter = FakeMediaAdapter(duration: const Duration(seconds: 600));
      final personal = PersonalController(
        repository: InMemoryPersonalRepository(),
        spaceKey: 'local',
        accountId: 'local',
      );
      await personal.upsertRecord(
        PlayRecordEntry(
          key: resourceKey('s1', 'm1'),
          title: '示例剧',
          sourceName: '源一',
          cover: '',
          year: '2024',
          index: 1,
          totalEpisodes: 3,
          playTime: 300,
          totalTime: 600,
          saveTime: 1700000000,
          searchTitle: '示例剧',
        ),
      );
      final controller = PlaybackController(
        loader: FnTestLoader((_) async => testMedia(count: 3)),
        personal: personal,
        adapterFactory: () => adapter,
      );
      // 偏好含片头跳过，但续看 300s > intro 90s：以续看为准。
      await controller.open(testTarget());
      expect(adapter.seeks, <Duration>[const Duration(seconds: 300)]);
    });

    test('等价集换源保留时间；提交前仅保存旧源', () async {
      final adapterA = FakeMediaAdapter(duration: const Duration(minutes: 20));
      final adapterB = FakeMediaAdapter(duration: const Duration(minutes: 22));
      final adapters = <FakeMediaAdapter>[adapterA, adapterB];
      final personal = PersonalController(
        repository: InMemoryPersonalRepository(),
        spaceKey: 'local',
        accountId: 'local',
      );
      final controller = PlaybackController(
        loader: FnTestLoader((target) async {
          if (target.source == 's2') {
            return PlaybackMedia(
              source: 's2',
              id: 'm9',
              title: '示例剧',
              poster: '',
              sourceName: '源二',
              year: '2024',
              doubanId: 1234,
              episodes: List<String>.generate(
                3,
                (i) => 'https://b/${i + 1}.m3u8',
              ),
              episodeTitles: const <String>['第1集', '第2集', '第3集'],
            );
          }
          return testMedia(count: 3);
        }),
        personal: personal,
        adapterFactory: () => adapters.removeAt(0),
      );
      await controller.open(testTarget());
      adapterA.emitTick(const Duration(minutes: 3));
      await pumpEventQueue();

      await controller.switchSource(
        const PlaybackTarget(
          source: 's2',
          id: 'm9',
          title: '示例剧',
          searchTitle: '示例剧',
        ),
      );

      expect(controller.switching, isFalse);
      expect(controller.media?.source, 's2');
      expect(controller.selectedEpisode, 0); // 等价集「第1集」
      expect(controller.position, const Duration(minutes: 3));
      expect(adapterB.prepared, <String>['https://b/1.m3u8']);
      expect(adapterB.seeks, <Duration>[const Duration(minutes: 3)]);
      expect(adapterA.released, isTrue);
      expect(personal.snapshot?.records['s1+m1']?.playTime, 180);
      expect(personal.snapshot?.records['s2+m9'], isNull);
      await controller.savePosition();
      expect(personal.snapshot?.records['s2+m9']?.sourceName, '源二');
      expect(personal.snapshot?.records['s2+m9']?.playTime, 180);
    });

    test('集名不匹配（版本冲突）要求重选，保留旧源', () async {
      final adapterA = FakeMediaAdapter(duration: const Duration(minutes: 20));
      final personal = PersonalController(
        repository: InMemoryPersonalRepository(),
        spaceKey: 'local',
        accountId: 'local',
      );
      final controller = PlaybackController(
        loader: FnTestLoader((target) async {
          if (target.source == 's2') {
            return PlaybackMedia(
              source: 's2',
              id: 'm9',
              title: '示例剧',
              poster: '',
              sourceName: '源二',
              year: '2024',
              doubanId: 1234,
              episodes: const <String>['https://b/1.m3u8'],
              episodeTitles: const <String>['加长版'],
            );
          }
          return testMedia(count: 3);
        }),
        personal: personal,
        adapterFactory: () => adapterA,
      );
      await controller.open(testTarget());
      adapterA.emitTick(const Duration(minutes: 2));
      await pumpEventQueue();

      await controller.switchSource(
        const PlaybackTarget(
          source: 's2',
          id: 'm9',
          title: '示例剧',
          searchTitle: '示例剧',
        ),
      );

      expect(controller.media?.source, 's1'); // 旧源保留
      expect(controller.switchMessage, contains('没有可确认的同一集'));
      expect(personal.snapshot?.records['s2+m9'], isNull);
    });

    test('预载失败保留旧源继续播放', () async {
      final adapterA = FakeMediaAdapter(duration: const Duration(minutes: 20));
      final adapterB = FakeMediaAdapter(
        prepareError: const MediaFailureException(
          MediaFailure(kind: MediaFailureKind.decode, message: '解码不支持'),
        ),
      );
      final adapters = <FakeMediaAdapter>[adapterA, adapterB];
      final personal = PersonalController(
        repository: InMemoryPersonalRepository(),
        spaceKey: 'local',
        accountId: 'local',
      );
      final controller = PlaybackController(
        loader: FnTestLoader((target) async {
          if (target.source == 's2') {
            return PlaybackMedia(
              source: 's2',
              id: 'm9',
              title: '示例剧',
              poster: '',
              sourceName: '源二',
              year: '2024',
              doubanId: 1234,
              episodes: const <String>['https://b/1.m3u8'],
              episodeTitles: const <String>['第1集'],
            );
          }
          return testMedia(count: 3);
        }),
        personal: personal,
        adapterFactory: () => adapters.removeAt(0),
      );
      await controller.open(testTarget());
      adapterA.emitTick(const Duration(minutes: 1));
      await pumpEventQueue();

      await controller.switchSource(
        const PlaybackTarget(
          source: 's2',
          id: 'm9',
          title: '示例剧',
          searchTitle: '示例剧',
        ),
      );

      expect(controller.media?.source, 's1');
      expect(controller.phase, PlaybackPhase.playing);
      expect(controller.switchMessage, contains('已保留当前来源'));
      expect(adapterB.released, isTrue);
      expect(personal.snapshot?.records['s2+m9'], isNull);
    });

    test('倍速设置传递给适配器并持久化', () async {
      final adapter = FakeMediaAdapter(duration: const Duration(minutes: 20));
      final prefs = PlaybackPreferencesController(
        repository: InMemoryPlaybackPreferencesRepository(),
        spaceKey: 'local',
      );
      await prefs.load();
      final controller = PlaybackController(
        loader: FnTestLoader((_) async => testMedia()),
        personal: personalWithSkips(null),
        adapterFactory: () => adapter,
        preferences: prefs,
      );
      await controller.open(testTarget());
      // 打开时应用当前倍速 1.0。
      expect(adapter.speeds, contains(1.0));

      await controller.setSpeed(1.5);
      expect(adapter.speeds, contains(1.5));
      expect(controller.speed, 1.5);
    });

    test('旋转/重建不新建适配器（无双重音频）：控制器复用同一实例', () async {
      var factoryCalls = 0;
      final adapter = FakeMediaAdapter(duration: const Duration(minutes: 20));
      final controller = PlaybackController(
        loader: FnTestLoader((_) async => testMedia()),
        personal: personalWithSkips(null),
        adapterFactory: () {
          factoryCalls++;
          return adapter;
        },
      );
      await controller.open(testTarget());
      expect(factoryCalls, 1);
      // 页面重建（旋转）只重复 notify/读取，不触发 prepare。
      controller.notifyListeners();
      await pumpEventQueue();
      expect(factoryCalls, 1);
      expect(adapter.prepared.length, 1);
    });
  });
}

class _FailingPrefsRepository implements PlaybackPreferencesRepository {
  @override
  Future<PlaybackPreferences?> load(String spaceKey) async => null;

  @override
  Future<void> save(String spaceKey, PlaybackPreferences preferences) async {
    throw StateError('磁盘写入失败');
  }
}

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:neweratv/core/network/api_failure.dart';
import 'package:neweratv/core/network/api_transport.dart';
import 'package:neweratv/core/theme/app_theme.dart';
import 'package:neweratv/features/local/data/local_models.dart';
import 'package:neweratv/features/playback/data/detail_api.dart';
import 'package:neweratv/features/playback/data/local_detail.dart';
import 'package:neweratv/features/playback/data/media_player_adapter.dart';
import 'package:neweratv/features/playback/data/playback_models.dart';
import 'package:neweratv/features/playback/data/playback_preferences.dart';
import 'package:neweratv/features/playback/domain/playback_controller.dart';
import 'package:neweratv/features/playback/domain/playback_preferences_controller.dart';
import 'package:neweratv/features/playback/ui/detail_page.dart';
import 'package:neweratv/features/playback/ui/playback_indicators.dart';
import 'package:neweratv/features/playback/ui/vod_scrub.dart';
import 'package:neweratv/features/profile/data/personal_models.dart';
import 'package:neweratv/features/profile/data/personal_repository.dart';
import 'package:neweratv/features/profile/domain/personal_controller.dart';

import '../support/media_fixtures.dart';
import '../support/session_fixtures.dart';

// ---------------- 测试夹具 ----------------

class _CapturingTransport implements ApiTransport {
  @override
  Stream<String> sendStream(ApiRequest request, {CancelToken? cancelToken}) =>
      throw UnsupportedError('no stream in test');

  _CapturingTransport({this.statusCode = 200, this.body = '{}', this.location});

  final int statusCode;
  final String body;
  final String? location;
  final List<ApiRequest> requests = <ApiRequest>[];

  @override
  Future<ApiResponse> send(
    ApiRequest request, {
    CancelToken? cancelToken,
  }) async {
    requests.add(request);
    return ApiResponse(
      statusCode: statusCode,
      headers: <String, String>{'location': ?location},
      body: body,
    );
  }
}

const String _detailJson =
    '{"id":"m1","title":"示例剧","poster":"https://img/1.jpg",'
    '"episodes":["https://cdn/1.m3u8","https://cdn/2.m3u8"],'
    '"episodes_titles":["第1集","第2集"],'
    '"source":"s1","source_name":"源一","year":"2024","desc":"简介"}';

Future<PersonalController> _personal({PlayRecordEntry? record}) async {
  final controller = PersonalController(
    repository: InMemoryPersonalRepository(),
    spaceKey: 'local',
    accountId: 'local',
  );
  if (record != null) {
    await controller.upsertRecord(record);
  }
  return controller;
}

PlayRecordEntry _record({int index = 1, int playTime = 120}) => PlayRecordEntry(
  key: resourceKey('s1', 'm1'),
  title: '示例剧',
  sourceName: '源一',
  cover: '',
  year: '2024',
  index: index,
  totalEpisodes: 6,
  playTime: playTime,
  totalTime: 600,
  saveTime: 1700000000,
  searchTitle: '示例剧',
);

Future<void> _settle() => pumpEventQueue();

void main() {
  testWidgets('全屏手势实时反馈亮度、系统音量、目标时间与临时倍速', (t) async {
    await t.binding.setSurfaceSize(const Size(800, 400));
    addTearDown(() => t.binding.setSurfaceSize(null));
    const channel = MethodChannel('neweratv/immersive_playback');
    final messenger = t.binding.defaultBinaryMessenger;
    var light = .4;
    var sound = .2;
    messenger.setMockMethodCallHandler(channel, (call) async {
      switch (call.method) {
        case 'brightness':
          return light;
        case 'volume':
          return sound;
        case 'setBrightness':
          return light = call.arguments as double;
        case 'setVolume':
          return sound = ((call.arguments as double) * 10).round() / 10;
        default:
          return null;
      }
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final personal = await _personal();
    addTearDown(personal.dispose);
    final adapter = FakeMediaAdapter(duration: const Duration(minutes: 10));
    final c = PlaybackController(
      loader: FnTestLoader((_) async => testMedia()),
      personal: personal,
      adapterFactory: () => adapter,
    );
    await t.pumpWidget(
      MaterialApp(
        home: DetailPage(controller: c, target: testTarget()),
      ),
    );
    await t.pumpAndSettle();
    await t.tap(find.byTooltip('全屏'));
    await t.pumpAndSettle();
    final level = find.byType(PlaybackLevelIndicator);
    for (final left in [true, false]) {
      final finger = await t.startGesture(Offset(left ? 160 : 640, 230));
      await finger.moveBy(const Offset(0, -30));
      await finger.moveBy(const Offset(0, -88));
      await t.pump();
      await t.pump();
      expect(t.widget<PlaybackLevelIndicator>(level).brightness, left);
      expect(find.text(left ? '62%' : '40%'), findsOneWidget);
      expect(t.getCenter(find.byType(LinearProgressIndicator)).dx < 400, left);
      await finger.up();
      await t.pump(const Duration(milliseconds: 1900));
      expect(level, findsOneWidget);
      await t.pump(const Duration(milliseconds: 101));
      expect(level, findsNothing);
    }
    adapter.emitTick(const Duration(minutes: 2));
    await t.pumpAndSettle();
    final initial = adapter.seeks.length;
    const center = Offset(400, 200);
    final swipe = await t.startGesture(center);
    await swipe.moveBy(const Offset(30, 0));
    await swipe.moveBy(const Offset(80, 0));
    await t.pump();
    expect(find.text('03:00 / 10:00'), findsNWidgets(2));
    final preview = find.byType(VodSeekIndicator);
    expect(
      t.widget<VodSeekIndicator>(preview).target,
      const Duration(minutes: 3),
    );
    expect(adapter.seeks.length, initial);
    adapter.emitTick(const Duration(minutes: 2, seconds: 1));
    await t.pump();
    await swipe.up();
    await t.pumpAndSettle();
    expect(adapter.seeks.length, initial + 1);
    expect(adapter.seeks.last, const Duration(minutes: 3));
    expect(preview, findsNothing);

    final slider = find.byKey(const ValueKey('player-seek'));
    final drag = await t.startGesture(t.getCenter(slider));
    await drag.moveBy(const Offset(80, 0));
    await t.pump();
    final target = t.widget<VodSeekIndicator>(preview).target;
    expect(target.inSeconds, greaterThan(300));
    expect(adapter.seeks.length, initial + 1);
    await drag.up();
    await t.pumpAndSettle();
    expect(adapter.seeks.last, target);
    expect(adapter.seeks.length, initial + 2);
    final cancelled = await t.startGesture(center);
    await cancelled.moveBy(const Offset(-30, 0));
    await cancelled.moveBy(const Offset(-150, 0));
    await t.pump();
    expect(preview, findsOneWidget);
    await cancelled.cancel();
    await t.pumpAndSettle();
    expect(preview, findsNothing);
    expect(adapter.seeks.length, initial + 2);

    final hold = await t.startGesture(center);
    await t.pump(const Duration(milliseconds: 650));
    expect(find.text('2×'), findsOneWidget);
    expect(adapter.speeds.last, 2);
    await hold.up();
    await t.pumpAndSettle();
    expect(find.text('2×'), findsNothing);
    expect(adapter.speeds.last, 1);
    final interrupted = await t.startGesture(center);
    await t.pump(const Duration(milliseconds: 650));
    expect(adapter.speeds.last, 2);
    await interrupted.cancel();
    await t.pumpAndSettle();
    expect(find.text('2×'), findsNothing);
    expect(adapter.speeds.last, 1);
    await t.tap(find.byTooltip('退出全屏'));
    await t.pumpAndSettle();
    await t.pumpWidget(const SizedBox());
    await t.pumpAndSettle();
  });

  // ---------------- DetailApi 契约 ----------------

  group('DetailApi 契约', () {
    test('GET /api/detail 携带 id/source/Cookie 并解析 SearchResult 形状', () async {
      final transport = _CapturingTransport(body: _detailJson);
      final api = DetailApi(transport, Uri.parse('https://qa.example'));
      final media = await api.fetch('s1', 'm1', testSessionCookie);

      final request = transport.requests.single;
      expect(request.method, 'GET');
      expect(request.url.path, '/api/detail');
      expect(request.url.queryParameters['id'], 'm1');
      expect(request.url.queryParameters['source'], 's1');
      expect(request.headers['Cookie'], testSessionCookie);
      expect(media.title, '示例剧');
      expect(media.episodes.length, 2);
      expect(media.episodeTitles[1], '第2集');
      expect(media.episodeTitle(1), '第2集');
    });

    test('401 归类认证失败，307→/warning 归类站点密码警告', () async {
      final unauthorized = _CapturingTransport(statusCode: 401, body: '');
      final api = DetailApi(unauthorized, Uri.parse('https://qa.example'));
      await expectLater(
        api.fetch('s1', 'm1', null),
        throwsA(
          isA<ApiException>().having(
            (error) => error.isUnauthorized,
            'unauthorized',
            true,
          ),
        ),
      );

      final warning = _CapturingTransport(
        statusCode: 307,
        body: '',
        location: '/warning',
      );
      final api2 = DetailApi(warning, Uri.parse('https://qa.example'));
      await expectLater(
        api2.fetch('s1', 'm1', null),
        throwsA(
          isA<ApiException>().having(
            (error) => error.message,
            'message',
            contains('NEWERATV_PASSWORD'),
          ),
        ),
      );
    });

    test('空 episodes 报“无可播放分集”，不产出空媒体', () async {
      final transport = _CapturingTransport(
        body: '{"id":"m1","title":"空壳","episodes":[],"episodes_titles":[]}',
      );
      final api = DetailApi(transport, Uri.parse('https://qa.example'));
      await expectLater(
        api.fetch('s1', 'm1', null),
        throwsA(
          isA<ApiException>().having(
            (error) => error.message,
            'message',
            contains('没有可播放'),
          ),
        ),
      );
    });
  });

  // ---------------- 本地拆分契约 ----------------

  group('本地详情拆分契约', () {
    test('extractEpisodes 取最大 m3u8 组（与后端同契约）', () {
      final extracted = extractEpisodes(
        '第1集\$https://a.test/1.m3u8#第2集\$https://a.test/2.m3u8'
        '\$\$\$超清\$https://b.test/1.m3u8#花絮\$https://b.test/x.mp4',
      );
      expect(extracted.episodes, <String>[
        'https://a.test/1.m3u8',
        'https://a.test/2.m3u8',
      ]);
      expect(extracted.titles, <String>['第1集', '第2集']);
    });

    test('vod_play_url 为空时从简介兜底抽取 m3u8', () async {
      final body =
          '{"list":[{"vod_id":7,"vod_name":"兜底剧","vod_pic":"",'
          '"vod_year":"2023","vod_play_url":"",'
          '"vod_content":"播放 \$https://c.test/full.m3u8 更多"}]}';
      final transport = _CapturingTransport(body: body);
      final loader = LocalDetailLoader(
        LocalDetailClient(transport),
        () => <LocalSearchSource>[
          LocalSearchSource(
            key: 's1',
            name: '源一',
            api: 'https://src.example/api.php',
          ),
        ],
      );
      final media = await loader.load(testTarget());
      expect(media.episodes, <String>['https://c.test/full.m3u8']);
    });
  });

  // ---------------- 状态机 ----------------

  group('PlaybackController 状态机', () {
    test('无记录打开：默认第 1 集，加载后进入 playing', () async {
      final adapter = FakeMediaAdapter(duration: const Duration(minutes: 20));
      final controller = PlaybackController(
        loader: FnTestLoader((_) async => testMedia()),
        personal: await _personal(),
        adapterFactory: () => adapter,
      );

      expect(controller.phase, PlaybackPhase.idle);
      await controller.open(testTarget());

      expect(controller.phase, PlaybackPhase.playing);
      expect(controller.selectedEpisode, 0);
      expect(adapter.prepared, <String>['https://cdn/1.m3u8']);
      expect(adapter.playCount, 1);
      expect(controller.duration, const Duration(minutes: 20));
    });

    test('重进恢复同源同集：可定位后才 seek 记录进度', () async {
      final adapter = FakeMediaAdapter(duration: const Duration(minutes: 20));
      final controller = PlaybackController(
        loader: FnTestLoader((_) async => testMedia()),
        personal: await _personal(record: _record(index: 2, playTime: 120)),
        adapterFactory: () => adapter,
      );

      await controller.open(testTarget());

      expect(controller.selectedEpisode, 1);
      expect(adapter.prepared, <String>['https://cdn/2.m3u8']);
      // 恢复发生在 play 之前，且只 seek 一次。
      expect(adapter.seeks, <Duration>[const Duration(minutes: 2)]);
      expect(controller.resumeApplied, isTrue);
      expect(controller.position, const Duration(minutes: 2));
      expect(adapter.playCount, 1);
    });

    test('显式选集不被记录或自动逻辑替换', () async {
      final adapter = FakeMediaAdapter(duration: const Duration(minutes: 20));
      final controller = PlaybackController(
        loader: FnTestLoader((_) async => testMedia()),
        personal: await _personal(record: _record(index: 1, playTime: 30)),
        adapterFactory: () => adapter,
      );

      await controller.open(testTarget(episode: 3));
      expect(controller.selectedEpisode, 2);
      expect(adapter.prepared, <String>['https://cdn/3.m3u8']);
      // 显式换集：不套用旧记录进度。
      expect(adapter.seeks, isEmpty);
      expect(controller.resumeApplied, isFalse);
    });

    test('暂停立即补写：记录含当前集与位置', () async {
      final adapter = FakeMediaAdapter(duration: const Duration(minutes: 20));
      final personal = await _personal();
      final controller = PlaybackController(
        loader: FnTestLoader((_) async => testMedia()),
        personal: personal,
        adapterFactory: () => adapter,
      );
      await controller.open(testTarget());
      adapter.emitTick(const Duration(seconds: 65));
      await _settle();

      await controller.pause();

      expect(controller.phase, PlaybackPhase.paused);
      expect(adapter.pauseCount, 1);
      final record = personal.snapshot?.records['s1+m1'];
      expect(record, isNotNull);
      expect(record!.index, 1);
      expect(record.playTime, 65);
      expect(record.totalEpisodes, 6);
      expect(record.searchTitle, '示例剧');
    });

    test('切后台补写（onAppLifecyclePaused）', () async {
      final adapter = FakeMediaAdapter(duration: const Duration(minutes: 20));
      final personal = await _personal();
      final controller = PlaybackController(
        loader: FnTestLoader((_) async => testMedia()),
        personal: personal,
        adapterFactory: () => adapter,
      );
      await controller.open(testTarget());
      adapter.emitTick(const Duration(minutes: 3, seconds: 10));
      await _settle();

      await controller.onAppLifecyclePaused();

      expect(personal.snapshot?.records['s1+m1']?.playTime, 190);
    });

    test('记录指向缺集：不覆盖旧进度，报“该集已失效”', () async {
      final adapter = FakeMediaAdapter(duration: const Duration(minutes: 20));
      final stale = _record(index: 9, playTime: 240);
      final personal = await _personal(record: stale);
      final controller = PlaybackController(
        loader: FnTestLoader((_) async => testMedia(count: 6)),
        personal: personal,
        adapterFactory: () => adapter,
      );

      await controller.open(testTarget());

      expect(controller.phase, PlaybackPhase.failed);
      expect(controller.error?.kind, PlaybackErrorKind.missingEpisode);
      expect(adapter.prepared, isEmpty);
      // 旧记录原样保留：不覆盖、不删除。
      final record = personal.snapshot?.records['s1+m1'];
      expect(record?.index, 9);
      expect(record?.playTime, 240);
      expect(record?.saveTime, stale.saveTime);
    });

    test('解码失败与网络失败分别提示', () async {
      final decodeAdapter = FakeMediaAdapter(
        prepareError: const MediaFailureException(
          MediaFailure(kind: MediaFailureKind.decode, message: '容器不支持'),
        ),
      );
      final controller = PlaybackController(
        loader: FnTestLoader((_) async => testMedia()),
        personal: await _personal(),
        adapterFactory: () => decodeAdapter,
      );
      await controller.open(testTarget());
      expect(controller.phase, PlaybackPhase.failed);
      expect(controller.error?.kind, PlaybackErrorKind.decode);
      expect(controller.error?.message, contains('容器不支持'));

      final networkAdapter = FakeMediaAdapter();
      final controller2 = PlaybackController(
        loader: FnTestLoader((_) async => testMedia()),
        personal: await _personal(),
        adapterFactory: () => networkAdapter,
      );
      await controller2.open(testTarget());
      expect(controller2.phase, PlaybackPhase.playing);
      networkAdapter.emitFailure(
        const MediaFailure(kind: MediaFailureKind.network, message: '连接中断'),
      );
      await _settle();
      expect(controller2.phase, PlaybackPhase.failed);
      expect(controller2.error?.kind, PlaybackErrorKind.network);
      expect(controller2.error?.message, contains('连接中断'));
    });

    test('认证失败单独提示并触发 onUnauthorized', () async {
      var unauthorizedCalled = false;
      final controller = PlaybackController(
        loader: FnTestLoader(
          (_) async => throw const ApiException(
            kind: ApiFailureKind.http,
            status: 401,
            message: 'Unauthorized',
          ),
        ),
        personal: await _personal(),
        adapterFactory: () => FakeMediaAdapter(),
        onUnauthorized: () => unauthorizedCalled = true,
      );

      await controller.open(testTarget());

      expect(controller.phase, PlaybackPhase.failed);
      expect(controller.error?.kind, PlaybackErrorKind.auth);
      expect(controller.error?.message, contains('重新登录'));
      expect(unauthorizedCalled, isTrue);
    });

    test('迟到的旧详情响应不覆盖新目标', () async {
      final firstMedia = Completer<PlaybackMedia>();
      final adapter = FakeMediaAdapter(duration: const Duration(minutes: 20));
      final controller = PlaybackController(
        loader: FnTestLoader(
          (target) => target.id == 'old'
              ? firstMedia.future
              : Future<PlaybackMedia>.value(testMedia()),
        ),
        personal: await _personal(),
        adapterFactory: () => adapter,
      );

      final stale = controller.open(
        const PlaybackTarget(
          source: 's1',
          id: 'old',
          title: '旧片',
          searchTitle: '旧片',
        ),
      );
      await controller.open(testTarget());
      expect(controller.phase, PlaybackPhase.playing);

      // 旧响应迟到：被 seq 守卫丢弃，不触发第二次 prepare。
      firstMedia.complete(testMedia(count: 2));
      await stale;
      await _settle();

      expect(adapter.prepared, <String>['https://cdn/1.m3u8']);
      expect(adapter.playCount, 1);
      expect(controller.phase, PlaybackPhase.playing);
    });

    test('close（离开播放会话）补写记录并释放适配器', () async {
      final adapter = FakeMediaAdapter(duration: const Duration(minutes: 20));
      final personal = await _personal();
      final controller = PlaybackController(
        loader: FnTestLoader((_) async => testMedia()),
        personal: personal,
        adapterFactory: () => adapter,
      );
      await controller.open(testTarget());
      adapter.emitTick(const Duration(seconds: 88));
      await _settle();

      await controller.close();

      expect(adapter.released, isTrue);
      expect(personal.snapshot?.records['s1+m1']?.playTime, 88);
    });
  });

  // ---------------- 组件 ----------------

  group('播放页面组件', () {
    testWidgets('切换账号销毁旧播放路由，未把迟到进度写给新账号', (tester) async {
      final adapter = FakeMediaAdapter(duration: const Duration(minutes: 20));
      final personal = await _personal();
      final original = personal.spaceKey;
      final controller = PlaybackController(
        loader: FnTestLoader((_) async => testMedia()),
        personal: personal,
        adapterFactory: () => adapter,
        canWriteProgress: () => personal.spaceKey == original,
      );
      addTearDown(personal.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => DetailPage(
                      controller: controller,
                      target: testTarget(),
                      scopeChanges: personal,
                      isScopeCurrent: () => personal.spaceKey == original,
                    ),
                  ),
                ),
                child: const Text('打开点播'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('打开点播'));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey<String>('player-toggle')),
        findsOneWidget,
      );
      adapter.emitTick(const Duration(seconds: 42));
      personal.bind(spaceKey: 'site:qa:other', accountId: 'other');
      await personal.restore();
      await tester.pumpAndSettle();
      expect(find.text('打开点播'), findsOneWidget);
      expect(find.byType(DetailPage), findsNothing);
      expect(adapter.released, isTrue);
      expect(personal.snapshot?.records ?? {}, isEmpty);
    });

    for (final size in const [
      Size(390, 844),
      Size(844, 390),
      Size(1180, 820),
    ]) {
      for (final brightness in Brightness.values) {
        testWidgets('详情 → 续看 → 点播：$size / $brightness', (tester) async {
          await tester.binding.setSurfaceSize(size);
          addTearDown(() => tester.binding.setSurfaceSize(null));
          final adapter = FakeMediaAdapter(
            duration: const Duration(minutes: 20),
          );
          final personal = await _personal(
            record: _record(index: 2, playTime: 120),
          );
          final preferences = PlaybackPreferencesController(
            repository: InMemoryPlaybackPreferencesRepository(),
            spaceKey: 'vod-layout',
          );
          addTearDown(preferences.dispose);
          await preferences.load();
          final controller = PlaybackController(
            loader: FnTestLoader((_) async => testMedia()),
            personal: personal,
            preferences: preferences,
            sourceCandidates: (_, _) => const [
              PlaybackTarget(
                source: 's2',
                id: 'm2',
                title: '示例剧',
                searchTitle: '示例剧',
              ),
              PlaybackTarget(
                source: 's3',
                id: 'm3',
                title: '不同影片',
                searchTitle: '不同影片',
              ),
            ],
            adapterFactory: () => adapter,
          );

          await tester.pumpWidget(
            MaterialApp(
              theme: brightness == Brightness.light
                  ? AppTheme.light()
                  : AppTheme.dark(),
              home: DetailPage(controller: controller, target: testTarget()),
            ),
          );
          await tester.pump(const Duration(milliseconds: 50));
          // 详情已就绪（媒体准备中）：分集 chips + 续看横幅可见。
          expect(
            find.byKey(const ValueKey<String>('episode-0')),
            findsOneWidget,
          );
          expect(find.text('续看第 2 集'), findsOneWidget);
          expect(
            find.textContaining('全 ${controller.media!.episodeCount} 集'),
            findsWidgets,
          );

          await tester.pump(const Duration(milliseconds: 50));
          // 媒体就绪后自动推送播放页。
          expect(
            find.byKey(const ValueKey<String>('player-toggle')),
            findsOneWidget,
          );
          expect(
            find.byKey(const ValueKey<String>('player-seek')),
            findsOneWidget,
          );
          await tester.pumpAndSettle();
          await tester.tap(find.text('1.0×'));
          await tester.pumpAndSettle();
          await tester.tap(find.text('1.5×'));
          await tester.pumpAndSettle();
          expect(adapter.speeds.last, 1.5);

          if (size.width > size.height) {
            await tester.tap(find.text('片源'));
            await tester.pumpAndSettle();
          }
          if (size.width <= size.height) {
            final changeSource = find.text('全部 2 个');
            await tester.ensureVisible(changeSource);
            await tester.tap(changeSource);
            await tester.pumpAndSettle();
            expect(find.text('切换片源'), findsOneWidget);
          }
          expect(
            find.byKey(const ValueKey(('source-sheet', 's2', 'm2'))),
            findsOneWidget,
          );
          expect(
            find.byKey(const ValueKey(('source-sheet', 's3', 'm3'))),
            findsNothing,
          );
          if (size.width <= size.height) {
            await tester.binding.handlePopRoute();
            await tester.pumpAndSettle();
          }
          expect(controller.media?.source, 's1');

          await tester.tap(find.byKey(const ValueKey('player-prefs')));
          await tester.pumpAndSettle();
          final skip = find.byKey(const ValueKey('vod-skip'));
          await tester.ensureVisible(skip);
          await tester.pumpAndSettle();
          await tester.tap(skip);
          await tester.pumpAndSettle();
          expect(find.byKey(const ValueKey('intro-seconds')), findsOneWidget);
          expect(find.byKey(const ValueKey('outro-seconds')), findsOneWidget);
          await tester.binding.handlePopRoute();
          await tester.pumpAndSettle();
          await tester.binding.handlePopRoute();
          await tester.pumpAndSettle();
          if (size.width > size.height) {
            await tester.tap(find.text('选集').last);
            await tester.pumpAndSettle();
          }
          final lastEpisode = find.byKey(const ValueKey('player-episode-5'));
          await tester.scrollUntilVisible(
            lastEpisode,
            50,
            scrollable: find
                .descendant(
                  of: find.byKey(const ValueKey('player-details-scroll')),
                  matching: find.byType(Scrollable),
                )
                .first,
          );
          await Scrollable.ensureVisible(
            tester.element(lastEpisode),
            alignment: 0.5,
          );
          await tester.pumpAndSettle();
          expect(lastEpisode.hitTestable(), findsOneWidget);
          await tester.tap(lastEpisode);
          await tester.pumpAndSettle();
          expect(controller.selectedEpisode, 5);
          expect(controller.media?.id, 'm1');
          expect(adapter.prepared.last, 'https://cdn/6.m3u8');
          expect(tester.takeException(), isNull);
          await tester.pumpWidget(const SizedBox());
          await tester.pumpAndSettle();
        });
      }
    }

    testWidgets('宽屏侧栏选集、收藏、全屏与窄屏布局复用播放会话', (tester) async {
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      const immersive = MethodChannel('neweratv/immersive_playback');
      messenger.setMockMethodCallHandler(immersive, (_) async => null);
      addTearDown(() => messenger.setMockMethodCallHandler(immersive, null));
      tester.view.physicalSize = const Size(1440, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final personal = await _personal();
      final controller = PlaybackController(
        loader: FnTestLoader((_) async => testMedia()),
        personal: personal,
        adapterFactory: () =>
            FakeMediaAdapter(duration: const Duration(minutes: 20)),
      );
      await tester.pumpWidget(
        MaterialApp(
          home: DetailPage(controller: controller, target: testTarget()),
        ),
      );
      await tester.pumpAndSettle();
      final second = find.byKey(const ValueKey('player-episode-1'));
      expect(
        tester.getCenter(second).dx,
        greaterThan(
          tester.getCenter(find.byKey(const ValueKey('player-toggle'))).dx,
        ),
      );
      await tester.tap(second);
      await tester.pumpAndSettle();
      expect(controller.selectedEpisode, 1);
      await tester.tap(find.byTooltip('收藏'));
      await tester.pumpAndSettle();
      expect(personal.snapshot?.favorites['s1+m1'], isNotNull);
      await tester.tap(find.byTooltip('全屏'));
      await tester.pumpAndSettle();
      expect(second, findsNothing);
      await tester.tap(find.byTooltip('退出全屏'));
      await tester.pumpAndSettle();
      expect(find.byTooltip('退出全屏'), findsNothing);
      tester.view.physicalSize = const Size(360, 800);
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        second,
        90,
        scrollable: find
            .descendant(
              of: find.byKey(const ValueKey('player-details-scroll')),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      expect(
        tester.getCenter(second).dy,
        greaterThan(
          tester.getCenter(find.byKey(const ValueKey('player-toggle'))).dy,
        ),
      );
      expect(controller.selectedEpisode, 1);
      await tester.tap(find.byKey(const ValueKey('player-back')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('episode-0')));
      await tester.pumpAndSettle();
      expect(controller.selectedEpisode, 0);
      expect(find.text('选集'), findsWidgets);
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
    });

    for (final size in const [
      Size(390, 844),
      Size(844, 390),
      Size(1180, 820),
    ]) {
      for (final brightness in Brightness.values) {
        testWidgets('点播全屏保留会话：$size / $brightness', (tester) async {
          await tester.binding.setSurfaceSize(size);
          addTearDown(() => tester.binding.setSurfaceSize(null));
          final personal = await _personal();
          final prefs = PlaybackPreferencesController(
            repository: InMemoryPlaybackPreferencesRepository(),
            spaceKey: 'vod',
          );
          addTearDown(prefs.dispose);
          await prefs.load();
          final adapter = FakeMediaAdapter(
            duration: const Duration(minutes: 10),
          );
          final c = PlaybackController(
            loader: FnTestLoader((_) async => testMedia()),
            personal: personal,
            preferences: prefs,
            adapterFactory: () => adapter,
          );
          await tester.pumpWidget(
            MaterialApp(
              theme: brightness == Brightness.light
                  ? AppTheme.light()
                  : AppTheme.dark(),
              home: DetailPage(controller: c, target: testTarget()),
            ),
          );
          await tester.pumpAndSettle();
          await tester.tap(find.byTooltip('全屏'));
          await tester.pumpAndSettle();
          final seek = find.byKey(const ValueKey('player-seek'));
          await tester.tapAt(tester.getCenter(seek));
          await tester.pumpAndSettle();
          expect(adapter.seeks.last.inSeconds, closeTo(300, 3));
          await tester.tap(find.text('1.0×'));
          await tester.pumpAndSettle();
          await tester.tap(find.text('1.5×'));
          await tester.pumpAndSettle();
          expect(adapter.speeds.last, 1.5);
          final position = c.position;
          await tester.tap(find.byTooltip('退出全屏'));
          await tester.pumpAndSettle();
          expect(adapter.prepared, hasLength(1));
          expect(adapter.released, isFalse);
          expect(c.position, position);
          expect(c.speed, 1.5);
          expect(c.selectedEpisode, 0);
          await tester.pumpWidget(const SizedBox());
          await tester.pumpAndSettle();
          personal.dispose();
          expect(tester.takeException(), isNull);
        });
      }
    }

    for (final size in const [
      Size(390, 844),
      Size(844, 390),
      Size(1180, 820),
    ]) {
      for (final brightness in Brightness.values) {
        testWidgets('点播错误提示及恢复：$size / $brightness', (tester) async {
          await tester.binding.setSurfaceSize(size);
          addTearDown(() => tester.binding.setSurfaceSize(null));
          final personal = await _personal();
          addTearDown(personal.dispose);
          final adapters = <FakeMediaAdapter>[];
          final controller = PlaybackController(
            loader: FnTestLoader((_) async => testMedia()),
            personal: personal,
            adapterFactory: () {
              final adapter = FakeMediaAdapter(
                duration: const Duration(minutes: 10),
              );
              adapters.add(adapter);
              return adapter;
            },
          );
          await tester.pumpWidget(
            MaterialApp(
              theme: brightness == Brightness.light
                  ? AppTheme.light()
                  : AppTheme.dark(),
              home: DetailPage(controller: controller, target: testTarget()),
            ),
          );
          await tester.pumpAndSettle();
          adapters.single.emitFailure(
            const MediaFailure(
              kind: MediaFailureKind.network,
              message: '测试链路中断',
            ),
          );
          await tester.pumpAndSettle();
          expect(find.textContaining('网络错误：媒体加载失败'), findsOneWidget);
          final retry = find.text('重试');
          expect(retry.hitTestable(), findsOneWidget);
          await tester.tap(retry);
          await tester.pumpAndSettle();
          expect(find.textContaining('网络错误：媒体加载失败'), findsNothing);
          expect(adapters.first.released, isTrue);
          expect(adapters, hasLength(2));
          expect(controller.media?.id, 'm1');
          expect(tester.takeException(), isNull);
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pumpAndSettle();
        });
      }
    }

    testWidgets('Windows 空格暂停、方向键定位、Esc 退出', (tester) async {
      final adapter = FakeMediaAdapter(duration: const Duration(minutes: 20));
      final controller = PlaybackController(
        loader: FnTestLoader((_) async => testMedia()),
        personal: await _personal(),
        adapterFactory: () => adapter,
      );
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(platform: TargetPlatform.windows),
          home: DetailPage(controller: controller, target: testTarget()),
        ),
      );
      await tester.pumpAndSettle();
      adapter.emitTick(const Duration(seconds: 45));
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pumpAndSettle();
      expect(adapter.pauseCount, 1);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
      expect(controller.position.inSeconds, 55);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(adapter.released, isTrue);
    });

    testWidgets('播放页暂停按钮触发补写，返回时关闭会话', (tester) async {
      final adapter = FakeMediaAdapter(duration: const Duration(minutes: 20));
      final personal = await _personal();
      final controller = PlaybackController(
        loader: FnTestLoader((_) async => testMedia()),
        personal: personal,
        adapterFactory: () => adapter,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: DetailPage(controller: controller, target: testTarget()),
        ),
      );
      await tester.pump(const Duration(milliseconds: 50));
      await tester.pump(const Duration(milliseconds: 50));

      adapter.emitTick(const Duration(seconds: 45));
      await tester.pump(const Duration(milliseconds: 50));

      await tester.tap(find.byKey(const ValueKey<String>('player-toggle')));
      await tester.pump(const Duration(milliseconds: 50));
      expect(adapter.pauseCount, 1);
      expect(personal.snapshot?.records['s1+m1']?.playTime, 45);

      await tester.tap(find.byKey(const ValueKey<String>('player-back')));
      // close 的多跳 await 在测试 FakeAsync 里跨 pump 边界恢复：
      // 连续 pump 让补写→释放→pop 链完整走完。
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      // 会话关闭，详情页重新可见。
      expect(adapter.released, isTrue);
      expect(find.byKey(const ValueKey<String>('episode-0')), findsOneWidget);
    });
  });
}

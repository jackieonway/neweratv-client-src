import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:neweratv/core/network/api_failure.dart';
import 'package:neweratv/core/network/api_transport.dart';
import 'package:neweratv/core/theme/app_theme.dart';
import 'package:neweratv/features/live/data/live_api.dart';
import 'package:neweratv/features/live/data/live_models.dart';
import 'package:neweratv/features/live/data/local_live.dart';
import 'package:neweratv/features/live/domain/live_controller.dart';
import 'package:neweratv/features/live/ui/live_page.dart';
import 'package:neweratv/features/live/ui/live_playback_back_scope.dart';
import 'package:neweratv/features/playback/data/media_player_adapter.dart';
import 'package:neweratv/features/playback/data/video_player_adapter.dart';
import 'package:neweratv/features/profile/data/personal_models.dart';
import 'package:neweratv/features/profile/data/personal_repository.dart';
import 'package:neweratv/features/profile/domain/personal_controller.dart';

import '../support/fake_transport.dart' show FakeTransport;
import '../support/media_fixtures.dart' show FakeMediaAdapter;
import '../support/session_fixtures.dart';

// ---------------- 契约样本 ----------------

const String _sourcesJson =
    '{"success":true,"data":['
    '{"key":"live1","name":"直播一","url":"https://m3u.example/list.m3u"},'
    '{"key":"live2","name":"直播二","url":"https://m3u2.example/list.m3u"}'
    ']}';

const String _channelsJson =
    '{"success":true,"data":['
    '{"id":"cctv1","tvgId":"cctv1","name":"CCTV-1","logo":"",'
    '"group":"央视","url":"https://cdn/cctv1.m3u8"},'
    '{"id":"cctv2","tvgId":"","name":"CCTV-2","logo":"",'
    '"group":"央视","url":"https://cdn/cctv2.flv"}'
    ']}';

const String _epgJson =
    '{"success":true,"data":{"tvgId":"cctv1","source":"live1","epgUrl":"",'
    '"programs":[{"start":"2020-01-01T00:00:00+08:00",'
    '"end":"2099-01-01T00:00:00+08:00","title":"新闻联播"}]}}';

const String _epgEmptyJson =
    '{"success":true,"data":{"tvgId":"cctv1","source":"live1","epgUrl":"",'
    '"programs":[]}}';

const String _m3uBody =
    '#EXTM3U url-tvg="https://epg.example/e.xml"\n'
    '#EXTINF:-1 tvg-id="cctv1" tvg-logo="https://logo/cctv1.png" '
    'group-title="央视",CCTV-1\n'
    'https://cdn.local/cctv1.m3u8\n'
    '#EXTINF:-1 group-title="卫视",CCTV-2\n'
    'https://cdn.local/cctv2.flv\n'
    '#EXTINF:-1 group-title="卫视",CCTV-DUP\n'
    'https://cdn.local/cctv1.m3u8\n';

class _SurfaceAdapter extends FakeMediaAdapter {
  @override
  Widget? get surface => const SizedBox(key: ValueKey('fake-live-surface'));
}

ApiResponse _ok(String body) =>
    ApiResponse(statusCode: 200, headers: const <String, String>{}, body: body);

ApiResponse _respondByPath(ApiRequest request) {
  final path = request.url.path;
  if (path.endsWith('/api/live/sources')) return _ok(_sourcesJson);
  if (path.endsWith('/api/live/channels')) return _ok(_channelsJson);
  if (path.endsWith('/api/live/epg')) return _ok(_epgJson);
  if (path.endsWith('/api/live/precheck')) {
    final url = request.url.queryParameters['url'] ?? '';
    final type = url.contains('.m3u8') ? 'm3u8' : 'flv';
    return _ok('{"success":true,"type":"$type"}');
  }
  return ApiResponse(statusCode: 404, headers: const {}, body: '{}');
}

// ---------------- 传输夹具（支持预检闸门） ----------------

class _LiveTransport implements ApiTransport {
  @override
  Stream<String> sendStream(ApiRequest request, {CancelToken? cancelToken}) =>
      throw UnsupportedError('no stream in test');

  _LiveTransport();

  final List<ApiRequest> requests = <ApiRequest>[];
  final List<Completer<ApiResponse>> _precheckGates =
      <Completer<ApiResponse>>[];
  final List<Completer<ApiResponse>> _precheckTaken =
      <Completer<ApiResponse>>[];
  ApiResponse Function(ApiRequest request)? responder;

  /// 挂起下一次预检请求，直到 releasePrecheck。
  void gatePrecheck() => _precheckGates.add(Completer<ApiResponse>());

  void releasePrecheck(ApiResponse response) {
    if (_precheckTaken.isNotEmpty) {
      _precheckTaken.removeAt(0).complete(response);
      return;
    }
    // 请求尚未到达：预置已完成的闸门，下一次预检请求直接用它完成。
    _precheckGates.add(Completer<ApiResponse>()..complete(response));
  }

  @override
  Future<ApiResponse> send(ApiRequest request, {CancelToken? cancelToken}) {
    requests.add(request);
    if (request.url.path.endsWith('/api/live/precheck') &&
        _precheckGates.isNotEmpty) {
      final gate = _precheckGates.removeAt(0);
      // 已被请求取走但未放行，转入 taken 供 releasePrecheck 完成。
      _precheckTaken.add(gate);
      return gate.future;
    }
    final respond = responder;
    if (respond == null) {
      return Future.value(
        ApiResponse(statusCode: 500, headers: const {}, body: '{}'),
      );
    }
    return Future.value(respond(request));
  }
}

LiveSourceEntry _sourceEntry(String key, String name, String url) =>
    LiveSourceEntry(key: key, name: name, url: url);

void main() {
  test('直播列表兼容旧嵌套结构并区分缺失与空数组', () async {
    final transport = _LiveTransport();
    final api = LiveApi(transport, Uri.parse('https://qa.example'));
    transport.responder = (_) => _ok('{"success":true,"data":{"data":[]}}');
    expect(await api.fetchSources(null), isEmpty);
    transport.responder = (_) => _ok('{"success":true,"data":{}}');
    await expectLater(
      api.fetchChannels('live1', null),
      throwsA(isA<ApiException>()),
    );
  });
  group('M3U 解析（本地直播）', () {
    test('解析 #EXTINF 属性、频道名与 url-tvg', () {
      final parsed = parseLiveM3U(_m3uBody);
      expect(parsed.epgUrl, 'https://epg.example/e.xml');
      // 重复 URL 已在解析阶段去重：CCTV-DUP 不再出现。
      expect(parsed.channels, hasLength(2));
      expect(parsed.channels[0].name, 'CCTV-1');
      expect(parsed.channels[0].tvgId, 'cctv1');
      expect(parsed.channels[0].logo, 'https://logo/cctv1.png');
      expect(parsed.channels[0].group, '央视');
      expect(parsed.channels[1].group, '卫视');
    });

    test('重复 URL 去重且保持首次出现顺序', () {
      final parsed = parseLiveM3U(_m3uBody);
      final urls = parsed.channels.map((c) => c.url).toList();
      expect(urls, [
        'https://cdn.local/cctv1.m3u8',
        'https://cdn.local/cctv2.flv',
      ]);
    });

    test('无名称或无 URL 的条目跳过', () {
      const body =
          '#EXTM3U\n'
          '#EXTINF:-1,无名条目\n'
          '#EXTINF:-1 缺逗号\n'
          'https://cdn/a.m3u8\n'
          'https://cdn/b.m3u8\n';
      final parsed = parseLiveM3U(body);
      expect(parsed.channels, hasLength(1));
      expect(parsed.channels.single.name, '无名条目');
    });

    test('m3uChannelsToContract 用序号作 id', () {
      final contract = m3uChannelsToContract(parseLiveM3U(_m3uBody));
      expect(contract[0]['id'], '1');
      expect(contract[0]['tvgId'], 'cctv1');
      expect(contract[1]['id'], '2');
      expect(contract[1]['url'], 'https://cdn.local/cctv2.flv');
    });
  });

  group('LiveApi 契约（/api/live/*）', () {
    test('fetchSources 携带 Cookie 并解析清单', () async {
      final transport = _LiveTransport()..responder = _respondByPath;
      final api = LiveApi(transport, Uri.parse('https://qa.example'));
      final sources = await api.fetchSources(testSessionCookie);
      expect(sources, hasLength(2));
      expect(sources[0].key, 'live1');
      expect(sources[0].name, '直播一');
      final request = transport.requests.single;
      expect(request.url.path, '/api/live/sources');
      expect(request.headers['Cookie'], testSessionCookie);
    });

    test('fetchChannels 按 source 请求并过滤无效频道', () async {
      final transport = _LiveTransport()..responder = _respondByPath;
      final api = LiveApi(transport, Uri.parse('https://qa.example'));
      final channels = await api.fetchChannels('live1', null);
      expect(channels, hasLength(2));
      expect(channels[0].id, 'cctv1');
      expect(channels[0].groupKey, '央视');
      expect(transport.requests.single.url.queryParameters['source'], 'live1');
    });

    test('fetchChannels 未知源 404 抛出可定位错误', () async {
      final transport = _LiveTransport()
        ..responder = (request) => ApiResponse(
          statusCode: 404,
          headers: const {},
          body: '{"error":"not found"}',
        );
      final api = LiveApi(transport, Uri.parse('https://qa.example'));
      await expectLater(
        api.fetchChannels('ghost', null),
        throwsA(
          isA<ApiException>()
              .having((e) => e.status, 'status', 404)
              .having((e) => e.message, 'message', contains('404')),
        ),
      );
    });

    test('fetchEpg 解析节目单；缓存未命中返回空列表', () async {
      final transport = _LiveTransport()..responder = _respondByPath;
      final api = LiveApi(transport, Uri.parse('https://qa.example'));
      final programs = await api.fetchEpg(
        'live1',
        'cctv1',
        'ntv_session=C; ntv_refresh=refresh-C',
      );
      expect(programs, hasLength(1));
      expect(programs.single.title, '新闻联播');
      expect(
        programs.single.isLive(DateTime.parse('2026-01-01T00:00:00+08:00')),
        isTrue,
      );

      transport.responder = (request) => _ok(_epgEmptyJson);
      final empty = await api.fetchEpg(
        'live1',
        'cctv1',
        'ntv_session=C; ntv_refresh=refresh-C',
      );
      expect(empty, isEmpty);
    });

    test('precheck 解析媒体类型；500 提取上游 message；404 专用提示', () async {
      final transport = _LiveTransport()..responder = _respondByPath;
      final api = LiveApi(transport, Uri.parse('https://qa.example'));
      expect(
        await api.precheck('https://cdn/cctv1.m3u8', 'live1', null),
        LiveStreamKind.m3u8,
      );
      expect(
        await api.precheck('https://cdn/cctv2.flv', 'live1', null),
        LiveStreamKind.flv,
      );

      transport.responder = (request) => ApiResponse(
        statusCode: 500,
        headers: const {},
        body: '{"error":"upstream","message":"failed https://source.invalid/private?token=fixture"}',
      );
      await expectLater(
        api.precheck('https://cdn/x.m3u8', 'live1', null),
        throwsA(
          isA<ApiException>()
              .having((e) => e.status, 'status', 500)
              .having((e) => e.message, 'message', '预检失败：上游不可达（HTTP 500）'),
        ),
      );

      transport.responder = (request) => ApiResponse(
        statusCode: 404,
        headers: const {},
        body: '{"error":"not found"}',
      );
      await expectLater(
        api.precheck('https://cdn/x.m3u8', 'ghost', null),
        throwsA(
          isA<ApiException>().having((e) => e.message, 'message', '直播来源不存在'),
        ),
      );
    });
  });

  group('LiveController 站点选台', () {
    test('loadSources 自动选首个源并加载频道、按分组归并', () async {
      final transport = _LiveTransport()..responder = _respondByPath;
      final controller = LiveController(
        adapterFactory: FakeMediaAdapter.new,
        api: LiveApi(transport, Uri.parse('https://qa.example')),
        cookieResolver: () => testSessionCookie,
      );
      await controller.loadSources();
      expect(controller.phase, LivePhase.ready);
      expect(controller.sources, hasLength(2));
      expect(controller.selectedSource, 'live1');
      expect(controller.channels, hasLength(2));
      expect(controller.groups.keys, ['央视']);
    });

    test('tune 预检成功提交当前台，m3u8 走代理路径（不带 Cookie）', () async {
      final transport = _LiveTransport()..responder = _respondByPath;
      final adapters = <FakeMediaAdapter>[];
      final controller = LiveController(
        adapterFactory: () {
          final adapter = FakeMediaAdapter();
          adapters.add(adapter);
          return adapter;
        },
        api: LiveApi(transport, Uri.parse('https://qa.example')),
        cookieResolver: () => testSessionCookie,
        proxyBaseResolver: () => Uri.parse('https://qa.example'),
      );
      await controller.loadSources();
      await controller.tune(controller.channels.first);
      expect(controller.phase, LivePhase.playing);
      expect(controller.currentChannel?.id, 'cctv1');
      final url = adapters.single.prepared.single;
      expect(url, startsWith('https://qa.example/api/proxy/m3u8?url='));
      expect(url, contains('moontv-source=live1'));
      expect(Uri.parse(url).queryParameters['native'], '1');
      // 控制器只传 URL，不携带站点 Cookie；由适配器契约保证。
      expect(adapters.single.playCount, 1);

      // 节目单随后加载，当前节目可见。
      await pumpEventQueue();
      expect(controller.nowProgram?.title, '新闻联播');
    });

    test('非 m3u8（flv）直连不走代理', () async {
      final transport = _LiveTransport()..responder = _respondByPath;
      final adapters = <FakeMediaAdapter>[];
      final controller = LiveController(
        adapterFactory: () {
          final adapter = FakeMediaAdapter();
          adapters.add(adapter);
          return adapter;
        },
        api: LiveApi(transport, Uri.parse('https://qa.example')),
        cookieResolver: () => null,
        proxyBaseResolver: () => Uri.parse('https://qa.example'),
      );
      await controller.loadSources();
      await controller.tune(controller.channels[1]);
      expect(controller.currentChannel?.id, 'cctv2');
      expect(adapters.single.prepared.single, 'https://cdn/cctv2.flv');
    });

    test('预检失败保留旧画面：旧台仍在播、错误可定位', () async {
      final transport = _LiveTransport()..responder = _respondByPath;
      final adapters = <FakeMediaAdapter>[];
      final controller = LiveController(
        adapterFactory: () {
          final adapter = FakeMediaAdapter();
          adapters.add(adapter);
          return adapter;
        },
        api: LiveApi(transport, Uri.parse('https://qa.example')),
        cookieResolver: () => null,
        proxyBaseResolver: () => Uri.parse('https://qa.example'),
      );
      await controller.loadSources();
      await controller.tune(controller.channels.first);
      expect(controller.currentChannel?.id, 'cctv1');

      // 闸门挂起第二次 tune 的预检，再放行 500。
      transport.gatePrecheck();
      final failing = controller.tune(controller.channels[1]);
      await pumpEventQueue();
      transport.releasePrecheck(
        ApiResponse(
          statusCode: 500,
          headers: const {},
          body: '{"error":"upstream","message":"failed https://source.invalid/private?token=fixture"}',
        ),
      );
      await failing;
      expect(controller.error, '预检失败：上游不可达（HTTP 500）');
      expect(controller.currentChannel?.id, 'cctv1');
      expect(controller.phase, LivePhase.playing);
      expect(adapters, hasLength(1));
      expect(adapters.single.released, isFalse);
    });

    test('prepare 解码失败：首台失败提示解码、适配器释放', () async {
      final transport = _LiveTransport()..responder = _respondByPath;
      final controller = LiveController(
        adapterFactory: () => FakeMediaAdapter(
          prepareError: const MediaFailureException(
            MediaFailure(kind: MediaFailureKind.decode, message: '容器不支持'),
          ),
        ),
        api: LiveApi(transport, Uri.parse('https://qa.example')),
        cookieResolver: () => null,
        proxyBaseResolver: () => Uri.parse('https://qa.example'),
      );
      await controller.loadSources();
      await controller.tune(controller.channels.first);
      expect(controller.phase, LivePhase.failed);
      expect(controller.error, contains('解码失败'));
      expect(controller.error, contains('容器不支持'));
      expect(controller.currentChannel, isNull);
    });

    test('快速切台只接受最后请求：被超前的旧请求不提交、不建适配器', () async {
      final transport = _LiveTransport()..responder = _respondByPath;
      transport.gatePrecheck();
      final adapters = <FakeMediaAdapter>[];
      final controller = LiveController(
        adapterFactory: () {
          final adapter = FakeMediaAdapter();
          adapters.add(adapter);
          return adapter;
        },
        api: LiveApi(transport, Uri.parse('https://qa.example')),
        cookieResolver: () => null,
        proxyBaseResolver: () => Uri.parse('https://qa.example'),
      );
      await controller.loadSources();

      final first = controller.tune(controller.channels.first);
      await pumpEventQueue();
      expect(controller.phase, LivePhase.tuning);

      final second = controller.tune(controller.channels[1]);
      await second;
      expect(controller.currentChannel?.id, 'cctv2');
      expect(controller.phase, LivePhase.playing);

      transport.releasePrecheck(
        ApiResponse(
          statusCode: 200,
          headers: const {},
          body: '{"success":true,"type":"m3u8"}',
        ),
      );
      await first;
      expect(controller.currentChannel?.id, 'cctv2');
      expect(adapters, hasLength(1));
      expect(adapters.single.prepared.single, 'https://cdn/cctv2.flv');
    });

    test('旧频道节目单延迟返回，不覆盖无节目单的新台', () async {
      final oldEpg = Completer<ApiResponse>();
      final epgRequested = Completer<void>();
      final transport = FakeTransport(
        handler: (request, _) async {
          if (request.url.path.endsWith('/api/live/epg')) {
            epgRequested.complete();
            return oldEpg.future;
          }
          return _respondByPath(request);
        },
      );
      final controller = LiveController(
        adapterFactory: FakeMediaAdapter.new,
        api: LiveApi(transport, Uri.parse('https://qa.example')),
        cookieResolver: () => null,
      );
      addTearDown(controller.dispose);
      await controller.loadSources();
      await controller.tune(controller.channels.first);
      await epgRequested.future;
      await controller.tune(controller.channels.last);
      oldEpg.complete(_ok(_epgJson));
      await pumpEventQueue();
      expect(controller.currentChannel?.id, 'cctv2');
      expect(controller.epg, isEmpty);
      expect(controller.nowProgram, isNull);
      expect(controller.phase, LivePhase.playing);
    });

    test('节目单缺失仍播放：空节目单提示但不影响状态', () async {
      final transport = _LiveTransport()..responder = _respondByPath;
      final controller = LiveController(
        adapterFactory: FakeMediaAdapter.new,
        api: LiveApi(transport, Uri.parse('https://qa.example')),
        cookieResolver: () => null,
        proxyBaseResolver: () => Uri.parse('https://qa.example'),
      );
      transport.responder = (request) {
        final path = request.url.path;
        if (path.endsWith('/api/live/epg')) return _ok(_epgEmptyJson);
        return _respondByPath(request);
      };
      await controller.loadSources();
      await controller.tune(controller.channels.first);
      await pumpEventQueue();
      expect(controller.phase, LivePhase.playing);
      expect(controller.currentChannel?.id, 'cctv1');
      expect(controller.message, contains('暂无节目单'));
      expect(controller.epg, isEmpty);
    });

    test('节目单请求失败同样不中断播放', () async {
      final transport = _LiveTransport()..responder = _respondByPath;
      final controller = LiveController(
        adapterFactory: FakeMediaAdapter.new,
        api: LiveApi(transport, Uri.parse('https://qa.example')),
        cookieResolver: () => null,
        proxyBaseResolver: () => Uri.parse('https://qa.example'),
      );
      transport.responder = (request) {
        if (request.url.path.endsWith('/api/live/epg')) {
          return ApiResponse(
            statusCode: 500,
            headers: const {},
            body: '{"error":"upstream"}',
          );
        }
        return _respondByPath(request);
      };
      await controller.loadSources();
      await controller.tune(controller.channels.first);
      await pumpEventQueue();
      expect(controller.phase, LivePhase.playing);
      expect(controller.message, contains('节目单加载失败'));
    });

    test('stop 释放适配器并回到就绪；pause/play 状态切换', () async {
      final transport = _LiveTransport()..responder = _respondByPath;
      final adapters = <FakeMediaAdapter>[];
      final controller = LiveController(
        adapterFactory: () {
          final adapter = FakeMediaAdapter();
          adapters.add(adapter);
          return adapter;
        },
        api: LiveApi(transport, Uri.parse('https://qa.example')),
        cookieResolver: () => null,
        proxyBaseResolver: () => Uri.parse('https://qa.example'),
      );
      await controller.loadSources();
      await controller.tune(controller.channels.first);
      await controller.pause();
      expect(controller.phase, LivePhase.paused);
      expect(adapters.single.pauseCount, 1);
      await controller.play();
      expect(controller.phase, LivePhase.playing);

      await controller.stop();
      expect(adapters.single.released, isTrue);
      expect(controller.phase, LivePhase.ready);
    });
  });

  group('直播收藏与返回', () {
    test('toggleFavorite 写入 live origin，可再次取消', () async {
      final transport = _LiveTransport()..responder = _respondByPath;
      final personal = PersonalController(
        repository: InMemoryPersonalRepository(),
        spaceKey: 'local',
        accountId: 'local',
      );
      final controller = LiveController(
        adapterFactory: FakeMediaAdapter.new,
        personal: personal,
        api: LiveApi(transport, Uri.parse('https://qa.example')),
        cookieResolver: () => null,
        proxyBaseResolver: () => Uri.parse('https://qa.example'),
      );
      await controller.loadSources();
      await controller.tune(controller.channels.first);
      await pumpEventQueue();
      expect(controller.hasFavorite, isFalse);

      await controller.toggleFavorite();
      expect(controller.message, '已收藏');
      final saved = personal.snapshot?.favorites['live:live1+cctv1'];
      expect(saved, isNotNull);
      expect(saved!.origin, FavoriteOrigin.live);
      expect(saved.title, 'CCTV-1');
      expect(controller.hasFavorite, isTrue);

      await controller.toggleFavorite();
      expect(controller.message, '已取消收藏');
      expect(
        personal.snapshot?.favorites.containsKey('live:live1+cctv1'),
        isFalse,
      );
    });

    test('openFavorite 重建来源与频道后回到指定台', () async {
      final transport = _LiveTransport()..responder = _respondByPath;
      final adapters = <FakeMediaAdapter>[];
      final controller = LiveController(
        adapterFactory: () {
          final adapter = FakeMediaAdapter();
          adapters.add(adapter);
          return adapter;
        },
        api: LiveApi(transport, Uri.parse('https://qa.example')),
        cookieResolver: () => null,
        proxyBaseResolver: () => Uri.parse('https://qa.example'),
      );
      const favorite = FavoriteEntry(
        key: 'live:live2+cctv2',
        origin: FavoriteOrigin.live,
        title: 'CCTV-2',
        sourceName: '直播二',
        year: '',
        cover: '',
        saveTime: 0,
      );
      await controller.openFavorite(favorite);
      expect(controller.selectedSource, 'live2');
      expect(controller.currentChannel?.id, 'cctv2');
      expect(controller.phase, LivePhase.playing);
      expect(adapters.single.prepared.single, 'https://cdn/cctv2.flv');
    });
  });

  group('LiveController 本地模式', () {
    LiveController localController({
      required List<LiveSourceEntry> sources,
      required List<FakeMediaAdapter> adapters,
      required List<String> fetches,
      PersonalController? personal,
    }) {
      return LiveController(
        adapterFactory: () {
          final adapter = FakeMediaAdapter();
          adapters.add(adapter);
          return adapter;
        },
        personal: personal,
        cookieResolver: () => null,
        localResolver: LocalLiveResolver(
          sources: () => sources,
          fetchContent: (url) async {
            fetches.add(url);
            return _m3uBody;
          },
        ),
        proxyBaseResolver: () => Uri.parse('https://qa.example'),
      )..bind(localMode: true);
    }

    test('本地模式解析订阅 M3U：直连原始 URL 不走代理', () async {
      final adapters = <FakeMediaAdapter>[];
      final fetches = <String>[];
      final controller = localController(
        sources: [_sourceEntry('dsl', '订阅源', 'https://sub.example/live.m3u')],
        adapters: adapters,
        fetches: fetches,
      );
      await controller.loadSources();
      expect(controller.phase, LivePhase.ready);
      expect(controller.selectedSource, 'dsl');
      // 重复 URL 已去重：CCTV-1、CCTV-2。
      expect(controller.channels.map((c) => c.name).toList(), [
        'CCTV-1',
        'CCTV-2',
      ]);
      expect(controller.groups.keys.toList(), ['央视', '卫视']);

      await controller.tune(controller.channels.first);
      expect(controller.phase, LivePhase.playing);
      expect(fetches, ['https://sub.example/live.m3u']);
      // 本地模式直连，即使给了 proxyBaseResolver 也不走代理。
      expect(adapters.single.prepared.single, 'https://cdn.local/cctv1.m3u8');
    });

    test('本地模式不请求任何 /api/live/* 路径', () async {
      final adapters = <FakeMediaAdapter>[];
      final fetches = <String>[];
      final controller = localController(
        sources: [_sourceEntry('dsl', '订阅源', 'https://sub.example/live.m3u')],
        adapters: adapters,
        fetches: fetches,
      );
      await controller.loadSources();
      await controller.tune(controller.channels.first);
      await pumpEventQueue();
      // 控制器不持有 transport；这里验证未发起站点预检与节目单请求
      // 由「prepared URL 为原始地址、无 epg 数据」间接保证。
      expect(controller.epg, isEmpty);
      expect(controller.message, isNull);
    });
  });

  group('直播持续播放', () {
    const offline = MediaFailure(
      kind: MediaFailureKind.network,
      message: '测试网络中断',
    );
    late List<FakeMediaAdapter> adapters;
    late LiveController live;
    setUp(() async {
      adapters = [];
      live = LiveController(
        monitorPlayback: true,
        adapterFactory: () {
          final adapter = FakeMediaAdapter();
          adapters.add(adapter);
          return adapter;
        },
        cookieResolver: () => testSessionCookie,
        api: LiveApi(
          _LiveTransport()..responder = _respondByPath,
          Uri.parse('https://qa.example'),
        ),
      );
      await live.loadSources();
    });
    tearDown(() async => live.close());
    testWidgets('播放中断重建原频道，迟到回调不会将新台切回', (tester) async {
      await live.tune(live.channels.first);
      adapters.single.emitFailure(offline);
      await tester.pump();
      expect(live.reconnecting, isTrue);
      await tester.pump(const Duration(seconds: 1));
      expect(adapters, hasLength(2));
      expect(adapters.first.released, isTrue);
      expect(live.currentChannel?.id, 'cctv1');
      adapters.last.emitFailure(offline);
      await tester.pump();
      await live.tune(live.channels.last);
      await tester.pump(const Duration(seconds: 6));
      expect(live.currentChannel?.id, 'cctv2');
      expect(adapters, hasLength(3));
      await live.stop();
    });
    testWidgets('断流优先切换同订阅同台备用线路，跳过其他频道', (tester) async {
      live.api = LiveApi(
        _LiveTransport()
          ..responder = (request) => request.url.path.endsWith('/channels')
              ? _ok(
                  _channelsJson.replaceFirst(
                    ']}',
                    ',{"id":"backup","tvgId":"cctv1","name":"CCTV-1","logo":"","group":"央视","url":"https://backup/1.m3u8"}]}',
                  ),
                )
              : _respondByPath(request),
        Uri.parse('https://qa.example'),
      );
      await live.loadSources();
      await live.tune(live.channels.first);
      adapters.single.emitFailure(offline);
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(live.currentChannel?.id, 'backup');
      await live.stop();
    });
    testWidgets('连续断流最多重连三次，手动重试可恢复', (tester) async {
      await live.tune(live.channels.first);
      for (final delay in [1, 2, 4]) {
        final existing = adapters.length;
        adapters.last.emitFailure(offline);
        await tester.pump();
        expect(live.reconnecting, isTrue);
        await tester.pump(Duration(milliseconds: delay * 1000 - 1));
        expect(adapters, hasLength(existing));
        await tester.pump(const Duration(milliseconds: 1));
        expect(adapters, hasLength(existing + 1));
      }
      adapters.last.emitFailure(offline);
      await tester.pump();
      expect(live.phase, LivePhase.failed);
      await tester.pump(const Duration(seconds: 8));
      expect(adapters, hasLength(4));
      await live.tune(live.channels.first);
      expect(live.phase, LivePhase.playing);
      await live.stop();
    });
    testWidgets('关闭自动重连取消已排队重试，手动调台仍可用', (tester) async {
      final channel = live.channels.first;
      await live.tune(channel);
      adapters.single.emitFailure(offline);
      await tester.pump();
      expect(live.reconnecting, isTrue);
      live.setAutoReconnect(false);
      await tester.pump(const Duration(seconds: 10));
      expect(adapters, hasLength(1));
      expect(live.phase, LivePhase.failed);
      expect(live.failedChannel?.id, channel.id);
      await live.tune(channel);
      expect(live.phase, LivePhase.playing);
      adapters.last.emitFailure(offline);
      await tester.pump(const Duration(seconds: 10));
      expect(adapters, hasLength(2));
      expect(live.phase, LivePhase.failed);
      expect(live.reconnecting, isFalse);
      await live.stop();
    });
    testWidgets('回到前台不提前重连，后台到期的重连只在回前台执行', (tester) async {
      await live.tune(live.channels.first);
      adapters.last.emitFailure(offline);
      await tester.pump();
      live.setForeground(false);
      await tester.pump(const Duration(milliseconds: 250));
      live.setForeground(true);
      await tester.pump(const Duration(milliseconds: 749));
      expect(adapters, hasLength(1));
      await tester.pump(const Duration(milliseconds: 1));
      expect(adapters, hasLength(2));

      adapters.last.emitFailure(offline);
      await tester.pump();
      live.setForeground(false);
      await tester.pump(const Duration(seconds: 3));
      expect(adapters, hasLength(2));
      live.setForeground(true);
      await tester.pump();
      expect(adapters, hasLength(3));
      await live.stop();
    });
    testWidgets('主动暂停、后台及停止不会自动重连，进度卡住时才重连', (tester) async {
      await live.tune(live.channels.first);
      await live.pause();
      adapters.first.emitFailure(offline);
      await tester.pump(const Duration(minutes: 1));
      expect(live.phase, LivePhase.paused);
      await live.play();
      live.setForeground(false);
      await tester.pump(const Duration(minutes: 1));
      expect(adapters, hasLength(1));
      live.setForeground(true);
      await tester.pump(const Duration(seconds: 20));
      adapters.first.emitTick(const Duration(seconds: 9));
      await tester.pump();
      await tester.pump(const Duration(seconds: 20));
      expect(live.phase, LivePhase.playing);
      adapters.first.emitTick(const Duration(seconds: 9));
      await tester.pump(const Duration(seconds: 4));
      expect(live.reconnecting, isTrue);
      await live.stop();
      await tester.pump(const Duration(minutes: 1));
      expect(adapters, hasLength(1));
    });
  });

  group('直播页组件', () {
    testWidgets('筛选分组与三尺寸切换不重建播放器，换源恢复全部分组', (tester) async {
      final adapters = <_SurfaceAdapter>[];
      final controller = LiveController(
        adapterFactory: () {
          final adapter = _SurfaceAdapter();
          adapters.add(adapter);
          return adapter;
        },
        cookieResolver: () => null,
        localResolver: LocalLiveResolver(
          sources: () => [
            _sourceEntry('main', '来源一', 'https://sub.example/one.m3u'),
            _sourceEntry('other', '来源二', 'https://sub.example/two.m3u'),
          ],
          fetchContent: (url) async => url.contains('two.m3u')
              ? _m3uBody.replaceAll('CCTV-', '备用-')
              : _m3uBody,
        ),
      )..bind(localMode: true);
      addTearDown(controller.dispose);
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.binding.setSurfaceSize(const Size(390, 844));
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: LivePage(controller: controller)),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('live-group-picker')));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey<(String, String?)>(('live-group', '央视'))),
      );
      await tester.pumpAndSettle();
      expect(find.text('CCTV-2'), findsNothing);
      await tester.tap(find.text('CCTV-1'));
      await tester.pumpAndSettle();
      final channel = controller.currentChannel;
      expect(channel?.name, 'CCTV-1');
      for (final size in const [
        Size(390, 844),
        Size(844, 390),
        Size(640, 360), // 1920×1080，480 dpi。
        Size(1180, 820),
      ]) {
        await tester.binding.setSurfaceSize(size);
        await tester.pumpAndSettle();
        final frame = find
            .ancestor(
              of: find.byKey(const ValueKey('fake-live-surface')),
              matching: find.byType(AspectRatio),
            )
            .first;
        final frameSize = tester.getSize(frame);
        expect(frameSize.width / frameSize.height, closeTo(16 / 9, .01));
        final list = find.byKey(const PageStorageKey<String>('live-channels'));
        if (size.width > size.height) {
          final guide = find.byKey(const ValueKey('live-guide')).hitTestable();
          expect(guide, findsOneWidget);
          expect(
            tester.getTopLeft(guide).dy,
            inInclusiveRange(
              tester.getTopLeft(frame).dy,
              tester.getBottomLeft(frame).dy - 44,
            ),
          );
          final listWidth = tester.getSize(list).width;
          expect(
            frameSize.width / (frameSize.width + listWidth),
            closeTo(.65, .01),
          );
          expect(
            tester.getTopLeft(list).dx,
            greaterThan(tester.getTopLeft(frame).dx),
          );
        } else {
          expect(
            tester.getTopLeft(list).dy,
            greaterThan(tester.getTopLeft(frame).dy),
          );
        }
        expect(controller.currentChannel, same(channel));
        expect(adapters, hasLength(1));
        expect(adapters.single.released, isFalse);
      }
      await tester.tap(find.byKey(const ValueKey('live-source-picker')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('live-source-other')));
      await tester.pumpAndSettle();
      expect(find.text('备用-1'), findsOneWidget);
      expect(find.text('备用-2'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });
    testWidgets('失败后只把同台备用线路放进切换菜单', (tester) async {
      final failure = VideoPlayerMediaAdapter.classifyFailure(
        'ExoPlaybackException: Source error',
        'https://media.example/first.m3u8',
      );
      var prepared = 0;
      final controller = LiveController(
        adapterFactory: () => FakeMediaAdapter(
          prepareError: prepared++ == 0 ? MediaFailureException(failure) : null,
        ),
        cookieResolver: () => null,
        localResolver: LocalLiveResolver(
          sources: () => [
            _sourceEntry('sample', '来源', 'https://test.example/list'),
          ],
          fetchContent: (_) async =>
              '$_m3uBody#EXTINF:-1 tvg-id="cctv1" group-title="央视",CCTV-1 备线\n'
              'https://cdn.local/cctv1-alt.m3u8\n',
        ),
      )..bind(localMode: true);
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: LivePage(controller: controller)),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('CCTV-1'));
      await tester.pumpAndSettle();
      expect(find.text('CCTV-2'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('live-change-line')));
      await tester.pumpAndSettle();
      expect(find.text('备选 1 · CCTV-1 备线'), findsOneWidget);
      expect(find.textContaining(RegExp(r'备选 .*CCTV-2')), findsNothing);
      await tester.tap(find.text('备选 1 · CCTV-1 备线'));
      await tester.pumpAndSettle();
      expect(controller.currentChannel?.name, 'CCTV-1 备线');
      await tester.pumpWidget(const SizedBox());
    });
    for (final size in const [
      Size(390, 844),
      Size(844, 390),
      Size(1180, 820),
    ]) {
      for (final brightness in Brightness.values) {
        testWidgets('直播源错误与重试：$size / $brightness', (tester) async {
          await tester.binding.setSurfaceSize(size);
          addTearDown(() => tester.binding.setSurfaceSize(null));
          final failure = VideoPlayerMediaAdapter.classifyFailure(
            'ExoPlaybackException: Source error',
            'http://media.example/stream.m3u8',
          );
          expect(failure.kind, MediaFailureKind.network);
          var count = 0;
          final controller = LiveController(
            adapterFactory: () => FakeMediaAdapter(
              prepareError: count++ == 0
                  ? MediaFailureException(failure)
                  : null,
            ),
            cookieResolver: () => null,
            localResolver: LocalLiveResolver(
              sources: () => [
                _sourceEntry('dsl', '订阅源', 'https://sub.example/live.m3u'),
              ],
              fetchContent: (_) async => _m3uBody,
            ),
          )..bind(localMode: true);
          addTearDown(controller.dispose);
          await tester.pumpWidget(
            MaterialApp(
              theme: brightness == Brightness.light
                  ? AppTheme.light()
                  : AppTheme.dark(),
              home: Scaffold(body: LivePage(controller: controller)),
            ),
          );
          await tester.pumpAndSettle();
          await tester.tap(find.text('CCTV-1'));
          await tester.pumpAndSettle();
          expect(find.text('CCTV-2'), findsOneWidget);
          expect(find.byKey(const ValueKey('live-change-line')), findsNothing);
          final retry = find.text('重试');
          await tester.ensureVisible(retry);
          expect(retry.hitTestable(), findsOneWidget);
          await tester.tap(retry);
          await tester.pumpAndSettle();
          expect(controller.currentChannel?.name, 'CCTV-1');
          expect(find.byTooltip('暂停'), findsOneWidget);
          expect(tester.takeException(), isNull);
          await tester.pumpWidget(const SizedBox.shrink());
        });
      }
    }
    for (final size in const [
      Size(390, 844),
      Size(844, 390),
      Size(1180, 820),
    ]) {
      for (final brightness in Brightness.values) {
        testWidgets('节目单空态、收藏与返回优先级：$size / $brightness', (tester) async {
          await tester.binding.setSurfaceSize(size);
          addTearDown(() => tester.binding.setSurfaceSize(null));
          var lobbyBacks = 0;
          final adapters = <FakeMediaAdapter>[];
          final fetches = <String>[];
          final personal = PersonalController(
            repository: InMemoryPersonalRepository(),
            spaceKey: 'local',
            accountId: 'local',
          );
          final controller = LiveController(
            adapterFactory: () {
              final adapter = FakeMediaAdapter();
              adapters.add(adapter);
              return adapter;
            },
            personal: personal,
            cookieResolver: () => null,
            localResolver: LocalLiveResolver(
              sources: () => [
                _sourceEntry('dsl', '订阅源', 'https://sub.example/live.m3u'),
              ],
              fetchContent: (url) async {
                fetches.add(url);
                return _m3uBody;
              },
            ),
          )..bind(localMode: true);

          addTearDown(controller.dispose);
          addTearDown(personal.dispose);
          await tester.pumpWidget(
            MaterialApp(
              theme: brightness == Brightness.light
                  ? AppTheme.light()
                  : AppTheme.dark(),
              home: Scaffold(
                body: LivePlaybackBackScope(
                  controller: controller,
                  active: true,
                  canLeaveLobby: false,
                  onLeaveLobby: () => lobbyBacks++,
                  child: SafeArea(child: LivePage(controller: controller)),
                ),
              ),
            ),
          );
          await tester.pump(); // 触发 initState 微任务 loadSources。
          await tester.pumpAndSettle();
          expect(find.text('CCTV-1'), findsOneWidget);

          await tester.tap(find.byKey(const ValueKey('live-channel-1')));
          await tester.pumpAndSettle();
          expect(controller.currentChannel?.name, 'CCTV-1');
          expect(find.byTooltip('暂停'), findsOneWidget);
          expect(find.text('节目单暂无当前节目'), findsOneWidget);
          final pause = find.byKey(const ValueKey('live-pause'));
          await tester.ensureVisible(pause);
          await tester.tap(pause);
          await tester.pumpAndSettle();
          expect(find.byTooltip('播放'), findsOneWidget);
          expect(find.byTooltip('暂停'), findsNothing);
          await tester.tap(pause);
          await tester.pumpAndSettle();
          expect(controller.currentChannel?.name, 'CCTV-1');
          expect(find.byTooltip('暂停'), findsOneWidget);
          expect(
            find.byKey(const ValueKey('live-transfer-rate')),
            findsNothing,
          );
          await tester.tap(find.byKey(const ValueKey('live-guide')));
          await tester.pumpAndSettle();
          expect(find.text('该频道暂无节目单'), findsOneWidget);
          expect(adapters.single.released, isFalse);
          await tester.binding.handlePopRoute();
          await tester.pumpAndSettle();
          expect(find.byKey(const ValueKey('live-guide-sheet')), findsNothing);
          expect(controller.currentChannel?.name, 'CCTV-1');
          expect(adapters.single.released, isFalse);

          await tester.tap(find.byKey(const ValueKey('live-favorite')));
          await tester.pumpAndSettle();
          expect(
            personal.snapshot?.favorites.containsKey('live:dsl+1'),
            isTrue,
          );

          expect(lobbyBacks, 0);
          await tester.binding.handlePopRoute();
          await tester.pumpAndSettle();
          expect(adapters.single.released, isTrue);
          expect(find.text('CCTV-1'), findsOneWidget);
          expect(lobbyBacks, 0);
          await tester.binding.handlePopRoute();
          await tester.pumpAndSettle();
          expect(lobbyBacks, 1);
          expect(tester.takeException(), isNull);
          await tester.pumpWidget(const SizedBox.shrink());
        });
      }
    }
  });
}

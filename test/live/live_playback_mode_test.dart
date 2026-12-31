import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:neweratv/core/network/api_transport.dart';
import 'package:neweratv/features/live/data/live_api.dart';
import 'package:neweratv/features/live/data/live_hls_session.dart';
import 'package:neweratv/features/live/data/live_models.dart';
import 'package:neweratv/features/live/data/live_playback_policy.dart';
import 'package:neweratv/features/live/domain/live_controller.dart';
import 'package:neweratv/features/live/ui/live_mode_picker.dart';
import 'package:neweratv/features/playback/data/media_player_adapter.dart';
import 'package:neweratv/features/playback/data/playback_preferences.dart';
import 'package:neweratv/features/playback/data/preferences_api.dart';
import 'package:neweratv/features/playback/domain/playback_preferences_controller.dart';

import '../support/fake_transport.dart' show FakeTransport;
import '../support/media_fixtures.dart' show FakeMediaAdapter;
import '../support/session_fixtures.dart';

class _ModeTransport implements ApiTransport {
  @override
  Stream<String> sendStream(ApiRequest request, {CancelToken? cancelToken}) =>
      throw UnsupportedError('no stream in test');

  _ModeTransport({
    this.policy,
    this.requiresUpgrade = false,
    Map<String, dynamic>? preferences,
    this.lineToken = false,
  }) : preferences = preferences ?? <String, dynamic>{'sources': <String, dynamic>{}};

  final Map<String, dynamic>? policy;
  final bool requiresUpgrade;
  final Map<String, dynamic> preferences;
  final bool lineToken;
  final List<ApiRequest> requests = <ApiRequest>[];

  String get channelUrl =>
      lineToken ? 'lt1_opaque_channel' : 'https://cdn.example/live.m3u8?sig=abc';

  Map<String, dynamic> get _channelsResponse => <String, dynamic>{
    'success': true,
    'data': [
      <String, dynamic>{
        'id': 'ch1',
        'tvgId': 'tvg1',
        'name': '频道一',
        'logo': '',
        'group': '央视',
        'url': channelUrl,
        'lineId': 'line-1',
      },
    ],
    if (policy != null) 'policy': policy,
    'requiresUpgrade': requiresUpgrade,
  };

  @override
  Future<ApiResponse> send(ApiRequest request, {CancelToken? cancelToken}) async {
    requests.add(request);
    final path = request.url.path;
    if (path.endsWith('/api/live/sources')) {
      return _ok(<String, dynamic>{
        'success': true,
        'data': [
          <String, dynamic>{
            'key': 'src1',
            'name': '来源一',
            'url': 'https://m3u.example/list.m3u',
          },
        ],
      });
    }
    if (path.endsWith('/api/live/preferences')) {
      if (request.method == 'POST') {
        final body = jsonDecode(request.body!) as Map<String, dynamic>;
        final source = body['source'] as String? ?? '';
        final mode = body['mode'] as String?;
        if (source.isEmpty) {
          preferences['global'] = mode;
        } else {
          (preferences['sources'] as Map)[source] = mode;
        }
        return _ok(<String, dynamic>{'success': true});
      }
      return _ok(<String, dynamic>{'success': true, 'data': preferences});
    }
    if (path.endsWith('/api/live/channels')) return _ok(_channelsResponse);
    if (path.endsWith('/api/live/precheck')) {
      return _ok(<String, dynamic>{'success': true, 'type': 'm3u8'});
    }
    if (path.endsWith('/api/live/epg')) {
      return _ok(<String, dynamic>{
        'success': true,
        'data': <String, dynamic>{
          'tvgId': 'tvg1',
          'source': 'src1',
          'epgUrl': '',
          'programs': <dynamic>[],
        },
      });
    }
    return ApiResponse(
      statusCode: 404,
      headers: const <String, String>{},
      body: '{}',
    );
  }

  ApiResponse _ok(Map<String, dynamic> body) => ApiResponse(
    statusCode: 200,
    headers: const <String, String>{},
    body: jsonEncode(body),
  );

  List<ApiRequest> get prechecks => requests
      .where((r) => r.url.path.endsWith('/api/live/precheck'))
      .toList();
  List<ApiRequest> get proxies => requests
      .where((r) => r.url.path.startsWith('/api/proxy/'))
      .toList();
  List<ApiRequest> get preferenceWrites => requests
      .where(
        (r) =>
            r.url.path.endsWith('/api/live/preferences') &&
            r.method == 'POST',
      )
      .toList();
}

const _fullPolicy = <String, dynamic>{
  'allowedModes': ['auto', 'direct', 'proxy'],
  'defaultMode': null,
  'private': false,
  'deviceOnly': false,
  'probeAllowed': true,
  'autoDisableAllowed': false,
  'probeIntervalHours': 6,
  'autoRecovery': true,
  'probeWhenSourceDisabled': false,
};

LiveController _controller(
  _ModeTransport transport,
  List<FakeMediaAdapter> adapters, {
  LivePlaybackMode initialMode = LivePlaybackMode.auto,
  List<MediaFailureException?> prepareErrors = const [],
}) => LiveController(
  adapterFactory: () {
    final index = adapters.length;
    final error = index < prepareErrors.length ? prepareErrors[index] : null;
    final adapter = FakeMediaAdapter(prepareError: error);
    adapters.add(adapter);
    return adapter;
  },
  api: LiveApi(transport, Uri.parse('https://qa.example')),
  cookieResolver: () => testSessionCookie,
  proxyBaseResolver: () => Uri.parse('https://qa.example'),
  initialPlaybackMode: initialMode,
);

MediaFailureException _networkFailure() => MediaFailureException(
  const MediaFailure(kind: MediaFailureKind.network, message: 'connection reset'),
);

MediaFailureException _decodeFailure() => MediaFailureException(
  const MediaFailure(kind: MediaFailureKind.decode, message: 'unsupported codec'),
);

void main() {
  group('P05 策略解析与偏好迁移', () {
    test('模式优先级先按允许模式过滤，再依次取临时、分源、来源默认、全局、站点默认', () {
      final policy = LivePlaybackPolicy.fromJson(_fullPolicy);
      expect(
        resolveLiveMode(
          temporary: LivePlaybackMode.proxy,
          perSource: LivePlaybackMode.direct,
          sourceDefault: LivePlaybackMode.auto,
          global: LivePlaybackMode.direct,
          policy: policy,
        ),
        LivePlaybackMode.proxy,
      );
      expect(
        resolveLiveMode(
          perSource: LivePlaybackMode.direct,
          global: LivePlaybackMode.proxy,
          policy: policy,
        ),
        LivePlaybackMode.direct,
      );
      expect(
        resolveLiveMode(global: LivePlaybackMode.proxy, policy: policy),
        LivePlaybackMode.proxy,
      );
      expect(resolveLiveMode(policy: policy), LivePlaybackMode.auto);

      final proxyOnly = LivePlaybackPolicy.fromJson(<String, dynamic>{
        ..._fullPolicy,
        'allowedModes': ['proxy'],
        'private': true,
      });
      expect(
        resolveLiveMode(
          temporary: LivePlaybackMode.direct,
          perSource: LivePlaybackMode.auto,
          policy: proxyOnly,
        ),
        LivePlaybackMode.proxy,
      );
      final deviceOnly = LivePlaybackPolicy.fromJson(<String, dynamic>{
        ..._fullPolicy,
        'allowedModes': ['auto', 'direct'],
        'deviceOnly': true,
      });
      expect(
        resolveLiveMode(
          temporary: LivePlaybackMode.proxy,
          global: LivePlaybackMode.proxy,
          policy: deviceOnly,
        ),
        LivePlaybackMode.auto,
      );
      expect(liveFirstFrameTimeout, const Duration(seconds: 8));
    });

    test('旧偏好迁移与新用户默认', () {
      expect(
        PlaybackPreferences.fromJson(<String, dynamic>{'liveDirectConnect': true})
            .livePlaybackMode,
        LivePlaybackMode.auto,
      );
      expect(
        PlaybackPreferences.fromJson(<String, dynamic>{'liveDirectConnect': false})
            .livePlaybackMode,
        LivePlaybackMode.proxy,
      );
      expect(
        const PlaybackPreferences().livePlaybackMode,
        LivePlaybackMode.auto,
      );
      expect(
        PlaybackPreferences.fromJson(
          const PlaybackPreferences(livePlaybackMode: LivePlaybackMode.direct)
              .toJson(),
        ).livePlaybackMode,
        LivePlaybackMode.direct,
      );
    });

    test('频道契约读取策略、升级提示与 lineId，私密源使用不透明代理入口', () async {
      final transport = _ModeTransport(
        policy: <String, dynamic>{
          ..._fullPolicy,
          'allowedModes': ['proxy'],
          'private': true,
        },
        requiresUpgrade: true,
        lineToken: true,
      );
      final api = LiveApi(transport, Uri.parse('https://qa.example'));
      final result = await api.fetchChannelsWithPolicy('src1', testSessionCookie);
      expect(result.requiresUpgrade, isTrue);
      expect(result.policy?.private, isTrue);
      expect(result.channels.single.lineId, 'line-1');
      expect(result.channels.single.url, 'lt1_opaque_channel');
      final media = api.mediaUrl(
        Uri.parse('https://qa.example'),
        result.channels.single.url,
        LiveStreamKind.m3u8,
        'src1',
      );
      expect(media.path, '/api/proxy/m3u8');
      expect(media.queryParameters['line'], 'lt1_opaque_channel');
      expect(media.queryParameters['url'], isNull);
      expect(
        api.mediaUrl(
          Uri.parse('https://qa.example'),
          'https://cdn.example/live.m3u8',
          LiveStreamKind.m3u8,
          null,
        ),
        Uri.parse('https://cdn.example/live.m3u8'),
      );
    });

    test('偏好读写同步账号级与分源设置', () async {
      final transport = _ModeTransport();
      final api = LiveApi(transport, Uri.parse('https://qa.example'));
      await api.saveLivePreference('', LivePlaybackMode.direct, testSessionCookie);
      await api.saveLivePreference(
        'src1',
        LivePlaybackMode.proxy,
        testSessionCookie,
      );
      final prefs = await api.fetchLivePreferences(testSessionCookie);
      expect(prefs.global, LivePlaybackMode.direct);
      expect(prefs.sources['src1'], LivePlaybackMode.proxy);
    });
  });

  group('P05 设备直连、回退与模式保持', () {
    test('自动模式优先设备直连：零站点预检与代理请求，保留上游签名', () async {
      final transport = _ModeTransport(policy: _fullPolicy);
      final adapters = <FakeMediaAdapter>[];
      final controller = _controller(transport, adapters);
      await controller.loadSources();
      await controller.selectSource('src1');
      expect(controller.effectiveMode, LivePlaybackMode.auto);
      await controller.tune(controller.channels.first);

      expect(controller.phase, LivePhase.playing);
      expect(controller.currentChannel?.id, 'ch1');
      expect(controller.policy?.allowedModes, hasLength(3));
      expect(adapters.single.prepared.single, transport.channelUrl);
      expect(transport.prechecks, isEmpty);
      expect(transport.proxies, isEmpty);
      // 直连请求不含站点凭据。
      expect(adapters.single.prepared.single, isNot(contains('Cookie')));
      await controller.close();
    });

    test('自动模式直连失败最多回退一次代理，代理再失败不产生第三次播放', () async {
      final transport = _ModeTransport(policy: _fullPolicy);
      final adapters = <FakeMediaAdapter>[];
      final controller = _controller(
        transport,
        adapters,
        prepareErrors: [_networkFailure(), _networkFailure()],
      );
      await controller.loadSources();
      await controller.selectSource('src1');
      await controller.tune(controller.channels.first);

      expect(adapters, hasLength(2));
      expect(adapters[0].prepared.single, transport.channelUrl);
      expect(adapters[0].released, isTrue);
      expect(adapters[1].prepared.single, startsWith('https://qa.example/api/proxy/m3u8?url='));
      expect(transport.prechecks, hasLength(1));
      expect(controller.phase, LivePhase.failed);
      expect(controller.error, contains('直连与代理均播放失败'));
      await controller.close();
    });

    test('明确编码错误不回退；强制直连与强制代理均不自动切换', () async {
      final transport = _ModeTransport(policy: _fullPolicy);
      final adapters = <FakeMediaAdapter>[];
      final controller = _controller(
        transport,
        adapters,
        prepareErrors: [_decodeFailure()],
      );
      await controller.loadSources();
      await controller.selectSource('src1');
      await controller.tune(controller.channels.first);
      expect(adapters, hasLength(1));
      expect(controller.error, contains('解码失败'));

      await controller.setSourcePlaybackMode('src1', LivePlaybackMode.direct);
      expect(transport.preferenceWrites.last.body, contains('"mode":"direct"'));
      await controller.tune(controller.channels.first);
      expect(adapters, hasLength(2));
      expect(adapters[1].prepared.single, transport.channelUrl);
      // 强制直连失败不再回退，也不产生站点预检或代理请求。
      expect(transport.prechecks, isEmpty);
      expect(transport.proxies, isEmpty);

      await controller.setSourcePlaybackMode('src1', LivePlaybackMode.proxy);
      await controller.tune(controller.channels.first);
      expect(adapters, hasLength(3));
      expect(adapters[2].prepared.single, startsWith('https://qa.example/api/proxy/m3u8?url='));
      await controller.close();
    });

    test('私密源仅代理不泄露上游地址，设备专用源忽略代理偏好', () async {
      final privateTransport = _ModeTransport(
        policy: <String, dynamic>{
          ..._fullPolicy,
          'allowedModes': ['proxy'],
          'private': true,
        },
        lineToken: true,
      );
      final privateAdapters = <FakeMediaAdapter>[];
      final privateController =
          _controller(privateTransport, privateAdapters, initialMode: LivePlaybackMode.direct);
      await privateController.loadSources();
      await privateController.selectSource('src1');
      expect(privateController.effectiveMode, LivePlaybackMode.proxy);
      expect(privateController.requiresUpgrade, isFalse);
      await privateController.tune(privateController.channels.first);
      expect(privateAdapters.single.prepared.single, contains('line=lt1_opaque_channel'));
      expect(privateTransport.prechecks, hasLength(1));
      expect(privateTransport.prechecks.single.url.queryParameters['line'], 'lt1_opaque_channel');
      await privateController.close();

      final deviceTransport = _ModeTransport(
        policy: <String, dynamic>{
          ..._fullPolicy,
          'allowedModes': ['auto', 'direct'],
          'deviceOnly': true,
          'probeAllowed': false,
        },
      );
      final deviceAdapters = <FakeMediaAdapter>[];
      final deviceController =
          _controller(deviceTransport, deviceAdapters, initialMode: LivePlaybackMode.proxy);
      await deviceController.loadSources();
      await deviceController.selectSource('src1');
      expect(deviceController.effectiveMode, LivePlaybackMode.auto);
      await deviceController.tune(deviceController.channels.first);
      expect(deviceAdapters.single.prepared.single, deviceTransport.channelUrl);
      expect(deviceTransport.prechecks, isEmpty);
      expect(deviceTransport.proxies, isEmpty);
      await deviceController.close();
    });

    test('连续快速切台 10 次仅显示最后频道且退出无残留会话', () async {
      final transport = _ModeTransport(policy: _fullPolicy);
      final adapters = <FakeMediaAdapter>[];
      final controller = _controller(transport, adapters);
      await controller.loadSources();
      await controller.selectSource('src1');
      final channel = controller.channels.first;
      for (var i = 0; i < 10; i++) {
        unawaited(controller.tune(channel));
      }
      await Future<void>.delayed(const Duration(milliseconds: 60));
      expect(controller.currentChannel, channel);
      expect(controller.phase, LivePhase.playing);
      final created = adapters.length;
      for (var i = 0; i < created - 1; i++) {
        expect(adapters[i].released, isTrue);
      }
      await controller.close();
      expect(adapters.last.released, isTrue);
    });

    test('仅限站点代理会话拒绝非本站目标，防止凭据外泄', () async {
      final transport = FakeTransport(
        handler: (req, _) async => ApiResponse(
          statusCode: 200,
          headers: const <String, String>{},
          body: '#EXTM3U\n',
        ),
      );
      final hls = LiveHlsSession(
        transport,
        Uri.parse('https://qa.example'),
        () => testSessionCookie,
      );
      await expectLater(
        hls.open(Uri.parse('https://attacker.example/live.m3u8')),
        throwsA(isA<FormatException>()),
      );
      await hls.close();
    });
  });

  group('P05 模式选择组件', () {
    Future<LivePlaybackMode?> pick(
      WidgetTester tester, {
      Size size = const Size(390, 844),
      LivePlaybackPolicy? policy,
    }) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      LivePlaybackMode? chosen;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () async {
                  chosen = await chooseLivePlaybackMode(
                    context,
                    current: LivePlaybackMode.auto,
                    policy: policy,
                  );
                },
                child: const Text('选择模式'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('选择模式'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('强制代理'));
      await tester.pumpAndSettle();
      return chosen;
    }

    testWidgets('手机与桌面尺寸均可选择强制代理', (tester) async {
      expect(await pick(tester), LivePlaybackMode.proxy);
      expect(await pick(tester, size: const Size(1280, 800)), LivePlaybackMode.proxy);
    });

    testWidgets('电视焦点尺寸下按策略过滤不可选模式', (tester) async {
      final policy = LivePlaybackPolicy.fromJson(<String, dynamic>{
        ..._fullPolicy,
        'allowedModes': ['proxy'],
        'private': true,
      });
      tester.view.physicalSize = const Size(1920, 1080);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => chooseLivePlaybackMode(
                  context,
                  current: LivePlaybackMode.proxy,
                  policy: policy,
                ),
                child: const Text('选择模式'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('选择模式'));
      await tester.pumpAndSettle();
      expect(find.text('强制直连'), findsNothing);
      expect(find.text('自动'), findsNothing);
      expect(find.text('强制代理'), findsOneWidget);
      await tester.tap(find.text('强制代理'));
      await tester.pumpAndSettle();
    });

    test('偏好控制器保存直播模式并同步站点账号偏好', () async {
      final requests = <ApiRequest>[];
      final transport = FakeTransport(
        handler: (req, _) async {
          requests.add(req);
          return ApiResponse(
            statusCode: 200,
            headers: const <String, String>{},
            body: '{"success":true}',
          );
        },
      );
      final prefs = PlaybackPreferencesController(
        repository: InMemoryPlaybackPreferencesRepository(),
        spaceKey: 'site:qa',
        api: PreferencesApi(transport, Uri.parse('https://qa.example')),
        cookieResolver: () => testSessionCookie,
      );
      await prefs.load();
      await prefs.setLivePlaybackMode(LivePlaybackMode.direct);
      expect(prefs.preferences.livePlaybackMode, LivePlaybackMode.direct);
      expect(
        requests.any(
          (r) =>
              r.url.path.endsWith('/api/live/preferences') &&
              r.body == '{"source":"","mode":"direct"}',
        ),
        isTrue,
      );
      prefs.dispose();
    });
  });
}

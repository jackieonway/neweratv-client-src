import 'package:flutter_test/flutter_test.dart';
import 'package:neweratv/core/network/api_transport.dart';
import 'package:neweratv/features/local/data/local_models.dart';
import 'package:neweratv/features/local/data/local_repository.dart';
import 'package:neweratv/features/local/data/space_mode.dart';
import 'package:neweratv/features/local/domain/base58_check.dart';
import 'package:neweratv/features/local/domain/local_space_controller.dart';
import 'package:neweratv/features/local/domain/subscription_fetcher.dart';
import 'package:neweratv/features/local/domain/subscription_parser.dart';
import 'package:neweratv/features/session/data/auth_api.dart';
import 'package:neweratv/features/session/data/session_store.dart';
import 'package:neweratv/features/session/domain/session_controller.dart';

const String _url = 'https://example.invalid/config.txt';

String _sample({
  String? name,
  List<String> sourceKeys = const <String>['s1'],
  List<String> liveKeys = const <String>['l1'],
}) {
  final apiSite = <String, dynamic>{};
  for (final key in sourceKeys) {
    apiSite[key] = <String, dynamic>{
      'key': key,
      'name': '源 $key',
      'api': 'https://api.invalid/$key',
      'detail': '',
      'from': 'custom',
    };
  }
  final lives = <String, dynamic>{};
  for (final key in liveKeys) {
    lives[key] = <String, dynamic>{
      'key': key,
      'name': '直播 $key',
      'url': 'https://live.invalid/$key.m3u8',
      'ua': '',
      'epg': '',
      'from': 'custom',
    };
  }
  // 全部为不可解析的保留域名与占位字段，不是真实订阅内容。
  return Base58Check.encodeUtf8Json(<String, dynamic>{
    'name': ?name,
    'api_site': apiSite,
    'lives': lives,
  });
}

class _Fetcher implements SubscriptionFetcher {
  _Fetcher({this.text, this.shouldFail = false});

  String? text;
  final bool shouldFail;
  int calls = 0;

  @override
  Future<String> fetch(String url) async {
    calls++;
    if (shouldFail) throw const SubscriptionFetchException('模拟断网');
    return text ?? _sample();
  }
}

class _ServerStub implements ApiTransport {
  @override
  Stream<String> sendStream(ApiRequest request, {CancelToken? cancelToken}) =>
      throw UnsupportedError('no stream in test');

  @override
  Future<ApiResponse> send(
    ApiRequest request, {
    CancelToken? cancelToken,
  }) async {
    final path = request.url.path;
    final body = switch (path) {
      '/api/server-config' =>
        '{"SiteName":"QA","StorageType":"postgresql","Version":"1",'
            '"PublicConfig":{"SiteName":"QA","Announcement":"","DoubanProxyType":"",'
            '"DoubanProxy":"","DoubanImageProxyType":"","DoubanImageProxy":"",'
            '"DisableYellowFilter":false,"FluidSearch":false,"EnableWebLive":false,'
            '"EnableRegister":false,"CustomCategories":[]}}',
      _ => '{"ok":true}',
    };
    final headers = <String, String>{'content-type': 'application/json'};
    if (path == '/api/login') {
      headers['set-cookie'] = 'ntv_session=TOKEN; Path=/; HttpOnly, ntv_refresh=refresh-TOKEN; Path=/; HttpOnly';
    }
    return ApiResponse(
      statusCode: path == '/api/playrecords' ? 401 : 200,
      headers: headers,
      body: path == '/api/playrecords' ? 'Unauthorized' : body,
    );
  }
}

LocalSpaceController _controller(
  SubscriptionFetcher fetcher,
  LocalRepository repository,
) => LocalSpaceController(fetcher: fetcher, repository: repository);

void main() {
  group('本地订阅与数据隔离', () {
    test('订阅名称在应用与持久化后保留，不使用单个来源名称', () {
      final parsed = SubscriptionParser.parse(_sample(name: '  家庭影院  '));
      expect(
        LocalSnapshot.fromJson(parsed.copyWith(url: _url).toJson()).name,
        '家庭影院',
      );
      expect(SubscriptionParser.parse(_sample()).name, isNull);
    });
    test('NewEraTV 普通 Base58 配置使用完整 JSON', () {
      const text =
          'pxijqGbKFvrcqmEUrTrPHY3KMchFZ2e8XceTkjYbG9hryVWQvnvy1P4MFueo7XfGwaPPTZcevJSH6QeqdpVNLK3mfa';
      expect(SubscriptionParser.parse(text).sources.single.key, 'demo');
      expect(() => Base58Check.decode(text), throwsFormatException);
    });

    test('Base58Check 校验和与解析结果', () {
      final text = _sample();
      final snapshot = SubscriptionParser.parse(text);
      expect(snapshot.sources.single.key, 's1');
      expect(snapshot.liveSources.single.name, '直播 l1');

      final tampered =
          text.substring(0, text.length - 1) + (text.endsWith('1') ? '2' : '1');
      expect(
        () => SubscriptionParser.parse(tampered),
        throwsA(isA<FormatException>()),
      );
    });

    test('断网或无效订阅不破坏已提交快照', () async {
      final repository = InMemoryLocalRepository();
      final fetcher = _Fetcher(text: _sample());
      final controller = _controller(fetcher, repository);

      await controller.preview(_url);
      expect(await controller.applyPreview(), isTrue);
      final committed = controller.snapshot;
      expect(committed, isNotNull);

      final failing = _controller(_Fetcher(shouldFail: true), repository);
      await failing.restore();
      expect(await failing.preview(_url), isFalse);
      expect(failing.snapshot?.fingerprint, committed!.fingerprint);
      expect(failing.status, LocalSpaceStatus.error);

      final invalid = _controller(_Fetcher(text: 'not-base58'), repository);
      await invalid.restore();
      expect(await invalid.preview(_url), isFalse);
      expect(invalid.snapshot?.fingerprint, committed.fingerprint);
    });

    test('预览可取消，只有应用后才写盘', () async {
      final repository = InMemoryLocalRepository();
      final controller = _controller(_Fetcher(text: _sample()), repository);

      expect(await repository.load(), isNull);
      await controller.preview(_url);
      expect(controller.candidate, isNotNull);
      expect(await repository.load(), isNull);

      controller.cancelPreview();
      expect(controller.candidate, isNull);
      expect(await repository.load(), isNull);

      await controller.preview(_url);
      expect(await controller.applyPreview(), isTrue);
      expect((await repository.load())?.sources.length, 1);
    });

    test('重启仍能读取上次成功数据', () async {
      final repository = InMemoryLocalRepository();
      final first = _controller(_Fetcher(text: _sample()), repository);
      await first.preview(_url);
      await first.applyPreview();

      final restarted = _controller(_Fetcher(shouldFail: true), repository);
      await restarted.restore();
      expect(restarted.snapshot?.url, _url);
      expect(restarted.snapshot?.sources.length, 1);
      expect(restarted.mode, AppSpaceMode.local);
    });

    test('差异预览列出增删，重建沿用已提交地址', () async {
      final repository = InMemoryLocalRepository();
      final fetcher = _Fetcher(text: _sample());
      final controller = _controller(fetcher, repository);
      await controller.preview(_url);
      await controller.applyPreview();

      fetcher.text = _sample(
        sourceKeys: const <String>['s1', 's2'],
        liveKeys: const <String>[],
      );
      expect(await controller.rebuild(), isTrue);
      final diff = controller.diff!;
      expect(diff.addedSources, <String>['s2']);
      expect(diff.removedLive, <String>['l1']);
      expect(diff.hasChanges, isTrue);
    });

    test('清空本地空间不影响服务器会话', () async {
      final transport = _ServerStub();
      final session = SessionController(
        authApi: AuthApi(transport),
        store: InMemorySessionStore(),
      );
      await session.connect('https://site-a.example');
      await session.login('qa-user', 'secret');

      final local = _controller(
        _Fetcher(text: _sample()),
        InMemoryLocalRepository(),
      );
      await local.preview(_url);
      await local.applyPreview();
      await local.switchMode(AppSpaceMode.server);
      expect(local.mode, AppSpaceMode.server);

      await local.clearLocal();
      expect(local.snapshot, isNull);
      expect(session.status, SessionStatus.authenticated);
      expect(session.snapshot?.username, 'qa-user');
    });

    test('Base58 解码保留前导零字节', () {
      final encoded = Base58Check.encode(<int>[0, 0, 7, 9]);
      final decoded = Base58Check.decode(encoded);
      expect(decoded, <int>[0, 0, 7, 9]);
    });
  });
}

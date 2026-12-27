import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:neweratv/core/network/api_failure.dart';
import 'package:neweratv/core/network/api_transport.dart';
import 'package:neweratv/features/admin/data/admin_api.dart';
import 'package:neweratv/features/admin/domain/admin_controller.dart';
import 'package:neweratv/features/admin/domain/admin_subscription_controller.dart';
import 'package:neweratv/features/admin/ui/admin_data_panels.dart';
import 'package:neweratv/features/admin/ui/admin_shell_page.dart';
import 'package:neweratv/features/session/models/session_snapshot.dart';

import '../support/admin_navigation.dart';
import '../support/session_fixtures.dart';

const String _siteJson =
    '{"SiteName":"夜行放映室","Announcement":"欢迎","EnableRegister":true,'
    '"FluidSearch":true,"SearchDownstreamMaxPage":5,"SiteInterfaceCacheTime":1800,'
    '"DoubanProxyType":"direct","DoubanProxy":"",'
    '"DoubanImageProxyType":"server","DoubanImageProxy":"",'
    '"EnableWebLive":true,"DisableYellowFilter":false}';

const String _fileJson =
    '{"cache_time":1800,"api_site":{"demo":{"api":"https://a.example"}}}';

/// 隔离样例：模拟后端配置状态（含来源、分类与订阅）。
Map<String, dynamic> _serverConfig({
  String? configFile,
  String url = 'https://old.example/config.txt',
  bool autoUpdate = true,
  String lastCheck = '2026-12-22T00:00:00Z',
}) => {
  'Role': 'owner',
  'Actor': 'boss',
  'Version': 'v1',
  'Config': {
    'AdminPermissions': <String>[],
    'SiteConfig': jsonDecode(_siteJson),
    'ConfigFile': configFile ?? _fileJson,
    'ConfigSubscribtion': {
      'URL': url,
      'AutoUpdate': autoUpdate,
      'LastCheck': lastCheck,
    },
    'SourceConfig': [
      {'key': 'a', 'name': '源A'},
      {'key': 'b', 'name': '源B'},
    ],
    'LiveConfig': [
      {'key': 'live', 'name': '直播'},
    ],
    'CustomCategories': [
      {'name': '文件分类', 'from': 'file'},
      {'name': '手工分类', 'from': 'custom'},
    ],
  },
};

/// 管理传输夹具：配置快照可变（保存按后端语义同步状态），记录请求。
class _SubTransport implements ApiTransport {
  @override
  Stream<String> sendStream(ApiRequest request, {CancelToken? cancelToken}) =>
      throw UnsupportedError('no stream in test');

  _SubTransport();

  Map<String, dynamic> serverConfig = _serverConfig();
  final List<ApiRequest> requests = <ApiRequest>[];
  final List<Map<String, dynamic>> configFilePayloads =
      <Map<String, dynamic>>[];
  String fetchContent = '{"cache_time":60}';
  bool fetchFails = false;
  bool applyFileWrite = true;
  int configFileStatus = 200;
  String configFileBody = '{"success":true,"message":"配置文件更新成功"}';

  /// 隔离样例：按后端 admin_config_file 语义应用载荷。
  void _applyConfigFile(Map<String, dynamic> payload) {
    final config = serverConfig['Config'] as Map<String, dynamic>;
    final dynamic configFile = payload['configFile'];
    var clearFile = false;
    if (configFile is String) {
      final empty = configFile.trim().isEmpty;
      if (!empty) {
        config['ConfigFile'] = configFile;
      } else {
        // 清空：移除全部视频源与直播源，文件分类删除、手工分类保留。
        clearFile = true;
        config['ConfigFile'] = '';
        config['SourceConfig'] = <dynamic>[];
        config['LiveConfig'] = <dynamic>[];
        config['CustomCategories'] = [
          for (final item in (config['CustomCategories'] as List? ?? const []))
            if ((item as Map)['from'] == 'custom') item,
        ];
      }
    }
    final subscription =
        (config['ConfigSubscribtion'] ??= <String, dynamic>{})
            as Map<String, dynamic>;
    final url = payload['subscriptionUrl'];
    if (url is String) {
      subscription['URL'] = url.trim();
      subscription['AutoUpdate'] = payload['autoUpdate'] is bool
          ? payload['autoUpdate'] as bool
          : false;
    }
    if (clearFile || (url is String && url.trim().isEmpty)) {
      // 清空或空地址：关闭自动更新并清上次检查。
      subscription['AutoUpdate'] = false;
      subscription['LastCheck'] = '';
    } else if (payload['lastCheckTime'] is String) {
      subscription['LastCheck'] = payload['lastCheckTime'] as String;
    }
    serverConfig['Version'] = 'v${serverConfig['Version']}x'.replaceFirst(
      'v',
      'v',
    );
  }

  @override
  Future<ApiResponse> send(ApiRequest request, {CancelToken? cancelToken}) {
    requests.add(request);
    final path = request.url.path;
    if (path.endsWith('/api/admin/config')) {
      return Future.value(
        ApiResponse(
          statusCode: 200,
          headers: const {},
          body: jsonEncode(serverConfig),
        ),
      );
    }
    if (path.endsWith('/api/admin/config_subscription/fetch')) {
      if (fetchFails) {
        return Future.value(
          ApiResponse(
            statusCode: 500,
            headers: const {},
            body: '{"error":"拉取配置失败"}',
          ),
        );
      }
      return Future.value(
        ApiResponse(
          statusCode: 200,
          headers: const {},
          body: jsonEncode({
            'success': true,
            'configContent': fetchContent,
            'message': '配置拉取成功',
          }),
        ),
      );
    }
    if (path.endsWith('/api/admin/config_file')) {
      final payload = jsonDecode(request.body ?? '{}') as Map<String, dynamic>;
      if (configFileStatus == 200 && applyFileWrite) _applyConfigFile(payload);
      configFilePayloads.add(payload);
      return Future.value(
        ApiResponse(
          statusCode: configFileStatus,
          headers: const {},
          body: configFileBody,
        ),
      );
    }
    if (path.endsWith('/api/admin/site')) {
      return Future.value(
        ApiResponse(statusCode: 200, headers: const {}, body: '{"ok":true}'),
      );
    }
    return Future.value(
      ApiResponse(statusCode: 404, headers: const {}, body: '{}'),
    );
  }
}

Future<AdminController> _parent(_SubTransport transport) async {
  final controller = AdminController(
    api: AdminApi(transport, Uri.parse('https://qa.example')),
    cookieResolver: () => testSessionCookie,
    actorResolver: () => 'boss',
    roleResolver: () => UserRole.owner,
  );
  await controller.load();
  return controller;
}

void main() {
  group('AdminApi 配置文件与订阅契约', () {
    test('fetchSubscription POST url 并解析 configContent', () async {
      final transport = _SubTransport()..fetchContent = '{"cache_time":99}';
      final api = AdminApi(transport, Uri.parse('https://qa.example'));
      final content = await api.fetchSubscription(
        'https://sub.example/config.txt',
        testSessionCookie,
      );
      expect(content, '{"cache_time":99}');
      final request = transport.requests.single;
      expect(request.url.path, '/api/admin/config_subscription/fetch');
      expect(request.body, contains('"url":"https://sub.example/config.txt"'));
    });

    test('fetchSubscription 空内容与非 2xx 分别抛出', () async {
      final transport = _SubTransport()..fetchContent = '   ';
      final api = AdminApi(transport, Uri.parse('https://qa.example'));
      await expectLater(
        api.fetchSubscription('https://sub.example/c.txt', null),
        throwsA(
          isA<ApiException>().having(
            (e) => e.message,
            'message',
            '未拉取到有效配置，订阅设置未保存',
          ),
        ),
      );

      transport.fetchFails = true;
      await expectLater(
        api.fetchSubscription('https://sub.example/c.txt', null),
        throwsA(
          isA<ApiException>()
              .having((e) => e.status, 'status', 500)
              .having((e) => e.message, 'message', '拉取配置失败'),
        ),
      );
    });

    test('只改自动更新：省略 configFile 键、不带文件内容', () async {
      final transport = _SubTransport();
      final api = AdminApi(transport, Uri.parse('https://qa.example'));
      await api.saveConfigFile(
        configFile: null,
        subscriptionUrl: 'https://old.example/config.txt',
        autoUpdate: false,
        version: 'v1',
        cookie: testSessionCookie,
      );
      final body = jsonDecode(
        transport.requests.single.body ?? '',
      ) as Map<String, dynamic>;
      expect(
        body.containsKey('configFile'),
        isFalse,
        reason: '省略 configFile = 仅更新订阅，不带文件内容',
      );
      expect(body['subscriptionUrl'], 'https://old.example/config.txt');
      expect(body['autoUpdate'], isFalse);
      expect(transport.requests.single.headers['X-Config-Version'], 'v1');
    });

    test('显式空串清空与保存内容分别可定位', () async {
      final transport = _SubTransport();
      final api = AdminApi(transport, Uri.parse('https://qa.example'));
      await api.saveConfigFile(
        configFile: '',
        subscriptionUrl: 'https://old.example/config.txt',
        autoUpdate: false,
        version: 'v1',
        cookie: null,
      );
      expect(transport.configFilePayloads.single['configFile'], '');

      transport.configFilePayloads.clear();
      await api.saveConfigFile(
        configFile: _fileJson,
        subscriptionUrl: '',
        autoUpdate: false,
        lastCheckTime: 'ts',
        version: 'v1',
        cookie: null,
      );
      expect(transport.configFilePayloads.single['configFile'], _fileJson);
      expect(transport.configFilePayloads.single['lastCheckTime'], 'ts');
    });

    test('config_file 400/409 错误可定位', () async {
      final transport = _SubTransport()
        ..configFileStatus = 400
        ..configFileBody = '{"error":"配置文件格式错误，请检查 JSON 语法"}';
      final api = AdminApi(transport, Uri.parse('https://qa.example'));
      await expectLater(
        api.saveConfigFile(
          configFile: 'not-json',
          subscriptionUrl: '',
          autoUpdate: false,
          version: 'v1',
          cookie: null,
        ),
        throwsA(
          isA<ApiException>()
              .having((e) => e.status, 'status', 400)
              .having((e) => e.message, 'message', contains('JSON 语法')),
        ),
      );

      transport.configFileStatus = 409;
      transport.configFileBody =
          '{"code":"VERSION_CONFLICT","error":"配置已变化，请保留草稿并刷新合并"}';
      await expectLater(
        api.saveConfigFile(
          configFile: _fileJson,
          subscriptionUrl: '',
          autoUpdate: false,
          version: 'v1',
          cookie: null,
        ),
        throwsA(
          isA<ApiException>()
              .having((e) => e.status, 'status', 409)
              .having((e) => e.message, 'message', contains('配置已变化')),
        ),
      );
    });
  });

  group('订阅控制器（模块 02）', () {
    late _SubTransport transport;

    setUp(() {
      transport = _SubTransport();
    });

    test('地址变化保存：先拉取再保存（configFile 为拉取内容）', () async {
      final parent = await _parent(transport);
      final controller = AdminSubscriptionController(
        api: AdminApi(transport, Uri.parse('https://qa.example')),
        parent: parent,
        cookieResolver: () => testSessionCookie,
      );
      controller.setUrl('https://new.example/config.txt');
      expect(controller.needsFetch, isTrue, reason: '地址变化需先拉取');
      transport.requests.clear();
      await controller.save();

      expect(controller.message, '订阅设置已保存');
      expect(
        transport.configFilePayloads.single['configFile'],
        '{"cache_time":60}',
      );
      expect(
        transport.configFilePayloads.single['subscriptionUrl'],
        'https://new.example/config.txt',
      );
      // 回读后版本与订阅地址推进。
      expect(parent.snapshot?.version, contains('v1'));
      expect(
        parent.snapshot?.subscription?.url,
        'https://new.example/config.txt',
      );
      parent.dispose();
      controller.dispose();
    });

    test('拉取失败保留旧值：不发起 config_file 写入', () async {
      final parent = await _parent(transport);
      final controller = AdminSubscriptionController(
        api: AdminApi(transport, Uri.parse('https://qa.example')),
        parent: parent,
        cookieResolver: () => testSessionCookie,
      );
      controller.setUrl('https://new.example/config.txt');
      transport.fetchFails = true;
      await controller.fetch();
      expect(controller.message, '拉取配置失败');
      expect(controller.fetchedContent, isEmpty);

      await controller.save();
      expect(controller.message, '未拉取到有效配置，订阅设置未保存');
      expect(transport.configFilePayloads, isEmpty);
      expect(
        parent.snapshot?.subscription?.url,
        'https://old.example/config.txt',
        reason: '拉取失败保留旧订阅设置',
      );
      parent.dispose();
      controller.dispose();
    });

    test('仅改自动更新：不覆盖文件内容', () async {
      final parent = await _parent(transport);
      final controller = AdminSubscriptionController(
        api: AdminApi(transport, Uri.parse('https://qa.example')),
        parent: parent,
        cookieResolver: () => testSessionCookie,
      );
      // 地址未变且已有来源 → 无需拉取。
      expect(controller.needsFetch, isFalse);
      controller.setAutoUpdate(false);
      await controller.save();

      final payload = transport.configFilePayloads.single;
      expect(payload.containsKey('configFile'), isFalse);
      expect(payload['autoUpdate'], isFalse);
      expect(controller.message, '订阅设置已保存');
      parent.dispose();
      controller.dispose();
    });

    test('空地址保存：关闭自动更新并保留现有配置文件', () async {
      final parent = await _parent(transport);
      final controller = AdminSubscriptionController(
        api: AdminApi(transport, Uri.parse('https://qa.example')),
        parent: parent,
        cookieResolver: () => testSessionCookie,
      );
      controller.setUrl('');
      expect(controller.autoUpdate, isFalse, reason: '清空地址自动关闭自动更新');
      await controller.save();

      final payload = transport.configFilePayloads.single;
      expect(payload.containsKey('configFile'), isFalse);
      expect(payload['subscriptionUrl'], '');
      expect(payload['autoUpdate'], isFalse);
      // 隔离样例：配置文件保留，自动更新关闭。
      expect(parent.snapshot?.configFile, isNotEmpty);
      expect(parent.snapshot?.subscription?.autoUpdate, isFalse);
      parent.dispose();
      controller.dispose();
    });
  });

  group('配置文件控制器（模块 03）', () {
    late _SubTransport transport;

    setUp(() {
      transport = _SubTransport();
    });

    test('配置提交但回读旧值时保留可编辑草稿与不一致提示', () async {
      transport.applyFileWrite = false;
      final parent = await _parent(transport);
      final controller = AdminConfigFileController(
        api: AdminApi(transport, Uri.parse('https://qa.example')),
        parent: parent,
        cookieResolver: () => testSessionCookie,
      );
      addTearDown(parent.dispose);
      addTearDown(controller.dispose);
      controller.setText('{"cache_time":3600}');
      await controller.save(clear: false);
      expect(controller.text, '{"cache_time":3600}');
      expect(controller.message, contains('回读与本次提交不一致'));
      expect(parent.snapshot?.configFile, _fileJson);
    });

    test('保存合法内容成功并回读', () async {
      final parent = await _parent(transport);
      final controller = AdminConfigFileController(
        api: AdminApi(transport, Uri.parse('https://qa.example')),
        parent: parent,
        cookieResolver: () => testSessionCookie,
      );
      controller.setText('{"cache_time":3600}');
      await controller.save(clear: false);
      expect(controller.message, '配置文件已更新');
      expect(parent.snapshot?.configFile, '{"cache_time":3600}');
      parent.dispose();
      controller.dispose();
    });

    test('校验失败保留旧值：非 JSON 不写入', () async {
      final parent = await _parent(transport);
      final controller = AdminConfigFileController(
        api: AdminApi(transport, Uri.parse('https://qa.example')),
        parent: parent,
        cookieResolver: () => testSessionCookie,
      );
      controller.setText('not json');
      await controller.save(clear: false);
      expect(controller.message, contains('JSON 语法'));
      expect(transport.configFilePayloads, isEmpty);
      expect(parent.snapshot?.configFile, _fileJson);
      controller.dispose();
    });

    test('服务器 400 校验失败同样保留旧值', () async {
      final parent = await _parent(transport);
      final controller = AdminConfigFileController(
        api: AdminApi(transport, Uri.parse('https://qa.example')),
        parent: parent,
        cookieResolver: () => testSessionCookie,
      );
      transport.configFileStatus = 400;
      transport.configFileBody = '{"error":"配置文件格式错误，请检查 JSON 语法"}';
      controller.setText('{"cache_time":3600}');
      await controller.save(clear: false);
      expect(controller.message, contains('JSON 语法'));
      expect(parent.snapshot?.configFile, _fileJson);
      parent.dispose();
      controller.dispose();
    });

    test('隔离样例清空：移除全部视频与直播源、文件分类，保留手工分类与订阅地址', () async {
      final parent = await _parent(transport);
      final controller = AdminConfigFileController(
        api: AdminApi(transport, Uri.parse('https://qa.example')),
        parent: parent,
        cookieResolver: () => testSessionCookie,
      );
      controller.setText('');
      await controller.save(clear: true);

      expect(controller.message, '配置已清空，来源已移除');
      final payload = transport.configFilePayloads.single;
      expect(payload['configFile'], '');
      // 隔离样例（模拟后端语义）：
      expect(parent.snapshot?.sourceCount, 0, reason: '视频源全部移除');
      expect(parent.snapshot?.liveCount, 0, reason: '直播源全部移除');
      expect(parent.snapshot?.configFile, '');
      expect(
        parent.snapshot?.subscription?.autoUpdate,
        isFalse,
        reason: '清空后自动更新关闭',
      );
      expect(
        parent.snapshot?.subscription?.url,
        'https://old.example/config.txt',
        reason: '订阅地址保留',
      );
      parent.dispose();
      controller.dispose();
    });
  });

  group('订阅与文件面板组件', () {
    testWidgets('取消保存不写入：订阅确认弹窗取消后无请求', (tester) async {
      final transport = _SubTransport();
      final parent = await _parent(transport);
      final sub = AdminSubscriptionController(
        api: AdminApi(transport, Uri.parse('https://qa.example')),
        parent: parent,
        cookieResolver: () => testSessionCookie,
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SafeArea(child: AdminSubscriptionPanel(controller: sub)),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('subscription-save')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('subscription-cancel')));
      await tester.pumpAndSettle();
      expect(transport.configFilePayloads, isEmpty, reason: '取消保存不写入');
    });

    testWidgets('取消保存不写入：覆盖配置文件取消后无请求', (tester) async {
      final transport = _SubTransport();
      final parent = await _parent(transport);
      final file = AdminConfigFileController(
        api: AdminApi(transport, Uri.parse('https://qa.example')),
        parent: parent,
        cookieResolver: () => testSessionCookie,
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SafeArea(child: AdminConfigFilePanel(controller: file)),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('config-file-save')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('file-cancel')));
      await tester.pumpAndSettle();
      expect(transport.configFilePayloads, isEmpty, reason: '取消保存不写入');
    });

    testWidgets('保存订阅设置后返回不再误报站点草稿', (tester) async {
      final transport = _SubTransport();
      final parent = await _parent(transport);
      await tester.pumpWidget(
        MaterialApp(home: AdminShellPage(controller: parent)),
      );
      await tester.pumpAndSettle();
      await openAdminForm(tester, 'subscription');
      Future<void> tap(String key) async {
        final target = find.byKey(ValueKey(key));
        await tester.ensureVisible(target);
        await tester.pumpAndSettle();
        await tester.tap(target);
        await tester.pumpAndSettle();
      }

      await tap('subscription-auto-update');
      await tap('subscription-save');
      await tap('subscription-confirm');
      expect(transport.configFilePayloads, hasLength(1));
      expect(find.text('订阅设置已保存'), findsOneWidget);
      await tap('admin-form-back');
      expect(find.text('有未保存的修改'), findsNothing);
      expect(find.byKey(const ValueKey('admin-form-back')), findsNothing);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('有未保存的修改'), findsNothing);
      expect(find.byKey(const ValueKey('admin-close')), findsNothing);
    });

    testWidgets('后台外壳订阅页展示面板', (tester) async {
      final transport = _SubTransport();
      final parent = await _parent(transport);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SafeArea(child: AdminShellPage(controller: parent)),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await openAdminForm(tester, 'subscription');
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('subscription-url-field')),
        findsOneWidget,
      );
      await openAdminForm(tester, 'file');
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('config-file-field')), findsOneWidget);
    });
  });
}

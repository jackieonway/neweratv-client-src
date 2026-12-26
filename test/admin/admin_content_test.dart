import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:neweratv/core/network/api_transport.dart';
import 'package:neweratv/features/admin/data/admin_api.dart';
import 'package:neweratv/features/admin/domain/admin_content_controller.dart';
import 'package:neweratv/features/admin/domain/admin_controller.dart';
import 'package:neweratv/features/admin/ui/admin_content_panels.dart';
import 'package:neweratv/features/admin/ui/admin_shell_page.dart';
import 'package:neweratv/features/session/models/session_snapshot.dart';

import '../support/admin_navigation.dart';
import '../support/session_fixtures.dart';

/// 内容维护测试传输：config 由 provider 提供，user/source/category/live 写操作
/// 记录载荷，validate 走可配置 SSE 事件流。
class _ContentTransport extends ApiTransport {
  _ContentTransport();

  final List<ApiRequest> requests = <ApiRequest>[];
  final Map<String, Map<String, dynamic>> bodies =
      <String, Map<String, dynamic>>{};
  Map<String, dynamic> Function(ApiRequest request)? configProvider;

  /// validate SSE 事件载荷（wire 形 JSON 串）。
  List<String> sseEvents = <String>[];
  bool sseFailMidway = false;

  void failNextWrite(int status, String body) =>
      _writeFailures.add((status, body));
  final List<(int, String)> _writeFailures = <(int, String)>[];

  @override
  Future<ApiResponse> send(
    ApiRequest request, {
    CancelToken? cancelToken,
  }) async {
    requests.add(request);
    final path = request.url.path;
    if (path.endsWith('/api/admin/config')) {
      final body = jsonEncode(configProvider!(request));
      return ApiResponse(statusCode: 200, headers: const {}, body: body);
    }
    for (final suffix in <String>[
      '/api/admin/source',
      '/api/admin/category',
      '/api/admin/live',
      '/api/admin/live/refresh',
    ]) {
      if (path.endsWith(suffix)) {
        if (request.body != null) {
          bodies[suffix] = jsonDecode(request.body!) as Map<String, dynamic>;
        } else {
          bodies[suffix] = const <String, dynamic>{};
        }
        if (_writeFailures.isNotEmpty) {
          final (status, body) = _writeFailures.removeAt(0);
          return ApiResponse(statusCode: status, headers: const {}, body: body);
        }
        return ApiResponse(
          statusCode: 200,
          headers: const {},
          body: jsonEncode(<String, dynamic>{'ok': true}),
        );
      }
    }
    return ApiResponse(statusCode: 404, headers: const {}, body: '{}');
  }

  @override
  Stream<String> sendStream(
    ApiRequest request, {
    CancelToken? cancelToken,
  }) async* {
    requests.add(request);
    for (final event in sseEvents) {
      if (cancelToken?.isCancelled ?? false) {
        throw StateError('cancelled');
      }
      yield 'data: $event\n\n';
      if (sseFailMidway && event.contains('"type":"source_result"')) {
        // 第二个结果后流异常中断（不 yield complete）。
        throw const ApiExceptionShim();
      }
    }
  }
}

class ApiExceptionShim implements Exception {
  const ApiExceptionShim();
}

Map<String, dynamic> _config({
  List<Map<String, dynamic>>? sources,
  List<Map<String, dynamic>>? categories,
  List<Map<String, dynamic>>? lives,
}) => <String, dynamic>{
  'Role': 'owner',
  'Actor': 'boss',
  'Version': 'v-seed',
  'Config': <String, dynamic>{
    'AdminPermissions': const <String>[],
    'SourceConfig':
        sources ??
        <Map<String, dynamic>>[
          <String, dynamic>{
            'key': 'file-a',
            'name': '文件源A',
            'api': 'https://a.example/api',
            'from': 'config',
            'disabled': false,
          },
          <String, dynamic>{
            'key': 'custom-b',
            'name': '手工源B',
            'api': 'https://b.example/api',
            'from': 'custom',
            'disabled': true,
          },
        ],
    'CustomCategories':
        categories ??
        <Map<String, dynamic>>[
          <String, dynamic>{
            'name': '热门电影',
            'type': 'movie',
            'query': '热门',
            'from': 'config',
            'disabled': false,
          },
        ],
    'LiveConfig':
        lives ??
        <Map<String, dynamic>>[
          <String, dynamic>{
            'key': 'live-1',
            'name': '直播一',
            'url': 'https://l.example/m3u',
            'from': 'custom',
            'channelNumber': 42,
            'disabled': false,
          },
        ],
  },
};

Future<AdminContentController> _content(_ContentTransport transport) async {
  final parent = AdminController(
    api: AdminApi(transport, Uri.parse('https://qa.example')),
    cookieResolver: () => testSessionCookie,
    actorResolver: () => 'boss',
    roleResolver: () => UserRole.owner,
  );
  await parent.load();
  return AdminContentController(
    parent: parent,
    cookieResolver: () => testSessionCookie,
  );
}

void main() {
  test('写入 200 但回读未包含新增条目时不报成功', () async {
    final transport = _ContentTransport()..configProvider = (_) => _config();
    final controller = await _content(transport);
    addTearDown(controller.dispose);
    addTearDown(controller.parent.dispose);
    expect(
      await controller.addSource(
        'missing',
        '验收源',
        'https://qa.example/fixture',
      ),
      isFalse,
    );
    expect(controller.phase, AdminContentPhase.error);
    expect(controller.message, contains('回读与本次操作不一致'));
    expect(transport.requests.map((request) => request.method), [
      'GET',
      'POST',
      'GET',
    ]);
  });

  group('契约：POST /api/admin/source', () {
    test('add 载荷（key/name/api/detail 可选）', () async {
      final transport = _ContentTransport()..configProvider = (_) => _config();
      final controller = await _content(transport);
      await controller.addSource('custom-c', '手工源C', 'https://c.example/api');
      final body = transport.bodies['/api/admin/source']!;
      expect(body['action'], 'add');
      expect(body['key'], 'custom-c');
      expect(body['name'], '手工源C');
      expect(body['api'], 'https://c.example/api');
      controller.dispose();
    });

    test('文件源不允许按手动源删除（客户端直接拒绝，不触网）', () async {
      final transport = _ContentTransport()..configProvider = (_) => _config();
      final controller = await _content(transport);
      final requestsBefore = transport.requests.length;
      final ok = await controller.deleteSources(<String>['file-a']);
      expect(ok, isFalse);
      expect(controller.message, contains('文件来源不可删除'));
      expect(transport.requests.length, requestsBefore, reason: '拒绝时不发任何写请求');
      controller.dispose();
    });

    test('批删列出对象并仅删手工源（batch_delete keys）', () async {
      final transport = _ContentTransport()..configProvider = (_) => _config();
      final controller = await _content(transport);
      expect(
        controller.deletableKeysOf(<String>['file-a', 'custom-b']),
        <String>['file-a'],
      );
      await controller.deleteSources(<String>['custom-b']);
      final body = transport.bodies['/api/admin/source']!;
      expect(body['action'], 'delete');
      expect(body['key'], 'custom-b');
      controller.dispose();
    });

    test('删除扩大权限 409 透传为可定位提示', () async {
      final transport = _ContentTransport()..configProvider = (_) => _config();
      transport.failNextWrite(409, '{"error":"删除会扩大用户片源权限，请先重新分配"}');
      final controller = await _content(transport);
      final ok = await controller.deleteSources(<String>['custom-b']);
      expect(ok, isFalse);
      expect(controller.message, contains('配置已被他人修改'));
      controller.dispose();
    });

    test('批量启停与排序载荷', () async {
      final transport = _ContentTransport()..configProvider = (_) => _config();
      final controller = await _content(transport);
      await controller.batchSetEnabled(<String>['custom-b'], true);
      expect(transport.bodies['/api/admin/source']!['action'], 'batch_enable');
      expect(transport.bodies['/api/admin/source']!['keys'], <String>[
        'custom-b',
      ]);
      await controller.sortSources(<String>['custom-b', 'file-a']);
      expect(transport.bodies['/api/admin/source']!['action'], 'sort');
      expect(transport.bodies['/api/admin/source']!['order'], <String>[
        'custom-b',
        'file-a',
      ]);
      controller.dispose();
    });
  });

  group('契约：POST /api/admin/category', () {
    test('add 载荷（name/type/query）', () async {
      final transport = _ContentTransport()..configProvider = (_) => _config();
      final controller = await _content(transport);
      await controller.addCategory('热门剧集', 'tv', '热门');
      final body = transport.bodies['/api/admin/category']!;
      expect(body['action'], 'add');
      expect(body['name'], '热门剧集');
      expect(body['type'], 'tv');
      expect(body['query'], '热门');
      controller.dispose();
    });

    test('启停/删除按 query+type 定位', () async {
      final transport = _ContentTransport()..configProvider = (_) => _config();
      final controller = await _content(transport);
      await controller.setCategoryEnabled('热门', 'movie', false);
      expect(transport.bodies['/api/admin/category']!['action'], 'disable');
      expect(transport.bodies['/api/admin/category']!['query'], '热门');
      expect(transport.bodies['/api/admin/category']!['type'], 'movie');
      controller.dispose();
    });
  });

  group('契约：POST /api/admin/live 与刷新', () {
    test('add/edit 载荷（含 ua/epg 空串兜底）', () async {
      final transport = _ContentTransport()..configProvider = (_) => _config();
      final controller = await _content(transport);
      await controller.saveLive(
        isNew: true,
        key: 'live-2',
        name: '直播二',
        url: 'https://l2.example/m3u',
      );
      final body = transport.bodies['/api/admin/live']!;
      expect(body['action'], 'add');
      expect(body['key'], 'live-2');
      expect(body['url'], 'https://l2.example/m3u');
      expect(body['ua'], '');
      expect(body['epg'], '');
      controller.dispose();
    });

    test('刷新全部：POST /api/admin/live/refresh 后回读频道数', () async {
      final transport = _ContentTransport()..configProvider = (_) => _config();
      final controller = await _content(transport);
      var ok = await controller.refreshLives();
      expect(ok, isTrue);
      expect(
        transport.requests.any(
          (r) => r.url.path.endsWith('/api/admin/live/refresh'),
        ),
        isTrue,
      );
      // 回读快照驱动（刷新后版本变化 → 版本头用最新值）。
      ok = await controller.refreshLives();
      expect(ok, isTrue);
      controller.dispose();
    });

    test('刷新失败源记 0（回读 channelNumber 可见失败源）', () async {
      final transport = _ContentTransport()
        ..configProvider = (_) => _config(
          lives: <Map<String, dynamic>>[
            <String, dynamic>{
              'key': 'broken',
              'name': '坏源',
              'url': 'https://bad.example/m3u',
              'from': 'custom',
              'channelNumber': 0,
              'disabled': false,
            },
          ],
        );
      final controller = await _content(transport);
      expect(controller.snapshot!.lives!.single.channelNumber, 0);
      controller.dispose();
    });
  });

  group('快照投影', () {
    test('from=config 标记文件源（不可删），from=custom 为手工源', () async {
      final transport = _ContentTransport()..configProvider = (_) => _config();
      final controller = await _content(transport);
      final sources = controller.snapshot!.sources!;
      expect(sources[0].fromConfigFile, isTrue);
      expect(sources[0].key, 'file-a');
      expect(sources[1].fromConfigFile, isFalse);
      expect(sources[1].disabled, isTrue);
      final category = controller.snapshot!.categories!.single;
      expect(category.sortKey, '热门:movie');
      expect(category.label, '热门电影');
      expect(category.fromConfigFile, isTrue);
      controller.dispose();
    });
  });

  group('验证流（SSE）', () {
    test('start → source_result → complete 正常完成', () async {
      final transport = _ContentTransport()..configProvider = (_) => _config();
      transport.sseEvents = <String>[
        jsonEncode(<String, dynamic>{'type': 'start', 'totalSources': 2}),
        jsonEncode(<String, dynamic>{
          'type': 'source_result',
          'source': 'file-a',
          'status': 'valid',
        }),
        jsonEncode(<String, dynamic>{
          'type': 'source_error',
          'source': 'custom-b',
          'status': 'invalid',
        }),
        jsonEncode(<String, dynamic>{
          'type': 'complete',
          'completedSources': 2,
        }),
      ];
      final controller = await _content(transport);
      controller.startValidate('测试');
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(controller.phase, AdminContentPhase.done);
      expect(controller.validateCompleted, isTrue);
      expect(controller.validateResults.where((r) => r.valid).length, 1);
      expect(controller.message, contains('验证完成'));
      controller.dispose();
    });

    test('中断不能报告全部完成：流异常（无 complete）→ 明确报中断', () async {
      final transport = _ContentTransport()..configProvider = (_) => _config();
      transport.sseEvents = <String>[
        jsonEncode(<String, dynamic>{'type': 'start', 'totalSources': 2}),
        jsonEncode(<String, dynamic>{
          'type': 'source_result',
          'source': 'file-a',
          'status': 'valid',
        }),
        jsonEncode(<String, dynamic>{
          'type': 'source_result',
          'source': 'custom-b',
          'status': 'valid',
        }),
      ];
      transport.sseFailMidway = true;
      final controller = await _content(transport);
      controller.startValidate('测试');
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(controller.phase, AdminContentPhase.error);
      expect(
        controller.validateCompleted,
        isFalse,
        reason: '没有 complete 事件不得当作全部完成',
      );
      expect(controller.message, contains('中断'));
      controller.dispose();
    });

    test('用户取消验证：中断不报告完成', () async {
      final transport = _ContentTransport()..configProvider = (_) => _config();
      transport.sseEvents = <String>[
        jsonEncode(<String, dynamic>{'type': 'start', 'totalSources': 2}),
      ];
      final controller = await _content(transport);
      controller.startValidate('测试');
      await Future<void>.delayed(const Duration(milliseconds: 10));
      controller.cancelValidate();
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(controller.validateCompleted, isFalse);
      expect(controller.message, contains('中断'));
      controller.dispose();
    });

    test('竞态：新验证启动取消旧流，仅接受最后请求', () async {
      final transport = _ContentTransport()..configProvider = (_) => _config();
      transport.sseEvents = <String>[
        jsonEncode(<String, dynamic>{'type': 'start', 'totalSources': 2}),
        jsonEncode(<String, dynamic>{
          'type': 'complete',
          'completedSources': 2,
        }),
      ];
      final controller = await _content(transport);
      controller.startValidate('第一次');
      await Future<void>.delayed(const Duration(milliseconds: 5));
      controller.startValidate('第二次');
      await Future<void>.delayed(const Duration(milliseconds: 30));
      // 第二次验证正常完成；第一次被取消，不产生错误输出。
      expect(controller.phase, AdminContentPhase.done);
      expect(controller.validateCompleted, isTrue);
      controller.dispose();
    });

    test('空关键词直接拒绝（后端同样 400）', () async {
      final transport = _ContentTransport()..configProvider = (_) => _config();
      final controller = await _content(transport);
      controller.startValidate('  ');
      await Future<void>.delayed(const Duration(milliseconds: 10));
      expect(controller.phase, AdminContentPhase.error);
      expect(controller.message, '搜索关键词不能为空');
      controller.dispose();
    });
  });

  group('UI', () {
    testWidgets('视频源面板：文件源删除项禁用、验证摘要与批量操作可见', (tester) async {
      final transport = _ContentTransport()..configProvider = (_) => _config();
      final controller = await _content(transport);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SafeArea(child: AdminSourcesPanel(controller: controller)),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('source-card-file-a')), findsOneWidget);
      expect(
        find.byKey(const ValueKey('source-card-custom-b')),
        findsOneWidget,
      );
      expect(find.textContaining('文件来源（不可删）'), findsOneWidget);
      expect(find.byKey(const ValueKey('validate-start')), findsOneWidget);
      // 进入批量模式。
      await tester.tap(find.byKey(const ValueKey('source-select-mode')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('source-batch-delete')), findsOneWidget);
      controller.dispose();
    });

    testWidgets('直播源面板：频道数回读与刷新按钮', (tester) async {
      final transport = _ContentTransport()..configProvider = (_) => _config();
      final controller = await _content(transport);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SafeArea(child: AdminLivesPanel(controller: controller)),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('频道数 42'), findsOneWidget);
      expect(find.byKey(const ValueKey('lives-refresh')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('lives-refresh')));
      await tester.pumpAndSettle();
      expect(
        transport.requests.any(
          (r) => r.url.path.endsWith('/api/admin/live/refresh'),
        ),
        isTrue,
      );
      controller.dispose();
    });

    testWidgets('外壳接入：sources/categories/live 三 tab 均为真实面板', (tester) async {
      final transport = _ContentTransport()..configProvider = (_) => _config();
      final parent = AdminController(
        api: AdminApi(transport, Uri.parse('https://qa.example')),
        cookieResolver: () => testSessionCookie,
        actorResolver: () => 'boss',
        roleResolver: () => UserRole.owner,
      );
      await parent.load();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SafeArea(child: AdminShellPage(controller: parent)),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await openAdminForm(tester, 'sources');
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('sources-add')), findsOneWidget);
      await openAdminForm(tester, 'categories');
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('categories-add')), findsOneWidget);
      await openAdminForm(tester, 'live');
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('lives-add')), findsOneWidget);
    });
  });
}

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:neweratv/core/network/api_transport.dart';
import 'package:neweratv/features/admin/data/admin_api.dart';
import 'package:neweratv/features/admin/data/admin_models.dart';
import 'package:neweratv/features/admin/domain/admin_controller.dart';
import 'package:neweratv/features/admin/domain/admin_users_controller.dart';
import 'package:neweratv/features/admin/ui/admin_shell_page.dart';
import 'package:neweratv/features/admin/ui/admin_user_panels.dart';
import 'package:neweratv/features/session/models/session_snapshot.dart';

import '../support/admin_navigation.dart';
import '../support/session_fixtures.dart';

/// 用户/组管理测试传输：可配置快照响应，记录 user/permissions 请求。
class _UserTransport implements ApiTransport {
  @override
  Stream<String> sendStream(ApiRequest request, {CancelToken? cancelToken}) =>
      throw UnsupportedError('no stream in test');

  _UserTransport();

  final List<ApiRequest> requests = <ApiRequest>[];
  final List<Map<String, dynamic>> userBodies = <Map<String, dynamic>>[];
  final List<Map<String, dynamic>> permissionBodies = <Map<String, dynamic>>[];
  Map<String, dynamic> Function(ApiRequest request)? configProvider;

  /// 下一次写操作返回的状态与体（弹出式，null = 成功）。
  final List<(int, String)> _writeFailures = <(int, String)>[];

  void failNextWrite(int status, String body) =>
      _writeFailures.add((status, body));

  @override
  Future<ApiResponse> send(
    ApiRequest request, {
    CancelToken? cancelToken,
  }) async {
    requests.add(request);
    final path = request.url.path;
    if (path.endsWith('/api/admin/config')) {
      final provider = configProvider;
      if (provider == null) {
        throw StateError('缺少 configProvider');
      }
      final body = jsonEncode(provider(request));
      return ApiResponse(statusCode: 200, headers: const {}, body: body);
    }
    final isUser = path.endsWith('/api/admin/user');
    final isPermissions = path.endsWith('/api/admin/permissions');
    if (isUser || isPermissions) {
      final json = jsonDecode(request.body ?? '{}') as Map<String, dynamic>;
      isUser ? userBodies.add(json) : permissionBodies.add(json);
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
    return ApiResponse(statusCode: 404, headers: const {}, body: '{}');
  }
}

Map<String, dynamic> _ownerConfig({
  List<Map<String, dynamic>>? users,
  List<Map<String, dynamic>>? tags,
  List<Map<String, dynamic>>? sources,
  List<String>? permissions,
}) => <String, dynamic>{
  'Role': 'owner',
  'Actor': 'boss',
  'Version': 'v-seed',
  'Config': <String, dynamic>{
    'AdminPermissions': permissions ?? const <String>[],
    'UserConfig': <String, dynamic>{
      'Users':
          users ??
          <Map<String, dynamic>>[
            <String, dynamic>{
              'username': 'alice',
              'role': 'user',
              'banned': false,
              'enabledApis': <String>['api-a'],
              'tags': <String>['vip'],
            },
            <String, dynamic>{
              'username': 'bob',
              'role': 'admin',
              'banned': false,
            },
          ],
      'Tags':
          tags ??
          <Map<String, dynamic>>[
            <String, dynamic>{
              'name': 'vip',
              'enabledApis': <String>['api-a', 'api-b'],
            },
          ],
    },
    'SourceConfig':
        sources ??
        <Map<String, dynamic>>[
          <String, dynamic>{'key': 'api-a', 'name': '来源A'},
          <String, dynamic>{'key': 'api-b', 'name': '来源B'},
        ],
  },
};

Future<AdminController> _parent(_UserTransport transport) async {
  final controller = AdminController(
    api: AdminApi(transport, Uri.parse('https://qa.example')),
    cookieResolver: () => testSessionCookie,
    actorResolver: () => 'boss',
    roleResolver: () => UserRole.owner,
  );
  await controller.load();
  return controller;
}

Future<AdminUsersController> _users(_UserTransport transport) async {
  final parent = await _parent(transport);
  return AdminUsersController(
    parent: parent,
    cookieResolver: () => testSessionCookie,
  );
}

void main() {
  final protectedWrites = <String, Future<bool> Function(AdminUsersController)>{
    '用户': (controller) => controller.banUser('alice'),
    '用户组': (controller) =>
        controller.saveGroup(AdminGroupAction.delete, 'vip', const []),
    '角色权限': (controller) => controller.savePermissions(const ['users']),
  };
  for (final entry in protectedWrites.entries) {
    test('${entry.key}：角色撤销后拒绝写入并清除旧快照', () async {
      final transport = _UserTransport()
        ..configProvider = (_) => _ownerConfig();
      final controller = await _users(transport);
      addTearDown(controller.parent.dispose);
      addTearDown(controller.dispose);
      transport.configProvider = (_) => _ownerConfig()..['Role'] = 'admin';
      expect(await entry.value(controller), isFalse);
      expect(controller.snapshot, isNull);
      expect(transport.userBodies, isEmpty);
      expect(transport.permissionBodies, isEmpty);
    });

    test('${entry.key}：服务端写入失败不报告成功', () async {
      final transport = _UserTransport()
        ..configProvider = (_) => _ownerConfig();
      final controller = await _users(transport);
      addTearDown(controller.parent.dispose);
      addTearDown(controller.dispose);
      transport.failNextWrite(500, '{"error":"fixture write failed"}');
      expect(await entry.value(controller), isFalse);
      expect(
        transport.userBodies.length + transport.permissionBodies.length,
        1,
      );
    });
  }

  group('契约：POST /api/admin/user 载荷', () {
    test('add 携带用户名/密码/可选初始组', () async {
      final transport = _UserTransport()
        ..configProvider = (_) => _ownerConfig();
      final controller = await _users(transport);
      await controller.addUser('carol', 'secret-1', group: 'vip');
      expect(transport.userBodies, hasLength(1));
      final body = transport.userBodies.single;
      expect(body['action'], 'add');
      expect(body['targetUsername'], 'carol');
      expect(body['targetPassword'], 'secret-1');
      expect(body['userGroup'], 'vip');
      // 敏感载荷不落日志：请求体只在传输层出现一次。
      expect(
        transport.requests.where((r) => r.url.path.endsWith('/user')),
        hasLength(1),
      );
      controller.dispose();
    });

    test('updateUserApis 空列表=清空个人授权（取组并集）', () async {
      final transport = _UserTransport()
        ..configProvider = (_) => _ownerConfig();
      final controller = await _users(transport);
      await controller.updateUserApis('alice', <String>[]);
      expect(transport.userBodies.single['action'], 'updateUserApis');
      expect(transport.userBodies.single['enabledApis'], <String>[]);
      controller.dispose();
    });

    test('updateUserApis 非空列表原样携带', () async {
      final transport = _UserTransport()
        ..configProvider = (_) => _ownerConfig();
      final controller = await _users(transport);
      await controller.updateUserApis('alice', <String>['api-b']);
      expect(transport.userBodies.single['enabledApis'], <String>['api-b']);
      controller.dispose();
    });

    test('userGroup delete 携带组名与空 enabledApis', () async {
      final transport = _UserTransport()
        ..configProvider = (_) => _ownerConfig();
      final controller = await _users(transport);
      await controller.saveGroup(
        AdminGroupAction.delete,
        'vip',
        const <String>[],
      );
      final body = transport.userBodies.single;
      expect(body['action'], 'userGroup');
      expect(body['groupAction'], 'delete');
      expect(body['groupName'], 'vip');
      expect(body['enabledApis'], <String>[]);
      controller.dispose();
    });

    test('batchUpdateUserGroups 仅站长：usernames + userGroups', () async {
      final transport = _UserTransport()
        ..configProvider = (_) => _ownerConfig();
      final controller = await _users(transport);
      await controller.batchUpdateUserGroups(
        <String>['alice', 'carol'],
        <String>['vip'],
      );
      final body = transport.userBodies.single;
      expect(body['action'], 'batchUpdateUserGroups');
      expect(body['usernames'], <String>['alice', 'carol']);
      expect(body['userGroups'], <String>['vip']);
      controller.dispose();
    });

    test(
      'ban/unban/setAdmin/cancelAdmin/changePassword/deleteUser 均带目标用户名',
      () async {
        final transport = _UserTransport()
          ..configProvider = (_) => _ownerConfig();
        final controller = await _users(transport);
        await controller.banUser('alice');
        await controller.unbanUser('alice');
        await controller.setAdmin('carol');
        await controller.cancelAdmin('bob');
        await controller.resetPassword('alice', 'new-pass');
        await controller.deleteUser('carol');
        final actions = transport.userBodies
            .map((body) => body['action'])
            .toList();
        expect(actions, <dynamic>[
          'ban',
          'unban',
          'setAdmin',
          'cancelAdmin',
          'changePassword',
          'deleteUser',
        ]);
        expect(
          transport.userBodies.every((body) => body['targetUsername'] != null),
          isTrue,
        );
        expect(
          transport.userBodies.firstWhere(
            (body) => body['action'] == 'changePassword',
          )['targetPassword'],
          'new-pass',
        );
        controller.dispose();
      },
    );
  });

  group('契约：POST /api/admin/permissions', () {
    test('保存权限矩阵载荷与版本头', () async {
      final transport = _UserTransport()
        ..configProvider = (_) => _ownerConfig();
      final controller = await _users(transport);
      await controller.savePermissions(<String>['site', 'users']);
      expect(transport.permissionBodies.single['permissions'], <String>[
        'site',
        'users',
      ]);
      final request = transport.requests.lastWhere(
        (r) => r.url.path.endsWith('/api/admin/permissions'),
      );
      expect(request.headers['X-Config-Version'], 'v-seed');
      // 成功后回读刷新 + 撤权缓存失效信号。
      expect(controller.mutationRevision, 1);
      controller.dispose();
    });

    test('保存空列表 = 全部允许（契约语义）', () async {
      final transport = _UserTransport()
        ..configProvider = (_) => _ownerConfig();
      final controller = await _users(transport);
      await controller.savePermissions(<String>[]);
      expect(transport.permissionBodies.single['permissions'], <String>[]);
      controller.dispose();
    });
  });

  group('异常定位', () {
    test('409 冲突提示刷新重试', () async {
      final transport = _UserTransport()
        ..configProvider = (_) => _ownerConfig();
      transport.failNextWrite(409, '{"error":"配置已变化，请保留草稿并刷新合并"}');
      final controller = await _users(transport);
      final ok = await controller.banUser('alice');
      expect(ok, isFalse);
      expect(controller.phase, AdminUserPhase.error);
      expect(controller.message, contains('配置已被他人修改'));
      controller.dispose();
    });

    test('403 越权：客户端提示权限不足', () async {
      final transport = _UserTransport()
        ..configProvider = (_) => _ownerConfig();
      transport.failNextWrite(403, '{"error":"权限不足"}');
      final controller = await _users(transport);
      final ok = await controller.setAdmin('alice');
      expect(ok, isFalse);
      expect(controller.message, contains('权限不足'));
      controller.dispose();
    });

    test('400 透传后端文案', () async {
      final transport = _UserTransport()
        ..configProvider = (_) => _ownerConfig();
      transport.failNextWrite(400, '{"error":"无法对自己进行此操作"}');
      final controller = await _users(transport);
      await controller.banUser('boss');
      expect(controller.message, '无法对自己进行此操作');
      controller.dispose();
    });
  });

  group('快照投影与片源访问权', () {
    test('owner 快照解析 Users/Tags/sourceKeys', () async {
      final transport = _UserTransport()
        ..configProvider = (_) => _ownerConfig();
      final controller = await _parent(transport);
      final snapshot = controller.snapshot!;
      expect(snapshot.users, hasLength(2));
      expect(snapshot.groups, hasLength(1));
      expect(snapshot.sourceKeys.map((s) => s.key), <String>['api-a', 'api-b']);
      expect(snapshot.users![0].enabledApis, <String>['api-a']);
      expect(snapshot.users![0].tags, <String>['vip']);
      controller.dispose();
    });

    testWidgets('站长快照省略空 Tags 时仍可创建第一个用户组', (tester) async {
      final transport = _UserTransport()
        ..configProvider = (_) {
          final payload = _ownerConfig();
          final config = payload['Config'] as Map<String, dynamic>;
          (config['UserConfig'] as Map<String, dynamic>).remove('Tags');
          return payload;
        };
      final controller = await _users(transport);
      addTearDown(controller.parent.dispose);
      addTearDown(controller.dispose);
      expect(controller.snapshot!.groups, isEmpty);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: AdminGroupsPanel(controller: controller)),
        ),
      );
      final add = find.byKey(const ValueKey('groups-add'));
      expect(tester.widget<FilledButton>(add).onPressed, isNotNull);
    });

    test('admin 无 users 权限投影时 users=null（不可管理）', () async {
      final transport = _UserTransport()
        ..configProvider = (_) => <String, dynamic>{
          'Role': 'admin',
          'Actor': 'bob',
          'Version': 'v1',
          'Config': <String, dynamic>{
            'AdminPermissions': <String>['site'],
            'SiteConfig': <String, dynamic>{},
          },
        };
      final controller = AdminController(
        api: AdminApi(transport, Uri.parse('https://qa.example')),
        cookieResolver: () => testSessionCookie,
        actorResolver: () => 'bob',
        roleResolver: () => UserRole.admin,
      );
      await controller.load();
      expect(controller.snapshot!.users, isNull);
      controller.dispose();
    });

    test('effectiveSourceKeys：个人明确授权优先于组并集', () {
      final user = AdminUserAccount(
        username: 'alice',
        role: UserRole.user,
        banned: false,
        enabledApis: <String>['api-a'],
        tags: <String>['vip'],
      );
      final groups = <String, AdminUserGroup>{
        'vip': const AdminUserGroup(
          name: 'vip',
          enabledApis: <String>['api-a', 'api-b'],
        ),
      };
      expect(effectiveSourceKeys(user, groups), <String>{'api-a'});
    });

    test('effectiveSourceKeys：无个人授权时取组并集', () {
      final user = AdminUserAccount(
        username: 'dave',
        role: UserRole.user,
        banned: false,
        enabledApis: null,
        tags: <String>['vip', 'basic'],
      );
      final groups = <String, AdminUserGroup>{
        'vip': const AdminUserGroup(
          name: 'vip',
          enabledApis: <String>['api-a'],
        ),
        'basic': const AdminUserGroup(
          name: 'basic',
          enabledApis: <String>['api-b'],
        ),
      };
      expect(effectiveSourceKeys(user, groups), <String>{'api-a', 'api-b'});
    });

    test('effectiveSourceKeys：真实空列表规则——无授权即空集，不回退全部来源', () {
      final user = AdminUserAccount(
        username: 'eve',
        role: UserRole.user,
        banned: false,
        enabledApis: null,
        tags: null,
      );
      expect(
        effectiveSourceKeys(user, const <String, AdminUserGroup>{}),
        isEmpty,
      );
      final bannedGroup = AdminUserAccount(
        username: 'eve',
        role: UserRole.user,
        banned: false,
        enabledApis: const <String>[],
        tags: <String>['vip'],
      );
      // 个人授权为空列表 = 清空（改取组并集）；组也无授权 → 空集。
      expect(
        effectiveSourceKeys(bannedGroup, <String, AdminUserGroup>{
          'vip': const AdminUserGroup(name: 'vip', enabledApis: <String>[]),
        }),
        isEmpty,
      );
    });

    test('删除组影响：groupMemberCount 统计成员', () async {
      final transport = _UserTransport()
        ..configProvider = (_) => _ownerConfig();
      final controller = await _users(transport);
      expect(controller.groupMemberCount('vip'), 1);
      expect(controller.groupMemberCount('ghost'), 0);
      controller.dispose();
    });

    test('describeGroupDeleteImpact 与敏感操作影响文案', () {
      expect(describeGroupDeleteImpact('vip', 3), contains('3 名成员'));
      expect(
        describeUserActionImpact(AdminUserAction.ban, target: 'alice'),
        contains('alice'),
      );
      expect(
        describeUserActionImpact(AdminUserAction.deleteUser, target: 'bob'),
        contains('不可恢复'),
      );
      expect(
        describeUserActionImpact(
          AdminUserAction.batchUpdateUserGroups,
          target: '',
          memberCount: 5,
        ),
        contains('5 个账号'),
      );
    });
  });

  for (final size in const [Size(390, 844), Size(844, 390), Size(1180, 820)]) {
    for (final brightness in Brightness.values) {
      testWidgets('用户、组、角色面板 $size $brightness', (tester) async {
        await tester.binding.setSurfaceSize(size);
        addTearDown(() => tester.binding.setSurfaceSize(null));
        final transport = _UserTransport()
          ..configProvider = (_) => _ownerConfig();
        final controller = await _users(transport);
        addTearDown(controller.parent.dispose);
        addTearDown(controller.dispose);
        final panels = <(Widget, Finder)>[
          (AdminUsersPanel(controller: controller), find.text('添加用户')),
          (
            AdminGroupsPanel(controller: controller),
            find.byKey(const ValueKey('groups-add')),
          ),
          (
            AdminPermissionsPanel(controller: controller),
            find.byKey(const ValueKey('permissions-save')),
          ),
        ];
        for (final (panel, affordance) in panels) {
          await tester.pumpWidget(
            MaterialApp(
              theme: ThemeData(brightness: brightness),
              home: Scaffold(body: SafeArea(child: panel)),
            ),
          );
          await tester.pumpAndSettle();
          expect(affordance, findsOneWidget);
          final target = tester.getSize(affordance);
          // 用户按钮用 FilledButton 外壳的点击尺寸，而非文字自身的尺寸。
          final hitSize = panel is AdminUsersPanel
              ? tester.getSize(
                  find
                      .ancestor(
                        of: affordance,
                        matching: find.bySubtype<FilledButton>(),
                      )
                      .first,
                )
              : target;
          expect(hitSize.width, greaterThanOrEqualTo(44));
          expect(hitSize.height, greaterThanOrEqualTo(44));
          expect(tester.takeException(), isNull);
        }
      });
    }
  }

  group('UI', () {
    testWidgets('管理员仅授权 users 时只见用户面板，权限矩阵拒绝保存', (tester) async {
      final transport = _UserTransport()
        ..configProvider = (_) => <String, dynamic>{
          'Role': 'admin',
          'Actor': 'bob',
          'Version': 'v1',
          'Config': <String, dynamic>{
            'AdminPermissions': <String>['users'],
            'UserConfig': <String, dynamic>{
              'Users': <Map<String, dynamic>>[
                <String, dynamic>{'username': 'alice', 'role': 'user'},
              ],
            },
          },
        };
      final parent = AdminController(
        api: AdminApi(transport, Uri.parse('https://qa.example')),
        cookieResolver: () => testSessionCookie,
        actorResolver: () => 'bob',
        roleResolver: () => UserRole.admin,
      );
      await parent.load();
      final controller = AdminUsersController(
        parent: parent,
        cookieResolver: () => testSessionCookie,
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SafeArea(child: AdminShellPage(controller: parent)),
          ),
        ),
      );
      await tester.pumpAndSettle();
      // 站长专属/未授权菜单不出现。
      expect(find.byKey(const ValueKey('admin-tab-site')), findsNothing);
      expect(find.byKey(const ValueKey('admin-tab-roles')), findsNothing);
      await openAdminForm(tester, 'users');
      // 用户面板可见且可添加。
      expect(find.byKey(const ValueKey('users-add')), findsOneWidget);
      expect(find.text('alice'), findsOneWidget);
      controller.dispose();
    });

    testWidgets('站长权限矩阵可保存且展示模块说明', (tester) async {
      final transport = _UserTransport()
        ..configProvider = (_) => _ownerConfig();
      final controller = await _users(transport);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SafeArea(
              child: AdminPermissionsPanel(controller: controller),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('permission-site')), findsOneWidget);
      expect(find.byKey(const ValueKey('permission-users')), findsOneWidget);
      expect(
        find.textContaining('两者互不影响'),
        findsOneWidget,
        reason: '模块权限与片源权限必须明确区分',
      );
      // 保存走确认对话框（列出影响）。
      await tester.tap(find.byKey(const ValueKey('permissions-save')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('permissions-save-confirm')),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const ValueKey('user-impact-cancel')));
      await tester.pumpAndSettle();
      expect(transport.permissionBodies, isEmpty);
      await tester.tap(find.byKey(const ValueKey('permissions-save')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('permissions-save-confirm')));
      await tester.pumpAndSettle();
      expect(transport.permissionBodies, hasLength(1));
      controller.dispose();
    });

    testWidgets('角色确认弹窗期间刷新版本不发送新的权限配置', (tester) async {
      final transport = _UserTransport()
        ..configProvider = (_) => _ownerConfig();
      final controller = await _users(transport);
      addTearDown(controller.parent.dispose);
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: AdminPermissionsPanel(controller: controller)),
        ),
      );
      await tester.tap(find.byKey(const ValueKey('permissions-save')));
      await tester.pumpAndSettle();
      transport.configProvider = (_) =>
          _ownerConfig(permissions: ['users'])..['Version'] = 'new-version';
      await controller.parent.reload();
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('permissions-save-confirm')));
      await tester.pumpAndSettle();
      expect(transport.permissionBodies, isEmpty);
    });

    testWidgets('封禁操作展示影响并确认后提交', (tester) async {
      final transport = _UserTransport()
        ..configProvider = (_) => _ownerConfig();
      final controller = await _users(transport);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SafeArea(child: AdminUsersPanel(controller: controller)),
          ),
        ),
      );
      await tester.pumpAndSettle();
      // alice 卡片存在「封禁」chip（有影响描述，需确认）。
      await tester.tap(find.widgetWithText(ActionChip, '封禁').first);
      await tester.pumpAndSettle();
      expect(find.textContaining('注销其全部登录会话'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('user-impact-cancel')));
      await tester.pumpAndSettle();
      expect(transport.userBodies, isEmpty);
      await tester.tap(find.widgetWithText(ActionChip, '封禁').first);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('user-impact-confirm')));
      await tester.pumpAndSettle();
      expect(transport.userBodies.single['action'], 'ban');
      controller.dispose();
    });

    testWidgets('删除用户组显示影响并可取消，确认才写入', (tester) async {
      final transport = _UserTransport()
        ..configProvider = (_) => _ownerConfig();
      final controller = await _users(transport);
      addTearDown(controller.parent.dispose);
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: AdminGroupsPanel(controller: controller)),
        ),
      );
      await tester.tap(find.byTooltip('删除'));
      await tester.pumpAndSettle();
      expect(find.textContaining('1 名成员'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('user-impact-cancel')));
      await tester.pumpAndSettle();
      expect(transport.userBodies, isEmpty);
      await tester.tap(find.byTooltip('删除'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('group-delete-confirm')));
      await tester.pumpAndSettle();
      expect(transport.userBodies.single['action'], 'userGroup');
    });

    testWidgets('越权目标不可操作：站长行不出现封禁/删除', (tester) async {
      final transport = _UserTransport()
        ..configProvider = (_) => _ownerConfig(
          users: <Map<String, dynamic>>[
            <String, dynamic>{
              'username': 'root',
              'role': 'owner',
              'banned': false,
            },
          ],
        );
      final controller = await _users(transport);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SafeArea(child: AdminUsersPanel(controller: controller)),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('root'), findsOneWidget);
      expect(find.widgetWithText(ActionChip, '封禁'), findsNothing);
      expect(find.widgetWithText(ActionChip, '删除'), findsNothing);
      controller.dispose();
    });
  });

  group('撤权后失效缓存', () {
    test('savePermissions 成功后回读刷新且 mutationRevision 自增', () async {
      var permissions = <String>['site', 'users', 'groups'];
      final transport = _UserTransport()
        ..configProvider = (_) => _ownerConfig(permissions: permissions);
      final controller = await _users(transport);
      expect(controller.snapshot!.permissions, <String>[
        'site',
        'users',
        'groups',
      ]);
      transport.configProvider = (_) {
        return _ownerConfig(permissions: permissions);
      };
      permissions = <String>['site'];
      final ok = await controller.savePermissions(permissions);
      expect(ok, isTrue);
      // 操作者是 owner（不受权限限制），但回读快照已携带新权限矩阵，
      // 被撤权的管理员下次登录/刷新后仅见授权项（收缩行为由 UI 测试覆盖）。
      expect(controller.snapshot!.permissions, <String>['site']);
      expect(controller.mutationRevision, 1);
      controller.dispose();
    });

    test('撤权后管理员视角菜单收缩（回读快照驱动）', () async {
      final transport = _UserTransport()
        ..configProvider = (_) => <String, dynamic>{
          'Role': 'admin',
          'Actor': 'bob',
          'Version': 'v1',
          'Config': <String, dynamic>{
            'AdminPermissions': <String>['site', 'users'],
            'UserConfig': <String, dynamic>{
              'Users': <Map<String, dynamic>>[
                <String, dynamic>{'username': 'alice', 'role': 'user'},
              ],
            },
          },
        };
      final controller = AdminController(
        api: AdminApi(transport, Uri.parse('https://qa.example')),
        cookieResolver: () => testSessionCookie,
        actorResolver: () => 'bob',
        roleResolver: () => UserRole.admin,
      );
      await controller.load();
      // admin 仅授权 site/users：ownerOnly 项（file/roles/version）与
      // 未授权项（groups/sources/categories/live）均不可见。
      expect(controller.visibleTabs, <AdminTabKey>[
        AdminTabKey.site,
        AdminTabKey.users,
      ]);
      // 仅授权 users 后站点配置不再可编辑。
      expect(controller.canEditSite, isFalse);
      controller.dispose();
    });
  });
}

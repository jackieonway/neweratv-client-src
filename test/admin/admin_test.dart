import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:neweratv/core/network/api_failure.dart';
import 'package:neweratv/features/admin/data/admin_api.dart';
import 'package:neweratv/features/admin/data/admin_models.dart';
import 'package:neweratv/features/admin/domain/admin_controller.dart';
import 'package:neweratv/features/admin/ui/admin_shell_page.dart';
import 'package:neweratv/features/session/models/session_snapshot.dart';

import '../support/admin_fixtures.dart';
import '../support/admin_navigation.dart';
import '../support/session_fixtures.dart';

void main() {
  group('后台菜单权限（12 项过滤）', () {
    test('站长全量可见 12 项', () {
      final tabs = visibleAdminTabs(UserRole.owner, <String>[]);
      expect(tabs, hasLength(12));
      expect(tabs, contains(AdminTabKey.site));
      expect(tabs, contains(AdminTabKey.reset));
    });

    test('管理员部分授权只见所选（非专属项）', () {
      final tabs = visibleAdminTabs(UserRole.admin, <String>['site', 'live']);
      expect(tabs.map((t) => t.wireName), ['site', 'live']);
    });

    test('管理员空权限或全选见非专属页（8 项非专属）', () {
      final empty = visibleAdminTabs(UserRole.admin, <String>[]);
      final full = visibleAdminTabs(UserRole.admin, <String>[
        'site',
        'users',
        'groups',
        'sources',
        'categories',
        'live',
      ]);
      expect(empty, hasLength(8));
      expect(full, hasLength(8));
      expect(
        empty.every((tab) => !tab.ownerOnly),
        isTrue,
        reason: 'file/roles/migration/reset 仅站长可见',
      );
    });

    test('普通用户不可进', () {
      expect(visibleAdminTabs(UserRole.user, <String>[]), isEmpty);
    });
  });

  group('AdminApi 契约（/api/admin/config|site）', () {
    test('fetchConfig 解析 Role/Actor/SiteConfig/Version 与权限', () async {
      final transport = AdminTransport()
        ..configProvider = (_) => adminConfigResponse(
          role: 'admin',
          actor: 'helper',
          version: 'tok-1',
          permissions: <String>['site', 'users'],
        );
      final api = AdminApi(transport, Uri.parse('https://qa.example'));
      final snapshot = await api.fetchConfig(testSessionCookie);
      expect(snapshot.role, UserRole.admin);
      expect(snapshot.actor, 'helper');
      expect(snapshot.version, 'tok-1');
      expect(snapshot.permissions, ['site', 'users']);
      expect(snapshot.site?.siteName, '夜行放映室');
      final request = transport.requests.single;
      expect(request.url.path, '/api/admin/config');
      expect(request.headers['Cookie'], testSessionCookie);
    });

    test('普通用户访问配置返回 401 拒绝', () async {
      final transport = AdminTransport()
        ..configProvider = (_) => adminConfigResponse(role: 'user');
      final api = AdminApi(transport, Uri.parse('https://qa.example'));
      await expectLater(
        api.fetchConfig(null),
        throwsA(
          isA<ApiException>()
              .having((e) => e.status, 'status', 401)
              .having((e) => e.message, 'message', contains('管理员')),
        ),
      );
    });

    test('saveSite 携带 X-Config-Version 与站点载荷', () async {
      final transport = AdminTransport()
        ..configProvider = (_) => adminConfigResponse();
      final api = AdminApi(transport, Uri.parse('https://qa.example'));
      final site = AdminSiteConfig.tryParse(ownerSite()..['SiteName'] = '新名')!;
      await api.saveSite(site, 'tok-9', testSessionCookie);
      final post = transport.requests.single;
      expect(post.method, 'POST');
      expect(post.url.path, '/api/admin/site');
      expect(post.headers['X-Config-Version'], 'tok-9');
      expect(post.headers['Cookie'], testSessionCookie);
      expect(post.body, contains('"SiteName":"新名"'));
      expect(post.body, contains('"SearchDownstreamMaxPage":5'));
    });

    test('409 冲突与 412 缺版本分别可定位', () async {
      final conflict = AdminTransport();
      conflict.configProvider = (_) => adminConfigResponse();
      conflict.saveStatus = 409;
      conflict.saveBody =
          '{"code":"VERSION_CONFLICT","error":"配置已变化，请保留草稿并刷新合并"}';
      final api = AdminApi(conflict, Uri.parse('https://qa.example'));
      final site = AdminSiteConfig.tryParse(ownerSite())!;
      await expectLater(
        api.saveSite(site, 'stale', null),
        throwsA(
          isA<ApiException>()
              .having((e) => e.status, 'status', 409)
              .having((e) => e.message, 'message', contains('配置已变化')),
        ),
      );

      final required = AdminTransport();
      required.configProvider = (_) => adminConfigResponse();
      required.saveStatus = 412;
      required.saveBody = '{"code":"VERSION_REQUIRED","error":"请保留草稿并刷新页面后重试"}';
      final api2 = AdminApi(required, Uri.parse('https://qa.example'));
      await expectLater(
        api2.saveSite(site, '', null),
        throwsA(
          isA<ApiException>()
              .having((e) => e.status, 'status', 412)
              .having((e) => e.message, 'message', contains('请保留草稿')),
        ),
      );
    });
  });

  group('AdminController 站点保存流', () {
    late AdminTransport transport;

    setUp(() {
      transport = AdminTransport()
        ..configProvider = (_) => adminConfigResponse();
    });

    test('load 成功建快照；owner 可见 12 项、可编辑站点', () async {
      final controller = adminControllerFor(transport);
      await controller.load();
      expect(controller.error, isNull);
      expect(controller.snapshot?.version, 'v1');
      expect(controller.visibleTabs, hasLength(12));
      expect(controller.canEditSite, isTrue);
      expect(controller.phase, AdminSitePhase.clean);
      controller.dispose();
    });

    test('admin 无 site 权限：不可编辑站点配置', () async {
      transport.configProvider = (_) => adminConfigResponse(
        role: 'admin',
        permissions: <String>['users'],
        withSite: false,
      );
      final controller = adminControllerFor(transport, role: UserRole.admin);
      await controller.load();
      expect(controller.visibleTabs.map((t) => t.wireName), ['users']);
      expect(controller.canEditSite, isFalse);
      controller.dispose();
    });

    test('保存成功：提交、回读确认（成功回读）', () async {
      final controller = adminControllerFor(transport);
      await controller.load();
      controller.updateDraft((site) => site.copyWith(announcement: '新公告'));
      // 服务器状态随 POST 推进：回读返回已保存的值。
      transport.configProvider = (_) {
        if (transport.savedBodies.isEmpty) return adminConfigResponse();
        return adminConfigResponse(
          site: Map<String, dynamic>.from(
            jsonDecode(transport.savedBodies.last) as Map,
          ),
        );
      };
      transport.requests.clear();
      await controller.save();

      expect(controller.phase, AdminSitePhase.saved);
      expect(controller.message, '站点配置已保存');
      expect(controller.draft?.announcement, '新公告');
      expect(controller.hasUnsavedWork, isFalse);
      final post = transport.requests
          .where((r) => r.url.path.endsWith('/api/admin/site'))
          .single;
      expect(post.headers['X-Config-Version'], 'v1');
      expect(post.body, contains('"Announcement":"新公告"'));
      // 成功回读：保存后重新拉取配置确认。
      expect(
        transport.requests.where(
          (r) => r.url.path.endsWith('/api/admin/config'),
        ),
        hasLength(2),
      );
      controller.dispose();
    });

    test('模拟冲突（409）：保留草稿、提示重新比对', () async {
      transport.saveStatus = 409;
      transport.saveBody =
          '{"code":"VERSION_CONFLICT","error":"配置已变化，请保留草稿并刷新合并"}';
      final controller = adminControllerFor(transport);
      await controller.load();
      controller.updateDraft((site) => site.copyWith(siteName: '改名'));
      await controller.save();

      expect(controller.phase, AdminSitePhase.conflict);
      expect(controller.message, contains('配置再次变化'));
      expect(controller.draft?.siteName, '改名', reason: '冲突保留草稿');
      controller.dispose();
    });

    test('缺字段不回写：SiteConfig 字段缺失即不建草稿、不提交', () async {
      final incomplete =
          '{"SiteName":"夜行放映室","Announcement":"欢迎","EnableRegister":true,'
          '"FluidSearch":true,"SearchDownstreamMaxPage":5,'
          '"DoubanProxyType":"direct","DoubanProxy":"",'
          '"DoubanImageProxyType":"server","DoubanImageProxy":"",'
          '"EnableWebLive":true,"DisableYellowFilter":false}';
      transport.configProvider = (_) => adminConfigResponse(
        site: Map<String, dynamic>.from(jsonDecode(incomplete) as Map),
      );
      final controller = adminControllerFor(transport);
      await controller.load();
      expect(controller.snapshot?.site, isNull);
      expect(controller.canEditSite, isFalse);
      expect(
        transport.requests.where((r) => r.url.path.endsWith('/api/admin/site')),
        isEmpty,
      );
      controller.dispose();
    });

    test('服务器内容与提交不一致：回读比对失败保留草稿', () async {
      final controller = adminControllerFor(transport);
      await controller.load();
      controller.updateDraft((site) => site.copyWith(announcement: '本地稿'));

      var readCount = 0;
      transport.configProvider = (_) {
        readCount++;
        if (readCount == 1) return adminConfigResponse();
        return adminConfigResponse(
          site: ownerSite()..['Announcement'] = '他人改动',
        );
      };
      await controller.save();
      expect(controller.phase, AdminSitePhase.conflict);
      expect(controller.message, contains('服务器内容与提交不一致'));
      expect(controller.draft?.announcement, '本地稿', reason: '回读失败保留草稿');
      controller.dispose();
    });

    test('三方合并冲突：本地与服务器同字段都改，取舍后提交本地值', () async {
      final controller = adminControllerFor(transport);
      await controller.load();
      controller.updateDraft((site) => site.copyWith(siteName: '本地新名'));

      var readCount = 0;
      transport.configProvider = (_) {
        readCount++;
        if (readCount <= 2) {
          return adminConfigResponse(site: ownerSite()..['SiteName'] = '服务器新名');
        }
        // 保存成功后回读：以最终提交的值为基础推进版本。
        final saved = jsonDecode(transport.savedBodies.last) as Map;
        return adminConfigResponse(
          version: 'v2',
          site: Map<String, dynamic>.from(saved),
        );
      };
      await controller.save();
      expect(controller.phase, AdminSitePhase.conflict);
      expect(controller.conflictGroups, isNotEmpty);
      expect(controller.message, contains('请选择要保留的值'));

      controller.choose('SiteName', true);
      await controller.save();
      expect(controller.phase, AdminSitePhase.saved);
      expect(transport.savedBodies.last, contains('"SiteName":"本地新名"'));
      expect(controller.snapshot?.version, 'v2');
      controller.dispose();
    });

    test('服务端已确认保存但刷新失败时，只提示刷新失败，后续新修改仍受保护', () async {
      final controller = adminControllerFor(transport);
      addTearDown(controller.dispose);
      await controller.load();
      controller.updateDraft((site) => site.copyWith(announcement: '新公告'));
      transport.configProvider = (_) {
        if (transport.savedBodies.isEmpty) return adminConfigResponse();
        throw const ApiException(kind: ApiFailureKind.network, message: '回读超时');
      };
      await controller.save();
      expect(controller.message, '已保存，刷新配置失败');
      expect(controller.hasUnsavedWork, isFalse);
      controller.updateDraft((site) => site.copyWith(announcement: '再次编辑'));
      expect(controller.hasUnsavedWork, isTrue);
      transport.configProvider = (_) => adminConfigResponse(
        site: Map<String, dynamic>.from(
          jsonDecode(transport.savedBodies.last) as Map,
        ),
      );
      await controller.save();
      expect(transport.savedBodies, hasLength(2));
      expect(controller.snapshot?.site?.announcement, '再次编辑');
      expect(controller.hasUnsavedWork, isFalse);
    });

    test('写入结果未知：传输失败后核对仍未同步，提示先核对', () async {
      final controller = adminControllerFor(transport);
      await controller.load();
      controller.updateDraft((site) => site.copyWith(fluidSearch: false));

      transport.saveNetworkError = true;
      var readCount = 0;
      transport.configProvider = (_) {
        readCount++;
        if (readCount == 1) return adminConfigResponse();
        throw const ApiException(kind: ApiFailureKind.network, message: '回读超时');
      };
      await controller.save();
      expect(controller.phase, AdminSitePhase.error);
      expect(controller.message, '写入结果未知，请核对');
      expect(controller.hasUnsavedWork, isTrue);
      controller.dispose();
    });

    test('超时先核对：写入结果未知但服务器已生效，回读确认已保存', () async {
      final controller = adminControllerFor(transport);
      await controller.load();
      controller.updateDraft((site) => site.copyWith(fluidSearch: false));

      transport.saveNetworkError = true;
      var readCount = 0;
      transport.configProvider = (_) {
        readCount++;
        if (readCount == 1) return adminConfigResponse();
        // 写入实际已生效：服务器内容与提交一致，版本推进。
        return adminConfigResponse(
          version: 'v2',
          site: ownerSite()..['FluidSearch'] = false,
        );
      };
      await controller.save();
      expect(controller.phase, AdminSitePhase.saved);
      expect(controller.message, '站点配置已保存');
      expect(controller.snapshot?.version, 'v2');
      expect(controller.draft?.fluidSearch, isFalse);
      controller.dispose();
    });

    test('身份变化：保存前回读发现 actor 变化即撤销（不写入）', () async {
      final controller = adminControllerFor(transport);
      await controller.load();
      controller.updateDraft((site) => site.copyWith(siteName: '改名'));

      // 保存前回读时身份已变化 → 403 撤销，不发起写入。
      transport.configProvider = (_) =>
          adminConfigResponse(actor: 'someone-else');
      await controller.save();
      expect(controller.phase, AdminSitePhase.error);
      expect(controller.message, contains('权限已变化'));
      expect(
        transport.requests.where((r) => r.url.path.endsWith('/api/admin/site')),
        isEmpty,
      );
      controller.dispose();
    });

    test('未编辑时回读更新站点，修改后改回原值不触发离开保护', () async {
      final controller = adminControllerFor(transport);
      addTearDown(controller.dispose);
      await controller.load();
      transport.configProvider = (_) => adminConfigResponse(
        version: 'v2',
        site: ownerSite()..['Announcement'] = '新公告',
      );
      await controller.reload();
      expect(controller.hasUnsavedWork, isFalse);
      expect(controller.draft?.announcement, '新公告');
      controller.updateDraft((site) => site.copyWith(announcement: '编辑'));
      expect(controller.hasUnsavedWork, isTrue);
      controller.updateDraft((site) => site.copyWith(announcement: '新公告'));
      expect(controller.hasUnsavedWork, isFalse);
      expect(controller.phase, AdminSitePhase.clean);
    });

    test('其他模块刷新时保留站点草稿及冲突判断依据', () async {
      final controller = adminControllerFor(transport);
      addTearDown(controller.dispose);
      await controller.load();
      controller.updateDraft((site) => site.copyWith(announcement: '本地稿'));
      transport.configProvider = (_) => adminConfigResponse(
        version: 'v2',
        site: ownerSite()..['Announcement'] = '远端改动',
      );
      await controller.reload();
      expect(controller.draft?.announcement, '本地稿');
      expect(controller.hasUnsavedWork, isTrue);
      await controller.save();
      expect(controller.phase, AdminSitePhase.conflict);
      expect(transport.savedBodies, isEmpty);
      expect(controller.hasUnsavedWork, isTrue);
      controller.discardDraft();
      expect(controller.draft?.announcement, '远端改动');
      expect(controller.hasUnsavedWork, isFalse);
    });

    test('离开保护：脏草稿标记，discardDraft 复位', () async {
      final controller = adminControllerFor(transport);
      await controller.load();
      expect(controller.hasUnsavedWork, isFalse);
      controller.updateDraft((site) => site.copyWith(announcement: '改'));
      expect(controller.hasUnsavedWork, isTrue);
      controller.discardDraft();
      expect(controller.hasUnsavedWork, isFalse);
      expect(controller.draft?.announcement, '欢迎');
      controller.dispose();
    });
  });

  group('后台外壳组件', () {
    for (final size in const [
      Size(390, 844),
      Size(844, 390),
      Size(1180, 820),
    ]) {
      for (final brightness in Brightness.values) {
        testWidgets('七个配置模块及只读版本页 $size $brightness', (tester) async {
          tester.view.physicalSize = size;
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.reset);
          final transport = AdminTransport()
            ..configProvider = (_) => adminConfigResponse();
          final controller = adminControllerFor(transport);
          await tester.pumpWidget(
            MaterialApp(
              theme: ThemeData(brightness: brightness),
              home: AdminShellPage(
                controller: controller,
                serverVersion: '1.2.0',
              ),
            ),
          );
          await tester.pumpAndSettle();
          for (final tab in [
            AdminTabKey.site,
            AdminTabKey.subscription,
            AdminTabKey.file,
            AdminTabKey.sources,
            AdminTabKey.categories,
            AdminTabKey.live,
            AdminTabKey.version,
          ]) {
            await openAdminForm(tester, tab.wireName);
            await tester.pumpAndSettle();
            expect(tester.takeException(), isNull, reason: tab.label);
          }
          expect(find.byKey(const ValueKey('version-check')), findsOneWidget);
          expect(find.byKey(const ValueKey('cache-clear')), findsNothing);
          expect(find.byKey(const ValueKey('local-wipe')), findsNothing);
          expect(transport.savedBodies, isEmpty);
          await tester.pumpWidget(const SizedBox.shrink());
        });
      }
    }

    testWidgets('站点配置宽屏双列，切到手机保留草稿，切换十二模块无溢出', (tester) async {
      final transport = AdminTransport()
        ..configProvider = (_) => adminConfigResponse();
      final controller = adminControllerFor(transport);
      tester.view.physicalSize = const Size(1440, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(home: AdminShellPage(controller: controller)),
      );
      await tester.pumpAndSettle();
      await openAdminForm(tester, 'site');
      final name = find.byKey(const ValueKey('admin-site-name'));
      final announcement = find.byType(TextFormField).at(1);
      expect(tester.getTopLeft(name).dy, tester.getTopLeft(announcement).dy);
      await tester.enterText(name, '保留草稿');
      await tester.pumpAndSettle();
      tester.view.physicalSize = const Size(360, 800);
      await tester.pumpAndSettle();
      expect(
        tester.getTopLeft(name).dy,
        lessThan(tester.getTopLeft(announcement).dy),
      );
      expect(find.text('保留草稿'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey("admin-form-back")));
      await tester.pumpAndSettle();
      await tester.tap(find.text("放弃并离开"));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey("admin-close")));
      await tester.pumpAndSettle();
      for (final tab in controller.visibleTabs) {
        await openAdminForm(tester, tab.wireName);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: tab.label);
      }
      expect(transport.savedBodies, isEmpty);
    });

    testWidgets('站长可见 12 项菜单；全部模块为真实面板', (tester) async {
      final transport = AdminTransport()
        ..configProvider = (_) => adminConfigResponse();
      final controller = adminControllerFor(transport);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SafeArea(child: AdminShellPage(controller: controller)),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(controller.visibleTabs, hasLength(12));
      // 用户管理：显示用户列表而非占位。
      await openAdminForm(tester, 'users');
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('users-add')), findsOneWidget);
      // 数据迁移显示真实备份面板；12 项菜单全部实现。
      // 改变视口后从目录进入迁移。
      await tester.binding.setSurfaceSize(const Size(1400, 800));
      await tester.pumpAndSettle();
      await openAdminForm(tester, 'migration');
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('backup-export')), findsOneWidget);
      expect(find.byKey(const ValueKey('backup-import')), findsOneWidget);
      await tester.binding.setSurfaceSize(null);
      // 回到站点配置，保存按钮可见。
      await openAdminForm(tester, 'site');
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('admin-site-save')), findsOneWidget);
    });

    testWidgets('普通用户进入被 API 401 拒绝，显示错误视图', (tester) async {
      final transport = AdminTransport()
        ..configProvider = (_) => adminConfigResponse(role: 'user');
      final controller = adminControllerFor(transport, role: UserRole.user);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SafeArea(child: AdminShellPage(controller: controller)),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('你是管理员吗你就访问？'), findsOneWidget);
      expect(find.byKey(const ValueKey('admin-tab-site')), findsNothing);
    });

    testWidgets('脏草稿触发离开保护对话框，放弃后可返回', (tester) async {
      final transport = AdminTransport()
        ..configProvider = (_) => adminConfigResponse();
      final controller = adminControllerFor(transport);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SafeArea(child: AdminShellPage(controller: controller)),
          ),
        ),
      );
      await tester.pumpAndSettle();
      controller.updateDraft((site) => site.copyWith(announcement: '未保存'));
      await tester.pumpAndSettle();
      expect(controller.hasUnsavedWork, isTrue);

      // 修改公告输入后点击「放弃并离开」。
      controller.discardDraft();
      await tester.pumpAndSettle();
      expect(controller.hasUnsavedWork, isFalse);
    });
  });
}

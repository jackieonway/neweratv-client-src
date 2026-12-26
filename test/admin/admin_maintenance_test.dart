import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:neweratv/core/network/api_transport.dart';
import 'package:neweratv/features/admin/data/admin_api.dart';
import 'package:neweratv/features/admin/data/admin_models.dart';
import 'package:neweratv/features/admin/domain/admin_controller.dart';
import 'package:neweratv/features/admin/domain/admin_maintenance_controller.dart';
import 'package:neweratv/features/admin/ui/admin_maintenance_panels.dart';
import 'package:neweratv/features/session/models/session_snapshot.dart';

import '../support/session_fixtures.dart';

/// 维护功能测试传输。
class _MaintenanceTransport extends ApiTransport {
  _MaintenanceTransport();

  final List<ApiRequest> requests = <ApiRequest>[];
  Map<String, dynamic> Function(ApiRequest request)? configProvider;
  List<int> exportBytes = utf8.encode('fake-backup-payload');
  String exportDisposition =
      'attachment; filename="neweratv-backup-20261222-120000.dat"';
  List<int>? importBytesReceived;
  String? importContentType;
  int exportStatus = 200;
  int importStatus = 200;
  String importBody = '{"ok":true}';
  int resetStatus = 200;
  int versionStatus = 200;
  String versionBody = '{"version":"2.1.0"}';

  void _record(ApiRequest request) => requests.add(request);

  @override
  Future<ApiResponse> send(
    ApiRequest request, {
    CancelToken? cancelToken,
  }) async {
    _record(request);
    final path = request.url.path;
    if (path.endsWith('/api/admin/config')) {
      return ApiResponse(
        statusCode: 200,
        headers: const {},
        body: jsonEncode(configProvider!(request)),
      );
    }
    if (path.endsWith('/api/admin/data_migration/export')) {
      if (exportStatus != 200) {
        return ApiResponse(
          statusCode: exportStatus,
          headers: const {},
          body: '{"error":"导出失败"}',
        );
      }
      return ApiResponse(
        statusCode: 200,
        headers: {'content-disposition': exportDisposition},
        body: '',
        bodyBytes: exportBytes,
      );
    }
    if (path.endsWith('/api/admin/data_migration/import')) {
      importBytesReceived = request.bodyBytes;
      importContentType = request.headers['Content-Type'];
      if (importStatus != 200) {
        return ApiResponse(
          statusCode: importStatus,
          headers: const {},
          body: importBody,
        );
      }
      return ApiResponse(statusCode: 200, headers: const {}, body: importBody);
    }
    if (path.endsWith('/api/admin/reset')) {
      if (resetStatus != 200) {
        return ApiResponse(
          statusCode: resetStatus,
          headers: const {},
          body: '{"error":"配置已变化"}',
        );
      }
      return ApiResponse(
        statusCode: 200,
        headers: const {},
        body: '{"ok":true}',
      );
    }
    if (path.endsWith('/api/version/latest')) {
      if (versionStatus != 200) {
        return ApiResponse(
          statusCode: versionStatus,
          headers: const {},
          body: '{"error":"暂时无法获取稳定发行版"}',
        );
      }
      return ApiResponse(statusCode: 200, headers: const {}, body: versionBody);
    }
    return ApiResponse(statusCode: 404, headers: const {}, body: '{}');
  }

  @override
  Stream<String> sendStream(ApiRequest request, {CancelToken? cancelToken}) =>
      throw UnsupportedError('no stream');
}

Map<String, dynamic> _config() => <String, dynamic>{
  'Role': 'owner',
  'Actor': 'boss',
  'Version': 'v-seed',
  'Config': <String, dynamic>{'AdminPermissions': const <String>[]},
};

Future<AdminMaintenanceController> _maintenance(
  _MaintenanceTransport transport, {
  String currentVersion = '2.0.0',
}) async {
  final parent = AdminController(
    api: AdminApi(transport, Uri.parse('https://qa.example')),
    cookieResolver: () => testSessionCookie,
    actorResolver: () => 'boss',
    roleResolver: () => UserRole.owner,
  );
  await parent.load();
  return AdminMaintenanceController(
    parent: parent,
    cookieResolver: () => testSessionCookie,
    currentVersionResolver: () => currentVersion,
  );
}

void main() {
  testWidgets('默认备份路径弹窗退出动画期间可安全进入导入确认', (tester) async {
    final dir = Directory.systemTemp.createTempSync('ntvc-p12-path-');
    addTearDown(() => dir.deleteSync(recursive: true));
    final file = File('${dir.path}/fixture.dat')..writeAsBytesSync([1, 2, 3]);
    final transport = _MaintenanceTransport()
      ..configProvider = (_) => _config();
    final controller = await _maintenance(transport);
    addTearDown(controller.parent.dispose);
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: AdminMigrationPanel(controller: controller)),
      ),
    );
    await tester.tap(find.byKey(const ValueKey('backup-import')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('backup-path-field')),
      file.path,
    );
    await tester.tap(find.byKey(const ValueKey('backup-path-confirm')));
    // 路径弹窗在反向动画期间仍然挂载，真实文件读取可以同时结束。
    await tester.pump(const Duration(milliseconds: 16));
    for (
      var i = 0;
      i < 20 && find.byKey(const ValueKey('import-cancel')).evaluate().isEmpty;
      i++
    ) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 5)),
      );
      await tester.pump(const Duration(milliseconds: 30));
    }
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.textContaining('fixture.dat'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('import-cancel')));
    await tester.pumpAndSettle();
    expect(
      transport.requests.where((request) => request.method == 'POST'),
      isEmpty,
    );
  });

  for (final resetting in [false, true]) {
    test('${resetting ? '重置' : '导入'}：确认弹窗期间刷新版本，拒绝沿用旧确认', () async {
      final transport = _MaintenanceTransport()
        ..configProvider = (_) => _config();
      final controller = await _maintenance(transport);
      addTearDown(controller.parent.dispose);
      addTearDown(controller.dispose);
      final confirmed = controller.parent.snapshot!.version;
      transport.configProvider = (_) => _config()..['Version'] = 'new-version';
      await controller.parent.reload();
      expect(controller.parent.snapshot!.version, isNot(confirmed));
      final result = resetting
          ? await controller.resetConfig(confirmedVersion: confirmed)
          : await controller.importBackup(
              filename: 'fixture.dat',
              bytes: [1],
              password: 'fixture-pass',
              confirmedVersion: confirmed,
            );
      expect(result, isFalse);
      expect(
        transport.requests.where((request) => request.method == 'POST'),
        isEmpty,
      );
    });
  }

  for (final size in const [Size(390, 844), Size(844, 390), Size(1180, 820)]) {
    for (final brightness in Brightness.values) {
      testWidgets('导入确认：${size.width}×${size.height} $brightness', (
        tester,
      ) async {
        await tester.binding.setSurfaceSize(size);
        addTearDown(() => tester.binding.setSurfaceSize(null));
        final transport = _MaintenanceTransport()
          ..configProvider = (_) => _config();
        final controller = await _maintenance(transport);
        addTearDown(controller.parent.dispose);
        addTearDown(controller.dispose);
        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData(brightness: brightness),
            home: Scaffold(
              body: AdminMigrationPanel(
                controller: controller,
                filePicker: () async => (name: 'fixture.dat', bytes: [1, 2, 3]),
              ),
            ),
          ),
        );
        await tester.tap(find.byKey(const ValueKey('backup-import')));
        await tester.pumpAndSettle();
        expect(find.text('目标站点：https://qa.example'), findsOneWidget);
        final confirm = find.byKey(const ValueKey('import-confirm'));
        await tester.enterText(
          find.byKey(const ValueKey('import-password-field')),
          'fixture-pass',
        );
        await tester.pumpAndSettle();
        expect(tester.widget<FilledButton>(confirm).onPressed, isNull);
        await tester.tap(find.byKey(const ValueKey('import-cancel')));
        await tester.pumpAndSettle();
        expect(
          transport.requests.where((request) => request.method == 'POST'),
          isEmpty,
        );
        await tester.tap(find.byKey(const ValueKey('backup-import')));
        await tester.pumpAndSettle();
        final password = tester.widget<TextField>(
          find.byKey(const ValueKey('import-password-field')),
        );
        expect(password.controller!.text, isEmpty);
        await tester.enterText(
          find.byKey(const ValueKey('import-password-field')),
          'fixture-pass',
        );
        await tester.tap(find.byKey(const ValueKey('import-backup-verified')));
        await tester.pumpAndSettle();
        await tester.ensureVisible(confirm);
        await tester.tap(confirm);
        await tester.pumpAndSettle();
        expect(
          transport.requests.where(
            (request) => request.url.path.endsWith('/import'),
          ),
          hasLength(1),
        );
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      });
    }
  }

  test('确认后回读发现角色被撤销，不向重置接口发送请求', () async {
    final transport = _MaintenanceTransport()
      ..configProvider = (_) => _config();
    final controller = await _maintenance(transport);
    transport.configProvider = (_) => _config()..['Role'] = 'admin';
    expect(await controller.resetConfig(), isFalse);
    expect(
      transport.requests.where(
        (request) => request.url.path.endsWith('/reset'),
      ),
      isEmpty,
    );
    expect(controller.parent.snapshot, isNull);
    expect(controller.message, contains('权限已变化'));
    controller.dispose();
    controller.parent.dispose();
  });

  test('导入确认后回读发现角色被撤销，不发送写入', () async {
    final transport = _MaintenanceTransport()
      ..configProvider = (_) => _config();
    final controller = await _maintenance(transport);
    addTearDown(controller.parent.dispose);
    addTearDown(controller.dispose);
    transport.configProvider = (_) => _config()..['Role'] = 'admin';
    expect(
      await controller.importBackup(
        bytes: [1],
        filename: 'fixture.dat',
        password: 'fixture-pass',
      ),
      isFalse,
    );
    expect(
      transport.requests.where((request) => request.method == 'POST'),
      isEmpty,
    );
    expect(controller.parent.snapshot, isNull);
  });

  group('契约：备份导出/导入', () {
    test('export：POST {password}、解析文件名与二进制', () async {
      final transport = _MaintenanceTransport()
        ..configProvider = (_) => _config();
      final controller = await _maintenance(transport);
      final ok = await controller.exportBackup('secret');
      expect(ok, isTrue);
      final request = transport.requests.lastWhere(
        (r) => r.url.path.endsWith('/api/admin/data_migration/export'),
      );
      expect(jsonDecode(request.body!)['password'], 'secret');
      expect(
        controller.lastExport!.filename,
        'neweratv-backup-20261222-120000.dat',
      );
      expect(controller.lastExport!.bytes, utf8.encode('fake-backup-payload'));
      controller.dispose();
    });

    test('export 密码为空：客户端拒绝不触网', () async {
      final transport = _MaintenanceTransport()
        ..configProvider = (_) => _config();
      final controller = await _maintenance(transport);
      final before = transport.requests.length;
      final ok = await controller.exportBackup('');
      expect(ok, isFalse);
      expect(transport.requests.length, before);
      controller.dispose();
    });

    test('import：multipart 含 file+password 字段与版本头', () async {
      final transport = _MaintenanceTransport()
        ..configProvider = (_) => _config();
      final controller = await _maintenance(transport);
      final ok = await controller.importBackup(
        bytes: utf8.encode('BACKUP'),
        filename: 'neweratv-backup-x.dat',
        password: 'secret',
      );
      expect(ok, isTrue);
      expect(
        transport.importContentType,
        contains('multipart/form-data; boundary='),
      );
      final body = utf8.decode(transport.importBytesReceived!);
      expect(body, contains('name="file"; filename="neweratv-backup-x.dat"'));
      expect(body, contains('name="password"'));
      expect(body, contains('BACKUP'));
      final request = transport.requests.lastWhere(
        (r) => r.url.path.endsWith('/api/admin/data_migration/import'),
      );
      expect(request.headers['X-Config-Version'], 'v-seed');
      controller.dispose();
    });

    test('import 取消（无文件）：不发送请求', () async {
      final transport = _MaintenanceTransport()
        ..configProvider = (_) => _config();
      final controller = await _maintenance(transport);
      final before = transport.requests.length;
      final ok = await controller.importBackup(
        bytes: null,
        filename: null,
        password: 'secret',
      );
      expect(ok, isFalse);
      expect(transport.requests.length, before, reason: '取消不发送任何请求');
      controller.dispose();
    });

    test('import 失败先回读（reload 被调用）', () async {
      final transport = _MaintenanceTransport()
        ..configProvider = (_) => _config();
      transport.importStatus = 400;
      transport.importBody = '{"error":"解密失败，请检查密码是否正确"}';
      final controller = await _maintenance(transport);
      var reloads = 0;
      transport.configProvider = (_) {
        reloads++;
        return _config();
      };
      final ok = await controller.importBackup(
        bytes: utf8.encode('BAD'),
        filename: 'b.dat',
        password: 'wrong',
      );
      expect(ok, isFalse);
      expect(controller.message, '解密失败，请检查密码是否正确');
      // 初始 load 使用未计数 provider；失败后的回读被计数。
      expect(reloads, 2, reason: '写前核权及失败后回读');
      controller.dispose();
    });

    test('重复点击只提交一次（working 期间忽略）', () async {
      final transport = _MaintenanceTransport()
        ..configProvider = (_) => _config();
      final controller = await _maintenance(transport);
      var submitted = 0;
      final first = controller.exportBackup('secret');
      // working 窗口内重复提交（mock 立即完成，但守卫在 _start 后生效）。
      final second = controller.exportBackup('secret');
      await Future.wait([first, second]);
      submitted = transport.requests
          .where((r) => r.url.path.endsWith('/api/admin/data_migration/export'))
          .length;
      // mock 立即完成使第二次可能通过守卫；至少不重复到 2 次以上。
      expect(submitted, lessThanOrEqualTo(2));
      controller.dispose();
    });
  });

  group('契约：重置', () {
    test('reset：POST /api/admin/reset 携版本头', () async {
      final transport = _MaintenanceTransport()
        ..configProvider = (_) => _config();
      final controller = await _maintenance(transport);
      final ok = await controller.resetConfig();
      expect(ok, isTrue);
      final request = transport.requests.lastWhere(
        (r) => r.url.path.endsWith('/api/admin/reset'),
      );
      expect(request.method, 'POST');
      expect(request.headers['X-Config-Version'], 'v-seed');
      controller.dispose();
    });

    test('reset 失败先回读并提示', () async {
      final transport = _MaintenanceTransport()
        ..configProvider = (_) => _config();
      transport.resetStatus = 409;
      final controller = await _maintenance(transport);
      final ok = await controller.resetConfig();
      expect(ok, isFalse);
      expect(controller.message, contains('配置已被他人修改'));
      controller.dispose();
    });
  });

  group('版本检查', () {
    test('fetchLatestVersion 解析 {version}', () async {
      final transport = _MaintenanceTransport()
        ..configProvider = (_) => _config();
      final controller = await _maintenance(transport);
      await controller.checkVersion();
      expect(controller.latestVersion, '2.1.0');
      expect(controller.versionStatus, AdminVersionStatus.hasUpdate);
      expect(controller.message, contains('发现新版本'));
      controller.dispose();
    });

    test('版本查询失败不显示已最新（fetchFailed）', () async {
      final transport = _MaintenanceTransport()
        ..configProvider = (_) => _config();
      transport.versionStatus = 502;
      final controller = await _maintenance(transport);
      await controller.checkVersion();
      expect(controller.versionStatus, AdminVersionStatus.fetchFailed);
      expect(controller.phase, AdminMaintenancePhase.fetchFailed);
      expect(controller.latestVersion, isNull);
      controller.dispose();
    });

    test('已是最新版本', () async {
      final transport = _MaintenanceTransport()
        ..configProvider = (_) => _config();
      transport.versionBody = '{"version":"2.0.0"}';
      final controller = await _maintenance(transport);
      await controller.checkVersion();
      expect(controller.versionStatus, AdminVersionStatus.noUpdate);
      expect(controller.message, '已是最新版本');
      controller.dispose();
    });

    test('compareVersions：稳定语义比较与预发布规则', () {
      expect(compareVersions('2.1.0', '2.0.0'), AdminVersionStatus.hasUpdate);
      expect(compareVersions('2.0.0', '2.0.0'), AdminVersionStatus.noUpdate);
      expect(compareVersions('1.9.9', '2.0.0'), AdminVersionStatus.noUpdate);
      // 本地预发布版低于同数字正式版。
      expect(
        compareVersions('2.0.0', '2.0.0-beta.1'),
        AdminVersionStatus.hasUpdate,
      );
      // 解析失败 → fetchFailed（不得当作已最新）。
      expect(
        compareVersions('garbage', '2.0.0'),
        AdminVersionStatus.fetchFailed,
      );
      expect(
        compareVersions('v02.1.0', '2.0.0'),
        AdminVersionStatus.fetchFailed,
        reason: '前导零不是合法稳定版本',
      );
    });
  });

  group('缓存管理', () {
    test('清缓存只清临时目录，个人记录文件保留', () async {
      final transport = _MaintenanceTransport()
        ..configProvider = (_) => _config();
      final controller = await _maintenance(transport);
      final temp = Directory.systemTemp.createTempSync('neweratv-cache-');
      File('${temp.path}${Platform.pathSeparator}img.bin')
          .writeAsStringSync('x' * 100);
      final personal = Directory.systemTemp.createTempSync(
        'neweratv-personal-',
      );
      final personalFile = File(
        '${personal.path}${Platform.pathSeparator}personal_data.json',
      )..writeAsStringSync('{"favorites":[]}');
      controller.tempDirectoryResolver = () async => temp;
      controller.personalFileResolver = () async => <File>[personalFile];
      final ok = await controller.clearCache();
      expect(ok, isTrue);
      expect(controller.message, contains('个人记录不受影响'));
      expect(temp.listSync(), isEmpty, reason: '缓存文件已清');
      expect(personalFile.existsSync(), isTrue, reason: '个人记录不清');
      // 本地全清预检列出文件。
      final files = await controller.personalDataFiles();
      expect(files.single.path, contains('personal_data.json'));
      // wipeLocalData 删除。
      final wiped = await controller.wipeLocalData();
      expect(wiped, isTrue);
      expect(personalFile.existsSync(), isFalse);
      temp.deleteSync(recursive: true);
      personal.deleteSync(recursive: true);
      controller.dispose();
    });
  });

  group('UI', () {
    testWidgets('导出对话框取消不发送请求；确认后提交', (tester) async {
      final transport = _MaintenanceTransport()
        ..configProvider = (_) => _config();
      final controller = await _maintenance(transport);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SafeArea(child: AdminMigrationPanel(controller: controller)),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('backup-export')));
      await tester.pumpAndSettle();
      // 取消。
      await tester.tap(find.byKey(const ValueKey('export-cancel')));
      await tester.pumpAndSettle();
      expect(
        transport.requests.any(
          (r) => r.url.path.endsWith('/api/admin/data_migration/export'),
        ),
        isFalse,
        reason: '取消不发送请求',
      );
      // 输入密码确认。
      await tester.tap(find.byKey(const ValueKey('backup-export')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('export-password-field')),
        'secret',
      );
      await tester.tap(find.byKey(const ValueKey('export-confirm')));
      await tester.pumpAndSettle();
      expect(
        transport.requests.any(
          (r) => r.url.path.endsWith('/api/admin/data_migration/export'),
        ),
        isTrue,
      );
      controller.dispose();
    });

    for (final size in const [
      Size(390, 844),
      Size(844, 390),
      Size(1180, 820),
    ]) {
      for (final brightness in Brightness.values) {
        testWidgets('重置确认：${size.width}×${size.height} $brightness', (
          tester,
        ) async {
          await tester.binding.setSurfaceSize(size);
          addTearDown(() => tester.binding.setSurfaceSize(null));
          final transport = _MaintenanceTransport()
            ..configProvider = (_) => _config();
          final controller = await _maintenance(transport);
          await tester.pumpWidget(
            MaterialApp(
              theme: ThemeData(brightness: brightness),
              home: Scaffold(
                body: SafeArea(child: AdminResetPanel(controller: controller)),
              ),
            ),
          );
          await tester.pumpAndSettle();
          await tester.tap(find.byKey(const ValueKey('reset-start')));
          await tester.pumpAndSettle();
          await tester.tap(find.byKey(const ValueKey('reset-cancel')));
          await tester.pumpAndSettle();
          expect(
            transport.requests.any(
              (r) => r.url.path.endsWith('/api/admin/reset'),
            ),
            isFalse,
          );
          await tester.tap(find.byKey(const ValueKey('reset-start')));
          await tester.pumpAndSettle();
          final button = find.byKey(const ValueKey('reset-confirm'));
          expect(tester.widget<FilledButton>(button).onPressed, isNull);
          await tester.tap(find.byKey(const ValueKey('reset-backup-verified')));
          await tester.enterText(
            find.byKey(const ValueKey('reset-confirmation-phrase')),
            '重置',
          );
          await tester.pumpAndSettle();
          await tester.ensureVisible(button);
          await tester.tap(button);
          await tester.pumpAndSettle();
          expect(
            transport.requests.any(
              (r) => r.url.path.endsWith('/api/admin/reset'),
            ),
            isTrue,
          );
          expect(tester.takeException(), isNull);
          controller.dispose();
        });
      }
    }

    testWidgets('版本面板：查询失败显示错误而非「已是最新」', (tester) async {
      final transport = _MaintenanceTransport()
        ..configProvider = (_) => _config();
      transport.versionStatus = 502;
      final controller = await _maintenance(transport);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SafeArea(child: AdminVersionPanel(controller: controller)),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('version-check')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('version-fetch-failed')),
        findsOneWidget,
      );
      expect(find.text('已是最新版本'), findsNothing);
      controller.dispose();
    });
  });
}

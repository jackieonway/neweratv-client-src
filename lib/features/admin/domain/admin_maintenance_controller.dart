import 'dart:async';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:path_provider/path_provider.dart';

import '../../../core/network/api_failure.dart';
import '../data/admin_api.dart';
import '../../session/models/session_snapshot.dart';
import '../data/admin_models.dart';
import 'admin_controller.dart';

enum AdminMaintenancePhase { idle, working, done, error, fetchFailed }

/// 模块 10/11/12 + 客户端缓存管理。
///
/// - 导出/导入/重置均需站长；导入与重置携版本头。
/// - 取消（确认对话框取消 / 关闭面板）不发送任何请求。
/// - working 期间重复点击直接忽略（只提交一次）。
/// - 失败先回读快照再提示（确认服务器真实状态，不盲目报错）。
/// - 版本查询失败 → phase=fetchFailed，不得显示「已是最新」。
/// - 清缓存只清临时缓存与图片缓存，不动个人记录；
///   本地全清（个人记录）另行列出文件并确认。
class AdminMaintenanceController extends ChangeNotifier {
  AdminMaintenanceController({
    required this.parent,
    required String? Function() cookieResolver,
    this.currentVersionResolver = _unknownVersion,
    this.tempDirectoryResolver,
    this.personalFileResolver,
  }) : _cookie = cookieResolver;

  final AdminController parent;
  final String? Function() _cookie;
  final String Function() currentVersionResolver;

  /// 临时缓存目录（可注入测试）。
  Future<Directory?> Function()? tempDirectoryResolver;

  /// 本地个人数据文件名列表解析（可注入测试）。
  Future<List<File>> Function()? personalFileResolver;

  static String _unknownVersion() => '';

  bool _disposed = false;
  int _mutationSeq = 0;

  AdminMaintenancePhase phase = AdminMaintenancePhase.idle;
  String? message;

  /// 最近一次导出的备份（文件名 + 字节，UI 落盘用）。
  AdminBackupFile? lastExport;

  /// 版本检查结果。
  String? latestVersion;
  AdminVersionStatus versionStatus = AdminVersionStatus.fetchFailed;

  int get mutationRevision => _mutationSeq;

  bool get isOwner =>
      parent.hasCurrentAccess && parent.snapshot?.role == UserRole.owner;
  String get targetOrigin => parent.api.siteOrigin;

  void _start() {
    phase = AdminMaintenancePhase.working;
    message = null;
    notifyListeners();
  }

  void _done(String text) {
    phase = AdminMaintenancePhase.done;
    message = text;
    _mutationSeq++;
    notifyListeners();
  }

  void _fail(String text) {
    phase = AdminMaintenancePhase.error;
    message = text;
    notifyListeners();
  }

  void clearMessage() {
    if (phase == AdminMaintenancePhase.done ||
        phase == AdminMaintenancePhase.error ||
        phase == AdminMaintenancePhase.fetchFailed) {
      phase = AdminMaintenancePhase.idle;
      message = null;
      notifyListeners();
    }
  }

  /// 失败先回读：服务器状态与快照不一致时刷新本地缓存。
  Future<void> _reloadQuietly() async {
    if (!parent.hasCurrentAccess) return;
    try {
      await parent.reload();
    } on Object {
      // 回读失败保留原快照，由调用方提示。
    }
  }

  // ---------------- 模块 10：备份导出/导入 ----------------

  Future<bool> exportBackup(String password) async {
    if (phase == AdminMaintenancePhase.working) return false;
    if (password.isEmpty) {
      _fail('请提供加密密码');
      return false;
    }
    _start();
    try {
      await parent.verifyWriteAccess({AdminTabKey.migration}, ownerOnly: true);
      if (_disposed) return false;
      final file = await parent.api.exportBackup(password, _cookie());
      if (_disposed) return false;
      lastExport = file;
      _done('备份已生成：${file.filename}');
      return true;
    } on ApiException catch (error) {
      if (_disposed) return false;
      await _reloadQuietly();
      if (_disposed) return false;
      _fail(error.message);
      return false;
    } on Object catch (error) {
      if (_disposed) return false;
      await _reloadQuietly();
      if (_disposed) return false;
      _fail('导出失败：$error');
      return false;
    }
  }

  /// 导入备份。[bytes]/[filename] 来自文件选择；null 表示用户取消——
  /// 取消不发送任何请求。导入覆盖前由 UI 层列出影响并确认。
  Future<bool> importBackup({
    required List<int>? bytes,
    required String? filename,
    required String password,
    String? confirmedVersion,
  }) async {
    if (bytes == null || filename == null) return false;
    if (phase == AdminMaintenancePhase.working) return false;
    if (password.isEmpty) {
      _fail('请提供解密密码');
      return false;
    }
    _start();
    try {
      final version = await parent.verifyWriteAccess(
        {AdminTabKey.migration},
        ownerOnly: true,
        confirmedVersion: confirmedVersion,
      );
      if (_disposed) return false;
      await parent.api.importBackup(
        bytes: bytes,
        filename: filename,
        password: password,
        version: version,
        cookie: _cookie(),
      );
      if (_disposed) return false;
      await parent.reload();
      if (_disposed) return false;
      _done('备份已导入，配置与用户数据已覆盖');
      return true;
    } on ApiException catch (error) {
      if (_disposed) return false;
      // 失败先回读：确认服务器未部分变更。
      await _reloadQuietly();
      if (_disposed) return false;
      _fail(error.message);
      return false;
    } on Object catch (error) {
      if (_disposed) return false;
      await _reloadQuietly();
      if (_disposed) return false;
      _fail('导入失败：$error');
      return false;
    }
  }

  // ---------------- 模块 11：重置 ----------------

  Future<bool> resetConfig({String? confirmedVersion}) async {
    if (phase == AdminMaintenancePhase.working) return false;
    _start();
    try {
      final version = await parent.verifyWriteAccess(
        {AdminTabKey.reset},
        ownerOnly: true,
        confirmedVersion: confirmedVersion,
      );
      if (_disposed) return false;
      await parent.api.resetConfig(version, _cookie());
      if (_disposed) return false;
      await parent.reload();
      if (_disposed) return false;
      _done('站点配置已重置为初始状态');
      return true;
    } on ApiException catch (error) {
      if (_disposed) return false;
      await _reloadQuietly();
      if (_disposed) return false;
      _fail(error.status == 409 ? '配置已被他人修改，请刷新后重试' : error.message);
      return false;
    } on Object catch (error) {
      if (_disposed) return false;
      await _reloadQuietly();
      if (_disposed) return false;
      _fail('重置失败：$error');
      return false;
    }
  }

  // ---------------- 模块 12：版本检查 ----------------

  /// 查询最新版本。失败 → fetchFailed（不显示已最新）。
  Future<void> checkVersion() async {
    if (phase == AdminMaintenancePhase.working) return;
    _start();
    try {
      final version = await parent.api.fetchLatestVersion();
      if (_disposed) return;
      latestVersion = version;
      versionStatus = compareVersions(version, currentVersionResolver());
      phase = switch (versionStatus) {
        AdminVersionStatus.hasUpdate => AdminMaintenancePhase.done,
        AdminVersionStatus.noUpdate => AdminMaintenancePhase.done,
        AdminVersionStatus.fetchFailed => AdminMaintenancePhase.fetchFailed,
      };
      message = switch (versionStatus) {
        AdminVersionStatus.hasUpdate => '发现新版本 $version',
        AdminVersionStatus.noUpdate => '已是最新版本',
        AdminVersionStatus.fetchFailed => '版本查询失败，请稍后再试',
      };
      notifyListeners();
    } on ApiException catch (error) {
      if (_disposed) return;
      // 查询失败不算「已是最新」。
      versionStatus = AdminVersionStatus.fetchFailed;
      latestVersion = null;
      phase = AdminMaintenancePhase.fetchFailed;
      message = error.message;
      notifyListeners();
    } on Object catch (error) {
      if (_disposed) return;
      versionStatus = AdminVersionStatus.fetchFailed;
      latestVersion = null;
      phase = AdminMaintenancePhase.fetchFailed;
      message = '版本查询失败：$error';
      notifyListeners();
    }
  }

  // ---------------- 客户端缓存管理 ----------------

  /// 统计临时缓存文件（大小与数量）。
  Future<({int count, int bytes})> cacheStats() async {
    final resolver = tempDirectoryResolver ?? _defaultTempDirectory;
    final directory = await resolver();
    if (directory == null) return (count: 0, bytes: 0);
    var count = 0;
    var bytes = 0;
    await for (final entry in directory.list(
      recursive: true,
      followLinks: false,
    )) {
      if (entry is File) {
        count++;
        bytes += entry.lengthSync();
      }
    }
    return (count: count, bytes: bytes);
  }

  /// 清理临时缓存（不动个人记录）。
  Future<bool> clearCache() async {
    if (phase == AdminMaintenancePhase.working) return false;
    _start();
    try {
      final resolver = tempDirectoryResolver ?? _defaultTempDirectory;
      final directory = await resolver();
      var cleared = 0;
      if (directory != null) {
        await for (final entry in directory.list(
          recursive: true,
          followLinks: false,
        )) {
          if (entry is File) {
            await entry.delete();
            cleared++;
          }
        }
      }
      imageCache.clear();
      imageCache.clearLiveImages();
      if (_disposed) return false;
      _done('已清理 $cleared 个缓存文件，个人记录不受影响');
      return true;
    } on ApiException {
      rethrow;
    } on Object catch (error) {
      if (_disposed) return false;
      _fail('清理失败：$error');
      return false;
    }
  }

  /// 本地全清预检：列出将删除的个人记录文件（另行确认后调用 wipeLocalData）。
  Future<List<File>> personalDataFiles() async {
    final resolver = personalFileResolver ?? _defaultPersonalFiles;
    return resolver();
  }

  /// 本地全清：删除全部本地个人记录（确认后调用；不可恢复）。
  Future<bool> wipeLocalData() async {
    if (phase == AdminMaintenancePhase.working) return false;
    _start();
    try {
      final files = await personalDataFiles();
      for (final file in files) {
        if (file.existsSync()) await file.delete();
      }
      if (_disposed) return false;
      _done('本地个人记录已清空：${files.length} 个文件');
      return true;
    } on Object catch (error) {
      if (_disposed) return false;
      _fail('清空失败：$error');
      return false;
    }
  }

  Future<Directory?> _defaultTempDirectory() async {
    try {
      return await getTemporaryDirectory();
    } on Object {
      return null;
    }
  }

  Future<List<File>> _defaultPersonalFiles() async {
    try {
      final directory = await getApplicationSupportDirectory();
      const names = <String>[
        'personal_data.json',
        'local_space.json',
        'playback_preferences.json',
      ];
      return names
          .map(
            (name) => File('${directory.path}${Platform.pathSeparator}$name'),
          )
          .toList();
    } on Object {
      return const <File>[];
    }
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

import 'dart:io';

import 'package:file_selector_platform_interface/file_selector_platform_interface.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';

import '../data/admin_api.dart';
import '../data/admin_models.dart';
import '../domain/admin_maintenance_controller.dart';
import 'admin_action.dart';
import 'backup_picker.dart';

/// 模块 10：数据迁移面板（备份导出/导入）。
class AdminMigrationPanel extends StatefulWidget {
  const AdminMigrationPanel({
    super.key,
    required this.controller,
    this.filePicker,
  });

  final AdminMaintenanceController controller;
  final Future<({String name, List<int> bytes})?> Function()? filePicker;

  @override
  State<AdminMigrationPanel> createState() => _AdminMigrationPanelState();
}

class _AdminMigrationPanelState extends State<AdminMigrationPanel> {
  AdminMaintenanceController get _controller => widget.controller;

  final _exportPassword = TextEditingController();
  final _importPassword = TextEditingController();

  @override
  void initState() {
    super.initState();
    _controller.addListener(_onChanged);
    _controller.parent.addListener(_onChanged);
  }

  @override
  void dispose() {
    _controller.removeListener(_onChanged);
    _controller.parent.removeListener(_onChanged);
    _exportPassword.dispose();
    _importPassword.dispose();
    super.dispose();
  }

  void _onChanged() {
    if (mounted) setState(() {});
  }

  void _showMessage() {
    final message = _controller.message;
    if (message == null) return;
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(SnackBar(content: Text(message)));
    _controller.clearMessage();
  }

  Future<void> _export() async {
    // 取消（对话框取消/密码为空）不发送请求。
    final password = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('导出加密备份'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text(
              '备份文件使用 NEWERATV2: 加密格式（neweratv-backup-*.dat），'
              '含全部配置与用户数据，请妥善保管密码与文件。',
            ),
            const SizedBox(height: 8),
            TextField(
              key: const ValueKey('export-password-field'),
              controller: _exportPassword,
              obscureText: true,
              autofocus: true,
              decoration: const InputDecoration(labelText: '加密密码'),
            ),
          ],
        ),
        actions: [
          TextButton(
            key: const ValueKey('export-cancel'),
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('取消'),
          ),
          FilledButton(
            key: const ValueKey('export-confirm'),
            onPressed: () => Navigator.of(context).pop(_exportPassword.text),
            child: const Text('导出'),
          ),
        ],
      ),
    );
    if (password == null || password.isEmpty) return;
    final ok = await _controller.exportBackup(password);
    if (!mounted) return;
    if (ok) {
      final file = _controller.lastExport;
      await _saveBackup(file);
    }
    _showMessage();
  }

  /// 保存备份到用户可选位置；桌面端默认写入文档目录。
  Future<void> _saveBackup(AdminBackupFile? file) async {
    if (file == null) return;
    try {
      final File target;
      if (defaultTargetPlatform == TargetPlatform.macOS ||
          defaultTargetPlatform == TargetPlatform.linux) {
        final location = await FileSelectorPlatform.instance.getSaveLocation(
          options: SaveDialogOptions(suggestedName: file.filename),
        );
        if (location == null) return;
        target = File(location.path);
      } else {
        final directory = await getApplicationDocumentsDirectory();
        target = File(
          '${directory.path}${Platform.pathSeparator}${file.filename}',
        );
      }
      await target.writeAsBytes(file.bytes, flush: true);
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('已保存到 ${target.path}')));
      }
    } on Object catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('备份生成成功，但保存文件失败：$error')));
      }
    }
  }

  bool _importConfirming = false;

  Future<void> _import() async {
    if (_importConfirming || !_controller.isOwner) return;
    _importConfirming = true;
    try {
      final picker = widget.filePicker ?? _pickFileDefault;
      final picked = await picker();
      if (!mounted || picked == null) return;
      final confirmedVersion = _controller.parent.snapshot?.version;
      if (confirmedVersion == null) return;
      _importPassword.clear();
      var backupVerified = false;
      final password = await showDialog<String>(
        context: context,
        builder: (context) => StatefulBuilder(
          builder: (context, update) => AlertDialog(
            title: const Text('导入备份'),
            scrollable: true,
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('目标站点：${_controller.targetOrigin}'),
                Text('将导入 ${picked.name}，覆盖目标站点的全部配置与用户数据。'),
                CheckboxListTile(
                  key: const ValueKey('import-backup-verified'),
                  title: const Text('已核验待导入文件及目标站点的可恢复备份'),
                  value: backupVerified,
                  onChanged: (checked) =>
                      update(() => backupVerified = checked == true),
                ),
                TextField(
                  key: const ValueKey('import-password-field'),
                  controller: _importPassword,
                  obscureText: true,
                  onChanged: (_) => update(() {}),
                  decoration: const InputDecoration(labelText: '解密密码'),
                ),
              ],
            ),
            actions: [
              TextButton(
                key: const ValueKey('import-cancel'),
                onPressed: () => Navigator.pop(context),
                child: const Text('取消'),
              ),
              FilledButton(
                key: const ValueKey('import-confirm'),
                onPressed: backupVerified && _importPassword.text.isNotEmpty
                    ? () => Navigator.pop(context, _importPassword.text)
                    : null,
                child: const Text('导入并覆盖'),
              ),
            ],
          ),
        ),
      );
      if (!mounted) return;
      _importPassword.clear();
      if (password == null || !_controller.isOwner) return;
      await _controller.importBackup(
        bytes: picked.bytes,
        filename: picked.name,
        password: password,
        confirmedVersion: confirmedVersion,
      );
      if (mounted) _showMessage();
    } finally {
      _importConfirming = false;
    }
  }

  Future<({String name, List<int> bytes})?> _pickFileDefault() async {
    if (!mounted) return null;
    if (defaultTargetPlatform == TargetPlatform.iOS ||
        defaultTargetPlatform == TargetPlatform.macOS ||
        defaultTargetPlatform == TargetPlatform.linux) {
      try {
        final selected = await FileSelectorPlatform.instance.openFile();
        if (selected == null) return null;
        return (name: selected.name, bytes: await selected.readAsBytes());
      } on Object {
        if (mounted) {
          ScaffoldMessenger.of(
            context,
          ).showSnackBar(const SnackBar(content: Text('无法读取备份，请检查文件权限后重新选择。')));
        }
        return null;
      }
    }
    var enteredPath = '';
    final path = defaultTargetPlatform == TargetPlatform.windows
        ? await showDialog<String>(
            context: context,
            builder: (_) => const BackupPicker(
              initialDirectory: getApplicationDocumentsDirectory,
            ),
          )
        : await showDialog<String>(
            context: context,
            builder: (context) => AlertDialog(
              title: const Text('选择备份文件'),
              content: TextField(
                key: const ValueKey('backup-path-field'),
                onChanged: (value) => enteredPath = value,
                autofocus: true,
                decoration: const InputDecoration(
                  labelText: '备份文件路径',
                  hintText: 'neweratv-backup-*.dat',
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(context).pop(),
                  child: const Text('取消'),
                ),
                FilledButton(
                  key: const ValueKey('backup-path-confirm'),
                  onPressed: () =>
                      Navigator.of(context).pop(enteredPath.trim()),
                  child: const Text('确定'),
                ),
              ],
            ),
          );
    if (path == null || path.isEmpty) return null;
    try {
      final file = File(path);
      final bytes = await file.readAsBytes();
      return (name: path.split(Platform.pathSeparator).last, bytes: bytes);
    } on Object {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('无法读取备份文件，请重新选择')));
      }
      return null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    if (!_controller.isOwner) {
      return const Padding(
        padding: EdgeInsets.only(top: 8),
        child: Text('仅站长可导出或导入备份。'),
      );
    }
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(4, 4, 4, 32),
      child: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 980),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                '备份使用 NEWERATV2: 加密格式（neweratv-backup-*.dat），'
                '包含全部站点配置与用户数据。导入会覆盖当前数据，请先核验备份。',
                style: theme.textTheme.bodySmall,
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  FilledButton.icon(
                    key: const ValueKey('backup-export'),
                    onPressed:
                        _controller.phase == AdminMaintenancePhase.working
                        ? null
                        : _export,
                    icon: const Icon(Icons.download_rounded, size: 18),
                    label: const Text('导出备份'),
                  ).target(context, 0),
                  FilledButton.tonalIcon(
                    key: const ValueKey('backup-import'),
                    onPressed:
                        _controller.phase == AdminMaintenancePhase.working
                        ? null
                        : _import,
                    icon: const Icon(Icons.upload_rounded, size: 18),
                    label: const Text('导入备份'),
                  ).target(context, 2),
                ],
              ),
              if (_controller.message != null) ...[
                const SizedBox(height: 12),
                Text(
                  _controller.message!,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: _controller.phase == AdminMaintenancePhase.error
                        ? theme.colorScheme.error
                        : null,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// 模块 11：重置面板。
class AdminResetPanel extends StatefulWidget {
  const AdminResetPanel({super.key, required this.controller});

  final AdminMaintenanceController controller;

  @override
  State<AdminResetPanel> createState() => _AdminResetPanelState();
}

class _AdminResetPanelState extends State<AdminResetPanel> {
  AdminMaintenanceController get _controller => widget.controller;

  @override
  void initState() {
    super.initState();
    _controller.addListener(_onChanged);
    _controller.parent.addListener(_onChanged);
  }

  @override
  void dispose() {
    _controller.removeListener(_onChanged);
    _controller.parent.removeListener(_onChanged);
    super.dispose();
  }

  void _onChanged() {
    if (mounted) setState(() {});
  }

  void _showMessage() {
    final message = _controller.message;
    if (message == null) return;
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(SnackBar(content: Text(message)));
    _controller.clearMessage();
  }

  bool _resetConfirming = false;

  Future<void> _reset() async {
    if (_resetConfirming || !_controller.isOwner) return;
    _resetConfirming = true;
    try {
      var backupVerified = false;
      var phrase = '';
      final confirmedVersion = _controller.parent.snapshot?.version;
      if (confirmedVersion == null) return;
      final ok = await showDialog<bool>(
        context: context,
        builder: (context) => StatefulBuilder(
          builder: (context, update) => AlertDialog(
            title: const Text('重置站点配置'),
            scrollable: true,
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('目标站点：${_controller.targetOrigin}'),
                const Text('重置将丢弃目标站点的手工来源、分类、直播源、用户配置及权限变更。'),
                CheckboxListTile(
                  key: const ValueKey('reset-backup-verified'),
                  title: const Text('已核验目标站点备份及恢复路径'),
                  value: backupVerified,
                  onChanged: (checked) =>
                      update(() => backupVerified = checked == true),
                ),
                TextField(
                  key: const ValueKey('reset-confirmation-phrase'),
                  decoration: const InputDecoration(labelText: '输入「重置」确认'),
                  onChanged: (value) => update(() => phrase = value.trim()),
                ),
              ],
            ),
            actions: [
              TextButton(
                key: const ValueKey('reset-cancel'),
                onPressed: () => Navigator.pop(context, false),
                child: const Text('取消'),
              ),
              FilledButton(
                key: const ValueKey('reset-confirm'),
                onPressed: backupVerified && phrase == '重置'
                    ? () => Navigator.pop(context, true)
                    : null,
                child: const Text('确认重置'),
              ),
            ],
          ),
        ),
      );
      if (!mounted || ok != true || !_controller.isOwner) return;
      await _controller.resetConfig(confirmedVersion: confirmedVersion);
      if (mounted) _showMessage();
    } finally {
      _resetConfirming = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    if (!_controller.isOwner) {
      return const Padding(
        padding: EdgeInsets.only(top: 8),
        child: Text('仅站长可重置站点配置。'),
      );
    }
    return Padding(
      padding: const EdgeInsets.all(8),
      child: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 980),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                '重置不会自动重试；'
                '执行前需输入确认。配置重置后回读最新快照。',
                style: theme.textTheme.bodySmall,
              ),
              const SizedBox(height: 12),
              FilledButton.icon(
                key: const ValueKey('reset-start'),
                style: FilledButton.styleFrom(
                  backgroundColor: theme.colorScheme.error,
                  foregroundColor: theme.colorScheme.onError,
                ),
                onPressed: _controller.phase == AdminMaintenancePhase.working
                    ? null
                    : _reset,
                icon: const Icon(Icons.restart_alt_rounded, size: 18),
                label: const Text('重置站点配置'),
              ).target(context, 2),
              if (_controller.message != null) ...[
                const SizedBox(height: 12),
                Text(
                  _controller.message!,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: _controller.phase == AdminMaintenancePhase.error
                        ? theme.colorScheme.error
                        : null,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// 模块 12：版本信息 + 缓存管理面板。
class AdminVersionPanel extends StatefulWidget {
  const AdminVersionPanel({
    super.key,
    required this.controller,
    this.readOnly = false,
  });

  final AdminMaintenanceController controller;
  final bool readOnly;

  @override
  State<AdminVersionPanel> createState() => _AdminVersionPanelState();
}

class _AdminVersionPanelState extends State<AdminVersionPanel> {
  AdminMaintenanceController get _controller => widget.controller;
  String _cacheSummary = '';

  @override
  void initState() {
    super.initState();
    _controller.addListener(_onChanged);
    _controller.parent.addListener(_onChanged);
    if (!widget.readOnly) _refreshCacheStats();
  }

  @override
  void dispose() {
    _controller.removeListener(_onChanged);
    _controller.parent.removeListener(_onChanged);
    super.dispose();
  }

  void _onChanged() {
    if (mounted) {
      setState(() {});
      if (!widget.readOnly) _refreshCacheStats();
    }
  }

  Future<void> _refreshCacheStats() async {
    final stats = await _controller.cacheStats();
    if (!mounted) return;
    setState(() {
      _cacheSummary =
          '${stats.count} 个缓存文件，共 ${(stats.bytes / 1024).toStringAsFixed(1)} KB';
    });
  }

  void _showMessage() {
    final message = _controller.message;
    if (message == null) return;
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(SnackBar(content: Text(message)));
    _controller.clearMessage();
    _refreshCacheStats();
  }

  Future<void> _check() async {
    await _controller.checkVersion();
    if (mounted) _showMessage();
  }

  Future<void> _clearCache() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('清理缓存'),
        content: Text('将清理 $_cacheSummary 与图片缓存；收藏、播放记录等个人数据不受影响。'),
        actions: [
          TextButton(
            key: const ValueKey('cache-cancel'),
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            key: const ValueKey('cache-confirm'),
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('清理'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await _controller.clearCache();
    if (mounted) _showMessage();
  }

  Future<void> _wipeLocal() async {
    final files = await _controller.personalDataFiles();
    if (!mounted) return;
    final existing = files
        .where((file) => file.existsSync())
        .map((file) => file.path.split(Platform.pathSeparator).last)
        .toList();
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('清空本地个人数据'),
        content: existing.isEmpty
            ? const Text('本地暂无个人记录文件。')
            : Text('将删除以下本地个人记录（不可恢复）：\n${existing.join('\n')}'),
        actions: [
          TextButton(
            key: const ValueKey('wipe-cancel'),
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            key: const ValueKey('wipe-confirm'),
            onPressed: existing.isEmpty
                ? null
                : () => Navigator.of(context).pop(true),
            child: const Text('清空'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await _controller.wipeLocalData();
    if (mounted) _showMessage();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final current = _controller.currentVersionResolver();
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(4, 4, 4, 32),
      child: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 980),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Card(
                child: ListTile(
                  title: Text(widget.readOnly ? '当前站点版本' : '客户端版本'),
                  subtitle: Text(current.isEmpty ? '未知' : current),
                  trailing: FilledButton.tonalIcon(
                    key: const ValueKey('version-check'),
                    onPressed:
                        _controller.phase == AdminMaintenancePhase.working
                        ? null
                        : _check,
                    icon: const Icon(Icons.system_update_alt_rounded, size: 18),
                    label: const Text('检查更新'),
                  ).target(context, 2),
                ),
              ),
              if (_controller.versionStatus == AdminVersionStatus.fetchFailed)
                Text(
                  key: const ValueKey('version-fetch-failed'),
                  '版本查询失败，请稍后再试（未确认是否已最新）',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.error,
                  ),
                )
              else if (_controller.versionStatus ==
                  AdminVersionStatus.hasUpdate)
                Text(
                  key: const ValueKey('version-has-update'),
                  '发现新版本 ${_controller.latestVersion}，请前往发布页更新',
                  style: theme.textTheme.bodySmall,
                )
              else if (_controller.versionStatus == AdminVersionStatus.noUpdate)
                Text(
                  key: const ValueKey('version-no-update'),
                  '已是最新版本',
                  style: theme.textTheme.bodySmall,
                ),
              if (!widget.readOnly) ...[
                const SizedBox(height: 12),
                Card(
                  child: ListTile(
                    title: const Text('清理缓存'),
                    subtitle: Text('$_cacheSummary · 不影响收藏与播放记录'),
                    trailing: IconButton(
                      key: const ValueKey('cache-clear'),
                      tooltip: '清理缓存',
                      onPressed:
                          _controller.phase == AdminMaintenancePhase.working
                          ? null
                          : _clearCache,
                      icon: const Icon(Icons.cleaning_services_outlined),
                    ),
                  ),
                ),
                Card(
                  child: ListTile(
                    title: Text(
                      '清空本地个人数据',
                      style: TextStyle(color: theme.colorScheme.error),
                    ),
                    subtitle: const Text('删除本机收藏、播放记录与偏好（不可恢复）'),
                    trailing: IconButton(
                      key: const ValueKey('local-wipe'),
                      tooltip: '清空本地数据',
                      onPressed:
                          _controller.phase == AdminMaintenancePhase.working
                          ? null
                          : _wipeLocal,
                      icon: Icon(
                        Icons.delete_forever_outlined,
                        color: theme.colorScheme.error,
                      ),
                    ),
                  ),
                ),
              ],
              if (_controller.message != null)
                Text(
                  _controller.message!,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: _controller.phase == AdminMaintenancePhase.error
                        ? theme.colorScheme.error
                        : null,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

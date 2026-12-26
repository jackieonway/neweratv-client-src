import 'dart:convert';

import 'package:neweratv/features/admin/ui/admin_action.dart';
import 'package:flutter/material.dart';

import '../../../core/theme/app_colors.dart';
import '../domain/admin_subscription_controller.dart';

/// 模块 02：配置订阅面板。
/// 非站长只读；站长可改地址/自动更新，首次绑定或换地址保存前先拉取。
class AdminSubscriptionPanel extends StatefulWidget {
  const AdminSubscriptionPanel({super.key, required this.controller});

  final AdminSubscriptionController controller;

  @override
  State<AdminSubscriptionPanel> createState() => _AdminSubscriptionPanelState();
}

class _AdminSubscriptionPanelState extends State<AdminSubscriptionPanel> {
  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onChanged);
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onChanged);
    super.dispose();
  }

  void _onChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _confirmSave() async {
    final controller = widget.controller;
    final replaceFile = controller.hasPreview || controller.needsFetch;
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('确认保存订阅'),
        content: Text(
          replaceFile ? '拉取的内容将替换本站配置文件并同步关联来源。' : '保留当前文件内容，仅调整订阅设置。',
        ),
        actions: [
          TextButton(
            key: const ValueKey('subscription-cancel'),
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            key: const ValueKey('subscription-confirm'),
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('确认保存'),
          ),
        ],
      ),
    );
    // 取消保存：不写入任何内容。
    if (ok == true) await controller.save();
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    final theme = Theme.of(context);
    if (!controller.isOwner) {
      final subscription = controller.savedUrl;
      return Padding(
        padding: const EdgeInsets.only(top: 8),
        child: Text(
          '仅站长可配置订阅。当前订阅地址：${subscription.isEmpty ? "未绑定" : subscription}',
          style: theme.textTheme.bodyMedium,
        ),
      );
    }
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(4, 4, 4, 32),
      child: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1220),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                '自动更新或保存拉取内容会替换配置文件，重新同步文件来源的视频源、分类和直播源。',
                style: theme.textTheme.bodySmall,
              ),
              const SizedBox(height: 12),
              TextFormField(
                key: const ValueKey('subscription-url-field'),
                initialValue: controller.url,
                decoration: const InputDecoration(
                  labelText: '订阅地址',
                  hintText: 'https://example.com/config.txt',
                  border: OutlineInputBorder(),
                ),
                onChanged: controller.setUrl,
              ).target(context, 0),
              SwitchListTile(
                key: const ValueKey('subscription-auto-update'),
                contentPadding: EdgeInsets.zero,
                title: const Text('自动更新'),
                value: controller.autoUpdate,
                onChanged: controller.setAutoUpdate,
              ).target(context, 1),
              Text(
                controller.url.trim().isNotEmpty
                    ? '首次保存、更换地址或当前无源时，保存将自动拉取并应用配置。'
                    : '保存空地址将关闭自动更新，保留现有配置文件。',
                style: theme.textTheme.bodySmall,
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  FilledButton.icon(
                    key: const ValueKey('subscription-save'),
                    onPressed: controller.busy || controller.fetching
                        ? null
                        : _confirmSave,
                    icon: const Icon(Icons.save_rounded),
                    label: Text(controller.busy ? '保存中...' : '保存订阅设置'),
                  ),
                  OutlinedButton.icon(
                    key: const ValueKey('subscription-fetch'),
                    onPressed:
                        controller.busy ||
                            controller.fetching ||
                            controller.url.trim().isEmpty
                        ? null
                        : controller.fetch,
                    icon: const Icon(Icons.cloud_download_rounded),
                    label: Text(controller.fetching ? '拉取中...' : '拉取配置'),
                  ).target(context, 2),
                  OutlinedButton.icon(
                    onPressed: controller.busy || controller.fetching
                        ? null
                        : () => controller.setUrl(''),
                    icon: const Icon(Icons.link_off_rounded),
                    label: const Text('清空地址'),
                  ),
                ],
              ),
              if (controller.message != null) ...[
                const SizedBox(height: 12),
                Text(
                  controller.message!,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: AppColors.emberDeep,
                  ),
                ),
              ],
              if (AdminAction.of(context) == 2)
                Text(
                  controller.hasPreview
                      ? _diff(
                          controller.parent.snapshot?.configFile,
                          controller.fetchedContent,
                        )
                      : '请先拉取配置后预览差异',
                ),
              if (controller.hasPreview) ...[
                const SizedBox(height: 12),
                TextFormField(
                  initialValue: controller.fetchedContent,
                  maxLines: 6,
                  decoration: const InputDecoration(
                    labelText: '拉取内容预览（可编辑）',
                    border: OutlineInputBorder(),
                  ),
                  onChanged: (value) => controller.setFetchedContent(value),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// 模块 03：配置文件面板（仅站长）。保存前区分「覆盖」与「显式清空」。
class AdminConfigFilePanel extends StatefulWidget {
  const AdminConfigFilePanel({super.key, required this.controller});

  final AdminConfigFileController controller;

  @override
  State<AdminConfigFilePanel> createState() => _AdminConfigFilePanelState();
}

class _AdminConfigFilePanelState extends State<AdminConfigFilePanel> {
  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onChanged);
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onChanged);
    super.dispose();
  }

  void _onChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _confirmSave({required bool clear}) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(clear ? '清空配置并移除所有源？' : '覆盖配置文件'),
        content: Text(
          clear
              ? '所有点播源和直播源（包括手动添加的源）及配置文件导入的分类都将删除。'
                    '订阅地址会保留，自动更新将关闭。此操作不可撤销。'
              : '将同步视频源、分类及直播源。请先确认备份可用。',
        ),
        actions: [
          TextButton(
            key: const ValueKey('file-cancel'),
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            key: const ValueKey('file-confirm'),
            style: clear
                ? FilledButton.styleFrom(
                    backgroundColor: Theme.of(context).colorScheme.error,
                  )
                : null,
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(clear ? '确认清空' : '确认覆盖'),
          ),
        ],
      ),
    );
    // 取消保存：不写入任何内容。
    if (ok == true) await widget.controller.save(clear: clear);
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    final theme = Theme.of(context);
    if (!controller.isOwner) {
      return Padding(
        padding: const EdgeInsets.only(top: 8),
        child: Text('仅站长可编辑配置文件。', style: theme.textTheme.bodyMedium),
      );
    }
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(4, 4, 4, 32),
      child: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1220),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                '仅站长可编辑。保存前请备份，文件来源的条目由此处统一维护。',
                style: theme.textTheme.bodySmall,
              ),
              const SizedBox(height: 12),
              TextFormField(
                key: const ValueKey('config-file-field'),
                initialValue: controller.text,
                maxLines: 12,
                style: const TextStyle(fontFamily: 'monospace'),
                decoration: const InputDecoration(
                  labelText: '配置文件内容（JSON）',
                  border: OutlineInputBorder(),
                ),
                onChanged: controller.setText,
              ).target(context, 0),
              if (AdminAction.of(context) == 1)
                Text(
                  controller.validate() ??
                      (controller.text.trim().isEmpty ? '配置为空' : 'JSON 格式正确'),
                ).target(context, 1),
              if (AdminAction.of(context) == 2)
                Text(
                  _diff(
                    controller.parent.snapshot?.configFile,
                    controller.text,
                  ),
                ).target(context, 2),
              if (controller.text.trim().isEmpty) ...[
                const SizedBox(height: 8),
                Text(
                  '保存空配置将移除全部点播源和直播源，并关闭订阅自动更新。',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.error,
                  ),
                ),
              ],
              if (controller.message != null) ...[
                const SizedBox(height: 12),
                Text(
                  controller.message!,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.error,
                  ),
                ),
              ],
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  FilledButton.icon(
                    key: const ValueKey('config-file-save'),
                    onPressed: controller.busy
                        ? null
                        : () => _confirmSave(
                            clear: controller.text.trim().isEmpty,
                          ),
                    icon: const Icon(Icons.save_rounded),
                    label: Text(controller.busy ? '保存中...' : '保存配置文件'),
                  ),
                  OutlinedButton.icon(
                    key: const ValueKey('config-file-clear'),
                    onPressed: controller.busy || controller.text.isEmpty
                        ? null
                        : () => controller.setText(''),
                    icon: const Icon(Icons.delete_outline_rounded),
                    label: const Text('清空内容'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 只显示变更统计，不泄露配置值。
String _diff(String? saved, String draft) {
  if (saved == null) return '暂无可对比的站点配置';
  Map<String, dynamic> parse(String raw) => raw.trim().isEmpty
      ? <String, dynamic>{}
      : jsonDecode(raw) as Map<String, dynamic>;
  try {
    final a = parse(saved), b = parse(draft);
    final old = a.keys.toSet(), next = b.keys.toSet();
    final changed = old
        .intersection(next)
        .where((k) => jsonEncode(a[k]) != jsonEncode(b[k]))
        .length;
    return '顶层字段：新增 ${next.difference(old).length}，删除 ${old.difference(next).length}，修改 $changed';
  } on FormatException {
    return '请先校验 JSON 格式';
  } on TypeError {
    return '配置必须为 JSON 对象';
  }
}

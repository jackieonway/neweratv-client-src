import 'package:flutter/material.dart';

import '../../../core/widgets/state_views.dart';
import '../data/space_mode.dart';
import '../domain/local_space_controller.dart';

/// 本地空间页。订阅解析先进入临时快照，用户确认后才写盘。
class LocalSpacePage extends StatefulWidget {
  const LocalSpacePage({super.key, required this.controller});

  final LocalSpaceController controller;

  @override
  State<LocalSpacePage> createState() => _LocalSpacePageState();
}

class _LocalSpacePageState extends State<LocalSpacePage> {
  final TextEditingController _urlController = TextEditingController();

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onChanged);
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onChanged);
    _urlController.dispose();
    super.dispose();
  }

  void _onChanged() {
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        centerTitle: true,
        title: const Text('本地订阅与数据空间'),
        leading: const BackButton(),
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 32),
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _Section(
                  title: '当前空间',
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (MediaQuery.sizeOf(context).height >= 760 &&
                          controller.candidate == null) ...[
                        ClipRRect(
                          borderRadius: BorderRadius.circular(12),
                          child: Image.asset(
                            'assets/scenes/island.png',
                            height: 88,
                            fit: BoxFit.cover,
                          ),
                        ),
                        const SizedBox(height: 14),
                      ],
                      SegmentedButton<AppSpaceMode>(
                        segments: const [
                          ButtonSegment(
                            value: AppSpaceMode.server,
                            label: Text('服务器'),
                            icon: Icon(Icons.cloud_outlined),
                          ),
                          ButtonSegment(
                            value: AppSpaceMode.local,
                            label: Text('本地'),
                            icon: Icon(Icons.storage_rounded),
                          ),
                        ],
                        selected: {controller.mode},
                        onSelectionChanged: (selection) =>
                            controller.switchMode(selection.first),
                      ),
                      const SizedBox(height: 10),
                      Text(
                        '两个空间的记录、收藏与历史互相隔离；切换或清空本地空间不会改动服务器账号。',
                        style: theme.textTheme.bodyMedium,
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                _Section(
                  title: '订阅预览',
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      TextField(
                        key: const ValueKey<String>('local-subscription-url'),
                        controller: _urlController,
                        keyboardType: TextInputType.url,
                        autocorrect: false,
                        decoration: const InputDecoration(
                          labelText: '订阅地址',
                          hintText: 'https://example/config.txt',
                          prefixIcon: Icon(Icons.link_rounded),
                          border: OutlineInputBorder(),
                        ),
                      ),
                      const SizedBox(height: 12),
                      Semantics(
                        button: true,
                        label: '预览订阅变更按钮',
                        child: FilledButton.icon(
                          key: const ValueKey<String>('local-preview-button'),
                          onPressed: controller.isBusy
                              ? null
                              : () => controller.preview(_urlController.text),
                          icon: const Icon(Icons.compare_arrows_rounded),
                          label: const Text('预览变更'),
                        ),
                      ),
                      const SizedBox(height: 12),
                      _buildPreview(context, controller),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                _Section(
                  title: '本地快照',
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _buildSnapshot(context, controller),
                      if (controller.hasCommittedSnapshot) ...[
                        const SizedBox(height: 12),
                        Row(
                          children: [
                            Expanded(
                              child: OutlinedButton.icon(
                                key: const ValueKey<String>(
                                  'local-rebuild-button',
                                ),
                                onPressed: controller.isBusy
                                    ? null
                                    : controller.rebuild,
                                icon: const Icon(Icons.refresh_rounded),
                                label: const Text('重新拉取'),
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: OutlinedButton.icon(
                                key: const ValueKey<String>(
                                  'local-clear-button',
                                ),
                                onPressed: controller.isBusy
                                    ? null
                                    : () => _confirmClear(context, controller),
                                icon: const Icon(Icons.delete_outline_rounded),
                                label: const Text('清空本地'),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildPreview(BuildContext context, LocalSpaceController controller) {
    final theme = Theme.of(context);
    switch (controller.status) {
      case LocalSpaceStatus.idle:
        return Text(
          '解析只生成临时快照；失败或取消不会影响已保存的本地数据。',
          style: theme.textTheme.bodyMedium,
        );
      case LocalSpaceStatus.previewing:
      case LocalSpaceStatus.applying:
        return const AppLoadingView(label: '正在处理订阅…');
      case LocalSpaceStatus.error:
        return AppErrorView(
          message: controller.message ?? '订阅处理失败',
          onRetry: () => controller.preview(_urlController.text),
          retryLabel: '重试预览',
        );
      case LocalSpaceStatus.previewReady:
        final diff = controller.diff;
        if (diff == null) return const SizedBox.shrink();
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: theme.colorScheme.outlineVariant),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('变更预览', style: theme.textTheme.titleMedium),
                  const SizedBox(height: 8),
                  Text(
                    '搜索源：新增 ${diff.addedSources.length}，移除 ${diff.removedSources.length}，变更 ${diff.changedSources.length}',
                  ),
                  Text(
                    '直播源：新增 ${diff.addedLive.length}，移除 ${diff.removedLive.length}，变更 ${diff.changedLive.length}',
                  ),
                  if (!diff.hasChanges) ...[
                    const SizedBox(height: 6),
                    Text('内容与当前快照一致', style: theme.textTheme.bodyMedium),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: FilledButton.icon(
                    key: const ValueKey<String>('local-apply-button'),
                    onPressed: controller.isBusy
                        ? null
                        : controller.applyPreview,
                    icon: const Icon(Icons.check_rounded),
                    label: const Text('应用并切换'),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: OutlinedButton.icon(
                    key: const ValueKey<String>('local-cancel-button'),
                    onPressed: controller.isBusy
                        ? null
                        : controller.cancelPreview,
                    icon: const Icon(Icons.close_rounded),
                    label: const Text('取消'),
                  ),
                ),
              ],
            ),
          ],
        );
    }
  }

  Widget _buildSnapshot(BuildContext context, LocalSpaceController controller) {
    final snapshot = controller.snapshot;
    final theme = Theme.of(context);
    if (snapshot == null) {
      return const AppEmptyView(
        title: '尚无本地快照',
        message: '预览并应用订阅后，本地空间即可离线读取上次成功的数据。',
        icon: Icons.storage_outlined,
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          '搜索源 ${snapshot.sources.length} 个 · 直播源 ${snapshot.liveSources.length} 个',
          style: theme.textTheme.bodyLarge,
        ),
        const SizedBox(height: 4),
        Text(
          snapshot.fetchedAtMs == null
              ? '获取时间未知'
              : '获取时间 ${DateTime.fromMillisecondsSinceEpoch(snapshot.fetchedAtMs!)}',
          style: theme.textTheme.bodyMedium,
        ),
      ],
    );
  }

  Future<void> _confirmClear(
    BuildContext context,
    LocalSpaceController controller,
  ) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('清空本地空间？'),
        content: const Text('将移除本地订阅快照与此前成功的数据；服务器账号、记录和收藏不会被删除。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('确认清空'),
          ),
        ],
      ),
    );
    if (confirmed == true && mounted) await controller.clearLocal();
  }
}

class _Section extends StatelessWidget {
  const _Section({required this.title, required this.child});

  final String title;
  final Widget child;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(18),
    decoration: BoxDecoration(
      color: Theme.of(context).colorScheme.surface,
      borderRadius: BorderRadius.circular(14),
      border: Border.all(color: Theme.of(context).colorScheme.outlineVariant),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(title, style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 14),
        child,
      ],
    ),
  );
}

import 'package:neweratv/features/admin/ui/admin_action.dart';
import 'package:flutter/material.dart';

import '../data/admin_models.dart';
import '../domain/admin_content_controller.dart';

class _Notice extends StatelessWidget {
  const _Notice({required this.text, required this.isError});
  final String text;
  final bool isError;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Text(
        text,
        style: theme.textTheme.bodySmall?.copyWith(
          color: isError ? theme.colorScheme.error : null,
        ),
      ),
    );
  }
}

/// 模块 06：视频源维护面板。
class AdminSourcesPanel extends StatefulWidget {
  const AdminSourcesPanel({super.key, required this.controller});

  final AdminContentController controller;

  @override
  State<AdminSourcesPanel> createState() => _AdminSourcesPanelState();
}

class _AdminSourcesPanelState extends State<AdminSourcesPanel> {
  AdminContentController get _controller => widget.controller;
  final _query = TextEditingController();
  bool _selectMode = false;
  final Set<String> _selected = <String>{};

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
    _query.dispose();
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
      ..showSnackBar(
        SnackBar(
          content: Text(message),
          backgroundColor: _controller.phase == AdminContentPhase.error
              ? Theme.of(context).colorScheme.error
              : null,
        ),
      );
    _controller.clearMessage();
  }

  Future<void> _add() async {
    (String, String, String)? draft;
    String? problem;
    while (_controller.canManageSources) {
      if (!mounted) return;
      final form = await showDialog<(String, String, String)>(
        context: context,
        builder: (_) => _AddSourceDialog(draft: draft, problem: problem),
      );
      if (!mounted || form == null) return;
      draft = form;
      if (await _controller.addSource(form.$1, form.$2, form.$3)) {
        if (mounted) _showMessage();
        return;
      }
      problem = '未能确认已保存，请核对配置或修正输入后再试。';
    }
  }

  Future<void> _deleteSelected() async {
    final keys = _selected.toList();
    if (keys.isEmpty) return;
    // 批删列出对象；文件源直接拒绝。
    final blocked = _controller.deletableKeysOf(keys);
    if (blocked.isNotEmpty) {
      await _controller.deleteSources(keys);
      if (mounted) _showMessage();
      return;
    }
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('删除视频源'),
        content: Text(
          '将删除 ${keys.length} 个手工视频源：\n${keys.join('、')}\n'
          '删除后其用户/组授权将同步移除，不可恢复。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            key: const ValueKey('source-delete-confirm'),
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await _controller.deleteSources(keys);
    if (mounted) {
      _showMessage();
      setState(() {
        _selected.clear();
        _selectMode = false;
      });
    }
  }

  Future<void> _validate() async {
    _controller.startValidate(_query.text);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final sources = _controller.snapshot?.sources;
    if (sources == null) {
      return const Padding(
        padding: EdgeInsets.only(top: 8),
        child: Text('当前角色无视频源投影，不可维护视频源。'),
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
              Row(
                children: [
                  Text(
                    '共 ${sources.length} 个视频源',
                    style: theme.textTheme.bodySmall,
                  ),
                  const Spacer(),
                  FilledButton.icon(
                    key: const ValueKey('sources-add'),
                    onPressed: _add,
                    icon: const Icon(Icons.add_link, size: 18),
                    label: const Text('添加来源'),
                  ).target(context, 2),
                ],
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      key: const ValueKey('validate-query'),
                      controller: _query,
                      decoration: const InputDecoration(
                        labelText: '验证关键词',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                    ).target(context, 1),
                  ),
                  const SizedBox(width: 8),
                  FilledButton.tonalIcon(
                    key: const ValueKey('validate-start'),
                    onPressed: _controller.phase == AdminContentPhase.validating
                        ? _controller.cancelValidate
                        : _validate,
                    icon: Icon(
                      _controller.phase == AdminContentPhase.validating
                          ? Icons.stop_rounded
                          : Icons.fact_check_outlined,
                      size: 18,
                    ),
                    label: Text(
                      _controller.phase == AdminContentPhase.validating
                          ? '取消'
                          : '逐源验证',
                    ),
                  ),
                ],
              ),
              if (_controller.phase == AdminContentPhase.validating ||
                  _controller.validateResults.isNotEmpty) ...[
                const SizedBox(height: 8),
                Text(
                  _controller.phase == AdminContentPhase.validating
                      ? '正在逐源验证…${_controller.validateResults.where((r) => r.valid).length}/${_controller.validateResults.length}'
                      : _controller.validateCompleted
                      ? '验证完成：${_controller.validateResults.where((r) => r.valid).length}/${_controller.validateResults.length} 个来源有结果'
                      : '验证已中断，未完成全部来源检查',
                  key: const ValueKey('validate-summary'),
                  style: theme.textTheme.bodySmall,
                ),
              ],
              if (_controller.message != null)
                _Notice(
                  text: _controller.message!,
                  isError: _controller.phase == AdminContentPhase.error,
                ),
              const SizedBox(height: 8),
              if (_selectMode)
                Row(
                  children: [
                    TextButton(
                      key: const ValueKey('source-batch-enable'),
                      onPressed: _selected.isEmpty
                          ? null
                          : () async {
                              await _controller.batchSetEnabled(
                                _selected.toList(),
                                true,
                              );
                              if (mounted) _showMessage();
                            },
                      child: const Text('批量启用'),
                    ),
                    TextButton(
                      key: const ValueKey('source-batch-disable'),
                      onPressed: _selected.isEmpty
                          ? null
                          : () async {
                              await _controller.batchSetEnabled(
                                _selected.toList(),
                                false,
                              );
                              if (mounted) _showMessage();
                            },
                      child: const Text('批量停用'),
                    ),
                    TextButton(
                      key: const ValueKey('source-batch-delete'),
                      onPressed: _selected.isEmpty ? null : _deleteSelected,
                      child: Text(
                        '批量删除',
                        style: TextStyle(color: theme.colorScheme.error),
                      ),
                    ),
                    const Spacer(),
                    TextButton(
                      onPressed: () => setState(() {
                        _selectMode = false;
                        _selected.clear();
                      }),
                      child: const Text('退出选择'),
                    ),
                  ],
                )
              else
                Align(
                  alignment: Alignment.centerRight,
                  child: TextButton(
                    key: const ValueKey('source-select-mode'),
                    onPressed: () => setState(() => _selectMode = true),
                    child: const Text('批量操作'),
                  ),
                ),
              ...sources.map(_buildCard),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildCard(AdminSourceEntry entry) {
    final theme = Theme.of(context);
    final checked = _selected.contains(entry.key);
    return Card(
      key: ValueKey('source-card-${entry.key}'),
      margin: const EdgeInsets.only(bottom: 8),
      child: ListTile(
        leading: _selectMode
            ? Checkbox(
                value: checked,
                onChanged: (value) => setState(() {
                  value == true
                      ? _selected.add(entry.key)
                      : _selected.remove(entry.key);
                }),
              )
            : Icon(
                entry.disabled
                    ? Icons.pause_circle_outline
                    : Icons.check_circle_outline,
                color: entry.disabled
                    ? theme.colorScheme.outline
                    : theme.colorScheme.primary,
              ),
        title: Text('${entry.name}（${entry.key}）'),
        subtitle: Text(
          '${entry.fromConfigFile ? "文件来源（不可删）" : "手工来源"} · ${entry.api}',
        ),
        trailing: PopupMenuButton<String>(
          onSelected: (action) async {
            switch (action) {
              case 'toggle':
                await _controller.setSourceEnabled(entry.key, entry.disabled);
                if (mounted) _showMessage();
              case 'delete':
                await _deleteSingle(entry);
                if (mounted) _showMessage();
            }
          },
          itemBuilder: (context) => [
            PopupMenuItem(
              value: 'toggle',
              enabled: true,
              child: Text(entry.disabled ? '启用' : '停用'),
            ),
            PopupMenuItem(
              key: const ValueKey('source-delete-menu'),
              value: 'delete',
              enabled: !entry.fromConfigFile,
              child: Text(
                '删除',
                style: TextStyle(
                  color: entry.fromConfigFile
                      ? theme.colorScheme.outline
                      : theme.colorScheme.error,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _deleteSingle(AdminSourceEntry entry) async {
    if (entry.fromConfigFile) {
      // 文件源不允许按手动源删除（验收）。
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('文件来源不可删除；请通过配置订阅或文件应用移除。')));
      return;
    }
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('删除视频源'),
        content: Text('将删除手工视频源「${entry.key}」，其用户/组授权将同步移除。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await _controller.deleteSources(<String>[entry.key]);
  }
}

class _AddSourceDialog extends StatefulWidget {
  const _AddSourceDialog({this.draft, this.problem});
  final (String, String, String)? draft;
  final String? problem;

  @override
  State<_AddSourceDialog> createState() => _AddSourceDialogState();
}

class _AddSourceDialogState extends State<_AddSourceDialog> {
  late final _key = TextEditingController(text: widget.draft?.$1);
  late final _name = TextEditingController(text: widget.draft?.$2);
  late final _api = TextEditingController(text: widget.draft?.$3);

  @override
  void dispose() {
    _key.dispose();
    _name.dispose();
    _api.dispose();
    super.dispose();
  }

  bool get _valid =>
      _key.text.trim().isNotEmpty &&
      _name.text.trim().isNotEmpty &&
      _api.text.trim().isNotEmpty;

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      scrollable: true,
      title: const Text('添加视频源'),
      content: SizedBox(
        width: 340,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (widget.problem case final problem?) Text(problem),
            TextField(
              controller: _key,
              decoration: const InputDecoration(labelText: '标识（key）'),
              onChanged: (_) => setState(() {}),
            ),
            TextField(
              controller: _name,
              decoration: const InputDecoration(labelText: '名称'),
              onChanged: (_) => setState(() {}),
            ),
            TextField(
              controller: _api,
              decoration: const InputDecoration(
                labelText: '采集地址',
                hintText: 'https://example.com/api.php/provide/vod',
              ),
              onChanged: (_) => setState(() {}),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: _valid
              ? () => Navigator.of(
                  context,
                ).pop((_key.text.trim(), _name.text.trim(), _api.text.trim()))
              : null,
          child: const Text('添加'),
        ),
      ],
    );
  }
}

/// 模块 07：分类维护面板。
class AdminCategoriesPanel extends StatefulWidget {
  const AdminCategoriesPanel({super.key, required this.controller});

  final AdminContentController controller;

  @override
  State<AdminCategoriesPanel> createState() => _AdminCategoriesPanelState();
}

class _AdminCategoriesPanelState extends State<AdminCategoriesPanel> {
  AdminContentController get _controller => widget.controller;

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

  Future<void> _add() async {
    (String, String, String)? draft;
    String? problem;
    while (_controller.canManageCategories) {
      if (!mounted) return;
      final form = await showDialog<(String, String, String)>(
        context: context,
        builder: (_) => _AddCategoryDialog(draft: draft, problem: problem),
      );
      if (!mounted || form == null) return;
      draft = form;
      if (await _controller.addCategory(form.$1, form.$2, form.$3)) {
        if (mounted) _showMessage();
        return;
      }
      problem = '未能确认已保存，请核对配置或修正输入后再试。';
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final categories = _controller.snapshot?.categories;
    if (categories == null) {
      return const Padding(
        padding: EdgeInsets.only(top: 8),
        child: Text('当前角色无分类投影，不可维护分类。'),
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
                '分类保存后片库立即按新分类刷新展示（回读快照驱动）。',
                style: theme.textTheme.bodySmall,
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Text(
                    '共 ${categories.length} 个分类',
                    style: theme.textTheme.bodySmall,
                  ),
                  const Spacer(),
                  FilledButton.icon(
                    key: const ValueKey('categories-add'),
                    onPressed: _add,
                    icon: const Icon(Icons.category_outlined, size: 18),
                    label: const Text('添加分类'),
                  ).target(context, 1),
                ],
              ),
              ...categories.map(
                (entry) => Card(
                  key: ValueKey('category-card-${entry.sortKey}'),
                  margin: const EdgeInsets.only(bottom: 8),
                  child: ListTile(
                    leading: Icon(
                      entry.disabled
                          ? Icons.visibility_off_outlined
                          : Icons.visibility_outlined,
                      color: entry.disabled
                          ? theme.colorScheme.outline
                          : theme.colorScheme.primary,
                    ),
                    title: Text(entry.label),
                    subtitle: Text(
                      '${entry.type == "movie" ? "电影" : "剧集"} · ${entry.query} · '
                      '${entry.fromConfigFile ? "文件来源（不可删）" : "手工来源"}',
                    ),
                    trailing: PopupMenuButton<String>(
                      onSelected: (action) async {
                        if (action == 'toggle') {
                          await _controller.setCategoryEnabled(
                            entry.query,
                            entry.type,
                            entry.disabled,
                          );
                        } else if (action == 'delete') {
                          await _controller.deleteCategory(
                            entry.query,
                            entry.type,
                          );
                        }
                        if (mounted) _showMessage();
                      },
                      itemBuilder: (context) => [
                        PopupMenuItem(
                          value: 'toggle',
                          child: Text(entry.disabled ? '启用' : '停用'),
                        ),
                        PopupMenuItem(
                          value: 'delete',
                          enabled: !entry.fromConfigFile,
                          child: Text(
                            '删除',
                            style: TextStyle(
                              color: entry.fromConfigFile
                                  ? theme.colorScheme.outline
                                  : theme.colorScheme.error,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _AddCategoryDialog extends StatefulWidget {
  const _AddCategoryDialog({this.draft, this.problem});
  final (String, String, String)? draft;
  final String? problem;

  @override
  State<_AddCategoryDialog> createState() => _AddCategoryDialogState();
}

class _AddCategoryDialogState extends State<_AddCategoryDialog> {
  late final _name = TextEditingController(text: widget.draft?.$1);
  late final _query = TextEditingController(text: widget.draft?.$3);
  late String _type = widget.draft?.$2 ?? 'movie';

  @override
  void dispose() {
    _name.dispose();
    _query.dispose();
    super.dispose();
  }

  bool get _valid =>
      _name.text.trim().isNotEmpty && _query.text.trim().isNotEmpty;

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      scrollable: true,
      title: const Text('添加分类'),
      content: SizedBox(
        width: 320,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (widget.problem case final problem?) Text(problem),
            TextField(
              controller: _name,
              decoration: const InputDecoration(labelText: '分类名'),
              onChanged: (_) => setState(() {}),
            ),
            TextField(
              controller: _query,
              decoration: const InputDecoration(labelText: '搜索词（query）'),
              onChanged: (_) => setState(() {}),
            ),
            DropdownButtonFormField<String>(
              initialValue: _type,
              decoration: const InputDecoration(labelText: '媒体类型'),
              items: const [
                DropdownMenuItem(value: 'movie', child: Text('电影')),
                DropdownMenuItem(value: 'tv', child: Text('剧集')),
              ],
              onChanged: (value) => setState(() => _type = value ?? 'movie'),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: _valid
              ? () =>
                    Navigator.of(context)
                        .pop((_name.text.trim(), _type, _query.text.trim()))
              : null,
          child: const Text('添加'),
        ),
      ],
    );
  }
}

/// 模块 08：直播源维护面板。
class AdminLivesPanel extends StatefulWidget {
  const AdminLivesPanel({super.key, required this.controller});

  final AdminContentController controller;

  @override
  State<AdminLivesPanel> createState() => _AdminLivesPanelState();
}

class _AdminLivesPanelState extends State<AdminLivesPanel> {
  AdminContentController get _controller => widget.controller;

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

  Future<void> _edit([AdminLiveEntry? existing]) async {
    (String, String, String, String, String)? draft;
    String? problem;
    while (_controller.canManageLives) {
      if (!mounted) return;
      final form = await showDialog<(String, String, String, String, String)>(
        context: context,
        builder: (_) =>
            _LiveEditDialog(existing: existing, draft: draft, problem: problem),
      );
      if (!mounted || form == null) return;
      draft = form;
      if (await _controller.saveLive(
        isNew: existing == null,
        key: existing?.key ?? form.$1,
        name: form.$2,
        url: form.$3,
        ua: form.$4,
        epg: form.$5,
      )) {
        if (mounted) _showMessage();
        return;
      }
      problem = '未能确认已保存，请核对配置或修正输入后再试。';
    }
  }

  Future<void> _refresh() async {
    await _controller.refreshLives();
    if (mounted) _showMessage();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final lives = _controller.snapshot?.lives;
    if (lives == null) {
      return const Padding(
        padding: EdgeInsets.only(top: 8),
        child: Text('当前角色无直播源投影，不可维护直播源。'),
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
                '添加/编辑/刷新后回读频道数；刷新失败源显示 0 频道（与后端一致）。',
                style: theme.textTheme.bodySmall,
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Text(
                    '共 ${lives.length} 个直播源',
                    style: theme.textTheme.bodySmall,
                  ),
                  const Spacer(),
                  FilledButton.icon(
                    key: const ValueKey('lives-add'),
                    onPressed: () => _edit(),
                    icon: const Icon(Icons.live_tv, size: 18),
                    label: const Text('添加直播源'),
                  ).target(context, 2),
                  const SizedBox(width: 8),
                  FilledButton.tonalIcon(
                    key: const ValueKey('lives-refresh'),
                    onPressed: _controller.phase == AdminContentPhase.working
                        ? null
                        : _refresh,
                    icon: const Icon(Icons.refresh_rounded, size: 18),
                    label: const Text('刷新全部'),
                  ).target(context, 1),
                ],
              ),
              ...lives.map(
                (entry) => Card(
                  key: ValueKey('live-card-${entry.key}'),
                  margin: const EdgeInsets.only(bottom: 8),
                  child: ListTile(
                    leading: Icon(
                      entry.disabled
                          ? Icons.pause_circle_outline
                          : Icons.check_circle_outline,
                      color: entry.disabled
                          ? theme.colorScheme.outline
                          : theme.colorScheme.primary,
                    ),
                    title: Text(
                      '${entry.name.isEmpty ? entry.key : entry.name}（${entry.key}）',
                    ),
                    subtitle: Text(
                      '频道数 ${entry.channelNumber} · '
                      '${entry.fromConfigFile ? "文件来源（不可删/改）" : "手工来源"}'
                      '${entry.epg == null || entry.epg!.isEmpty ? "" : " · EPG"}',
                    ),
                    trailing: PopupMenuButton<String>(
                      onSelected: (action) async {
                        switch (action) {
                          case 'toggle':
                            await _controller.setLiveEnabled(
                              entry.key,
                              entry.disabled,
                            );
                          case 'edit':
                            await _edit(entry);
                          case 'delete':
                            await _controller.deleteLive(entry.key);
                        }
                        if (mounted) _showMessage();
                      },
                      itemBuilder: (context) => [
                        PopupMenuItem(
                          value: 'toggle',
                          child: Text(entry.disabled ? '启用' : '停用'),
                        ),
                        PopupMenuItem(
                          value: 'edit',
                          enabled: !entry.fromConfigFile,
                          child: const Text('编辑'),
                        ),
                        PopupMenuItem(
                          value: 'delete',
                          enabled: !entry.fromConfigFile,
                          child: Text(
                            '删除',
                            style: TextStyle(
                              color: entry.fromConfigFile
                                  ? theme.colorScheme.outline
                                  : theme.colorScheme.error,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _LiveEditDialog extends StatefulWidget {
  const _LiveEditDialog({required this.existing, this.draft, this.problem});
  final (String, String, String, String, String)? draft;
  final String? problem;
  final AdminLiveEntry? existing;

  @override
  State<_LiveEditDialog> createState() => _LiveEditDialogState();
}

class _LiveEditDialogState extends State<_LiveEditDialog> {
  late final TextEditingController _key = TextEditingController(
    text: widget.draft?.$1 ?? widget.existing?.key ?? '',
  );
  late final TextEditingController _name = TextEditingController(
    text: widget.draft?.$2 ?? widget.existing?.name ?? '',
  );
  late final TextEditingController _url = TextEditingController(
    text: widget.draft?.$3 ?? widget.existing?.url ?? '',
  );
  late final TextEditingController _ua = TextEditingController(
    text: widget.draft?.$4 ?? widget.existing?.ua ?? '',
  );
  late final TextEditingController _epg = TextEditingController(
    text: widget.draft?.$5 ?? widget.existing?.epg ?? '',
  );

  @override
  void dispose() {
    _key.dispose();
    _name.dispose();
    _url.dispose();
    _ua.dispose();
    _epg.dispose();
    super.dispose();
  }

  bool get _valid =>
      (widget.existing != null || _key.text.trim().isNotEmpty) &&
      _url.text.trim().isNotEmpty;

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      scrollable: true,
      title: Text(widget.existing == null ? '添加直播源' : '编辑直播源'),
      content: SizedBox(
        width: 380,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (widget.problem case final problem?) Text(problem),
            if (widget.existing == null)
              TextField(
                controller: _key,
                decoration: const InputDecoration(labelText: '标识（key）'),
                onChanged: (_) => setState(() {}),
              )
            else
              Text('标识：${widget.existing!.key}'),
            TextField(
              controller: _name,
              decoration: const InputDecoration(labelText: '名称'),
            ),
            TextField(
              controller: _url,
              decoration: const InputDecoration(
                labelText: 'M3U 地址',
                hintText: 'https://example.com/live.m3u',
              ),
              onChanged: (_) => setState(() {}),
            ),
            TextField(
              controller: _ua,
              decoration: const InputDecoration(labelText: 'UA（可选）'),
            ),
            TextField(
              controller: _epg,
              decoration: const InputDecoration(labelText: 'EPG 地址（可选）'),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: _valid
              ? () => Navigator.of(context).pop((
                  _key.text.trim(),
                  _name.text.trim(),
                  _url.text.trim(),
                  _ua.text.trim(),
                  _epg.text.trim(),
                ))
              : null,
          child: const Text('保存'),
        ),
      ],
    );
  }
}

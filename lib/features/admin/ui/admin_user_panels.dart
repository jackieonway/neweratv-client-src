import 'package:neweratv/features/admin/ui/admin_action.dart';
import 'package:flutter/material.dart';

import '../../session/models/session_snapshot.dart';
import '../data/admin_models.dart';
import '../domain/admin_controller.dart';
import '../domain/admin_users_controller.dart';

/// 通用提示条（done / error / 冲突）。
class _NoticeBar extends StatelessWidget {
  const _NoticeBar({required this.text, required this.isError});
  final String text;
  final bool isError;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: isError
            ? theme.colorScheme.errorContainer.withValues(alpha: 0.5)
            : theme.colorScheme.secondaryContainer.withValues(alpha: 0.5),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        text,
        style: theme.textTheme.bodySmall?.copyWith(
          color: isError
              ? theme.colorScheme.onErrorContainer
              : theme.colorScheme.onSecondaryContainer,
        ),
      ),
    );
  }
}

/// 敏感操作确认：列出对象与影响。
Future<bool> _confirmImpact(
  BuildContext context, {
  required String title,
  required String impact,
  String confirmLabel = '确认',
  String confirmKey = 'user-impact-confirm',
}) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(title),
      content: Text(impact),
      actions: [
        TextButton(
          key: const ValueKey('user-impact-cancel'),
          onPressed: () => Navigator.of(context).pop(false),
          child: const Text('取消'),
        ),
        FilledButton(
          key: ValueKey(confirmKey),
          onPressed: () => Navigator.of(context).pop(true),
          child: Text(confirmLabel),
        ),
      ],
    ),
  );
  return ok == true;
}

/// 片源授权选择对话框（复选；空选 = 清空个人授权，改取组并集）。
Future<List<String>?> _pickSources(
  BuildContext context, {
  required List<AdminSourceRef> sources,
  required Set<String> selected,
}) => showDialog<List<String>>(
  context: context,
  builder: (context) =>
      _SourcePickerDialog(sources: sources, selected: selected),
);

class _SourcePickerDialog extends StatefulWidget {
  const _SourcePickerDialog({required this.sources, required this.selected});

  final List<AdminSourceRef> sources;
  final Set<String> selected;

  @override
  State<_SourcePickerDialog> createState() => _SourcePickerDialogState();
}

class _SourcePickerDialogState extends State<_SourcePickerDialog> {
  late final Set<String> _selected = {...widget.selected};

  @override
  Widget build(BuildContext context) {
    if (widget.sources.isEmpty) {
      return AlertDialog(
        title: const Text('选择片源'),
        content: const Text('站点暂无视频源，无法配置片源访问权。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('关闭'),
          ),
        ],
      );
    }
    return AlertDialog(
      title: const Text('选择片源'),
      content: SizedBox(
        width: 360,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('不勾选并确认 = 清空个人授权（改取所属组并集）。'),
            const SizedBox(height: 8),
            Flexible(
              child: SingleChildScrollView(
                child: Column(
                  children: widget.sources
                      .map(
                        (source) => CheckboxListTile(
                          dense: true,
                          title: Text(source.name),
                          subtitle: Text(source.key),
                          value: _selected.contains(source.key),
                          onChanged: (checked) => setState(() {
                            checked == true
                                ? _selected.add(source.key)
                                : _selected.remove(source.key);
                          }),
                        ),
                      )
                      .toList(),
                ),
              ),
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
          key: const ValueKey('source-picker-confirm'),
          onPressed: () => Navigator.of(context).pop(_selected.toList()),
          child: const Text('确认'),
        ),
      ],
    );
  }
}

/// 模块 04：用户管理面板。
class AdminUsersPanel extends StatefulWidget {
  const AdminUsersPanel({super.key, required this.controller});

  final AdminUsersController controller;

  @override
  State<AdminUsersPanel> createState() => _AdminUsersPanelState();
}

class _AdminUsersPanelState extends State<AdminUsersPanel> {
  AdminUsersController get _controller => widget.controller;
  String _query = '';
  AdminController get _parent => _controller.parent;

  void _onChanged() {
    if (mounted) setState(() {});
  }

  @override
  void initState() {
    super.initState();
    _controller.addListener(_onChanged);
    _parent.addListener(_onChanged);
  }

  @override
  void dispose() {
    _controller.removeListener(_onChanged);
    _parent.removeListener(_onChanged);
    super.dispose();
  }

  void _showMessage(BuildContext context) {
    final message = _controller.message;
    if (message == null) return;
    final isError = _controller.phase == AdminUserPhase.error;
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(
        SnackBar(
          content: Text(message),
          backgroundColor: isError ? Theme.of(context).colorScheme.error : null,
        ),
      );
    _controller.clearMessage();
  }

  Future<void> _run(
    bool Function() guard,
    Future<bool> Function() action,
  ) async {
    if (!guard()) return;
    await action();
    if (!mounted) return;
    _showMessage(context);
  }

  Future<void> _addUser() async {
    final result = await showDialog<(String, String, String?)>(
      context: context,
      builder: (context) =>
          _AddUserDialog(groups: _controller.snapshot?.groups),
    );
    if (result == null) return;
    await _run(
      () => true,
      () => _controller.addUser(result.$1, result.$2, group: result.$3),
    );
  }

  Future<void> _resetPassword(AdminUserAccount user) async {
    final password = await showDialog<String>(
      context: context,
      builder: (context) => const _ResetPasswordDialog(),
    );
    if (password == null || password.isEmpty) return;
    await _run(
      () => true,
      () => _controller.resetPassword(user.username, password),
    );
  }

  Future<void> _editSources(AdminUserAccount user) async {
    final snapshot = _controller.snapshot;
    final keys = await _pickSources(
      context,
      sources: snapshot?.sourceKeys ?? const <AdminSourceRef>[],
      selected: {...?user.enabledApis},
    );
    if (keys == null) return;
    await _run(
      () => true,
      () => _controller.updateUserApis(user.username, keys),
    );
  }

  Future<void> _editGroups(AdminUserAccount user) async {
    final groups = _controller.snapshot?.groups ?? const <AdminUserGroup>[];
    if (groups.isEmpty) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('站点暂无用户组，可先在「用户组管理」创建。')));
      return;
    }
    final selected = await showDialog<List<String>>(
      context: context,
      builder: (context) =>
          _GroupPickerDialog(groups: groups, selected: {...?user.tags}),
    );
    if (selected == null) return;
    await _run(
      () => true,
      () => _controller.updateUserGroups(user.username, selected),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final snapshot = _controller.snapshot;
    final users = snapshot?.users;
    if (users == null) {
      return const Padding(
        padding: EdgeInsets.only(top: 8),
        child: Text('当前角色无用户管理投影，不可管理用户。'),
      );
    }
    final message = _controller.message;
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(4, 4, 4, 32),
      child: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1220),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (message != null)
                _NoticeBar(
                  text: message,
                  isError: _controller.phase == AdminUserPhase.error,
                ),
              Row(
                children: [
                  Text(
                    '共 ${users.length} 个账号',
                    style: theme.textTheme.bodySmall,
                  ),
                  const Spacer(),
                  FilledButton.icon(
                    key: const ValueKey('users-add'),
                    onPressed: _controller.canManageUsers ? _addUser : null,
                    icon: const Icon(Icons.person_add_alt_1, size: 18),
                    label: const Text('添加用户'),
                  ).target(context, 2),
                ],
              ),
              const SizedBox(height: 8),
              TextField(
                key: const ValueKey('admin-user-query'),
                decoration: const InputDecoration(
                  hintText: '搜索账号',
                  prefixIcon: Icon(Icons.search),
                ),
                onChanged: (q) =>
                    setState(() => _query = q.trim().toLowerCase()),
              ).target(context, 0),
              const SizedBox(height: 8),
              ...users
                  .where((u) => u.username.toLowerCase().contains(_query))
                  .map(_buildUserCard),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildUserCard(AdminUserAccount user) {
    final theme = Theme.of(context);
    final isSelf = user.username == _controller.snapshot?.actor;
    final allowed = user.allowedActionsFor(
      _controller.snapshot?.role ?? UserRole.user,
      _controller.snapshot?.actor ?? '',
    );
    return Card(
      key: ValueKey('user-card-${user.username}'),
      margin: const EdgeInsets.only(bottom: 8),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    user.username + (isSelf ? '（我）' : ''),
                    style: theme.textTheme.titleSmall,
                  ),
                ),
                _RoleChip(role: user.role),
                if (user.banned) ...[
                  const SizedBox(width: 6),
                  Chip(
                    label: const Text('已封禁'),
                    backgroundColor: theme.colorScheme.errorContainer,
                    labelStyle: TextStyle(
                      color: theme.colorScheme.onErrorContainer,
                      fontSize: 11,
                    ),
                  ),
                ],
              ],
            ),
            const SizedBox(height: 6),
            Text(
              '片源：${user.enabledApis == null || user.enabledApis!.isEmpty ? '未单独授权（按组并集）' : user.enabledApis!.join('、')}　'
              '组：${user.tags == null || user.tags!.isEmpty ? '未分组' : user.tags!.join('、')}',
              style: theme.textTheme.bodySmall,
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                if (allowed.contains(AdminUserAction.ban) && !user.banned)
                  _ActionChip(
                    label: '封禁',
                    onTap: () => _run(
                      () => true,
                      () => _controller.banUser(user.username),
                    ),
                    impact: describeUserActionImpact(
                      AdminUserAction.ban,
                      target: user.username,
                    ),
                  ),
                if (allowed.contains(AdminUserAction.unban) && user.banned)
                  _ActionChip(
                    label: '解封',
                    onTap: () => _run(
                      () => true,
                      () => _controller.unbanUser(user.username),
                    ),
                  ),
                if (allowed.contains(AdminUserAction.setAdmin) &&
                    user.role == UserRole.user)
                  _ActionChip(
                    label: '设为管理员',
                    onTap: () => _run(
                      () => true,
                      () => _controller.setAdmin(user.username),
                    ),
                    impact: describeUserActionImpact(
                      AdminUserAction.setAdmin,
                      target: user.username,
                    ),
                  ),
                if (allowed.contains(AdminUserAction.cancelAdmin) &&
                    user.role == UserRole.admin)
                  _ActionChip(
                    label: '撤销管理员',
                    onTap: () => _run(
                      () => true,
                      () => _controller.cancelAdmin(user.username),
                    ),
                    impact: describeUserActionImpact(
                      AdminUserAction.cancelAdmin,
                      target: user.username,
                    ),
                  ),
                if (allowed.contains(AdminUserAction.changePassword))
                  _ActionChip(label: '重置密码', onTap: () => _resetPassword(user)),
                if (allowed.contains(AdminUserAction.updateUserApis))
                  _ActionChip(label: '片源范围', onTap: () => _editSources(user)),
                if (allowed.contains(AdminUserAction.updateUserGroups))
                  _ActionChip(label: '用户组', onTap: () => _editGroups(user)),
                if (allowed.contains(AdminUserAction.deleteUser))
                  _ActionChip(
                    label: '删除',
                    danger: true,
                    onTap: () async {
                      final ok = await _confirmImpact(
                        context,
                        title: '删除用户',
                        impact: describeUserActionImpact(
                          AdminUserAction.deleteUser,
                          target: user.username,
                        ),
                        confirmLabel: '删除',
                        confirmKey: 'user-delete-confirm',
                      );
                      if (!ok) return;
                      await _run(
                        () => true,
                        () => _controller.deleteUser(user.username),
                      );
                      if (mounted) _showMessage(context);
                    },
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _RoleChip extends StatelessWidget {
  const _RoleChip({required this.role});
  final UserRole role;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final (label, color) = switch (role) {
      UserRole.owner => ('站长', theme.colorScheme.primaryContainer),
      UserRole.admin => ('管理员', theme.colorScheme.tertiaryContainer),
      UserRole.user => ('用户', theme.colorScheme.surfaceContainerHighest),
    };
    return Chip(
      label: Text(label),
      backgroundColor: color,
      labelStyle: const TextStyle(fontSize: 11),
    );
  }
}

class _ActionChip extends StatelessWidget {
  const _ActionChip({
    required this.label,
    required this.onTap,
    this.impact,
    this.danger = false,
  });

  final String label;
  final VoidCallback onTap;

  /// 非空时先弹确认对话框展示影响。
  final String? impact;
  final bool danger;

  @override
  Widget build(BuildContext context) {
    return ActionChip(
      label: Text(label),
      labelStyle: TextStyle(
        fontSize: 12,
        color: danger ? Theme.of(context).colorScheme.error : null,
      ),
      onPressed: () async {
        if (impact == null) {
          onTap();
          return;
        }
        final ok = await _confirmImpact(
          context,
          title: label,
          impact: impact!,
          confirmLabel: label,
        );
        if (ok) onTap();
      },
    );
  }
}

class _AddUserDialog extends StatefulWidget {
  const _AddUserDialog({required this.groups});
  final List<AdminUserGroup>? groups;

  @override
  State<_AddUserDialog> createState() => _AddUserDialogState();
}

class _AddUserDialogState extends State<_AddUserDialog> {
  final _name = TextEditingController();
  final _password = TextEditingController();
  String? _group;

  @override
  void dispose() {
    _name.dispose();
    _password.dispose();
    super.dispose();
  }

  bool get _valid => _name.text.trim().isNotEmpty && _password.text.isNotEmpty;

  @override
  Widget build(BuildContext context) {
    final groups = widget.groups ?? const <AdminUserGroup>[];
    return AlertDialog(
      title: const Text('添加用户'),
      content: SizedBox(
        width: 320,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: _name,
              decoration: const InputDecoration(labelText: '用户名'),
              onChanged: (_) => setState(() {}),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _password,
              obscureText: true,
              decoration: const InputDecoration(
                labelText: '初始密码',
                helperText: '密码仅用于创建，不记录、不回显',
              ),
              onChanged: (_) => setState(() {}),
            ),
            if (groups.isNotEmpty) ...[
              const SizedBox(height: 8),
              DropdownButtonFormField<String>(
                initialValue: _group,
                decoration: const InputDecoration(labelText: '初始用户组（可选）'),
                items: groups
                    .map(
                      (group) => DropdownMenuItem(
                        value: group.name,
                        child: Text(group.name),
                      ),
                    )
                    .toList(),
                onChanged: (value) => setState(() => _group = value),
              ),
            ],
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
                        .pop((_name.text.trim(), _password.text, _group))
              : null,
          child: const Text('创建'),
        ),
      ],
    );
  }
}

class _ResetPasswordDialog extends StatefulWidget {
  const _ResetPasswordDialog();
  @override
  State<_ResetPasswordDialog> createState() => _ResetPasswordDialogState();
}

class _ResetPasswordDialogState extends State<_ResetPasswordDialog> {
  final _password = TextEditingController();

  @override
  void dispose() {
    _password.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('重置密码'),
      content: TextField(
        key: const ValueKey('reset-password-field'),
        controller: _password,
        obscureText: true,
        autofocus: true,
        decoration: const InputDecoration(
          labelText: '新密码',
          helperText: '重置后将注销该账号全部会话；密码不回显、不记录',
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          key: const ValueKey('reset-password-confirm'),
          onPressed: _password.text.isEmpty
              ? null
              : () => Navigator.of(context).pop(_password.text),
          child: const Text('确认重置'),
        ),
      ],
    );
  }
}

class _GroupPickerDialog extends StatefulWidget {
  const _GroupPickerDialog({required this.groups, required this.selected});
  final List<AdminUserGroup> groups;
  final Set<String> selected;

  @override
  State<_GroupPickerDialog> createState() => _GroupPickerDialogState();
}

class _GroupPickerDialogState extends State<_GroupPickerDialog> {
  late final Set<String> _selected = {...widget.selected};

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('选择用户组'),
      content: SizedBox(
        width: 320,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text('不勾选并确认 = 移出全部用户组。'),
            const SizedBox(height: 8),
            Flexible(
              child: SingleChildScrollView(
                child: Column(
                  children: widget.groups
                      .map(
                        (group) => CheckboxListTile(
                          dense: true,
                          title: Text(group.name),
                          value: _selected.contains(group.name),
                          onChanged: (checked) => setState(() {
                            checked == true
                                ? _selected.add(group.name)
                                : _selected.remove(group.name);
                          }),
                        ),
                      )
                      .toList(),
                ),
              ),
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
          onPressed: () => Navigator.of(context).pop(_selected.toList()),
          child: const Text('确认'),
        ),
      ],
    );
  }
}

/// 模块 05：用户组管理面板。
class AdminGroupsPanel extends StatefulWidget {
  const AdminGroupsPanel({super.key, required this.controller});

  final AdminUsersController controller;

  @override
  State<AdminGroupsPanel> createState() => _AdminGroupsPanelState();
}

class _AdminGroupsPanelState extends State<AdminGroupsPanel> {
  AdminUsersController get _controller => widget.controller;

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
    final context = this.context;
    final message = _controller.message;
    if (message == null) return;
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(SnackBar(content: Text(message)));
    _controller.clearMessage();
  }

  Future<void> _addOrEdit([AdminUserGroup? existing]) async {
    final result = await showDialog<(String, List<String>)>(
      context: context,
      builder: (context) => _GroupEditDialog(
        sources: _controller.snapshot?.sourceKeys ?? const <AdminSourceRef>[],
        existing: existing,
      ),
    );
    if (result == null) return;
    await _controller.saveGroup(
      existing == null ? AdminGroupAction.add : AdminGroupAction.edit,
      existing?.name ?? result.$1,
      result.$2,
    );
    if (mounted) _showMessage();
  }

  Future<void> _delete(AdminUserGroup group) async {
    final members = _controller.groupMemberCount(group.name);
    final ok = await _confirmImpact(
      context,
      title: '删除用户组',
      impact: describeGroupDeleteImpact(group.name, members),
      confirmLabel: '删除',
      confirmKey: 'group-delete-confirm',
    );
    if (!ok) return;
    await _controller.saveGroup(
      AdminGroupAction.delete,
      group.name,
      const <String>[],
    );
    if (mounted) _showMessage();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final groups = _controller.snapshot?.groups;
    if (groups == null) {
      return const Padding(
        padding: EdgeInsets.only(top: 8),
        child: Text('当前角色无用户组投影，不可管理用户组。'),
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
                '成员的片源访问权：个人明确授权优先，否则取所属组授权并集；'
                '组授权为空时成员无可用片源（不回退全部来源）。',
                style: theme.textTheme.bodySmall,
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Text(
                    '共 ${groups.length} 个用户组',
                    style: theme.textTheme.bodySmall,
                  ),
                  const Spacer(),
                  FilledButton.icon(
                    key: const ValueKey('groups-add'),
                    onPressed: _controller.canManageGroups
                        ? () => _addOrEdit()
                        : null,
                    icon: const Icon(Icons.group_add, size: 18),
                    label: const Text('添加用户组'),
                  ).target(context, 2),
                ],
              ),
              const SizedBox(height: 8),
              ...groups.map(
                (group) => Card(
                  key: ValueKey('group-card-${group.name}'),
                  margin: const EdgeInsets.only(bottom: 8),
                  child: ListTile(
                    title: Text(group.name),
                    subtitle: Text(
                      '授权片源：${group.enabledApis.isEmpty ? '无（成员无可用片源）' : group.enabledApis.join('、')}',
                    ),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        IconButton(
                          tooltip: '编辑',
                          onPressed: () => _addOrEdit(group),
                          icon: const Icon(Icons.edit_outlined, size: 20),
                        ),
                        IconButton(
                          tooltip: '删除',
                          onPressed: () => _delete(group),
                          icon: Icon(
                            Icons.delete_outline,
                            size: 20,
                            color: theme.colorScheme.error,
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

class _GroupEditDialog extends StatefulWidget {
  const _GroupEditDialog({required this.sources, required this.existing});
  final List<AdminSourceRef> sources;
  final AdminUserGroup? existing;

  @override
  State<_GroupEditDialog> createState() => _GroupEditDialogState();
}

class _GroupEditDialogState extends State<_GroupEditDialog> {
  late final TextEditingController _name = TextEditingController(
    text: widget.existing?.name ?? '',
  );
  late final Set<String> _selected = widget.existing == null
      ? <String>{}
      : {...widget.existing!.enabledApis};

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  bool get _editable => widget.existing == null && _name.text.trim().isNotEmpty;

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.existing == null ? '添加用户组' : '编辑用户组'),
      content: SizedBox(
        width: 380,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (widget.existing == null)
              TextField(
                controller: _name,
                decoration: const InputDecoration(labelText: '组名'),
                onChanged: (_) => setState(() {}),
              )
            else
              Text('组名：${widget.existing!.name}'),
            const SizedBox(height: 8),
            if (widget.sources.isEmpty)
              const Text('站点暂无视频源，组将不授权任何片源。')
            else
              Flexible(
                child: SingleChildScrollView(
                  child: Column(
                    children: widget.sources
                        .map(
                          (source) => CheckboxListTile(
                            dense: true,
                            title: Text(source.name),
                            subtitle: Text(source.key),
                            value: _selected.contains(source.key),
                            onChanged: (checked) => setState(() {
                              checked == true
                                  ? _selected.add(source.key)
                                  : _selected.remove(source.key);
                            }),
                          ),
                        )
                        .toList(),
                  ),
                ),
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
          onPressed: _editable || widget.existing != null
              ? () => Navigator.of(context).pop((
                  widget.existing?.name ?? _name.text.trim(),
                  _selected.toList(),
                ))
              : null,
          child: const Text('保存'),
        ),
      ],
    );
  }
}

/// 模块 09：管理员模块权限矩阵（仅站长）。
/// 注意区分：这里是管理后台菜单权限（模块权），与用户片源访问权无关。
class AdminPermissionsPanel extends StatefulWidget {
  const AdminPermissionsPanel({super.key, required this.controller});

  final AdminUsersController controller;

  @override
  State<AdminPermissionsPanel> createState() => _AdminPermissionsPanelState();
}

class _AdminPermissionsPanelState extends State<AdminPermissionsPanel> {
  AdminUsersController get _controller => widget.controller;
  late Set<String> _selected;

  @override
  void initState() {
    super.initState();
    _controller.addListener(_onChanged);
    _controller.parent.addListener(_onChanged);
    _selected = _currentPermissions();
  }

  @override
  void dispose() {
    _controller.removeListener(_onChanged);
    _controller.parent.removeListener(_onChanged);
    super.dispose();
  }

  void _onChanged() {
    if (mounted) {
      setState(() => _selected = _currentPermissions());
    }
  }

  Set<String> _currentPermissions() {
    final permissions = _controller.snapshot?.permissions ?? const <String>[];
    // 空列表 = 全部允许（兼容旧数据）：矩阵按全选呈现。
    return permissions.isEmpty
        ? kAdminPermissionKeys.map((key) => key.wireName).toSet()
        : permissions.toSet();
  }

  Future<void> _save() async {
    final permissions = _selected.toList(growable: false);
    final confirmedVersion = _controller.snapshot?.version;
    if (confirmedVersion == null) return;
    final ok = await _confirmImpact(
      context,
      title: '保存管理员权限',
      impact: permissions.isEmpty
          ? '将允许管理员访问全部非专属后台模块（空列表 = 全部允许）。'
          : '将允许管理员访问：${permissions.join('、')}；未选模块对其隐藏。',
      confirmLabel: '保存',
      confirmKey: 'permissions-save-confirm',
    );
    if (!ok || !mounted) return;
    await _controller.savePermissions(
      permissions,
      confirmedVersion: confirmedVersion,
    );
    if (!mounted) return;
    final message = _controller.message;
    if (message != null) {
      ScaffoldMessenger.of(context)
        ..clearSnackBars()
        ..showSnackBar(SnackBar(content: Text(message)));
      _controller.clearMessage();
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    if (!_controller.canManagePermissions) {
      return const Padding(
        padding: EdgeInsets.only(top: 8),
        child: Text('仅站长可配置管理员的后台模块权限。'),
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
                '此处配置管理员（admin）可访问的后台菜单（模块权限）；'
                '普通用户的片源访问权在「用户管理」中按账号/用户组授权，两者互不影响。',
                style: theme.textTheme.bodySmall,
              ),
              const SizedBox(height: 12),
              ...kAdminPermissionKeys.map(
                (key) => CheckboxListTile(
                  key: ValueKey('permission-${key.wireName}'),
                  title: Text(key.label),
                  subtitle: Text(key.wireName),
                  value: _selected.contains(key.wireName),
                  onChanged: (checked) => setState(() {
                    checked == true
                        ? _selected.add(key.wireName)
                        : _selected.remove(key.wireName);
                  }),
                ),
              ),
              const SizedBox(height: 12),
              FilledButton.icon(
                key: const ValueKey('permissions-save'),
                onPressed: _controller.phase == AdminUserPhase.working
                    ? null
                    : _save,
                icon: const Icon(Icons.save_outlined, size: 18),
                label: const Text('保存权限'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

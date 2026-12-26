import 'package:neweratv/features/admin/ui/admin_action.dart';
import 'package:flutter/material.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/widgets/dawn_layout.dart';
import '../../../core/theme/player_v2.dart';
import '../../../core/widgets/state_views.dart';
import '../data/admin_models.dart';
import '../domain/admin_controller.dart';
import '../domain/admin_content_controller.dart';
import '../domain/admin_maintenance_controller.dart';
import '../domain/admin_subscription_controller.dart';
import '../domain/admin_users_controller.dart';
import 'admin_content_panels.dart';
import 'admin_maintenance_panels.dart';
import 'admin_data_panels.dart';
import 'admin_user_panels.dart';

/// 后台外壳：12 项菜单按角色/权限过滤，操作入口进入真实表单。
/// 草稿未保存时离开需二次确认；撤权后旧面板自动关闭并失效相关缓存。
class AdminShellPage extends StatefulWidget {
  const AdminShellPage({
    super.key,
    required this.controller,
    this.serverVersion,
    this.scopeChanges,
  });

  final AdminController controller;
  final String? serverVersion;
  final Listenable? scopeChanges;

  @override
  State<AdminShellPage> createState() => _AdminShellPageState();
}

class _AdminShellPageState extends State<AdminShellPage> {
  AdminTabKey? _selected;
  bool _editing = false;
  int _action = 0;
  bool _danger = false;
  final _scroll = ScrollController();
  static const _actions = {
    AdminTabKey.site: ['站点名称', '站点公告', '允许注册', '启用直播'],
    AdminTabKey.subscription: ['服务器订阅地址', '自动更新', '预览差异'],
    AdminTabKey.file: ['编辑配置文件', '校验格式', '预览差异'],
    AdminTabKey.users: ['搜索账号', '用户列表', '添加用户'],
    AdminTabKey.groups: ['默认用户组', '成员与片源', '新建用户组'],
    AdminTabKey.sources: ['视频源列表', '验证来源', '新增视频源'],
    AdminTabKey.categories: ['默认分类', '自定义分类', '排序'],
    AdminTabKey.live: ['频道列表', '刷新直播列表', '新增直播源'],
    AdminTabKey.roles: ['站长', '管理员', '普通用户'],
    AdminTabKey.migration: ['导出加密备份', '验证备份', '导入并覆盖'],
    AdminTabKey.reset: ['查看影响范围', '确认备份', '重置站点'],
    AdminTabKey.version: ['客户端版本', '服务器版本', '检查更新'],
  };
  AdminSubscriptionController? _subscription;
  AdminConfigFileController? _file;
  AdminUsersController? _users;
  AdminContentController? _content;
  AdminMaintenanceController? _maintenance;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onChanged);
    widget.scopeChanges?.addListener(widget.controller.invalidateChangedAccess);
    if (widget.controller.snapshot == null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) widget.controller.load();
      });
    }
  }

  @override
  void dispose() {
    widget.scopeChanges?.removeListener(
      widget.controller.invalidateChangedAccess,
    );
    widget.controller.removeListener(_onChanged);
    _scroll.dispose();
    _subscription?.dispose();
    _file?.dispose();
    _users?.dispose();
    _content?.dispose();
    _maintenance?.dispose();
    // 页面持有控制器：随路由关闭释放。
    widget.controller.dispose();
    super.dispose();
  }

  /// 快照就绪后惰性创建订阅/文件/用户控制器（构造时读取父快照初值）。
  void _ensurePanels() {
    if (widget.controller.snapshot == null) return;
    _subscription ??= AdminSubscriptionController(
      api: widget.controller.api,
      parent: widget.controller,
      cookieResolver: () => widget.controller.currentCookie,
    );
    _file ??= AdminConfigFileController(
      api: widget.controller.api,
      parent: widget.controller,
      cookieResolver: () => widget.controller.currentCookie,
    );
    _users ??= AdminUsersController(
      parent: widget.controller,
      cookieResolver: () => widget.controller.currentCookie,
    );
    _content ??= AdminContentController(
      parent: widget.controller,
      cookieResolver: () => widget.controller.currentCookie,
    );
    _maintenance ??= AdminMaintenanceController(
      parent: widget.controller,
      currentVersionResolver: () => widget.serverVersion ?? '',
      cookieResolver: () => widget.controller.currentCookie,
    );
  }

  void _onChanged() {
    if (!mounted) return;
    final tabs = widget.controller.visibleTabs;
    if (!tabs.contains(_selected)) {
      // 撤权后菜单收缩：切到仍可见的第一项，旧面板随之关闭。
      _selected = null;
      _editing = false;
      _danger = false;
    }
    // 撤权/写操作成功后快照已刷新：各面板监听重建，
    // 旧编辑状态与缓存的列表随之失效。
    setState(() {});
  }

  Future<bool> _confirmLeave() async {
    final result = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('有未保存的修改'),
        content: const Text('离开将丢弃当前草稿，且不影响服务器配置。确定离开？'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('继续编辑'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('放弃并离开'),
          ),
        ],
      ),
    );
    if (result == true) widget.controller.discardDraft();
    return result == true;
  }

  Future<void> _back() async {
    if (_danger) {
      setState(() => _danger = false);
      return;
    }
    if (widget.controller.hasUnsavedWork && !await _confirmLeave()) return;
    if (!mounted) return;
    if (_selected == null) {
      Navigator.pop(context);
      return;
    }
    setState(() {
      if (_editing) {
        _editing = false;
      } else {
        _selected = null;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    return PopScope(
      canPop: _selected == null && !controller.hasUnsavedWork,
      onPopInvokedWithResult: (didPop, _) async {
        if (!didPop) await _back();
      },
      child: Scaffold(
        backgroundColor: PlayerPalette.of(context).background,
        body: SafeArea(
          child: _buildBody(context, controller, controller.visibleTabs),
        ),
      ),
    );
  }

  Widget _buildBody(
    BuildContext context,
    AdminController controller,
    List<AdminTabKey> tabs,
  ) {
    if (controller.error != null && controller.snapshot == null) {
      return AppErrorView(
        message: controller.error!,
        onRetry: controller.load,
        retryLabel: '重新加载',
      );
    }
    if (controller.snapshot == null) {
      return const AppLoadingView(label: '正在读取管理员配置…');
    }
    if (tabs.isEmpty) {
      return const AppEmptyView(
        title: '无权访问管理后台',
        message: '本地模式与普通用户不可进入管理后台。',
        icon: Icons.lock_outline_rounded,
      );
    }
    _ensurePanels();
    final tab = _selected;
    final p = PlayerPalette.of(context);
    final wide = widePage(context);
    if (tab != null && _editing) {
      return Scaffold(
        backgroundColor: p.background,
        appBar: AppBar(
          backgroundColor: p.background,
          foregroundColor: p.ink,
          title: Text(
            '${tab.label} · ${_actions[tab]![_action]}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          leading: BackButton(
            key: const ValueKey('admin-form-back'),
            onPressed: _back,
          ),
        ),
        body: Padding(
          padding: EdgeInsets.all(wide ? 18 : 10),
          child: AdminAction(
            index: _action,
            child: switch (tab) {
              AdminTabKey.site => AdminSitePanel(controller: controller),
              AdminTabKey.subscription => AdminSubscriptionPanel(
                controller: _subscription!,
              ),
              AdminTabKey.file => AdminConfigFilePanel(controller: _file!),
              AdminTabKey.users => AdminUsersPanel(controller: _users!),
              AdminTabKey.groups => AdminGroupsPanel(controller: _users!),
              AdminTabKey.roles => AdminPermissionsPanel(controller: _users!),
              AdminTabKey.sources => AdminSourcesPanel(controller: _content!),
              AdminTabKey.categories => AdminCategoriesPanel(
                controller: _content!,
              ),
              AdminTabKey.live => AdminLivesPanel(controller: _content!),
              AdminTabKey.migration => AdminMigrationPanel(
                controller: _maintenance!,
              ),
              AdminTabKey.reset => AdminResetPanel(controller: _maintenance!),
              AdminTabKey.version => AdminVersionPanel(
                readOnly: true,
                controller: _maintenance!,
              ),
            },
          ),
        ),
      );
    }
    Widget rows(List<Widget> items) => Column(
      children: [
        for (final (i, item) in items.indexed) ...[
          if (i > 0) Divider(height: 1, color: p.ink.withValues(alpha: .09)),
          item,
        ],
      ],
    );
    return Stack(
      children: [
        Positioned.fill(
          child: ExcludeFocus(
            excluding: tab != null,
            child: DawnPage(
              title: '站点管理',
              back: true,
              scroll: _scroll,
              children: [
                rows([
                  for (final item in tabs)
                    DawnRow(
                      item.label,
                      key: ValueKey('admin-tab-${item.wireName}'),
                      tap: () {
                        _scroll.jumpTo(0);
                        setState(() => _selected = item);
                      },
                    ),
                ]),
              ],
            ),
          ),
        ),
        if (tab != null) ...[
          ModalBarrier(
            color: Colors.black.withValues(alpha: .59),
            onDismiss: _back,
          ),
          Align(
            alignment: wide ? Alignment.centerRight : Alignment.bottomCenter,
            child: Container(
              width: wide ? 410 : double.infinity,
              height: wide ? double.infinity : null,
              constraints: BoxConstraints(
                maxHeight: MediaQuery.sizeOf(context).height * (wide ? 1 : .76),
              ),
              child: Material(
                color: p.background,
                borderRadius: BorderRadius.vertical(
                  top: Radius.circular(wide ? 0 : 23),
                ),
                child: SingleChildScrollView(
                  padding: wide
                      ? const EdgeInsets.fromLTRB(24, 28, 24, 20)
                      : const EdgeInsets.fromLTRB(19, 11, 19, 31),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (!wide) ...[
                        Center(
                          child: Container(
                            width: 39,
                            height: 4,
                            decoration: BoxDecoration(
                              color: p.muted.withValues(alpha: .32),
                              borderRadius: BorderRadius.circular(3),
                            ),
                          ),
                        ),
                        const SizedBox(height: 8),
                      ],
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              _danger ? '确认变更' : tab.label,
                              style: TextStyle(
                                color: p.ink,
                                fontSize: wide ? 22 : 19,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ),
                          IconButton(
                            alignment: Alignment.centerRight,
                            key: const ValueKey('admin-close'),
                            tooltip: '关闭',
                            onPressed: _back,
                            icon: Icon(Icons.close, color: p.muted, size: 19),
                          ),
                        ],
                      ),
                      const SizedBox(height: 9),
                      Text(
                        _danger
                            ? '此操作会覆盖当前站点数据，需先核实加密备份。'
                            : '服务器管理　/　仅站长或已获授权的管理员可用',
                        style: TextStyle(color: p.muted, fontSize: 13),
                      ),
                      SizedBox(height: wide ? 15 : 16),
                      if (_danger) ...[
                        TextButton(onPressed: _back, child: const Text('返回')),
                        TextButton(
                          onPressed: () => setState(() {
                            _danger = false;
                            _editing = true;
                          }),
                          child: const Text('查看操作表单'),
                        ),
                      ] else
                        rows([
                          for (final (i, name) in _actions[tab]!.indexed)
                            DawnRow(
                              name,
                              key: ValueKey('admin-action-$i'),
                              trailing: tab == AdminTabKey.version && i < 2
                                  ? Text(
                                      i == 0
                                          ? '1.0.0'
                                          : widget.serverVersion ?? '—',
                                      style: TextStyle(color: p.muted),
                                    )
                                  : null,
                              tap: () => setState(() {
                                _action = i;
                                if (i == 2 &&
                                    (tab == AdminTabKey.migration ||
                                        tab == AdminTabKey.reset)) {
                                  _danger = true;
                                } else {
                                  _editing = true;
                                }
                              }),
                            ),
                        ]),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ],
    );
  }
}

/// 模块 01：站点配置表单（站点、开关、代理、搜索与缓存）。
class AdminSitePanel extends StatefulWidget {
  const AdminSitePanel({super.key, required this.controller});

  final AdminController controller;

  @override
  State<AdminSitePanel> createState() => _AdminSitePanelState();
}

class _AdminSitePanelState extends State<AdminSitePanel> {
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

  static const Map<String, String> _typeLabels = <String, String>{
    'cmliussss-cdn-tencent': '腾讯云 CDN（推荐）',
    'cmliussss-cdn-ali': '阿里云 CDN',
    'direct': '直连（不走代理）',
    'cors-proxy-zwei': 'Zwei CORS 代理',
    'cors-anywhere': 'CORS Anywhere',
    'server': '服务器代理（本站中转）',
    'custom': '自定义',
  };

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    final theme = Theme.of(context);
    if (!controller.canEditSite) {
      return const AppEmptyView(
        title: '无权访问站点配置',
        message: '当前账号未被授予站点配置权限，或服务器未返回完整字段。',
        icon: Icons.lock_outline_rounded,
      );
    }
    final draft = controller.draft;
    if (draft == null) {
      return const AppLoadingView(label: '正在准备站点配置…');
    }
    final busy =
        controller.phase == AdminSitePhase.validating ||
        controller.phase == AdminSitePhase.saving ||
        controller.phase == AdminSitePhase.verifying;
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(4, 4, 4, 32),
      child: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1360),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('站点配置', style: theme.textTheme.titleLarge),
              const SizedBox(height: 24),
              _FormGrid(
                children: [
                  TextFormField(
                    key: const ValueKey('admin-site-name'),
                    initialValue: draft.siteName,
                    decoration: const InputDecoration(
                      labelText: '站点名称',
                      border: OutlineInputBorder(),
                    ),
                    onChanged: (value) => controller.updateDraft(
                      (site) => site.copyWith(siteName: value),
                    ),
                  ).target(context, 0),
                  TextFormField(
                    initialValue: draft.announcement,
                    minLines: 1,
                    maxLines: 3,
                    decoration: const InputDecoration(
                      labelText: '公告',
                      border: OutlineInputBorder(),
                    ),
                    onChanged: (value) => controller.updateDraft(
                      (site) => site.copyWith(announcement: value),
                    ),
                  ).target(context, 1),

                  TextFormField(
                    initialValue: '${draft.searchDownstreamMaxPage}',
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                      labelText: '搜索下游最大页数',
                      border: OutlineInputBorder(),
                    ),
                    onChanged: (value) => controller.updateDraft(
                      (site) => site.copyWith(
                        searchDownstreamMaxPage: int.tryParse(value) ?? 0,
                      ),
                    ),
                  ),
                  TextFormField(
                    initialValue: '${draft.siteInterfaceCacheTime}',
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                      labelText: '站点接口缓存时间（秒）',
                      border: OutlineInputBorder(),
                    ),
                    onChanged: (value) => controller.updateDraft(
                      (site) => site.copyWith(
                        siteInterfaceCacheTime: int.tryParse(value) ?? -1,
                      ),
                    ),
                  ),

                  _SwitchRow(
                    label: '开放注册',
                    value: draft.enableRegister,
                    onChanged: (value) => controller.updateDraft(
                      (site) => site.copyWith(enableRegister: value),
                    ),
                  ).target(context, 2),
                  _SwitchRow(
                    label: '流式搜索',
                    value: draft.fluidSearch,
                    onChanged: (value) => controller.updateDraft(
                      (site) => site.copyWith(fluidSearch: value),
                    ),
                  ),
                  _SwitchRow(
                    label: '网页直播',
                    value: draft.enableWebLive,
                    onChanged: (value) => controller.updateDraft(
                      (site) => site.copyWith(enableWebLive: value),
                    ),
                  ).target(context, 3),
                  _SwitchRow(
                    label: '关闭内容过滤',
                    value: draft.disableYellowFilter,
                    onChanged: (value) => controller.updateDraft(
                      (site) => site.copyWith(disableYellowFilter: value),
                    ),
                  ),

                  DropdownButtonFormField<String>(
                    isExpanded: true,
                    initialValue: draft.doubanProxyType,
                    decoration: const InputDecoration(
                      labelText: '豆瓣代理类型',
                      border: OutlineInputBorder(),
                    ),
                    items: [
                      for (final type in AdminSiteConfig.kDoubanProxyTypes)
                        DropdownMenuItem(
                          value: type,
                          child: Text(_typeLabels[type] ?? type),
                        ),
                    ],
                    onChanged: (value) => controller.updateDraft(
                      (site) => site.copyWith(
                        doubanProxyType: value ?? site.doubanProxyType,
                      ),
                    ),
                  ),
                  if (draft.doubanProxyType == 'custom') ...[
                    TextFormField(
                      initialValue: draft.doubanProxy,
                      decoration: const InputDecoration(
                        labelText: '豆瓣代理地址',
                        hintText: 'https://your-proxy.example.com/?url=',
                        border: OutlineInputBorder(),
                      ),
                      onChanged: (value) => controller.updateDraft(
                        (site) => site.copyWith(doubanProxy: value),
                      ),
                    ),
                  ],
                  DropdownButtonFormField<String>(
                    isExpanded: true,
                    initialValue: draft.doubanImageProxyType,
                    decoration: const InputDecoration(
                      labelText: '豆瓣图片代理类型',
                      border: OutlineInputBorder(),
                    ),
                    items: [
                      for (final type in AdminSiteConfig.kDoubanImageProxyTypes)
                        DropdownMenuItem(
                          value: type,
                          child: Text(_typeLabels[type] ?? type),
                        ),
                    ],
                    onChanged: (value) => controller.updateDraft(
                      (site) => site.copyWith(
                        doubanImageProxyType:
                            value ?? site.doubanImageProxyType,
                      ),
                    ),
                  ),
                  if (draft.doubanImageProxyType == 'custom') ...[
                    TextFormField(
                      initialValue: draft.doubanImageProxy,
                      decoration: const InputDecoration(
                        labelText: '豆瓣图片代理地址',
                        hintText: 'https://your-proxy.example.com/?url=',
                        border: OutlineInputBorder(),
                      ),
                      onChanged: (value) => controller.updateDraft(
                        (site) => site.copyWith(doubanImageProxy: value),
                      ),
                    ),
                  ],
                ],
              ),
              if (controller.conflictGroups.isNotEmpty)
                _ConflictPanel(controller: controller),
              if (controller.message != null) ...[
                const SizedBox(height: 12),
                Text(
                  controller.message!,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color:
                        controller.phase == AdminSitePhase.error ||
                            controller.phase == AdminSitePhase.conflict
                        ? theme.colorScheme.error
                        : AppColors.emberDeep,
                  ),
                ),
              ],
              const SizedBox(height: 16),
              Align(
                alignment: Alignment.centerLeft,
                child: FilledButton.icon(
                  key: const ValueKey('admin-site-save'),
                  onPressed: busy ? null : controller.save,
                  icon: const Icon(Icons.save_rounded),
                  label: Text(
                    controller.phase == AdminSitePhase.verifying
                        ? '正在核对…'
                        : '保存站点配置',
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

/// 冲突面板：每个冲突组提供「保留本地 / 保留服务器」取舍。
class _ConflictPanel extends StatelessWidget {
  const _ConflictPanel({required this.controller});

  final AdminController controller;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.all(14),
      margin: const EdgeInsets.only(top: 8),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: AppColors.danger.withValues(alpha: 0.6)),
        color: AppColors.danger.withValues(alpha: 0.06),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('检测到配置冲突', style: theme.textTheme.titleSmall),
          const SizedBox(height: 4),
          Text('服务器上的值与本地草稿不一致，请逐项选择要保留的值。', style: theme.textTheme.bodySmall),
          const SizedBox(height: 10),
          for (final group in controller.conflictGroups)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      group.length == 2
                          ? '${kAdminFieldLabels[group[0]] ?? group[0]} / '
                                '${kAdminFieldLabels[group[1]] ?? group[1]}'
                          : kAdminFieldLabels[group.first] ?? group.first,
                      style: theme.textTheme.bodyMedium,
                    ),
                  ),
                  SegmentedButton<bool>(
                    segments: const [
                      ButtonSegment(value: true, label: Text('保留本地')),
                      ButtonSegment(value: false, label: Text('保留服务器')),
                    ],
                    selected: {controller.choiceFor(group.first) ?? true},
                    onSelectionChanged: (selection) =>
                        controller.choose(group.first, selection.first),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

/// 线上字段名 → 中文标签。
const Map<String, String> kAdminFieldLabels = <String, String>{
  'SiteName': '站点名称',
  'Announcement': '公告',
  'EnableRegister': '开放注册',
  'FluidSearch': '流式搜索',
  'SearchDownstreamMaxPage': '搜索下游最大页数',
  'SiteInterfaceCacheTime': '站点接口缓存时间',
  'DoubanProxyType': '豆瓣代理类型',
  'DoubanProxy': '豆瓣代理地址',
  'DoubanImageProxyType': '豆瓣图片代理类型',
  'DoubanImageProxy': '豆瓣图片代理地址',
  'EnableWebLive': '网页直播',
  'DisableYellowFilter': '关闭内容过滤',
};

/// 同一 Wrap 内重排，缩放时保留输入焦点和未提交草稿。
class _FormGrid extends StatelessWidget {
  const _FormGrid({required this.children});
  final List<Widget> children;
  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final width = box.maxWidth >= 720
          ? (box.maxWidth - 24) / 2
          : box.maxWidth;
      return Wrap(
        spacing: 24,
        runSpacing: 20,
        children: [
          for (final child in children) SizedBox(width: width, child: child),
        ],
      );
    },
  );
}

class _SwitchRow extends StatelessWidget {
  const _SwitchRow({
    required this.label,
    required this.value,
    required this.onChanged,
  });

  final String label;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    return CheckboxListTile(
      controlAffinity: ListTileControlAffinity.leading,
      contentPadding: EdgeInsets.zero,
      title: Text(label),
      value: value,
      onChanged: (v) => onChanged(v ?? false),
    );
  }
}

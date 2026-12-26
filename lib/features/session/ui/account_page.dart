import '../../../core/navigation/tv_navigation.dart';

import 'package:neweratv/features/live/domain/live_controller.dart';
import 'package:neweratv/features/discovery/domain/discovery_controller.dart';
import 'package:flutter/material.dart';

import '../../../core/widgets/dawn_layout.dart';
import '../../../core/theme/player_v2.dart';
import '../../../core/app_name.dart';
import '../../discovery/ui/dawn_poster.dart';
import '../../search/ui/search_history_view.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/widgets/state_views.dart';
import '../../profile/domain/personal_controller.dart';
import '../../playback/playback_launcher.dart';
import '../../profile/data/personal_models.dart';
import '../../profile/ui/personal_data_page.dart';
import '../domain/session_controller.dart';
import '../models/public_config.dart';
import '../models/session_snapshot.dart';
import '../tv/tv_login_page.dart';

/// 服务器会话页。视觉上按“夜行放映室 · 检票口”处理：
/// 站点信息是票根，凭据输入只在读完成功的公开配置后出现。
class AccountPage extends StatefulWidget {
  const AccountPage({
    super.key,
    required this.controller,
    this.personalController,
    this.discovery,
    this.live,
    this.openAdmin,
    this.openSettings,
    this.openDevices,
    this.playbackLauncher,
    this.onSearch,
    this.onLive,
  });

  final SessionController controller;
  final VoidCallback? openSettings;
  final PlaybackLauncher? playbackLauncher;
  final ValueChanged<String>? onSearch;
  final ValueChanged<FavoriteEntry>? onLive;
  final PersonalController? personalController;
  final DiscoveryController? discovery;
  final LiveController? live;

  /// 打开管理后台（仅 owner/admin 且站点模式可用；null 则不显示入口）。
  final void Function(BuildContext context)? openAdmin;
  final ValueChanged<BuildContext>? openDevices;

  @override
  State<AccountPage> createState() => _AccountPageState();
}

class _AccountPageState extends State<AccountPage> {
  final TextEditingController _urlController = TextEditingController();
  final TextEditingController _usernameController = TextEditingController();
  final TextEditingController _passwordController = TextEditingController();
  final TextEditingController _oldPasswordController = TextEditingController();
  final TextEditingController _newPasswordController = TextEditingController();

  int _authTab = 0;
  bool _manage = false;
  bool _obscure = true;
  String? _lastMessage;

  @override
  void initState() {
    super.initState();
    _urlController.text = widget.controller.connectionTarget?.toString() ?? '';
    widget.controller.addListener(_onSessionChanged);
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onSessionChanged);
    _urlController.dispose();
    _usernameController.dispose();
    _passwordController.dispose();
    _oldPasswordController.dispose();
    _newPasswordController.dispose();
    super.dispose();
  }

  void _onSessionChanged() {
    if (!mounted) return;
    if (!widget.controller.canRegister) _authTab = 0;
    if (_urlController.text.isEmpty &&
        widget.controller.connectionTarget != null) {
      _urlController.text = widget.controller.connectionTarget.toString();
    }
    final message = widget.controller.message;
    if (message != null && message != _lastMessage) {
      // 密码错误时保留用户名，清空密码输入，避免反复提交旧值。
      if (message.contains('密码错误')) {
        _passwordController.clear();
        _oldPasswordController.clear();
        _newPasswordController.clear();
      }
    }
    _lastMessage = message;
    setState(() {});
  }

  Future<void> _scanLogin() async {
    FocusScope.of(context).unfocus();
    final session = widget.controller;
    final ok = await Navigator.of(context).push<bool>(
      PageRouteBuilder<bool>(
        pageBuilder: (_, _, _) => TvLoginPage(session: session),
        transitionsBuilder: (_, animation, _, child) =>
            FadeTransition(opacity: animation, child: child),
      ),
    );
    if (!mounted || widget.controller != session) return;
    _urlController.text =
        session.connectionTarget?.toString() ?? _urlController.text;
    if (ok == true) {
      _passwordController.clear();
      setState(() => _manage = false);
    }
  }

  Future<void> _connect() async {
    FocusScope.of(context).unfocus();
    await widget.controller.connect(_urlController.text);
  }

  Future<void> _submitAuth() async {
    if (widget.controller.isBusy) return;
    FocusScope.of(context).unfocus();
    final username = _usernameController.text.trim();
    final password = _passwordController.text;
    final ok = _authTab == 0
        ? await widget.controller.login(username, password)
        : await widget.controller.register(username, password);
    if (ok && mounted) _passwordController.clear();
  }

  Future<void> _submitPasswordChange() async {
    FocusScope.of(context).unfocus();
    final ok = await widget.controller.changePassword(
      _oldPasswordController.text,
      _newPasswordController.text,
    );
    if (ok && mounted) {
      _oldPasswordController.clear();
      _newPasswordController.clear();
    }
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    final p = PlayerPalette.of(context);
    final wide = widePage(context);
    final personal = widget.personalController;
    if (controller.isAuthenticated && personal != null && !_manage) {
      return ListenableBuilder(
        listenable: personal,
        builder: (_, _) => _profile(context, personal),
      );
    }
    final connected = controller.status == SessionStatus.needLogin;
    return Material(
      color: p.background,
      child: SingleChildScrollView(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 650),
            child: Padding(
              padding: EdgeInsets.fromLTRB(
                wide ? 28 : 18,
                controller.isAuthenticated ? 12 : 60,
                wide ? 28 : 18,
                28,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (controller.isAuthenticated && personal != null)
                    IconButton(
                      tooltip: '返回我的',
                      onPressed: () => setState(() => _manage = false),
                      icon: const Icon(Icons.chevron_left),
                    ),
                  if (!controller.isAuthenticated) ...[
                    Image.asset(
                      'assets/brand/dawn-mark.png',
                      width: 70,
                      height: 70,
                    ),
                    Text(
                      AppName.resolve(controller.config?.siteName),
                      style: TextStyle(
                        color: p.ink,
                        fontSize: wide ? 40 : 30,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 12),
                    Text(
                      '登录后获取本站的影片、频道和个人资料。',
                      style: TextStyle(color: p.muted),
                    ),
                  ],
                  if (TvNavigation.enabled(context)) ...[
                    const SizedBox(height: 16),
                    FilledButton.icon(
                      autofocus: true,
                      onPressed: controller.isBusy ? null : _scanLogin,
                      icon: const Icon(Icons.qr_code_rounded),
                      label: const Text('手机扫码登录'),
                    ),
                  ],
                  const DawnSection('连接站点'),
                  TextField(
                    key: const ValueKey('account-server-url-field'),

                    controller: _urlController,
                    keyboardType: TextInputType.url,
                    autocorrect: false,
                    enableSuggestions: false,
                    onSubmitted: (_) => _connect(),
                    decoration: InputDecoration(
                      hintText: 'https:// 站点地址',
                      prefixIcon: const Icon(Icons.link),
                      suffixIcon: connected
                          ? IconButton(
                              tooltip: '连接站点',
                              key: const ValueKey('account-connect-button'),
                              onPressed: controller.isBusy ? null : _connect,
                              icon: const Icon(Icons.refresh),
                            )
                          : null,
                      filled: true,
                      fillColor: p.surface,
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                        borderSide: BorderSide.none,
                      ),
                      border: OutlineInputBorder(
                        borderSide: BorderSide.none,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      isDense: true,
                    ),
                  ),
                  const SizedBox(height: 12),
                  if (connected)
                    Text(
                      '✓　站点已连接 · ${controller.base?.host ?? ''}',
                      style: const TextStyle(color: Color(0xff38b993)),
                    )
                  else
                    FilledButton(
                      key: const ValueKey('account-connect-button'),
                      style: dawnAction(),
                      onPressed: controller.isBusy ? null : _connect,
                      child: const Text('连接站点'),
                    ),
                  if (controller.status != SessionStatus.idle)
                    _buildState(context, controller),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _logout() async {
    final c = widget.controller;
    final account = c.snapshot;
    if (await confirmAction(
          context,
          '退出当前账号？',
          '退出将停止播放并关闭本站内容，保留服务器上的个人资料。',
          '确认退出',
        ) &&
        mounted &&
        identical(account, c.snapshot) &&
        !c.isBusy) {
      await c.logout();
    }
  }

  Widget _profile(BuildContext context, PersonalController personal) {
    final c = widget.controller;
    final snapshot = c.snapshot;
    final p = PlayerPalette.of(context);
    final records = personal.snapshot?.records.values.toList() ?? [];
    records.sort((a, b) => b.saveTime.compareTo(a.saveTime));
    PersonalDataPage page(PersonalSection section) => PersonalDataPage(
      section: section,
      discovery: widget.discovery,
      live: widget.live,
      controller: personal,
      playbackLauncher: widget.playbackLauncher,
      onSearch: (q) {
        Navigator.pop(context);
        widget.onSearch?.call(q);
      },
      onLive: (item) {
        Navigator.pop(context);
        widget.onLive?.call(item);
      },
    );
    void open(PersonalSection s) => Navigator.push(
      context,
      MaterialPageRoute<void>(builder: (_) => page(s)),
    );
    return DawnPage(
      title: '我的',
      action: IconButton(
        tooltip: '设置',
        onPressed: widget.openSettings,
        icon: Icon(Icons.settings_outlined, color: p.ink),
      ),
      children: [
        const SizedBox(height: 12),
        Row(
          children: [
            Image.asset('assets/brand/dawn-mark.png', width: 58),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    snapshot?.username ?? '已登录',
                    style: TextStyle(
                      color: p.ink,
                      fontWeight: FontWeight.bold,
                      fontSize: 20,
                    ),
                  ),
                  Text(
                    personal.spaceKey == 'local'
                        ? '本地空间 · 仅保存在本机'
                        : '${snapshot?.siteName ?? AppName.of(context)}　·　已登录',
                    style: TextStyle(color: p.muted),
                  ),
                ],
              ),
            ),
          ],
        ),
        DawnSection(
          '观看记录',
          action: TextButton(
            key: const ValueKey('open-personal-data-button'),
            onPressed: () => open(PersonalSection.history),
            style: TextButton.styleFrom(foregroundColor: p.muted),
            child: const Text('全部 ›'),
          ),
        ),
        if (records.isEmpty)
          const Text('暂无观看记录')
        else
          DawnGrid([
            for (final r in records.take(2))
              DawnPoster(
                title: r.title,
                url: r.cover,
                caption: '第 ${r.index} 集 · 已看 ${r.playTime ~/ 60} 分钟',
                progress: r.totalTime > 0 ? r.playTime / r.totalTime : null,
                tap: () => page(PersonalSection.history).play(
                  context,
                  r.key,
                  r.title,
                  r.cover,
                  r.sourceName,
                  r.year,
                  r.searchTitle,
                  r.index,
                ),
              ),
          ]),
        const SizedBox(height: 12),
        DawnBox([
          DawnRow(
            '我的收藏',
            subtitle: '影片与频道',
            tap: () => open(PersonalSection.saved),
          ),
          DawnRow(
            '搜索历史',
            tap: () => Navigator.push(
              context,
              MaterialPageRoute<void>(
                builder: (ctx) => Scaffold(
                  backgroundColor: p.background,
                  body: SearchHistoryView(
                    standalone: true,
                    openSearch: () {
                      Navigator.pop(ctx);
                      widget.onSearch?.call('');
                    },
                    controller: personal,
                    onSearch: (q) {
                      Navigator.pop(ctx);
                      widget.onSearch?.call(q);
                    },
                  ),
                ),
              ),
            ),
          ),
          if (widget.openDevices != null)
            DawnRow(
              '设备管理',
              key: const ValueKey('account-devices'),
              tap: () => widget.openDevices!(context),
            ),
          DawnRow(
            '账号与站点',
            subtitle: snapshot?.serverVersion,
            tap: () => setState(() => _manage = true),
          ),
          if (widget.openAdmin != null &&
              snapshot?.capabilities.canAccessAdmin == true)
            DawnRow(
              '站点管理',
              key: const ValueKey('open-admin-button'),
              tap: () => widget.openAdmin!(context),
            ),
        ]),
        const SizedBox(height: 12),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton(
            key: const ValueKey('account-logout-button'),
            style: TextButton.styleFrom(
              backgroundColor: p.surface,
              foregroundColor: p.ink,
              minimumSize: const Size(90, 44),
            ),
            onPressed: c.isBusy ? null : _logout,
            child: const Text('退出登录'),
          ),
        ),
      ],
    );
  }

  Widget _buildState(BuildContext context, SessionController controller) {
    switch (controller.status) {
      case SessionStatus.idle:
        return AppEmptyView(
          title: '尚未连接站点',
          message: '先填写服务器地址并连接，应用才会读取公开配置；在此之前不会发送任何凭据。',
          icon: Icons.tv_off_rounded,
        );
      case SessionStatus.connecting:
        return const AppLoadingView(label: '正在读取站点公开配置…');
      case SessionStatus.securityWarning:
        return _WarningPanel(
          message: controller.message ?? '站点存在安全警告',
          onRetry: _connect,
        );
      case SessionStatus.blocked:
        return _BlockedPanel(
          message: controller.message ?? '连接被阻止',
          onRetry: _connect,
        );
      case SessionStatus.error:
        return AppErrorView(
          message: controller.message ?? '站点连接失败',
          onRetry: _connect,
          retryLabel: '重新连接',
        );
      case SessionStatus.needLogin:
        return _buildAuthPanel(context, controller);
      case SessionStatus.authenticated:
        return _buildIdentityPanel(context, controller);
    }
  }

  Widget _buildAuthPanel(BuildContext context, SessionController controller) {
    final theme = Theme.of(context);
    final p = PlayerPalette.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        DawnSection(_authTab == 1 ? '创建账号' : '账号登录'),
        TextField(
          controller: _usernameController,
          autocorrect: false,
          keyboardType: _authTab == 1
              ? TextInputType.emailAddress
              : TextInputType.text,
          decoration: InputDecoration(
            labelText: _authTab == 1 ? '手机号或 QQ 邮箱' : '账号',
            prefixIcon: const Icon(Icons.person_outline_rounded),
            filled: true,
            fillColor: p.surface,
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: BorderSide.none,
            ),
            isDense: true,
            border: OutlineInputBorder(
              borderSide: BorderSide.none,
              borderRadius: BorderRadius.circular(12),
            ),
            helperText: _authTab == 1 ? '仅支持手机号或 QQ 邮箱注册' : null,
          ),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _passwordController,
          obscureText: _obscure,
          decoration: InputDecoration(
            labelText: '密码',
            prefixIcon: const Icon(Icons.lock_outline_rounded),
            filled: true,
            fillColor: p.surface,
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: BorderSide.none,
            ),
            isDense: true,
            border: OutlineInputBorder(
              borderSide: BorderSide.none,
              borderRadius: BorderRadius.circular(12),
            ),
            suffixIcon: IconButton(
              tooltip: _obscure ? '显示密码' : '隐藏密码',
              onPressed: () => setState(() => _obscure = !_obscure),
              icon: Icon(
                _obscure
                    ? Icons.visibility_rounded
                    : Icons.visibility_off_rounded,
              ),
            ),
          ),
          onSubmitted: (_) => _submitAuth(),
        ),
        if (controller.message != null) ...[
          const SizedBox(height: 12),
          Text(
            _authTab == 0 ? '登录失败：${controller.message!}' : controller.message!,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.error,
            ),
          ),
        ],
        const SizedBox(height: 16),
        Row(
          children: [
            Expanded(
              child: FilledButton(
                key: ValueKey(
                  _authTab == 1
                      ? 'account-register-button'
                      : 'account-login-button',
                ),
                style: dawnAction(),
                onPressed: controller.isBusy ? null : _submitAuth,
                child: Text(_authTab == 1 ? '注册并登录' : '登录'),
              ),
            ),
            if (controller.canRegister) ...[
              const SizedBox(width: 10),
              TextButton(
                style: TextButton.styleFrom(
                  backgroundColor: p.surface,
                  foregroundColor: p.ink,
                  minimumSize: const Size(64, 44),
                ),
                onPressed: () => setState(() => _authTab = 1 - _authTab),
                child: Text(_authTab == 1 ? '返回登录' : '注册'),
              ),
            ],
          ],
        ),
        if (!controller.canRegister) const Text('已有账号可直接登录，本站暂不开放注册'),
        if (controller.config case final config?)
          ExpansionTile(
            title: const Text('站点信息'),
            children: [_ConfigStamp(config: config)],
          ),
      ],
    );
  }

  Widget _buildIdentityPanel(
    BuildContext context,
    SessionController controller,
  ) {
    final theme = Theme.of(context);
    final snapshot = controller.snapshot;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _TicketSection(
          label: '03 / 身份',
          title: snapshot?.username ?? '已连接',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _InfoRow(label: '站点', value: snapshot?.siteName ?? '—'),
              _InfoRow(
                label: '角色',
                value: snapshot?.capabilities.role.label ?? '—',
              ),
              _InfoRow(label: '版本', value: snapshot?.serverVersion ?? '—'),
              const SizedBox(height: 12),
              if (widget.openAdmin != null &&
                  (snapshot?.capabilities.canAccessAdmin ?? false))
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: FilledButton.tonalIcon(
                    key: const ValueKey<String>('open-admin-button'),
                    onPressed: () => widget.openAdmin?.call(context),
                    icon: const Icon(Icons.admin_panel_settings_rounded),
                    label: const Text('管理后台'),
                  ),
                ),
              if (widget.openDevices != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: FilledButton.tonalIcon(
                    key: const ValueKey('account-devices'),
                    onPressed: () => widget.openDevices?.call(context),
                    icon: const Icon(Icons.devices_outlined),
                    label: const Text('登录设备'),
                  ),
                ),
              if (widget.personalController != null)
                FilledButton.tonalIcon(
                  key: const ValueKey<String>('open-personal-data-button'),
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => PersonalDataPage(
                        controller: widget.personalController!,
                        playbackLauncher: widget.playbackLauncher,
                        onSearch: (query) {
                          Navigator.pop(context);
                          widget.onSearch?.call(query);
                        },
                        onLive: (item) {
                          Navigator.pop(context);
                          widget.onLive?.call(item);
                        },
                      ),
                    ),
                  ),
                  icon: const Icon(Icons.auto_stories_rounded),
                  label: const Text('我的资料库'),
                ),
              const SizedBox(height: 12),
              Semantics(
                button: true,
                label: '退出登录按钮',
                child: OutlinedButton.icon(
                  key: const ValueKey<String>('account-logout-button'),
                  onPressed: controller.isBusy ? null : _logout,
                  icon: const Icon(Icons.logout_rounded),
                  label: const Text('退出登录'),
                ),
              ),
            ],
          ),
        ),
        if (controller.canChangePassword) ...[
          const SizedBox(height: 16),
          _TicketSection(
            label: '04 / 换票',
            title: '修改密码',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextField(
                  controller: _oldPasswordController,
                  obscureText: true,
                  decoration: const InputDecoration(
                    labelText: '旧密码',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _newPasswordController,
                  obscureText: true,
                  decoration: const InputDecoration(
                    labelText: '新密码（至少 6 位）',
                    border: OutlineInputBorder(),
                  ),
                  onSubmitted: (_) => _submitPasswordChange(),
                ),
                if (controller.message != null) ...[
                  const SizedBox(height: 12),
                  Text(
                    controller.message!,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: theme.colorScheme.error,
                    ),
                  ),
                ],
                const SizedBox(height: 16),
                Semantics(
                  button: true,
                  label: '修改密码按钮',
                  child: FilledButton.icon(
                    key: const ValueKey<String>(
                      'account-change-password-button',
                    ),
                    onPressed: controller.isBusy ? null : _submitPasswordChange,
                    icon: const Icon(Icons.key_rounded),
                    label: const Text('修改密码'),
                  ),
                ),
              ],
            ),
          ),
        ] else
          Padding(
            padding: const EdgeInsets.only(top: 16),
            child: Text(
              '站长凭据由环境维护，客户端不提供改密入口。',
              style: theme.textTheme.bodyMedium,
            ),
          ),
      ],
    );
  }
}

class _ConfigStamp extends StatelessWidget {
  const _ConfigStamp({required this.config});

  final ServerConfig config;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest.withValues(
          alpha: 0.35,
        ),
        borderRadius: BorderRadius.circular(10),
        border: Border(left: BorderSide(color: AppColors.ember, width: 3)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            config.publicConfig.announcement.isEmpty
                ? '站点暂无公告'
                : config.publicConfig.announcement,
            style: theme.textTheme.bodyMedium,
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              _Stamp(label: '注册', enabled: config.publicConfig.enableRegister),
              _Stamp(label: '直播', enabled: config.publicConfig.enableWebLive),
              _Stamp(label: '流式搜索', enabled: config.publicConfig.fluidSearch),
              _Stamp(
                label: '内容过滤',
                enabled: !config.publicConfig.disableYellowFilter,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _Stamp extends StatelessWidget {
  const _Stamp({required this.label, required this.enabled});

  final String label;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(6),
        color: enabled
            ? AppColors.ember.withValues(alpha: 0.16)
            : theme.colorScheme.outlineVariant.withValues(alpha: 0.25),
      ),
      child: Text(
        '$label ${enabled ? '开' : '关'}',
        style: theme.textTheme.labelSmall,
      ),
    );
  }
}

class _InfoRow extends StatelessWidget {
  const _InfoRow({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        children: [
          SizedBox(
            width: 64,
            child: Text(label, style: theme.textTheme.bodyMedium),
          ),
          Expanded(child: Text(value, style: theme.textTheme.bodyLarge)),
        ],
      ),
    );
  }
}

class _TicketSection extends StatelessWidget {
  const _TicketSection({
    required this.label,
    required this.title,
    required this.child,
  });

  final String label;
  final String title;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: theme.colorScheme.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: theme.colorScheme.outlineVariant),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.08),
            blurRadius: 18,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Text(
                label,
                style: theme.textTheme.labelSmall?.copyWith(
                  color: AppColors.emberDeep,
                  letterSpacing: 1.4,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(child: Divider(color: theme.colorScheme.outlineVariant)),
            ],
          ),
          const SizedBox(height: 12),
          Text(title, style: theme.textTheme.headlineMedium),
          const SizedBox(height: 16),
          child,
        ],
      ),
    );
  }
}

class _WarningPanel extends StatelessWidget {
  const _WarningPanel({required this.message, required this.onRetry});

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Semantics(
      container: true,
      child: Container(
        key: const ValueKey<String>('account-security-warning'),
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(
          color: AppColors.danger.withValues(alpha: 0.08),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: AppColors.danger),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                const Icon(
                  Icons.shield_outlined,
                  color: AppColors.danger,
                  size: 28,
                ),
                const SizedBox(width: 12),
                Text('安全配置警告', style: theme.textTheme.titleLarge),
              ],
            ),
            const SizedBox(height: 12),
            Text(message, style: theme.textTheme.bodyLarge),
            const SizedBox(height: 16),
            OutlinedButton.icon(
              onPressed: onRetry,
              icon: const Icon(Icons.refresh_rounded),
              label: const Text('重新连接'),
            ),
          ],
        ),
      ),
    );
  }
}

class _BlockedPanel extends StatelessWidget {
  const _BlockedPanel({required this.message, required this.onRetry});

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) => Container(
    key: const ValueKey<String>('account-blocked'),
    padding: const EdgeInsets.all(20),
    decoration: BoxDecoration(
      borderRadius: BorderRadius.circular(14),
      border: Border.all(color: AppColors.emberDeep),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Icon(Icons.lock_rounded, color: AppColors.emberDeep, size: 28),
        const SizedBox(height: 12),
        Text(message),
        const SizedBox(height: 16),
        OutlinedButton.icon(
          onPressed: onRetry,
          icon: const Icon(Icons.refresh_rounded),
          label: const Text('重新连接'),
        ),
      ],
    ),
  );
}

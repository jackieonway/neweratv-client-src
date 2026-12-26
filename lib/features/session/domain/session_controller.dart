import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../../core/network/api_failure.dart';
import '../../../core/network/api_transport.dart';
import '../../../core/network/session_cookies.dart';
import '../../../core/network/site_url.dart';
import '../data/auth_api.dart';
import '../data/session_store.dart';
import '../models/public_config.dart';
import '../models/session_snapshot.dart';
import 'register_username.dart';

/// 会话状态机。业务页只能根据这些明确状态渲染，不出现“假登录”。
enum SessionStatus {
  idle,
  connecting,
  needLogin,
  authenticated,
  securityWarning,
  blocked,
  error,
}

/// 站点连接与账号会话的唯一状态源。
///
/// 每次 `connect` 递增代号并取消旧请求；迟到响应在写状态前被丢弃，
/// 因此切站后旧站点的配置、Cookie 或错误都不会污染新站点。
class SessionController extends ChangeNotifier {
  SessionController({required this.authApi, SessionStore? store})
    : _store = store ?? InMemorySessionStore();

  final AuthApi authApi;
  final SessionStore _store;

  SessionStatus _status = SessionStatus.idle;
  ServerConfig? _config;
  SessionSnapshot? _snapshot;
  Uri? _base;
  Uri? _connectionTarget;
  String? _message;
  bool _busy = false;
  int _generation = 0;
  int _privateViewGeneration = 0;
  CancelToken? _activeToken;
  Future<void>? _localLogout;

  SessionStatus get status => _status;
  ServerConfig? get config => _config;
  SessionSnapshot? get snapshot => _snapshot;
  Uri? get base => _base;
  Uri? get connectionTarget => _connectionTarget;
  String? get message => _message;
  bool get isBusy => _busy;
  bool get isAuthenticated => _status == SessionStatus.authenticated;

  /// 401 后递增。后续阶段的私有缓存订阅此值即可清理旧视图。
  int get privateViewGeneration => _privateViewGeneration;

  String? get activeSiteName => switch (_status) {
    SessionStatus.authenticated || SessionStatus.needLogin => _config?.siteName,
    _ => null,
  };

  bool get canRegister => _config?.publicConfig.enableRegister ?? false;

  bool get canChangePassword =>
      _snapshot?.capabilities.canChangePassword ?? false;

  bool _current(int generation) => generation == _generation;

  void _cancelActive() {
    _activeToken?.cancel();
    _activeToken = null;
  }

  /// 冷启动只连接明确保存的上次站点。
  Future<void> restoreLastSite() async {
    if (_status != SessionStatus.idle) return;
    final generation = _generation;
    try {
      final saved = await _store.loadLastSite();
      if (!_current(generation) || _status != SessionStatus.idle) return;
      if (saved != null && saved.isNotEmpty) await connect(saved);
    } on ApiException catch (error) {
      if (!_current(generation)) return;
      _status = SessionStatus.error;
      _message = error.message;
      notifyListeners();
    }
  }

  /// 连接站点：公开配置 → 安全警告探测 → 恢复本地会话或进入登录。
  /// 任何凭据请求都发生在配置读取之后。
  Future<bool> connect(String input, {bool restoreSession = true}) async {
    final generation = ++_generation;
    _cancelActive();
    Uri base;
    try {
      base = SiteUrl.normalize(input);
    } on FormatException catch (error) {
      _busy = false;
      _status = SessionStatus.error;
      _message = error.message;
      notifyListeners();
      return false;
    }

    _connectionTarget = base;
    final token = CancelToken();
    _activeToken = token;
    _status = SessionStatus.connecting;
    _message = null;
    _snapshot = null;
    _config = null;
    _base = null;
    _busy = true;
    notifyListeners();

    try {
      final config = await authApi.fetchServerConfig(base, cancel: token);
      if (!_current(generation)) return false;

      final warning = await authApi.probeSecurityWarning(base, cancel: token);
      if (!_current(generation)) return false;

      if (warning) {
        _config = config;
        _base = base;
        _status = SessionStatus.securityWarning;
        _message = '站点未配置访问控制（NEWERATV_PASSWORD），已停止进入业务页面。';
        return false;
      }

      await _store.saveLastSite(base.toString());
      if (!_current(generation)) return false;
      await _localLogout;
      if (!_current(generation)) return false;
      // 扫码登录需验证手机所填账号，不能自动进入上次保存的账号。
      var restored = restoreSession
          ? await _store.load(SiteUrl.siteId(base))
          : null;
      if (!_current(generation)) return false;
      if (restored != null && !restored.hasCookie) {
        await _store.remove(restored.siteId);
        if (!_current(generation)) return false;
        restored = null;
      }
      // 本地快照不是登录证明。必须先验证站点身份，成功后才能绑定订阅和私有数据。
      if (restored != null && restored.loggedIn) {
        final valid = await authApi.validateSession(
          base,
          restored.cookie!,
          cancel: token,
        );
        if (!_current(generation)) return false;
        if (valid == null) {
          await _store.remove(restored.siteId);
          restored = null;
        } else if (valid != restored.cookie ||
            config.version != restored.serverVersion) {
          restored = restored.copyWith(
            cookie: valid,
            serverVersion: config.version,
            siteName: config.siteName,
          );
          await _store.save(restored);
        }
      }
      if (!_current(generation)) return false;

      _config = config;
      _base = base;
      if (restored != null && restored.loggedIn) {
        _snapshot = restored;
        _status = SessionStatus.authenticated;
      } else {
        _snapshot = null;
        _status = SessionStatus.needLogin;
      }
      _message = null;
      return true;
    } on ApiException catch (error) {
      if (!_current(generation)) return false;
      _status = error.isTls ? SessionStatus.blocked : SessionStatus.error;
      _message = error.message;
      return false;
    } finally {
      if (_current(generation)) {
        _busy = false;
        _activeToken = null;
        notifyListeners();
      }
    }
  }

  /// 切站入口。切换前发出的请求即使延迟返回也不会写回状态。
  Future<bool> switchSite(String input) => connect(input);

  Future<bool> login(
    String username,
    String password, {
    CancelToken? cancel,
  }) async {
    final base = _base;
    if (_status == SessionStatus.securityWarning ||
        _status == SessionStatus.blocked) {
      _message = '站点不可用，未发送凭据';
      notifyListeners();
      return false;
    }
    if (base == null || _config == null) {
      _message = '请先连接站点';
      notifyListeners();
      return false;
    }

    final generation = _generation;
    final token = cancel ?? CancelToken();
    _activeToken = token;
    _busy = true;
    _message = null;
    notifyListeners();

    try {
      await _localLogout;
      if (!_current(generation) || token.isCancelled) return false;
      final result = await authApi.login(
        base,
        username,
        password,
        cancel: token,
      );
      if (!_current(generation) || token.isCancelled) return false;

      final role = await authApi.probeRole(base, result.cookie, cancel: token);
      if (!_current(generation) || token.isCancelled) return false;

      final snapshot = SessionSnapshot(
        siteId: SiteUrl.siteId(base),
        baseUrl: base.toString(),
        siteName: _config!.siteName,
        username: result.username,
        cookie: result.cookie,
        loggedIn: true,
        capabilities: UserCapabilities.of(
          role,
          canAccessAdmin: role != UserRole.user,
        ),
        serverVersion: _config!.version,
        updatedAtMs: DateTime.now().millisecondsSinceEpoch,
      );
      await _store.save(snapshot);
      if (!_current(generation)) return false;

      _snapshot = snapshot;
      _status = SessionStatus.authenticated;
      _message = null;
      return true;
    } on ApiException catch (error) {
      if (!_current(generation) || token.isCancelled) return false;
      if (error.isUnauthorized) {
        await _clearPrivateViews(silent: true);
        _message = error.message;
      } else if (error.isForbidden) {
        // 登录拒绝时还没有会话可刷新，必须向用户说明失败原因。
        _message = error.message;
      } else if (error.isTls) {
        _status = SessionStatus.blocked;
        _message = error.message;
      } else {
        _message = error.message;
      }
      return false;
    } finally {
      if (_current(generation)) {
        _busy = false;
        _activeToken = null;
        notifyListeners();
      }
    }
  }

  Future<bool> register(String username, String password) async {
    final base = _base;
    if (_status == SessionStatus.securityWarning ||
        _status == SessionStatus.blocked) {
      _message = '站点不可用，未发送凭据';
      notifyListeners();
      return false;
    }
    if (base == null || _config == null) {
      _message = '请先连接站点';
      notifyListeners();
      return false;
    }
    // 关闭注册与非法用户名在发请求之前拦截，不把限制交给远端“顺便拒绝”。
    if (!canRegister) {
      _message = '当前站点未开放注册';
      notifyListeners();
      return false;
    }
    if (!RegisterUsername.isValid(username)) {
      _message = RegisterUsername.hint;
      notifyListeners();
      return false;
    }
    if (password.trim().length < 6) {
      _message = '密码长度至少为 6 位';
      notifyListeners();
      return false;
    }

    final generation = _generation;
    final token = CancelToken();
    _activeToken = token;
    _busy = true;
    _message = null;
    notifyListeners();

    try {
      await _localLogout;
      if (!_current(generation)) return false;
      final result = await authApi.register(
        base,
        username,
        password,
        cancel: token,
      );
      if (!_current(generation)) return false;

      // 服务端自助注册固定为普通用户，不额外探测管理员权限。
      final snapshot = SessionSnapshot(
        siteId: SiteUrl.siteId(base),
        baseUrl: base.toString(),
        siteName: _config!.siteName,
        username: result.username,
        cookie: result.cookie,
        loggedIn: true,
        capabilities: UserCapabilities.of(UserRole.user),
        serverVersion: _config!.version,
        updatedAtMs: DateTime.now().millisecondsSinceEpoch,
      );
      await _store.save(snapshot);
      if (!_current(generation)) return false;

      _snapshot = snapshot;
      _status = SessionStatus.authenticated;
      _message = null;
      return true;
    } on ApiException catch (error) {
      if (!_current(generation)) return false;
      if (error.isForbidden) {
        _message = '当前站点未开放注册';
        await refreshCapabilities();
      } else if (error.isUnauthorized) {
        await _clearPrivateViews(silent: true);
        _message = error.message;
      } else if (error.isTls) {
        _status = SessionStatus.blocked;
        _message = error.message;
      } else {
        _message = error.message;
      }
      return false;
    } finally {
      if (_current(generation)) {
        _busy = false;
        _activeToken = null;
        notifyListeners();
      }
    }
  }

  Future<void> logout() async {
    final snapshot = _snapshot;
    final base = _base;
    final generation = ++_generation;
    _cancelActive();
    final previous = _localLogout;
    Future<void> removeLocal() async {
      if (previous != null) await previous;
      if (snapshot == null || !snapshot.hasCookie) return;
      try {
        await _store.remove(snapshot.siteId);
      } on Exception {
        // 本地文件出错不能延迟收起私有界面，也不能阻止远端注销。
      }
    }

    final cleanup = _localLogout = removeLocal();
    _busy = true;
    unawaited(_clearPrivateViews(silent: true));
    _status = base == null ? SessionStatus.idle : SessionStatus.needLogin;
    _message = null;
    notifyListeners();
    try {
      await cleanup;
      if (snapshot != null && base != null && snapshot.hasCookie) {
        try {
          await authApi.logout(base, snapshot.cookie!);
        } on ApiException {
          // 远端不可达时，本地仍维持已退出状态。
        }
      }
    } finally {
      if (identical(_localLogout, cleanup)) _localLogout = null;
      if (_current(generation)) {
        _busy = false;
        notifyListeners();
      }
    }
  }

  Future<bool> changePassword(String oldPassword, String newPassword) async {
    final snapshot = _snapshot;
    final base = _base;
    if (snapshot == null || base == null || !snapshot.hasCookie) {
      _message = '请先登录';
      notifyListeners();
      return false;
    }
    if (!snapshot.capabilities.canChangePassword) {
      _message = '站长凭据由环境维护，客户端不提供改密入口';
      notifyListeners();
      return false;
    }
    if (newPassword.trim().length < 6) {
      _message = '新密码长度至少为 6 位';
      notifyListeners();
      return false;
    }
    if (oldPassword == newPassword) {
      _message = '新密码不能与旧密码相同';
      notifyListeners();
      return false;
    }

    _busy = true;
    _message = null;
    notifyListeners();
    try {
      await authApi.changePassword(
        base,
        snapshot.cookie!,
        oldPassword,
        newPassword,
      );
      await _store.remove(snapshot.siteId);
      await _clearPrivateViews(silent: true);
      _status = SessionStatus.needLogin;
      _message = '密码已修改，请重新登录';
      return true;
    } on ApiException catch (error) {
      if (error.isUnauthorized) {
        _message = '旧密码错误，请重新输入';
      } else if (error.isForbidden) {
        await refreshCapabilities();
      } else {
        _message = error.message;
      }
      return false;
    } finally {
      _busy = false;
      notifyListeners();
    }
  }

  /// 403 后重读公开配置与角色能力；保留登录态，不重复提交写请求。
  Future<void> refreshCapabilities() async {
    final base = _base;
    final snapshot = _snapshot;
    if (base == null || snapshot == null) return;
    try {
      final config = await authApi.fetchServerConfig(base);
      final role = snapshot.hasCookie
          ? await authApi.probeRole(base, snapshot.cookie!)
          : UserRole.user;
      _config = config;
      _snapshot = snapshot.copyWith(
        siteName: config.siteName,
        serverVersion: config.version,
        capabilities: UserCapabilities.of(
          role,
          canAccessAdmin: role != UserRole.user,
        ),
        updatedAtMs: DateTime.now().millisecondsSinceEpoch,
      );
    } on ApiException catch (error) {
      if (error.isUnauthorized) {
        await handleUnauthorized();
        return;
      }
      _message = error.message;
    }
    notifyListeners();
  }

  /// 供后续阶段的受保护接口调用：401 时清理旧视图与本地身份。
  Future<void> handleUnauthorized() async {
    final snapshot = _snapshot;
    if (snapshot != null) await _store.remove(snapshot.siteId);
    await _clearPrivateViews(silent: true);
    _status = _base == null ? SessionStatus.idle : SessionStatus.needLogin;
    _message = '登录状态已失效，请重新登录';
    notifyListeners();
  }

  /// 刷新后只更新仍属于当前账号的会话。
  Future<String?> refreshSessionCookie() async {
    final snapshot = _snapshot;
    final base = _base;
    if (snapshot == null || base == null || !snapshot.loggedIn) return null;
    final pair = SessionCookies.parse(snapshot.cookie);
    if (pair == null) return null;
    final generation = _generation;
    final newHeader = await authApi.refreshSession(base, pair.refresh);
    if (!_current(generation) ||
        !identical(snapshot, _snapshot) ||
        !isAuthenticated) {
      return null;
    }
    if (newHeader == null || newHeader.isEmpty) return null;
    final updated = snapshot.copyWith(
      cookie: newHeader,
      updatedAtMs: DateTime.now().millisecondsSinceEpoch,
    );
    _snapshot = updated;
    await _store.save(updated);
    if (!_current(generation) || !identical(updated, _snapshot)) return null;
    notifyListeners();
    return newHeader;
  }

  /// 供后续阶段的受保护接口调用：403 时刷新可见能力。
  Future<void> handleForbidden() => refreshCapabilities();

  Future<void> _clearPrivateViews({bool silent = false}) async {
    _privateViewGeneration++;
    if (_snapshot != null) {
      _snapshot = _snapshot!.clearedIdentity();
    }
    if (!silent) {
      _message = '登录状态已失效，请重新登录';
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _generation++;
    _cancelActive();
    super.dispose();
  }
}

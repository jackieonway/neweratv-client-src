import '../../../core/network/session_cookies.dart';

/// 账号角色。角色只由服务端判定：登录响应不返回角色，需探测 `/api/admin/config`
/// 的返回（站长/管理员 200 且带 Role，普通用户 401 视为 user）。
enum UserRole { owner, admin, user }

extension UserRoleX on UserRole {
  String get wireName => switch (this) {
    UserRole.owner => 'owner',
    UserRole.admin => 'admin',
    UserRole.user => 'user',
  };

  String get label => switch (this) {
    UserRole.owner => '站长',
    UserRole.admin => '管理员',
    UserRole.user => '普通用户',
  };

  static UserRole parse(Object? value) => switch (value) {
    'owner' => UserRole.owner,
    'admin' => UserRole.admin,
    _ => UserRole.user,
  };
}

/// 可见能力与权限收缩。
///
/// `enabledApis` 为空表示服务端未施加接口级限制；非空时只允许列出的接口。
/// 403 会触发整组能力重读，而不是仅隐藏按钮。
class UserCapabilities {
  const UserCapabilities({
    required this.role,
    required this.enabledApis,
    required this.canAccessAdmin,
  });

  final UserRole role;
  final Set<String> enabledApis;
  final bool canAccessAdmin;

  factory UserCapabilities.of(
    UserRole role, {
    Set<String> enabledApis = const <String>{},
    bool canAccessAdmin = false,
  }) {
    final unrestricted = role != UserRole.user || enabledApis.isEmpty;
    return UserCapabilities(
      role: role,
      enabledApis: unrestricted
          ? const <String>{}
          : Set<String>.from(enabledApis),
      canAccessAdmin: role != UserRole.user && canAccessAdmin,
    );
  }

  bool canUse(String apiPath) =>
      enabledApis.isEmpty || enabledApis.contains(apiPath);

  /// 站长凭据由环境变量维护，客户端不提供改密入口。
  bool get canChangePassword => role != UserRole.owner;

  Map<String, dynamic> toJson() => <String, dynamic>{
    'role': role.wireName,
    'enabledApis': enabledApis.toList()..sort(),
    'canAccessAdmin': canAccessAdmin,
  };

  factory UserCapabilities.fromJson(Map<String, dynamic> json) {
    final raw = json['enabledApis'];
    return UserCapabilities.of(
      UserRoleX.parse(json['role']),
      enabledApis: raw is List
          ? raw.whereType<String>().toSet()
          : const <String>{},
      canAccessAdmin: json['canAccessAdmin'] is bool
          ? json['canAccessAdmin'] as bool
          : false,
    );
  }
}

/// 单个站点的会话快照。Cookie 按 `siteId` 保存，切站不复用。
class SessionSnapshot {
  const SessionSnapshot({
    required this.siteId,
    required this.baseUrl,
    this.siteName,
    this.username,
    this.cookie,
    this.loggedIn = false,
    this.capabilities = const UserCapabilities(
      role: UserRole.user,
      enabledApis: <String>{},
      canAccessAdmin: false,
    ),
    this.serverVersion,
    this.updatedAtMs,
  });

  final String siteId;
  final String baseUrl;
  final String? siteName;
  final String? username;
  final String? cookie;
  final bool loggedIn;
  final UserCapabilities capabilities;
  final String? serverVersion;
  final int? updatedAtMs;

  bool get hasCookie => SessionCookies.parse(cookie) != null;

  SessionSnapshot copyWith({
    String? siteName,
    String? username,
    String? cookie,
    bool? loggedIn,
    UserCapabilities? capabilities,
    String? serverVersion,
    int? updatedAtMs,
  }) => SessionSnapshot(
    siteId: siteId,
    baseUrl: baseUrl,
    siteName: siteName ?? this.siteName,
    username: username ?? this.username,
    cookie: cookie ?? this.cookie,
    loggedIn: loggedIn ?? this.loggedIn,
    capabilities: capabilities ?? this.capabilities,
    serverVersion: serverVersion ?? this.serverVersion,
    updatedAtMs: updatedAtMs ?? this.updatedAtMs,
  );

  /// 401 后清理私有视图身份，不保留用户名和角色。
  SessionSnapshot clearedIdentity() => SessionSnapshot(
    siteId: siteId,
    baseUrl: baseUrl,
    siteName: siteName,
    serverVersion: serverVersion,
    updatedAtMs: DateTime.now().millisecondsSinceEpoch,
  );

  Map<String, dynamic> toJson() => <String, dynamic>{
    'siteId': siteId,
    'baseUrl': baseUrl,
    'siteName': siteName,
    'username': username,
    'cookie': cookie,
    'loggedIn': loggedIn,
    'capabilities': capabilities.toJson(),
    'serverVersion': serverVersion,
    'updatedAtMs': updatedAtMs,
  };

  factory SessionSnapshot.fromJson(Map<String, dynamic> json) {
    final caps = json['capabilities'];
    return SessionSnapshot(
      siteId: json['siteId'] is String ? json['siteId'] as String : '',
      baseUrl: json['baseUrl'] is String ? json['baseUrl'] as String : '',
      siteName: json['siteName'] is String ? json['siteName'] as String : null,
      username: json['username'] is String ? json['username'] as String : null,
      cookie: json['cookie'] is String ? json['cookie'] as String : null,
      loggedIn: json['loggedIn'] is bool ? json['loggedIn'] as bool : false,
      capabilities: caps is Map<String, dynamic>
          ? UserCapabilities.fromJson(caps)
          : const UserCapabilities(
              role: UserRole.user,
              enabledApis: <String>{},
              canAccessAdmin: false,
            ),
      serverVersion: json['serverVersion'] is String
          ? json['serverVersion'] as String
          : null,
      updatedAtMs: json['updatedAtMs'] is int
          ? json['updatedAtMs'] as int
          : null,
    );
  }
}

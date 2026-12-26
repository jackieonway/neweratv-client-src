import '../../session/models/session_snapshot.dart';

/// 后台菜单 12 项（与站点 `adminTabs.ts` 同序同契约）。
enum AdminTabKey {
  site('site', '站点配置', '基础设置'),
  subscription('subscription', '配置订阅', '基础设置'),
  file('file', '配置文件', '基础设置'),
  users('users', '用户管理', '用户与权限'),
  groups('groups', '用户组管理', '用户与权限'),
  sources('sources', '视频源', '内容与播放'),
  categories('categories', '分类', '内容与播放'),
  live('live', '直播源', '内容与播放'),
  roles('roles', '角色管理', '用户与权限'),
  migration('migration', '数据迁移', '数据与系统'),
  reset('reset', '重置', '数据与系统'),
  version('version', '版本信息', '数据与系统');

  const AdminTabKey(this.wireName, this.label, this.group);

  final String wireName;
  final String label;
  final String group;

  /// 仅站长可见（file / roles / migration / reset）。
  bool get ownerOnly => switch (this) {
    AdminTabKey.file ||
    AdminTabKey.roles ||
    AdminTabKey.migration ||
    AdminTabKey.reset => true,
    _ => false,
  };

  static AdminTabKey? fromWire(Object? value) {
    for (final key in AdminTabKey.values) {
      if (key.wireName == value) return key;
    }
    return null;
  }
}

/// 可配置给管理员（admin）角色的权限 key；其余为站长专属或无需权限。
const List<AdminTabKey> kAdminPermissionKeys = <AdminTabKey>[
  AdminTabKey.site,
  AdminTabKey.users,
  AdminTabKey.groups,
  AdminTabKey.sources,
  AdminTabKey.categories,
  AdminTabKey.live,
];

/// 按角色与管理员权限过滤可见的后台菜单。
/// owner 全量可见；admin 在权限列表非空时只显示被授权项
/// （空 = 全部允许，兼容旧数据；全选同样视作非专属页全量）；
/// 本地模式与普通用户返回空（不可进）。
List<AdminTabKey> visibleAdminTabs(UserRole role, List<String> permissions) {
  if (role == UserRole.owner) return AdminTabKey.values;
  if (role != UserRole.admin) return const <AdminTabKey>[];
  final allGranted =
      permissions.isEmpty ||
      kAdminPermissionKeys.every((key) => permissions.contains(key.wireName));
  if (allGranted) {
    return AdminTabKey.values
        .where((tab) => !tab.ownerOnly)
        .toList(growable: false);
  }
  return AdminTabKey.values
      .where((tab) => !tab.ownerOnly && permissions.contains(tab.wireName))
      .toList(growable: false);
}

/// 模块 01 站点配置（与后端 `SiteConfig` 契约一致，字段名保持线上形）。
class AdminSiteConfig {
  const AdminSiteConfig({
    required this.siteName,
    required this.announcement,
    required this.enableRegister,
    required this.fluidSearch,
    required this.searchDownstreamMaxPage,
    required this.siteInterfaceCacheTime,
    required this.doubanProxyType,
    required this.doubanProxy,
    required this.doubanImageProxyType,
    required this.doubanImageProxy,
    required this.enableWebLive,
    required this.disableYellowFilter,
  });

  final String siteName;
  final String announcement;
  final bool enableRegister;
  final bool fluidSearch;
  final int searchDownstreamMaxPage;
  final int siteInterfaceCacheTime;
  final String doubanProxyType;
  final String doubanProxy;
  final String doubanImageProxyType;
  final String doubanImageProxy;
  final bool enableWebLive;
  final bool disableYellowFilter;

  /// 豆瓣代理类型候选（与站点后台一致）。
  static const List<String> kDoubanProxyTypes = <String>[
    'cmliussss-cdn-tencent',
    'cmliussss-cdn-ali',
    'direct',
    'cors-proxy-zwei',
    'cors-anywhere',
    'custom',
  ];

  /// 豆瓣图片代理类型候选。
  static const List<String> kDoubanImageProxyTypes = <String>[
    'cmliussss-cdn-tencent',
    'cmliussss-cdn-ali',
    'server',
    'custom',
  ];

  /// 严格解析：任一字段缺失或类型不符返回 null（缺字段不回写）。
  static AdminSiteConfig? tryParse(Map<String, dynamic> json) {
    final siteName = json['SiteName'];
    final announcement = json['Announcement'];
    final maxPage = json['SearchDownstreamMaxPage'];
    final cacheTime = json['SiteInterfaceCacheTime'];
    final doubanProxyType = json['DoubanProxyType'];
    final doubanProxy = json['DoubanProxy'];
    final imageProxyType = json['DoubanImageProxyType'];
    final imageProxy = json['DoubanImageProxy'];
    final disableYellowFilter = json['DisableYellowFilter'];
    final fluidSearch = json['FluidSearch'];
    final enableWebLive = json['EnableWebLive'];
    final enableRegister = json['EnableRegister'];
    if (siteName is! String ||
        announcement is! String ||
        maxPage is! int ||
        cacheTime is! int ||
        doubanProxyType is! String ||
        doubanProxy is! String ||
        imageProxyType is! String ||
        imageProxy is! String ||
        disableYellowFilter is! bool ||
        fluidSearch is! bool ||
        enableRegister is! bool) {
      return null;
    }
    // EnableWebLive 后端缺省按 false 处理（None/Null → false）。
    return AdminSiteConfig(
      siteName: siteName,
      announcement: announcement,
      enableRegister: enableRegister,
      fluidSearch: fluidSearch,
      searchDownstreamMaxPage: maxPage,
      siteInterfaceCacheTime: cacheTime,
      doubanProxyType: doubanProxyType,
      doubanProxy: doubanProxy,
      doubanImageProxyType: imageProxyType,
      doubanImageProxy: imageProxy,
      enableWebLive: enableWebLive is bool ? enableWebLive : false,
      disableYellowFilter: disableYellowFilter,
    );
  }

  /// 保存载荷（与 `POST /api/admin/site` 契约一致）。
  Map<String, dynamic> toJson() => <String, dynamic>{
    'SiteName': siteName,
    'Announcement': announcement,
    'SearchDownstreamMaxPage': searchDownstreamMaxPage,
    'SiteInterfaceCacheTime': siteInterfaceCacheTime,
    'DoubanProxyType': doubanProxyType,
    'DoubanProxy': doubanProxy,
    'DoubanImageProxyType': doubanImageProxyType,
    'DoubanImageProxy': doubanImageProxy,
    'DisableYellowFilter': disableYellowFilter,
    'FluidSearch': fluidSearch,
    'EnableWebLive': enableWebLive,
    'EnableRegister': enableRegister,
  };

  AdminSiteConfig copyWith({
    String? siteName,
    String? announcement,
    bool? enableRegister,
    bool? fluidSearch,
    int? searchDownstreamMaxPage,
    int? siteInterfaceCacheTime,
    String? doubanProxyType,
    String? doubanProxy,
    String? doubanImageProxyType,
    String? doubanImageProxy,
    bool? enableWebLive,
    bool? disableYellowFilter,
  }) => AdminSiteConfig(
    siteName: siteName ?? this.siteName,
    announcement: announcement ?? this.announcement,
    enableRegister: enableRegister ?? this.enableRegister,
    fluidSearch: fluidSearch ?? this.fluidSearch,
    searchDownstreamMaxPage:
        searchDownstreamMaxPage ?? this.searchDownstreamMaxPage,
    siteInterfaceCacheTime:
        siteInterfaceCacheTime ?? this.siteInterfaceCacheTime,
    doubanProxyType: doubanProxyType ?? this.doubanProxyType,
    doubanProxy: doubanProxy ?? this.doubanProxy,
    doubanImageProxyType: doubanImageProxyType ?? this.doubanImageProxyType,
    doubanImageProxy: doubanImageProxy ?? this.doubanImageProxy,
    enableWebLive: enableWebLive ?? this.enableWebLive,
    disableYellowFilter: disableYellowFilter ?? this.disableYellowFilter,
  );
}

/// 站点订阅设置（`ConfigSubscribtion`，owner 可见）。
class AdminSubscriptionInfo {
  const AdminSubscriptionInfo({
    required this.url,
    required this.autoUpdate,
    required this.lastCheck,
  });

  final String url;
  final bool autoUpdate;
  final String lastCheck;

  static AdminSubscriptionInfo? tryParse(Map<String, dynamic> json) {
    final url = json['URL'];
    final autoUpdate = json['AutoUpdate'];
    final lastCheck = json['LastCheck'];
    if (url is! String || autoUpdate is! bool) return null;
    return AdminSubscriptionInfo(
      url: url,
      autoUpdate: autoUpdate,
      lastCheck: lastCheck is String ? lastCheck : '',
    );
  }
}

/// 模块 04 用户账号（`UserConfig.Users[]`，role 为小写 wire 值）。
/// [enabledApis] = 个人明确授权的片源键（null = 未单独设置，取所属组并集）；
/// [tags] = 所属用户组名（null = 未分组）。投影剥离时同为 null。
class AdminUserAccount {
  const AdminUserAccount({
    required this.username,
    required this.role,
    required this.banned,
    required this.enabledApis,
    required this.tags,
  });

  final String username;
  final UserRole role;
  final bool banned;
  final List<String>? enabledApis;
  final List<String>? tags;

  /// 站长不可封禁/删除/撤管理员（后端强校验，客户端先行拦截）。
  bool get isOwner => role == UserRole.owner;

  /// 客户端允许对目标执行的操作集合（对齐后端 `admin_user` 校验规则，
  /// 越权操作不显示、不可提交）：
  /// - owner 目标：仅另一位 owner 可改片源范围/用户组（改密码/封禁/删除均被拒）；
  /// - admin 目标：owner 全量；普通管理员仅可操作自己（改密码/片源/组）；
  /// - user 目标：admin/owner 可封禁/解封/重置密码/删除/片源/用户组，
  ///   仅 owner 可授撤管理员；自己不可封禁/删除自己。
  Set<AdminUserAction> allowedActionsFor(UserRole operator, String actor) {
    final self = username == actor;
    if (isOwner) {
      if (operator != UserRole.owner || self) return const <AdminUserAction>{};
      return <AdminUserAction>{
        AdminUserAction.updateUserApis,
        AdminUserAction.updateUserGroups,
      };
    }
    if (role == UserRole.admin) {
      if (operator == UserRole.owner) {
        return <AdminUserAction>{
          AdminUserAction.ban,
          AdminUserAction.unban,
          AdminUserAction.setAdmin,
          AdminUserAction.cancelAdmin,
          AdminUserAction.changePassword,
          AdminUserAction.deleteUser,
          AdminUserAction.updateUserApis,
          AdminUserAction.updateUserGroups,
        };
      }
      if (self) {
        return <AdminUserAction>{
          AdminUserAction.changePassword,
          AdminUserAction.updateUserApis,
          AdminUserAction.updateUserGroups,
        };
      }
      return const <AdminUserAction>{};
    }
    if (self) {
      return <AdminUserAction>{
        AdminUserAction.changePassword,
        AdminUserAction.updateUserApis,
        AdminUserAction.updateUserGroups,
      };
    }
    return <AdminUserAction>{
      AdminUserAction.ban,
      AdminUserAction.unban,
      AdminUserAction.changePassword,
      AdminUserAction.deleteUser,
      AdminUserAction.updateUserApis,
      AdminUserAction.updateUserGroups,
      if (operator == UserRole.owner) ...<AdminUserAction>[
        AdminUserAction.setAdmin,
        AdminUserAction.cancelAdmin,
      ],
    };
  }

  static AdminUserAccount? tryParse(Map<String, dynamic> json) {
    final username = json['username'];
    if (username is! String || username.isEmpty) return null;
    final roleRaw = json['role'];
    return AdminUserAccount(
      username: username,
      role: roleRaw is String ? UserRoleX.parse(roleRaw) : UserRole.user,
      banned: json['banned'] is bool ? json['banned'] as bool : false,
      enabledApis: stringListOrNull(json['enabledApis']),
      tags: stringListOrNull(json['tags']),
    );
  }
}

/// 模块 05 用户组（`UserConfig.Tags[]`）。
class AdminUserGroup {
  const AdminUserGroup({required this.name, required this.enabledApis});

  final String name;

  /// 组授权的片源键；空 = 未授权任何片源（成员未单独授权则无片源可用）。
  final List<String> enabledApis;

  static AdminUserGroup? tryParse(Map<String, dynamic> json) {
    final name = json['name'];
    if (name is! String || name.isEmpty) return null;
    return AdminUserGroup(
      name: name,
      enabledApis: stringListOrNull(json['enabledApis']) ?? const <String>[],
    );
  }
}

List<String>? stringListOrNull(Object? value) =>
    value is List ? value.whereType<String>().toList() : null;

/// 按真实空列表规则计算用户的片源访问权：
/// 个人明确授权（enabledApis 非空列表）优先，否则取所属组授权并集；
/// 都没有 → 空集（无可用片源，如实展示，不回退到「全部来源」）。
Set<String> effectiveSourceKeys(
  AdminUserAccount user,
  Map<String, AdminUserGroup> groupsByName,
) {
  final personal = user.enabledApis;
  if (personal != null && personal.isNotEmpty) return personal.toSet();
  final union = <String>{};
  for (final tag in user.tags ?? const <String>[]) {
    union.addAll(groupsByName[tag]?.enabledApis ?? const <String>[]);
  }
  return union;
}

/// `POST /api/admin/user` 支持的动作。
enum AdminUserAction {
  add('add'),
  ban('ban'),
  unban('unban'),
  setAdmin('setAdmin'),
  cancelAdmin('cancelAdmin'),
  changePassword('changePassword'),
  deleteUser('deleteUser'),
  updateUserApis('updateUserApis'),
  userGroup('userGroup'),
  updateUserGroups('updateUserGroups'),
  batchUpdateUserGroups('batchUpdateUserGroups');

  const AdminUserAction(this.wire);
  final String wire;
}

/// `userGroup` 动作内的组操作。
enum AdminGroupAction { add, edit, delete }

/// `POST /api/admin/user` 的载荷（字段按后端契约可选携带）。
class AdminUserCommand {
  const AdminUserCommand({
    required this.action,
    this.targetUsername,
    this.targetPassword,
    this.enabledApis,
    this.userGroups,
    this.usernames,
    this.groupAction,
    this.groupName,
    this.userGroup,
  });

  final AdminUserAction action;
  final String? targetUsername;
  final String? targetPassword;

  /// 片源授权键；null = 不携带（不修改），空列表 = 后端置空（取组并集）。
  final List<String>? enabledApis;
  final List<String>? userGroups;
  final List<String>? usernames;
  final AdminGroupAction? groupAction;
  final String? groupName;

  /// `add` 时可选的初始组名。
  final String? userGroup;

  Map<String, dynamic> toJson() {
    final json = <String, dynamic>{'action': action.wire};
    String? nonEmpty(String? value) =>
        (value == null || value.isEmpty) ? null : value;
    final target = nonEmpty(targetUsername);
    final password = nonEmpty(targetPassword);
    final group = nonEmpty(groupName);
    final initialGroup = nonEmpty(userGroup);
    switch (action) {
      case AdminUserAction.add:
        json['targetUsername'] = target;
        json['targetPassword'] = password;
        if (initialGroup != null) json['userGroup'] = initialGroup;
      case AdminUserAction.changePassword:
        json['targetUsername'] = target;
        json['targetPassword'] = password;
      case AdminUserAction.ban ||
          AdminUserAction.unban ||
          AdminUserAction.setAdmin ||
          AdminUserAction.cancelAdmin ||
          AdminUserAction.deleteUser:
        json['targetUsername'] = target;
      case AdminUserAction.updateUserApis:
        json['targetUsername'] = target;
        json['enabledApis'] = enabledApis ?? const <String>[];
        if (userGroups != null) json['userGroups'] = userGroups;
      case AdminUserAction.userGroup:
        json['groupAction'] = groupAction?.name;
        json['groupName'] = group;
        json['enabledApis'] = enabledApis ?? const <String>[];
      case AdminUserAction.updateUserGroups:
        json['targetUsername'] = target;
        json['userGroups'] = userGroups ?? const <String>[];
      case AdminUserAction.batchUpdateUserGroups:
        json['usernames'] = usernames ?? const <String>[];
        json['userGroups'] = userGroups ?? const <String>[];
    }
    return json;
  }
}

/// 逐源验证 SSE 事件（模块 06）。
sealed class AdminValidateEvent {
  const AdminValidateEvent();
}

class AdminValidateStart extends AdminValidateEvent {
  const AdminValidateStart({required this.totalSources});
  final int totalSources;
}

class AdminValidateSourceResult extends AdminValidateEvent {
  const AdminValidateSourceResult({required this.source, required this.valid});
  final String source;
  final bool valid;
}

class AdminValidateComplete extends AdminValidateEvent {
  const AdminValidateComplete({required this.completedSources});
  final int completedSources;
}

/// 未识别事件忽略；fromWire 不会抛出。
class AdminValidateUnknown extends AdminValidateEvent {
  const AdminValidateUnknown();
}

extension AdminValidateEventWire on AdminValidateEvent {
  static AdminValidateEvent fromWire(Map<String, dynamic> json) {
    final type = json['type'];
    switch (type) {
      case 'start':
        return AdminValidateStart(
          totalSources: json['totalSources'] is int
              ? json['totalSources'] as int
              : 0,
        );
      case 'source_result':
        return AdminValidateSourceResult(
          source: json['source'] is String ? json['source'] as String : '',
          valid: json['status'] == 'valid',
        );
      case 'source_error':
        return AdminValidateSourceResult(
          source: json['source'] is String ? json['source'] as String : '',
          valid: false,
        );
      case 'complete':
        return AdminValidateComplete(
          completedSources: json['completedSources'] is int
              ? json['completedSources'] as int
              : 0,
        );
      default:
        return const AdminValidateUnknown();
    }
  }
}

/// 版本比较结果（对齐站点 `version_check.ts`）。
enum AdminVersionStatus { hasUpdate, noUpdate, fetchFailed }

/// 只与稳定发行版比较；解析失败一律返回 [AdminVersionStatus.fetchFailed]，
/// 调用方不得把失败当作「已是最新」。相同数字的正式版高于本地预发布版。
AdminVersionStatus compareVersions(String remote, String current) {
  final stable = RegExp(r'^v?(0|[1-9]\d*)\.(0|[1-9]\d*)(?:\.(0|[1-9]\d*))?$');
  List<int>? parse(String value) {
    final match = stable.firstMatch(value);
    if (match == null) return null;
    return <int>[
      int.parse(match.group(1)!),
      int.parse(match.group(2)!),
      int.parse(match.group(3) ?? '0'),
    ];
  }

  final latest = parse(remote);
  final local = parse(current.split('-').first);
  if (latest == null || local == null) {
    return AdminVersionStatus.fetchFailed;
  }
  for (var i = 0; i < 3; i++) {
    if (latest[i] != local[i]) {
      return latest[i] > local[i]
          ? AdminVersionStatus.hasUpdate
          : AdminVersionStatus.noUpdate;
    }
  }
  return current.contains('-')
      ? AdminVersionStatus.hasUpdate
      : AdminVersionStatus.noUpdate;
}

/// 敏感操作的影响描述（确认对话框直接展示）。
String describeUserActionImpact(
  AdminUserAction action, {
  required String target,
  int memberCount = 0,
}) => switch (action) {
  AdminUserAction.ban => '将封禁「$target」并立即注销其全部登录会话',
  AdminUserAction.unban => '将解除「$target」的封禁',
  AdminUserAction.setAdmin => '将授予「$target」管理员角色',
  AdminUserAction.cancelAdmin => '将撤销「$target」的管理员角色',
  AdminUserAction.changePassword => '将重置「$target」的密码并注销其全部登录会话',
  AdminUserAction.deleteUser => '将删除「$target」的账号与全部数据，不可恢复',
  AdminUserAction.updateUserApis => '将更新「$target」的片源访问权',
  AdminUserAction.updateUserGroups => '将更新「$target」所属的用户组',
  AdminUserAction.batchUpdateUserGroups => '将更新 $memberCount 个账号所属的用户组',
  AdminUserAction.add => '将创建用户「$target」',
  AdminUserAction.userGroup => '将更新用户组「$target」',
};

/// 删除用户组的影响文案（组删除会同步移除成员的该组归属）。
String describeGroupDeleteImpact(String group, int members) =>
    '将删除用户组「$group」，$members 名成员将被移出该组（账号保留）';

/// `GET /api/admin/config` 快照。
class AdminConfigSnapshot {
  const AdminConfigSnapshot({
    required this.role,
    required this.actor,
    required this.site,
    required this.permissions,
    required this.version,
    this.configFile,
    this.subscription,
    this.sourceCount = 0,
    this.liveCount = 0,
    this.users,
    this.groups,
    this.sourceKeys = const <AdminSourceRef>[],
    this.sources,
    this.categories,
    this.lives,
  });

  final UserRole role;
  final String actor;
  final AdminSiteConfig? site;
  final List<String> permissions;
  final String version;

  /// 配置文件内容（owner 可见；null = 服务器未下发）。
  final String? configFile;

  /// 订阅设置（owner 可见）。
  final AdminSubscriptionInfo? subscription;

  /// 来源规模（用于判断「当前无源需先拉取」）。
  final int sourceCount;
  final int liveCount;

  /// 用户列表（模块 04；null = 当前角色无 users 投影，不可管理用户）。
  final List<AdminUserAccount>? users;

  /// 用户组列表（模块 05；null = 当前角色无 groups 投影）。
  final List<AdminUserGroup>? groups;

  /// 片源键与名称（模块 09 片源范围选择用；仅含 owner 或有 sources 投影时的来源）。
  final List<AdminSourceRef> sourceKeys;

  /// 视频源列表（模块 06；null = 无 sources 投影）。
  final List<AdminSourceEntry>? sources;

  /// 分类列表（模块 07；null = 无 categories 投影）。
  final List<AdminCategoryEntry>? categories;

  /// 直播源列表（模块 08；null = 无 live 投影）。
  final List<AdminLiveEntry>? lives;

  bool get hasSources => sourceCount > 0 || liveCount > 0;
}

/// 片源引用（key 用于授权，name 用于展示）。
class AdminSourceRef {
  const AdminSourceRef({required this.key, required this.name});
  final String key;
  final String name;
}

/// 模块 06 视频源（`SourceConfig[]`；from=config 的文件源不可删）。
class AdminSourceEntry {
  const AdminSourceEntry({
    required this.key,
    required this.name,
    required this.api,
    required this.detail,
    required this.fromConfigFile,
    required this.disabled,
  });

  final String key;
  final String name;
  final String api;
  final String? detail;

  /// true = 来自配置文件（不可删除；custom = 手工源可删）。
  final bool fromConfigFile;
  final bool disabled;

  static AdminSourceEntry? tryParse(Map<String, dynamic> json) {
    final key = json['key'];
    final name = json['name'];
    final api = json['api'];
    if (key is! String || key.isEmpty) return null;
    return AdminSourceEntry(
      key: key,
      name: name is String ? name : key,
      api: api is String ? api : '',
      detail: json['detail'] is String ? json['detail'] as String : null,
      fromConfigFile: json['from'] == 'config',
      disabled: json['disabled'] is bool ? json['disabled'] as bool : false,
    );
  }
}

/// 模块 07 分类（`CustomCategories[]`；定位键 query+type）。
class AdminCategoryEntry {
  const AdminCategoryEntry({
    required this.name,
    required this.type,
    required this.query,
    required this.fromConfigFile,
    required this.disabled,
  });

  /// name 缺省时后端不下发（null）——展示兜底用 query。
  final String? name;
  final String type;
  final String query;
  final bool fromConfigFile;
  final bool disabled;

  String get label => (name == null || name!.isEmpty) ? query : name!;

  String get sortKey => '$query:$type';

  static AdminCategoryEntry? tryParse(Map<String, dynamic> json) {
    final query = json['query'];
    final type = json['type'];
    if (query is! String || query.isEmpty) return null;
    if (type != 'movie' && type != 'tv') return null;
    return AdminCategoryEntry(
      name: json['name'] is String ? json['name'] as String : null,
      type: type,
      query: query,
      fromConfigFile: json['from'] == 'config',
      disabled: json['disabled'] is bool ? json['disabled'] as bool : false,
    );
  }
}

/// 模块 08 直播源（`LiveConfig[]`；channelNumber 由后端刷新回填）。
class AdminLiveEntry {
  const AdminLiveEntry({
    required this.key,
    required this.name,
    required this.url,
    required this.ua,
    required this.epg,
    required this.fromConfigFile,
    required this.channelNumber,
    required this.disabled,
  });

  final String key;
  final String name;
  final String url;
  final String? ua;
  final String? epg;
  final bool fromConfigFile;
  final int channelNumber;
  final bool disabled;

  static AdminLiveEntry? tryParse(Map<String, dynamic> json) {
    final key = json['key'];
    if (key is! String || key.isEmpty) return null;
    return AdminLiveEntry(
      key: key,
      name: json['name'] is String ? json['name'] as String : '',
      url: json['url'] is String ? json['url'] as String : '',
      ua: json['ua'] is String ? json['ua'] as String : null,
      epg: json['epg'] is String ? json['epg'] as String : null,
      fromConfigFile: json['from'] == 'config',
      channelNumber: json['channelNumber'] is int
          ? json['channelNumber'] as int
          : 0,
      disabled: json['disabled'] is bool ? json['disabled'] as bool : false,
    );
  }
}

/// `POST /api/admin/source` 支持的动作。
enum AdminSourceAction {
  add('add'),
  disable('disable'),
  enable('enable'),
  delete('delete'),
  sort('sort'),
  batchDisable('batch_disable'),
  batchEnable('batch_enable'),
  batchDelete('batch_delete');

  const AdminSourceAction(this.wire);
  final String wire;
}

/// `POST /api/admin/category` 支持的动作。
enum AdminCategoryAction { add, disable, enable, delete, sort }

/// `POST /api/admin/live` 支持的动作。
enum AdminLiveAction { add, delete, enable, disable, edit, sort }

/// `POST /api/admin/source` 载荷。
class AdminSourceCommand {
  const AdminSourceCommand({
    required this.action,
    this.key,
    this.keys,
    this.order,
    this.name,
    this.api,
    this.detail,
  });

  final AdminSourceAction action;
  final String? key;
  final List<String>? keys;
  final List<String>? order;
  final String? name;
  final String? api;
  final String? detail;

  Map<String, dynamic> toJson() {
    final json = <String, dynamic>{'action': action.wire};
    switch (action) {
      case AdminSourceAction.add:
        json['key'] = key;
        json['name'] = name;
        json['api'] = api;
        if (detail != null && detail!.isNotEmpty) json['detail'] = detail;
      case AdminSourceAction.disable ||
          AdminSourceAction.enable ||
          AdminSourceAction.delete:
        json['key'] = key;
      case AdminSourceAction.batchDisable ||
          AdminSourceAction.batchEnable ||
          AdminSourceAction.batchDelete:
        json['keys'] = keys ?? const <String>[];
      case AdminSourceAction.sort:
        json['order'] = order ?? const <String>[];
    }
    return json;
  }
}

/// `POST /api/admin/category` 载荷。
class AdminCategoryCommand {
  const AdminCategoryCommand({
    required this.action,
    this.name,
    this.type,
    this.query,
    this.order,
  });

  final AdminCategoryAction action;
  final String? name;
  final String? type;
  final String? query;
  final List<String>? order;

  Map<String, dynamic> toJson() {
    final json = <String, dynamic>{'action': action.name};
    switch (action) {
      case AdminCategoryAction.add:
        json['name'] = name;
        json['type'] = type;
        json['query'] = query;
      case AdminCategoryAction.disable ||
          AdminCategoryAction.enable ||
          AdminCategoryAction.delete:
        json['query'] = query;
        json['type'] = type;
      case AdminCategoryAction.sort:
        json['order'] = order ?? const <String>[];
    }
    return json;
  }
}

/// `POST /api/admin/live` 载荷。
class AdminLiveCommand {
  const AdminLiveCommand({
    required this.action,
    this.key,
    this.name,
    this.url,
    this.ua,
    this.epg,
    this.order,
  });

  final AdminLiveAction action;
  final String? key;
  final String? name;
  final String? url;
  final String? ua;
  final String? epg;
  final List<String>? order;

  Map<String, dynamic> toJson() {
    final json = <String, dynamic>{'action': action.name};
    String? filled(String? value) =>
        (value == null || value.isEmpty) ? null : value;
    switch (action) {
      case AdminLiveAction.add:
        json['key'] = key;
        json['name'] = filled(name);
        json['url'] = filled(url);
        json['ua'] = filled(ua) ?? '';
        json['epg'] = filled(epg) ?? '';
      case AdminLiveAction.edit:
        json['key'] = key;
        json['name'] = filled(name);
        json['url'] = filled(url);
        json['ua'] = filled(ua) ?? '';
        json['epg'] = filled(epg) ?? '';
      case AdminLiveAction.delete ||
          AdminLiveAction.enable ||
          AdminLiveAction.disable:
        json['key'] = key;
      case AdminLiveAction.sort:
        json['order'] = order ?? const <String>[];
    }
    return json;
  }
}

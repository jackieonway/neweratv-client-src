import 'dart:convert';
import 'dart:typed_data';

import '../../../core/network/api_failure.dart';
import '../../../core/network/api_transport.dart';
import '../../../core/network/site_url.dart';
import '../../session/models/session_snapshot.dart';
import 'admin_models.dart';

/// 导出的加密备份文件。
class AdminBackupFile {
  const AdminBackupFile({required this.filename, required this.bytes});
  final String filename;
  final List<int> bytes;
}

/// 管理后台接口契约（NewEraTV `routes/admin.rs`）：
/// - `GET /api/admin/config` →
///   `{Role: 'owner'|'admin', Actor, Config: {SiteConfig?, AdminPermissions?}, Version}`;
///   非 owner/admin → 401「你是管理员吗你就访问？」；Version 为配置版本令牌
///   （revision SHA256，写入时随 `X-Config-Version` 头回传）。
/// - `POST /api/admin/site` body 同 `AdminSiteConfig.toJson()`；
///   头 `X-Config-Version`：缺头 → 412 `{code:'VERSION_REQUIRED'}`；
///   不匹配 → 409 `{code:'VERSION_CONFLICT', error:'配置已变化，请保留草稿并刷新合并'}`；
///   缺字段 → 400「参数格式错误」；无 site 权限 → 403。
/// 响应均为 no-store。
class AdminApi {
  AdminApi(this._transport, this._base);

  final ApiTransport _transport;
  final Uri _base;

  String get siteOrigin => _base.origin;

  Map<String, String> _headers(String? cookie, {String? version}) =>
      <String, String>{
        'Accept': 'application/json',
        if (cookie != null && cookie.isNotEmpty) 'Cookie': cookie,
        'X-Config-Version': ?version,
      };

  static String? _nonEmpty(String? value) =>
      (value == null || value.isEmpty) ? null : value;

  void _assertOk(ApiResponse response, String fallback) {
    if (response.statusCode >= 200 && response.statusCode < 300) return;
    final json = response.jsonBody;
    final message = () {
      if (json == null) return fallback;
      final error = json['error'];
      if (error is String && error.isNotEmpty) return error;
      final plain = json['message'];
      if (plain is String && plain.isNotEmpty) return plain;
      return fallback;
    }();
    throw ApiException(
      kind: ApiFailureKind.http,
      status: response.statusCode,
      message: message,
    );
  }

  /// 拉取配置快照。role 非 owner/admin 直接拒绝（普通用户不可进）。
  Future<AdminConfigSnapshot> fetchConfig(String? cookie) async {
    final response = await _transport.send(
      ApiRequest(
        method: 'GET',
        url: SiteUrl.endpoint(_base, '/api/admin/config'),
        headers: _headers(cookie),
      ),
    );
    _assertOk(response, '获取管理员配置失败');
    final json = response.jsonBody;
    if (json == null) {
      throw const ApiException(
        kind: ApiFailureKind.parse,
        message: '管理员配置返回不是合法 JSON',
      );
    }
    final role = UserRoleX.parse(json['Role']);
    if (role == UserRole.user) {
      throw const ApiException(
        kind: ApiFailureKind.http,
        status: 401,
        message: '你是管理员吗你就访问？',
      );
    }
    final version = json['Version'];
    if (version is! String || version.isEmpty) {
      throw const ApiException(
        kind: ApiFailureKind.parse,
        message: '缺少配置版本，请刷新页面',
      );
    }
    final config = json['Config'];
    final permissions = <String>[];
    final rawPermissions = (config is Map<String, dynamic>
        ? config
        : const <String, dynamic>{})['AdminPermissions'];
    if (rawPermissions is List) {
      permissions.addAll(rawPermissions.whereType<String>());
    }
    final siteJson = config is Map<String, dynamic>
        ? config['SiteConfig']
        : null;
    final site = siteJson is Map<String, dynamic>
        ? AdminSiteConfig.tryParse(siteJson)
        : null;
    // 配置文件与订阅设置（owner 投影；admin 视图为 null → 仅展示只读信息）。
    final rawConfigFile = config is Map<String, dynamic>
        ? config['ConfigFile']
        : null;
    final configFile = rawConfigFile is String ? rawConfigFile : null;
    final rawSubscription = config is Map<String, dynamic>
        ? config['ConfigSubscribtion']
        : null;
    final subscription = rawSubscription is Map<String, dynamic>
        ? AdminSubscriptionInfo.tryParse(rawSubscription)
        : null;
    int countOf(Object? value) => value is List ? value.length : 0;
    final sourceCount = countOf(
      config is Map<String, dynamic> ? config['SourceConfig'] : null,
    );
    final liveCount = countOf(
      config is Map<String, dynamic> ? config['LiveConfig'] : null,
    );
    // 模块 04/05：用户与组投影（admin 无权时键缺失 → null；owner 全量）。
    final userConfig = config is Map<String, dynamic>
        ? config['UserConfig']
        : null;
    List<AdminUserAccount>? users;
    List<AdminUserGroup>? groups;
    if (userConfig is Map<String, dynamic>) {
      final rawUsers = userConfig['Users'];
      if (rawUsers is List) {
        users = rawUsers
            .whereType<Map<String, dynamic>>()
            .map(AdminUserAccount.tryParse)
            .whereType<AdminUserAccount>()
            .toList();
      }
      final rawTags = userConfig['Tags'];
      if (rawTags is List) {
        groups = rawTags
            .whereType<Map<String, dynamic>>()
            .map(AdminUserGroup.tryParse)
            .whereType<AdminUserGroup>()
            .toList();
      } else if (role == UserRole.owner &&
          rawUsers is List &&
          rawTags == null) {
        // 站长获得完整配置；服务端在没有组时省略可选 Tags 字段。
        groups = const <AdminUserGroup>[];
      }
    }
    // 片源引用（模块 09 范围选择）+ 模块 06/07/08 列表投影。
    final sourceRefs = <AdminSourceRef>[];
    final sources = <AdminSourceEntry>[];
    final categories = <AdminCategoryEntry>[];
    final lives = <AdminLiveEntry>[];
    bool hasSourcesList = false;
    bool hasCategoriesList = false;
    bool hasLivesList = false;
    final rawSources = config is Map<String, dynamic>
        ? config['SourceConfig']
        : null;
    if (rawSources is List) {
      hasSourcesList = true;
      for (final entry in rawSources.whereType<Map<String, dynamic>>()) {
        final parsed = AdminSourceEntry.tryParse(entry);
        if (parsed != null) {
          sources.add(parsed);
          sourceRefs.add(AdminSourceRef(key: parsed.key, name: parsed.name));
        }
      }
    }
    final rawCategories = config is Map<String, dynamic>
        ? config['CustomCategories']
        : null;
    if (rawCategories is List) {
      hasCategoriesList = true;
      categories.addAll(
        rawCategories
            .whereType<Map<String, dynamic>>()
            .map(AdminCategoryEntry.tryParse)
            .whereType<AdminCategoryEntry>(),
      );
    }
    final rawLives = config is Map<String, dynamic>
        ? config['LiveConfig']
        : null;
    if (rawLives is List) {
      hasLivesList = true;
      lives.addAll(
        rawLives
            .whereType<Map<String, dynamic>>()
            .map(AdminLiveEntry.tryParse)
            .whereType<AdminLiveEntry>(),
      );
    }
    return AdminConfigSnapshot(
      role: role,
      actor: json['Actor'] is String ? json['Actor'] as String : '',
      site: site,
      permissions: permissions,
      version: version,
      configFile: configFile,
      subscription: subscription,
      sourceCount: sourceCount,
      liveCount: liveCount,
      users: users,
      groups: groups,
      sourceKeys: sourceRefs,
      sources: hasSourcesList ? sources : null,
      categories: hasCategoriesList ? categories : null,
      lives: hasLivesList ? lives : null,
    );
  }

  /// 保存管理员（admin 角色）后台模块权限（模块 09，仅站长）。
  /// `POST /api/admin/permissions` body `{permissions: [...]}`；空 = 全部允许。
  Future<void> savePermissions(
    List<String> permissions,
    String version,
    String? cookie,
  ) async {
    final response = await _transport.send(
      ApiRequest(
        method: 'POST',
        url: SiteUrl.endpoint(_base, '/api/admin/permissions'),
        headers: _headers(cookie, version: version),
        body: jsonEncode(<String, dynamic>{'permissions': permissions}),
      ),
    );
    _assertOk(response, '保存管理员权限失败');
  }

  /// 用户与用户组管理（模块 04/05）：`POST /api/admin/user`。
  /// 401/403 越权、409/412 版本语义与站点保存一致；成功后由控制器回读刷新。
  Future<void> manageUser(
    AdminUserCommand command,
    String version,
    String? cookie,
  ) async {
    final response = await _transport.send(
      ApiRequest(
        method: 'POST',
        url: SiteUrl.endpoint(_base, '/api/admin/user'),
        headers: _headers(cookie, version: version),
        body: jsonEncode(command.toJson()),
      ),
    );
    _assertOk(response, '用户管理操作失败');
  }

  /// 视频源维护（模块 06）：`POST /api/admin/source`。
  /// 删除会扩大用户片源权限时后端返回 409「删除会扩大用户片源权限，请先重新分配」。
  Future<void> manageSource(
    AdminSourceCommand command,
    String version,
    String? cookie,
  ) async {
    final response = await _transport.send(
      ApiRequest(
        method: 'POST',
        url: SiteUrl.endpoint(_base, '/api/admin/source'),
        headers: _headers(cookie, version: version),
        body: jsonEncode(command.toJson()),
      ),
    );
    _assertOk(response, '视频源管理操作失败');
  }

  /// 分类维护（模块 07）：`POST /api/admin/category`。
  Future<void> manageCategory(
    AdminCategoryCommand command,
    String version,
    String? cookie,
  ) async {
    final response = await _transport.send(
      ApiRequest(
        method: 'POST',
        url: SiteUrl.endpoint(_base, '/api/admin/category'),
        headers: _headers(cookie, version: version),
        body: jsonEncode(command.toJson()),
      ),
    );
    _assertOk(response, '分类管理操作失败');
  }

  /// 直播源维护（模块 08）：`POST /api/admin/live`。
  /// add/edit 时后端立即刷新频道数（channelNumber）随回读快照可见。
  Future<void> manageLive(
    AdminLiveCommand command,
    String version,
    String? cookie,
  ) async {
    final response = await _transport.send(
      ApiRequest(
        method: 'POST',
        url: SiteUrl.endpoint(_base, '/api/admin/live'),
        headers: _headers(cookie, version: version),
        body: jsonEncode(command.toJson()),
      ),
    );
    _assertOk(response, '直播源管理操作失败');
  }

  /// 刷新全部启用直播源：`POST /api/admin/live/refresh`。
  /// 失败源在后端记 channelNumber=0，通过回读快照可见。
  Future<void> refreshLive(String version, String? cookie) async {
    final response = await _transport.send(
      ApiRequest(
        method: 'POST',
        url: SiteUrl.endpoint(_base, '/api/admin/live/refresh'),
        headers: _headers(cookie, version: version),
      ),
    );
    _assertOk(response, '直播源刷新失败');
  }

  // ---------------- 模块 10/11/12：备份、重置与版本 ----------------

  /// 导出加密备份（模块 10，仅站长，只读操作不带版本头）：
  /// `POST /api/admin/data_migration/export` body `{password}`。
  /// 响应为二进制 `.dat`，文件名从 Content-Disposition 解析。
  Future<AdminBackupFile> exportBackup(String password, String? cookie) async {
    final response = await _transport.send(
      ApiRequest(
        method: 'POST',
        url: SiteUrl.endpoint(_base, '/api/admin/data_migration/export'),
        headers: _headers(cookie),
        body: jsonEncode(<String, dynamic>{'password': password}),
      ),
    );
    _assertOk(response, '导出备份失败');
    if (response.bodyBytes.isEmpty) {
      throw const ApiException(
        kind: ApiFailureKind.parse,
        message: '备份内容为空，导出失败',
      );
    }
    final disposition = response.headers.entries
        .where((entry) => entry.key.toLowerCase() == 'content-disposition')
        .map((entry) => entry.value)
        .join(';');
    final match = RegExp('filename="([^"]+)"').firstMatch(disposition);
    return AdminBackupFile(
      filename: match?.group(1) ?? 'neweratv-backup.dat',
      bytes: response.bodyBytes,
    );
  }

  /// 导入备份（模块 10，仅站长）：`POST /api/admin/data_migration/import`
  /// multipart：`file`（文件名 + 字节）+ `password`；必须携版本头。
  Future<void> importBackup({
    required List<int> bytes,
    required String filename,
    required String password,
    required String version,
    String? cookie,
  }) async {
    final boundary =
        'neweratv-client-${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}';
    final builder = BytesBuilder();
    void field(String name, String value) {
      builder.add(utf8.encode('--$boundary\r\n'));
      builder.add(
        utf8.encode('Content-Disposition: form-data; name="$name"\r\n\r\n'),
      );
      builder.add(utf8.encode('$value\r\n'));
    }

    builder.add(utf8.encode('--$boundary\r\n'));
    builder.add(
      utf8.encode(
        'Content-Disposition: form-data; name="file"; filename="$filename"\r\n'
        'Content-Type: application/octet-stream\r\n\r\n',
      ),
    );
    builder.add(bytes);
    builder.add(utf8.encode('\r\n'));
    field('password', password);
    builder.add(utf8.encode('--$boundary--\r\n'));
    final response = await _transport.send(
      ApiRequest(
        method: 'POST',
        url: SiteUrl.endpoint(_base, '/api/admin/data_migration/import'),
        headers: <String, String>{
          ..._headers(cookie, version: version),
          'Content-Type': 'multipart/form-data; boundary=$boundary',
        },
        bodyBytes: builder.takeBytes(),
        timeout: const Duration(minutes: 5),
      ),
    );
    _assertOk(response, '导入备份失败');
  }

  /// 重置站点配置（模块 11，仅站长）：`POST /api/admin/reset`。
  /// 不预取、不自动重试；失败由调用方先回读再提示。
  Future<void> resetConfig(String version, String? cookie) async {
    final response = await _transport.send(
      ApiRequest(
        method: 'POST',
        url: SiteUrl.endpoint(_base, '/api/admin/reset'),
        headers: _headers(cookie, version: version),
      ),
    );
    _assertOk(response, '重置配置失败');
  }

  /// 查询最新稳定发行版（模块 12）：`GET /api/version/latest` → `{version}`。
  /// 失败/502 抛异常——调用方不得把失败当作「已是最新」。
  Future<String> fetchLatestVersion() async {
    final response = await _transport.send(
      ApiRequest(
        method: 'GET',
        url: SiteUrl.endpoint(_base, '/api/version/latest'),
        headers: _headers(null),
        timeout: const Duration(seconds: 12),
      ),
    );
    _assertOk(response, '暂时无法获取稳定发行版');
    final json = response.jsonBody;
    final version = json?['version'];
    if (version is! String || !RegExp(r'^\d+\.\d+\.\d+$').hasMatch(version)) {
      throw const ApiException(kind: ApiFailureKind.parse, message: '版本信息格式无效');
    }
    return version;
  }

  /// 逐源验证（模块 06）：`GET /api/admin/source/validate?q=` SSE 流。
  /// 事件契约：`start {totalSources}` → `source_result {source, status: valid|no_results}`
  /// / `source_error {source, status: invalid}`（逐源到达）→ `complete {completedSources}`。
  /// 仅收到 complete 才是全部完成；取消/异常中断不得当作完成。
  Stream<AdminValidateEvent> validateSourceEvents(
    String query,
    String? cookie, {
    CancelToken? cancelToken,
  }) async* {
    final url = SiteUrl.endpoint(
      _base,
      '/api/admin/source/validate?q=${Uri.encodeQueryComponent(query)}',
    );
    final chunks = _transport.sendStream(
      ApiRequest(
        method: 'GET',
        url: url,
        headers: _headers(cookie),
        timeout: const Duration(minutes: 5),
      ),
      cancelToken: cancelToken,
    );
    var buffer = '';
    await for (final chunk in chunks) {
      buffer += chunk;
      while (true) {
        final boundary = buffer.indexOf('\n\n');
        if (boundary < 0) break;
        final rawEvent = buffer.substring(0, boundary);
        buffer = buffer.substring(boundary + 2);
        final dataLines = rawEvent
            .split('\n')
            .where((line) => line.startsWith('data:'))
            .map((line) => line.substring(5).trim())
            .toList();
        if (dataLines.isEmpty) continue;
        final payload = dataLines.join('\n');
        if (payload.isEmpty) continue;
        final decoded = jsonDecode(payload);
        if (decoded is! Map<String, dynamic>) continue;
        yield AdminValidateEventWire.fromWire(decoded);
      }
    }
  }

  /// 拉取订阅配置（owner）：`POST /api/admin/config_subscription/fetch`。
  /// 返回 Base58/文本解码后的 `configContent`；失败抛 ApiException。
  Future<String> fetchSubscription(String url, String? cookie) async {
    final response = await _transport.send(
      ApiRequest(
        method: 'POST',
        url: SiteUrl.endpoint(_base, '/api/admin/config_subscription/fetch'),
        headers: _headers(cookie),
        body: jsonEncode(<String, dynamic>{'url': url}),
      ),
    );
    _assertOk(response, '拉取配置失败');
    final json = response.jsonBody;
    if (json == null || json['success'] != true) {
      throw const ApiException(
        kind: ApiFailureKind.parse,
        message: '未拉取到有效配置，订阅设置未保存',
      );
    }
    final content = json['configContent'];
    if (content is! String || content.trim().isEmpty) {
      throw const ApiException(
        kind: ApiFailureKind.parse,
        message: '未拉取到有效配置，订阅设置未保存',
      );
    }
    return content;
  }

  /// 保存配置文件与订阅设置（owner）：`POST /api/admin/config_file`。
  /// `configFile` 为 null 时省略键（仅更新订阅，不带文件内容）；
  /// 空串显式清空配置。409/412 版本语义与站点保存一致。
  Future<void> saveConfigFile({
    String? configFile,
    required String subscriptionUrl,
    required bool autoUpdate,
    String? lastCheckTime,
    required String version,
    String? cookie,
  }) async {
    final payload = <String, dynamic>{
      'configFile': ?configFile,
      'subscriptionUrl': subscriptionUrl,
      'autoUpdate': autoUpdate,
      'lastCheckTime': ?_nonEmpty(lastCheckTime),
    };
    final response = await _transport.send(
      ApiRequest(
        method: 'POST',
        url: SiteUrl.endpoint(_base, '/api/admin/config_file'),
        headers: _headers(cookie, version: version),
        body: jsonEncode(payload),
      ),
    );
    _assertOk(response, '更新配置文件失败');
  }

  /// 保存站点配置（模块 01）。成功后由控制器重新回读确认。
  Future<void> saveSite(
    AdminSiteConfig site,
    String version,
    String? cookie,
  ) async {
    final response = await _transport.send(
      ApiRequest(
        method: 'POST',
        url: SiteUrl.endpoint(_base, '/api/admin/site'),
        headers: _headers(cookie, version: version),
        body: jsonEncode(site.toJson()),
      ),
    );
    _assertOk(response, '更新站点配置失败');
  }
}

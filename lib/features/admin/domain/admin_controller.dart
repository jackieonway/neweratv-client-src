import 'dart:async';

import 'package:flutter/widgets.dart';

import '../../../core/network/api_failure.dart';
import '../../session/models/session_snapshot.dart';
import '../data/admin_api.dart';
import '../data/admin_models.dart';

enum AdminSitePhase {
  clean,
  dirty,
  validating,
  saving,
  conflict,
  verifying,
  saved,
  error,
}

/// 冲突分组：成对字段必须整体取舍，其余字段单选。
const List<List<String>> _kConflictGroups = <List<String>>[
  <String>['DoubanProxyType', 'DoubanProxy'],
  <String>['DoubanImageProxyType', 'DoubanImageProxy'],
  <String>['SiteName'],
  <String>['Announcement'],
  <String>['EnableRegister'],
  <String>['FluidSearch'],
  <String>['SearchDownstreamMaxPage'],
  <String>['SiteInterfaceCacheTime'],
  <String>['EnableWebLive'],
  <String>['DisableYellowFilter'],
];

enum _FieldChoice { local, remote }

/// 已提交待确认回执：写入结果未知时据此提示「先核对」。
class _SubmitReceipt {
  _SubmitReceipt({required this.submitted, required this.expected});

  final AdminSiteConfig submitted;
  final AdminSiteConfig expected;
  bool confirmed = false;
}

/// 后台站点配置控制器：配置快照、表单草稿、三方合并与版本冲突。
/// 保存序列：回读最新版 → 合并草稿（冲突需取舍）→ 校验 → 携版本提交 →
/// 回读比对确认（成功回读）；提交结果未知（超时）时先核对再继续。
class AdminController extends ChangeNotifier {
  AdminController({
    required this.api,
    required String? Function() cookieResolver,
    required String Function() actorResolver,
    required UserRole Function() roleResolver,
  }) : _cookie = cookieResolver,
       _actor = actorResolver,
       _role = roleResolver;

  final AdminApi api;
  final String? Function() _cookie;
  final String Function() _actor;
  final UserRole Function() _role;

  int _loadSeq = 0;
  bool _disposed = false;

  AdminConfigSnapshot? _snapshot;
  AdminSitePhase _phase = AdminSitePhase.clean;
  String? _message;
  String? _error;

  // 其他模块会刷新整个配置，站点草稿仍需以开始编辑时的值做三方合并。
  AdminSiteConfig? _draftBase;
  AdminSiteConfig? _draft;

  void _resetDraft() {
    _draftBase = _draft = _snapshot?.site;
  }

  bool get _draftChanged {
    final draft = _draft;
    final base = _draftBase;
    return draft != null && base != null && !_sameFields(draft, base);
  }

  void _refreshSnapshot(AdminConfigSnapshot latest) {
    _snapshot = latest;
    if (!hasUnsavedWork) {
      _receipt = null;
      _resetDraft();
    }
  }

  /// 冲突比对上下文：进行冲突决策时的最新快照与当时的草稿。
  ({AdminConfigSnapshot latest, AdminSiteConfig draft})? _comparison;
  final Map<String, _FieldChoice> _choices = <String, _FieldChoice>{};
  _SubmitReceipt? _receipt;
  List<List<String>> _pendingConflicts = const <List<String>>[];

  AdminConfigSnapshot? get snapshot => _snapshot;
  AdminSitePhase get phase => _phase;
  String? get message => _message;
  String? get error => _error;
  AdminSiteConfig? get draft => _draft;

  bool get hasCurrentAccess {
    final data = _snapshot;
    return !_disposed &&
        data != null &&
        _cookie()?.isNotEmpty == true &&
        _actor() == data.actor &&
        _role() == data.role &&
        data.role != UserRole.user;
  }

  /// 只使用操作者确认时看见的版本；若回读发现撤权或变更，不以新版静默重试。
  Future<String> verifyWriteAccess(
    Set<AdminTabKey> requiredTabs, {
    bool ownerOnly = false,
    String? confirmedVersion,
  }) async {
    const denied = ApiException(
      kind: ApiFailureKind.http,
      status: 403,
      message: '权限已变化，请重新打开管理后台',
    );
    if (!hasCurrentAccess) throw denied;
    final before = _snapshot!;
    AdminConfigSnapshot latest;
    try {
      latest = await api.fetchConfig(_cookie());
    } on ApiException catch (error) {
      if (error.status == 401 || error.status == 403) {
        _clearAccess(denied.message);
      }
      rethrow;
    }
    if (!hasCurrentAccess ||
        latest.actor != before.actor ||
        latest.role != before.role) {
      _clearAccess(denied.message);
      throw denied;
    }
    final tabs = visibleAdminTabs(latest.role, latest.permissions);
    if ((ownerOnly && latest.role != UserRole.owner) ||
        !requiredTabs.every(tabs.contains)) {
      _refreshSnapshot(latest);
      notifyListeners();
      throw denied;
    }
    if (latest.version != before.version ||
        (confirmedVersion != null && latest.version != confirmedVersion)) {
      throw const ApiException(
        kind: ApiFailureKind.http,
        status: 409,
        message: '配置在确认后已变化，请刷新并重新核对',
      );
    }
    return before.version;
  }

  void _clearAccess(String message) {
    if (_disposed) return;
    _loadSeq++;
    _snapshot = null;
    _resetDraft();
    _phase = AdminSitePhase.clean;
    _comparison = null;
    _receipt = null;
    _pendingConflicts = const [];
    _choices.clear();
    _error = message;
    notifyListeners();
  }

  void invalidateChangedAccess() {
    if (_snapshot != null && !hasCurrentAccess) {
      _clearAccess('登录状态或权限已变化，请重新打开管理后台');
    }
  }

  /// 当前会话 Cookie（供订阅/文件子控制器复用）。
  String? get currentCookie => _cookie();

  /// 当前待取舍的冲突分组（线上字段名）。
  List<List<String>> get conflictGroups => _pendingConflicts;

  /// 某冲突组的当前取舍（null = 未选择）。
  bool? choiceFor(String field) {
    final choice = _choices[field];
    if (choice == null) return null;
    return choice == _FieldChoice.local;
  }

  /// 站点配置权限是否可用（admin 可能被限制访问 site）。
  bool get canEditSite {
    final snapshot = _snapshot;
    if (snapshot == null) return false;
    if (snapshot.role == UserRole.owner) return snapshot.site != null;
    if (snapshot.permissions.isNotEmpty &&
        !snapshot.permissions.contains('site')) {
      return false;
    }
    return snapshot.site != null;
  }

  /// 离开保护：草稿存在未保存修改、冲突未决或提交结果未确认时不可直接离开。
  bool get hasUnsavedWork {
    if (_phase == AdminSitePhase.conflict ||
        _phase == AdminSitePhase.verifying) {
      return true;
    }
    final receipt = _receipt;
    if (receipt != null) {
      return !receipt.confirmed ||
          (_draft != null && !_sameFields(receipt.submitted, _draft!));
    }
    return _draftChanged;
  }

  /// 可见后台菜单（12 项按角色/权限过滤）。
  List<AdminTabKey> get visibleTabs {
    final snapshot = _snapshot;
    if (snapshot == null) return const <AdminTabKey>[];
    return visibleAdminTabs(snapshot.role, snapshot.permissions);
  }

  Future<void> load() async {
    final seq = ++_loadSeq;
    _error = null;
    notifyListeners();
    try {
      final snapshot = await api.fetchConfig(_cookie());
      if (seq != _loadSeq || _disposed) return;
      _snapshot = snapshot;
      _resetDraft();
      _phase = AdminSitePhase.clean;
      notifyListeners();
    } on ApiException catch (error) {
      if (seq != _loadSeq || _disposed) return;
      _error = error.isUnauthorized ? '你是管理员吗你就访问？' : error.message;
      notifyListeners();
    } on Object catch (error) {
      if (seq != _loadSeq || _disposed) return;
      _error = '获取管理员配置失败：$error';
      notifyListeners();
    }
  }

  void updateDraft(AdminSiteConfig Function(AdminSiteConfig site) mutate) {
    if (_draft == null || _phase == AdminSitePhase.verifying) return;
    final next = mutate(_draft!);
    if (_sameFields(next, _draft!)) return;
    _draft = next;
    if (_phase == AdminSitePhase.clean ||
        _phase == AdminSitePhase.saved ||
        _phase == AdminSitePhase.dirty) {
      _phase = _draftChanged ? AdminSitePhase.dirty : AdminSitePhase.clean;
      _message = null;
    }
    notifyListeners();
  }

  void choose(String field, bool keepLocal) {
    _choices[field] = keepLocal ? _FieldChoice.local : _FieldChoice.remote;
    notifyListeners();
  }

  void clearComparison() {
    _comparison = null;
    _pendingConflicts = const <List<String>>[];
    _choices.clear();
    if (_phase == AdminSitePhase.conflict) {
      _phase = _draftChanged ? AdminSitePhase.dirty : AdminSitePhase.clean;
    }
    notifyListeners();
  }

  /// 放弃草稿（离开确认后调用）。
  void discardDraft() {
    _resetDraft();
    _comparison = null;
    _pendingConflicts = const <List<String>>[];
    _choices.clear();
    _receipt = null;
    _phase = AdminSitePhase.clean;
    _message = null;
    notifyListeners();
  }

  /// 回读最新配置并校验身份/权限/字段完整性（缺字段不回写）。
  Future<AdminConfigSnapshot> _read() async {
    final data = await api.fetchConfig(_cookie());
    final actor = _actor();
    if (actor.isEmpty || actor != data.actor || data.version.isEmpty) {
      throw const ApiException(
        kind: ApiFailureKind.http,
        status: 403,
        message: '身份或权限已变化，请重新登录',
      );
    }
    final role = _role();
    if (role != data.role) {
      throw const ApiException(
        kind: ApiFailureKind.http,
        status: 403,
        message: '身份或权限已变化，请重新登录',
      );
    }
    if (data.role == UserRole.admin &&
        data.permissions.isNotEmpty &&
        !data.permissions.contains('site')) {
      throw const ApiException(
        kind: ApiFailureKind.http,
        status: 403,
        message: '身份或权限已变化，请重新登录',
      );
    }
    if (data.site == null) {
      // 缺字段不回写：任一字段缺失/类型不符即停止提交。
      throw const ApiException(
        kind: ApiFailureKind.parse,
        message: '配置字段不完整，已停止提交',
      );
    }
    return data;
  }

  /// 三方合并：本地草稿与服务器最新版逐组比对。
  /// base==draft（未改）或 draft==latest（已被同步）→ 直接采用 latest；
  /// base!=latest 且未取舍 → 记入冲突组。
  ({AdminSiteConfig merged, List<List<String>> conflicts}) _merge(
    AdminSiteConfig base,
    AdminSiteConfig draft,
    AdminSiteConfig latest,
  ) {
    var merged = latest;
    final conflicts = <List<String>>[];
    for (final group in _kConflictGroups) {
      final baseEqualsDraft = group.every(
        (field) => _value(base, field) == _value(draft, field),
      );
      final draftEqualsLatest = group.every(
        (field) => _value(draft, field) == _value(latest, field),
      );
      if (baseEqualsDraft || draftEqualsLatest) continue;
      final baseEqualsLatest = group.every(
        (field) => _value(base, field) == _value(latest, field),
      );
      if (!baseEqualsLatest) {
        final pick = _choices[group.first];
        if (pick == null) {
          conflicts.add(group);
          continue;
        }
        if (pick == _FieldChoice.remote) continue;
      }
      for (final field in group) {
        merged = _withValue(merged, field, _value(draft, field));
      }
    }
    return (merged: merged, conflicts: conflicts);
  }

  /// 保存主流程（对齐站点 useSiteSave：冲突保留草稿，成功回读确认）。
  Future<void> save() async {
    if (_draft == null || _phase == AdminSitePhase.verifying) return;
    _message = null;
    try {
      final receipt = _receipt;
      if (receipt != null) {
        await _verify();
        if (_phase != AdminSitePhase.dirty) return;
      }
      _phase = AdminSitePhase.validating;
      notifyListeners();
      final latest = await _read();
      final comparison = _comparison;
      final matched =
          comparison != null &&
          comparison.latest.version == latest.version &&
          _sameFields(comparison.draft, _draft!);
      // 比对上下文过期或草稿已变：旧取舍失效，重新让用户选择。
      if (!matched) {
        _choices.clear();
        _pendingConflicts = const <List<String>>[];
      }
      final result = _merge(_draftBase!, _draft!, latest.site!);
      if (result.conflicts.isNotEmpty) {
        _comparison = (latest: latest, draft: _draft!);
        _pendingConflicts = result.conflicts;
        _phase = AdminSitePhase.conflict;
        _message = '请选择要保留的值，再确认保存';
        notifyListeners();
        return;
      }
      _comparison = null;
      _pendingConflicts = const <List<String>>[];
      _choices.clear();
      final invalid = validateSite(result.merged);
      if (invalid != null) {
        _phase = AdminSitePhase.error;
        _message = invalid;
        notifyListeners();
        return;
      }
      _phase = AdminSitePhase.saving;
      notifyListeners();
      final pending = _SubmitReceipt(
        submitted: _draft!,
        expected: result.merged,
      );
      try {
        await api.saveSite(result.merged, latest.version, _cookie());
        pending.confirmed = true;
      } on ApiException catch (error) {
        if (error.status == 409) {
          // 冲突保留草稿：不覆盖编辑内容；重新保存时按最新版重新比对。
          _pendingConflicts = const <List<String>>[];
          _phase = AdminSitePhase.conflict;
          _message = '配置再次变化，请重新比对并确认';
          notifyListeners();
          return;
        }
        if (error.status == null || error.status! < 400) {
          // 传输层失败（网络/超时）：写入结果未知，先核对。
          _receipt = pending;
          await _verify();
          return;
        }
        rethrow;
      }
      _receipt = pending;
      await _verify();
    } on ApiException catch (error) {
      if (_disposed) return;
      if (error.isUnauthorized || error.isForbidden) {
        _phase = AdminSitePhase.error;
        _message = '权限已变化，请重新认证后核对草稿';
        notifyListeners();
        return;
      }
      _phase = AdminSitePhase.error;
      _message = _receipt != null
          ? (_receipt!.confirmed ? '已保存，刷新配置失败' : '写入结果未知，请核对')
          : error.message;
      notifyListeners();
    } on Object catch (error) {
      if (_disposed) return;
      _phase = AdminSitePhase.error;
      _message = _receipt != null
          ? (_receipt!.confirmed ? '已保存，刷新配置失败' : '写入结果未知，请核对')
          : '保存失败：$error';
      notifyListeners();
    }
  }

  /// 回读比对：服务器内容与提交一致才确认（成功回读）。
  Future<void> _verify() async {
    final receipt = _receipt!;
    _phase = AdminSitePhase.verifying;
    notifyListeners();
    final latest = await _read();
    _receipt = null;
    final expected = receipt.expected;
    final actual = latest.site!;
    final diff = _kConflictGroups
        .expand((group) => group)
        .where((field) => _value(expected, field) != _value(actual, field))
        .toList();
    if (diff.isNotEmpty) {
      _pendingConflicts = _kConflictGroups
          .where((group) => group.any(diff.contains))
          .toList();
      _phase = AdminSitePhase.conflict;
      _message = '服务器内容与提交不一致，请重新比对';
      notifyListeners();
      return;
    }
    _snapshot = latest;
    _comparison = null;
    _pendingConflicts = const <List<String>>[];
    _choices.clear();
    // 核对的是上次提交的值，不能把之后的编辑一起标为已保存。
    if (_draft != null && !_sameFields(_draft!, receipt.submitted)) {
      _draftBase = receipt.submitted;
      _phase = AdminSitePhase.dirty;
      _message = '上次提交已保存，当前修改尚未保存';
    } else {
      _resetDraft();
      _phase = AdminSitePhase.saved;
      _message = '站点配置已保存';
    }
    notifyListeners();
  }

  /// 重新拉取配置快照（订阅/文件模块保存后回读）。
  /// 失败时抛出原异常且不覆盖旧快照，由调用方提示。
  Future<void> reload() async {
    final snapshot = await api.fetchConfig(_cookie());
    if (_disposed) return;
    _refreshSnapshot(snapshot);
    notifyListeners();
  }

  /// 校验（对齐 siteDraft.validateSite）：返回错误文案或 null。
  String? validateSite(AdminSiteConfig site) {
    if (site.siteName.trim().isEmpty) return '请输入站点名称';
    if (site.searchDownstreamMaxPage < 1) return '页数请输入正整数';
    if (site.siteInterfaceCacheTime < 0) return '缓存时间请输入非负整数（秒）';
    for (final pair in <(String, String)>[
      (site.doubanProxyType, site.doubanProxy),
      (site.doubanImageProxyType, site.doubanImageProxy),
    ]) {
      if (pair.$1 != 'custom') continue;
      final uri = Uri.tryParse(pair.$2);
      final scheme = uri?.scheme.toLowerCase();
      if (uri == null ||
          uri.host.isEmpty ||
          (scheme != 'https' && scheme != 'http')) {
        return '请输入完整的 HTTP 或 HTTPS 代理地址';
      }
    }
    return null;
  }

  // ---------------- 字段反射辅助（以线上字段名为键） ----------------

  static Object? _value(AdminSiteConfig site, String field) => switch (field) {
    'SiteName' => site.siteName,
    'Announcement' => site.announcement,
    'EnableRegister' => site.enableRegister,
    'FluidSearch' => site.fluidSearch,
    'SearchDownstreamMaxPage' => site.searchDownstreamMaxPage,
    'SiteInterfaceCacheTime' => site.siteInterfaceCacheTime,
    'DoubanProxyType' => site.doubanProxyType,
    'DoubanProxy' => site.doubanProxy,
    'DoubanImageProxyType' => site.doubanImageProxyType,
    'DoubanImageProxy' => site.doubanImageProxy,
    'EnableWebLive' => site.enableWebLive,
    'DisableYellowFilter' => site.disableYellowFilter,
    _ => null,
  };

  static AdminSiteConfig _withValue(
    AdminSiteConfig site,
    String field,
    Object? value,
  ) {
    if (value == null) return site;
    return switch (field) {
      'SiteName' => site.copyWith(siteName: value as String),
      'Announcement' => site.copyWith(announcement: value as String),
      'EnableRegister' => site.copyWith(enableRegister: value as bool),
      'FluidSearch' => site.copyWith(fluidSearch: value as bool),
      'SearchDownstreamMaxPage' => site.copyWith(
        searchDownstreamMaxPage: value as int,
      ),
      'SiteInterfaceCacheTime' => site.copyWith(
        siteInterfaceCacheTime: value as int,
      ),
      'DoubanProxyType' => site.copyWith(doubanProxyType: value as String),
      'DoubanProxy' => site.copyWith(doubanProxy: value as String),
      'DoubanImageProxyType' => site.copyWith(
        doubanImageProxyType: value as String,
      ),
      'DoubanImageProxy' => site.copyWith(doubanImageProxy: value as String),
      'EnableWebLive' => site.copyWith(enableWebLive: value as bool),
      'DisableYellowFilter' => site.copyWith(
        disableYellowFilter: value as bool,
      ),
      _ => site,
    };
  }

  static bool _sameFields(AdminSiteConfig a, AdminSiteConfig b) {
    for (final group in _kConflictGroups) {
      for (final field in group) {
        if (_value(a, field) != _value(b, field)) return false;
      }
    }
    return true;
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

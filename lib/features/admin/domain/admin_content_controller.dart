import 'dart:async';

import 'package:flutter/widgets.dart';

import '../../../core/network/api_failure.dart';
import '../../../core/network/api_transport.dart';
import 'admin_controller.dart';
import '../data/admin_models.dart';

enum AdminContentPhase { idle, working, done, error, validating }

/// 模块 06/07/08：视频源、分类与直播源维护控制器。
///
/// 写操作序列复用阶段 14 模式：提交（携版本头）→ 回读刷新 →
/// mutationRevision 自增失效缓存。验证按关键词逐源更新（SSE），
/// 仅收到 complete 才标记完成，中断不得报告全部完成。
class AdminContentController extends ChangeNotifier {
  AdminContentController({
    required this.parent,
    required String? Function() cookieResolver,
  }) : _cookie = cookieResolver;

  final AdminController parent;
  final String? Function() _cookie;

  bool _disposed = false;
  int _mutationSeq = 0;
  int _validateSeq = 0;
  CancelToken? _validateCancel;

  AdminContentPhase phase = AdminContentPhase.idle;
  String? message;

  /// 验证进行中：总数与已回源结果（仅授权来源；按到达顺序）。
  int validateTotal = 0;
  final List<AdminValidateSourceResult> validateResults =
      <AdminValidateSourceResult>[];

  /// 验证是否正常完成（complete 事件到达）。中断= false。
  bool get validateCompleted => _validateCompleted;
  bool _validateCompleted = false;

  int get mutationRevision => _mutationSeq;

  AdminConfigSnapshot? get snapshot => parent.snapshot;

  bool get canManageSources => snapshot?.sources != null;
  bool get canManageCategories => snapshot?.categories != null;
  bool get canManageLives => snapshot?.lives != null;

  void _start() {
    phase = AdminContentPhase.working;
    message = null;
    notifyListeners();
  }

  void _done(String text) {
    phase = AdminContentPhase.done;
    message = text;
    _mutationSeq++;
    notifyListeners();
  }

  void _fail(Object error) {
    phase = AdminContentPhase.error;
    message = error is ApiException ? error.message : '操作失败：$error';
    notifyListeners();
  }

  void clearMessage() {
    if (phase == AdminContentPhase.done || phase == AdminContentPhase.error) {
      phase = AdminContentPhase.idle;
      message = null;
      notifyListeners();
    }
  }

  /// 批删对象列表（确认对话框展示；文件源不可删，仅列手工源）。
  List<String> deletableKeysOf(Iterable<String> keys) {
    final sources = snapshot?.sources ?? const <AdminSourceEntry>[];
    final fromFile = sources
        .where((entry) => keys.contains(entry.key) && entry.fromConfigFile)
        .map((entry) => entry.key)
        .toList();
    return fromFile;
  }

  AdminSourceEntry? _source(AdminConfigSnapshot data, String key) =>
      data.sources?.where((entry) => entry.key == key).firstOrNull;
  AdminCategoryEntry? _category(
    AdminConfigSnapshot data,
    String query,
    String type,
  ) => data.categories
      ?.where((entry) => entry.query == query && entry.type == type)
      .firstOrNull;
  AdminLiveEntry? _live(AdminConfigSnapshot data, String key) =>
      data.lives?.where((entry) => entry.key == key).firstOrNull;

  bool _sameOrder(Iterable<String>? actual, List<String> expected) {
    if (actual == null) return false;
    final ordered = actual.where(expected.contains).toList();
    if (ordered.length != expected.length) return false;
    return Iterable<int>.generate(expected.length)
        .every((i) => ordered[i] == expected[i]);
  }

  Future<bool> _submit(
    Future<void> Function(String version) action,
    String successText, {
    required bool allowed,
    required bool Function(AdminConfigSnapshot data) verify,
  }) async {
    if (phase == AdminContentPhase.working || _disposed) return false;
    if (!allowed || snapshot == null) {
      _fail(
        const ApiException(
          kind: ApiFailureKind.http,
          status: 403,
          message: '权限不足：该操作需要对应模块授权',
        ),
      );
      return false;
    }
    _start();
    try {
      await action(snapshot?.version ?? '');
      if (_disposed) return false;
      await parent.reload();
      if (_disposed) return false;
      final reloaded = snapshot;
      if (reloaded == null || !verify(reloaded)) {
        _fail(
          const ApiException(
            kind: ApiFailureKind.parse,
            message: '已提交，但回读与本次操作不一致',
          ),
        );
        return false;
      }
      _done(successText);
      return true;
    } on ApiException catch (error) {
      if (_disposed) return false;
      if (error.status == 409) {
        _fail(
          const ApiException(
            kind: ApiFailureKind.http,
            status: 409,
            message: '配置已被他人修改，请刷新后重试',
          ),
        );
      } else if (error.isForbidden) {
        _fail(
          const ApiException(
            kind: ApiFailureKind.http,
            status: 403,
            message: '权限不足：该操作需要对应模块授权',
          ),
        );
      } else {
        _fail(error);
      }
      return false;
    } on Object catch (error) {
      if (_disposed) return false;
      _fail(error);
      return false;
    }
  }

  // ---------------- 模块 06：视频源 ----------------

  Future<bool> addSource(
    String key,
    String name,
    String api, {
    String? detail,
  }) => _submit(
    (version) => parent.api.manageSource(
      AdminSourceCommand(
        action: AdminSourceAction.add,
        key: key,
        name: name,
        api: api,
        detail: detail,
      ),
      version,
      _cookie(),
    ),
    '视频源「$name」已添加',
    allowed: canManageSources,
    verify: (data) {
      final entry = _source(data, key);
      return entry?.name == name &&
          entry?.api == api &&
          (entry?.detail ?? '') == (detail ?? '');
    },
  );

  Future<bool> setSourceEnabled(String key, bool enabled) => _submit(
    (version) => parent.api.manageSource(
      AdminSourceCommand(
        action: enabled ? AdminSourceAction.enable : AdminSourceAction.disable,
        key: key,
      ),
      version,
      _cookie(),
    ),
    enabled ? '已启用「$key」' : '已停用「$key」',
    allowed: canManageSources,
    verify: (data) => _source(data, key)?.disabled == !enabled,
  );

  /// 删除单个视频源；[keys] 含文件源时客户端直接拒绝（后端同样拒绝）。
  Future<bool> deleteSources(List<String> keys) {
    final blocked = deletableKeysOf(keys);
    if (blocked.isNotEmpty) {
      phase = AdminContentPhase.error;
      message = '文件来源不可删除：${blocked.join('、')}';
      notifyListeners();
      return Future.value(false);
    }
    final command = keys.length == 1
        ? AdminSourceCommand(action: AdminSourceAction.delete, key: keys.single)
        : AdminSourceCommand(action: AdminSourceAction.batchDelete, keys: keys);
    return _submit(
      (version) => parent.api.manageSource(command, version, _cookie()),
      '已删除 ${keys.length} 个视频源',
      allowed: canManageSources,
      verify: (data) =>
          data.sources != null &&
          keys.every((key) => _source(data, key) == null),
    );
  }

  Future<bool> batchSetEnabled(List<String> keys, bool enabled) => _submit(
    (version) => parent.api.manageSource(
      AdminSourceCommand(
        action: enabled
            ? AdminSourceAction.batchEnable
            : AdminSourceAction.batchDisable,
        keys: keys,
      ),
      version,
      _cookie(),
    ),
    '已${enabled ? '启用' : '停用'} ${keys.length} 个视频源',
    allowed: canManageSources,
    verify: (data) =>
        keys.every((key) => _source(data, key)?.disabled == !enabled),
  );

  Future<bool> sortSources(List<String> order) => _submit(
    (version) => parent.api.manageSource(
      AdminSourceCommand(action: AdminSourceAction.sort, order: order),
      version,
      _cookie(),
    ),
    '视频源排序已保存',
    allowed: canManageSources,
    verify: (data) =>
        _sameOrder(data.sources?.map((entry) => entry.key), order),
  );

  // ---------------- 模块 07：分类 ----------------

  Future<bool> addCategory(String name, String type, String query) => _submit(
    (version) => parent.api.manageCategory(
      AdminCategoryCommand(
        action: AdminCategoryAction.add,
        name: name,
        type: type,
        query: query,
      ),
      version,
      _cookie(),
    ),
    '分类「$name」已添加',
    allowed: canManageCategories,
    verify: (data) => _category(data, query, type)?.label == name,
  );

  Future<bool> setCategoryEnabled(String query, String type, bool enabled) =>
      _submit(
        (version) => parent.api.manageCategory(
          AdminCategoryCommand(
            action: enabled
                ? AdminCategoryAction.enable
                : AdminCategoryAction.disable,
            query: query,
            type: type,
          ),
          version,
          _cookie(),
        ),
        enabled ? '已启用分类' : '已停用分类',
        allowed: canManageCategories,
        verify: (data) => _category(data, query, type)?.disabled == !enabled,
      );

  Future<bool> deleteCategory(String query, String type) => _submit(
    (version) => parent.api.manageCategory(
      AdminCategoryCommand(
        action: AdminCategoryAction.delete,
        query: query,
        type: type,
      ),
      version,
      _cookie(),
    ),
    '分类已删除',
    allowed: canManageCategories,
    verify: (data) =>
        data.categories != null && _category(data, query, type) == null,
  );

  Future<bool> sortCategories(List<String> order) => _submit(
    (version) => parent.api.manageCategory(
      AdminCategoryCommand(action: AdminCategoryAction.sort, order: order),
      version,
      _cookie(),
    ),
    '分类排序已保存',
    allowed: canManageCategories,
    verify: (data) =>
        _sameOrder(data.categories?.map((entry) => entry.sortKey), order),
  );

  // ---------------- 模块 08：直播源 ----------------

  Future<bool> saveLive({
    required bool isNew,
    required String key,
    required String name,
    required String url,
    String? ua,
    String? epg,
  }) => _submit(
    (version) => parent.api.manageLive(
      AdminLiveCommand(
        action: isNew ? AdminLiveAction.add : AdminLiveAction.edit,
        key: key,
        name: name,
        url: url,
        ua: ua,
        epg: epg,
      ),
      version,
      _cookie(),
    ),
    isNew ? '直播源「$name」已添加' : '直播源「$name」已更新',
    allowed: canManageLives,
    verify: (data) {
      final entry = _live(data, key);
      return entry?.name == name &&
          entry?.url == url &&
          (entry?.ua ?? '') == (ua ?? '') &&
          (entry?.epg ?? '') == (epg ?? '');
    },
  );

  Future<bool> deleteLive(String key) => _submit(
    (version) => parent.api.manageLive(
      AdminLiveCommand(action: AdminLiveAction.delete, key: key),
      version,
      _cookie(),
    ),
    '直播源「$key」已删除',
    allowed: canManageLives,
    verify: (data) => data.lives != null && _live(data, key) == null,
  );

  Future<bool> setLiveEnabled(String key, bool enabled) => _submit(
    (version) => parent.api.manageLive(
      AdminLiveCommand(
        action: enabled ? AdminLiveAction.enable : AdminLiveAction.disable,
        key: key,
      ),
      version,
      _cookie(),
    ),
    enabled ? '已启用直播源' : '已停用直播源',
    allowed: canManageLives,
    verify: (data) => _live(data, key)?.disabled == !enabled,
  );

  Future<bool> sortLives(List<String> order) => _submit(
    (version) => parent.api.manageLive(
      AdminLiveCommand(action: AdminLiveAction.sort, order: order),
      version,
      _cookie(),
    ),
    '直播源排序已保存',
    allowed: canManageLives,
    verify: (data) => _sameOrder(data.lives?.map((entry) => entry.key), order),
  );

  /// 刷新全部启用直播源并回读：成功后快照 channelNumber 为最新值，
  /// 失败源在后端记 0（回读可见），不区分「无频道」与「刷新失败」细节。
  Future<bool> refreshLives() => _submit(
    (version) => parent.api.refreshLive(version, _cookie()),
    '直播源刷新完成，频道数已回读',
    allowed: canManageLives,
    verify: (data) => data.lives != null,
  );

  // ---------------- 模块 06：逐源验证（SSE） ----------------

  /// 开始验证：先取消进行中的旧验证（validateSeq 竞态守卫）。
  /// 收到 complete 才置 [validateCompleted]；取消/异常中断保持 false。
  void startValidate(String query) {
    final trimmed = query.trim();
    if (trimmed.isEmpty) {
      phase = AdminContentPhase.error;
      message = '搜索关键词不能为空';
      notifyListeners();
      return;
    }
    _validateCancel?.cancel();
    final token = CancelToken();
    _validateCancel = token;
    final seq = ++_validateSeq;
    validateTotal = 0;
    validateResults
      ..clear()
      ..addAll(
        snapshot?.sources?.map(
              (entry) =>
                  AdminValidateSourceResult(source: entry.key, valid: false),
            ) ??
            const <AdminValidateSourceResult>[],
      );
    _validateCompleted = false;
    phase = AdminContentPhase.validating;
    message = null;
    notifyListeners();

    unawaited(() async {
      try {
        await for (final event in parent.api.validateSourceEvents(
          trimmed,
          _cookie(),
          cancelToken: token,
        )) {
          if (_disposed || seq != _validateSeq) return;
          switch (event) {
            case AdminValidateStart(:final totalSources):
              validateTotal = totalSources;
            case AdminValidateSourceResult(:final source):
              final index = validateResults.indexWhere(
                (r) => r.source == source,
              );
              if (index >= 0) validateResults[index] = event;
            case AdminValidateComplete():
              _validateCompleted = true;
            case AdminValidateUnknown():
              break;
          }
          notifyListeners();
        }
        if (_disposed || seq != _validateSeq) return;
        if (!_validateCompleted) {
          // 流结束但没收到 complete：中断，不得报告全部完成。
          phase = AdminContentPhase.error;
          message = '验证已中断，未完成全部来源检查';
          notifyListeners();
          return;
        }
        final validCount = validateResults.where((r) => r.valid).length;
        phase = AdminContentPhase.done;
        message = '验证完成：${validateResults.length} 个来源，$validCount 个有效结果';
        notifyListeners();
      } on ApiException catch (error) {
        if (_disposed || seq != _validateSeq) return;
        if (error.kind == ApiFailureKind.cancelled) return;
        phase = AdminContentPhase.error;
        message = '验证失败：${error.message}';
        notifyListeners();
      } on Object catch (error) {
        if (_disposed || seq != _validateSeq) return;
        phase = AdminContentPhase.error;
        message = '验证已中断：$error';
        notifyListeners();
      }
    }());
  }

  /// 取消当前验证（允许取消；中断不报告完成）。
  void cancelValidate() {
    _validateCancel?.cancel();
    if (phase == AdminContentPhase.validating) {
      phase = AdminContentPhase.error;
      message = '验证已中断，未完成全部来源检查';
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _validateCancel?.cancel();
    _disposed = true;
    super.dispose();
  }
}

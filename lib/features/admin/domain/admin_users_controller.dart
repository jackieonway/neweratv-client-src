import 'dart:async';

import 'package:flutter/widgets.dart';

import '../../../core/network/api_failure.dart';
import '../../session/models/session_snapshot.dart';
import '../domain/admin_controller.dart';
import '../data/admin_models.dart';

enum AdminUserPhase { idle, working, done, error }

/// 模块 04/05/09：用户、用户组与管理员模块权限控制器。
///
/// - 全部写操作走 `POST /api/admin/user` / `POST /api/admin/permissions`，
///   携带 `X-Config-Version`；409 冲突与 412 缺版本按契约透传提示。
/// - 每次成功写操作后回读父快照刷新列表；[mutationRevision] 自增，
///   UI 监听该值变化关闭旧编辑面板并失效相关缓存（撤权验收）。
/// - 敏感操作（封禁/重置密码/删除/撤管理员/删组）由 UI 层列出对象与
///   影响并确认后才调用，控制器不做二次确认。
class AdminUsersController extends ChangeNotifier {
  AdminUsersController({
    required this.parent,
    required String? Function() cookieResolver,
  }) : _cookie = cookieResolver;

  final AdminController parent;
  final String? Function() _cookie;

  bool _disposed = false;
  int _mutationSeq = 0;

  AdminUserPhase phase = AdminUserPhase.idle;
  String? message;

  /// 每次成功写操作自增；UI 据此关闭旧面板/失效缓存。
  int get mutationRevision => _mutationSeq;

  AdminConfigSnapshot? get snapshot => parent.snapshot;

  bool get isOwner => snapshot?.role == UserRole.owner;

  bool get canManageUsers => snapshot?.users != null;

  bool get canManageGroups => snapshot?.groups != null;

  /// 模块 09 仅站长（后端强制，客户端先行隐藏）。
  bool get canManagePermissions => isOwner;

  void _start() {
    phase = AdminUserPhase.working;
    message = null;
    notifyListeners();
  }

  void _done(String text) {
    phase = AdminUserPhase.done;
    message = text;
    _mutationSeq++;
    notifyListeners();
  }

  void _fail(Object error) {
    phase = AdminUserPhase.error;
    message = error is ApiException ? error.message : '操作失败：$error';
    notifyListeners();
  }

  void clearMessage() {
    if (phase == AdminUserPhase.done || phase == AdminUserPhase.error) {
      phase = AdminUserPhase.idle;
      message = null;
      notifyListeners();
    }
  }

  /// 通用写操作：提交 → 回读刷新。返回是否成功。
  Future<bool> _submit(AdminUserCommand command, String successText) async {
    if (phase == AdminUserPhase.working) return false;
    _start();
    try {
      final tabs = switch (command.action) {
        AdminUserAction.userGroup => {AdminTabKey.groups, AdminTabKey.sources},
        AdminUserAction.updateUserApis => {
          AdminTabKey.users,
          AdminTabKey.sources,
          if (command.userGroups != null) AdminTabKey.groups,
        },
        AdminUserAction.updateUserGroups => {
          AdminTabKey.users,
          AdminTabKey.groups,
        },
        AdminUserAction.add when command.userGroup?.isNotEmpty == true => {
          AdminTabKey.users,
          AdminTabKey.groups,
        },
        _ => {AdminTabKey.users},
      };
      final ownerOnly = const {
        AdminUserAction.setAdmin,
        AdminUserAction.cancelAdmin,
        AdminUserAction.batchUpdateUserGroups,
      }.contains(command.action);
      final version = await parent.verifyWriteAccess(
        tabs,
        ownerOnly: ownerOnly,
      );
      if (_disposed) return false;
      await parent.api.manageUser(command, version, _cookie());
      await parent.reload();
      if (_disposed) return false;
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
            message: '权限不足：该操作需要站长或对应模块授权',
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

  // ---------------- 模块 04：用户管理 ----------------

  Future<bool> addUser(String username, String password, {String? group}) {
    final name = username.trim();
    return _submit(
      AdminUserCommand(
        action: AdminUserAction.add,
        targetUsername: name,
        targetPassword: password,
        userGroup: group,
      ),
      '用户「$name」已创建',
    );
  }

  Future<bool> banUser(String username) => _submit(
    AdminUserCommand(action: AdminUserAction.ban, targetUsername: username),
    '已封禁「$username」并注销其会话',
  );

  Future<bool> unbanUser(String username) => _submit(
    AdminUserCommand(action: AdminUserAction.unban, targetUsername: username),
    '已解除「$username」的封禁',
  );

  Future<bool> setAdmin(String username) => _submit(
    AdminUserCommand(
      action: AdminUserAction.setAdmin,
      targetUsername: username,
    ),
    '已授予「$username」管理员角色',
  );

  Future<bool> cancelAdmin(String username) => _submit(
    AdminUserCommand(
      action: AdminUserAction.cancelAdmin,
      targetUsername: username,
    ),
    '已撤销「$username」的管理员角色',
  );

  Future<bool> resetPassword(String username, String password) => _submit(
    AdminUserCommand(
      action: AdminUserAction.changePassword,
      targetUsername: username,
      targetPassword: password,
    ),
    '已重置「$username」的密码并注销其会话',
  );

  Future<bool> deleteUser(String username) => _submit(
    AdminUserCommand(
      action: AdminUserAction.deleteUser,
      targetUsername: username,
    ),
    '已删除「$username」',
  );

  /// 片源访问权（模块 04 的 enabledApis）：
  /// [keys] 空列表 = 后端清空（改取所属组并集），非空 = 个人明确授权优先。
  Future<bool> updateUserApis(String username, List<String> keys) => _submit(
    AdminUserCommand(
      action: AdminUserAction.updateUserApis,
      targetUsername: username,
      enabledApis: keys,
    ),
    '已更新「$username」的片源访问权',
  );

  Future<bool> updateUserGroups(String username, List<String> groups) =>
      _submit(
        AdminUserCommand(
          action: AdminUserAction.updateUserGroups,
          targetUsername: username,
          userGroups: groups,
        ),
        '已更新「$username」所属的用户组',
      );

  Future<bool> batchUpdateUserGroups(
    List<String> usernames,
    List<String> groups,
  ) => _submit(
    AdminUserCommand(
      action: AdminUserAction.batchUpdateUserGroups,
      usernames: usernames,
      userGroups: groups,
    ),
    '已更新 ${usernames.length} 个账号所属的用户组',
  );

  // ---------------- 模块 05：用户组管理 ----------------

  Future<bool> saveGroup(
    AdminGroupAction groupAction,
    String name,
    List<String> enabledApis,
  ) => _submit(
    AdminUserCommand(
      action: AdminUserAction.userGroup,
      groupAction: groupAction,
      groupName: name,
      enabledApis: enabledApis,
    ),
    groupAction == AdminGroupAction.add
        ? '用户组「$name」已创建'
        : groupAction == AdminGroupAction.edit
        ? '用户组「$name」已更新'
        : '用户组「$name」已删除',
  );

  /// 删除组影响的成员数（确认对话框展示用）。
  int groupMemberCount(String group) =>
      snapshot?.users
          ?.where((user) => user.tags?.contains(group) ?? false)
          .length ??
      0;

  // ---------------- 模块 09：管理员模块权限（仅站长） ----------------

  /// 保存后台模块权限矩阵（`POST /api/admin/permissions`）。
  /// 成功后回读刷新；撤权导致 [AdminController.visibleTabs] 收缩时
  /// 由外壳关闭旧面板并失效相关缓存。
  Future<bool> savePermissions(
    List<String> permissions, {
    String? confirmedVersion,
  }) async {
    if (phase == AdminUserPhase.working) return false;
    _start();
    try {
      final version = await parent.verifyWriteAccess(
        {AdminTabKey.roles},
        ownerOnly: true,
        confirmedVersion: confirmedVersion,
      );
      if (_disposed) return false;
      await parent.api.savePermissions(permissions, version, _cookie());
      await parent.reload();
      if (_disposed) return false;
      _done('管理员权限已更新');
      return true;
    } on ApiException catch (error) {
      if (_disposed) return false;
      _fail(
        error.status == 409
            ? const ApiException(
                kind: ApiFailureKind.http,
                status: 409,
                message: '配置已被他人修改，请刷新后重试',
              )
            : error,
      );
      return false;
    } on Object catch (error) {
      if (_disposed) return false;
      _fail(error);
      return false;
    }
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

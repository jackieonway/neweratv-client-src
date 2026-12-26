import 'dart:async';
import 'dart:convert';

import 'package:flutter/widgets.dart';

import '../../../core/network/api_failure.dart';
import '../../session/models/session_snapshot.dart';
import '../data/admin_api.dart';
import 'admin_controller.dart';

// 配置文件可能被后端重新排版；对象键序不参与确认，数组顺序仍保留。
bool _sameConfig(String? actual, String expected) {
  if (actual == null) return false;
  if (expected.trim().isEmpty) return actual.trim().isEmpty;
  Object? canonical(Object? value) {
    if (value is Map<String, dynamic>) {
      final keys = value.keys.toList()..sort();
      return {for (final key in keys) key: canonical(value[key])};
    }
    if (value is List) return value.map(canonical).toList();
    return value;
  }

  try {
    return jsonEncode(canonical(jsonDecode(actual))) ==
        jsonEncode(canonical(jsonDecode(expected)));
  } on FormatException {
    return false;
  }
}

/// 模块 02 配置订阅控制器。
/// 契约：仅改自动更新时省略 configFile（不带文件内容）；
/// 首次绑定、地址变化或空源恢复先拉取；拉取/校验失败保留旧值；
/// 取消确认则完全不写入。
class AdminSubscriptionController extends ChangeNotifier {
  AdminSubscriptionController({
    required this.api,
    required this.parent,
    required String? Function() cookieResolver,
  }) : _cookie = cookieResolver {
    final subscription = parent.snapshot?.subscription;
    _url = subscription?.url ?? '';
    _autoUpdate = subscription?.autoUpdate ?? false;
  }

  final AdminApi api;
  final AdminController parent;
  final String? Function() _cookie;

  String _url = '';
  bool _autoUpdate = false;
  String _fetchedContent = '';
  bool _fetching = false;
  bool _busy = false;
  String? _message;
  bool _disposed = false;

  String get url => _url;
  bool get autoUpdate => _autoUpdate;
  String get fetchedContent => _fetchedContent;
  bool get fetching => _fetching;
  bool get busy => _busy;
  String? get message => _message;

  /// 是否为站长（非站长只读展示）。
  bool get isOwner => parent.snapshot?.role == UserRole.owner;

  /// 当前订阅地址（服务器值）。
  String get savedUrl => parent.snapshot?.subscription?.url ?? '';

  /// 当前是否有来源（决定地址变化时是否需要先拉取）。
  bool get hasSources => parent.snapshot?.hasSources ?? false;

  /// 拉取预览：地址 + 已拉取内容。
  bool get hasPreview =>
      _url.trim().isNotEmpty && _fetchedContent.trim().isNotEmpty;

  /// 首次绑定、切换地址或当前无源时，保存需先拉取。
  bool get needsFetch =>
      _url.trim().isNotEmpty &&
      !hasPreview &&
      (_url.trim() != savedUrl || !hasSources);

  void setUrl(String value) {
    _url = value;
    _fetchedContent = '';
    _message = null;
    if (value.trim().isEmpty) _autoUpdate = false;
    notifyListeners();
  }

  void setAutoUpdate(bool value) {
    _autoUpdate = value;
    notifyListeners();
  }

  /// 编辑拉取预览内容（保存时以编辑后内容为准）。
  void setFetchedContent(String value) {
    _fetchedContent = value;
    notifyListeners();
  }

  /// 拉取配置预览；失败保留旧值并提示。
  Future<void> fetch() async {
    final address = _url.trim();
    if (address.isEmpty || _fetching || _busy) return;
    _fetching = true;
    _fetchedContent = '';
    _message = '拉取中...';
    notifyListeners();
    try {
      final content = await api.fetchSubscription(address, _cookie());
      if (_disposed) return;
      _fetchedContent = content;
      _message = '配置拉取成功，点击「保存订阅设置」后生效';
    } on ApiException catch (error) {
      if (_disposed) return;
      _message = error.message;
    } on Object catch (_) {
      if (_disposed) return;
      _message = '拉取配置失败';
    } finally {
      _fetching = false;
      if (!_disposed) notifyListeners();
    }
  }

  /// 保存订阅设置（UI 确认后调用）。
  /// [confirmed] 由弹窗触发；未确认时绝不写入。
  Future<void> save() async {
    if (_busy || !isOwner) return;
    if (_autoUpdate && _url.trim().isEmpty) {
      _message = '开启自动更新需要订阅地址';
      notifyListeners();
      return;
    }
    _busy = true;
    _message = null;
    notifyListeners();
    var submittedToServer = false;
    try {
      // 首次绑定、切换地址或清空后重新启用：先拉取再保存。
      if (needsFetch) {
        final String content;
        try {
          content = await api.fetchSubscription(_url.trim(), _cookie());
        } on Object {
          // 拉取失败：保留旧订阅设置，不发起写入。
          if (_disposed) return;
          _busy = false;
          _message = '未拉取到有效配置，订阅设置未保存';
          notifyListeners();
          return;
        }
        if (_disposed) return;
        _fetchedContent = content;
      }
      final preview = _fetchedContent.trim().isNotEmpty
          ? _fetchedContent
          : null;
      if (needsFetch && preview == null) {
        if (_disposed) return;
        _busy = false;
        _message = '未拉取到有效配置，订阅设置未保存';
        notifyListeners();
        return;
      }
      final address = _url.trim();
      final autoUpdate = address.isNotEmpty && _autoUpdate;
      await api.saveConfigFile(
        // 仅改自动更新/空地址时省略 configFile 键（不带文件内容）。
        configFile: preview,
        subscriptionUrl: address,
        autoUpdate: autoUpdate,
        version: parent.snapshot!.version,
        cookie: _cookie(),
      );
      if (_disposed) return;
      submittedToServer = true;
      await parent.reload();
      if (_disposed) return;
      final readBack = parent.snapshot;
      final subscription = readBack?.subscription;
      if (subscription == null ||
          subscription.url != address ||
          subscription.autoUpdate != autoUpdate ||
          (preview != null && !_sameConfig(readBack?.configFile, preview))) {
        _message = '已提交，但回读与本次提交不一致，已保留草稿';
        return;
      }
      _fetchedContent = '';
      _message = '订阅设置已保存';
      _url = subscription.url;
      _autoUpdate = subscription.autoUpdate;
    } on ApiException catch (error) {
      if (_disposed) return;
      _message = submittedToServer
          ? '已提交，但未能回读确认，已保留草稿'
          : error.status == 409
          ? '配置已变化，请保留草稿并刷新合并'
          : error.message;
    } on Object {
      if (_disposed) return;
      _message = submittedToServer ? '已提交，但未能回读确认，已保留草稿' : '未能确认订阅设置保存，已保留草稿';
    } finally {
      _busy = false;
      if (!_disposed) notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

/// 模块 03 配置文件控制器。
/// 区分「保存内容」与「显式清空（空串）」；取消不写入；
/// 校验失败（非 JSON）保留旧值；清空提示含手工源与自动更新影响。
class AdminConfigFileController extends ChangeNotifier {
  AdminConfigFileController({
    required this.api,
    required this.parent,
    required String? Function() cookieResolver,
  }) : _cookie = cookieResolver {
    _text = parent.snapshot?.configFile ?? '';
  }

  final AdminApi api;
  final AdminController parent;
  final String? Function() _cookie;

  String _text = '';
  bool _busy = false;
  String? _message;
  bool _disposed = false;

  String get text => _text;
  bool get busy => _busy;
  String? get message => _message;
  bool get isOwner => parent.snapshot?.role == UserRole.owner;

  void setText(String value) {
    _text = value;
    _message = null;
    notifyListeners();
  }

  /// 本地 JSON 语法预校验（服务器同样校验）。
  String? validate() {
    final trimmed = _text.trim();
    if (trimmed.isEmpty) return null; // 空串 = 显式清空，走清空确认。
    try {
      final decoded = const JsonDecoder().convert(trimmed);
      if (decoded is! Map<String, dynamic>) return '配置文件格式错误，请检查 JSON 语法';
      return null;
    } on FormatException {
      return '配置文件格式错误，请检查 JSON 语法';
    }
  }

  /// 保存配置文件内容（UI 确认后调用）。[clear] = 显式空串清空。
  Future<void> save({required bool clear}) async {
    if (_busy || !isOwner) return;
    _message = null;
    if (!clear) {
      final invalid = validate();
      if (invalid != null) {
        _message = invalid;
        notifyListeners();
        return;
      }
    }
    _busy = true;
    notifyListeners();
    final submitted = clear ? '' : _text;
    var submittedToServer = false;
    try {
      await api.saveConfigFile(
        configFile: submitted,
        subscriptionUrl: parent.snapshot?.subscription?.url ?? '',
        autoUpdate: parent.snapshot?.subscription?.autoUpdate ?? false,
        lastCheckTime: parent.snapshot?.subscription?.lastCheck,
        version: parent.snapshot!.version,
        cookie: _cookie(),
      );
      if (_disposed) return;
      submittedToServer = true;
      await parent.reload();
      if (_disposed) return;
      final readBack = parent.snapshot;
      if (!_sameConfig(readBack?.configFile, submitted) ||
          (clear &&
              (readBack?.sources?.isNotEmpty != false ||
                  readBack?.lives?.isNotEmpty != false ||
                  readBack?.categories?.any((entry) => entry.fromConfigFile) !=
                      false))) {
        _message = '已提交，但回读与本次提交不一致，已保留草稿';
        return;
      }
      _text = readBack!.configFile!;
      _message = clear ? '配置已清空，来源已移除' : '配置文件已更新';
    } on ApiException catch (error) {
      if (_disposed) return;
      // 校验/冲突失败：保留旧值。
      _message = submittedToServer
          ? '已提交，但未能回读确认，已保留草稿'
          : error.status == 409
          ? '配置已变化，请保留草稿并刷新合并'
          : error.message;
    } on Object {
      if (_disposed) return;
      _message = submittedToServer ? '已提交，但未能回读确认，已保留草稿' : '未能确认配置文件保存，已保留草稿';
    } finally {
      _busy = false;
      if (!_disposed) notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

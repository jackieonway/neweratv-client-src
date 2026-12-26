import 'dart:async';

import 'package:flutter/material.dart';

import '../../../core/theme/player_v2.dart';
import '../../../core/widgets/dawn_layout.dart';

import '../../../core/network/api_transport.dart';
import '../../../core/widgets/state_views.dart';
import 'device_sessions_api.dart';

class DeviceSessionsPage extends StatefulWidget {
  const DeviceSessionsPage({
    super.key,
    required this.api,
    required this.scope,
    required this.cookie,
    required this.logout,
  });

  final DeviceSessionsApi api;
  final Listenable scope;

  /// 仅在原站点、原账号会话仍有效时提供 Cookie。
  final String? Function() cookie;
  final Future<void> Function() logout;

  @override
  State<DeviceSessionsPage> createState() => _DeviceSessionsPageState();
}

class _DeviceSessionsPageState extends State<DeviceSessionsPage> {
  CancelToken? _request;
  final _entries = <AccountDeviceSession>[];
  int _page = 0;
  bool _hasMore = false;
  bool _busy = true;
  bool _invalid = false;
  bool _confirming = false;
  String? _message;
  bool _unsupported = false;

  @override
  void initState() {
    super.initState();
    widget.scope.addListener(_scopeChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_load());
    });
  }

  @override
  void dispose() {
    widget.scope.removeListener(_scopeChanged);
    _request?.cancel();
    super.dispose();
  }

  void _scopeChanged() {
    if (widget.cookie() != null || _invalid || !mounted) return;
    _request?.cancel();
    setState(() {
      _invalid = true;
      _busy = false;
      _entries.clear();
      _message = '登录状态已变化，请返回后重新登录。';
    });
  }

  bool _accept(CancelToken request) =>
      mounted &&
      !_invalid &&
      !request.isCancelled &&
      identical(_request, request) &&
      widget.cookie() != null;

  String _failure(Object error, {bool list = false}) => switch (error) {
    DeviceSessionsFailure(status: 401) => '会话已过期，请重新登录。',
    DeviceSessionsFailure(status: 403) => '当前账号没有操作权限。',
    DeviceSessionsFailure(status: 404) when list => '当前站点不支持登录设备管理。',
    DeviceSessionsFailure(status: 404) => '此设备已不存在或已退出，请刷新列表。',
    DeviceSessionsFailure(status: 429) => '操作过于频繁，请稍后再试。',
    _ => list ? '无法读取登录设备，请重试。' : '无法确认操作结果，请刷新列表后再试。',
  };

  Future<void> _load({bool next = false, bool afterMutation = false}) async {
    final cookie = widget.cookie();
    if (cookie == null || _invalid) {
      _scopeChanged();
      return;
    }
    _request?.cancel();
    final request = _request = CancelToken();
    final page = next ? _page + 1 : 1;
    setState(() {
      _busy = true;
      _message = null;
      _unsupported = false;
      if (!next) {
        _entries.clear();
        _page = 0;
        _hasMore = false;
      }
    });
    try {
      final result = await widget.api.list(cookie, request, page: page);
      if (!_accept(request)) return;
      setState(() {
        final ids = _entries
            .map((entry) => entry.id)
            .where((id) => id.isNotEmpty)
            .toSet();
        _entries.addAll(
          result.entries.where(
            (entry) => entry.id.isEmpty || ids.add(entry.id),
          ),
        );
        _page = page;
        _hasMore = result.hasMore;
        _busy = false;
      });
    } on Object catch (error) {
      if (!_accept(request)) return;
      setState(() {
        _unsupported = error is DeviceSessionsFailure && error.status == 404;
        _message = afterMutation
            ? '设备操作已提交，但列表未能刷新。'
            : _failure(error, list: true);
        _busy = false;
      });
    }
  }

  Future<void> _operate({
    AccountDeviceSession? device,
    bool logout = false,
  }) async {
    if (_busy ||
        _confirming ||
        _invalid ||
        _message != null ||
        widget.cookie() == null) {
      return;
    }
    _confirming = true;
    final title = logout
        ? '退出当前设备？'
        : device == null
        ? '退出其他设备？'
        : '退出此设备？';
    final others = _entries
        .where((e) => !e.current && e.status == 'active')
        .length;
    final confirmed = await confirmAction(
      context,
      title,
      logout
          ? '当前设备需要重新登录。'
          : device == null
          ? (_hasMore
                ? '所有其他设备需要重新登录，当前设备保持登录。'
                : '其他 $others 台设备需要重新登录，当前设备保持登录。')
          : '${device.device} · ${device.client} 将需要重新登录。',
      '确认退出',
    );
    _confirming = false;
    if (!mounted || _invalid || _busy || confirmed != true) return;
    final cookie = widget.cookie();
    if (cookie == null) return;
    if (logout) {
      setState(() => _busy = true);
      await widget.logout();
      if (!mounted) return;
      if (_invalid || widget.cookie() == null) {
        Navigator.of(context).pop();
      } else {
        setState(() {
          _busy = false;
          _message = '未能退出当前设备，请重试。';
        });
      }
      return;
    }
    setState(() => _busy = true);
    final request = _request = CancelToken();
    try {
      if (device == null) {
        await widget.api.revokeOthers(cookie, request);
      } else {
        await widget.api.revoke(cookie, request, device);
      }
      if (_accept(request)) await _load(afterMutation: true);
    } on Object catch (error) {
      if (!_accept(request)) return;
      setState(() {
        _busy = false;
        _message = _failure(error);
      });
    }
  }

  String _time(BuildContext context, DateTime? date) {
    if (date == null) return '—';
    final local = date.toLocal();
    final localizations = MaterialLocalizations.of(context);
    return '${localizations.formatCompactDate(local)} ${localizations.formatTimeOfDay(TimeOfDay.fromDateTime(local), alwaysUse24HourFormat: true)}';
  }

  @override
  Widget build(BuildContext context) {
    final p = PlayerPalette.of(context);
    final current = _entries.where((e) => e.current).firstOrNull;
    final disabled = _busy || _message != null;
    return Scaffold(
      backgroundColor: p.background,
      body: SafeArea(
        child: DawnPage(
          title: '设备管理',
          back: true,
          action: TextButton(
            onPressed: _busy || _invalid || _unsupported ? null : () => _load(),
            child: const Text('刷新'),
          ),
          children: [
            if (_message != null && _entries.isEmpty)
              (_unsupported || _invalid
                  ? AppEmptyView(title: _message!, icon: Icons.devices_outlined)
                  : AppErrorView(message: _message!, onRetry: () => _load()))
            else if (_busy && _entries.isEmpty)
              const AppLoadingView(label: '正在读取登录设备…')
            else if (_entries.isEmpty)
              const AppEmptyView(title: '暂无登录设备')
            else ...[
              DawnSection(
                '登录设备',
                action: Text(
                  '${_entries.where((e) => e.status == 'active').length} 台有效',
                  style: TextStyle(color: p.muted, fontSize: 12),
                ),
              ),
              if (_message != null) Text(_message!),
              if (_busy) const LinearProgressIndicator(),
              for (final e in _entries)
                Container(
                  margin: const EdgeInsets.only(bottom: 12),
                  padding: const EdgeInsets.fromLTRB(18, 10, 18, 14),
                  decoration: BoxDecoration(
                    color: p.surface,
                    borderRadius: BorderRadius.circular(17),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SizedBox(
                        height: 48,
                        child: Row(
                          children: [
                            Icon(
                              (e.device.contains('电脑') ||
                                      e.device.toLowerCase().contains(
                                        'windows',
                                      ) ||
                                      e.device.toLowerCase().contains('mac'))
                                  ? Icons.desktop_windows_outlined
                                  : Icons.phone_android_outlined,
                              color: p.accent,
                              size: 20,
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                e.device == '未知设备'
                                    ? '${e.device} · ${e.client}'
                                    : e.device,
                                style: TextStyle(
                                  color: p.ink,
                                  fontWeight: FontWeight.bold,
                                  fontSize: 17,
                                ),
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            if (e.current)
                              Text('当前设备', style: TextStyle(color: p.accent))
                            else if (e.canRevoke)
                              OutlinedButton(
                                style: OutlinedButton.styleFrom(
                                  shape: const StadiumBorder(),
                                  backgroundColor: p.surface,
                                  foregroundColor: p.ink,
                                  side: BorderSide(color: p.line),
                                ),
                                onPressed: disabled
                                    ? null
                                    : () => _operate(device: e),
                                child: const Text('退出此设备'),
                              )
                            else
                              Text(switch (e.status) {
                                'expired' => '已过期',
                                'revoked' => '已退出',
                                _ => '状态未知',
                              }),
                          ],
                        ),
                      ),
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              '${e.client}${e.ip.isEmpty ? '' : ' · ${e.ip}'}',
                              style: TextStyle(
                                color: p.muted,
                                height: 1.7,
                                fontSize: 13,
                              ),
                            ),
                          ),
                          if (!e.current && e.status == 'active')
                            Text(
                              '已登录',
                              style: TextStyle(color: p.muted, fontSize: 12),
                            ),
                        ],
                      ),
                      Text(
                        '登录时间　${_time(context, e.created)}',
                        style: TextStyle(
                          color: p.muted,
                          height: 1.7,
                          fontSize: 13,
                        ),
                      ),
                      Text(
                        '最近活跃　${_time(context, e.lastSeen)}',
                        style: TextStyle(
                          color: p.muted,
                          height: 1.7,
                          fontSize: 13,
                        ),
                      ),
                    ],
                  ),
                ),
              if (_hasMore)
                TextButton(
                  onPressed: _busy ? null : () => _load(next: true),
                  child: const Text('加载更多'),
                ),
              Wrap(
                spacing: 8,
                children: [
                  FilledButton(
                    style: dawnAction(),
                    onPressed:
                        disabled ||
                            (!_hasMore && !_entries.any((e) => e.canRevoke))
                        ? null
                        : () => _operate(),
                    child: const Text('退出其他设备'),
                  ),
                  if (current != null)
                    TextButton(
                      style: TextButton.styleFrom(
                        backgroundColor: p.surface,
                        foregroundColor: p.ink,
                        minimumSize: const Size(100, 44),
                      ),
                      onPressed: disabled
                          ? null
                          : () => _operate(device: current, logout: true),
                      child: const Text('退出当前设备'),
                    ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}

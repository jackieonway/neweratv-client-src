import 'dart:async';

import 'package:flutter/material.dart';

abstract interface class ThemeModeStore {
  Future<ThemeMode?> read();
  Future<void> write(ThemeMode mode);
}

/// 应用级主题偏好；不依赖站点或登录状态。
class ThemeModeController extends ChangeNotifier {
  ThemeModeController({this.store, ThemeMode initial = ThemeMode.dark})
    : _mode = initial;

  final ThemeModeStore? store;
  ThemeMode _mode;
  Future<void> _writes = Future<void>.value();
  int _revision = 0;
  bool _disposed = false;

  ThemeMode get mode => _mode;

  Future<void> restore() async {
    final store = this.store;
    if (store == null || _disposed) return;
    final revision = _revision;
    ThemeMode? value;
    try {
      value = await store.read();
    } on Exception {
      return;
    }
    if (_disposed || revision != _revision || value == null || value == _mode) {
      return;
    }
    _mode = value;
    notifyListeners();
  }

  void setMode(ThemeMode mode) {
    if (_disposed) return;
    _revision++;
    final changed = _mode != mode;
    _mode = mode;
    final store = this.store;
    if (store != null) {
      // 串行写入，让较早的慢写入不能覆盖用户最新的选择。
      _writes = _writes.then((_) async {
        try {
          await store.write(mode);
        } on Exception {
          // 磁盘不可写时，当前会话仍使用用户已选择的主题。
        }
      });
      unawaited(_writes);
    }
    if (changed) notifyListeners();
  }

  void toggle() {
    setMode(_mode == ThemeMode.dark ? ThemeMode.light : ThemeMode.dark);
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

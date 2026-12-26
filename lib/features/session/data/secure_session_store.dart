import 'dart:convert';
import 'dart:io';

import 'package:flutter_secure_storage_platform_interface/flutter_secure_storage_platform_interface.dart';

import '../../../core/network/api_failure.dart';
import '../models/session_snapshot.dart';
import 'session_store.dart';

/// 每站独立存取，避免同时刷新两站时覆盖整份会话。
class SecureSessionStore implements SessionStore {
  SecureSessionStore({FlutterSecureStoragePlatform? storage})
    : _storage = storage ?? FlutterSecureStoragePlatform.instance;
  final FlutterSecureStoragePlatform _storage;
  static final _options = {
    'accountName': 'com.github.jackieonway.neweratv.session',
    'accessibility': 'unlocked_this_device',
    'synchronizable': 'false',
    if (Platform.isMacOS) 'usesDataProtectionKeychain': 'false',
  };
  static const _prefix = 'session.';
  static const _site = 'lastSite';

  Future<T> _guard<T>(Future<T> Function() action) async {
    try {
      return await action();
    } on Object {
      throw const ApiException(
        kind: ApiFailureKind.storage,
        message: '无法访问系统安全存储，请解锁设备并允许访问后重新连接。',
      );
    }
  }

  SessionSnapshot _decode(String key, String value) {
    final snapshot = SessionSnapshot.fromJson(
      jsonDecode(value) as Map<String, dynamic>,
    );
    if (key != '$_prefix${snapshot.siteId}') throw const FormatException();
    return snapshot;
  }

  @override
  Future<String?> loadLastSite() =>
      _guard(() => _storage.read(key: _site, options: _options));
  @override
  Future<void> saveLastSite(String baseUrl) => _guard(
    () => _storage.write(key: _site, value: baseUrl, options: _options),
  );
  @override
  Future<Map<String, SessionSnapshot>> loadAll() => _guard(() async {
    final values = await _storage.readAll(options: _options);
    return {
      for (final entry in values.entries)
        if (entry.key.startsWith(_prefix))
          entry.key.substring(_prefix.length): _decode(entry.key, entry.value),
    };
  });
  @override
  Future<SessionSnapshot?> load(String siteId) => _guard(() async {
    final key = '$_prefix$siteId';
    final value = await _storage.read(key: key, options: _options);
    return value == null ? null : _decode(key, value);
  });
  @override
  Future<void> save(SessionSnapshot snapshot) => _guard(
    () => _storage.write(
      key: '$_prefix${snapshot.siteId}',
      value: jsonEncode(snapshot.toJson()),
      options: _options,
    ),
  );
  @override
  Future<void> remove(String siteId) =>
      _guard(() => _storage.delete(key: '$_prefix$siteId', options: _options));
}

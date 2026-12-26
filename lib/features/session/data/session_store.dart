import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

import '../models/session_snapshot.dart';

/// 会话仓储抽象。测试注入内存实现，生产注入文件实现。
abstract class SessionStore {
  Future<String?> loadLastSite();
  Future<void> saveLastSite(String baseUrl);
  Future<Map<String, SessionSnapshot>> loadAll();
  Future<SessionSnapshot?> load(String siteId);
  Future<void> save(SessionSnapshot snapshot);
  Future<void> remove(String siteId);
}

class InMemorySessionStore implements SessionStore {
  final Map<String, SessionSnapshot> _snapshots = <String, SessionSnapshot>{};

  String? _lastSite;

  @override
  Future<String?> loadLastSite() async => _lastSite;

  @override
  Future<void> saveLastSite(String baseUrl) async => _lastSite = baseUrl;

  @override
  Future<Map<String, SessionSnapshot>> loadAll() async =>
      Map<String, SessionSnapshot>.from(_snapshots);

  @override
  Future<SessionSnapshot?> load(String siteId) async => _snapshots[siteId];

  @override
  Future<void> save(SessionSnapshot snapshot) async {
    _snapshots[snapshot.siteId] = snapshot;
  }

  @override
  Future<void> remove(String siteId) async {
    _snapshots.remove(siteId);
  }
}

/// 应用支持目录下的会话文件。首次访问时才解析路径，避免测试环境触发插件调用。
class LazyFileSessionStore implements SessionStore {
  LazyFileSessionStore({this.fileName = 'session_store.json'});

  final String fileName;
  File? _file;

  Future<File> _resolve() async {
    final cached = _file;
    if (cached != null) return cached;
    final directory = await getApplicationSupportDirectory();
    final file = File('${directory.path}${Platform.pathSeparator}$fileName');
    _file = file;
    return file;
  }

  Future<File> _lastSiteFile() async => File('${(await _resolve()).path}.site');

  @override
  Future<String?> loadLastSite() async {
    try {
      final file = await _lastSiteFile();
      return await file.exists() ? await file.readAsString() : null;
    } on Exception {
      return null;
    }
  }

  @override
  Future<void> saveLastSite(String baseUrl) async {
    try {
      final file = await _lastSiteFile();
      await file.parent.create(recursive: true);
      await file.writeAsString(baseUrl);
    } on Exception {
      // 站点地址无法保存时，本次连接仍可继续。
    }
  }

  @override
  Future<Map<String, SessionSnapshot>> loadAll() async {
    try {
      final file = await _resolve();
      if (!file.existsSync()) return <String, SessionSnapshot>{};
      final decoded = jsonDecode(await file.readAsString());
      if (decoded is! Map<String, dynamic>) {
        return <String, SessionSnapshot>{};
      }
      return decoded.map(
        (key, value) => MapEntry<String, SessionSnapshot>(
          key,
          SessionSnapshot.fromJson(Map<String, dynamic>.from(value as Map)),
        ),
      );
    } on Object {
      // 损坏的会话文件不应阻止应用启动，按空会话处理。
      return <String, SessionSnapshot>{};
    }
  }

  @override
  Future<SessionSnapshot?> load(String siteId) async {
    final all = await loadAll();
    return all[siteId];
  }

  @override
  Future<void> save(SessionSnapshot snapshot) async {
    final all = await loadAll();
    all[snapshot.siteId] = snapshot;
    await _write(all);
  }

  @override
  Future<void> remove(String siteId) async {
    final all = await loadAll();
    all.remove(siteId);
    await _write(all);
  }

  Future<void> _write(Map<String, SessionSnapshot> snapshots) async {
    final file = await _resolve();
    await file.parent.create(recursive: true);
    final payload = snapshots.map(
      (key, value) => MapEntry<String, dynamic>(key, value.toJson()),
    );
    await file.writeAsString(jsonEncode(payload));
  }
}

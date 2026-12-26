import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

import 'local_models.dart';
import 'space_mode.dart';

/// 本地空间仓储。与会话仓储物理分离，清空本地空间不会触碰服务器会话。
abstract class LocalRepository {
  Future<LocalSnapshot?> load();
  Future<void> save(LocalSnapshot snapshot);
  Future<void> clear();
  Future<AppSpaceMode> loadMode();
  Future<void> saveMode(AppSpaceMode mode);
}

class InMemoryLocalRepository implements LocalRepository {
  LocalSnapshot? _snapshot;
  AppSpaceMode _mode = AppSpaceMode.server;

  @override
  Future<LocalSnapshot?> load() async => _snapshot;

  @override
  Future<void> save(LocalSnapshot snapshot) async => _snapshot = snapshot;

  @override
  Future<void> clear() async => _snapshot = null;

  @override
  Future<AppSpaceMode> loadMode() async => _mode;

  @override
  Future<void> saveMode(AppSpaceMode mode) async => _mode = mode;
}

/// 应用支持目录下的独立文件。只在真正访问时解析路径。
class LazyFileLocalRepository implements LocalRepository {
  LazyFileLocalRepository({this.fileName = 'local_space.json'});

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

  Future<Map<String, dynamic>> _read() async {
    try {
      final file = await _resolve();
      if (!file.existsSync()) return <String, dynamic>{};
      final decoded = jsonDecode(await file.readAsString());
      return decoded is Map<String, dynamic> ? decoded : <String, dynamic>{};
    } on Object {
      return <String, dynamic>{};
    }
  }

  Future<void> _write(Map<String, dynamic> payload) async {
    final file = await _resolve();
    await file.parent.create(recursive: true);
    await file.writeAsString(jsonEncode(payload));
  }

  @override
  Future<LocalSnapshot?> load() async {
    final data = await _read();
    final raw = data['snapshot'];
    if (raw is! Map) return null;
    return LocalSnapshot.fromJson(Map<String, dynamic>.from(raw));
  }

  @override
  Future<void> save(LocalSnapshot snapshot) async {
    final data = await _read();
    data['snapshot'] = snapshot.toJson();
    await _write(data);
  }

  @override
  Future<void> clear() async {
    final data = await _read();
    data.remove('snapshot');
    await _write(data);
  }

  @override
  Future<AppSpaceMode> loadMode() async =>
      AppSpaceModeX.parse((await _read())['mode']);

  @override
  Future<void> saveMode(AppSpaceMode mode) async {
    final data = await _read();
    data['mode'] = mode.wireName;
    await _write(data);
  }
}

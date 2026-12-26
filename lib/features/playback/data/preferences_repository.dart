import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

import 'playback_preferences.dart';

/// 文件版偏好仓储：独立文件 `playback_preferences.json`，按空间键隔离。
/// 与个人资料库（personal_data.json）及跳过配置分开存储。
class FilePlaybackPreferencesRepository
    implements PlaybackPreferencesRepository {
  FilePlaybackPreferencesRepository({
    this.fileName = 'playback_preferences.json',
  });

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
    final file = await _resolve();
    if (!file.existsSync()) return <String, dynamic>{};
    final decoded = jsonDecode(await file.readAsString());
    return decoded is Map<String, dynamic> ? decoded : <String, dynamic>{};
  }

  @override
  Future<PlaybackPreferences?> load(String spaceKey) async {
    final data = await _read();
    final spaces = data['spaces'];
    if (spaces is! Map) return null;
    final raw = spaces[spaceKey];
    if (raw is! Map) return null;
    return PlaybackPreferences.fromJson(Map<String, dynamic>.from(raw));
  }

  @override
  Future<void> save(String spaceKey, PlaybackPreferences preferences) async {
    final data = await _read();
    final spaces = data['spaces'] is Map
        ? Map<String, dynamic>.from(data['spaces'] as Map)
        : <String, dynamic>{};
    spaces[spaceKey] = preferences.toJson();
    data['spaces'] = spaces;
    final file = await _resolve();
    await file.parent.create(recursive: true);
    await file.writeAsString(jsonEncode(data));
  }
}

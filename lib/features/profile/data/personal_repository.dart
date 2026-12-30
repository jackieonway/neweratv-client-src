import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

import 'personal_models.dart';

/// 待同步写入。带账号身份，换账号后不得重放。
class PendingWrite {
  const PendingWrite({
    required this.accountId,
    required this.operation,
    required this.path,
    required this.key,
    this.body,
    this.baseValue,
    this.version,
  });

  final String accountId;
  final String operation;
  final String path;
  final String key;
  final String? body;

  /// 首次修改前的资源值。旧队列没有此字段，不能覆盖已有的服务器记录。
  final String? baseValue;
  final String? version;

  PendingWrite withBase(String? value, String? version) => PendingWrite(
    accountId: accountId,
    operation: operation,
    path: path,
    key: key,
    body: body,
    baseValue: value,
    version: version,
  );

  Map<String, dynamic> toJson() => <String, dynamic>{
    'accountId': accountId,
    'operation': operation,
    'path': path,
    'key': key,
    'body': body,
    if (version != null) 'version': version,
    if (baseValue != null) 'baseValue': baseValue,
  };

  factory PendingWrite.fromJson(Map<String, dynamic> json) => PendingWrite(
    accountId: json['accountId'] is String ? json['accountId'] as String : '',
    operation: json['operation'] is String ? json['operation'] as String : '',
    path: json['path'] is String ? json['path'] as String : '',
    key: json['key'] is String ? json['key'] as String : '',
    version: json['version'] as String?,
    baseValue: json['baseValue'] is String ? json['baseValue'] as String : null,
    body: json['body'] is String ? json['body'] as String : null,
  );
}

/// 个人资料按站点和账号隔离持久化。
abstract class PersonalRepository {
  Future<PersonalSnapshot?> load(String spaceKey);
  Future<void> save(String spaceKey, PersonalSnapshot snapshot);
  Future<List<PendingWrite>> loadPending(String spaceKey);
  Future<void> savePending(String spaceKey, List<PendingWrite> pending);
}

class InMemoryPersonalRepository implements PersonalRepository {
  final Map<String, PersonalSnapshot> _snapshots = <String, PersonalSnapshot>{};
  final Map<String, List<PendingWrite>> _pending =
      <String, List<PendingWrite>>{};

  @override
  Future<PersonalSnapshot?> load(String spaceKey) async => _snapshots[spaceKey];

  @override
  Future<void> save(String spaceKey, PersonalSnapshot snapshot) async =>
      _snapshots[spaceKey] = snapshot;

  @override
  Future<List<PendingWrite>> loadPending(String spaceKey) async =>
      List<PendingWrite>.from(_pending[spaceKey] ?? <PendingWrite>[]);

  @override
  Future<void> savePending(String spaceKey, List<PendingWrite> pending) async =>
      _pending[spaceKey] = List<PendingWrite>.from(pending);
}

abstract interface class AtomicPersonalRepository
    implements PersonalRepository {
  Future<void> saveSnapshotAndPending(
    String spaceKey,
    PersonalSnapshot snapshot,
    List<PendingWrite> pending,
  );
}

class LazyFilePersonalRepository implements AtomicPersonalRepository {
  LazyFilePersonalRepository({
    this.fileName = 'personal_data.json',
    Future<Directory> Function()? supportDirectory,
  }) : _supportDirectory = supportDirectory ?? getApplicationSupportDirectory;

  final String fileName;
  final Future<Directory> Function() _supportDirectory;
  File? _file;

  // 多个页面可同时保存进度、收藏和待同步队列。序列化整个读改写，
  // 而不是只序列化写文件，否则不同操作仍可能覆盖彼此的快照。
  static Future<void> _diskTail = Future<void>.value();

  Future<T> _serialize<T>(Future<T> Function() operation) {
    final current = _diskTail.then((_) => operation());
    _diskTail = current.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    return current;
  }

  Future<File> _resolve() async {
    final cached = _file;
    if (cached != null) return cached;
    final directory = await _supportDirectory();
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
      // 读取失败交给控制器展示错误态，不伪装成空数据。
      rethrow;
    }
  }

  Future<void> _write(Map<String, dynamic> payload) async {
    final file = await _resolve();
    await file.parent.create(recursive: true);
    final directory = await file.parent.createTemp('.personal-write-');
    final staged = File(
      '${directory.path}${Platform.pathSeparator}snapshot.json',
    );
    try {
      await staged.writeAsString(jsonEncode(payload), flush: true);
      await staged.rename(file.path);
    } finally {
      await directory.delete(recursive: true);
    }
  }

  @override
  Future<PersonalSnapshot?> load(String spaceKey) => _serialize(() async {
    final data = await _read();
    final spaces = data['spaces'];
    if (spaces is! Map) return null;
    final raw = spaces[spaceKey];
    if (raw is! Map) return null;
    return PersonalSnapshot.fromJson(Map<String, dynamic>.from(raw));
  });

  @override
  Future<void> save(String spaceKey, PersonalSnapshot snapshot) =>
      _serialize(() async {
        final data = await _read();
        final spaces = data['spaces'] is Map
            ? Map<String, dynamic>.from(data['spaces'] as Map)
            : <String, dynamic>{};
        spaces[spaceKey] = snapshot.toJson();
        data['spaces'] = spaces;
        await _write(data);
      });

  @override
  Future<List<PendingWrite>> loadPending(String spaceKey) => _serialize(
    () async {
      final data = await _read();
      final raw = data['pending'];
      if (raw is! Map) return <PendingWrite>[];
      final value = raw[spaceKey];
      if (value is! List) return <PendingWrite>[];
      return value
          .whereType<Map>()
          .map((item) => PendingWrite.fromJson(Map<String, dynamic>.from(item)))
          .toList();
    },
  );

  @override
  Future<void> saveSnapshotAndPending(
    String spaceKey,
    PersonalSnapshot snapshot,
    List<PendingWrite> pending,
  ) => _serialize(() async {
    final data = await _read();
    final spaces = data['spaces'] is Map
        ? Map<String, dynamic>.from(data['spaces'] as Map)
        : <String, dynamic>{};
    final queue = data['pending'] is Map
        ? Map<String, dynamic>.from(data['pending'] as Map)
        : <String, dynamic>{};
    spaces[spaceKey] = snapshot.toJson();
    queue[spaceKey] = pending.map((item) => item.toJson()).toList();
    data['spaces'] = spaces;
    data['pending'] = queue;
    await _write(data);
  });

  @override
  Future<void> savePending(String spaceKey, List<PendingWrite> pending) =>
      _serialize(() async {
        final data = await _read();
        final all = data['pending'] is Map
            ? Map<String, dynamic>.from(data['pending'] as Map)
            : <String, dynamic>{};
        all[spaceKey] = pending.map((item) => item.toJson()).toList();
        data['pending'] = all;
        await _write(data);
      });
}

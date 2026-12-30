import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../../../core/network/api_failure.dart';
import '../data/personal_api.dart';
import '../data/personal_models.dart';
import '../data/personal_repository.dart';

enum ProgressChoice { local, server }

typedef ProgressResolver = Future<ProgressChoice?> Function(
  PlayRecordEntry local,
  PlayRecordEntry server,
);

/// 个人资料库控制器。
///
/// 所有本地写入先落盘再更新内存；服务器写入失败时保留待同步队列，
/// 换账号时仅清除内存中的队列，同一账号重新登录后可继续上传。
class PersonalController extends ChangeNotifier {
  PersonalController({
    required this.repository,
    this.api,
    required this._spaceKey,
    required this._accountId,
    this.cookie,
    this.onUnauthorized,
  });

  final PersonalRepository repository;
  PersonalApi? api;
  final VoidCallback? onUnauthorized;

  void setApi(PersonalApi? next) => api = next;

  String _spaceKey;
  String _accountId;
  String? cookie;

  PersonalSnapshot? _snapshot;
  List<PendingWrite> _pending = <PendingWrite>[];
  String? _loadError;
  String? _message;
  bool _busy = false;
  Future<void>? _localTail;

  Future<T> _local<T>(T cancelled, Future<T> Function() operation) async {
    final generation = _generation;
    final previous = _localTail;
    final done = Completer<void>();
    _localTail = done.future;
    try {
      if (previous != null) await previous;
      if (generation != _generation) return cancelled;
      return await operation();
    } finally {
      if (_localTail == done.future) _localTail = null;
      done.complete();
    }
  }

  int _generation = 0;
  bool _loaded = false;
  bool get loaded => _loaded;

  @override
  void dispose() {
    stopAutoSync();
    _generation++;
    super.dispose();
  }

  PersonalSnapshot? get snapshot => _snapshot;
  List<PendingWrite> get pending => List<PendingWrite>.from(_pending);
  String? get loadError => _loadError;
  String? get message => _message;
  bool get isBusy => _busy;
  String get spaceKey => _spaceKey;
  String get accountId => _accountId;

  /// 账号或空间变化时丢弃旧队列，不把旧写入带到新身份。
  void bind({
    required String spaceKey,
    required String accountId,
    String? cookie,
  }) {
    if (spaceKey == _spaceKey && accountId == _accountId) {
      this.cookie = cookie;
      return;
    }
    stopAutoSync();
    _generation++;
    _networkTail = Future.value();
    _localTail = null;
    _snapshot = null;
    _busy = false;
    _loaded = false;
    _loadError = null;
    _pending = <PendingWrite>[];
    this.cookie = cookie;
    _spaceKey = spaceKey;
    _accountId = accountId;
    _message = null;
    notifyListeners();
  }

  Future<void> restore() => _local<void>(null, () async {
    final generation = _generation;
    final key = _spaceKey;
    try {
      final snapshot = await repository.load(key);
      final allPending = await repository.loadPending(key);
      if (generation != _generation) return;
      _loaded = true;
      _snapshot = snapshot;
      _pending = _compact(
        allPending.where((write) => write.accountId == _accountId),
      );
      _loadError = null;
    } on Object catch (error) {
      if (generation != _generation) return;
      // 读取错误必须显示错误态，不能伪装成空资料库。
      _snapshot = null;
      _loadError = '读取本地资料失败：${error.toString()}';
    }
    notifyListeners();
  });

  // 网络串行执行，只有落盘时进入本地队列，弱网下仍可正常暂停和切集。
  late Future<void> _networkTail = Future.value();
  Timer? _retry;
  bool _automatic = false;
  bool _scheduled = false;
  bool _pullNeeded = false;

  void stopAutoSync() {
    _automatic = false;
    _scheduled = false;
    _pullNeeded = false;
    _retry?.cancel();
    _retry = null;
  }

  Future<void> startAutoSync() async {
    final generation = _generation;
    if (!_loaded && _snapshot == null) await restore();
    if (generation != _generation ||
        _loadError != null ||
        api == null ||
        cookie == null ||
        cookie!.isEmpty) {
      return;
    }
    _automatic = true;
    await refresh();
  }

  void flushPending() {
    if (_pending.isNotEmpty) unawaited(_schedule());
  }

  Future<void> refresh() {
    if (!_automatic) return Future.value();
    _pullNeeded = true;
    return _schedule();
  }

  Future<void> _schedule() {
    if (!_automatic || _scheduled) return _networkTail;
    _scheduled = true;
    return _network(() async {
      _scheduled = false;
      if (!_automatic) return;
      final generation = _generation;
      final full = _pullNeeded;
      _pullNeeded = false;
      try {
        await _syncFromServer(full: full, upload: true);
      } on Object {
        if (generation != _generation) return;
        if (full) _pullNeeded = true;
        rethrow;
      }
    });
  }

  void _retryLater() {
    if (!_automatic) return;
    _retry ??= Timer(const Duration(seconds: 15), () {
      _retry = null;
      unawaited(_schedule());
    });
  }

  Future<void> _network(Future<void> Function() action) {
    final generation = _generation;
    return _networkTail = _networkTail.then((_) async {
      if (generation != _generation ||
          api == null ||
          cookie == null ||
          cookie!.isEmpty ||
          _loadError != null) {
        return;
      }
      _busy = true;
      _message = null;
      notifyListeners();
      try {
        await action();
      } on ApiException catch (error) {
        if (generation != _generation) return;
        if (error.isUnauthorized) {
          stopAutoSync();
          _message = '登录状态已失效，待同步记录已保留，请重新登录';
          onUnauthorized?.call();
        } else {
          _message = '同步失败，已保留本地数据：${error.message}';
          _retryLater();
        }
      } on Object {
        if (generation != _generation) return;
        _message = '同步失败，已保留本地数据';
        _retryLater();
      } finally {
        if (generation == _generation) {
          _busy = false;
          notifyListeners();
        }
      }
    });
  }

  Future<void> syncFromServer() => _network(_syncFromServer);

  // 单个接口暂时不可用时保留该栏，其他栏目仍可同步。
  Future<T?> _fetch<T>(Future<T> Function(String) fetch) async {
    final generation = _generation;
    try {
      return await fetch(cookie!);
    } on ApiException catch (error) {
      if (error.isUnauthorized ||
          error.kind == ApiFailureKind.network ||
          error.isTls ||
          error.isCancelled) {
        rethrow;
      }
      if (generation == _generation) {
        _message = '部分资料同步失败，已保留本地数据：${error.message}';
        if (_automatic) {
          _pullNeeded = true;
          _retryLater();
        }
      }
      return null;
    }
  }

  Future<void> _syncFromServer({
    bool full = true,
    bool upload = false,
    bool manual = false,
    Set<(String, String)> rejected = const {},
    ProgressResolver? resolve,
  }) async {
    final generation = _generation;
    final client = api!;
    final paths = _pending.map((w) => w.path).toSet();
    if (!full && paths.isEmpty) return;
    bool needs(String path) => full || paths.contains(path);

    final versions = <String, String?>{};
    final remoteRecords = needs('/api/playrecords')
        ? await _fetch(
            (cookie) => client.fetchRecords(
              cookie,
              onVersion: (v) => versions['/api/playrecords'] = v,
            ),
          )
        : null;
    if (generation != _generation) return;
    final remoteFavorites = needs('/api/favorites')
        ? await _fetch(
            (cookie) => client.fetchFavorites(
              cookie,
              onVersion: (v) => versions['/api/favorites'] = v,
            ),
          )
        : null;
    if (generation != _generation) return;
    final remoteHistory = needs('/api/searchhistory')
        ? await _fetch(client.fetchHistory)
        : null;
    if (generation != _generation) return;
    final remoteSkipConfigs = needs('/api/skipconfigs')
        ? await _fetch(client.fetchSkipConfigs)
        : null;
    if (generation != _generation) return;

    final fetched = {
      if (remoteRecords != null) '/api/playrecords',
      if (remoteFavorites != null) '/api/favorites',
      if (remoteHistory != null) '/api/searchhistory',
      if (remoteSkipConfigs != null) '/api/skipconfigs',
    };
    if (fetched.isEmpty) return;
    final queue = <PendingWrite>[];
    final conflicts = <PendingWrite, PlayRecordEntry>{};
    await _local<void>(null, () async {
      final local = _snapshot ?? const PersonalSnapshot();
      final records = remoteRecords ?? {...local.records};
      final favorites = remoteFavorites ?? {...local.favorites};
      final history = remoteHistory ?? [...local.history];
      final skipConfigs = remoteSkipConfigs ?? {...local.skipConfigs};
      final remaining = <PendingWrite>[];
      for (final write in _pending) {
        if (!fetched.contains(write.path)) {
          remaining.add(write);
          continue;
        }
        final key = write.key;
        if (rejected.contains((write.path, key))) continue;
        // 旧版清空操作没有逐条原值，不能向服务器发送整栏删除。
        if (write.operation.endsWith('.clear')) continue;
        if (write.path != '/api/searchhistory') {
          final current = switch (write.path) {
            '/api/playrecords' => records[key]?.toJson(),
            '/api/favorites' => favorites[key]?.toJson(),
            '/api/skipconfigs' => skipConfigs[key]?.toJson(),
            _ => null,
          };
          final encoded = jsonEncode(current);
          if (encoded == _target(write)) continue;
          // 离线期间其他设备修改或删除了这一条。设备时钟快也不能抢先覆盖。
          if (encoded != (write.baseValue ?? 'null')) {
            final server = records[key];
            if (manual && write.operation == 'record.write' && server != null) {
              conflicts[write] = server;
            } else {
              _message = '其他设备已更新资料，已采用服务器记录';
              continue;
            }
          }
        }
        remaining.add(write);
        queue.add(write);
        switch (write.operation) {
          case 'record.delete':
            records.remove(key);
          case 'record.write':
            if (local.records[key] case final value?) records[key] = value;
          case 'favorite.delete':
            favorites.remove(key);
          case 'favorite.write':
            if (local.favorites[key] case final value?) favorites[key] = value;
          case 'skip.delete':
            skipConfigs.remove(key);
          case 'skip.write':
            if (local.skipConfigs[key] case final value?) {
              skipConfigs[key] = value;
            }
          case 'history.delete':
            history.remove(key);
          case 'history.write':
            history.remove(key);
            history.insert(0, key);
        }
      }
      final bases = {...local.versions};
      for (final path in fetched) {
        bases.removeWhere((k, _) => k == path || k.startsWith('$path/'));
        if (versions[path] case final String version) bases[path] = version;
      }
      final next = PersonalSnapshot(
        versions: bases,
        records: records,
        favorites: favorites,
        history: history,
        historySearchedAt: {
          for (final keyword in history)
            if (local.historySearchedAt[keyword] case final int stamp)
              keyword: stamp,
        },
        skipConfigs: skipConfigs,
      );
      await _saveSnapshotAndQueue(_spaceKey, next, remaining, generation);
      if (generation != _generation) return;
      _snapshot = next;
      _pending = remaining;
    });
    if (!upload || generation != _generation) return;
    final stale = <(String, String)>{};
    for (final write in queue) {
      if (generation != _generation) return;
      if (!_pending.contains(write)) continue;
      try {
        final server = conflicts[write];
        final snapshotVersion = versions[write.path];
        // 旧队列缺少版本时，最多允许写入从未被修改过的条目。
        var expected =
            write.version ??
            (snapshotVersion == null
                ? null
                : "${snapshotVersion.split('.').first}.0");
        if (server != null) {
          final local = _queuedRecord(write);
          final choice = await resolve?.call(local, server);
          if (generation != _generation) return;
          if (!_pending.contains(write)) continue;
          if (choice == null) {
            _message = '两端进度不同，已保留本机待同步记录';
            continue;
          }
          if (choice == ProgressChoice.server) {
            await _acknowledge(write, server: server);
            continue;
          }
          // 只有用户明确选择本机进度才使用他看到的服务器版本。
          expected = snapshotVersion;
          final current = (await client.fetchRecords(cookie!))[write.key];
          if (generation != _generation) return;
          if (!_pending.contains(write)) continue;
          if (!mapEquals(current?.toJson(), server.toJson())) {
            _message = '服务器进度已变化，请重新同步';
            continue;
          }
        }
        String? confirmed;
        await _sendPending(
          client,
          cookie!,
          write,
          expected,
          (v) => confirmed = v,
        );
        if (generation != _generation) return;
        await _acknowledge(write, version: confirmed);
      } on ApiException catch (error) {
        if (generation != _generation) return;
        if (error.isUnauthorized || error.kind != ApiFailureKind.http) rethrow;
        if (error.status == 409 && versions.containsKey(write.path)) {
          stale.add((write.path, write.key));
          continue;
        }
        _message = '待同步写入失败，已保留队列：${error.message}';
        _retryLater();
      }
    }
    if (stale.isNotEmpty && generation == _generation) {
      // 仅读回，不用新版本再次发送旧请求。读取失败时原队列保留。
      await _syncFromServer(full: false, rejected: stale);
      if (generation == _generation &&
          !stale.any((key) => _pending.any((w) => (w.path, w.key) == key))) {
        _message = '其他设备已更新资料，已采用服务器记录';
      }
    }
  }

  Future<void> replayPending({ProgressResolver? resolve}) => _network(
    () => _syncFromServer(
      full: false,
      upload: true,
      manual: true,
      resolve: resolve,
    ),
  );

  String _target(PendingWrite write) {
    if (write.body == null) return 'null';
    final payload = jsonDecode(write.body!) as Map<String, dynamic>;
    return jsonEncode(payload.values.single);
  }

  Future<void> _acknowledge(
    PendingWrite write, {
    PlayRecordEntry? server,
    String? version,
  }) => _local<void>(null, () async {
    final generation = _generation;
    final remaining = [..._pending];
    if (!remaining.remove(write)) {
      // 在上传期间再次保存，下一次比对应以刚确认的值为准。
      final index = remaining.indexWhere(
        (w) => w.path == write.path && w.key == write.key,
      );
      if (index < 0 || server != null) return;
      remaining[index] = remaining[index].withBase(_target(write), version);
    }
    final snapshot = _snapshot ?? const PersonalSnapshot();
    if (server != null || version != null) {
      final next = snapshot.copyWith(
        versions: version == null
            ? null
            : {...snapshot.versions, '${write.path}/${write.key}': version},
        records: server == null
            ? null
            : {...snapshot.records, write.key: server},
      );
      await _saveSnapshotAndQueue(_spaceKey, next, remaining, generation);
      if (generation != _generation) return;
      _snapshot = next;
    } else {
      await repository.savePending(_spaceKey, remaining);
      if (generation != _generation) return;
    }
    _pending = remaining;
  });

  PlayRecordEntry _queuedRecord(PendingWrite write) {
    final payload = jsonDecode(write.body!) as Map<String, dynamic>;
    return PlayRecordEntry.fromJson(
      write.key,
      payload['record'] as Map<String, dynamic>,
    );
  }

  Future<void> _sendPending(
    PersonalApi api,
    String cookie,
    PendingWrite write,
    String? version,
    void Function(String?) confirmed,
  ) async {
    final payload = write.body == null
        ? <String, dynamic>{}
        : Map<String, dynamic>.from(jsonDecode(write.body!) as Map);
    switch (write.operation) {
      case 'record.write':
        return api.writeRecord(
          cookie,
          write.key,
          PlayRecordEntry.fromJson(
            write.key,
            Map<String, dynamic>.from(payload['record'] as Map),
          ),
          version: version,
          confirmed: confirmed,
        );
      case 'record.delete':
        return api.deleteRecord(
          cookie,
          write.key,
          version: version,
          confirmed: confirmed,
        );
      case 'favorite.write':
        return api.writeFavorite(
          cookie,
          write.key,
          FavoriteEntry.fromJson(
            write.key,
            Map<String, dynamic>.from(payload['favorite'] as Map),
          ),
          version: version,
          confirmed: confirmed,
        );
      case 'favorite.delete':
        return api.deleteFavorite(
          cookie,
          write.key,
          version: version,
          confirmed: confirmed,
        );
      case 'history.write':
        return api.addHistory(cookie, write.key);
      case 'history.delete':
        return api.deleteHistory(cookie, write.key);
      case 'skip.write':
        return api.writeSkipConfig(
          cookie,
          write.key,
          SkipConfigEntry.fromJson(
            Map<String, dynamic>.from(payload['config'] as Map),
          ),
        );
      case 'skip.delete':
        return api.deleteSkipConfig(cookie, write.key);
      default:
        throw ApiException(
          kind: ApiFailureKind.parse,
          message: '未知的待同步操作：${write.operation}',
        );
    }
  }

  // 连续修改只保留最后的意图，比对时仍用第一次修改前的值。
  List<PendingWrite> _compact(Iterable<PendingWrite> writes) {
    final latest = <(String, String, int), PendingWrite>{};
    var historySequence = 0;
    for (final write in writes) {
      if (write.operation == 'record.clear') {
        latest.removeWhere((key, _) => key.$1 == write.path);
        continue;
      }
      final key = (
        write.path,
        write.key,
        write.path == '/api/searchhistory' ? ++historySequence : 0,
      );
      final previous = latest.remove(key);
      latest[key] = previous == null
          ? write
          : write.withBase(previous.baseValue, previous.version);
    }
    return latest.values.toList();
  }

  Future<bool> _mutate(
    PersonalSnapshot next,
    PendingWrite write, {
    bool upload = true,
  }) => _mutateWithWrites(next, [write], upload: upload);

  PendingWrite _write(
    String operation,
    String path,
    String key,
    Object? body,
  ) => PendingWrite(
    accountId: _accountId,
    operation: operation,
    path: path,
    key: key,
    body: body == null ? null : jsonEncode(body),
    version: _snapshot?.versionFor(path, key),
    baseValue: switch (path) {
      '/api/playrecords' => jsonEncode(_snapshot?.records[key]?.toJson()),
      '/api/favorites' => jsonEncode(_snapshot?.favorites[key]?.toJson()),
      '/api/skipconfigs' => jsonEncode(_snapshot?.skipConfigs[key]?.toJson()),
      _ => null,
    },
  );

  Future<bool> upsertRecord(
    PlayRecordEntry record, {
    bool upload = true,
    bool Function()? canSave,
  }) => _local(false, () async {
    if (canSave?.call() == false) return false;
    if (record.index < 1) {
      _message = '集数必须从 1 起';
      notifyListeners();
      return Future<bool>.value(false);
    }
    final records = Map<String, PlayRecordEntry>.from(_snapshot?.records ?? {});
    records[record.key] = record;
    return _mutate(
      (_snapshot ?? const PersonalSnapshot()).copyWith(records: records),
      _write('record.write', '/api/playrecords', record.key, <String, dynamic>{
        'record': record.toJson(),
      }),
      upload: upload,
    );
  });

  Future<bool> deleteRecord(String key) => _local(false, () async {
    final records = Map<String, PlayRecordEntry>.from(_snapshot?.records ?? {});
    if (records.remove(key) == null) return Future<bool>.value(true);
    return _mutate(
      (_snapshot ?? const PersonalSnapshot()).copyWith(records: records),
      _write('record.delete', '/api/playrecords', key, null),
    );
  });

  Future<bool> clearRecords() => _local(false, () async {
    if (_snapshot?.records.isEmpty ?? true) return Future<bool>.value(true);
    return _mutateWithWrites(_snapshot!.copyWith(records: const {}), [
      for (final key in _snapshot!.records.keys)
        _write('record.delete', '/api/playrecords', key, null),
    ]);
  });

  Future<bool> addFavorite(FavoriteEntry favorite) => _local(false, () async {
    final favorites = Map<String, FavoriteEntry>.from(
      _snapshot?.favorites ?? {},
    );
    favorites[favorite.key] = favorite;
    return _mutate(
      (_snapshot ?? const PersonalSnapshot()).copyWith(favorites: favorites),
      _write(
        'favorite.write',
        '/api/favorites',
        favorite.key,
        <String, dynamic>{'favorite': favorite.toJson()},
      ),
    );
  });

  Future<bool> removeFavorite(String key) => _local(false, () async {
    final favorites = Map<String, FavoriteEntry>.from(
      _snapshot?.favorites ?? {},
    );
    if (favorites.remove(key) == null) return Future<bool>.value(true);
    return _mutate(
      (_snapshot ?? const PersonalSnapshot()).copyWith(favorites: favorites),
      _write('favorite.delete', '/api/favorites', key, null),
    );
  });

  /// 分栏清空：逐键删除本栏项目，绝不发无键全删请求。
  Future<bool> clearFavorites(FavoriteOrigin origin) => _local(false, () async {
    final favorites = Map<String, FavoriteEntry>.from(
      _snapshot?.favorites ?? {},
    );
    final keys = favorites.entries
        .where((entry) => entry.value.origin == origin)
        .map((entry) => entry.key)
        .toList();
    if (keys.isEmpty) return Future<bool>.value(true);
    for (final key in keys) {
      favorites.remove(key);
    }
    final next = (_snapshot ?? const PersonalSnapshot()).copyWith(
      favorites: favorites,
    );
    final writes = keys
        .map((key) => _write('favorite.delete', '/api/favorites', key, null))
        .toList();
    return _mutateWithWrites(next, writes);
  });

  Future<void> _saveSnapshotAndQueue(
    String space,
    PersonalSnapshot snapshot,
    List<PendingWrite> pending,
    int generation,
  ) async {
    final store = repository;
    if (store is AtomicPersonalRepository) {
      await store.saveSnapshotAndPending(space, snapshot, pending);
      return;
    }
    await store.save(space, snapshot);
    if (generation == _generation) await store.savePending(space, pending);
  }

  Future<bool> _mutateWithWrites(
    PersonalSnapshot next,
    List<PendingWrite> writes, {
    bool upload = true,
  }) async {
    final generation = _generation;
    final space = _spaceKey;
    try {
      if (space.startsWith('site:')) {
        final pending = _compact([..._pending, ...writes]);
        await _saveSnapshotAndQueue(space, next, pending, generation);
        if (generation != _generation) return false;
        _pending = pending;
      } else {
        await repository.save(space, next);
        if (generation != _generation) return false;
      }
      _snapshot = next;
      if (upload && writes.isNotEmpty) unawaited(_schedule());
      _message = null;
      notifyListeners();
      return true;
    } on Object catch (error) {
      if (generation != _generation) return false;
      _message = '写入失败，已回滚：${error.toString()}';
      notifyListeners();
      return false;
    }
  }

  Future<bool> addHistory(String keyword, {DateTime? searchedAt}) =>
      _local(false, () async {
        final value = keyword.trim();
        if (value.isEmpty) return false;
        final snapshot = _snapshot ?? const PersonalSnapshot();
        final history = [
          value,
          ...snapshot.history.where((item) => item != value),
        ];
        return _mutate(
          snapshot.copyWith(
            history: history,
            historySearchedAt: {
              ...snapshot.historySearchedAt,
              value: (searchedAt ?? DateTime.now()).millisecondsSinceEpoch,
            },
          ),
          _write('history.write', '/api/searchhistory', value, null),
        );
      });

  Future<bool> removeHistory(String keyword) => _local(false, () async {
    final snapshot = _snapshot ?? const PersonalSnapshot();
    if (!snapshot.history.contains(keyword)) return true;
    return _mutate(
      snapshot.copyWith(
        history: snapshot.history.where((item) => item != keyword).toList(),
        historySearchedAt: {...snapshot.historySearchedAt}..remove(keyword),
      ),
      _write('history.delete', '/api/searchhistory', keyword, null),
    );
  });

  Future<bool> clearHistory() => _local(false, () async {
    final snapshot = _snapshot ?? const PersonalSnapshot();
    if (snapshot.history.isEmpty) return true;
    return _mutateWithWrites(
      snapshot.copyWith(history: const [], historySearchedAt: const {}),
      [
        for (final keyword in snapshot.history.toSet())
          _write('history.delete', '/api/searchhistory', keyword, null),
      ],
    );
  });

  Future<bool> setSkipConfig(String key, SkipConfigEntry config) => _local(
    false,
    () async {
      if (config.introTime < 0 || config.outroTime < 0) {
        return Future<bool>.value(false);
      }
      final configs = Map<String, SkipConfigEntry>.from(
        _snapshot?.skipConfigs ?? {},
      );
      configs[key] = config;
      return _mutate(
        (_snapshot ?? const PersonalSnapshot()).copyWith(skipConfigs: configs),
        _write('skip.write', '/api/skipconfigs', key, <String, dynamic>{
          'config': config.toJson(),
        }),
      );
    },
  );

  Future<bool> removeSkipConfig(String key) => _local(false, () async {
    final configs = Map<String, SkipConfigEntry>.from(
      _snapshot?.skipConfigs ?? {},
    );
    if (configs.remove(key) == null) return Future<bool>.value(true);
    return _mutate(
      (_snapshot ?? const PersonalSnapshot()).copyWith(skipConfigs: configs),
      _write('skip.delete', '/api/skipconfigs', key, null),
    );
  });
}

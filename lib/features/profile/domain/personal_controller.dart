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
/// 换账号后丢弃旧账号的待同步项，避免重放到另一个账号。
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
  Future<void> _historyTail = Future<void>.value();

  Future<T> _queueHistory<T>(T cancelled, Future<T> Function() operation) {
    final generation = _generation;
    final next = _historyTail.then<T>(
      (_) => generation == _generation ? operation() : cancelled,
    );
    _historyTail = next.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    return next;
  }

  int _generation = 0;
  bool _loaded = false;
  bool get loaded => _loaded;

  @override
  void dispose() {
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
    _generation++;
    _historyTail = Future<void>.value();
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

  Future<void> restore() async {
    final generation = _generation;
    final key = _spaceKey;
    try {
      final snapshot = await repository.load(key);
      final allPending = await repository.loadPending(key);
      if (generation != _generation) return;
      _loaded = true;
      _snapshot = snapshot;
      _pending = allPending
          .where((write) => write.accountId == _accountId)
          .toList();
      _loadError = null;
    } on Object catch (error) {
      if (generation != _generation) return;
      // 读取错误必须显示错误态，不能伪装成空资料库。
      _snapshot = null;
      _loadError = '读取本地资料失败：${error.toString()}';
    }
    notifyListeners();
  }

  Future<void> syncFromServer() => _queueHistory<void>(null, _syncFromServer);

  Future<void> _syncFromServer() async {
    final generation = _generation;
    final key = _spaceKey;
    final api = this.api;
    final cookie = this.cookie;
    if (api == null || cookie == null || cookie.isEmpty) return;

    _busy = true;
    notifyListeners();
    try {
      final records = await api.fetchRecords(cookie);
      if (generation != _generation) return;
      if (_pending.any((w) => w.operation.startsWith('record.'))) {
        _message = '有本机进度待处理，请先同步待写入';
        return;
      }
      final favorites = await api.fetchFavorites(cookie);
      final remoteHistory = await api.fetchHistory(cookie);
      final skipConfigs = await api.fetchSkipConfigs(cookie);
      if (generation != _generation) return;
      final historyWrites = _pending
          .where((write) => write.operation.startsWith('history.'))
          .toList();
      final history = remoteHistory.toList();
      final stamps = _snapshot?.historySearchedAt ?? const <String, int>{};
      for (final write in historyWrites) {
        if (write.operation == 'history.write') {
          history.removeWhere((value) => value == write.key);
          history.insert(0, write.key);
        } else if (write.operation == 'history.delete') {
          history.removeWhere((value) => value == write.key);
        }
      }
      final next = PersonalSnapshot(
        records: records,
        favorites: favorites,
        history: history,
        historySearchedAt: {
          for (final keyword in history)
            if (stamps[keyword] case final int stamp) keyword: stamp,
        },
        skipConfigs: skipConfigs,
      );
      if (generation != _generation) return;
      await _saveSnapshotAndQueue(key, next, historyWrites, generation);
      if (generation != _generation) return;
      _snapshot = next;
      _pending = historyWrites;
      _loadError = null;
      _message = null;
    } on ApiException catch (error) {
      if (generation != _generation) return;
      if (error.status == 401) {
        _pending = <PendingWrite>[];
        await repository.savePending(key, _pending);
        if (generation != _generation) return;
        onUnauthorized?.call();
        _message = '登录状态已失效，请重新登录';
      } else {
        _message = '同步失败，已保留本地数据：${error.message}';
      }
    } on Object catch (error) {
      if (generation != _generation) return;
      _message = '同步失败，已保留本地数据：${error.toString()}';
    } finally {
      if (generation == _generation) {
        _busy = false;
        notifyListeners();
      }
    }
  }

  Future<void> replayPending({ProgressResolver? resolve}) =>
      _queueHistory<void>(null, () => _replayPending(resolve));

  Future<void> _replayPending(ProgressResolver? resolve) async {
    final generation = _generation;
    final api = this.api;
    final cookie = this.cookie;
    if (api == null || cookie == null || cookie.isEmpty || _pending.isEmpty) {
      return;
    }
    _busy = true;
    notifyListeners();
    final queue = _pending
        .where((write) => write.accountId == _accountId)
        .toList();
    _message = null;
    for (final write in queue) {
      try {
        if (write.operation == 'record.write') {
          // 五秒自动保存会产生多个进度，只发送该资源最后一次保存。
          final latest = queue.lastWhere(
            (w) => w.operation == 'record.write' && w.key == write.key,
          );
          if (!identical(latest, write)) {
            _pending.remove(write);
            continue;
          }
          final local = _queuedRecord(write);
          final server = (await api.fetchRecords(cookie))[write.key];
          if (generation != _generation) return;
          if (server != null && server.saveTime >= local.saveTime) {
            final same =
                server.index == local.index &&
                server.playTime == local.playTime;
            final choice = same
                ? ProgressChoice.server
                : await resolve?.call(local, server);
            if (generation != _generation) return;
            if (choice == null) {
              _message = '两端进度不同，已保留本机待同步记录';
              break;
            }
            if (choice == ProgressChoice.server) {
              final next = (_snapshot ?? const PersonalSnapshot()).copyWith(
                records: {...?_snapshot?.records, write.key: server},
              );
              final remaining = _pending
                  .where((w) => !_sameWrite(w, write))
                  .toList();
              await _saveSnapshotAndQueue(
                _spaceKey,
                next,
                remaining,
                generation,
              );
              if (generation != _generation) return;
              _snapshot = next;
              _pending = remaining;
              continue;
            }
            final current = (await api.fetchRecords(cookie))[write.key];
            if (generation != _generation) return;
            if (current?.saveTime != server.saveTime ||
                current?.index != server.index ||
                current?.playTime != server.playTime) {
              _message = '服务器进度已变化，请重新同步';
              break;
            }
          }
        }
        await _sendPending(api, cookie, write);
        if (generation != _generation) return;
        _pending.removeWhere((item) => _sameWrite(item, write));
      } on ApiException catch (error) {
        if (generation != _generation) return;
        if (error.status == 401) {
          _pending = <PendingWrite>[];
          onUnauthorized?.call();
          _message = '登录状态已失效，待同步写入已丢弃';
          break;
        }
        _message = '待同步写入失败，已保留队列：${error.message}';
        break;
      }
    }
    if (generation != _generation) return;
    await repository.savePending(_spaceKey, _pending);
    if (generation != _generation) return;
    _busy = false;
    notifyListeners();
  }

  PlayRecordEntry _queuedRecord(PendingWrite write) {
    final payload = jsonDecode(write.body!) as Map<String, dynamic>;
    return PlayRecordEntry.fromJson(
      write.key,
      payload['record'] as Map<String, dynamic>,
    );
  }

  bool _sameWrite(PendingWrite a, PendingWrite b) =>
      a.accountId == b.accountId &&
      a.operation == b.operation &&
      a.path == b.path &&
      a.key == b.key &&
      a.body == b.body;

  Future<void> _sendPending(
    PersonalApi api,
    String cookie,
    PendingWrite write,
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
        );
      case 'record.delete':
        return api.deleteRecord(cookie, write.key);
      case 'record.clear':
        // 仅播放记录允许无键清空；收藏永远逐键删除。
        return api.clearRecords(cookie);
      case 'favorite.write':
        return api.writeFavorite(
          cookie,
          write.key,
          FavoriteEntry.fromJson(
            write.key,
            Map<String, dynamic>.from(payload['favorite'] as Map),
          ),
        );
      case 'favorite.delete':
        return api.deleteFavorite(cookie, write.key);
      case 'history.write':
        return api.addHistory(cookie, write.key);
      case 'history.delete':
        return api.deleteHistory(cookie, write.key);
      case 'history.clear':
        for (final keyword in List<String>.from(
          _snapshot?.history ?? <String>[],
        )) {
          await api.deleteHistory(cookie, keyword);
        }
        return;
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

  Future<bool> _mutate(PersonalSnapshot next, PendingWrite? write) =>
      _mutateWithWrites(next, [?write]);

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
  );

  Future<bool> upsertRecord(PlayRecordEntry record) {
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
    );
  }

  Future<bool> deleteRecord(String key) {
    final records = Map<String, PlayRecordEntry>.from(_snapshot?.records ?? {});
    if (records.remove(key) == null) return Future<bool>.value(true);
    return _mutate(
      (_snapshot ?? const PersonalSnapshot()).copyWith(records: records),
      _write('record.delete', '/api/playrecords', key, null),
    );
  }

  Future<bool> clearRecords() {
    if (_snapshot?.records.isEmpty ?? true) return Future<bool>.value(true);
    return _mutate(
      (_snapshot ?? const PersonalSnapshot()).copyWith(
        records: <String, PlayRecordEntry>{},
      ),
      _write('record.clear', '/api/playrecords', '', null),
    );
  }

  Future<bool> addFavorite(FavoriteEntry favorite) {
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
  }

  Future<bool> removeFavorite(String key) {
    final favorites = Map<String, FavoriteEntry>.from(
      _snapshot?.favorites ?? {},
    );
    if (favorites.remove(key) == null) return Future<bool>.value(true);
    return _mutate(
      (_snapshot ?? const PersonalSnapshot()).copyWith(favorites: favorites),
      _write('favorite.delete', '/api/favorites', key, null),
    );
  }

  /// 分栏清空：逐键删除本栏项目，绝不发无键全删请求。
  Future<bool> clearFavorites(FavoriteOrigin origin) {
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
  }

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
    List<PendingWrite> writes,
  ) async {
    final generation = _generation;
    final space = _spaceKey;
    try {
      if (space.startsWith('site:')) {
        final pending = List<PendingWrite>.from(_pending)..addAll(writes);
        await _saveSnapshotAndQueue(space, next, pending, generation);
        if (generation != _generation) return false;
        _pending = pending;
      } else {
        await repository.save(space, next);
        if (generation != _generation) return false;
      }
      _snapshot = next;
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
      _queueHistory(false, () async {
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

  Future<bool> removeHistory(String keyword) => _queueHistory(false, () async {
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

  Future<bool> clearHistory() => _queueHistory(false, () async {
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

  Future<bool> setSkipConfig(String key, SkipConfigEntry config) {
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
  }

  Future<bool> removeSkipConfig(String key) {
    final configs = Map<String, SkipConfigEntry>.from(
      _snapshot?.skipConfigs ?? {},
    );
    if (configs.remove(key) == null) return Future<bool>.value(true);
    return _mutate(
      (_snapshot ?? const PersonalSnapshot()).copyWith(skipConfigs: configs),
      _write('skip.delete', '/api/skipconfigs', key, null),
    );
  }
}

import 'package:flutter/foundation.dart';

import '../data/local_models.dart';
import '../data/local_repository.dart';
import '../data/space_mode.dart';
import 'subscription_fetcher.dart';
import 'subscription_parser.dart';

enum LocalSpaceStatus { idle, previewing, previewReady, applying, error }

/// 本地空间控制器。
///
/// 预览始终写入 `candidate`，只有用户明确应用时才原子替换已提交快照；
/// 失败、取消和断网都不会破坏上次成功数据。
class LocalSpaceController extends ChangeNotifier {
  LocalSpaceController({required this.fetcher, required this.repository});

  final SubscriptionFetcher fetcher;
  final LocalRepository repository;

  AppSpaceMode _mode = AppSpaceMode.server;
  LocalSnapshot? _snapshot;
  LocalSnapshot? _candidate;
  SubscriptionDiff? _diff;
  LocalSpaceStatus _status = LocalSpaceStatus.idle;
  String? _message;
  bool _busy = false;

  AppSpaceMode get mode => _mode;
  LocalSnapshot? get snapshot => _snapshot;
  LocalSnapshot? get candidate => _candidate;
  SubscriptionDiff? get diff => _diff;
  LocalSpaceStatus get status => _status;
  String? get message => _message;
  bool get isBusy => _busy;
  bool get hasCommittedSnapshot => _snapshot != null;

  Future<void> restore() async {
    try {
      final snapshot = await repository.load();
      final mode = await repository.loadMode();
      _snapshot = snapshot;
      _mode = mode;
      _status = LocalSpaceStatus.idle;
      _message = null;
    } on Object {
      _status = LocalSpaceStatus.error;
      _message = '本地订阅读取失败，请检查本机存储后重试。';
    }
    notifyListeners();
  }

  /// 解析到临时快照；不写入仓储，也不改变已提交数据。
  Future<bool> preview(String url) async {
    _busy = true;
    _status = LocalSpaceStatus.previewing;
    _message = null;
    _candidate = null;
    _diff = null;
    notifyListeners();
    try {
      final text = await fetcher.fetch(url);
      final parsed = SubscriptionParser.parse(text);
      final next = parsed.copyWith(url: url.trim());
      final committed = _snapshot;
      _candidate = next;
      _diff = SubscriptionDiff.between(committed, next);
      _status = LocalSpaceStatus.previewReady;
      return true;
    } on SubscriptionFetchException catch (error) {
      _status = LocalSpaceStatus.error;
      _message = error.message;
      return false;
    } on SubscriptionParseException catch (error) {
      _status = LocalSpaceStatus.error;
      _message = error.message;
      return false;
    } on FormatException catch (error) {
      _status = LocalSpaceStatus.error;
      _message = error.message;
      return false;
    } finally {
      _busy = false;
      notifyListeners();
    }
  }

  void cancelPreview() {
    _candidate = null;
    _diff = null;
    _status = _snapshot == null ? LocalSpaceStatus.idle : LocalSpaceStatus.idle;
    _message = null;
    notifyListeners();
  }

  /// 明确应用后才写盘，随后一次性切换当前快照。
  Future<bool> applyPreview() async {
    final next = _candidate;
    if (next == null) {
      _message = '没有待应用的订阅预览';
      notifyListeners();
      return false;
    }
    _busy = true;
    _status = LocalSpaceStatus.applying;
    notifyListeners();
    try {
      await repository.save(next);
      _snapshot = next;
      _mode = AppSpaceMode.local;
      await repository.saveMode(AppSpaceMode.local);
      _candidate = null;
      _diff = null;
      _status = LocalSpaceStatus.idle;
      _message = null;
      return true;
    } on Object catch (error) {
      _status = LocalSpaceStatus.error;
      _message = '写入本地空间失败：${error.toString()}';
      return false;
    } finally {
      _busy = false;
      notifyListeners();
    }
  }

  /// 重建：对已提交订阅重新拉取，仍先进入预览。
  Future<bool> rebuild() async {
    final url = _snapshot?.url;
    if (url == null || url.isEmpty) {
      _message = '当前没有可重建的订阅地址';
      notifyListeners();
      return false;
    }
    return preview(url);
  }

  /// 只改变当前空间，不读写另一空间的账号或数据。
  Future<void> switchMode(AppSpaceMode target) async {
    if (_mode == target) return;
    _mode = target;
    await repository.saveMode(target);
    _candidate = null;
    _diff = null;
    _status = LocalSpaceStatus.idle;
    _message = null;
    notifyListeners();
  }

  /// 清空本地空间；服务器会话由 SessionController 独立管理，不在此处触碰。
  Future<void> clearLocal() async {
    await repository.clear();
    _snapshot = null;
    _candidate = null;
    _diff = null;
    _status = LocalSpaceStatus.idle;
    _message = '本地空间已清空，服务器空间未受影响';
    notifyListeners();
  }
}

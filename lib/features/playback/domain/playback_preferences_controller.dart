import 'package:flutter/foundation.dart';

import '../../../core/network/api_failure.dart';
import '../../live/data/live_playback_policy.dart';
import '../data/playback_preferences.dart';
import '../data/preferences_api.dart';

/// 播放偏好控制器：本地读写为主，站点模式仅同步去广告开关。
/// 保存失败可回退：本地值保持有效，服务器同步失败不吞掉用户操作，
/// 提示后保留待重试语义（下次 load 或再次设置时重试）。
class PlaybackPreferencesController extends ChangeNotifier {
  PlaybackPreferencesController({
    required this.repository,
    required this.spaceKey,
    this.api,
    this.cookieResolver,
  });

  final PlaybackPreferencesRepository repository;
  PreferencesApi? api;
  final String? Function()? cookieResolver;

  String spaceKey;
  PlaybackPreferences _preferences = const PlaybackPreferences();
  bool _loaded = false;
  String? _message;
  bool _busy = false;
  int _generation = 0;
  @override
  void dispose() {
    _generation++;
    super.dispose();
  }

  PlaybackPreferences get preferences => _preferences;
  bool get loaded => _loaded;
  String? get message => _message;
  bool get isBusy => _busy;

  /// 切换账号时重新绑定偏好接口。
  void bind({required String nextSpaceKey, PreferencesApi? nextApi}) {
    api = nextApi;
    if (nextSpaceKey == spaceKey) return;
    _generation++;
    _busy = false;
    spaceKey = nextSpaceKey;
    _loaded = false;
    _preferences = const PlaybackPreferences();
    _message = null;
    notifyListeners();
  }

  Future<void> load() async {
    final generation = _generation;
    try {
      final stored = await repository.load(spaceKey);
      if (generation != _generation) return;
      _preferences = stored ?? const PlaybackPreferences();
      _loaded = true;
      _message = null;
    } on Object catch (error) {
      if (generation != _generation) return;
      // 读取失败不伪装成默认值：保留内存值并给出提示。
      _message = '读取播放偏好失败：${error.toString()}';
    }
    notifyListeners();
    await syncBlockAdFromServer();
  }

  /// 站点模式启动时以服务器为准回读去广告开关；失败保留本地值。
  Future<void> syncBlockAdFromServer() async {
    final generation = _generation;
    final api = this.api;
    final cookie = cookieResolver?.call();
    if (api == null || cookie == null || cookie.isEmpty) return;
    _busy = true;
    notifyListeners();
    try {
      final remote = await api.fetchBlockAd(cookie);
      if (generation != _generation) return;
      if (remote != null) {
        _preferences = _preferences.copyWith(blockAdEnabled: remote);
        await repository.save(spaceKey, _preferences);
        if (generation != _generation) return;
        _message = null;
      }
    } on ApiException catch (error) {
      if (generation != _generation) return;
      if (error.isUnauthorized) {
        _message = '登录状态已失效，播放偏好暂以本地为准';
      } else {
        _message = '同步播放偏好失败，暂以本地为准：${error.message}';
      }
    } on Object catch (error) {
      if (generation != _generation) return;
      _message = '同步播放偏好失败，暂以本地为准：${error.toString()}';
    } finally {
      if (generation == _generation) {
        _busy = false;
        notifyListeners();
      }
    }
  }

  /// 去广告开关：本地先落盘，站点模式再提交服务器；提交失败回退本地值并提示。
  Future<void> setBlockAdEnabled(bool enabled) async {
    final generation = _generation;
    final previous = _preferences;
    _preferences = _preferences.copyWith(blockAdEnabled: enabled);
    notifyListeners();
    try {
      await repository.save(spaceKey, _preferences);
      if (generation != _generation) return;
    } on Object catch (error) {
      if (generation != _generation) return;
      _preferences = previous;
      _message = '保存播放偏好失败，已回退：${error.toString()}';
      notifyListeners();
      return;
    }
    final api = this.api;
    final cookie = cookieResolver?.call();
    if (api == null || cookie == null || cookie.isEmpty) return;
    _busy = true;
    notifyListeners();
    try {
      final confirmed = await api.saveBlockAd(enabled, cookie);
      if (generation != _generation) return;
      if (confirmed != enabled) {
        // 服务器回读与提交不一致：以服务器为准。
        _preferences = _preferences.copyWith(blockAdEnabled: confirmed);
        await repository.save(spaceKey, _preferences);
        if (generation != _generation) return;
      }
      _message = null;
    } on ApiException catch (error) {
      if (generation != _generation) return;
      if (error.isUnauthorized) {
        _message = '登录状态已失效，去广告开关暂以本地为准';
      } else {
        _message = '同步去广告开关失败，暂以本地为准：${error.message}';
      }
    } on Object catch (error) {
      if (generation != _generation) return;
      _message = '同步去广告开关失败，暂以本地为准：${error.toString()}';
    } finally {
      if (generation == _generation) {
        _busy = false;
        notifyListeners();
      }
    }
  }

  Future<void> setSpeed(double speed) => _setLocal(
    () => _preferences.copyWith(
      speed: speed.clamp(
        PlaybackPreferences.minSpeed,
        PlaybackPreferences.maxSpeed,
      ),
    ),
  );

  Future<void> setReverseOrder(bool value) =>
      _setLocal(() => _preferences.copyWith(reverseOrder: value));

  Future<void> setAutoNext(bool value) =>
      _setLocal(() => _preferences.copyWith(autoNext: value));

  Future<void> setLiveAutoReconnect(bool value) =>
      _setLocal(() => _preferences.copyWith(liveAutoReconnect: value));

  /// 直播播放模式：本地先落盘，再同步站点账号偏好；失败保留本地值并提示。
  Future<void> setLivePlaybackMode(LivePlaybackMode mode) async {
    final generation = _generation;
    await _setLocal(() => _preferences.copyWith(livePlaybackMode: mode));
    if (generation != _generation) return;
    final api = this.api;
    final cookie = cookieResolver?.call();
    if (api == null || cookie == null || cookie.isEmpty) return;
    _busy = true;
    notifyListeners();
    try {
      await api.saveLivePlaybackMode(mode, cookie);
      _message = null;
    } on ApiException catch (error) {
      if (generation != _generation) return;
      _message = error.isUnauthorized
          ? '登录状态已失效，直播模式暂以本地为准'
          : '同步直播播放模式失败，暂以本地为准：${error.message}';
    } on Object catch (error) {
      if (generation != _generation) return;
      _message = '同步直播播放模式失败，暂以本地为准：${error.toString()}';
    } finally {
      if (generation == _generation) {
        _busy = false;
        notifyListeners();
      }
    }
  }

  Future<void> setAutoFullscreen(bool value) =>
      _setLocal(() => _preferences.copyWith(autoFullscreen: value));

  Future<void> setPictureMode(PictureMode mode) =>
      _setLocal(() => _preferences.copyWith(pictureMode: mode));
  Future<void> setWideScreen(bool value) =>
      _setLocal(() => _preferences.copyWith(wideScreen: value));

  Future<void> _setLocal(PlaybackPreferences Function() mutate) async {
    final generation = _generation;
    final previous = _preferences;
    final next = mutate();
    if (next == previous) return;
    _preferences = next;
    notifyListeners();
    try {
      await repository.save(spaceKey, _preferences);
      if (generation != _generation) return;
      _message = null;
    } on Object catch (error) {
      if (generation != _generation) return;
      _preferences = previous;
      _message = '保存播放偏好失败，已回退：${error.toString()}';
    }
    notifyListeners();
  }
}

import 'dart:async';

import 'package:flutter/widgets.dart';

import '../../../core/network/api_failure.dart';
import '../../../core/network/api_transport.dart';
import '../data/live_hls_session.dart';
import '../data/live_playback_trace.dart';
import '../../playback/data/media_player_adapter.dart';
import '../../profile/data/personal_models.dart';
import '../../profile/domain/personal_controller.dart';
import '../data/live_api.dart';
import '../data/live_models.dart';
import '../data/live_playback_policy.dart';

enum LivePhase {
  idle,
  loadingSources,
  ready,
  loadingChannels,
  tuning,
  playing,
  paused,
  failed,
}

/// 直播控制器：选台、预检竞态、播放、节目单独立加载与收藏。
/// 直播不写点播进度；预检成功才替换画面；快速切台只接受最后请求。
class LiveController extends ChangeNotifier {
  LiveController({
    required this.adapterFactory,
    this.personal,
    this.api,
    required String? Function() cookieResolver,
    this.proxyBaseResolver,
    this.hlsTransport,
    this.monitorPlayback = false,
    // 独立构造沿用旧版代理默认；应用启动由播放偏好注入（新用户自动模式）。
    this.initialPlaybackMode = LivePlaybackMode.proxy,
  }) : _cookie = cookieResolver,
       _globalMode = initialPlaybackMode;

  final MediaPlayerAdapterFactory adapterFactory;
  final PersonalController? personal;

  LiveApi? api;
  final String? Function() _cookie;
  final Uri? Function()? proxyBaseResolver;

  final ApiTransport? hlsTransport;
  final bool monitorPlayback;
  final LivePlaybackMode initialPlaybackMode;
  StreamSubscription<MediaFailure>? _failures;
  StreamSubscription<PlaybackTick>? _ticks;
  Timer? _stalled, _retry, _stable;
  int _attempts = 0;
  final _tried = <String>{};
  Map<Uri, LiveWindow> _blocked = {};
  void _resetAttempts() {
    _attempts = 0;
    _tried.clear();
    _blocked = {};
  }

  bool _autoReconnect = true;

  void setAutoReconnect(bool value) {
    if (_autoReconnect == value || _disposed) return;
    _autoReconnect = value;
    if (value || !reconnecting) return;
    // 阻止等待计时器以及已经启动但尚未提交画面的重连。
    _tuneSeq++;
    _cancelRecovery();
    _phase = LivePhase.failed;
    _error = '自动重连已关闭，请手动重试或切换频道';
    _currentChannel = null;
    unawaited(_releaseAdapter());
    notifyListeners();
  }

  bool _foreground = true;
  bool get reconnecting => _attempts > 0 && _phase == LivePhase.tuning;
  void setForeground(bool active) {
    _foreground = active;
    if (!active) {
      _stalled?.cancel();
      _stable?.cancel();
      _stable = null;
      return;
    }
    if (_phase == LivePhase.playing) _armWatchdog();
    // 已过期的后台重连可在前台执行，未到点则保留原退避。
    if (reconnecting && _retry?.isActive == false) _resumeRetry();
  }

  void _armWatchdog() {
    _stalled?.cancel();
    if (!monitorPlayback || !_foreground || _phase != LivePhase.playing) return;
    _stalled = Timer(const Duration(seconds: 24), _interrupted);
  }

  void _watch(MediaPlayerAdapter adapter) {
    _failures = adapter.failures.listen((_) {
      if (identical(adapter, _adapter)) _interrupted();
    });
    if (!monitorPlayback) return;
    Duration? last;
    _ticks = adapter.ticks.listen((tick) {
      if (!identical(adapter, _adapter) ||
          tick.position == last ||
          _phase != LivePhase.playing ||
          !_foreground) {
        return;
      }
      last = tick.position;
      _armWatchdog();
      if (_attempts > 0) {
        _stable ??= Timer(const Duration(seconds: 60), () {
          _resetAttempts();
          _stable = null;
        });
      }
    });
    _armWatchdog();
  }

  void _interrupted() {
    final channel = _currentChannel;
    if (_disposed ||
        !_foreground ||
        _phase != LivePhase.playing ||
        channel == null) {
      return;
    }
    final frozen = _hls?.frozen ?? false;
    final failure = _hls?.failure;
    final rejected = _hls?.authorizationRejected ?? false;
    _attempt = channel;
    // 原生播放器可能在停更阈值前报错，也要拦截上次窗口的重播。
    _blocked = _hls?.recoveryWindows ?? _blocked;
    _currentChannel = null;
    _epgSeq++;
    _tuneSeq++;
    unawaited(_releaseAdapter());
    if (rejected) {
      _phase = LivePhase.failed;
      _error = failure;
      _message = null;
      notifyListeners();
      return;
    }
    // 仅在当前订阅内选择同一频道，不按相似名称猜台。
    _tried.add(channel.url);
    for (final other in alternativesFor(channel)) {
      if (_tried.contains(other.url)) continue;
      _attempt = other;
      _blocked = {};
      break;
    }
    _scheduleRecovery(frozen ? '此线路已停止更新，请切换线路或稍后重试' : failure);
  }

  void _scheduleRecovery(String? reason) {
    if (!_autoReconnect || _attempts >= 3) {
      _phase = LivePhase.failed;
      _message = null;
      _error = reason ?? '直播连接中断，请重试或切换频道';
    } else {
      _phase = LivePhase.tuning;
      _error = null;
      _message = '正在重新连接 · ${++_attempts}/3';
      LivePlaybackTrace.event(LiveTraceEvent.recovery, value: _attempts);
      _retry = Timer(Duration(seconds: 1 << (_attempts - 1)), _resumeRetry);
    }
    notifyListeners();
  }

  void _resumeRetry() {
    if (_disposed ||
        !_autoReconnect ||
        !_foreground ||
        !reconnecting ||
        _attempt == null) {
      return;
    }
    _retry?.cancel();
    _retry = null;
    unawaited(tune(_attempt!, recovery: true));
  }

  void _cancelRecovery() {
    _retry?.cancel();
    _retry = null;
    _stable?.cancel();
    _stable = null;
    _stalled?.cancel();
    _resetAttempts();
    _message = null;
  }

  LiveHlsSession? _hls;
  MediaPlayerAdapter? _adapter;
  late final volume = PlaybackVolume(() => _adapter);
  Widget? get surface => _adapter?.surface;
  int _seq = 0;
  int _tuneSeq = 0;
  int _epgSeq = 0;
  bool _disposed = false;

  LivePhase _phase = LivePhase.idle;
  LivePlaybackMode _globalMode;
  final Map<String, LivePlaybackMode> _sourceModes = <String, LivePlaybackMode>{};
  LivePlaybackMode? _temporaryMode;
  LivePlaybackPolicy? _policy;
  bool _requiresUpgrade = false;
  bool _fallbackUsed = false;

  LivePlaybackPolicy? get policy => _policy;
  bool get requiresUpgrade => _requiresUpgrade;

  LivePlaybackMode get effectiveMode => resolveLiveMode(
    temporary: _temporaryMode,
    perSource: _selectedSource == null ? null : _sourceModes[_selectedSource],
    sourceDefault: _policy?.defaultMode,
    global: _globalMode,
    policy: _policy,
  );

  void setGlobalPlaybackMode(LivePlaybackMode mode) {
    if (_disposed || _globalMode == mode) return;
    _globalMode = mode;
    _fallbackUsed = false;
    notifyListeners();
  }

  Future<void> setSourcePlaybackMode(
    String source,
    LivePlaybackMode? mode,
  ) async {
    if (_disposed) return;
    if (mode == null) {
      _sourceModes.remove(source);
    } else {
      _sourceModes[source] = mode;
    }
    _fallbackUsed = false;
    notifyListeners();
    final api = this.api;
    final cookie = _cookie();
    if (api == null || cookie == null || cookie.isEmpty) return;
    try {
      await api.saveLivePreference(source, mode, cookie);
    } on Object {
      // 本地选择仍生效，站点同步失败不阻塞播放。
    }
  }

  void setTemporaryPlaybackMode(LivePlaybackMode? mode) {
    if (_disposed || _temporaryMode == mode) return;
    _temporaryMode = mode;
    _fallbackUsed = false;
    notifyListeners();
  }

  List<LiveSourceEntry> _sources = const <LiveSourceEntry>[];
  String? _selectedSource;
  List<LiveChannelEntry> _channels = const <LiveChannelEntry>[];
  LiveChannelEntry? _currentChannel;
  LiveChannelEntry? _attempt;
  LiveChannelEntry? get failedChannel => _error == null ? null : _attempt;
  List<EpgProgramEntry> _epg = const <EpgProgramEntry>[];
  String? _error;
  String? _message;

  LivePhase get phase => _phase;
  List<LiveSourceEntry> get sources => _sources;
  String? get selectedSource => _selectedSource;
  List<LiveChannelEntry> get channels => _channels;
  LiveChannelEntry? get currentChannel => _currentChannel;
  List<EpgProgramEntry> get epg => _epg;
  double? _transferMbps;
  Timer? _transferExpiry;

  double? get transferMbps => _transferMbps;

  void _sampleTransfer(int bytes, Duration elapsed, int tuneSeq) {
    if (_disposed ||
        tuneSeq != _tuneSeq ||
        bytes <= 0 ||
        elapsed.inMicroseconds <= 0) {
      return;
    }
    _transferMbps = bytes * 8 / elapsed.inMicroseconds;
    _transferExpiry?.cancel();
    _transferExpiry = Timer(const Duration(seconds: 15), () {
      _transferMbps = null;
      if (!_disposed) notifyListeners();
    });
    if (_phase == LivePhase.playing) notifyListeners();
  }

  String? get error => _error;
  String? get message => _message;

  bool get hasFavorite =>
      _currentChannel != null &&
      (personal?.snapshot?.favorites[favoriteKey] != null);

  String get favoriteKey =>
      'live:${resourceKey(_selectedSource ?? '', _currentChannel?.id ?? '')}';

  /// 同一订阅内可确认属于同台的其他线路，按来源顺序返回且 URL 去重。
  List<LiveChannelEntry> alternativesFor(LiveChannelEntry channel) {
    final urls = {channel.url};
    return [
      for (final other in _channels)
        if ((channel.tvgId.trim().isNotEmpty
                ? other.tvgId == channel.tvgId
                : other.tvgId.isEmpty &&
                      channel.name.trim().isNotEmpty &&
                      other.name.trim() == channel.name.trim()) &&
            urls.add(other.url))
          other,
    ];
  }

  /// 频道按分组归并，保持站点顺序。
  Map<String, List<LiveChannelEntry>> get groups {
    final result = <String, List<LiveChannelEntry>>{};
    for (final channel in _channels) {
      result
          .putIfAbsent(channel.groupKey, () => <LiveChannelEntry>[])
          .add(channel);
    }
    return result;
  }

  EpgProgramEntry? get nowProgram {
    final now = DateTime.now();
    for (final program in _epg) {
      if (program.isLive(now)) return program;
    }
    return null;
  }

  void reset() {
    _cancelRecovery();
    _seq++;
    _tuneSeq++;
    _epgSeq++;
    unawaited(_releaseAdapter());
    _sources = [];
    _channels = [];
    _currentChannel = null;
    _attempt = null;
    _selectedSource = null;
    _epg = [];
    _error = null;
    _message = null;
    _phase = LivePhase.idle;
  }

  Future<void> loadSources() async {
    _cancelRecovery();
    _tuneSeq++;
    _epgSeq++;
    _currentChannel = null;
    _attempt = null;
    unawaited(_releaseAdapter());
    final seq = ++_seq;
    _phase = LivePhase.loadingSources;
    _error = null;
    notifyListeners();
    try {
      final sources = await _apiSources();
      if (seq != _seq || _disposed) return;
      final api = this.api;
      final cookie = _cookie();
      if (api != null && cookie != null && cookie.isNotEmpty) {
        try {
          final prefs = await api.fetchLivePreferences(cookie);
          if (seq != _seq || _disposed) return;
          if (prefs.global != null) _globalMode = prefs.global!;
          _sourceModes
            ..clear()
            ..addAll(prefs.sources);
        } on Object {
          // 账号偏好不可用时沿用本地/默认模式。
        }
      }
      _sources = sources.where((source) => !source.disabled).toList();
      if (_sources.isEmpty) {
        _phase = LivePhase.ready;
        _error = null;
        notifyListeners();
        return;
      }
      _phase = LivePhase.ready;
      notifyListeners();
      final first =
          _selectedSource != null &&
              _sources.any((source) => source.key == _selectedSource)
          ? _selectedSource!
          : _sources.first.key;
      await selectSource(first);
    } on ApiException catch (error) {
      if (seq != _seq || _disposed) return;
      _phase = LivePhase.failed;
      _error = error.isUnauthorized ? '登录状态已失效，请重新登录' : error.message;
      notifyListeners();
    } on Object catch (error) {
      if (seq != _seq || _disposed) return;
      _phase = LivePhase.failed;
      _error = '直播源加载失败：${error.toString()}';
      notifyListeners();
    }
  }

  Future<List<LiveSourceEntry>> _apiSources() async {
    final api = this.api;
    if (api == null) {
      throw const ApiException(
        kind: ApiFailureKind.http,
        status: 401,
        message: '登录状态已失效，请重新登录',
      );
    }
    return api.fetchSources(_cookie());
  }

  LiveChannelEntry? get pendingChannel =>
      _phase == LivePhase.tuning ? _attempt : null;
  bool get inPlayback =>
      currentChannel != null ||
      failedChannel != null ||
      _phase == LivePhase.tuning;
  int _refreshId = 0;

  /// 刷新只替换候选列表；播放、节目单和重连继续拥有原频道对象。
  /// null 表示请求已过期，调用方不应提示结果。
  Future<bool?> refreshChannels() async {
    final key = _selectedSource;
    if (_disposed || key == null || !inPlayback) return null;
    final scope = _seq;
    final request = ++_refreshId;
    bool stale() =>
        _disposed || scope != _seq || request != _refreshId || !inPlayback;
    try {
      final result = await _apiChannelsWithPolicy(key);
      if (stale()) return null;
      if (result.channels.isEmpty) return false;
      _policy = result.policy;
      _requiresUpgrade = result.requiresUpgrade;
      _channels = result.channels;
      notifyListeners();
      return true;
    } on Object {
      return stale() ? null : false;
    }
  }

  Future<void> selectSource(String key) async {
    _cancelRecovery();
    final seq = ++_seq;
    _tuneSeq++;
    _epgSeq++;
    _currentChannel = null;
    _attempt = null;
    _error = null;
    unawaited(_releaseAdapter());
    _selectedSource = key;
    _channels = const <LiveChannelEntry>[];
    _epg = const <EpgProgramEntry>[];
    _phase = LivePhase.loadingChannels;
    notifyListeners();
    try {
      final result = await _apiChannelsWithPolicy(key);
      if (seq != _seq || _disposed) return;
      _policy = result.policy;
      _requiresUpgrade = result.requiresUpgrade;
      _fallbackUsed = false;
      _channels = result.channels;
      _phase = LivePhase.ready;
      notifyListeners();
    } on ApiException catch (error) {
      if (seq != _seq || _disposed) return;
      _phase = LivePhase.failed;
      _error = error.isUnauthorized ? '登录状态已失效，请重新登录' : error.message;
      notifyListeners();
    } on Object catch (error) {
      if (seq != _seq || _disposed) return;
      _phase = LivePhase.failed;
      _error = '频道加载失败：${error.toString()}';
      notifyListeners();
    }
  }

  Future<LiveChannelsResult> _apiChannelsWithPolicy(String key) async {
    final api = this.api;
    if (api == null) {
      throw const ApiException(
        kind: ApiFailureKind.http,
        status: 401,
        message: '登录状态已失效，请重新登录',
      );
    }
    return api.fetchChannelsWithPolicy(key, _cookie());
  }

  /// 选台：设备直连绕开站点预检与仅限代理的 HLS 会话；
  /// 自动模式首帧/网络失败最多回退代理一次；快速切台只接受最后请求。
  Future<void> tune(
    LiveChannelEntry channel, {
    bool recovery = false,
    bool? forceProxy,
  }) async {
    if (_disposed || (recovery && !_autoReconnect)) return;
    if (!recovery && forceProxy == null) _fallbackUsed = false;
    if (!recovery) _cancelRecovery();
    final tuneSeq = ++_tuneSeq;
    _attempt = channel;
    _error = null;
    _phase = LivePhase.tuning;
    notifyListeners();

    final mode = resolveLiveMode(
      temporary: forceProxy == true ? LivePlaybackMode.proxy : _temporaryMode,
      perSource: _selectedSource == null ? null : _sourceModes[_selectedSource],
      sourceDefault: _policy?.defaultMode,
      global: _globalMode,
      policy: _policy,
    );
    final isHls = channel.url.startsWith('lt1_') ||
        _policy != null ||
        RegExp(r'\.m3u8(?:[?#]|$)', caseSensitive: false).hasMatch(channel.url);
    final directPlayback = forceProxy != true &&
        isHls &&
        (mode == LivePlaybackMode.direct ||
            (mode == LivePlaybackMode.auto && !_fallbackUsed));

    if (mode == LivePlaybackMode.direct && !isHls) {
      _phase = _currentChannel == null ? LivePhase.failed : LivePhase.playing;
      _error = '解码失败：强制直连仅支持 M3U8 直播流';
      notifyListeners();
      return;
    }

    final LiveStreamKind kind;
    if (directPlayback) {
      // 强制直连与自动直连优先不产生任何站点预检或媒体请求。
      kind = LiveStreamKind.m3u8;
    } else {
      try {
        kind = await _probe(channel);
      } on ApiException catch (error) {
        if (tuneSeq != _tuneSeq || _disposed) return;
        _phase = _currentChannel == null ? LivePhase.failed : LivePhase.playing;
        final message = error.isUnauthorized
            ? '登录状态已失效，请重新登录'
            : error.message;
        _error = _fallbackUsed ? '直连与代理均失败：$message' : message;
        if (recovery &&
            !error.isUnauthorized &&
            !error.isForbidden &&
            !error.isTls) {
          _scheduleRecovery(_error);
          return;
        }
        _message = null;
        _armWatchdog();
        notifyListeners();
        return;
      } on Object {
        if (tuneSeq != _tuneSeq || _disposed) return;
        _phase = _currentChannel == null ? LivePhase.failed : LivePhase.playing;
        _error = _fallbackUsed ? '直连与代理均失败：无法预检此频道' : '无法预检此频道，请切换线路';
        if (recovery) {
          _scheduleRecovery(_error);
          return;
        }
        _armWatchdog();
        notifyListeners();
        return;
      }
    }
    if (tuneSeq != _tuneSeq || _disposed) return;

    _currentChannel = null;
    _epgSeq++;
    _epg = [];
    await _releaseAdapter();
    if (tuneSeq != _tuneSeq || _disposed) return;
    final adapter = adapterFactory();
    _adapter = adapter;
    try {
      var media = directPlayback
          ? Uri.parse(channel.url)
          : _mediaUrl(channel, kind);
      Future<Duration?>? preparing;
      final base = proxyBaseResolver?.call();
      final transport = hlsTransport;
      if (!directPlayback &&
          api != null &&
          base != null &&
          transport != null &&
          kind == LiveStreamKind.m3u8 &&
          media.path == '/api/proxy/m3u8') {
        final hls = LiveHlsSession(
          transport,
          base,
          _cookie,
          blocked: _blocked,
          onMediaTransfer: (bytes, elapsed) =>
              _sampleTransfer(bytes, elapsed, tuneSeq),
        );
        _hls = hls;
        if (adapter is TransportStreamAdapter) {
          preparing = adapter.prepareStream(hls.transportStream(media));
        } else {
          media = await hls.open(media);
        }
        if (tuneSeq != _tuneSeq || _disposed) {
          await hls.close();
          return;
        }
      }
      await (preparing ?? adapter.prepare(media.toString())).timeout(
        liveFirstFrameTimeout,
      );
      if (tuneSeq != _tuneSeq || _disposed) {
        await adapter.release();
        return;
      }
      await volume.restore(adapter);
      if (tuneSeq != _tuneSeq || _disposed) return;
      await adapter.play();
      if (tuneSeq != _tuneSeq || _disposed) return;
      // 首帧都成功才提交当前台。
      _fallbackUsed = false;
      _currentChannel = channel;
      _epg = const <EpgProgramEntry>[];
      _phase = LivePhase.playing;
      _message = null;
      _watch(adapter);
      notifyListeners();
      unawaited(loadEpg(channel));
    } on MediaFailureException catch (error) {
      final reason = _hls?.failure;
      final rejected = _hls?.authorizationRejected ?? false;
      final decodeFailure = error.failure.kind == MediaFailureKind.decode;
      if (identical(adapter, _adapter)) await _releaseAdapter();
      if (tuneSeq != _tuneSeq || _disposed) return;
      final cause = reason ??
          (decodeFailure
              ? '解码失败：${error.failure.message}'
              : '网络错误：${error.failure.message}');
      if (directPlayback &&
          mode == LivePlaybackMode.auto &&
          !recovery &&
          !rejected &&
          !decodeFailure &&
          !_fallbackUsed) {
        await _fallbackToProxy(channel, tuneSeq);
        return;
      }
      _phase = _currentChannel == null ? LivePhase.failed : LivePhase.playing;
      _error = _fallbackUsed ? '直连与代理均播放失败：$cause' : cause;
      if (recovery && !rejected) {
        _scheduleRecovery(_error);
        return;
      }
      _message = null;
      notifyListeners();
    } on Object {
      final rejected = _hls?.authorizationRejected ?? false;
      final failure = _hls?.failure;
      if (identical(adapter, _adapter)) await _releaseAdapter();
      if (tuneSeq != _tuneSeq || _disposed) return;
      final cause = failure ?? '播放初始化失败，请切换线路';
      if (directPlayback &&
          mode == LivePlaybackMode.auto &&
          !recovery &&
          !rejected &&
          !_fallbackUsed) {
        await _fallbackToProxy(channel, tuneSeq);
        return;
      }
      _phase = _currentChannel == null ? LivePhase.failed : LivePhase.playing;
      _error = _fallbackUsed ? '直连与代理均播放失败：$cause' : cause;
      if (recovery && !rejected) {
        _scheduleRecovery(_error);
        return;
      }
      notifyListeners();
    }
  }

  Future<void> _fallbackToProxy(
    LiveChannelEntry channel,
    int tuneSeq,
  ) async {
    if (_disposed || tuneSeq != _tuneSeq) return;
    _fallbackUsed = true;
    LivePlaybackTrace.event(LiveTraceEvent.recovery, value: 1);
    await tune(channel, recovery: false, forceProxy: true);
  }

  Future<LiveStreamKind> _probe(LiveChannelEntry channel) async {
    final client = api;
    if (client == null) throw StateError("站点未连接");
    if (channel.url.startsWith('lt1_')) {
      return client.precheck('', _selectedSource, _cookie(), line: channel.url);
    }
    return client.precheck(channel.url, _selectedSource, _cookie());
  }

  Uri _mediaUrl(LiveChannelEntry channel, LiveStreamKind kind) {
    if (api == null) return Uri.parse(channel.url);
    final base = proxyBaseResolver?.call();
    if (base == null) return Uri.parse(channel.url);
    return api!.mediaUrl(base, channel.url, kind, _selectedSource);
  }

  /// 节目单独立加载：缺失仍播放。
  Future<void> loadEpg(LiveChannelEntry channel) async {
    final epgSeq = ++_epgSeq;
    if (api == null || channel.tvgId.isEmpty) {
      if (!_disposed) {
        _epg = const <EpgProgramEntry>[];
        notifyListeners();
      }
      return;
    }
    try {
      final programs = await api!.fetchEpg(
        _selectedSource ?? '',
        channel.tvgId,
        _cookie(),
      );
      if (epgSeq != _epgSeq || _disposed) return;
      if (_currentChannel?.id != channel.id ||
          _currentChannel?.url != channel.url) {
        return;
      }
      _epg = programs;
      _message = programs.isEmpty ? '暂无节目单，播放不受影响' : null;
    } on Object {
      if (epgSeq != _epgSeq || _disposed) return;
      _epg = const <EpgProgramEntry>[];
      _message = '节目单加载失败，播放不受影响';
    }
    notifyListeners();
  }

  /// 收藏/取消当前台（origin live）。写失败提示但不中断播放。
  Future<void> toggleFavorite() async {
    final personal = this.personal;
    final channel = _currentChannel;
    if (personal == null || channel == null || _selectedSource == null) return;
    final key = favoriteKey;
    if (personal.snapshot?.favorites[key] != null) {
      await personal.removeFavorite(key);
      _message = '已取消收藏';
    } else {
      final ok = await personal.addFavorite(
        FavoriteEntry(
          key: key,
          origin: FavoriteOrigin.live,
          title: channel.name,
          sourceName: _sourceName(),
          year: '',
          cover: channel.logo,
          saveTime: DateTime.now().millisecondsSinceEpoch,
          totalEpisodes: 0,
        ),
      );
      _message = ok ? '已收藏' : '收藏保存失败，可重试';
    }
    notifyListeners();
  }

  String _sourceName() {
    for (final source in _sources) {
      if (source.key == _selectedSource) return source.name;
    }
    return _selectedSource ?? '';
  }

  /// 从收藏返回：按 key 解析来源与频道 id，重建列表后选台。
  Future<void> openFavorite(FavoriteEntry favorite) async {
    final parts = favorite.key.replaceFirst('live:', '').split('+');
    if (parts.length < 2) {
      _error = '收藏身份无效';
      notifyListeners();
      return;
    }
    final sourceKey = parts.first;
    final channelId = parts.sublist(1).join('+');
    await loadSourcesIfNeededThenTune(sourceKey, channelId);
  }

  Future<void> loadSourcesIfNeededThenTune(
    String sourceKey,
    String channelId,
  ) async {
    if (_sources.isEmpty ||
        !_sources.any((source) => source.key == sourceKey)) {
      await loadSources();
    }
    if (!_sources.any((source) => source.key == sourceKey)) {
      _error = '收藏的直播来源已不可用';
      notifyListeners();
      return;
    }
    if (_selectedSource != sourceKey || _channels.isEmpty) {
      await selectSource(sourceKey);
    }
    for (final channel in _channels) {
      if (channel.id == channelId) {
        await tune(channel);
        return;
      }
    }
    _error = '收藏的频道不在当前列表中';
    notifyListeners();
  }

  /// 关闭直播：释放适配器与旧链接；本地/站点状态保留供返回。
  Future<void> stop() async {
    _refreshId++;
    _cancelRecovery();
    _tuneSeq++;
    _epgSeq++;
    _attempt = null;
    _error = null;
    _currentChannel = null;
    await _releaseAdapter();
    if (_disposed) return;
    _phase = LivePhase.ready;
    notifyListeners();
  }

  Future<void> pause() async {
    if (_phase != LivePhase.playing) return;
    _cancelRecovery();
    final seq = _tuneSeq;
    _phase = LivePhase.paused;
    await _adapter?.pause();
    if (_disposed || seq != _tuneSeq) return;
    notifyListeners();
  }

  Future<void> play() async {
    if (_phase != LivePhase.paused) return;
    final seq = _tuneSeq;
    await _adapter?.play();
    if (_disposed || seq != _tuneSeq) return;
    _phase = LivePhase.playing;
    _armWatchdog();
    notifyListeners();
  }

  Future<void> _releaseAdapter() async {
    _transferExpiry?.cancel();
    _transferExpiry = null;
    _transferMbps = null;
    _stalled?.cancel();
    _stable?.cancel();
    _stable = null;
    unawaited(_failures?.cancel());
    _failures = null;
    unawaited(_ticks?.cancel());
    _ticks = null;
    final adapter = _adapter;
    _adapter = null;
    final hls = _hls;
    _hls = null;
    await hls?.close();
    await adapter?.release();
  }

  Future<void> close() async {
    if (_disposed) return;
    _disposed = true;
    _cancelRecovery();
    await _releaseAdapter();
    dispose();
  }

  @override
  void dispose() {
    _cancelRecovery();
    if (!_disposed) unawaited(_releaseAdapter());
    _disposed = true;
    super.dispose();
  }
}

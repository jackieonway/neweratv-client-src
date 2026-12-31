import 'dart:async';

import 'package:flutter/foundation.dart' show mapEquals;
import 'package:flutter/widgets.dart';

import '../../../core/network/api_failure.dart';
import '../../profile/data/personal_models.dart';
import '../../profile/domain/personal_controller.dart';
import '../data/detail_api.dart';
import '../data/media_player_adapter.dart';
import '../data/playback_models.dart';
import 'playback_preferences_controller.dart';

/// 点播播放状态机。
///
/// 关键不变式：
/// - 点播身份 `source+id`；显式选集不被任何自动逻辑替换。
/// - 只有确认可定位（时长已知）后才做恢复 seek。
/// - 暂停、切后台与离开前补写观看记录；缺集绝不覆盖旧进度。
/// - 换源：新源详情预加载、集名匹配、新首帧与记录写成功后才提交身份，
///   任一步失败保留旧源继续播放。
class PlaybackController extends ChangeNotifier {
  PlaybackController({
    required this.loader,
    required this.personal,
    required this.adapterFactory,
    this.preferences,
    this.onUnauthorized,
    this.sourceCandidates,
    this.lookupSourceCandidates,
    this.canWriteProgress,
  });

  final DetailLoader loader;
  final PersonalController personal;
  final MediaPlayerAdapterFactory adapterFactory;
  final PlaybackPreferencesController? preferences;
  final VoidCallback? onUnauthorized;
  final bool Function()? canWriteProgress;

  /// 搜索页已经拿到的候选，独立于换源前的详情核对。
  final List<PlaybackTarget> Function(String title, String excludeSource)?
  sourceCandidates;
  final Future<List<PlaybackTarget>> Function(String title)?
  lookupSourceCandidates;

  Future<List<PlaybackTarget>> availableSources(PlaybackMedia current) async {
    if (_disposed || !identical(current, _media)) return const [];
    final seq = _seq;
    final candidates = <(String, String), PlaybackTarget>{};
    void add(Iterable<PlaybackTarget> targets) {
      for (final target in targets) {
        if (target.source.isNotEmpty &&
            target.id.isNotEmpty &&
            target.source != current.source &&
            (current.year.isEmpty ||
                target.year.isEmpty ||
                current.year == target.year) &&
            _normalize(target.title) == _normalize(current.title)) {
          candidates[(target.source, target.id)] = target;
        }
      }
    }

    add(sourceCandidates?.call(current.title, current.source) ?? const []);
    final lookup = lookupSourceCandidates;
    if (lookup != null) {
      try {
        add(await lookup(current.title));
      } on Object {
        if (candidates.isEmpty) rethrow;
      }
    }
    if (_disposed || seq != _seq || !identical(current, _media)) {
      return const [];
    }
    return candidates.values.toList(growable: false);
  }

  /// 只计时已有详情读取，绝不预播放、提交媒体或写入进度。
  Future<Duration?> measureSource(PlaybackTarget target) async {
    final seq = _seq;
    final current = _media;
    if (_disposed ||
        current == null ||
        _normalize(current.title) != _normalize(target.title)) {
      return null;
    }
    final clock = Stopwatch()..start();
    try {
      final detail = await loader.load(target);
      clock.stop();
      if (_disposed ||
          seq != _seq ||
          !identical(_media, current) ||
          detail.source != target.source ||
          detail.id != target.id ||
          detail.episodes.isEmpty) {
        return null;
      }
      return clock.elapsed;
    } on Object {
      return null;
    }
  }

  MediaPlayerAdapter? _adapter;
  late final volume = PlaybackVolume(() => _adapter);
  StreamSubscription<PlaybackTick>? _tickSub;
  StreamSubscription<MediaFailure>? _failureSub;
  Timer? _autosaveTimer;
  int _seq = 0;
  bool _disposed = false;

  PlaybackPhase _phase = PlaybackPhase.idle;
  PlaybackMedia? _media;
  PlaybackTarget? _lastTarget;
  int _selectedEpisode = 0;
  Duration _position = Duration.zero;
  Duration? _duration;
  PlaybackError? _error;
  Duration? _resumeAt;
  bool _resumeApplied = false;
  String _searchTitle = '';
  Duration _lastSavedAt = Duration.zero;
  PlayRecordEntry? _progressBase;
  bool _recordExists = false;
  int _recordEpisode = 0;

  // 每集会话内的跳过守卫：手动回看不重复强跳。
  bool _userSeekedThisEpisode = false;
  bool _outroTriggered = false;
  bool _holdOutroAfterSeek = false;
  int _userSeeksInFlight = 0;

  // 换源会话：独立于主 seq，失败保留旧源。
  bool _switching = false;
  int _switchSeq = 0;
  String? _switchMessage;

  PlaybackPhase get phase => _phase;
  PlaybackMedia? get media => _media;
  int get selectedEpisode => _selectedEpisode;
  Duration get position => _position;
  Duration? get duration => _duration;
  PlaybackError? get error => _error;
  bool get resumeApplied => _resumeApplied;

  /// 当前适配器画面；假适配器为 null，页面据此显示占位。
  Widget? adapterSurface() => _adapter?.surface;

  /// 详情加载后：是否存在可恢复的观看记录（用于续看横幅）。
  bool get recordExists => _recordExists;
  int get recordEpisode => _recordEpisode;

  /// 换源会话进行中；结果提示（成功/失败/要求重选）经 [switchMessage]。
  bool get switching => _switching;
  String? get switchMessage => _switchMessage;

  bool get autoNextEnabled => preferences?.preferences.autoNext ?? true;
  double get speed => preferences?.preferences.speed ?? 1.0;

  /// 旧记录指向的进度（同一集时可用）。
  Duration? get recordedPosition {
    if (!_recordExists || _recordEpisode - 1 != _selectedEpisode) return null;
    final record = personal.snapshot?.records[_media?.key ?? ''];
    if (record == null || record.playTime <= 0) return null;
    return Duration(seconds: record.playTime);
  }

  SkipConfigEntry? get _skipConfig =>
      personal.snapshot?.skipConfigs[_media?.key ?? ''];

  Future<void> open(PlaybackTarget target, {bool autoPlay = true}) async {
    final seq = ++_seq;
    _cancelSwitch();
    // 账号资料是异步恢复的。确保播放启动前已经拿到本地跳过配置，
    // 避免 Android 快速点击进入播放时以空配置开始首集。
    if (!personal.loaded && personal.snapshot == null) {
      await personal.restore();
      if (_disposed || seq != _seq) return;
    }
    _media = null;
    _lastTarget = target;
    _recordExists = false;
    _recordEpisode = 0;
    _selectedEpisode = 0;
    _searchTitle = target.searchTitle.isEmpty
        ? target.title
        : target.searchTitle;
    _error = null;
    _switchMessage = null;
    _resumeApplied = false;
    _resumeAt = null;
    _position = Duration.zero;
    _duration = null;
    _phase = PlaybackPhase.loadingDetail;
    notifyListeners();
    await _releaseAdapter();
    if (_disposed || seq != _seq) return;

    try {
      final media = await loader.load(target);
      if (seq != _seq || _disposed) return;
      _media = media;
    } on ApiException catch (error) {
      if (seq != _seq || _disposed) return;
      _phase = PlaybackPhase.failed;
      _error = _authError(error);
      if (error.isUnauthorized) onUnauthorized?.call();
      notifyListeners();
      return;
    } on Object catch (error) {
      if (seq != _seq || _disposed) return;
      _phase = PlaybackPhase.failed;
      _error = PlaybackError(
        kind: PlaybackErrorKind.network,
        message: '详情加载失败：${error.toString()}',
      );
      notifyListeners();
      return;
    }

    final media = _media!;
    if (media.episodeCount == 0) {
      _phase = PlaybackPhase.failed;
      _error = const PlaybackError(
        kind: PlaybackErrorKind.emptySource,
        message: '该来源没有可播放的视频分集',
      );
      notifyListeners();
      return;
    }
    // 观看记录决定默认集与恢复点；显式选集（target.episode）优先。
    final record = personal.snapshot?.records[media.key];
    _progressBase = record;
    _recordExists = record != null;
    _recordEpisode = record?.index ?? 0;
    final explicit = target.episode;
    if (explicit != null && (explicit < 1 || explicit > media.episodeCount)) {
      _phase = PlaybackPhase.failed;
      _error = PlaybackError(
        kind: PlaybackErrorKind.missingEpisode,
        message: '第 $explicit 集不存在，该来源共 ${media.episodeCount} 集',
      );
      notifyListeners();
      return;
    }
    if (explicit == null &&
        record != null &&
        record.index > media.episodeCount) {
      // 记录指向的集已失效：不覆盖旧进度，只报错。
      _phase = PlaybackPhase.failed;
      _error = PlaybackError(
        kind: PlaybackErrorKind.missingEpisode,
        message:
            '观看记录指向第 ${record.index} 集，但该来源只剩 ${media.episodeCount} 集；旧进度已保留',
      );
      notifyListeners();
      return;
    }
    final start = explicit ?? (record?.index ?? 1);
    _selectedEpisode = start - 1;
    if (record != null && record.index == start && record.playTime > 0) {
      _resumeAt = Duration(seconds: record.playTime);
    }
    _phase = PlaybackPhase.ready;
    notifyListeners();
    if (autoPlay && !_disposed && seq == _seq) {
      await _startMedia(seq, media.episodes[_selectedEpisode], _resumeAt);
    }
  }

  PlaybackError _authError(ApiException error) {
    if (error is EmptyPlaybackDetail) {
      return PlaybackError(
        kind: PlaybackErrorKind.emptySource,
        message: error.message,
      );
    }
    if (error.isUnauthorized) {
      return const PlaybackError(
        kind: PlaybackErrorKind.auth,
        message: '登录状态已失效，请重新登录',
      );
    }
    if (error.message.contains('NEWERATV_PASSWORD')) {
      return PlaybackError(
        kind: PlaybackErrorKind.siteWarning,
        message: error.message,
      );
    }
    return PlaybackError(
      kind: PlaybackErrorKind.network,
      message: error.message,
    );
  }

  /// 显式选择某集（0 起）。恢复点只属于旧记录集，换集从零开始。
  Future<void> selectEpisode(int index, {bool automatic = false}) async {
    final media = _media;
    if (media == null || !media.hasEpisode(index)) {
      // 缺集请求：不覆盖旧进度。
      _error = PlaybackError(
        kind: PlaybackErrorKind.missingEpisode,
        message: '第 ${index + 1} 集不存在，该来源共 ${media?.episodeCount ?? 0} 集',
      );
      notifyListeners();
      return;
    }
    final seq = ++_seq;
    _cancelSwitch();
    if (_position > Duration.zero &&
        (_phase == PlaybackPhase.playing || _phase == PlaybackPhase.paused)) {
      await savePosition();
      if (_disposed || seq != _seq) return;
    }
    if (!automatic) _progressBase = personal.snapshot?.records[media.key];
    _selectedEpisode = index;
    _resetEpisodeSession();
    notifyListeners();
    await _startMedia(seq, media.episodes[index], null);
  }

  /// 网络或解码失败后重试同集，继续使用当前已确认的进度。
  Future<void> retryPlayback() async {
    if (_disposed || _phase != PlaybackPhase.failed) return;
    final media = _media;
    if (media != null &&
        media.hasEpisode(_selectedEpisode) &&
        _error?.kind != PlaybackErrorKind.missingEpisode) {
      final seq = ++_seq;
      _cancelSwitch();
      _error = null;
      await _startMedia(seq, media.episodes[_selectedEpisode], _position);
    } else if (_lastTarget case final target?) {
      await open(target);
    }
  }

  /// 下一集；末集不越界（返回 false，不覆盖记录）。
  Future<bool> nextEpisode() async {
    final media = _media;
    if (media == null) return false;
    final next = _selectedEpisode + 1;
    if (!media.hasEpisode(next)) return false;
    await selectEpisode(next);
    return true;
  }

  /// 上一集；第 1 集不越界。
  Future<bool> previousEpisode() async {
    final media = _media;
    if (media == null) return false;
    final prev = _selectedEpisode - 1;
    if (prev < 0) return false;
    await selectEpisode(prev);
    return true;
  }

  /// 从旧记录恢复：同源同集 + 记录进度。只在可定位后生效。
  Future<void> resumeFromRecord() async {
    final media = _media;
    if (media == null) return;
    final record = personal.snapshot?.records[media.key];
    if (record == null) return;
    final index = record.index - 1;
    if (!media.hasEpisode(index)) {
      _error = PlaybackError(
        kind: PlaybackErrorKind.missingEpisode,
        message:
            '观看记录指向第 ${record.index} 集，但该来源只剩 ${media.episodeCount} 集；旧进度已保留',
      );
      notifyListeners();
      return;
    }
    if (index == _selectedEpisode &&
        _resumeApplied &&
        mapEquals(record.toJson(), _progressBase?.toJson())) {
      return;
    }
    _progressBase = record;
    final seq = ++_seq;
    _cancelSwitch();
    _selectedEpisode = index;
    _resumeAt = record.playTime > 0 ? Duration(seconds: record.playTime) : null;
    _resumeApplied = false;
    _position = _resumeAt ?? Duration.zero;
    _duration = null;
    _error = null;
    notifyListeners();
    await _startMedia(seq, media.episodes[index], _resumeAt);
  }

  void _resetEpisodeSession() {
    _resumeApplied = false;
    _resumeAt = null;
    _position = Duration.zero;
    _duration = null;
    _error = null;
    _userSeekedThisEpisode = false;
    _outroTriggered = false;
    _holdOutroAfterSeek = false;
  }

  void _bindListeners(MediaPlayerAdapter adapter) {
    final seq = _seq;
    _tickSub = adapter.ticks.listen((tick) {
      if (seq != _seq || _disposed) return;
      _position = tick.position;
      if (tick.duration != null && tick.duration! > Duration.zero) {
        _duration = tick.duration;
      }
      _maybeAutoAdvance();
      notifyListeners();
    });
    _failureSub = adapter.failures.listen((failure) {
      if (seq != _seq || _disposed) return;
      _phase = PlaybackPhase.failed;
      _error = PlaybackError(
        kind: failure.kind == MediaFailureKind.decode
            ? PlaybackErrorKind.decode
            : PlaybackErrorKind.network,
        message: failure.message,
      );
      notifyListeners();
    });
  }

  Future<void> _startMedia(int seq, String url, Duration? resumeAt) async {
    await _releaseAdapter();
    if (_disposed || seq != _seq) return;
    final adapter = adapterFactory();
    _adapter = adapter;
    _phase = PlaybackPhase.loadingMedia;
    _lastSavedAt = Duration.zero;
    notifyListeners();

    _bindListeners(adapter);

    try {
      final duration = await adapter.prepare(url);
      if (seq != _seq || _disposed) {
        await adapter.release();
        return;
      }
      _duration = duration;
      await _applyOpeningPosition(adapter, duration, resumeAt);
      if (seq != _seq || _disposed) return;
      await volume.restore(adapter);
      if (seq != _seq || _disposed) return;
      await adapter.setSpeed(speed);
      if (seq != _seq || _disposed) return;
      await adapter.play();
      if (seq != _seq || _disposed) return;
      _phase = PlaybackPhase.playing;
      _startAutosave(seq);
    } on MediaFailureException catch (error) {
      if (seq != _seq || _disposed) return;
      _phase = PlaybackPhase.failed;
      _error = PlaybackError(
        kind: error.failure.kind == MediaFailureKind.decode
            ? PlaybackErrorKind.decode
            : PlaybackErrorKind.network,
        message: error.failure.message,
      );
    } on Object catch (error) {
      if (seq != _seq || _disposed) return;
      _phase = PlaybackPhase.failed;
      _error = PlaybackError(
        kind: PlaybackErrorKind.decode,
        message: '播放初始化失败：${error.toString()}',
      );
    }
    notifyListeners();
  }

  /// 片头/恢复点统一落位：续看优先于跳片头；手动回看不重复强跳。
  Future<void> _applyOpeningPosition(
    MediaPlayerAdapter adapter,
    Duration? duration,
    Duration? resumeAt,
  ) async {
    if (duration == null || duration <= Duration.zero) return;
    final cfg = _skipConfig;
    final intro =
        cfg != null &&
            cfg.enable &&
            cfg.introTime > 0 &&
            cfg.introTime <= duration.inSeconds
        ? cfg.introTime
        : 0;
    final introAt = Duration(seconds: intro);
    Duration? target;
    if (resumeAt != null && resumeAt >= introAt) {
      target = resumeAt;
    } else if (intro > 0 && !_userSeekedThisEpisode) {
      target = introAt;
    }
    if (target == null) return;
    if (target >= duration) return;
    await adapter.seekTo(target);
    _position = target;
    if (resumeAt != null && target == resumeAt) _resumeApplied = true;
  }

  /// 片尾自动连播：position 到达片尾线或总长时推进；
  /// 末集不越界，自动连播关闭则停在本集。
  void _maybeAutoAdvance() {
    if (_disposed ||
        _phase != PlaybackPhase.playing ||
        _userSeeksInFlight > 0) {
      return;
    }
    final duration = _duration;
    if (duration == null || duration <= Duration.zero) return;
    if (_outroTriggered) return;
    final outroStart = _outroStart(duration);
    if (outroStart == null || _position < outroStart) {
      _holdOutroAfterSeek = false;
    }
    final atOutro =
        outroStart != null && !_holdOutroAfterSeek && _position >= outroStart;
    final atEnd = _position >= duration;
    if (!atOutro && !atEnd) return;
    _outroTriggered = true;
    _advanceAfterCompletion();
  }

  Future<void> _advanceAfterCompletion() async {
    final media = _media;
    final next = _selectedEpisode + 1;
    if (media == null || !media.hasEpisode(next) || !autoNextEnabled) {
      // 末集或未开启自动连播：停在本集结尾并补写。
      await pause();
      return;
    }
    await selectEpisode(next, automatic: true);
  }

  void _startAutosave(int seq) {
    _autosaveTimer?.cancel();
    // 5 秒周期补写：离开/中断时进度丢失上限不超过验收阈值 5 秒。
    _autosaveTimer = Timer.periodic(const Duration(seconds: 5), (timer) async {
      if (seq != _seq || _disposed) return;
      if (_phase != PlaybackPhase.playing) return;
      final upload = timer.tick % 3 == 0;
      if ((_position - _lastSavedAt).abs() < const Duration(seconds: 2)) {
        if (upload) personal.flushPending();
        return;
      }
      await savePosition(upload: upload);
    });
  }

  Future<void> play() async {
    if (_phase != PlaybackPhase.paused) return;
    final seq = _seq;
    await _adapter?.play();
    if (_disposed || seq != _seq) return;
    _phase = PlaybackPhase.playing;
    notifyListeners();
  }

  /// 暂停 = 停止播放 + 立即补写。
  Future<void> pause() async {
    if (_phase != PlaybackPhase.playing) return;
    final seq = _seq;
    await _adapter?.pause();
    if (_disposed || seq != _seq) return;
    _phase = PlaybackPhase.paused;
    notifyListeners();
    await savePosition();
  }

  /// 长按仅作用于当前适配器，不改写用户偏好。
  Future<void> temporarySpeed(bool active) async {
    if (_disposed) return;
    await _adapter?.setSpeed(active ? 2.0 : speed);
  }

  Future<void> setSpeed(double value) async {
    await preferences?.setSpeed(value);
    if (_disposed) return;
    await _adapter?.setSpeed(speed);
    notifyListeners();
  }

  Future<void> seekTo(Duration target) async {
    final duration = _duration;
    if (duration == null || duration <= Duration.zero) {
      // 尚不可定位：拒绝乱跳，保持当前位置。
      return;
    }
    if (target < Duration.zero) target = Duration.zero;
    if (target > duration) target = duration;
    await _adapter?.seekTo(target);
    if (_disposed) return;
    _position = target;
    notifyListeners();
  }

  Duration? _outroStart(Duration duration) {
    final cfg = _skipConfig;
    if (cfg == null ||
        !cfg.enable ||
        cfg.outroTime <= 0 ||
        cfg.outroTime > duration.inSeconds ||
        cfg.introTime < 0 ||
        cfg.introTime > duration.inSeconds) {
      return null;
    }
    final start = duration - Duration(seconds: cfg.outroTime);
    if (start <= Duration(seconds: cfg.introTime)) return null;
    return start;
  }

  /// 手动定位允许观看片头片尾，不由跳过策略立刻移走。
  Future<void> seekByUser(Duration target) async {
    _userSeekedThisEpisode = true;
    final duration = _duration;
    final outroStart = duration == null ? null : _outroStart(duration);
    _holdOutroAfterSeek = outroStart != null && target >= outroStart;
    _userSeeksInFlight++;
    try {
      await seekTo(target);
    } finally {
      _userSeeksInFlight--;
    }
  }

  SkipConfigEntry? get skipConfiguration => _skipConfig;

  /// 仅将区间写入当前账号的当前来源与影片身份。
  Future<bool> saveSkipConfiguration(SkipConfigEntry config) async {
    final media = _media;
    if (_disposed ||
        media == null ||
        config.introTime < 0 ||
        config.outroTime < 0) {
      return false;
    }
    final duration = _duration;
    if (config.enable &&
        duration != null &&
        duration > Duration.zero &&
        (config.introTime > duration.inSeconds ||
            config.outroTime > duration.inSeconds ||
            Duration(seconds: config.introTime + config.outroTime) >=
                duration)) {
      return false;
    }
    final ok = await personal.setSkipConfig(media.key, config);
    if (!_disposed && identical(media, _media)) {
      if (ok &&
          config.enable &&
          config.introTime > 0 &&
          !_userSeekedThisEpisode &&
          _position < Duration(seconds: config.introTime)) {
        final adapter = _adapter;
        if (adapter != null) {
          await adapter.seekTo(Duration(seconds: config.introTime));
          if (_disposed || !identical(media, _media)) return false;
          _position = Duration(seconds: config.introTime);
        }
      }
      // 标记片尾时已在跳过区间，本次播放仍允许继续看到结尾。
      if (ok && duration != null) {
        final start = _outroStart(duration);
        _holdOutroAfterSeek = start != null && _position >= start;
      }
      notifyListeners();
    }
    return ok;
  }

  Future<bool> deleteSkipConfiguration() async {
    final media = _media;
    if (_disposed || media == null || _switching) return false;
    final ok = await personal.removeSkipConfig(media.key);
    if (!_disposed && identical(media, _media)) {
      if (ok) _holdOutroAfterSeek = false;
      notifyListeners();
    }
    return ok;
  }

  /// 换源仅在核实作品与分集后预加载；提交前不写入目标来源的进度。
  Future<void> switchSource(PlaybackTarget target) async {
    final media = _media;
    if (media == null ||
        _switching ||
        _disposed ||
        _phase == PlaybackPhase.loadingDetail ||
        _phase == PlaybackPhase.loadingMedia ||
        target.source == media.source) {
      return;
    }
    final switchSeq = ++_switchSeq;
    final episode = _selectedEpisode;
    bool isCurrent() => switchSeq == _switchSeq && !_disposed;
    _switching = true;
    _switchMessage = null;
    notifyListeners();

    MediaPlayerAdapter? candidate;
    try {
      final next = await loader.load(target);
      if (!isCurrent()) return;
      if (next.source != target.source ||
          next.id != target.id ||
          !_sameWork(media, next)) {
        _finishSwitch('无法确认两个来源是同一作品，已保留当前来源');
        return;
      }
      final index = _matchingEpisode(media, episode, next);
      if (index == null) {
        _finishSwitch('新来源没有可确认的同一集，已保留当前来源');
        return;
      }

      final adapter = candidate = adapterFactory();
      final duration = await adapter.prepare(next.episodes[index]);
      if (!isCurrent()) return;
      final carried = duration != null && _position < duration
          ? _position
          : Duration.zero;
      if (carried > Duration.zero) await adapter.seekTo(carried);
      if (!isCurrent()) return;
      await volume.restore(adapter);
      if (!isCurrent()) return;
      await adapter.setSpeed(speed);
      if (!isCurrent()) return;
      if (!await savePosition()) {
        if (isCurrent()) _finishSwitch('当前进度保存失败，已保留当前来源，请重试');
        return;
      }
      if (!isCurrent()) return;
      var paused = _phase == PlaybackPhase.paused;
      if (!paused) await adapter.play();
      if (!isCurrent()) return;
      if (!paused && _phase == PlaybackPhase.paused) {
        await adapter.pause();
        if (!isCurrent()) return;
        paused = true;
      }

      final oldAdapter = _adapter;
      final seq = ++_seq;
      unawaited(_tickSub?.cancel());
      unawaited(_failureSub?.cancel());
      _adapter = adapter;
      candidate = null;
      _media = next;
      _selectedEpisode = index;
      _resetEpisodeSession();
      _duration = duration;
      _position = carried;
      _lastSavedAt = carried;
      _resumeAt = null;
      _resumeApplied = carried > Duration.zero;
      _error = null;
      final record = personal.snapshot?.records[next.key];
      _progressBase = record;
      _recordExists = record != null;
      _recordEpisode = record?.index ?? 0;
      _phase = paused ? PlaybackPhase.paused : PlaybackPhase.playing;
      _bindListeners(adapter);
      _startAutosave(seq);
      _finishSwitch(
        '已切换到来源 ${next.sourceName.isEmpty ? next.source : next.sourceName}',
      );
      await oldAdapter?.release();
    } on ApiException catch (error) {
      if (isCurrent()) _finishSwitch(_authError(error).message);
    } on MediaFailureException catch (error) {
      if (isCurrent()) _finishSwitch('换源失败，已保留当前来源：${error.failure.message}');
    } on Object {
      if (isCurrent()) _finishSwitch('换源失败，已保留当前来源，请重试');
    } finally {
      await candidate?.release();
    }
  }

  static String _normalize(String text) =>
      text.trim().replaceAll(RegExp(r'\s+'), ' ').toLowerCase();

  static bool _sameWork(PlaybackMedia a, PlaybackMedia b) {
    final title = _normalize(a.title);
    if (title.isEmpty || title != _normalize(b.title)) return false;
    final firstId = a.doubanId ?? 0;
    final secondId = b.doubanId ?? 0;
    if (firstId > 0 && secondId > 0) return firstId == secondId;
    final year = _normalize(a.year);
    if (!RegExp(r'^\d{4}$').hasMatch(year) || year != _normalize(b.year)) {
      return false;
    }
    final poster = a.poster.trim();
    final description = _normalize(a.desc);
    return (poster.isNotEmpty && poster == b.poster.trim()) ||
        (description.isNotEmpty && description == _normalize(b.desc));
  }

  static int? _matchingEpisode(PlaybackMedia a, int index, PlaybackMedia b) {
    if (a.episodeCount == 1 && b.episodeCount == 1) return 0;
    if (index >= a.episodeTitles.length) return null;
    final title = _normalize(a.episodeTitles[index]);
    if (title.isEmpty ||
        a.episodeTitles.where((s) => _normalize(s) == title).length != 1) {
      return null;
    }
    final matches = [
      for (var i = 0; i < b.episodeTitles.length && i < b.episodeCount; i++)
        if (_normalize(b.episodeTitles[i]) == title) i,
    ];
    return matches.length == 1 ? matches.single : null;
  }

  void _cancelSwitch() {
    _switchSeq++;
    _switching = false;
    _switchMessage = null;
  }

  void _finishSwitch(String message) {
    _switching = false;
    _switchMessage = message;
    notifyListeners();
  }

  /// 写观看记录。缺集（所选集已不在 episodes 内）直接拒绝，不覆盖旧进度。
  Future<bool> _writeRecord({
    required bool upload,
    required PlaybackMedia media,
    required int index,
    required Duration position,
    required Duration? duration,
  }) async {
    if (canWriteProgress?.call() == false || !media.hasEpisode(index)) {
      return false;
    }
    _lastSavedAt = position;
    final record = PlayRecordEntry(
      key: media.key,
      title: media.title,
      sourceName: media.sourceName,
      cover: media.poster,
      year: media.year,
      index: index + 1,
      totalEpisodes: media.episodeCount,
      playTime: position.inSeconds,
      totalTime: duration?.inSeconds ?? 0,
      saveTime: DateTime.now().millisecondsSinceEpoch,
      searchTitle: _searchTitle,
    );
    // 回前台可能已经采用其他设备的进度，旧播放器不能再用当前时间覆盖它。
    final saved = await personal.upsertRecord(
      record,
      upload: upload,
      canSave: () => mapEquals(
        personal.snapshot?.records[media.key]?.toJson(),
        _progressBase?.toJson(),
      ),
    );
    if (saved && _media == media) _progressBase = record;
    return saved;
  }

  Future<bool> savePosition({bool upload = true}) async {
    final media = _media;
    if (media == null) return false;
    return _writeRecord(
      upload: upload,
      media: media,
      index: _selectedEpisode,
      position: _position,
      duration: _duration,
    );
  }

  /// 切后台补写（AppLifecycleState.paused/inactive 时调用）。
  Future<void> onAppLifecyclePaused() async {
    if (_phase == PlaybackPhase.playing || _phase == PlaybackPhase.paused) {
      await savePosition();
    }
  }

  Future<void> _releaseAdapter() async {
    _autosaveTimer?.cancel();
    _autosaveTimer = null;
    // 订阅取消是即发即弃：广播流订阅的 cancel Future 在部分环境
    // （测试 FakeAsync）不保证及时完成，不作为释放链路的一部分。
    _tickSub?.cancel();
    _tickSub = null;
    _failureSub?.cancel();
    _failureSub = null;
    final adapter = _adapter;
    _adapter = null;
    await adapter?.release();
  }

  /// 播放页与详情页共用控制器。返回详情时只关闭媒体，允许再次选集。
  Future<void> stopPlayback() async {
    if (_disposed) return;
    _seq++;
    _cancelSwitch();
    if (_phase == PlaybackPhase.playing || _phase == PlaybackPhase.paused) {
      await savePosition();
      _recordExists = personal.snapshot?.records[_media?.key] != null;
      _recordEpisode = _selectedEpisode + 1;
    }
    await _releaseAdapter();
    if (!_disposed && _media != null) {
      _phase = PlaybackPhase.ready;
      _resumeApplied = false;
      notifyListeners();
    }
  }

  Future<void> close() async {
    if (_disposed) return;
    await stopPlayback();
    if (!_disposed) dispose();
  }

  @override
  void dispose() {
    _disposed = true;
    _autosaveTimer?.cancel();
    super.dispose();
  }
}

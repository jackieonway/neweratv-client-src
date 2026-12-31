import '../../live/data/live_playback_policy.dart';

enum PictureMode {
  contain('适应屏幕'),
  cover('填充屏幕'),
  wide('16 : 9'),
  classic('4 : 3');

  const PictureMode(this.label);
  final String label;
}

/// 播放偏好。与跳过配置（personal.skipConfigs）分开存储；
/// 去广告偏好同步 `/api/user/preferences`，直播播放模式同步 `/api/live/preferences`。
class PlaybackPreferences {
  const PlaybackPreferences({
    this.speed = 1.0,
    this.reverseOrder = false,
    this.autoNext = true,
    this.liveAutoReconnect = true,
    this.livePlaybackMode = LivePlaybackMode.auto,
    bool wideScreen = false,
    PictureMode? pictureMode,
    this.autoFullscreen = false,
    this.blockAdEnabled,
  }) : pictureMode =
           pictureMode ??
           (wideScreen ? PictureMode.cover : PictureMode.contain);

  /// 播放倍速（0.5–3.0）。
  final double speed;

  /// 分集列表倒序显示。
  final bool reverseOrder;

  /// 自动连播（播完自动下一集；末集不越界）。
  final bool autoNext;

  /// 直播断流后允许重连；关闭时只保留手动重试。
  final bool liveAutoReconnect;

  /// 直播播放模式（自动优先直连、强制直连、强制代理）。
  final LivePlaybackMode livePlaybackMode;

  /// 宽屏画面（信箱裁切切换）。
  final PictureMode pictureMode;
  bool get wideScreen => pictureMode == PictureMode.cover;

  /// 有在播直播时，横屏自动打开沉浸控制层。
  final bool autoFullscreen;

  /// 去广告开关。站点模式以服务器回读为准；null 表示尚未取得权威值。
  final bool? blockAdEnabled;

  PlaybackPreferences copyWith({
    double? speed,
    bool? reverseOrder,
    bool? autoNext,
    bool? liveAutoReconnect,
    LivePlaybackMode? livePlaybackMode,
    bool? wideScreen,
    PictureMode? pictureMode,
    bool? autoFullscreen,
    bool? blockAdEnabled,
    bool blockAdCleared = false,
  }) => PlaybackPreferences(
    speed: speed ?? this.speed,
    reverseOrder: reverseOrder ?? this.reverseOrder,
    autoNext: autoNext ?? this.autoNext,
    liveAutoReconnect: liveAutoReconnect ?? this.liveAutoReconnect,
    livePlaybackMode: livePlaybackMode ?? this.livePlaybackMode,
    pictureMode:
        pictureMode ??
        (wideScreen == null
            ? this.pictureMode
            : wideScreen
            ? PictureMode.cover
            : PictureMode.contain),
    autoFullscreen: autoFullscreen ?? this.autoFullscreen,
    blockAdEnabled: blockAdCleared
        ? null
        : (blockAdEnabled ?? this.blockAdEnabled),
  );

  static const double minSpeed = 0.5;
  static const double maxSpeed = 3.0;

  bool get speedValid => speed >= minSpeed && speed <= maxSpeed;

  Map<String, dynamic> toJson() => <String, dynamic>{
    'speed': speed,
    'reverseOrder': reverseOrder,
    'autoNext': autoNext,
    'liveAutoReconnect': liveAutoReconnect,
    'livePlaybackMode': livePlaybackMode.name,
    'wideScreen': wideScreen,
    if (pictureMode == PictureMode.wide || pictureMode == PictureMode.classic)
      'pictureMode': pictureMode.name,
    'autoFullscreen': autoFullscreen,
    if (blockAdEnabled != null) 'blockAdEnabled': blockAdEnabled,
  };

  static PlaybackPreferences fromJson(Map<String, dynamic> json) =>
      PlaybackPreferences(
        speed: (json['speed'] as num?)?.toDouble() ?? 1.0,
        reverseOrder: json['reverseOrder'] is bool
            ? json['reverseOrder'] as bool
            : false,
        autoNext: json['autoNext'] is bool ? json['autoNext'] as bool : true,
        liveAutoReconnect: json['liveAutoReconnect'] != false,
        // 旧偏好迁移：明确开启直连转自动模式，关闭或未设置保留代理；新用户自动模式。
        livePlaybackMode: LivePlaybackMode.parse(json['livePlaybackMode']) ??
            switch (json['liveDirectConnect']) {
              true => LivePlaybackMode.auto,
              false => LivePlaybackMode.proxy,
              _ => LivePlaybackMode.auto,
            },
        pictureMode: PictureMode.values
            .where((v) => v.name == json['pictureMode'])
            .firstOrNull,
        wideScreen: json['wideScreen'] is bool
            ? json['wideScreen'] as bool
            : false,
        autoFullscreen: json['autoFullscreen'] == true,
        blockAdEnabled: json['blockAdEnabled'] is bool
            ? json['blockAdEnabled'] as bool
            : null,
      );
}

/// 偏好持久化仓储（独立于个人资料库文件，与跳过配置分开）。
abstract class PlaybackPreferencesRepository {
  Future<PlaybackPreferences?> load(String spaceKey);
  Future<void> save(String spaceKey, PlaybackPreferences preferences);
}

class InMemoryPlaybackPreferencesRepository
    implements PlaybackPreferencesRepository {
  final Map<String, PlaybackPreferences> _store =
      <String, PlaybackPreferences>{};

  @override
  Future<PlaybackPreferences?> load(String spaceKey) async => _store[spaceKey];

  @override
  Future<void> save(String spaceKey, PlaybackPreferences preferences) async {
    _store[spaceKey] = preferences;
  }
}

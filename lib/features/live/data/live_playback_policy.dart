import 'live_models.dart';

/// 直播播放模式（与服务端 P03 `PlaybackMode` 契约一致）。
enum LivePlaybackMode {
  auto('自动', '直连优先，失败回退一次'),
  direct('强制直连', '不请求站点预检与代理'),
  proxy('强制代理', '由站点转发媒体，不私自改为直连');

  const LivePlaybackMode(this.label, this.description);

  final String label;
  final String description;

  static LivePlaybackMode? parse(Object? value) => switch (value) {
    'auto' => LivePlaybackMode.auto,
    'direct' => LivePlaybackMode.direct,
    'proxy' => LivePlaybackMode.proxy,
    LivePlaybackMode() => value,
    _ => null,
  };
}

/// 服务端 `/api/live/channels` 下发的来源播放策略（P03）。
class LivePlaybackPolicy {
  const LivePlaybackPolicy({
    this.allowedModes = const [
      LivePlaybackMode.auto,
      LivePlaybackMode.direct,
      LivePlaybackMode.proxy,
    ],
    this.defaultMode,
    this.private = false,
    this.deviceOnly = false,
    this.probeAllowed = true,
    this.autoDisableAllowed = false,
    this.probeIntervalHours = 6,
    this.autoRecovery = true,
    this.probeWhenSourceDisabled = false,
  });

  final List<LivePlaybackMode> allowedModes;
  final LivePlaybackMode? defaultMode;
  final bool private;
  final bool deviceOnly;
  final bool probeAllowed;
  final bool autoDisableAllowed;
  final int probeIntervalHours;
  final bool autoRecovery;
  final bool probeWhenSourceDisabled;

  bool allows(LivePlaybackMode mode) => allowedModes.contains(mode);

  factory LivePlaybackPolicy.fromJson(Map<String, dynamic> json) {
    final rawModes = json['allowedModes'];
    final modes = rawModes is List
        ? rawModes
            .map(LivePlaybackMode.parse)
            .whereType<LivePlaybackMode>()
            .toList()
        : <LivePlaybackMode>[];
    final allowed = modes.isEmpty
        ? const [
            LivePlaybackMode.auto,
            LivePlaybackMode.direct,
            LivePlaybackMode.proxy,
          ]
        : modes;
    return LivePlaybackPolicy(
      allowedModes: allowed,
      defaultMode: LivePlaybackMode.parse(json['defaultMode']),
      private: json['private'] == true,
      deviceOnly: json['deviceOnly'] == true,
      probeAllowed: json['probeAllowed'] != false,
      autoDisableAllowed: json['autoDisableAllowed'] == true,
      probeIntervalHours: (json['probeIntervalHours'] as num?)?.toInt() ?? 6,
      autoRecovery: json['autoRecovery'] != false,
      probeWhenSourceDisabled: json['probeWhenSourceDisabled'] == true,
    );
  }
}

/// `/api/live/channels` 的增量结果：策略与旧端升级提示。
class LiveChannelsResult {
  const LiveChannelsResult({
    this.channels = const <LiveChannelEntry>[],
    this.policy,
    this.requiresUpgrade = false,
  });

  final List<LiveChannelEntry> channels;
  final LivePlaybackPolicy? policy;
  final bool requiresUpgrade;
}

/// 首帧等待上限（与 Web P04 一致，8 秒）。
const Duration liveFirstFrameTimeout = Duration(seconds: 8);

/// 先按权限和允许模式过滤，再按临时选择、用户分源偏好、来源默认、
/// 用户全局、站点默认依次取首个有效值。
LivePlaybackMode resolveLiveMode({
  LivePlaybackMode? temporary,
  LivePlaybackMode? perSource,
  LivePlaybackMode? sourceDefault,
  LivePlaybackMode? global,
  LivePlaybackMode siteDefault = LivePlaybackMode.auto,
  LivePlaybackPolicy? policy,
}) {
  final candidates = <LivePlaybackMode?>[
    temporary,
    perSource,
    sourceDefault,
    global,
    siteDefault,
  ];
  for (final candidate in candidates) {
    if (candidate != null &&
        (policy == null || policy.allows(candidate))) {
      return candidate;
    }
  }
  return policy?.allowedModes.firstOrNull ?? LivePlaybackMode.auto;
}

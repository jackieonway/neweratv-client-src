import 'package:flutter/material.dart';

import '../data/live_playback_policy.dart';

/// 手机、电视焦点与桌面共用的直播播放模式选择器。
Future<LivePlaybackMode?> chooseLivePlaybackMode(
  BuildContext context, {
  required LivePlaybackMode current,
  LivePlaybackPolicy? policy,
}) => showDialog<LivePlaybackMode>(
  context: context,
  builder: (dialog) => AlertDialog(
    title: const Text('直播播放模式'),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final mode in LivePlaybackMode.values)
          if (policy == null || policy.allows(mode))
            Semantics(
              selected: mode == current,
              child: ListTile(
                title: Text(mode.label),
                subtitle: Text(mode.description),
                selected: mode == current,
                onTap: () => Navigator.pop(dialog, mode),
              ),
            ),
      ],
    ),
  ),
);

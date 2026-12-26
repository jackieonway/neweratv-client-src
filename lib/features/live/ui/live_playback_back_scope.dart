import 'dart:async';

import 'package:flutter/material.dart';

import '../domain/live_controller.dart';

/// 路由上的弹层由 Navigator 先处理；处于直播页时，再退出播放会话。
class LivePlaybackBackScope extends StatelessWidget {
  const LivePlaybackBackScope({
    super.key,
    required this.controller,
    required this.active,
    required this.canLeaveLobby,
    required this.onLeaveLobby,
    required this.child,
  });

  final LiveController controller;
  final bool active;
  final bool canLeaveLobby;
  final VoidCallback onLeaveLobby;
  final Widget child;

  bool get _inPlayback => active && controller.inPlayback;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: controller,
    child: child,
    builder: (context, content) => PopScope<void>(
      canPop: !_inPlayback && canLeaveLobby,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (_inPlayback) {
          unawaited(controller.stop());
        } else if (!canLeaveLobby) {
          onLeaveLobby();
        }
      },
      child: content!,
    ),
  );
}

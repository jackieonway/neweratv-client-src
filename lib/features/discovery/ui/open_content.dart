import 'package:flutter/material.dart';

import '../../playback/data/playback_models.dart';
import '../data/discovery_models.dart';
import '../domain/discovery_controller.dart';

/// 解析期间保留原页面，取消后即使站点稍后返回也不再跳转。
Future<PlaybackTarget?> resolveContent(
  BuildContext context,
  DiscoveryController discovery,
  DiscoveryItem item,
) async {
  final site = discovery.siteId;
  final navigator = Navigator.of(context);
  final origin = ModalRoute.of(context);
  if (origin?.isCurrent == false) return null;
  final pending = discovery.resolveHome(item);
  final needsLookup = item.sourceId.isEmpty || item.id.isEmpty;
  final dialog = !needsLookup
      ? null
      : DialogRoute<void>(
          context: context,
          builder: (context) => Dialog(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(24, 24, 24, 12),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  ContentLoading(title: item.title, label: '正在匹配播放源…'),
                  const SizedBox(height: 12),
                  TextButton(
                    autofocus: true,
                    onPressed: () => Navigator.pop(context),
                    child: const Text('取消'),
                  ),
                ],
              ),
            ),
          ),
        );
  PlaybackTarget? target;
  var failed = false;
  try {
    if (dialog != null) {
      final dismissed = navigator.push(dialog);
      target = await Future.any([
        pending,
        dismissed.then<PlaybackTarget?>((_) => null),
      ]);
      if (!dialog.isCurrent) return null;
    } else {
      target = await pending;
    }
  } catch (_) {
    if (dialog != null && !dialog.isCurrent) return null;
    failed = true;
  } finally {
    if (dialog != null && dialog.isActive && navigator.mounted) {
      navigator.removeRoute(dialog);
    }
  }
  if (!context.mounted ||
      site != discovery.siteId ||
      origin?.isCurrent == false) {
    return null;
  }
  if (target == null) {
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(failed ? '片源查询失败，请重试' : '暂无匹配的播放源')));
  }
  return target;
}

class ContentLoading extends StatelessWidget {
  const ContentLoading({super.key, required this.title, required this.label});
  final String title, label;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Semantics(
      liveRegion: true,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const SizedBox.square(
            dimension: 32,
            child: CircularProgressIndicator(strokeWidth: 3),
          ),
          const SizedBox(height: 16),
          Text(
            title,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: theme.textTheme.titleMedium,
          ),
          const SizedBox(height: 6),
          Text(label, style: theme.textTheme.bodyMedium),
        ],
      ),
    );
  }
}

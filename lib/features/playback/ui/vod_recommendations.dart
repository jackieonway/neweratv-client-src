import 'package:neweratv/features/playback/data/playback_models.dart';
import 'package:neweratv/features/discovery/data/discovery_models.dart';

import 'dart:async';

import 'package:flutter/material.dart';

import '../../../core/navigation/app_destination.dart';
import '../../discovery/domain/discovery_controller.dart';
import '../../shell/workspace.dart';
import '../../discovery/ui/content_poster.dart';
import '../../../core/theme/player_v2.dart';

/// 推荐只有作品元数据时，按片名查找可用资源，不将榜单 ID 当成片源 ID。
class VodRecommendations extends StatefulWidget {
  const VodRecommendations({
    super.key,
    required this.discovery,
    required this.currentTitle,
    required this.beforeSearch,
  });

  final DiscoveryController discovery;
  final String currentTitle;
  final Future<bool> Function() beforeSearch;

  @override
  State<VodRecommendations> createState() => _VodRecommendationsState();
}

class _VodRecommendationsState extends State<VodRecommendations> {
  bool _navigating = false;

  @override
  void initState() {
    super.initState();
    final discovery = widget.discovery;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || discovery.api == null) return;
      if (discovery.featured.isEmpty &&
          !discovery.isFeaturedLoading &&
          discovery.featuredError == null) {
        unawaited(discovery.loadFeatured());
      }
    });
  }

  Future<void> _search(WorkspaceNavigation links, DiscoveryItem item) async {
    if (_navigating) return;
    setState(() => _navigating = true);
    try {
      final launch = links.openDetail;
      PlaybackTarget? target;
      if (launch != null) {
        final site = widget.discovery.siteId;
        try {
          target = await widget.discovery.resolveHome(item);
        } on Exception {
          if (mounted && site == widget.discovery.siteId) {
            ScaffoldMessenger.of(context)
                .showSnackBar(const SnackBar(content: Text('片源查询失败，请重试')));
          }
          return;
        }
        if (!mounted ||
            site != widget.discovery.siteId ||
            ModalRoute.isCurrentOf(context) == false) {
          return;
        }
        if (target == null) {
          ScaffoldMessenger.of(context)
              .showSnackBar(const SnackBar(content: Text('暂无匹配的播放源')));
          return;
        }
      }
      if (!await widget.beforeSearch() || !mounted) return;
      final navigator = Navigator.of(context);
      navigator.popUntil((route) => route.isFirst);
      if (launch != null && target != null) {
        launch(navigator.overlay!.context, target);
      } else {
        links.navigate(AppDestination.search, item.title.trim());
      }
    } finally {
      if (mounted) setState(() => _navigating = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final links = context
        .dependOnInheritedWidgetOfExactType<WorkspaceNavigation>();
    final discovery = widget.discovery;
    if (links == null) return const SizedBox.shrink();
    return ListenableBuilder(
      listenable: discovery,
      builder: (context, _) {
        if (discovery.api == null) return const SizedBox.shrink();
        final seen = <String>{widget.currentTitle.trim()};
        final items = discovery.featured
            .where(
              (item) =>
                  item.title.trim().isNotEmpty && seen.add(item.title.trim()),
            )
            .take(6)
            .toList();
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              '相关推荐',
              style: TextStyle(
                color: PlayerPalette.of(context).ink,
                fontSize: 19,
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 10),
            if (discovery.isFeaturedLoading && items.isEmpty)
              const LinearProgressIndicator()
            else if (items.isEmpty && discovery.featuredError != null)
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton(
                  onPressed: () => discovery.loadFeatured(forceNetwork: true),
                  child: const Text('重试加载推荐'),
                ),
              )
            else if (items.isEmpty)
              const Text('暂无其他推荐'),
            if (items.isNotEmpty)
              LayoutBuilder(
                builder: (context, bounds) {
                  final columns =
                      MediaQuery.orientationOf(context) == Orientation.landscape
                      ? 4
                      : 2;
                  final w = (bounds.maxWidth - 12 * (columns - 1)) / columns;
                  return SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      spacing: 12,
                      children: [
                        for (final item in items)
                          InkWell(
                            key: ValueKey((
                              'vod-recommendation',
                              item.title.trim(),
                            )),
                            onTap: _navigating
                                ? null
                                : () => _search(links, item),
                            child: SizedBox(
                              width: w,
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  ClipRRect(
                                    borderRadius: BorderRadius.circular(12),
                                    child: SizedBox(
                                      height: w / 1.65,
                                      child: Stack(
                                        fit: StackFit.expand,
                                        children: [
                                          ContentPoster(
                                            url: item.poster,
                                            api: discovery.api,
                                            proxyType: discovery.proxyType,
                                          ),
                                          Container(
                                            alignment: Alignment.bottomLeft,
                                            padding: const EdgeInsets.all(10),
                                            decoration: const BoxDecoration(
                                              gradient: LinearGradient(
                                                begin: Alignment.topCenter,
                                                end: Alignment.bottomCenter,
                                                colors: [
                                                  Colors.transparent,
                                                  Colors.black87,
                                                ],
                                              ),
                                            ),
                                            child: Text(
                                              item.title,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: const TextStyle(
                                                color: Colors.white,
                                                fontWeight: FontWeight.bold,
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                  const SizedBox(height: 5),
                                  Text(
                                    item.caption,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      color: PlayerPalette.of(context).muted,
                                      fontSize: 12,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                      ],
                    ),
                  );
                },
              ),
          ],
        );
      },
    );
  }
}

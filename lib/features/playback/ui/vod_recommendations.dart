import 'package:neweratv/features/playback/data/playback_models.dart';
import 'package:neweratv/features/discovery/data/discovery_models.dart';

import 'dart:async';

import 'package:flutter/material.dart';

import '../../../core/navigation/app_destination.dart';
import '../../discovery/domain/discovery_controller.dart';
import '../../discovery/domain/related_titles.dart';
import '../../shell/workspace.dart';
import '../../discovery/ui/content_poster.dart';
import '../../discovery/ui/open_content.dart';
import '../../../core/theme/player_v2.dart';

/// 推荐只有作品元数据时，按片名查找可用资源，不将榜单 ID 当成片源 ID。
class VodRecommendations extends StatefulWidget {
  const VodRecommendations({
    super.key,
    required this.discovery,
    required this.currentTitle,
    this.category = '',
    this.genres = '',
    this.year = '',
    this.doubanId,
    required this.beforeSearch,
  });

  final DiscoveryController discovery;
  final String currentTitle, category, genres, year;
  final int? doubanId;
  final Future<bool> Function() beforeSearch;

  @override
  State<VodRecommendations> createState() => _VodRecommendationsState();
}

class _VodRecommendationsState extends State<VodRecommendations> {
  bool _navigating = false;

  // 播放心跳频繁触发页面重建，只有片目信息或发现数据变化时才需要重新排序。
  List<DiscoveryItem>? _ranked;

  void _onDiscoveryChanged() => setState(() => _ranked = null);

  @override
  void dispose() {
    widget.discovery.removeListener(_onDiscoveryChanged);
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    widget.discovery.addListener(_onDiscoveryChanged);
    _load();
  }

  @override
  void didUpdateWidget(VodRecommendations oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.discovery != oldWidget.discovery) {
      oldWidget.discovery.removeListener(_onDiscoveryChanged);
      widget.discovery.addListener(_onDiscoveryChanged);
    }
    final reload =
        widget.discovery != oldWidget.discovery ||
        widget.category != oldWidget.category ||
        widget.genres != oldWidget.genres;
    if (reload ||
        widget.currentTitle != oldWidget.currentTitle ||
        widget.year != oldWidget.year ||
        widget.doubanId != oldWidget.doubanId) {
      _ranked = null;
    }
    if (reload) _load();
  }

  void _load() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final discovery = widget.discovery;
      if (discovery.api == null) return;
      final query = relatedQuery(widget.category, widget.genres);
      if (query != null) unawaited(discovery.loadRelated(query));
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
        target = await resolveContent(context, widget.discovery, item);
        if (!mounted || target == null) return;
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
    if (links == null || discovery.api == null) return const SizedBox.shrink();
    final items = _ranked ??= discovery.recommendations(
      title: widget.currentTitle,
      category: widget.category,
      genres: widget.genres,
      year: widget.year,
      doubanId: widget.doubanId,
    );
    final loading =
        discovery.isFeaturedLoading ||
        discovery.loadingRelated(relatedQuery(widget.category, widget.genres));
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
        if (loading && items.isEmpty)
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
                        onTap: _navigating ? null : () => _search(links, item),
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
  }
}

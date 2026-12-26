import 'package:flutter/material.dart';

import '../../playback/data/playback_models.dart';
import '../data/search_models.dart';
import '../../discovery/domain/discovery_controller.dart';
import '../../discovery/ui/content_poster.dart';
import '../../../core/theme/player_v2.dart';

/// 搜索结果卡：标题+来源+年份+集数，同名跨年条目并列展示不合并。
/// 点击进入详情/播放（阶段 9 接入）；未接入口时诚实提示。
class SearchResultCard extends StatelessWidget {
  const SearchResultCard({
    super.key,
    required this.item,
    this.onOpen,
    this.discovery,
  });
  final DiscoveryController? discovery;

  final SearchResult item;
  final void Function(PlaybackTarget target)? onOpen;

  @override
  Widget build(BuildContext context) {
    final p = PlayerPalette.of(context);
    return Semantics(
      button: true,
      label: '影片 ${item.title}（${item.sourceName} ${item.year}）',
      child: InkWell(
        onTap: () {
          final handler = onOpen;
          if (handler == null) {
            // 未装配播放入口时保留诚实占位，不伪造跳转。
            ScaffoldMessenger.of(context)
                .showSnackBar(SnackBar(content: Text('播放入口未装配：${item.title}')));
            return;
          }
          handler(
            PlaybackTarget(
              source: item.source,
              id: item.id,
              title: item.title,
              poster: item.poster,
              sourceName: item.sourceName,
              year: item.year,
              searchTitle: item.title,
            ),
          );
        },
        borderRadius: BorderRadius.circular(10),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: SizedBox.expand(
                  child: ContentPoster(
                    url: item.poster,
                    api: discovery?.api,
                    proxyType: discovery?.proxyType ?? '',
                  ),
                ),
              ),
            ),
            const SizedBox(height: 6),
            Text(
              item.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: p.ink,
                fontWeight: FontWeight.bold,
                fontSize: 16,
                height: 1.4,
              ),
            ),
            Text(
              '${item.sourceName} · ${item.year.isEmpty ? '未知年份' : item.year}'
              '${item.episodes.isEmpty ? '' : ' · ${item.episodes.length} 集'}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 12, color: p.muted, height: 1.4),
            ),
          ],
        ),
      ),
    );
  }
}

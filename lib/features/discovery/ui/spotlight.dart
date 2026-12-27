import 'package:flutter/material.dart';

import '../../../core/widgets/dawn_layout.dart';
import 'dawn_poster.dart';
import '../../profile/data/personal_models.dart';
import '../data/discovery_models.dart';
import '../data/discovery_api.dart';
import 'content_poster.dart';

class Spotlight extends StatefulWidget {
  const Spotlight({
    super.key,
    required this.items,
    required this.recent,
    required this.resume,
    required this.search,
    this.connect,
    this.loading = false,
    this.api,
    this.proxyType = '',
  });
  final List<DiscoveryItem> items;
  final DiscoveryApi? api;
  final String proxyType;
  final PlayRecordEntry? recent;
  final VoidCallback resume;
  final ValueChanged<DiscoveryItem> search;
  final VoidCallback? connect;
  final bool loading;
  @override
  State<Spotlight> createState() => _SpotlightState();
}

class _SpotlightState extends State<Spotlight> {
  int _index = 0;
  @override
  void didUpdateWidget(Spotlight oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.recent?.key != widget.recent?.key ||
        oldWidget.items.firstOrNull?.id != widget.items.firstOrNull?.id) {
      _index = 0;
    }
  }

  @override
  Widget build(BuildContext context) {
    final phone = !widePage(context);
    final offset = widget.recent == null ? 0 : 1;
    final count = (widget.items.length + offset).clamp(1, 5);
    final index = _index % count;
    final record = index == 0 ? widget.recent : null;
    final item = index >= offset && widget.items.isNotEmpty
        ? widget.items[index - offset]
        : null;
    final empty = record == null && item == null;
    final title = record?.title ?? item?.title ?? 'NewEraTV';
    final meta = [
      if ((record?.year ?? item?.year ?? '').isNotEmpty)
        record?.year ?? item!.year,
      if (record != null && record.totalEpisodes > 0)
        '全 ${record.totalEpisodes} 集',
      if (item != null && item.category.isNotEmpty) item.category,
      if (item != null && item.rate.isNotEmpty) '评分 ${item.rate}',
    ].join('    ·    ');
    final primary = record != null
        ? widget.resume
        : item != null
        ? () => widget.search(item)
        : widget.connect;
    return GestureDetector(
      onTap: primary,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(17),
        child: SizedBox(
          height: phone ? 300 : 355,
          child: Stack(
            fit: StackFit.expand,
            children: [
              ContentPoster(
                placeholderAlignment: const Alignment(0, -.7),
                url: record?.cover ?? item?.poster ?? '',
                api: widget.api,
                proxyType: widget.proxyType,
              ),
              Container(
                padding: const EdgeInsets.all(23),
                decoration: const BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [Colors.transparent, Color(0xda020614)],
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    Text(
                      meta.isEmpty ? '本周精选' : meta,
                      style: const TextStyle(color: Colors.white),
                    ),
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: phone ? 30 : 40,
                        fontWeight: FontWeight.w800,
                        color: Colors.white,
                      ),
                    ),
                    const SizedBox(height: 10),
                    Text(
                      record != null
                          ? '第 ${record.index} 集　·　已看 ${record.playTime ~/ 60} 分钟'
                          : empty
                          ? '连接站点后浏览内容'
                          : '今日推荐',
                      style: const TextStyle(color: Colors.white70),
                    ),
                    const SizedBox(height: 16),
                    FilledButton.icon(
                      style: dawnAction(),
                      onPressed: primary,
                      icon: const Icon(Icons.play_arrow),
                      label: Text(
                        record != null
                            ? '续看第 ${record.index} 集'
                            : empty
                            ? '连接站点'
                            : '立即播放',
                      ),
                    ),
                  ],
                ),
              ),
              if (count > 1)
                Positioned(
                  right: 8,
                  top: 5,
                  child: Material(
                    color: Colors.black38,
                    borderRadius: BorderRadius.circular(24),
                    child: Row(
                      children: [
                        IconButton(
                          tooltip: '上一部',
                          color: Colors.white,
                          onPressed: () => setState(
                            () => _index = (index + count - 1) % count,
                          ),
                          icon: const Icon(Icons.chevron_left),
                        ),
                        Text(
                          '${(index + 1).toString().padLeft(2, '0')} / ${count.toString().padLeft(2, '0')}',
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 12,
                          ),
                        ),
                        IconButton(
                          tooltip: '下一部',
                          color: Colors.white,
                          onPressed: () =>
                              setState(() => _index = (index + 1) % count),
                          icon: const Icon(Icons.chevron_right),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class ResumeCard extends StatelessWidget {
  const ResumeCard({
    super.key,
    required this.record,
    required this.onTap,
    this.api,
    this.proxyType = '',
  });
  final PlayRecordEntry record;
  final VoidCallback onTap;
  final DiscoveryApi? api;
  final String proxyType;
  @override
  Widget build(BuildContext context) {
    return DawnPoster(
      title: record.title,
      url: record.cover,
      caption: '第 ${record.index} 集 · 已看 ${record.playTime ~/ 60} 分钟',
      api: api,
      proxyType: proxyType,
      progress: record.totalTime > 0
          ? record.playTime / record.totalTime
          : null,
      tap: onTap,
    );
  }
}

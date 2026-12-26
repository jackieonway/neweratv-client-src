import 'package:flutter/material.dart';

import 'content_poster.dart';
import '../data/discovery_api.dart';
import '../data/discovery_models.dart';

/// 海报加载失败时保留片名与文字信息，不因单张图失败阻塞整栏。
class PosterImage extends StatelessWidget {
  const PosterImage({
    super.key,
    required this.rawUrl,
    required this.title,
    required this.api,
    required this.proxyType,
  });

  final String rawUrl;
  final String title;
  final DiscoveryApi? api;
  final String proxyType;

  @override
  Widget build(BuildContext context) {
    return AspectRatio(
      aspectRatio: 1.9,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(10),
        child: ContentPoster(url: rawUrl, api: api, proxyType: proxyType),
      ),
    );
  }
}

class MediaCard extends StatelessWidget {
  const MediaCard({
    super.key,
    required this.item,
    required this.api,
    required this.proxyType,
    required this.onTap,
  });

  final DiscoveryItem item;
  final DiscoveryApi? api;
  final String proxyType;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    label: '影片 ${item.title}',
    child: InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // 高度受限（如精选横滑区）时海报收缩让出文字空间，避免溢出。
          Flexible(
            child: AspectRatio(
              aspectRatio: 1.9,
              child: PosterImage(
                rawUrl: item.poster,
                title: item.title,
                api: api,
                proxyType: proxyType,
              ),
            ),
          ),
          const SizedBox(height: 6),
          Text(
            item.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.titleMedium,
          ),
          if (item.rate.isNotEmpty || item.year.isNotEmpty)
            Text(
              '${item.rate} ${item.year}'.trim(),
              style: Theme.of(context).textTheme.labelSmall,
            ),
        ],
      ),
    ),
  );
}

class SectionIssue extends StatelessWidget {
  const SectionIssue({super.key, required this.message, required this.onRetry});

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 10),
    child: Row(
      children: [
        Expanded(
          child: Text(
            message,
            style: Theme.of(context).textTheme.bodyMedium
                ?.copyWith(color: Theme.of(context).colorScheme.error),
          ),
        ),
        TextButton(onPressed: onRetry, child: const Text('重试')),
      ],
    ),
  );
}

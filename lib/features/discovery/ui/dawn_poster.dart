import 'package:flutter/material.dart';

import '../../../core/theme/player_v2.dart';
import '../../../core/widgets/dawn_layout.dart';
import '../data/discovery_api.dart';
import 'content_poster.dart';

class DawnGrid extends StatelessWidget {
  const DawnGrid(this.children, {super.key});
  final List<Widget> children;
  @override
  Widget build(BuildContext context) {
    final n = widePage(context) ? 4 : 2;
    return LayoutBuilder(
      builder: (_, b) => Wrap(
        spacing: 12,
        runSpacing: 15,
        children: [
          for (final child in children)
            SizedBox(width: (b.maxWidth - 12 * (n - 1)) / n, child: child),
        ],
      ),
    );
  }
}

class DawnPoster extends StatelessWidget {
  const DawnPoster({
    super.key,
    required this.title,
    required this.url,
    required this.caption,
    required this.tap,
    this.api,
    this.proxyType = '',
    this.progress,
  });
  final String title, url, caption, proxyType;
  final VoidCallback tap;
  final DiscoveryApi? api;
  final double? progress;
  @override
  Widget build(BuildContext context) => InkWell(
    onTap: tap,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AspectRatio(
          aspectRatio: 1.65,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(11),
            child: Stack(
              fit: StackFit.expand,
              children: [
                ContentPoster(url: url, api: api, proxyType: proxyType),
                Container(
                  padding: const EdgeInsets.all(10),
                  alignment: Alignment.bottomLeft,
                  decoration: const BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [Colors.transparent, Colors.black87],
                    ),
                  ),
                  child: Text(
                    title,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                if (progress != null)
                  Positioned(
                    left: 0,
                    right: 0,
                    bottom: 0,
                    child: LinearProgressIndicator(
                      minHeight: 3,
                      value: progress!.clamp(0, 1),
                      color: const Color(0xffffab60),
                      backgroundColor: Colors.white24,
                    ),
                  ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 5),
        Text(
          caption,
          style: TextStyle(
            color: PlayerPalette.of(context).muted,
            fontSize: 12,
          ),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
      ],
    ),
  );
}

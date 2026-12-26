import 'package:flutter/material.dart';

// 随客户端打包的本地场景插画。
const scenes = ['train', 'coast', 'snow', 'island', 'wind'];

/// 只缩放图片，不移动海报上的文字、进度或焦点。
class SceneArt extends StatefulWidget {
  const SceneArt({super.key, required this.uri, required this.scene});
  final Uri? uri;
  final String scene;
  @override
  State<SceneArt> createState() => _SceneArtState();
}

class _SceneArtState extends State<SceneArt> {
  bool _hover = false;
  @override
  Widget build(BuildContext context) {
    final art = Image.asset(
      'assets/scenes/${widget.scene}.png',
      fit: BoxFit.cover,
      excludeFromSemantics: true,
    );
    final uri = widget.uri;
    final motion = !MediaQuery.disableAnimationsOf(context);
    return MouseRegion(
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: AnimatedScale(
        scale: motion && _hover ? 1.045 : 1,
        duration: motion ? const Duration(milliseconds: 220) : Duration.zero,
        curve: Curves.easeOut,
        child:
            uri == null ||
                !['http', 'https'].contains(uri.scheme) ||
                uri.host.isEmpty
            ? art
            : Image.network(
                uri.toString(),
                fit: BoxFit.cover,
                errorBuilder: (_, _, _) => art,
              ),
      ),
    );
  }
}

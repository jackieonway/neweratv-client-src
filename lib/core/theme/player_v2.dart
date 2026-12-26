import 'package:flutter/material.dart';

/// 仅供逐页迁移的控件使用，不覆盖应用主题。
class PlayerPalette {
  const PlayerPalette(this.day);
  factory PlayerPalette.of(BuildContext context) =>
      PlayerPalette(Theme.of(context).brightness == Brightness.light);
  final bool day;
  Color get background => Color(day ? 0xfff8f8f6 : 0xff101216);
  Color get surface => Color(day ? 0xffeaecea : 0xff1c1f25);
  Color get ink => Color(day ? 0xff1a2025 : 0xffffffff);
  Color get muted => Color(day ? 0xff64686c : 0xff9da3af);
  Color get line => Color(day ? 0x22222222 : 0x14ffffff);
  Color get accent => Color(day ? 0xffb54d00 : 0xffffab60);
  Color get soft => Color(day ? 0x1ef07c17 : 0x1cf39a4b);
}

class PlayerHeading extends StatelessWidget {
  const PlayerHeading(this.title, {super.key, required this.action});
  final String title;
  final Widget action;
  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.orientationOf(context) == Orientation.landscape;
    final palette = PlayerPalette.of(context);
    return ColoredBox(
      color: palette.background,
      child: Padding(
        padding: wide
            ? const EdgeInsets.fromLTRB(28, 19, 23, 19)
            : const EdgeInsets.fromLTRB(18, 16, 13, 9),
        child: Row(
          children: [
            Expanded(
              child: Transform.translate(
                offset: const Offset(0, -1),
                child: Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 25,
                    height: 1.4,
                    fontWeight: FontWeight.w700,
                    fontVariations: const [FontVariation('wght', 750)],
                    color: palette.ink,
                    letterSpacing: 0,
                  ),
                ),
              ),
            ),
            const SizedBox(width: 5),
            IconTheme(
              data: IconThemeData(color: palette.ink, size: 22),
              child: SizedBox.square(dimension: 44, child: action),
            ),
          ],
        ),
      ),
    );
  }
}

class FavoriteMark extends StatelessWidget {
  const FavoriteMark({super.key, this.selected = false});
  final bool selected;
  @override
  Widget build(BuildContext context) {
    final p = PlayerPalette.of(context);
    return CustomPaint(
      size: const Size.square(22),
      painter: _Heart(selected ? p.accent : p.ink, selected),
    );
  }
}

class _Heart extends CustomPainter {
  const _Heart(this.color, this.fill);
  final Color color;
  final bool fill;
  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 24);
    final path = Path()
      ..moveTo(12, 21)
      ..lineTo(4, 13)
      ..cubicTo(-2, 6, 6, -1, 12, 5.6)
      ..cubicTo(18, -1, 26, 6, 20, 13)
      ..close();
    canvas.drawPath(
      path,
      Paint()
        ..color = color
        ..style = fill ? PaintingStyle.fill : PaintingStyle.stroke
        ..strokeJoin = StrokeJoin.round
        ..strokeWidth = 1.8,
    );
  }

  @override
  bool shouldRepaint(_Heart old) => color != old.color || fill != old.fill;
}

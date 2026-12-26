import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../core/navigation/app_destination.dart';
import '../../core/theme/player_v2.dart';

class PlayerNavigation extends StatelessWidget {
  const PlayerNavigation({
    super.key,
    required this.selected,
    required this.onSelect,
  });
  final AppDestination selected;
  final ValueChanged<AppDestination> onSelect;
  @override
  Widget build(BuildContext context) {
    final p = PlayerPalette.of(context);
    return ColoredBox(
      color: p.background,
      child: SafeArea(
        top: false,
        child: Center(
          heightFactor: 1,
          child: Container(
            constraints: const BoxConstraints(maxWidth: 800),
            decoration: BoxDecoration(
              border: Border(top: BorderSide(color: p.line)),
            ),
            padding: const EdgeInsets.fromLTRB(12, 9, 12, 14),
            child: Row(
              children: [
                for (final d in kAppDestinations)
                  Expanded(
                    child: Semantics(
                      selected: selected == d,
                      label: d.semanticLabel,
                      excludeSemantics: true,
                      onTap: () => onSelect(d),
                      button: true,
                      child: InkWell(
                        onTap: () => onSelect(d),
                        child: SizedBox(
                          height: 44,
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              CustomPaint(
                                size: const Size.square(22),
                                painter: _NavGlyph(
                                  d,
                                  selected == d ? p.accent : p.muted,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Flexible(
                                child: Text(
                                  d.label,
                                  style: TextStyle(
                                    fontSize: 11,
                                    color: selected == d ? p.accent : p.muted,
                                  ),
                                  maxLines: 1,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _NavGlyph extends CustomPainter {
  const _NavGlyph(this.item, this.color);
  final AppDestination item;
  final Color color;
  @override
  void paint(Canvas c, Size size) {
    c.scale(size.width / 24);
    final pen = Paint()
      ..color = color
      ..strokeWidth = 1.8
      ..strokeJoin = StrokeJoin.round
      ..strokeCap = StrokeCap.round
      ..style = PaintingStyle.stroke;
    const center = Offset(12, 12);
    switch (item) {
      case AppDestination.home:
        c.drawPath(
          Path()
            ..moveTo(3, 10)
            ..lineTo(12, 2)
            ..lineTo(21, 10)
            ..lineTo(21, 21)
            ..lineTo(15, 21)
            ..lineTo(15, 13)
            ..lineTo(9, 13)
            ..lineTo(9, 21)
            ..lineTo(3, 21)
            ..close(),
          pen,
        );
      case AppDestination.library:
        c.drawCircle(center, 10, pen);
        c.drawPath(
          Path()
            ..moveTo(16, 8)
            ..lineTo(14, 14)
            ..lineTo(8, 16)
            ..lineTo(10, 10)
            ..close(),
          pen,
        );
      case AppDestination.search:
        c.drawCircle(const Offset(10.5, 10.5), 8, pen);
        c.drawLine(const Offset(16.5, 16.5), const Offset(21, 21), pen);
      case AppDestination.live:
        c.drawRRect(
          RRect.fromRectAndRadius(
            const Rect.fromLTRB(2, 7, 22, 22),
            const Radius.circular(2),
          ),
          pen,
        );
        c.drawPath(
          Path()
            ..moveTo(7, 2)
            ..lineTo(12, 7)
            ..lineTo(17, 2),
          pen,
        );
      case AppDestination.profile:
        c.drawCircle(const Offset(12, 7), 4, pen);
        c.drawPath(
          Path()
            ..moveTo(5, 21)
            ..quadraticBezierTo(5, 15, 10, 15)
            ..lineTo(14, 15)
            ..quadraticBezierTo(19, 15, 19, 21),
          pen,
        );
      case AppDestination.settings:
        c.drawCircle(center, 3, pen);
        final path = Path();
        for (int i = 0; i < 32; i++) {
          final angle = (i - .5) * math.pi / 16;
          final r = i % 4 < 2 ? 10.0 : 8.1;
          final v = center + Offset.fromDirection(angle, r);
          if (i == 0) {
            path.moveTo(v.dx, v.dy);
          } else {
            path.lineTo(v.dx, v.dy);
          }
        }
        c.drawPath(path..close(), pen);
    }
  }

  @override
  bool shouldRepaint(_NavGlyph old) => old.item != item || old.color != color;
}

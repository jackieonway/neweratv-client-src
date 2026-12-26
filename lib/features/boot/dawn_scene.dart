import 'package:flutter/material.dart';

import '../../core/theme/app_colors.dart';

/// 本地矢量绘制的“破晓列车”场景：夜空渐变 + 地平线暖光 + 列车窗灯。
/// 不依赖任何外部图片服务，冷启动离线可用（设计方案 04 视觉语言）。
class DawnScenePainter extends CustomPainter {
  const DawnScenePainter({required this.progress});

  /// 0 = 深夜，1 = 破晓。由动画驱动，仅在启动页使用。
  final double progress;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    if (w <= 0 || h <= 0) return;

    final sky = Rect.fromLTWH(0, 0, w, h);
    final gradient = LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      colors: const [AppColors.skyTop, AppColors.skyHorizon, AppColors.skyGlow],
      stops: [0.0, 0.62, 1.0],
    );
    canvas.drawRect(sky, Paint()..shader = gradient.createShader(sky));

    // 破晓光晕：随 progress 抬升并增强。
    final glowY = h * (0.78 - 0.12 * progress);
    final glow = RadialGradient(
      center: Alignment(0.0, (glowY - h / 2) / (h / 2)),
      radius: 0.6,
      colors: [
        AppColors.skyGlow.withValues(alpha: 0.20 + 0.35 * progress),
        AppColors.skyGlow.withValues(alpha: 0.0),
      ],
    );
    canvas.drawRect(sky, Paint()..shader = glow.createShader(sky));

    // 列车剪影：底部一条带窗灯的车厢，窗灯用暖橙表达“播放/进度”同一语言。
    final trainTop = h * 0.86;
    final train = Paint()..color = const Color(0xFF070B12);
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(-8, trainTop, w + 16, h - trainTop + 8),
        const Radius.circular(14),
      ),
      train,
    );
    final windowW = (w / 9).clamp(14.0, 42.0);
    final gap = windowW * 0.7;
    var x = (w - (windowW + gap) * 6 + gap) / 2;
    if (x < 8) x = 8;
    final windowPaint = Paint()..color = AppColors.ember;
    for (var i = 0; i < 6 && x + windowW < w - 4; i++) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(
            x,
            trainTop + (h - trainTop) * 0.32,
            windowW,
            (h - trainTop) * 0.34,
          ),
          const Radius.circular(4),
        ),
        windowPaint,
      );
      x += windowW + gap;
    }
  }

  @override
  bool shouldRepaint(covariant DawnScenePainter oldDelegate) =>
      oldDelegate.progress != progress;
}

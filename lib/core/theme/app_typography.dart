import 'package:flutter/material.dart';

import 'app_colors.dart';

/// 文字层级。标题偏衬线气质、正文偏黑体，通过字重与字号分工实现；
/// 字体族沿用平台默认，避免引入未授权字体资产。正文 16 起，大屏由尺寸适配放大。
abstract final class AppTypography {
  static const serif = ['Songti SC', 'SimSun', 'Noto Serif CJK SC', 'serif'];
  static const sans = [
    'PingFang SC',
    'Microsoft YaHei',
    'Noto Sans CJK SC',
    'sans-serif',
  ];
  static TextTheme get light =>
      _build(AppColors.dawnOnBackground, AppColors.dawnOnBackgroundMuted);
  static TextTheme get dark =>
      _build(AppColors.nightOnBackground, AppColors.nightOnBackgroundMuted);

  static TextTheme _build(Color onBackground, Color muted) {
    final base = Typography.material2021().black.apply(
      fontFamilyFallback: sans,
      bodyColor: onBackground,
      displayColor: onBackground,
    );
    return base.copyWith(
      displayLarge: base.displayLarge?.copyWith(
        fontFamilyFallback: serif,
        fontWeight: FontWeight.w700,
        color: onBackground,
      ),
      displayMedium: base.displayMedium?.copyWith(
        fontFamilyFallback: serif,
        fontWeight: FontWeight.w700,
        color: onBackground,
      ),
      headlineLarge: base.headlineLarge?.copyWith(
        fontFamilyFallback: serif,
        fontWeight: FontWeight.w700,
        color: onBackground,
      ),
      headlineMedium: base.headlineMedium?.copyWith(
        fontFamilyFallback: serif,
        fontWeight: FontWeight.w600,
        color: onBackground,
      ),
      titleLarge: base.titleLarge?.copyWith(
        fontWeight: FontWeight.w600,
        color: onBackground,
      ),
      titleMedium: base.titleMedium?.copyWith(
        fontWeight: FontWeight.w500,
        color: onBackground,
      ),
      bodyLarge: base.bodyLarge?.copyWith(
        color: onBackground,
        fontSize: 16,
        height: 1.4,
      ),
      bodyMedium: base.bodyMedium?.copyWith(
        color: muted,
        fontSize: 14,
        height: 1.4,
      ),
      labelLarge: base.labelLarge?.copyWith(
        fontWeight: FontWeight.w600,
        color: onBackground,
      ),
    );
  }
}

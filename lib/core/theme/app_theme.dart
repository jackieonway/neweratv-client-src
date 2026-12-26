import 'package:flutter/material.dart';

import 'app_colors.dart';
import 'app_typography.dart';

/// 主题工厂。深浅两套共用暖橙操作色，正文与表面按主题切换。
abstract final class AppTheme {
  static ThemeData light() {
    final colors =
        ColorScheme.fromSeed(
          seedColor: AppColors.ember,
          brightness: Brightness.light,
          surface: AppColors.dawnBackground,
        ).copyWith(
          primary: const Color(0xff924209),
          onPrimary: Colors.white,
          secondary: AppColors.dawnPanel,
          error: AppColors.danger,
        );
    return _base(colors, AppTypography.light, isDark: false);
  }

  static ThemeData dark() {
    final colors =
        ColorScheme.fromSeed(
          seedColor: AppColors.ember,
          brightness: Brightness.dark,
          surface: AppColors.nightBackground,
        ).copyWith(
          primary: AppColors.ember,
          onPrimary: AppColors.onEmber,
          secondary: AppColors.nightPanel,
          error: AppColors.danger,
        );
    return _base(colors, AppTypography.dark, isDark: true);
  }

  static ThemeData _base(
    ColorScheme colors,
    TextTheme textTheme, {
    required bool isDark,
  }) {
    final line = isDark ? const Color(0xff303b4b) : const Color(0xffc9c4ba);
    final panel = isDark ? AppColors.nightPanel : AppColors.dawnPanel;
    final radius = BorderRadius.circular(10);
    final border = OutlineInputBorder(
      borderRadius: radius,
      borderSide: BorderSide(color: line),
    );
    final shape = RoundedRectangleBorder(borderRadius: radius);
    colors = colors.copyWith(
      onSurface: isDark
          ? AppColors.nightOnBackground
          : AppColors.dawnOnBackground,
      onSurfaceVariant: isDark
          ? const Color(0xffb3c1d4)
          : AppColors.dawnOnBackgroundMuted,
      surfaceContainer: panel,
      surfaceContainerLow: panel,
      surfaceContainerHigh: panel,
      secondaryContainer: panel,
      onSecondaryContainer: colors.primary,
      outlineVariant: line,
    );
    return ThemeData(
      useMaterial3: true,
      colorScheme: colors,
      textTheme: textTheme,
      scaffoldBackgroundColor: isDark
          ? AppColors.nightBackground
          : AppColors.dawnBackground,
      splashFactory: InkSparkle.splashFactory,
      visualDensity: VisualDensity.standard,
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: panel,
        isDense: true,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 14,
          vertical: 14,
        ),
        border: border,
        enabledBorder: border,
        focusedBorder: border.copyWith(
          borderSide: BorderSide(color: colors.primary, width: 2),
        ),
      ),
      cardTheme: CardThemeData(color: panel, elevation: 0, shape: shape),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          minimumSize: const Size(48, 44),
          padding: const EdgeInsets.symmetric(horizontal: 14),
          backgroundColor: panel,
          foregroundColor: colors.onSurface,
          shape: shape,
          side: BorderSide(color: line),
        ),
      ),
      chipTheme: ChipThemeData(
        shape: shape,
        backgroundColor: panel,
        selectedColor: panel,
        showCheckmark: false,
        side: WidgetStateBorderSide.resolveWith(
          (states) => BorderSide(
            color: states.contains(WidgetState.selected)
                ? colors.primary
                : line,
          ),
        ),
        labelStyle: TextStyle(
          fontFamily: 'Microsoft YaHei',
          fontFamilyFallback: AppTypography.sans,
          fontSize: 16,
          color: WidgetStateColor.resolveWith(
            (states) => states.contains(WidgetState.selected)
                ? colors.primary
                : colors.onSurface,
          ),
        ),
      ),
      // 触控目标不小于 44×44，焦点环 3 像素。
      materialTapTargetSize: MaterialTapTargetSize.padded,
      appBarTheme: AppBarTheme(
        centerTitle: false,
        elevation: 0,
        backgroundColor: Colors.transparent,
        foregroundColor: isDark
            ? AppColors.nightOnBackground
            : AppColors.dawnOnBackground,
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: AppColors.ember,
          foregroundColor: AppColors.onEmber,
          minimumSize: const Size(88, 44),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
        ),
      ),
      dividerTheme: DividerThemeData(
        color: isDark ? AppColors.nightPanelRaised : AppColors.dawnPanel,
        thickness: 1,
      ),
    );
  }
}

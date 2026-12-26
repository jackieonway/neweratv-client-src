/// 响应式断点。设计方案 04：
/// 手机 ≤800 底栏；平板 801–1100 窄侧栏（86）；桌面 >1100 宽侧栏（108）。
enum ShellLayout { compact, narrow, wide }

abstract final class ResponsiveLayout {
  static ShellLayout of(double width) {
    if (width <= 800) return ShellLayout.compact;
    if (width <= 1100) return ShellLayout.narrow;
    return ShellLayout.wide;
  }

  static double gutter(double width) =>
      width <= 800 ? 14 : (width * .04).clamp(24, 80);

  static double railWidth(ShellLayout layout) => switch (layout) {
    ShellLayout.compact => 0,
    ShellLayout.narrow => 86,
    ShellLayout.wide => 108,
  };

  static int gridColumns(ShellLayout layout) => switch (layout) {
    ShellLayout.compact => 2,
    ShellLayout.narrow => 3,
    ShellLayout.wide => 4,
  };

  /// 最小触控/焦点目标 44×44。
  static const double minTouchTarget = 44.0;
}

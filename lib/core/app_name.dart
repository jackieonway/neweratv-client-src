import 'package:flutter/widgets.dart';

/// 桌面品牌固定；应用内只使用当前空间已生效的配置名。
class AppName extends InheritedWidget {
  const AppName({super.key, required this.name, required super.child});
  static const fallback = 'NewEraTV';
  final String name;

  static String resolve(String? configured) {
    final value = configured?.trim() ?? '';
    return value.isEmpty ? fallback : value;
  }

  static String of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<AppName>()?.name ?? fallback;

  @override
  bool updateShouldNotify(AppName oldWidget) => oldWidget.name != name;
}

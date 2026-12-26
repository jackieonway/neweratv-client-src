import 'package:flutter/material.dart';

/// 仅导航到表单目标，不触发保存、刷新或破坏性操作。
class AdminAction extends InheritedWidget {
  const AdminAction({super.key, required this.index, required super.child});
  final int index;
  static int? of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<AdminAction>()?.index;
  @override
  bool updateShouldNotify(AdminAction oldWidget) => index != oldWidget.index;
}

extension AdminAnchor on Widget {
  Widget target(BuildContext context, int index) =>
      AdminAction.of(context) == index ? _Target(child: this) : this;
}

class _Target extends StatefulWidget {
  const _Target({required this.child});
  final Widget child;
  @override
  State<_Target> createState() => _TargetState();
}

class _TargetState extends State<_Target> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) Scrollable.ensureVisible(context, alignment: .25);
    });
  }

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: Theme.of(context).colorScheme.primary.withValues(alpha: .09),
      borderRadius: BorderRadius.circular(10),
    ),
    child: widget.child,
  );
}

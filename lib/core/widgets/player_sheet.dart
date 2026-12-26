import 'package:flutter/material.dart';

import '../theme/player_v2.dart';

Future<T?> showPlayerSheet<T>(BuildContext context, String title, Widget body) {
  final nested = context.getInheritedWidgetOfExactType<_SheetScope>() != null;
  return showGeneralDialog<T>(
    context: context,
    barrierDismissible: true,
    barrierLabel: '关闭$title',
    barrierColor: nested ? Colors.transparent : const Color(0x99000000),
    pageBuilder: (context, _, _) {
      final size = MediaQuery.sizeOf(context);
      final wide = size.width > size.height;
      final p = PlayerPalette.of(context);
      return _SheetScope(
        child: Visibility(
          visible: ModalRoute.isCurrentOf(context) != false,
          maintainState: true,
          child: Align(
            alignment: wide ? Alignment.centerRight : Alignment.bottomCenter,
            child: Container(
              width: wide ? 410 : size.width,
              height: wide ? size.height : null,
              constraints: BoxConstraints(
                maxHeight: size.height * (wide ? 1 : .76),
              ),
              child: Material(
                color: p.background,
                borderRadius: wide
                    ? null
                    : const BorderRadius.vertical(top: Radius.circular(23)),
                child: SafeArea(
                  top: wide,
                  child: SingleChildScrollView(
                    padding: wide
                        ? const EdgeInsets.fromLTRB(24, 20, 24, 20)
                        : const EdgeInsets.fromLTRB(19, 11, 19, 30),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (!wide)
                          Container(
                            width: 39,
                            height: 4,
                            decoration: BoxDecoration(
                              color: const Color(0x66888888),
                              borderRadius: BorderRadius.circular(8),
                            ),
                          ),
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 10),
                          child: Row(
                            children: [
                              Expanded(
                                child: Text(
                                  title,
                                  style: TextStyle(
                                    fontSize: wide ? 22 : 19,
                                    fontWeight: FontWeight.bold,
                                    color: p.ink,
                                  ),
                                ),
                              ),
                              SizedBox.square(
                                dimension: 44,
                                child: IconButton(
                                  tooltip: '关闭',
                                  onPressed: () => Navigator.pop(context),
                                  icon: Icon(
                                    Icons.close,
                                    color: p.muted,
                                    size: 19,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                        body,
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    },
  );
}

class _SheetScope extends InheritedWidget {
  const _SheetScope({required super.child});
  @override
  bool updateShouldNotify(_SheetScope oldWidget) => false;
}

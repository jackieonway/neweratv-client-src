import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Future<void> openAdminForm(WidgetTester t, String name) async {
  final back = find.byKey(const ValueKey('admin-form-back'));
  if (back.evaluate().isNotEmpty) {
    await t.tap(back);
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('admin-close')));
    await t.pumpAndSettle();
  }
  final row = find.byKey(ValueKey('admin-tab-$name'));
  await t.ensureVisible(row);
  await t.pumpAndSettle();
  await t.tap(row);
  await t.pumpAndSettle();
  await t.tap(find.byKey(const ValueKey('admin-action-0')));
  await t.pumpAndSettle();
}

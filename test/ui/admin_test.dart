import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:neweratv/features/admin/ui/admin_shell_page.dart';

import '../support/admin_fixtures.dart' show fixtureAdmin;
import '../support/ui_capture.dart';

void main() {
  setUpAll(loadUiFonts);
  for (final size in uiSizes) {
    for (final day in [false, true]) {
      final name = '${size.width.toInt()}-${day ? 'day' : 'night'}';
      testWidgets('管理菜单与授权表单 $name', (t) async {
        t.view.devicePixelRatio = 1;
        t.view.physicalSize = size;
        addTearDown(t.view.reset);
        final key = GlobalKey();
        final c = fixtureAdmin();
        await t.pumpWidget(
          RepaintBoundary(
            key: key,
            child: MaterialApp(
              debugShowCheckedModeBanner: false,
              theme: reviewTheme(day),
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context).copyWith(
                  padding: EdgeInsets.only(top: size.width == 390 ? 29 : 0),
                ),
                child: child!,
              ),
              home: AdminShellPage(controller: c, serverVersion: '1.2.0'),
            ),
          ),
        );
        Future<void> snap(String state) async {
          await t.pumpAndSettle();
          expect(t.takeException(), isNull);
          await captureUi(t, key, 'admin/$state-$name');
        }

        Future<void> tap(String id) async {
          final f = find.byKey(ValueKey(id));
          await t.ensureVisible(f);
          await t.pumpAndSettle();
          await t.tap(f);
          await t.pumpAndSettle();
        }

        await snap('admin');
        expect(c.visibleTabs, hasLength(12));
        for (final tab in c.visibleTabs) {
          await tap('admin-tab-${tab.wireName}');
          await snap('admin-${tab.wireName}');
          if (tab.wireName == 'version') {
            expect(find.text('1.1.1'), findsOneWidget);
            expect(find.text('1.2.0'), findsOneWidget);
          }
          if (['migration', 'reset'].contains(tab.wireName)) {
            await tap('admin-action-2');
            expect(find.text('确认变更'), findsOneWidget);
            await tap('admin-close');
          }
          await tap('admin-action-0');
          if (tab.wireName == 'users') {
            final query = find.byKey(const ValueKey('admin-user-query'));
            if (query.evaluate().isNotEmpty) {
              await t.enterText(query, '不存在的用户');
              await t.pumpAndSettle();
              expect(find.text('不存在的用户'), findsOneWidget);
              t.testTextInput.hide();
            }
          }
          await tap('admin-form-back');
          await tap('admin-close');
          expect(find.byKey(const ValueKey('admin-close')), findsNothing);
        }
      });
    }
  }
}

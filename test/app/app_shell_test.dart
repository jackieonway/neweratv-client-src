import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:neweratv/app.dart';
import 'package:neweratv/core/navigation/app_destination.dart';
import 'package:neweratv/features/shell/destination_header.dart';

void main() {
  testWidgets('未登录时桌面与窄屏搜索只显示登录入口', (tester) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(const NewEraTVApp());
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '夜行列车');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('search-field')), findsNothing);
    tester.view.physicalSize = const Size(360, 800);
    await tester.pumpAndSettle();
    expect(find.text('前往登录'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
  testWidgets('应用外壳显示六个一级入口', (WidgetTester tester) async {
    await tester.pumpWidget(const NewEraTVApp());
    await tester.pumpAndSettle();

    for (final dest in kAppDestinations) {
      expect(
        find.bySemanticsLabel(dest.semanticLabel),
        findsWidgets,
        reason: '缺少入口 ${dest.label}',
      );
    }
  });

  testWidgets('切换入口后标题更新（焦点与选中分离）', (WidgetTester tester) async {
    await tester.pumpWidget(const NewEraTVApp());
    await tester.pumpAndSettle();

    expect(find.bySemanticsLabel('首页页面标题'), findsOneWidget);

    await tester.tap(find.bySemanticsLabel('片库导航项').first);
    await tester.pumpAndSettle();
    expect(find.bySemanticsLabel('片库页面标题'), findsOneWidget);
  });

  testWidgets('四档宽度下外壳无渲染异常、触控目标不小于 44', (WidgetTester tester) async {
    for (final width in <double>[360, 820, 1440, 1920]) {
      tester.view.physicalSize = Size(width, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(const NewEraTVApp());
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: '$width 宽度渲染异常');

      final navItems = find.byWidgetPredicate(
        (w) =>
            w is ConstrainedBox &&
            w.constraints.minWidth == 44 &&
            w.constraints.minHeight == 44,
      );
      expect(
        navItems,
        findsNWidgets(kAppDestinations.length),
        reason: '$width 触控目标不足',
      );
    }
  });

  testWidgets('明暗主题切换后均可读', (WidgetTester tester) async {
    await tester.pumpWidget(const NewEraTVApp());
    await tester.pumpAndSettle();

    await tester.tap(find.bySemanticsLabel('设置导航项').first);
    await tester.pumpAndSettle();

    await tester.tap(find.text('夜幕'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('晨光'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('信息弹层可用关闭按钮退出', (WidgetTester tester) async {
    await tester.pumpWidget(const NewEraTVApp());
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('页面说明'));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey<String>(DestinationHeader.infoDialogTag)),
      findsOneWidget,
    );

    await tester.tap(find.text('关闭'));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey<String>(DestinationHeader.infoDialogTag)),
      findsNothing,
    );
  });

  testWidgets('键盘打开弹层后退出并归还焦点', (WidgetTester tester) async {
    await tester.pumpWidget(const NewEraTVApp());
    await tester.pumpAndSettle();

    final buttonKey = find.byKey(
      const ValueKey<String>(DestinationHeader.infoButtonTag),
    );
    // 键盘聚焦并用 Enter 激活“页面说明”按钮。
    final button = tester.widget<IconButton>(buttonKey);
    button.focusNode!.requestFocus();
    await tester.pump();
    expect(
      tester.binding.focusManager.primaryFocus?.debugLabel,
      DestinationHeader.infoButtonFocusLabel,
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey<String>(DestinationHeader.infoDialogTag)),
      findsOneWidget,
    );

    // Escape 退出弹层。
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey<String>(DestinationHeader.infoDialogTag)),
      findsNothing,
    );

    // 焦点归还到触发按钮（FocusScope 在弹层 pop 后恢复此前焦点）。
    expect(
      tester.binding.focusManager.primaryFocus?.debugLabel,
      DestinationHeader.infoButtonFocusLabel,
      reason: '弹层关闭后焦点未归还到触发按钮',
    );
  });
}

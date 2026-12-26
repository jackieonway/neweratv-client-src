import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:neweratv/core/theme/app_theme.dart';

const uiSizes = [Size(390, 844), Size(844, 390), Size(1180, 820)];
final _uiFont = Platform.environment['UI_FONT'];
final _output = Platform.environment['UI_AUDIT_DIR'] ?? 'build/ui';
bool get uiCaptureEnabled => _uiFont?.isNotEmpty ?? false;

Future<void> loadUiFonts() async {
  if (!uiCaptureEnabled) return;
  await (FontLoader(
    'MaterialIcons',
  )..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'))).load();
  final data = File(_uiFont!).readAsBytes().then(ByteData.sublistView);
  for (final family in ['SC', 'Roboto', 'Microsoft YaHei', 'serif', 'SimSun']) {
    await (FontLoader(family)..addFont(data)).load();
  }
}

ThemeData reviewTheme(bool day) {
  final theme = day ? AppTheme.light() : AppTheme.dark();
  return uiCaptureEnabled
      ? theme.copyWith(textTheme: theme.textTheme.apply(fontFamily: 'SC'))
      : theme;
}

/// 仅在提供截图字体时写入应用画面，常规测试只运行断言。
Future<void> captureUi(WidgetTester tester, Key key, String path) async {
  if (!uiCaptureEnabled) return;
  final boundary = tester.renderObject<RenderRepaintBoundary>(find.byKey(key));
  await tester.runAsync(() async {
    final image = await boundary.toImage();
    try {
      final file = File('$_output/$path.png');
      await file.parent.create(recursive: true);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      await file.writeAsBytes(bytes!.buffer.asUint8List());
    } finally {
      image.dispose();
    }
  });
}

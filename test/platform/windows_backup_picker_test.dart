import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:neweratv/features/admin/ui/backup_picker.dart';

void main() {
  testWidgets('备份选择器只列本层 dat，支持键入目录、取消与选择', (tester) async {
    final root = Directory.systemTemp.createTempSync('neweratv-picker-');
    addTearDown(() => root.deleteSync(recursive: true));
    final folder = Directory('${root.path}/sub')..createSync();
    final file = File('${folder.path}/test.DAT')..writeAsStringSync('fixture');
    File('${folder.path}/other.txt').createSync();
    String? selected;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) {
            return TextButton(
              onPressed: () async {
                selected = await showDialog<String>(
                  context: context,
                  builder: (_) =>
                      BackupPicker(initialDirectory: () async => root),
                );
              },
              child: const Text('选择'),
            );
          },
        ),
      ),
    );
    Future<void> waitForIo(String text) async {
      for (var i = 0; i < 100; i++) {
        await tester.pump(const Duration(milliseconds: 50));
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        if (find.text(text).evaluate().isNotEmpty) return;
      }
      fail('未显示 $text');
    }

    Future<void> open() async {
      await tester.tap(find.text('选择'));
      await waitForIo('此文件夹没有 .dat 备份文件');
      await tester.pumpAndSettle();
      expect(find.text('test.DAT'), findsNothing);
    }

    await open();
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(selected, isNull);
    await open();
    await tester.enterText(find.byType(TextField), folder.path);
    await tester.tap(find.text('打开'));
    await waitForIo('test.DAT');
    await tester.pumpAndSettle();
    expect(find.text('other.txt'), findsNothing);
    await tester.tap(find.text('test.DAT'));
    await tester.pumpAndSettle();
    expect(selected, file.path);
  });
}

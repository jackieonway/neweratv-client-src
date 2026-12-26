import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:neweratv/app.dart';
import 'package:neweratv/core/theme/file_theme_mode_store.dart';
import 'package:neweratv/core/theme/theme_mode_controller.dart';

class _ControlledStore implements ThemeModeStore {
  final pendingRead = Completer<ThemeMode?>();
  final firstWrite = Completer<void>();
  final writes = <ThemeMode>[];

  @override
  Future<ThemeMode?> read() => pendingRead.future;

  @override
  Future<void> write(ThemeMode mode) async {
    writes.add(mode);
    if (writes.length == 1) await firstWrite.future;
  }
}

class _MemoryStore implements ThemeModeStore {
  ThemeMode? mode;

  @override
  Future<ThemeMode?> read() async => mode;

  @override
  Future<void> write(ThemeMode mode) async => this.mode = mode;
}

void main() {
  for (final size in const [Size(390, 844), Size(844, 390), Size(1180, 820)]) {
    testWidgets('登录入口返回来源、继续返回首页：$size', (tester) async {
      await tester.binding.setSurfaceSize(size);
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(const NewEraTVApp());
      await tester.pumpAndSettle();
      Finder nav(String label) => find.bySemanticsLabel('$label导航项').first;
      bool selected(String label) =>
          tester.widget<Semantics>(nav(label)).properties.selected == true;
      await tester.tap(nav('片库'));
      await tester.pumpAndSettle();
      expect(selected('片库'), isTrue);
      await tester.tap(find.text('前往登录'));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('account-connect-button')),
        findsOneWidget,
      );
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(selected('片库'), isTrue);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(selected('首页'), isTrue);
    });

    for (final mode in const [ThemeMode.light, ThemeMode.dark]) {
      testWidgets('六个一级导航均可点击并按反序返回：$size / ${mode.name}', (tester) async {
        await tester.binding.setSurfaceSize(size);
        addTearDown(() => tester.binding.setSurfaceSize(null));
        final store = _MemoryStore()..mode = mode;
        await tester.pumpWidget(NewEraTVApp(themeModeStore: store));
        await tester.pumpAndSettle();
        expect(
          tester.widget<MaterialApp>(find.byType(MaterialApp)).themeMode,
          mode,
        );
        const tabs = ['首页', '片库', '搜索', '直播', '设置', '我的'];
        Finder nav(String label) => find.bySemanticsLabel('$label导航项').first;
        final brand = find.byWidgetPredicate((widget) {
          if (widget is! Image) return false;
          return switch (widget.image) {
            AssetImage(assetName: 'assets/brand/dawn-mark.png') => true,
            _ => false,
          };
        });
        void expectSelected(String label) {
          if (label == '我的') {
            expect(
              find.byKey(const ValueKey('account-connect-button')),
              findsOneWidget,
            );
            expect(find.bySemanticsLabel('我的导航项'), findsNothing);
            return;
          }
          if (label == '设置') {
            expect(find.text('外观'), findsOneWidget);
          } else {
            expect(brand, findsAtLeastNWidgets(1));
          }
          expect(
            tester.widget<Semantics>(nav(label)).properties.selected,
            isTrue,
          );
        }

        expectSelected(tabs.first);
        final viewport = Offset.zero & size;
        for (final label in tabs) {
          final target = tester.getRect(nav(label));
          expect(target.width, greaterThanOrEqualTo(44), reason: label);
          expect(target.height, greaterThanOrEqualTo(44), reason: label);
          expect(viewport.intersect(target), target, reason: label);
        }
        for (final label in tabs.skip(1)) {
          await tester.tap(nav(label));
          await tester.pumpAndSettle();
          expectSelected(label);
        }
        for (final label in tabs.reversed.skip(1)) {
          await tester.binding.handlePopRoute();
          await tester.pumpAndSettle();
          expectSelected(label);
        }
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('设置页三态跨应用重建保留：$size', (tester) async {
      await tester.binding.setSurfaceSize(size);
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final store = _MemoryStore();
      for (final (label, mode) in [
        ('晨光', ThemeMode.light),
        ('夜幕', ThemeMode.dark),
        ('跟随系统', ThemeMode.system),
      ]) {
        await tester.pumpWidget(NewEraTVApp(themeModeStore: store));
        await tester.pumpAndSettle();
        await tester.tap(find.bySemanticsLabel('设置导航项').first);
        await tester.pumpAndSettle();
        final option = find.text(label);
        await tester.ensureVisible(option);
        await tester.tap(option);
        await tester.pumpAndSettle();
        expect(store.mode, mode);
        await tester.pumpWidget(const SizedBox());
        await tester.pumpWidget(NewEraTVApp(themeModeStore: store));
        await tester.pumpAndSettle();
        expect(
          tester.widget<MaterialApp>(find.byType(MaterialApp)).themeMode,
          mode,
        );
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
      }
    });
  }

  test('三态文件偏好可以跨仓储实例重读，坏值安全回退', () async {
    final directory = await Directory.systemTemp.createTemp('ntv-theme-test-');
    addTearDown(() => directory.delete(recursive: true));
    FileThemeModeStore store() =>
        FileThemeModeStore(directory: () async => directory);
    expect(await store().read(), isNull);
    for (final mode in ThemeMode.values) {
      await store().write(mode);
      final controller = ThemeModeController(store: store());
      await controller.restore();
      expect(controller.mode, mode);
      controller.dispose();
    }
    await directory
        .list()
        .where((entity) => entity is File)
        .cast<File>()
        .first
        .then((file) => file.writeAsString('unknown'));
    final controller = ThemeModeController(store: store());
    await controller.restore();
    expect(controller.mode, ThemeMode.dark);
    controller.dispose();
  });

  test('迟到的恢复不能覆盖用户选择，快切保持写入先后顺序', () async {
    final store = _ControlledStore();
    final controller = ThemeModeController(store: store);
    addTearDown(controller.dispose);
    final restoring = controller.restore();
    controller.setMode(ThemeMode.dark);
    store.pendingRead.complete(ThemeMode.light);
    await restoring;
    expect(controller.mode, ThemeMode.dark);
    controller.setMode(ThemeMode.system);
    controller.setMode(ThemeMode.light);
    expect(store.writes, [ThemeMode.dark]);
    store.firstWrite.complete();
    await Future<void>.delayed(Duration.zero);
    expect(store.writes, [ThemeMode.dark, ThemeMode.system, ThemeMode.light]);
    expect(controller.mode, ThemeMode.light);
  });

  test('退出控件生命周期后，迟到的读取不会通知监听者', () async {
    final store = _ControlledStore();
    final controller = ThemeModeController(store: store);
    final restoring = controller.restore();
    controller.dispose();
    store.pendingRead.complete(ThemeMode.light);
    await restoring;
    expect(controller.mode, ThemeMode.dark);
  });
}

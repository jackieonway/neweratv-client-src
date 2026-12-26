import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:neweratv/features/profile/data/personal_models.dart';
import 'package:neweratv/features/profile/data/personal_repository.dart';
import 'package:neweratv/features/profile/domain/personal_controller.dart';
import 'package:neweratv/features/search/ui/search_history_view.dart';

class _RejectedHistoryWrite extends InMemoryPersonalRepository {
  bool reject = false;

  @override
  Future<void> save(String spaceKey, PersonalSnapshot snapshot) async {
    if (reject) throw StateError('写入失败');
    await super.save(spaceKey, snapshot);
  }
}

void main() {
  testWidgets('删除写入失败保留条目，切账号不显示旧历史', (tester) async {
    final repo = _RejectedHistoryWrite();
    final controller = PersonalController(
      repository: repo,
      spaceKey: 'site:qa:a',
      accountId: 'a',
    );
    addTearDown(controller.dispose);
    await controller.addHistory('甲账号词');
    repo.reject = true;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: SearchHistoryView(controller: controller)),
      ),
    );
    await tester.tap(find.byTooltip('删除 甲账号词'));
    await tester.pumpAndSettle();
    expect(find.text('搜索历史未更新，请重试'), findsOneWidget);
    expect(find.text('甲账号词'), findsOneWidget);
    controller.bind(spaceKey: 'site:qa:b', accountId: 'b');
    await controller.restore();
    await tester.pumpAndSettle();
    expect(find.text('甲账号词'), findsNothing);
    expect(find.text('暂无搜索历史'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final size in const [Size(390, 844), Size(844, 390), Size(1180, 820)]) {
    for (final brightness in Brightness.values) {
      testWidgets('历史分组、再搜、单删与清空确认 $size $brightness', (tester) async {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final controller = PersonalController(
          repository: InMemoryPersonalRepository(),
          spaceKey: 'local',
          accountId: 'local',
        );
        addTearDown(controller.dispose);
        await controller.addHistory('旧关键词', searchedAt: DateTime(2020, 1, 1));
        await controller.addHistory('新关键词');
        String? searched;
        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData(brightness: brightness),
            home: Scaffold(
              body: SearchHistoryView(
                controller: controller,
                onSearch: (text) => searched = text,
              ),
            ),
          ),
        );
        expect(find.text('今天'), findsOneWidget);
        expect(find.text('更早'), findsOneWidget);
        await tester.tap(find.text('新关键词'));
        expect(searched, '新关键词');
        await tester.tap(find.byTooltip('删除 旧关键词'));
        await tester.pumpAndSettle();
        expect(find.text('更早'), findsNothing);
        await tester.tap(find.text('清空搜索历史'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('取消'));
        await tester.pumpAndSettle();
        expect(find.text('新关键词'), findsOneWidget);
        await tester.tap(find.text('清空搜索历史'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('确认清空'));
        await tester.pumpAndSettle();
        expect(find.text('暂无搜索历史'), findsOneWidget);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      });
    }
  }
}

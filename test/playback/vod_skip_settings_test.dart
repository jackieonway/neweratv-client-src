import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:neweratv/features/playback/domain/playback_controller.dart';
import 'package:neweratv/features/playback/ui/vod_skip_settings.dart';
import 'package:neweratv/features/profile/data/personal_repository.dart';
import 'package:neweratv/features/profile/domain/personal_controller.dart';

import '../support/media_fixtures.dart';

void main() {
  late PersonalController personal;
  late PlaybackController player;
  late FakeMediaAdapter adapter;
  setUp(() async {
    personal = PersonalController(
      repository: InMemoryPersonalRepository(),
      spaceKey: 'site:test:user',
      accountId: 'user',
    );
    await personal.restore();
    player = PlaybackController(
      personal: personal,
      loader: FnTestLoader((_) async => testMedia()),
      adapterFactory: () =>
          adapter = FakeMediaAdapter(duration: const Duration(minutes: 10)),
    );
  });
  tearDown(() async {
    await player.close();
    personal.dispose();
  });

  Future<void> open(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => openSkip(context, player),
              child: const Text('打开'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开'));
    await tester.pumpAndSettle();
  }

  Future<void> press(WidgetTester tester, Finder target) async {
    await tester.ensureVisible(target);
    await tester.pumpAndSettle();
    await tester.tap(target);
    await tester.pumpAndSettle();
  }

  testWidgets('点片头取已播时长，点片尾取剩余时长，可单独清除或删除整组', (t) async {
    await player.open(testTarget());
    await open(t);
    await player.seekByUser(const Duration(seconds: 75));
    await press(t, find.text('片头'));
    expect(find.text('01:15'), findsOneWidget);
    await player.seekByUser(const Duration(seconds: 550, milliseconds: 350));
    await press(t, find.text('片尾'));
    expect(find.text('00:50'), findsOneWidget);
    await press(t, find.text('保存设置'));
    expect(player.skipConfiguration?.enable, isTrue);
    expect(player.skipConfiguration?.introTime, 75);
    expect(player.skipConfiguration?.outroTime, 50);
    adapter.emitTick(const Duration(seconds: 551));
    await t.pump();
    expect(player.selectedEpisode, 0);
    await open(t);
    await press(t, find.byTooltip('清除片头'));
    await press(t, find.text('保存设置'));
    expect(player.skipConfiguration?.introTime, 0);
    expect(player.skipConfiguration?.outroTime, 50);
    await open(t);
    await press(t, find.text('删除设置'));
    expect(player.skipConfiguration, isNull);
    expect(personal.pending.last.operation, 'skip.delete');
    expect(personal.pending.last.key, 's1+m1');
    await player.close();
  });

  testWidgets('切换分集后已打开的设置不能修改新一集', (t) async {
    await player.open(testTarget());
    await open(t);
    await player.selectEpisode(1);
    await player.seekByUser(const Duration(seconds: 30));
    await press(t, find.text('片头'));
    expect(find.textContaining('播放内容或账号已切换'), findsOneWidget);
    expect(player.skipConfiguration, isNull);
    await player.close();
  });

  testWidgets('进度不可用时不写入片头，清空两段后保存会删除原设置', (t) async {
    await player.open(testTarget());
    await open(t);
    await press(t, find.text('片头'));
    expect(find.textContaining('选择有效位置'), findsOneWidget);
    await player.seekByUser(const Duration(seconds: 540));
    await press(t, find.text('片尾'));
    await press(t, find.text('保存设置'));
    await open(t);
    await press(t, find.byTooltip('清除片尾'));
    await press(t, find.text('保存设置'));
    expect(player.skipConfiguration, isNull);
    expect(personal.pending.last.operation, 'skip.delete');
    await player.close();
  });
}

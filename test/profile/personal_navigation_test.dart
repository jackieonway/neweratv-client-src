import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:neweratv/core/theme/app_theme.dart';
import 'package:neweratv/features/playback/data/playback_models.dart';
import 'package:neweratv/features/profile/data/personal_models.dart';
import 'package:neweratv/features/profile/data/personal_repository.dart';
import 'package:neweratv/features/profile/domain/personal_controller.dart';
import 'package:neweratv/features/profile/ui/personal_data_page.dart';

class _WriteGate extends InMemoryPersonalRepository {
  bool fail = false;

  @override
  Future<void> save(String spaceKey, PersonalSnapshot snapshot) async {
    if (fail) throw StateError('模拟磁盘拒绝写入');
    await super.save(spaceKey, snapshot);
  }
}

void main() {
  for (final size in const [Size(390, 844), Size(844, 390), Size(1180, 820)]) {
    for (final brightness in Brightness.values) {
      testWidgets('观看记录与收藏回读、跳转及删除保护：$size / $brightness', (tester) async {
        await tester.binding.setSurfaceSize(size);
        addTearDown(() => tester.binding.setSurfaceSize(null));
        final repo = _WriteGate();
        PersonalController bind() => PersonalController(
          repository: repo,
          spaceKey: 'local',
          accountId: 'local',
        );
        const vod = FavoriteEntry(
          key: 'source+vod+id',
          origin: FavoriteOrigin.vod,
          title: '验收影片',
          sourceName: '点播来源',
          year: '2026',
          cover: '',
          saveTime: 1,
        );
        const live = FavoriteEntry(
          key: 'live+channel-id',
          origin: FavoriteOrigin.live,
          title: '验收直播',
          sourceName: '直播来源',
          year: '',
          cover: '',
          saveTime: 2,
        );
        const record = PlayRecordEntry(
          key: 'history-source+series+id',
          title: '验收观看记录',
          sourceName: '续看来源',
          cover: '',
          year: '2026',
          index: 2,
          totalEpisodes: 5,
          playTime: 87,
          totalTime: 300,
          saveTime: 3,
          searchTitle: '验收观看记录',
        );
        final first = bind();
        expect(await first.upsertRecord(record), isTrue);
        expect(await first.addFavorite(vod), isTrue);
        expect(await first.addFavorite(live), isTrue);
        first.dispose();
        final current = bind();
        addTearDown(current.dispose);
        await current.restore();
        PlaybackTarget? openedVod;
        FavoriteEntry? openedLive;
        await tester.pumpWidget(
          MaterialApp(
            theme: brightness == Brightness.light
                ? AppTheme.light()
                : AppTheme.dark(),
            home: PersonalDataPage(
              controller: current,
              playbackLauncher: (_, target) => openedVod = target,
              onLive: (entry) => openedLive = entry,
            ),
          ),
        );
        expect(find.text(record.title), findsOneWidget);
        expect(current.snapshot?.records[record.key]?.playTime, 87);
        await tester.tap(find.text(record.title));
        expect(openedVod?.source, 'history-source');
        expect(openedVod?.id, 'series+id');
        expect(openedVod?.episode, 2);
        openedVod = null;
        await tester.tap(find.text('点播收藏'));
        await tester.pumpAndSettle();
        await tester.tap(find.text(vod.title));
        expect(openedVod?.source, 'source');
        expect(openedVod?.id, 'vod+id');
        repo.fail = true;
        await tester.tap(find.byTooltip('取消收藏'));
        await tester.pumpAndSettle();
        expect(find.text(vod.title), findsOneWidget);
        expect(find.textContaining('写入失败'), findsOneWidget);
        repo.fail = false;
        await tester.tap(find.byTooltip('取消收藏'));
        await tester.pumpAndSettle();
        expect(find.text(vod.title), findsNothing);
        await tester.tap(find.text('直播收藏'));
        await tester.pumpAndSettle();
        await tester.tap(find.text(live.title));
        expect(openedLive?.key, live.key);
        await tester.tap(find.byTooltip('取消收藏'));
        await tester.pumpAndSettle();
        expect(find.text(live.title), findsNothing);
        final restarted = bind();
        addTearDown(restarted.dispose);
        await restarted.restore();
        expect(restarted.snapshot?.favorites, isEmpty);
        expect(restarted.snapshot?.records[record.key]?.playTime, 87);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      });
    }
  }
}

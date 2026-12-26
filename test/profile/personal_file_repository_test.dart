import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:neweratv/features/profile/data/personal_models.dart';
import 'package:neweratv/features/profile/data/personal_repository.dart';

void main() {
  late Directory directory;
  setUp(
    () async => directory = await Directory.systemTemp.createTemp(
      'personal-repository-test-',
    ),
  );
  tearDown(() async => directory.delete(recursive: true));

  test('并发快照和待同步队列原子保存，不覆盖其他空间', () async {
    final first = LazyFilePersonalRepository(
      supportDirectory: () async => directory,
    );
    final second = LazyFilePersonalRepository(
      supportDirectory: () async => directory,
    );
    await Future.wait([
      for (var i = 0; i < 20; i++) ...[
        first.save('site:$i', PersonalSnapshot(history: ['title-$i'])),
        second.savePending('site:$i', [
          PendingWrite(
            accountId: 'account-$i',
            operation: 'history.write',
            path: '/api/searchhistory',
            key: 'title-$i',
          ),
        ]),
      ],
    ]);
    for (var i = 0; i < 20; i++) {
      expect((await second.load('site:$i'))?.history, ['title-$i']);
      expect(
        (await first.loadPending('site:$i')).single.accountId,
        'account-$i',
      );
    }
    expect(
      await directory
          .list()
          .map((e) => e.path.split(Platform.pathSeparator).last)
          .toList(),
      ['personal_data.json'],
    );
  });

  test('历史清空与具名待删队列一起落盘，重启后可同时读回', () async {
    final repo = LazyFilePersonalRepository(
      supportDirectory: () async => directory,
    );
    const key = 'site:sample:account';
    await repo.save(key, const PersonalSnapshot(history: ['旧关键词']));
    await repo.saveSnapshotAndPending(key, const PersonalSnapshot(), const [
      PendingWrite(
        accountId: 'account',
        operation: 'history.delete',
        path: '/api/searchhistory',
        key: '旧关键词',
      ),
    ]);
    final restarted = LazyFilePersonalRepository(
      supportDirectory: () async => directory,
    );
    expect((await restarted.load(key))?.history, isEmpty);
    expect((await restarted.loadPending(key)).single.key, '旧关键词');
  });

  test('真实文件重开后保留点播与直播收藏，并按账号隔离', () async {
    final repo = LazyFilePersonalRepository(
      supportDirectory: () async => directory,
    );
    const vod = FavoriteEntry(
      key: 'vod+id',
      origin: FavoriteOrigin.vod,
      title: '点播',
      sourceName: '来源甲',
      year: '2026',
      cover: '',
      saveTime: 1,
    );
    const live = FavoriteEntry(
      key: 'live+id',
      origin: FavoriteOrigin.live,
      title: '直播',
      sourceName: '来源乙',
      year: '',
      cover: '',
      saveTime: 2,
    );
    const account = 'site:qa:a';
    await repo.save(
      account,
      PersonalSnapshot(favorites: {vod.key: vod, live.key: live}),
    );
    final restarted = LazyFilePersonalRepository(
      supportDirectory: () async => directory,
    );
    final saved = await restarted.load(account);
    expect(saved?.favorites[vod.key]?.origin, FavoriteOrigin.vod);
    expect(saved?.favorites[live.key]?.origin, FavoriteOrigin.live);
    expect(await restarted.load('site:qa:b'), isNull);
    await restarted.save(account, saved!.copyWith(favorites: {live.key: live}));
    expect((await repo.load(account))?.favorites.keys, [live.key]);
  });

  test('不覆盖损坏的用户文件，失败后不会锁死写入队列', () async {
    final bad = File('${directory.path}/personal_data.json');
    const original = '{"spaces":{}}trailing';
    await bad.writeAsString(original);
    final repo = LazyFilePersonalRepository(
      supportDirectory: () async => directory,
    );
    await expectLater(
      repo.save('local', const PersonalSnapshot()),
      throwsFormatException,
    );
    expect(await bad.readAsString(), original);
    final separate = LazyFilePersonalRepository(
      fileName: 'fresh.json',
      supportDirectory: () async => directory,
    );
    await separate.save('local', const PersonalSnapshot(history: ['fresh']));
    expect((await separate.load('local'))?.history, ['fresh']);
  });
}

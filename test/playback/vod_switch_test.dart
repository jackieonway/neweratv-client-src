import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:neweratv/features/playback/data/media_player_adapter.dart';
import 'package:neweratv/features/playback/data/playback_models.dart';
import 'package:neweratv/features/playback/domain/playback_controller.dart';
import 'package:neweratv/features/playback/ui/player_page.dart';
import 'package:neweratv/features/profile/data/personal_repository.dart';
import 'package:neweratv/features/profile/domain/personal_controller.dart';

import '../support/media_fixtures.dart' show FakeMediaAdapter, FnTestLoader;

const _a = PlaybackTarget(source: 'a', id: '1', title: '示例', searchTitle: '示例');
const _b = PlaybackTarget(source: 'b', id: '2', title: '示例', searchTitle: '示例');

PlaybackMedia _media(
  PlaybackTarget target, {
  int work = 1,
  bool reverse = false,
  bool unnamed = false,
}) => PlaybackMedia(
  source: target.source,
  id: target.id,
  title: target.title,
  poster: '',
  sourceName: target.source,
  year: '2024',
  doubanId: work,
  episodes: [
    for (final e in (reverse ? [2, 1] : [1, 2]))
      'https://test.example/${target.source}/$e',
  ],
  episodeTitles: unnamed
      ? const []
      : reverse
      ? const ['第二集', '第一集']
      : const ['第一集', '第二集'],
);

class _SurfaceAdapter extends FakeMediaAdapter {
  _SurfaceAdapter(this.onRelease);
  final VoidCallback onRelease;
  @override
  Widget get surface => const SizedBox(key: ValueKey('test-player-texture'));
  @override
  Future<void> release() async {
    onRelease();
    await super.release();
  }
}

void main() {
  late PersonalController personal;
  late List<FakeMediaAdapter> adapters;
  setUp(() {
    personal = PersonalController(
      repository: InMemoryPersonalRepository(),
      spaceKey: 'test',
      accountId: 'test',
    );
    adapters = [];
  });
  tearDown(() => personal.dispose());

  PlaybackController make(
    Future<PlaybackMedia> Function(PlaybackTarget) load, {
    bool failFirstSwitch = false,
    Future<List<PlaybackTarget>> Function(String)? lookup,
  }) {
    final controller = PlaybackController(
      loader: FnTestLoader(load),
      lookupSourceCandidates: lookup,
      personal: personal,
      adapterFactory: () {
        final adapter = FakeMediaAdapter(
          duration: const Duration(minutes: 10),
          prepareError: failFirstSwitch && adapters.length == 1
              ? const MediaFailureException(
                  MediaFailure(
                    kind: MediaFailureKind.network,
                    message: '测试网络错误',
                  ),
                )
              : null,
        );
        adapters.add(adapter);
        return adapter;
      },
    );
    addTearDown(controller.close);
    return controller;
  }

  test('片库和相关推荐只加载详情，确认播放后才创建媒体会话', () async {
    final controller = make((t) async => _media(t));
    await controller.open(_a, autoPlay: false);
    expect(controller.phase, PlaybackPhase.ready);
    expect(adapters, isEmpty);
    await controller.selectEpisode(1);
    expect(controller.phase, PlaybackPhase.playing);
    expect(adapters, hasLength(1));
    expect(controller.selectedEpisode, 1);
  });
  test('反序来源按明确集名换源并继承进度，预加载失败可重试', () async {
    final c = make(
      (target) async => _media(target, reverse: target == _b),
      failFirstSwitch: true,
    );
    await c.open(_a);
    adapters.first.emitTick(const Duration(seconds: 74));
    await pumpEventQueue();
    await c.pause();
    final previous = personal.snapshot!.records['a+1'];
    await c.switchSource(_b);
    expect(c.media?.key, 'a+1');
    expect(c.phase, PlaybackPhase.paused);
    expect(adapters[1].released, isTrue);
    expect(personal.snapshot!.records['a+1'], same(previous));
    expect(personal.snapshot!.records['b+2'], isNull);
    await c.switchSource(_b);
    expect(c.media?.key, 'b+2');
    expect(c.selectedEpisode, 1);
    expect(c.position, const Duration(seconds: 74));
    expect(adapters.last.prepared.single, 'https://test.example/b/1');
    expect(adapters.last.seeks, [const Duration(seconds: 74)]);
    expect(adapters.last.playCount, 0);
    expect(adapters.first.released, isTrue);
  });

  test('拒绝同名同年不同作品，以及只有位置没有集名的候选', () async {
    var mismatch = true;
    final c = make(
      (target) async => target == _b
          ? _media(target, work: mismatch ? 2 : 1, unnamed: !mismatch)
          : _media(target),
    );
    await c.open(_a);
    await c.switchSource(_b);
    expect(c.switchMessage, contains('无法确认'));
    mismatch = false;
    await c.switchSource(_b);
    expect(c.switchMessage, contains('没有可确认的同一集'));
    expect(c.media?.key, 'a+1');
    expect(adapters, hasLength(1));
  });

  test('返回详情后迟到的换源失败不再更新界面或创建播放器', () async {
    final pending = Completer<PlaybackMedia>();
    final c = make(
      (target) async => target == _b ? pending.future : _media(target),
    );
    await c.open(_a);
    final switching = c.switchSource(_b);
    await c.stopPlayback();
    pending.completeError(StateError('迟到失败'));
    await switching;
    expect(c.phase, PlaybackPhase.ready);
    expect(c.switchMessage, isNull);
    expect(c.switching, isFalse);
    expect(adapters, hasLength(1));
    expect(adapters.first.released, isTrue);
    expect(personal.snapshot!.records['b+2'], isNull);
  });

  test('直接播放可查询其他来源，去重并忽略返回后的旧查询', () async {
    Completer<List<PlaybackTarget>> pending = Completer();
    final c = make(
      (target) async => _media(target),
      lookup: (title) {
        expect(title, '示例');
        return pending.future;
      },
    );
    await c.open(_a);
    final first = c.availableSources(c.media!);
    pending.complete([
      _a,
      _b,
      _b,
      const PlaybackTarget(source: 'c', id: '3', title: '异片', searchTitle: ''),
    ]);
    expect(await first, [_b]);
    pending = Completer();
    final lateResult = c.availableSources(c.media!);
    await c.stopPlayback();
    pending.complete([_b]);
    expect(await lateResult, isEmpty);
  });

  testWidgets('离开播放路由前先摘除视频画面再释放原生适配器', (tester) async {
    final texture = find.byKey(const ValueKey('test-player-texture'));
    var releases = 0;
    final c = PlaybackController(
      loader: FnTestLoader((target) async => _media(target)),
      personal: personal,
      adapterFactory: () => _SurfaceAdapter(() {
        expect(texture, findsNothing);
        releases++;
      }),
    );
    addTearDown(c.close);
    await c.open(_a);
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => Navigator.of(context).push<void>(
                MaterialPageRoute<void>(
                  builder: (_) => PlayerPage(controller: c),
                ),
              ),
              child: const Text('打开播放器'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开播放器'));
    await tester.pumpAndSettle();
    expect(texture, findsOneWidget);
    await tester.tap(find.byTooltip('返回（自动保存进度）'));
    await tester.pumpAndSettle();
    expect(releases, 1);
    expect(find.text('打开播放器'), findsOneWidget);
  });
}

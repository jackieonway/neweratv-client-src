import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:neweratv/features/live/data/live_models.dart';
import 'package:neweratv/features/live/domain/live_controller.dart';

import '../support/media_fixtures.dart' show FakeMediaAdapter;

void main() {
  String list(String tag) =>
      '#EXTM3U\n#EXTINF:-1,$tag\nhttps://example.invalid/$tag.m3u8';
  late LiveController c;
  late FakeMediaAdapter adapter;
  late Future<String> Function() load;
  setUp(() async {
    load = () async => list('A');
    adapter = FakeMediaAdapter();
    c = LiveController(
      adapterFactory: () => adapter,
      cookieResolver: () => null,
      localResolver: LocalLiveResolver(
        sources: () => [
          for (final key in ['one', 'two'])
            LiveSourceEntry(
              key: key,
              name: key,
              url: 'https://example.invalid/$key',
            ),
        ],
        fetchContent: (_) => load(),
      ),
    )..bind(localMode: true);
    await c.loadSources();
    await c.tune(c.channels.first);
  });
  tearDown(() => c.close());
  test('刷新列表不释放当前频道，失败和空清单保留旧列表', () async {
    final channel = c.currentChannel;
    load = () async => list('B');
    expect(await c.refreshChannels(), true);
    expect(c.currentChannel, same(channel));
    expect(c.phase, LivePhase.playing);
    expect(adapter.released, false);
    await c.pause();
    load = () async => throw StateError('offline');
    expect(await c.refreshChannels(), false);
    load = () async => '#EXTM3U';
    expect(await c.refreshChannels(), false);
    expect(c.channels.single.name, 'B');
    expect(c.currentChannel, same(channel));
    expect(adapter.released, false);
    expect(c.phase, LivePhase.paused);
  });
  for (final action in ['refresh', 'switch', 'stop', 'reset']) {
    test('丢弃迟到的刷新：$action', () async {
      final old = Completer<String>();
      load = () => old.future;
      final pending = c.refreshChannels();
      load = () async => list('B');
      switch (action) {
        case 'refresh':
          await c.refreshChannels();
        case 'switch':
          await c.selectSource('two');
        case 'stop':
          await c.stop();
        case 'reset':
          c.bind(localMode: true, reset: true);
      }
      old.complete(list('late'));
      expect(await pending, isNull);
      expect(c.channels.map((x) => x.name), isNot(contains('late')));
    });
  }
}

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:neweratv/features/live/domain/live_controller.dart';

import '../support/live_fixtures.dart';
import '../support/media_fixtures.dart' show FakeMediaAdapter;

void main() {
  List<Map<String, String>> list(String tag) => [fixtureChannel(tag)];
  late LiveController c;
  late FakeMediaAdapter adapter;
  late Future<List<Map<String, String>>> Function() load;
  setUp(() async {
    load = () async => list('A');
    adapter = FakeMediaAdapter();
    c = LiveController(
      adapterFactory: () => adapter,
      cookieResolver: () => null,
      api: liveApi(
        sources: const {'one': 'one', 'two': 'two'},
        channels: (_) => load(),
      ),
    );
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
    load = () async => [];
    expect(await c.refreshChannels(), false);
    expect(c.channels.single.name, 'B');
    expect(c.currentChannel, same(channel));
    expect(adapter.released, false);
    expect(c.phase, LivePhase.paused);
  });
  for (final action in ['refresh', 'switch', 'stop', 'reset']) {
    test('丢弃迟到的刷新：$action', () async {
      final old = Completer<List<Map<String, String>>>();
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
          c.reset();
      }
      old.complete(list('late'));
      expect(await pending, isNull);
      expect(c.channels.map((x) => x.name), isNot(contains('late')));
    });
  }
}

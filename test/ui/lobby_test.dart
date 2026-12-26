import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:neweratv/core/navigation/app_destination.dart';
import 'package:neweratv/core/theme/player_v2.dart';
import 'package:neweratv/features/live/data/live_models.dart';
import 'package:neweratv/features/live/domain/live_controller.dart';
import 'package:neweratv/features/live/ui/live_page.dart';
import 'package:neweratv/features/shell/player_navigation.dart';

import '../support/media_fixtures.dart' show FakeMediaAdapter;
import '../support/ui_capture.dart';

void main() {
  setUpAll(loadUiFonts);
  for (final size in uiSizes) {
    for (final day in [false, true]) {
      final name = '${size.width.toInt()}-${day ? 'day' : 'night'}';
      testWidgets(name, (t) async {
        t.view.devicePixelRatio = 1;
        t.view.physicalSize = size;
        addTearDown(t.view.reset);
        final key = GlobalKey();
        const names = [
          '浙江卫视',
          'CCTV-1',
          'CCTV-4',
          '湖南卫视',
          'CCTV-5',
          'CGTN',
          'CCTV-9',
          '东方卫视',
          'CCTV-13',
          '江苏卫视',
        ];
        final controller = LiveController(
          adapterFactory: () => FakeMediaAdapter(),
          cookieResolver: () => null,
          localResolver: LocalLiveResolver(
            sources: () => [
              const LiveSourceEntry(
                key: 'main',
                name: '中国频道',
                url: 'https://example.invalid/main',
              ),
              const LiveSourceEntry(
                key: 'other',
                name: '备用',
                url: 'https://example.invalid/other',
              ),
            ],
            fetchContent: (url) async =>
                '#EXTM3U\n${[for (final (i, n) in names.indexed) '#EXTINF:-1 group-title="${n.startsWith('CCTV') ? '央视' : '其他'}",${url.endsWith('other') ? '备用' : ''}$n\nhttps://example.invalid/$i.m3u8'].join('\n')}',
          ),
        )..bind(localMode: true);
        addTearDown(controller.dispose);
        await t.pumpWidget(
          MaterialApp(
            theme: reviewTheme(day),
            home: RepaintBoundary(
              key: key,
              child: Scaffold(
                backgroundColor: PlayerPalette(day).background,
                body: Padding(
                  padding: EdgeInsets.only(top: size.width == 390 ? 29 : 0),
                  child: LivePage(controller: controller),
                ),
                bottomNavigationBar: PlayerNavigation(
                  selected: AppDestination.live,
                  onSelect: (_) {},
                ),
              ),
            ),
          ),
        );
        await t.pumpAndSettle();
        expect(t.takeException(), isNull);
        expect(
          t.getSize(find.byKey(const ValueKey('live-channel-1'))).height,
          116,
        );
        await captureUi(t, key, 'lobby/$name');
        Future<void> tap(Finder f) async {
          await t.tap(f);
          await t.pumpAndSettle();
        }

        await tap(find.byTooltip('我的收藏'));
        expect(find.text('暂无收藏'), findsOneWidget);
        await tap(find.byTooltip('定位当前频道'));
        await tap(find.byKey(const ValueKey('live-group-picker')));
        await tap(find.text('央视'));
        expect(find.text('浙江卫视'), findsNothing);
        await tap(find.byKey(const ValueKey('live-source-picker')));
        await tap(find.text('备用'));
        expect(find.text('备用浙江卫视'), findsOneWidget);
        await tap(find.text('备用浙江卫视'));
        expect(controller.currentChannel?.name, '备用浙江卫视');
        expect(t.takeException(), isNull);
      });
    }
  }
}

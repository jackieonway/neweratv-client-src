import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:neweratv/core/theme/player_v2.dart';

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
        var taps = 0;
        await t.pumpWidget(
          MaterialApp(
            theme: ThemeData(
              fontFamily: uiCaptureEnabled ? 'SC' : null,
              brightness: day ? Brightness.light : Brightness.dark,
            ),
            home: Scaffold(
              body: Align(
                alignment: Alignment.topCenter,
                child: RepaintBoundary(
                  key: key,
                  child: PlayerHeading(
                    '电视直播',
                    action: IconButton(
                      onPressed: () => taps++,
                      tooltip: '我的收藏',
                      icon: const FavoriteMark(),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        expect(t.getSize(find.byType(IconButton)), const Size.square(44));
        expect(
          t.getSize(find.byKey(key)),
          Size(size.width, size.width == 390 ? 69 : 82),
        );
        await captureUi(t, key, 'heading/$name');
        await t.tap(find.byType(IconButton));
        expect(taps, 1);
        expect(t.takeException(), isNull);
      });
    }
  }
}

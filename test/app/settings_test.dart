import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:neweratv/core/theme/theme_mode_controller.dart';
import 'package:neweratv/features/playback/data/playback_preferences.dart';
import 'package:neweratv/features/playback/domain/playback_preferences_controller.dart';
import 'package:neweratv/features/settings/settings_page.dart';

void main() {
  test('旧偏好缺少直播重连字段时保持历史默认开启', () {
    expect(PlaybackPreferences.fromJson({}).liveAutoReconnect, isTrue);
    final saved = const PlaybackPreferences(liveAutoReconnect: false).toJson();
    expect(PlaybackPreferences.fromJson(saved).liveAutoReconnect, isFalse);
  });

  for (final size in const [Size(390, 844), Size(844, 390), Size(1180, 820)]) {
    for (final brightness in Brightness.values) {
      testWidgets('设置修改同一份播放偏好且按账号回读 $size $brightness', (tester) async {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final repository = InMemoryPlaybackPreferencesRepository();
        PlaybackPreferencesController bind(String key) =>
            PlaybackPreferencesController(
              repository: repository,
              spaceKey: key,
            );
        final prefs = bind('site:qa:a');
        final theme = ThemeModeController();
        addTearDown(prefs.dispose);
        addTearDown(theme.dispose);
        await prefs.load();
        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData(brightness: brightness),
            home: Scaffold(
              body: SettingsPage(themeController: theme, preferences: prefs),
            ),
          ),
        );
        final controls = [
          find.text('自动连播'),
          find.text('断流自动重连'),
          find.text('直播横屏自动全屏'),
          find.text('去广告'),
        ];
        for (final control in controls) {
          await tester.ensureVisible(control);
          await tester.tap(control);
          await tester.pumpAndSettle();
        }
        expect(prefs.preferences.liveAutoReconnect, isFalse);
        expect(prefs.preferences.autoFullscreen, isTrue);
        expect(prefs.preferences.autoNext, isFalse);
        expect(prefs.preferences.blockAdEnabled, isTrue);
        final restarted = bind('site:qa:a');
        final other = bind('site:qa:b');
        addTearDown(restarted.dispose);
        addTearDown(other.dispose);
        await restarted.load();
        await other.load();
        expect(restarted.preferences.toJson(), prefs.preferences.toJson());
        expect(other.preferences.liveAutoReconnect, isTrue);
        expect(other.preferences.autoFullscreen, isFalse);
        expect(other.preferences.autoNext, isTrue);
        expect(other.preferences.blockAdEnabled, isNull);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      });
    }
  }
}

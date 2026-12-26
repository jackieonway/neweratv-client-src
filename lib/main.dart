import 'dart:async';

import 'package:flutter/material.dart';
import 'package:video_player_media_kit/video_player_media_kit.dart';

import 'app.dart';
import 'core/platform/app_platform.dart';
import 'core/network/api_transport.dart';
import 'core/theme/file_theme_mode_store.dart';
import 'features/local/data/local_repository.dart';
import 'features/local/domain/local_space_controller.dart';
import 'features/local/domain/subscription_fetcher.dart';
import 'features/profile/data/personal_repository.dart';
import 'features/profile/domain/personal_controller.dart';
import 'features/session/data/auth_api.dart';
import 'features/session/data/session_store.dart';
import 'features/session/data/secure_session_store.dart';
import 'features/session/domain/session_controller.dart';

import 'features/playback/data/preferences_repository.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await AppPlatformInfo.detectTelevision();
  VideoPlayerMediaKit.ensureInitialized(windows: true, linux: true);
  final transport = HttpApiTransport();
  final session = SessionController(
    authApi: AuthApi(transport),
    // 正式入口按站点持久化 Cookie 与账号；测试入口可注入内存仓储。
    store:
        AppPlatformInfo.current == AppPlatform.ios ||
            AppPlatformInfo.current == AppPlatform.macos ||
            AppPlatformInfo.current == AppPlatform.linux
        ? SecureSessionStore()
        : LazyFileSessionStore(),
  );
  final localSpace = LocalSpaceController(
    fetcher: HttpSubscriptionFetcher(transport),
    repository: LazyFileLocalRepository(),
  );
  await localSpace.restore();
  final personal = PersonalController(
    repository: LazyFilePersonalRepository(),
    spaceKey: 'guest',
    accountId: 'guest',
    onUnauthorized: session.handleUnauthorized,
  );
  runApp(
    NewEraTVApp(
      themeModeStore: FileThemeModeStore(),
      playbackRepository: FilePlaybackPreferencesRepository(),
      sessionController: session,
      localSpaceController: localSpace,
      personalController: personal,
    ),
  );
  unawaited(session.restoreLastSite());
}

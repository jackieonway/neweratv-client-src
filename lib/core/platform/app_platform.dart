import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart';

/// 平台能力探测。仅描述“运行于何平台”，业务权限与之无关。
/// 为 Android → Windows → Android TV → iOS/macOS/Linux 的统一适配预留单一入口。
enum AppPlatform { android, ios, windows, macos, linux, web, unknown }

abstract final class AppPlatformInfo {
  static AppPlatform get current {
    if (kIsWeb) return AppPlatform.web;
    if (Platform.isAndroid) return AppPlatform.android;
    if (Platform.isIOS) return AppPlatform.ios;
    if (Platform.isWindows) return AppPlatform.windows;
    if (Platform.isMacOS) return AppPlatform.macos;
    if (Platform.isLinux) return AppPlatform.linux;
    return AppPlatform.unknown;
  }

  static bool get isMobile =>
      current == AppPlatform.android || current == AppPlatform.ios;
  static bool get isDesktop =>
      current == AppPlatform.windows ||
      current == AppPlatform.macos ||
      current == AppPlatform.linux;

  static bool _television = false;
  static bool _nativeVideoView = false;
  static bool get useNativeVideoView => _nativeVideoView;
  static bool get isTvLikely => _television;

  static Future<void> detectTelevision() async {
    if (current != AppPlatform.android) return;
    final caps = await const MethodChannel('neweratv/device')
        .invokeMapMethod<String, bool>('television');
    _television = caps?['tv'] == true;
    // 部分 x86 电视环境的纹理映射器在多次释放旧视频缓冲时可能卡住渲染线程。
    _nativeVideoView = _television && caps?['x86'] == true;
    if (_television) {
      await SystemChrome.setPreferredOrientations([
        DeviceOrientation.landscapeLeft,
        DeviceOrientation.landscapeRight,
      ]);
    }
  }
}

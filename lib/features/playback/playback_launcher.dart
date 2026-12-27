import 'package:flutter/widgets.dart';

import 'data/playback_models.dart';

/// 打开详情或播放路由。由应用根绑定站点详情加载器，
/// 每次打开创建独立 [PlaybackController]（随路由关闭释放）。
typedef PlaybackLauncher = void Function(
  BuildContext context,
  PlaybackTarget target,
);

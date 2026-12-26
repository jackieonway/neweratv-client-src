import 'package:flutter/widgets.dart';

import 'data/playback_models.dart';

/// 打开详情/播放路由。由应用根装配：按模式绑定站点或本地详情加载器，
/// 每次打开创建独立 [PlaybackController]（随路由关闭释放）。
typedef PlaybackLauncher = void Function(
  BuildContext context,
  PlaybackTarget target,
);

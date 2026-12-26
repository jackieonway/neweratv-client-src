import '../../../core/navigation/tv_navigation.dart';

import 'package:neweratv/features/playback/data/playback_preferences.dart';

import 'playback_output.dart';

import 'package:flutter/material.dart';

/// 只组合画面与浮层，播放器生命周期由上层会话持有。
class VideoStage extends StatelessWidget {
  const VideoStage({
    super.key,
    required this.surface,
    this.output,
    required this.title,
    required this.back,
    required this.settings,
    required this.bottom,
    required this.playing,
    required this.toggle,
    this.remoteStep,
    this.remoteSeek,
    this.obstruction,
    this.playKey,
    this.backKey,
    this.settingsKey,
    this.backLabel = "返回",
  });
  final PlaybackOutput? output;
  final ValueChanged<int>? remoteStep, remoteSeek;
  final Widget? surface, obstruction;
  final String title;
  final VoidCallback back, settings, toggle;
  final Widget bottom;
  final bool playing;
  final Key? playKey, backKey, settingsKey;
  final String backLabel;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, box) {
        final wide = box.maxWidth > 400;
        return IconTheme(
          data: const IconThemeData(color: Colors.white, size: 22),
          child: DefaultTextStyle(
            style: TextStyle(
              color: Colors.white,
              fontSize: wide ? 17 : 14,

              fontFamily: Theme.of(context).textTheme.bodyMedium?.fontFamily,
            ),
            child: ColoredBox(
              color: Colors.black,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  ?surface,
                  TvControls(
                    playing: playing,
                    blocked: obstruction != null,
                    toggle: toggle,
                    step: remoteStep,
                    seek: remoteSeek,
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onDoubleTap: toggle,
                          child: const DecoratedBox(
                            decoration: BoxDecoration(
                              gradient: LinearGradient(
                                begin: Alignment.topCenter,
                                end: Alignment.bottomCenter,
                                colors: [
                                  Color(0x88000000),
                                  Colors.transparent,
                                  Colors.transparent,
                                  Color(0xbb000000),
                                ],
                                stops: [0, .35, .6, 1],
                              ),
                            ),
                          ),
                        ),
                        Positioned(
                          left: wide ? 26 : 14,
                          right: wide ? 22 : 9,
                          bottom: wide ? 12 : 4,
                          child: bottom,
                        ),
                        // 错误按钮盖住进度条，顶部返回始终在遮罩上方。
                        ?obstruction,
                        Positioned(
                          left: wide ? 14 : 5,
                          right: wide ? 19 : 8,
                          top: wide ? 14 : 8,
                          child: Row(
                            children: [
                              stageButton(
                                Icons.chevron_left,
                                backLabel,
                                back,
                                key: backKey,
                              ),
                              Expanded(
                                child: Text(
                                  title,
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w600,
                                  ),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                              stageButton(
                                Icons.picture_in_picture_alt_outlined,
                                '画中画',
                                output == null
                                    ? null
                                    : () => output!.enter(context),
                              ),
                              stageButton(
                                Icons.cast,
                                '投屏',
                                output == null
                                    ? null
                                    : () => output!.cast(context),
                              ),
                              stageButton(
                                Icons.settings_outlined,
                                '播放设置',
                                settings,
                                key: settingsKey,
                              ),
                            ],
                          ),
                        ),
                        if (obstruction == null)
                          Center(
                            child: Material(
                              color: const Color(0x77000000),
                              shape: const CircleBorder(),
                              child: SizedBox.square(
                                dimension: wide ? 75 : 51,
                                child: IconButton(
                                  key: playKey,
                                  autofocus: TvNavigation.enabled(context),
                                  tooltip: playing ? '暂停' : '播放',
                                  color: Colors.white,
                                  iconSize: wide ? 35 : 27,
                                  onPressed: toggle,
                                  icon: Icon(
                                    playing ? Icons.pause : Icons.play_arrow,
                                  ),
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

Widget stageButton(
  IconData icon,
  String label,
  VoidCallback? onTap, {
  Key? key,
}) => SizedBox.square(
  dimension: 44,
  child: IconButton(
    key: key,
    onPressed: onTap,
    tooltip: label,
    color: Colors.white,
    disabledColor: Colors.white38,
    icon: Icon(icon, size: 21),
  ),
);
Widget stageAction(String text, VoidCallback onTap, {Key? key}) => InkWell(
  key: key,
  onTap: onTap,
  child: Container(
    alignment: Alignment.center,
    constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
    padding: const EdgeInsets.symmetric(horizontal: 5),
    child: Text(text),
  ),
);

/// 仅改变纹理约束，使用媒体原始宽高比，不重建适配器。
Widget? fitVideo(Widget? surface, PictureMode mode) {
  if (surface == null) return null;
  final ratio = surface is AspectRatio ? surface.aspectRatio : 16 / 9;
  if (mode == PictureMode.wide || mode == PictureMode.classic) {
    return Center(
      child: AspectRatio(
        aspectRatio: mode == PictureMode.wide ? 16 / 9 : 4 / 3,
        child: surface,
      ),
    );
  }
  return LayoutBuilder(
    builder: (context, bounds) => SizedBox.expand(
      child: FittedBox(
        clipBehavior: Clip.hardEdge,
        fit: mode == PictureMode.cover ? BoxFit.cover : BoxFit.contain,
        child: SizedBox(
          width: bounds.maxWidth,
          child: AspectRatio(aspectRatio: ratio, child: surface),
        ),
      ),
    ),
  );
}

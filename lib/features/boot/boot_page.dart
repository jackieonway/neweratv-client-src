import 'package:flutter/material.dart';

import '../../core/app_name.dart';

import '../../core/platform/app_platform.dart';
import '../../core/theme/app_colors.dart';
import 'dawn_scene.dart';

/// 启动/根页面（阶段 1）。
///
/// 只呈现品牌与平台信息，证明真实 Flutter 页面已在设备冷启动；
/// 不出现业务按钮、不做联网、不伪造成功态。启动/登录流程在阶段 2、3 接入。
class BootPage extends StatefulWidget {
  const BootPage({super.key});

  @override
  State<BootPage> createState() => _BootPageState();
}

class _BootPageState extends State<BootPage>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1400),
  )..forward();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final onScene = AppColors.nightOnBackground;
    final platformLabel = _platformLabel(AppPlatformInfo.current);

    return Scaffold(
      body: SafeArea(
        child: Stack(
          fit: StackFit.expand,
          children: [
            AnimatedBuilder(
              animation: _controller,
              builder: (context, _) => CustomPaint(
                painter: DawnScenePainter(
                  progress: Curves.easeOut.transform(_controller.value),
                ),
                size: Size.infinite,
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 28),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Image.asset('assets/brand/dawn-mark.png', width: 34),
                      const SizedBox(width: 12),
                      Text(
                        '光起，故事开场',
                        style: theme.textTheme.titleMedium?.copyWith(
                          color: onScene,
                          letterSpacing: 0.6,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                  ),
                  const Spacer(),
                  Text(
                    AppName.of(context),
                    style: theme.textTheme.displayMedium?.copyWith(
                      color: onScene,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 4,
                    ),
                  ),
                  const SizedBox(height: 10),
                  Text(
                    '把一路的光，留到下一集。',
                    style: theme.textTheme.bodyLarge?.copyWith(
                      color: AppColors.nightOnBackgroundMuted,
                      letterSpacing: 1.2,
                    ),
                  ),
                  const SizedBox(height: 28),
                  Row(
                    children: [
                      _Tag(label: '启动就绪', color: AppColors.ember),
                      const SizedBox(width: 10),
                      _Tag(
                        label: platformLabel,
                        color: AppColors.nightOnBackgroundMuted,
                      ),
                    ],
                  ),
                  const SizedBox(height: 24),
                  if (!isDark)
                    Text(
                      '深色/浅色主题由系统偏好决定',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: AppColors.nightOnBackgroundMuted,
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  static String _platformLabel(AppPlatform p) => switch (p) {
    AppPlatform.android => 'Android',
    AppPlatform.ios => 'iOS',
    AppPlatform.windows => 'Windows',
    AppPlatform.macos => 'macOS',
    AppPlatform.linux => 'Linux',
    AppPlatform.web => 'Web',
    AppPlatform.unknown => 'Unknown',
  };
}

class _Tag extends StatelessWidget {
  const _Tag({required this.label, required this.color});

  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(
        color: AppColors.nightPanel.withValues(alpha: 0.7),
        border: Border.all(color: color.withValues(alpha: 0.5)),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Text(
        label,
        style: TextStyle(
          color: color,
          fontSize: 13,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}

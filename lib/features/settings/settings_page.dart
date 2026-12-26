import 'package:flutter/material.dart';

import '../../core/app_name.dart';
import '../../core/theme/theme_mode_controller.dart';
import '../../core/widgets/dawn_layout.dart';
import '../playback/domain/playback_preferences_controller.dart';
import '../playback/ui/vod_info.dart';

const _appVersion = '1.0.0';

class SettingsPage extends StatelessWidget {
  const SettingsPage({
    super.key,
    required this.themeController,
    this.preferences,
    this.openAccount,
    this.openAdmin,
    this.openSpace,
    this.openDevices,
  });

  final ThemeModeController themeController;
  final PlaybackPreferencesController? preferences;
  final VoidCallback? openAccount;
  final VoidCallback? openSpace;
  final ValueChanged<BuildContext>? openAdmin;
  final ValueChanged<BuildContext>? openDevices;

  @override
  Widget build(BuildContext context) {
    final prefs = preferences;
    Widget toggle(
      String title,
      bool value,
      ValueChanged<bool> change, {
      Key? key,
    }) => DawnRow(
      title,
      key: key,
      tap: () => change(!value),
      trailing: dawnSwitch(value: value, onChanged: change),
    );
    return ListenableBuilder(
      listenable: Listenable.merge([themeController, prefs]),
      builder: (_, _) => DawnPage(
        title: '设置',
        children: [
          const DawnSection('外观'),
          Wrap(
            spacing: 10,
            children: [
              for (final (mode, title) in [
                (ThemeMode.system, '跟随系统'),
                (ThemeMode.light, '晨光'),
                (ThemeMode.dark, '夜幕'),
              ])
                VodPill(
                  title,
                  () => themeController.setMode(mode),
                  selected: themeController.mode == mode,
                ),
            ],
          ),
          if (prefs != null) ...[
            const DawnSection('播放'),
            DawnBox([
              toggle('自动连播', prefs.preferences.autoNext, prefs.setAutoNext),
              toggle(
                '去广告',
                prefs.preferences.blockAdEnabled ?? false,
                prefs.setBlockAdEnabled,
                key: const ValueKey('settings-block-ad'),
              ),
              toggle(
                '断流自动重连',
                prefs.preferences.liveAutoReconnect,
                prefs.setLiveAutoReconnect,
                key: const ValueKey('settings-live-auto-reconnect'),
              ),
            ]),
            if (prefs.message case final message?) Text(message),
          ],
          const DawnSection('账号与服务'),
          DawnBox([
            if (openAccount != null) DawnRow('账号与站点', tap: openAccount),
            if (openDevices != null)
              DawnRow(
                '设备管理',
                key: const ValueKey('settings-devices'),
                tap: () => openDevices!(context),
              ),
            if (openAdmin != null)
              DawnRow('站点管理', tap: () => openAdmin!(context)),
            DawnRow(
              '关于 ${AppName.fallback}',
              trailing: const Text(_appVersion),
              tap: () => showDialog<void>(
                context: context,
                builder: (_) => const _AboutDialog(),
              ),
            ),
          ]),
          if (openSpace != null)
            DawnBox([DawnRow('本地订阅与数据空间', tap: openSpace)]),
          if (prefs != null) ...[
            const DawnSection('更多播放设置'),
            DawnBox([
              toggle(
                '直播横屏自动全屏',
                prefs.preferences.autoFullscreen,
                prefs.setAutoFullscreen,
              ),
              toggle(
                '选集倒序',
                prefs.preferences.reverseOrder,
                prefs.setReverseOrder,
              ),
            ]),
          ],
        ],
      ),
    );
  }
}

class _AboutDialog extends StatelessWidget {
  const _AboutDialog();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AlertDialog(
      scrollable: true,
      constraints: const BoxConstraints(maxWidth: 400),
      insetPadding: const EdgeInsets.all(24),
      title: Row(
        children: [
          Image.asset('assets/brand/dawn-mark.png', width: 48, height: 48),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(AppName.fallback),
                Text(
                  '版本 $_appVersion',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
      content: const Text(
        '${AppName.fallback} 是一款影视点播和电视直播客户端。'
        '连接站点后，你可以搜索影片、追看新番、查看直播节目单。\n\n'
        '在其他设备上登录同一站点的账号，即可同步收藏和观看进度。',
        style: TextStyle(height: 1.55),
      ),
      actions: [
        FilledButton(
          autofocus: true,
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('关闭'),
        ),
      ],
    );
  }
}

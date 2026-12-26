import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../data/dlna_renderer.dart';

/// 归属播放会话，普通画面与全屏共用。不重新创建解码器。
class PlaybackOutput extends ChangeNotifier {
  PlaybackOutput({
    required this.url,
    required this.pause,
    required this.isPlaying,
    this.position,
    this.discover = DlnaRenderer.discover,
  }) {
    if (defaultTargetPlatform == TargetPlatform.iOS) {
      if (_sessions.isEmpty) {
        _audio.setMethodCallHandler((call) async {
          if (call.method == 'interrupted') {
            await Future.wait(_sessions.toList().map((s) => s._interrupt()));
          }
        });
      }
      _sessions.add(this);
      _lifecycle = AppLifecycleListener(onInactive: _interrupt);
    }
  }

  // 系统中断后保留进度，用户手动继续，避免与电话或其他音源争抢。
  static const _audio = MethodChannel('neweratv/audio');
  static final _sessions = <PlaybackOutput>{};
  AppLifecycleListener? _lifecycle;
  bool _pausing = false;
  Future<void> _interrupt() async {
    if (_disposed || _pausing || !isPlaying()) return;
    _pausing = true;
    try {
      await pause();
    } finally {
      _pausing = false;
    }
  }

  final String? Function() url;
  final Future<void> Function() pause;
  final bool Function() isPlaying;
  final Duration Function()? position;
  final Future<List<DlnaRenderer>> Function() discover;
  static const channel = MethodChannel('neweratv/picture_in_picture');
  static PlaybackOutput? _owner;
  bool _pip = false, _disposed = false;
  bool get pip => _pip;
  DlnaRenderer? renderer;
  bool remotePaused = false;
  @override
  void dispose() {
    _disposed = true;
    _lifecycle?.dispose();
    if (_sessions.remove(this) && _sessions.isEmpty) {
      _audio.setMethodCallHandler(null);
    }
    if (_owner == this) {
      channel.setMethodCallHandler(null);
      _owner = null;
    }
    super.dispose();
  }

  void _change(bool active) {
    if (_disposed) return;
    _pip = active;
    notifyListeners();
  }

  Future<void> enter(BuildContext context) async {
    if (_pip || _disposed) return;
    final messages = ScaffoldMessenger.of(context);
    if (!isPlaying()) {
      messages.showSnackBar(const SnackBar(content: Text('请先开始播放')));
      return;
    }
    _owner = this;
    channel.setMethodCallHandler((call) async {
      if (call.method == 'changed') _change(call.arguments == true);
    });
    _change(true);
    await WidgetsBinding.instance.endOfFrame;
    if (_disposed) return;
    try {
      if (await channel.invokeMethod<bool>('enter') == true) return;
    } on PlatformException {
      /* 系统设置禁用 */
    } on MissingPluginException {
      /* 非安卓 */
    }
    _change(false);
    if (messages.mounted) {
      messages.showSnackBar(const SnackBar(content: Text('无法开启小窗，请检查系统画中画权限')));
    }
  }

  Future<void> cast(BuildContext context) async {
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _Devices(this),
    );
  }

  static Uri? mediaUri(String? value) {
    final uri = Uri.tryParse(value ?? '');
    if (uri == null ||
        !['http', 'https'].contains(uri.scheme) ||
        uri.userInfo.isNotEmpty ||
        uri.host.isEmpty ||
        uri.host == 'localhost' ||
        uri.host == '::1' ||
        uri.host.startsWith('127.') ||
        uri.path.startsWith('/api/proxy/')) {
      return null;
    }
    return uri;
  }

  Future<String> start(DlnaRenderer device, Uri media) async {
    bool current() => !_disposed && mediaUri(url()) == media;
    if (!current()) return '播放内容已改变，请重新选择';
    await device.setMedia(media);
    if (!current()) return '播放内容已改变，请重新选择';
    await device.play();
    if (!current()) {
      await device.stop();
      return '播放内容已改变';
    }
    renderer = device;
    remotePaused = false;
    final at = position?.call() ?? Duration.zero;
    if (isPlaying()) await pause();
    if (at.inSeconds > 0) {
      try {
        await device.seek(at);
      } on Object {
        return '已发送播放指令，设备不支持定位';
      }
    }
    return '已发送播放指令，请在电视上确认画面';
  }
}

class _Devices extends StatefulWidget {
  const _Devices(this.output);
  final PlaybackOutput output;
  @override
  State<_Devices> createState() => _DevicesState();
}

class _DevicesState extends State<_Devices> {
  PlaybackOutput get output => widget.output;
  late final media = PlaybackOutput.mediaUri(output.url());
  List<DlnaRenderer> devices = [];
  bool scanning = false, busy = false;
  String status = '';
  @override
  void initState() {
    super.initState();
    if (output.renderer == null) _scan();
  }

  Future<void> _scan() async {
    if (media == null) {
      status = '当前视频地址仅能在本机使用';
      return;
    }
    setState(() {
      scanning = true;
      status = '正在查找同一局域网的电视…';
    });
    try {
      devices = await output.discover();
      status = devices.isEmpty
          ? '未发现设备，请检查同一无线网络及电视的 DLNA 开关'
          : '选择可信设备，播放地址将发送至该设备';
    } catch (_) {
      status = '无法搜索，请检查本地网络权限和无线网络';
    } finally {
      if (mounted) setState(() => scanning = false);
    }
  }

  Future<void> _run(Future<String> Function() action) async {
    setState(() {
      busy = true;
      status = '正在连接…';
    });
    try {
      status = await action();
    } catch (_) {
      status = '设备未接受操作，请检查设备连接及媒体格式';
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final tv = output.renderer;
    return PopScope(
      canPop: !busy,
      child: AlertDialog(
        scrollable: true,
        title: Text(
          tv == null ? '投屏到电视' : tv.name,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (scanning) const LinearProgressIndicator(),
            Text(status),
            if (tv == null)
              for (final d in devices)
                ListTile(
                  leading: const Icon(Icons.tv),
                  title: Text(
                    d.name,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  onTap: busy
                      ? null
                      : () => _run(() => output.start(d, media!)),
                ),
            if (tv != null)
              Wrap(
                children: [
                  TextButton(
                    onPressed: busy
                        ? null
                        : () => _run(() async {
                            if (output.remotePaused) {
                              await tv.play();
                            } else {
                              await tv.pause();
                            }
                            output.remotePaused = !output.remotePaused;
                            return output.remotePaused ? '已暂停' : '已继续';
                          }),
                    child: Text(output.remotePaused ? '继续投屏' : '暂停投屏'),
                  ),
                  TextButton(
                    onPressed: busy
                        ? null
                        : () => _run(() async {
                            await tv.stop();
                            output.renderer = null;
                            return '已停止投屏';
                          }),
                    child: const Text('停止投屏'),
                  ),
                ],
              ),
          ],
        ),
        actions: [
          if (tv == null && media != null)
            TextButton(
              onPressed: busy || scanning ? null : _scan,
              child: const Text('重新搜索'),
            ),
          TextButton(
            onPressed: busy ? null : () => Navigator.pop(context),
            child: Text(tv == null ? '关闭' : '保持投屏'),
          ),
        ],
      ),
    );
  }
}

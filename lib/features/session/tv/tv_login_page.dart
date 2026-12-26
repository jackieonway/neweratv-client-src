import 'dart:io';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:qr/qr.dart';

import '../../../core/theme/player_v2.dart';
import '../domain/session_controller.dart';
import 'tv_login_server.dart';

class TvLoginPage extends StatefulWidget {
  const TvLoginPage({super.key, required this.session});
  final SessionController session;

  @override
  State<TvLoginPage> createState() => _TvLoginPageState();
}

class _TvLoginPageState extends State<TvLoginPage> with WidgetsBindingObserver {
  TvLoginServer? _server;
  TvLoginPhase _phase = TvLoginPhase.waiting;
  List<InternetAddress> _addresses = [];
  int _generation = 0;
  String? _error;
  QrImage? _code;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _start();
  }

  void _stop() {
    _generation++;
    _server?.close();
    _server = null;
    _code = null;
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _stop();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if ((state == AppLifecycleState.paused ||
            state == AppLifecycleState.hidden) &&
        _phase != TvLoginPhase.done) {
      _stop();
      setState(() => _phase = TvLoginPhase.expired);
    }
  }

  Future<void> _start([InternetAddress? selected]) async {
    _stop();
    final generation = _generation;
    setState(() {
      _phase = TvLoginPhase.waiting;
      _error = null;
    });
    try {
      final addresses = await TvLoginServer.addresses();
      if (generation != _generation) return;
      if (addresses.isEmpty) {
        setState(() => _error = '未找到局域网，请连接无线网络或网线后重试。');
        return;
      }
      _addresses = addresses;
      final assets = await Future.wait([
        for (final file in ['index.html', 'nacl-fast.min.js', 'login.js'])
          rootBundle.loadString('assets/tv_setup/$file'),
      ]);
      if (generation != _generation) return;
      final server = await TvLoginServer.start(
        address: addresses.contains(selected) ? selected! : addresses.first,
        session: widget.session,
        page: assets.first,
        script: assets.skip(1).join(';\n'),
        onPhase: (phase) {
          if (generation != _generation) return;
          setState(() {
            _phase = phase;
            if (phase == TvLoginPhase.done || phase == TvLoginPhase.expired) {
              _code = null;
            }
          });
          if (phase == TvLoginPhase.done) Navigator.pop(context, true);
        },
      );
      if (generation != _generation) {
        server.close();
        return;
      }
      _server = server;
      setState(
        () => _code = QrImage(
          QrCode.fromData(
            data: server.url.toString(),
            errorCorrectLevel: QrErrorCorrectLevel.M,
          ),
        ),
      );
    } on Object {
      if (generation != _generation) return;
      _stop();
      setState(() => _error = '无法开启扫码登录，请检查电视的局域网权限。');
    }
  }

  @override
  Widget build(BuildContext context) => PopScope<bool>(
    onPopInvokedWithResult: (popped, _) {
      if (popped) _stop();
    },
    child: _content(context),
  );

  Widget _content(BuildContext context) {
    final p = PlayerPalette.of(context);
    final busy = _phase == TvLoginPhase.signingIn;
    final message =
        _error ??
        switch (_phase) {
          TvLoginPhase.waiting => '二维码 5 分钟内有效',
          TvLoginPhase.connected => '手机已连接，请在手机上填写信息',
          TvLoginPhase.signingIn => '正在连接站点并登录…',
          TvLoginPhase.failed => '登录失败，请在手机上检查后重试',
          TvLoginPhase.expired => '二维码已失效，请刷新',
          TvLoginPhase.done => '登录成功',
        };
    final retry = _error != null || _phase == TvLoginPhase.expired;
    return Scaffold(
      backgroundColor: p.background,
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, box) {
            final side = min(
              310.0,
              min(box.maxWidth * .36, box.maxHeight * .73),
            );
            return Center(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(20),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 860),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      SizedBox.square(
                        dimension: side,
                        child: _code != null
                            ? CustomPaint(painter: _QrPainter(_code!))
                            : Center(
                                child: retry
                                    ? Icon(
                                        Icons.qr_code_2,
                                        size: side * .6,
                                        color: p.muted,
                                      )
                                    : const CircularProgressIndicator(),
                              ),
                      ),
                      SizedBox(width: box.maxWidth * .05),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              '手机扫码登录',
                              style: TextStyle(
                                fontSize: 28,
                                color: p.ink,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            const SizedBox(height: 14),
                            Text(
                              '手机和电视连接同一可信局域网。用手机相机扫码，在浏览器中填写站点地址、账号和密码。',
                              style: TextStyle(
                                fontSize: 16,
                                height: 1.65,
                                color: p.muted,
                              ),
                            ),
                            const SizedBox(height: 14),
                            Text(
                              message,
                              style: TextStyle(fontSize: 16, color: p.accent),
                            ),
                            const SizedBox(height: 16),
                            Wrap(
                              spacing: 12,
                              runSpacing: 10,
                              children: [
                                FilledButton(
                                  autofocus: true,
                                  onPressed: busy ? null : () => _start(),
                                  child: Text(retry ? '重新连接' : '刷新二维码'),
                                ),
                                if (_addresses.length > 1 && _code != null)
                                  OutlinedButton(
                                    onPressed: busy
                                        ? null
                                        : () {
                                            final index = _addresses.indexWhere(
                                              (a) =>
                                                  a.address ==
                                                  _server!.url.host,
                                            );
                                            _start(
                                              _addresses[(index + 1) %
                                                  _addresses.length],
                                            );
                                          },
                                    child: Text('切换网络 · ${_server!.url.host}'),
                                  ),
                                TextButton(
                                  onPressed: () => Navigator.pop(context),
                                  child: const Text('返回'),
                                ),
                              ],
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
        ),
      ),
    );
  }
}

class _QrPainter extends CustomPainter {
  _QrPainter(this.image);
  final QrImage image;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = Colors.white);
    final paint = Paint()..isAntiAlias = false;
    final cell = size.shortestSide / (image.moduleCount + 8);
    for (var y = 0; y < image.moduleCount; y++) {
      for (var x = 0; x < image.moduleCount; x++) {
        if (image.isDark(y, x)) {
          canvas.drawRect(
            Rect.fromLTWH((x + 4) * cell, (y + 4) * cell, cell, cell),
            paint,
          );
        }
      }
    }
  }

  @override
  bool shouldRepaint(_QrPainter oldDelegate) => oldDelegate.image != image;
}

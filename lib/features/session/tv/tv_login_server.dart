import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:pinenacl/x25519.dart';

import '../../../core/network/api_transport.dart';
import '../../../core/network/site_url.dart';
import '../domain/session_controller.dart';

enum TvLoginPhase { waiting, connected, signingIn, failed, done, expired }

/// 仅在电视扫码页存活。密钥在二维码片段中，不随页面请求发送。
class TvLoginServer {
  TvLoginServer._(
    this._server,
    this._session,
    this._page,
    this._script,
    this._onPhase,
    Duration lifetime,
  ) {
    _timer = Timer(lifetime, () {
      close();
      _onPhase(TvLoginPhase.expired);
    });
    _server.idleTimeout = const Duration(seconds: 8);
    _server.listen(_handle);
  }

  final HttpServer _server;
  final SessionController _session;
  final String _page, _script;
  final void Function(TvLoginPhase) _onPhase;
  final _seen = <String>{};
  final _login = CancelToken();
  final _key = _newKey();
  late final _box = SecretBox(_key);
  late final Timer _timer;
  bool _closed = false, _busy = false;

  static Uint8List _newKey() {
    final random = Random.secure();
    return Uint8List.fromList(List.generate(32, (_) => random.nextInt(256)));
  }

  Uri get url => Uri(
    scheme: 'http',
    host: _server.address.address,
    port: _server.port,
    path: '/',
    fragment: base64Url.encode(_key),
  );

  static bool _private(InternetAddress address) {
    final a = address.rawAddress;
    return address.type == InternetAddressType.IPv4 &&
        (a[0] == 10 ||
            (a[0] == 192 && a[1] == 168) ||
            (a[0] == 172 && a[1] >= 16 && a[1] <= 31));
  }

  static Future<List<InternetAddress>> addresses() async {
    final interfaces = await NetworkInterface.list(
      type: InternetAddressType.IPv4,
    );
    int priority(NetworkInterface network) =>
        RegExp(r'^(wlan|eth|en)').hasMatch(network.name) ? 0 : 1;
    interfaces.sort((a, b) => priority(a).compareTo(priority(b)));
    return [
      for (final network in interfaces)
        if (!RegExp(r'^(tun|rmnet|veth|docker|wg|ppp)').hasMatch(network.name))
          ...network.addresses.where(_private),
    ];
  }

  static Future<TvLoginServer> start({
    required InternetAddress address,
    required SessionController session,
    required String page,
    required String script,
    required void Function(TvLoginPhase) onPhase,
    Duration lifetime = const Duration(minutes: 5),
  }) async {
    if (!_private(address) && !address.isLoopback) {
      throw ArgumentError('请选择局域网地址');
    }
    final server = await HttpServer.bind(address, 0, backlog: 8);
    return TvLoginServer._(server, session, page, script, onPhase, lifetime);
  }

  void close() {
    if (_closed) return;
    _closed = true;
    _timer.cancel();
    _login.cancel();
    unawaited(_server.close(force: true));
  }

  Future<void> _handle(HttpRequest request) async {
    final response = request.response..persistentConnection = false;
    response.headers
      ..set('Cache-Control', 'no-store')
      ..set('X-Content-Type-Options', 'nosniff')
      ..set('Referrer-Policy', 'no-referrer')
      ..set(
        'Content-Security-Policy',
        "default-src 'none'; script-src 'self'; style-src 'unsafe-inline'; connect-src 'self'; frame-ancestors 'none'; form-action 'none'; base-uri 'none'",
      );
    var done = false;
    try {
      final peer = request.connectionInfo?.remoteAddress;
      if (_closed ||
          peer == null ||
          (!_private(peer) && !peer.isLoopback) ||
          request.headers.value('host') != url.authority ||
          request.uri.hasQuery) {
        response.statusCode = 403;
        return;
      }
      if (request.method == 'GET') {
        if (request.uri.path == '/') {
          response.headers.contentType = ContentType.html;
          response.write(_page);
        } else if (request.uri.path == '/setup.js') {
          response.headers.contentType = ContentType(
            'text',
            'javascript',
            charset: 'utf-8',
          );
          response.write(_script);
        } else {
          response.statusCode = 404;
        }
        return;
      }
      if (request.method != 'POST' ||
          request.uri.path != '/setup' ||
          request.headers.value('origin') != url.origin ||
          request.headers.contentType?.mimeType != 'application/octet-stream' ||
          request.contentLength < 41 ||
          request.contentLength > 8192) {
        response.statusCode = 403;
        return;
      }
      final bytes = await request
          .fold<BytesBuilder>(BytesBuilder(), (b, data) => b..add(data))
          .timeout(const Duration(seconds: 5));
      if (_closed || _busy || _seen.length >= 64) {
        response.statusCode = 429;
        return;
      }
      final message = EncryptedMessage.fromList(bytes.takeBytes());
      final body = jsonDecode(utf8.decode(_box.decrypt(message)));
      final nonce = base64.encode(message.nonce);
      if (body is! Map<String, dynamic> || !_seen.add(nonce)) {
        response.statusCode = 403;
        return;
      }
      _busy = true;
      try {
        final result = await _dispatch(body);
        done = result['done'] == true;
        if (_closed) return;
        final data = utf8.encode(jsonEncode({...result, 'request': nonce}));
        response.headers.contentType = ContentType.binary;
        response.add(_box.encrypt(data).asTypedList);
        await response.close();
      } finally {
        _busy = false;
        if (done && !_closed) {
          close();
          _onPhase(TvLoginPhase.done);
        }
      }
    } on Object {
      if (!_closed) {
        try {
          response.statusCode = 400;
        } on StateError {
          // 手机可能已断开。
        }
      }
    } finally {
      try {
        await response.close();
      } on Object {
        // 短连接或页面关闭导致响应中断。
      }
    }
  }

  Future<Map<String, Object>> _dispatch(Map<String, dynamic> data) async {
    if (data['action'] == 'hello') {
      _onPhase(TvLoginPhase.connected);
      return {'site': _session.connectionTarget?.toString() ?? ''};
    }
    if (data case {
      'action': 'login',
      'site': String address,
      'user': String user,
      'password': String password,
    }) {
      if (user.trim().isEmpty || password.isEmpty) {
        return {'error': '请填写账号和密码'};
      }
      final Uri site;
      try {
        site = SiteUrl.normalize(address);
      } on FormatException catch (error) {
        return {'error': error.message};
      }
      if (_session.isBusy) return {'error': '电视正在连接，请稍后再试'};
      _onPhase(TvLoginPhase.signingIn);
      try {
        final connected = await _session.connect(
          site.toString(),
          restoreSession: false,
        );
        if (_closed) return {};
        if (!connected ||
            _session.base != site ||
            _session.status != SessionStatus.needLogin) {
          _onPhase(TvLoginPhase.failed);
          return {'error': '站点连接失败，请检查地址和电视上的提示'};
        }
        if (await _session.login(user.trim(), password, cancel: _login)) {
          return {'done': true};
        }
      } on Object {
        // 不向手机转发站点响应、Cookie 或异常详情。
      }
      if (!_closed) _onPhase(TvLoginPhase.failed);
      return {'error': '登录失败，请检查账号、密码和站点状态'};
    }
    return {'error': '不支持的操作'};
  }
}

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:neweratv/core/navigation/tv_navigation.dart';
import 'package:neweratv/features/session/data/auth_api.dart';
import 'package:neweratv/features/session/domain/session_controller.dart';
import 'package:neweratv/features/session/tv/tv_login_server.dart';
import 'package:neweratv/features/session/ui/account_page.dart';
import 'package:pinenacl/x25519.dart';

import '../support/account_transport.dart' show AccountTransport;

void main() {
  SessionController session({bool warning = false}) => SessionController(
    authApi: AuthApi(
      AccountTransport(registerEnabled: false, role: 'user', warning: warning),
    ),
  );

  test('扫码登录要求有效密钥，登录成功后停止服务，旧账号不替代本次登录', () async {
    final c = session();
    addTearDown(c.dispose);
    await c.connect('https://qa.example');
    await c.login('上次账号', 'old');
    final phases = <TvLoginPhase>[];
    final server = await TvLoginServer.start(
      address: InternetAddress.loopbackIPv4,
      session: c,
      page: '测试页面',
      script: '',
      onPhase: phases.add,
    );
    addTearDown(server.close);
    final url = server.url;
    final client = HttpOverrides.runWithHttpOverrides(
      () => HttpClient(),
      _LoopbackHttp(),
    )..findProxy = (_) => 'DIRECT';
    addTearDown(client.close);
    final box = SecretBox(base64Url.decode(url.fragment));
    Future<(int, List<int>)> post(List<int> bytes, {String? origin}) async {
      final req = await client.postUrl(url.resolve('/setup'));
      req.headers.set('Origin', origin ?? url.origin);
      req.headers.contentType = ContentType.binary;
      req.contentLength = bytes.length;
      req.add(bytes);
      final response = await req.close();
      return (
        response.statusCode,
        await response.fold<List<int>>([], (a, b) => a..addAll(b)),
      );
    }

    final hello = box.encrypt(utf8.encode('{"action":"hello"}'));
    expect((await post(hello, origin: 'https://wrong.invalid')).$1, 403);
    expect((await post(List.filled(60, 0))).$1, 400);
    expect(phases, isEmpty);
    final response = await post(hello);
    expect(response.$1, 200);
    expect(
      utf8.decode(
        box.decrypt(EncryptedMessage.fromList(Uint8List.fromList(response.$2))),
      ),
      contains('qa.example'),
    );
    expect((await post(hello)).$1, 403);
    final login = box.encrypt(
      utf8.encode(
        jsonEncode({
          'action': 'login',
          'site': 'https://qa.example',
          'user': '新账号',
          'password': 'test',
        }),
      ),
    );
    final result = await post(login);
    final reply = utf8.decode(
      box.decrypt(EncryptedMessage.fromList(Uint8List.fromList(result.$2))),
    );
    expect(jsonDecode(reply)['done'], isTrue);
    expect(reply, isNot(contains('TOKEN')));
    expect(c.snapshot?.username, '新账号');
    expect(phases, [
      TvLoginPhase.connected,
      TvLoginPhase.signingIn,
      TvLoginPhase.done,
    ]);
    await expectLater(post(login), throwsA(isA<SocketException>()));
  });

  test('扫码入口过期后不再接受连接', () async {
    final c = session();
    addTearDown(c.dispose);
    final expired = Completer<void>();
    final server = await TvLoginServer.start(
      address: InternetAddress.loopbackIPv4,
      session: c,
      page: '',
      script: '',
      lifetime: const Duration(milliseconds: 50),
      onPhase: (phase) {
        if (phase == TvLoginPhase.expired) expired.complete();
      },
    );
    final port = server.url.port;
    await expired.future.timeout(const Duration(seconds: 2));
    await expectLater(
      Socket.connect(InternetAddress.loopbackIPv4, port),
      throwsA(isA<SocketException>()),
    );
    expect(c.connectionTarget, isNull);
  });

  testWidgets('仅电视登录页提供手机扫码入口', (t) async {
    final c = session();
    addTearDown(c.dispose);
    for (final tv in [false, true]) {
      await t.pumpWidget(
        MaterialApp(
          builder: (_, child) => tv ? TvNavigation(child: child!) : child!,
          home: Scaffold(body: AccountPage(controller: c)),
        ),
      );
      await t.pumpAndSettle();
      expect(find.text('手机扫码登录'), tv ? findsOneWidget : findsNothing);
      expect(
        find.byKey(const ValueKey('account-server-url-field')),
        findsOneWidget,
      );
    }
  });
}

class _LoopbackHttp extends HttpOverrides {}

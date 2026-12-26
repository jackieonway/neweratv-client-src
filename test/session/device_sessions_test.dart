import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:neweratv/core/network/api_transport.dart';
import 'package:neweratv/features/session/devices/device_sessions_api.dart';
import 'package:neweratv/features/session/devices/device_sessions_page.dart';

import '../support/fake_transport.dart' show FakeTransport;
import '../support/session_fixtures.dart';

ApiResponse _json(Object body, {int status = 200}) =>
    ApiResponse(statusCode: status, headers: const {}, body: jsonEncode(body));

void main() {
  testWidgets('会话切换关闭待确认动作，网络失败不伪造成功', (tester) async {
    final scope = ValueNotifier<String?>(testSessionCookie);
    addTearDown(scope.dispose);
    final transport = FakeTransport(
      handler: (request, _) async {
        if (request.method == 'POST') throw StateError('网络断开');
        return _json({
          'sessions': [
            {'id': 'other', 'status': 'active', 'current': false},
          ],
          'has_more': false,
        });
      },
    );
    await tester.pumpWidget(
      MaterialApp(
        home: DeviceSessionsPage(
          api: DeviceSessionsApi(transport, Uri.parse('https://qa.example')),
          scope: scope,
          cookie: () => scope.value,
          logout: () async {},
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('退出其他设备'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('确认退出'));
    await tester.pumpAndSettle();
    expect(find.text('无法确认操作结果，请刷新列表后再试。'), findsOneWidget);
    expect(find.text('已登录'), findsOneWidget);
    await tester.tap(find.text('刷新'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('退出其他设备'));
    await tester.pumpAndSettle();
    scope.value = null;
    await tester.pumpAndSettle();
    await tester.tap(find.text('确认退出'));
    await tester.pumpAndSettle();
    expect(transport.requests.map((r) => r.method), ['GET', 'POST', 'GET']);
    expect(find.text('登录状态已变化，请返回后重新登录。'), findsOneWidget);
    expect(find.text('已登录'), findsNothing);
  });

  testWidgets('批量撤销必须确认并刷新，拒绝和到期不报成功', (tester) async {
    final scope = ValueNotifier<String?>(testSessionCookie);
    addTearDown(scope.dispose);
    var reject = true;
    var expired = false;
    final transport = FakeTransport(
      handler: (request, _) async {
        if (request.method == 'POST') {
          return reject
              ? _json({}, status: 403)
              : _json({'ok': true, 'revoked': 1});
        }
        if (expired) return _json({}, status: 401);
        return _json({
          'sessions': [
            {'id': 'other', 'status': 'active', 'current': false},
          ],
          'has_more': false,
        });
      },
    );
    await tester.pumpWidget(
      MaterialApp(
        home: DeviceSessionsPage(
          api: DeviceSessionsApi(transport, Uri.parse('https://qa.example')),
          scope: scope,
          cookie: () => scope.value,
          logout: () async {},
        ),
      ),
    );
    await tester.pumpAndSettle();
    Future<void> confirm() async {
      await tester.tap(find.text('退出其他设备'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('确认退出'));
      await tester.pumpAndSettle();
    }

    await confirm();
    expect(find.text('当前账号没有操作权限。'), findsOneWidget);
    expect(transport.requests.map((r) => r.method), ['GET', 'POST']);
    await tester.tap(find.text('刷新'));
    await tester.pumpAndSettle();
    reject = false;
    await confirm();
    expect(transport.requests.map((r) => r.method), [
      'GET',
      'POST',
      'GET',
      'POST',
      'GET',
    ]);
    expect(
      transport.requests[3].url.path,
      '/api/account/sessions/revoke-others',
    );
    expired = true;
    await tester.tap(find.text('刷新'));
    await tester.pumpAndSettle();
    expect(find.text('会话已过期，请重新登录。'), findsOneWidget);
    expect(find.text('未知设备 · 未知客户端'), findsNothing);
  });

  for (final size in const [Size(390, 844), Size(844, 390), Size(1180, 820)]) {
    for (final brightness in Brightness.values) {
      testWidgets('当前设备和未知设备、撤销确认边界 $size $brightness', (tester) async {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final scope = ValueNotifier<String?>(testSessionCookie);
        addTearDown(scope.dispose);
        var revoked = false;
        var logouts = 0;
        final transport = FakeTransport(
          handler: (request, _) async {
            if (request.method == 'DELETE') {
              revoked = true;
              return _json({'ok': true, 'revoked': 1, 'current': false});
            }
            return _json({
              'sessions': [
                {
                  'id': 'current',
                  'device': '本机',
                  'browser': '客户端',
                  'status': 'active',
                  'current': true,
                },
                {
                  'id': 'other',
                  'status': revoked ? 'revoked' : 'active',
                  'current': false,
                },
              ],
              'has_more': false,
            });
          },
        );
        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData(brightness: brightness),
            home: Builder(
              builder: (context) => Scaffold(
                body: TextButton(
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => DeviceSessionsPage(
                        api: DeviceSessionsApi(
                          transport,
                          Uri.parse('https://qa.example'),
                        ),
                        scope: scope,
                        cookie: () => scope.value,
                        logout: () async {
                          logouts++;
                          scope.value = null;
                        },
                      ),
                    ),
                  ),
                  child: const Text('打开'),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('打开'));
        await tester.pumpAndSettle();
        expect(find.text('当前设备'), findsOneWidget);
        expect(find.text('未知设备 · 未知客户端'), findsOneWidget);
        expect(find.textContaining('IP：'), findsNothing);
        await tester.ensureVisible(find.text('退出其他设备'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('退出其他设备'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('取消'));
        await tester.pumpAndSettle();
        expect(transport.requests, hasLength(1));
        final revoke = find.text('退出此设备');
        await tester.ensureVisible(revoke);
        await tester.pumpAndSettle();
        await tester.tap(revoke);
        await tester.pumpAndSettle();
        await tester.tap(find.text('确认退出'));
        await tester.pumpAndSettle();
        expect(transport.requests.map((r) => r.method), [
          'GET',
          'DELETE',
          'GET',
        ]);
        final deletion = transport.requests[1];
        expect(deletion.url.path, '/api/account/sessions/other');
        expect(deletion.wireHeaders['Origin'], 'https://qa.example');
        expect(find.text('已退出'), findsOneWidget);
        final current = find.text('退出当前设备');
        await tester.ensureVisible(current);
        await tester.pumpAndSettle();
        await tester.tap(current);
        await tester.pumpAndSettle();
        await tester.tap(find.text('确认退出'));
        await tester.pumpAndSettle();
        expect(logouts, 1);
        expect(transport.requests, hasLength(3));
        expect(find.text('打开'), findsOneWidget);
        expect(tester.takeException(), isNull);
      });
    }
  }
}

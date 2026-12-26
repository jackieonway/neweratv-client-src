import 'dart:async';
import 'dart:ui' show AppLifecycleState;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage_platform_interface/flutter_secure_storage_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:neweratv/core/network/api_failure.dart';
import 'package:neweratv/features/playback/ui/playback_output.dart';
import 'package:neweratv/features/session/data/secure_session_store.dart';
import 'package:neweratv/features/session/models/session_snapshot.dart';

class _Vault extends FlutterSecureStoragePlatform {
  final values = <String, String>{};
  bool locked = false;
  @override
  Future<void> deleteAll({required Map<String, String> options}) async =>
      values.clear();
  @override
  Future<bool> containsKey({
    required String key,
    required Map<String, String> options,
  }) async => values.containsKey(key);
  @override
  Future<void> write({
    required String key,
    required String value,
    required Map<String, String> options,
  }) async {
    if (locked) throw PlatformException(code: 'locked');
    expect(options['synchronizable'], 'false');
    values[key] = value;
  }

  @override
  Future<void> delete({
    required String key,
    required Map<String, String> options,
  }) async {
    values.remove(key);
  }

  @override
  Future<String?> read({
    required String key,
    required Map<String, String> options,
  }) async => values[key];
  @override
  Future<Map<String, String>> readAll({
    required Map<String, String> options,
  }) async => values;
}

void main() {
  const a = SessionSnapshot(
    siteId: 'https://a.test',
    baseUrl: 'https://a.test',
    cookie: 'ntv_session=a; ntv_refresh=a2',
  );
  const b = SessionSnapshot(
    siteId: 'https://b.test',
    baseUrl: 'https://b.test',
    cookie: 'ntv_session=b; ntv_refresh=b2',
  );
  test('钥匙串分站保存，退出不影响另一站', () async {
    final vault = _Vault();
    final store = SecureSessionStore(storage: vault);
    await store.saveLastSite(a.baseUrl);
    await Future.wait([store.save(a), store.save(b)]);
    expect((await store.loadAll()).length, 2);
    await store.remove(a.siteId);
    expect(await store.load(a.siteId), isNull);
    expect((await store.load(b.siteId))?.cookie, b.cookie);
    expect(await store.loadLastSite(), a.baseUrl);
  });
  test('钥匙串锁定时不另存明文，错站数据拒绝读取', () async {
    final vault = _Vault()..locked = true;
    final store = SecureSessionStore(storage: vault);
    await expectLater(store.save(a), throwsA(isA<ApiException>()));
    expect(vault.values, isEmpty);
    vault.locked = false;
    await store.save(a);
    vault.values['session.${b.siteId}'] = vault.values.values.single;
    await expectLater(store.load(b.siteId), throwsA(isA<ApiException>()));
  });
  testWidgets('iOS 系统中断与失活重叠只暂停一次，恢复时保持暂停', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    var pauses = 0;
    final pending = Completer<void>();
    final output = PlaybackOutput(
      url: () => null,
      isPlaying: () => true,
      pause: () {
        pauses++;
        return pending.future;
      },
    );
    try {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      expect(pauses, 1);
      await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
        'neweratv/audio',
        const StandardMethodCodec().encodeMethodCall(
          const MethodCall('interrupted'),
        ),
        (_) {},
      );
      pending.complete();
      await tester.pump();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      expect(pauses, 1);
    } finally {
      output.dispose();
      debugDefaultTargetPlatformOverride = null;
    }
  });
}

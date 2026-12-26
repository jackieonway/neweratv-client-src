import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

/// Base58Check 解码，与 Selene 使用的 `bs58check` 行为一致：
/// 先校验双 SHA256 的 4 字节校验和，再返回原始负载。
abstract final class Base58Check {
  static const String _alphabet =
      '123456789ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz';

  static Uint8List decodeRaw(String input) {
    final text = input.trim();
    if (text.isEmpty) throw const FormatException('订阅内容为空');

    var value = BigInt.zero;
    for (final codeUnit in text.codeUnits) {
      final index = _alphabet.codeUnits.indexOf(codeUnit);
      if (index < 0) throw const FormatException('订阅内容含无效 Base58 字符');
      value = value * BigInt.from(58) + BigInt.from(index);
    }

    final bytes = <int>[];
    while (value > BigInt.zero) {
      bytes.insert(0, (value % BigInt.from(256)).toInt());
      value ~/= BigInt.from(256);
    }
    // 前导 '1' 对应负载中的零字节，BigInt 运算会丢掉它们。
    for (final codeUnit in text.codeUnits) {
      if (codeUnit != 49) break; // '1'
      bytes.insert(0, 0);
    }

    return Uint8List.fromList(bytes);
  }

  static Uint8List decode(String input) => verify(decodeRaw(input));

  static Uint8List verify(Uint8List bytes) {
    if (bytes.length < 5) throw const FormatException('订阅内容过短');
    final payload = bytes.sublist(0, bytes.length - 4);
    final checksum = bytes.sublist(bytes.length - 4);
    final digest = sha256.convert(sha256.convert(payload).bytes).bytes;
    for (var i = 0; i < 4; i++) {
      if (checksum[i] != digest[i]) {
        throw const FormatException('订阅校验失败，内容可能被截断或篡改');
      }
    }
    return Uint8List.fromList(payload);
  }

  /// 仅供测试与脱敏样例生成，不参与正式订阅读取。
  static String encode(List<int> payload) {
    final digest = sha256.convert(sha256.convert(payload).bytes).bytes;
    final full = <int>[...payload, ...digest.sublist(0, 4)];
    var value = BigInt.zero;
    for (final byte in full) {
      value = value * BigInt.from(256) + BigInt.from(byte);
    }
    final buffer = StringBuffer();
    while (value > BigInt.zero) {
      final index = (value % BigInt.from(58)).toInt();
      buffer.write(_alphabet[index]);
      value ~/= BigInt.from(58);
    }
    for (final byte in full) {
      if (byte != 0) break;
      buffer.write('1');
    }
    return buffer.toString().split('').reversed.join();
  }

  static String encodeUtf8Json(Map<String, dynamic> json) =>
      encode(utf8.encode(jsonEncode(json)));
}

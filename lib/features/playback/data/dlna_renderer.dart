import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:xml/xml.dart';

/// 仅处理用户主动发起的同网段 MediaRenderer 发现；不转发站点会话。
class DlnaRenderer {
  const DlnaRenderer(this.name, this.control, this.service);
  final String name, service;
  final Uri control;
  static const _type = 'urn:schemas-upnp-org:service:AVTransport:';
  static const _target = 'urn:schemas-upnp-org:device:MediaRenderer:1';
  static const _deadline = Duration(seconds: 5);

  static bool local(InternetAddress address) {
    if (address.type != InternetAddressType.IPv4) return false;
    final ip = address.rawAddress;
    return ip[0] == 10 ||
        ip[0] == 172 && ip[1] >= 16 && ip[1] <= 31 ||
        ip[0] == 192 && ip[1] == 168;
  }

  static bool sameDevice(Uri uri, String peer) =>
      uri.scheme == 'http' &&
      uri.host == peer &&
      uri.userInfo.isEmpty &&
      !uri.hasFragment &&
      uri.port > 0 &&
      uri.port <= 65535;
  static DlnaRenderer? parse(Uri location, String description) {
    if (description.contains('<!DOCTYPE')) return null;
    final doc = XmlDocument.parse(description);
    String? text(XmlElement node, String field) => node.childElements
        .where((e) => e.name.local == field)
        .firstOrNull
        ?.innerText
        .trim();
    final device = doc.descendantElements
        .where(
          (e) =>
              e.name.local == 'device' &&
              (text(e, 'deviceType') ?? '').contains(':MediaRenderer:'),
        )
        .firstOrNull;
    if (device == null) return null;
    final base = location.resolve(text(doc.rootElement, 'URLBase') ?? '');
    for (final node in device.descendantElements.where(
      (e) => e.name.local == 'service',
    )) {
      final service = text(node, 'serviceType') ?? '';
      final path = text(node, 'controlURL');
      if (!service.startsWith(_type) ||
          !RegExp(r'^\d+$').hasMatch(service.substring(_type.length)) ||
          path == null ||
          path.isEmpty) {
        continue;
      }
      final uri = base.resolve(path);
      if (!sameDevice(uri, location.host)) continue;
      return DlnaRenderer(text(device, 'friendlyName') ?? '电视', uri, service);
    }
    return null;
  }

  static Future<List<DlnaRenderer>> discover() async {
    final addresses = (await NetworkInterface.list(
      type: InternetAddressType.IPv4,
    )).expand((e) => e.addresses).where(local);
    final found = <String, Future<DlnaRenderer?>>{};
    final sockets = <RawDatagramSocket>[];
    try {
      for (final address in addresses) {
        try {
          final socket = await RawDatagramSocket.bind(address, 0);
          sockets.add(socket);
          socket.writeEventsEnabled = false;
          socket.listen((event) {
            if (event != RawSocketEvent.read) return;
            final packet = socket.receive();
            if (packet == null ||
                packet.data.length > 8192 ||
                found.length >= 24 ||
                !local(packet.address)) {
              return;
            }
            final reply = latin1.decode(packet.data);
            final url = RegExp(
              r'^location:\s*([^\s]+)',
              multiLine: true,
              caseSensitive: false,
            ).firstMatch(reply)?.group(1);
            if (url == null || !reply.startsWith('HTTP/1.1 200')) return;
            final location = Uri.tryParse(url);
            if (location == null ||
                !sameDevice(location, packet.address.address)) {
              return;
            }
            found.putIfAbsent(url, () async {
              try {
                return parse(location, await _request(location));
              } on Object {
                return null;
              }
            });
          }, onError: (Object _) {});
          for (final target in [_target, '${_type}1']) {
            final message = ascii.encode(
              'M-SEARCH * HTTP/1.1\r\nHOST: 239.255.255.250:1900\r\nMAN: "ssdp:discover"\r\nMX: 2\r\nST: $target\r\n\r\n',
            );
            socket.send(message, InternetAddress('239.255.255.250'), 1900);
          }
        } on SocketException {
          continue;
        }
      }
      if (sockets.isEmpty) throw const SocketException('无可用的局域网');
      await Future<void>.delayed(const Duration(seconds: 3));
    } finally {
      for (final s in sockets) {
        s.close();
      }
    }
    final devices = await Future.wait(found.values);
    return {for (final d in devices.whereType<DlnaRenderer>()) d.control: d}
        .values
        .toList();
  }

  static Future<String> _request(Uri uri, {String? soap, String? body}) async {
    final client = HttpClient()
      ..connectionTimeout = _deadline
      ..findProxy = (_) => 'DIRECT';
    Future<String> send() async {
      final request = await client.openUrl(body == null ? 'GET' : 'POST', uri);
      request.followRedirects = false;
      if (body != null) {
        final payload = utf8.encode(body);
        request.headers.set('Content-Type', 'text/xml; charset="utf-8"');
        request.headers.set('SOAPACTION', '"$soap"');
        request.contentLength = payload.length;
        request.add(payload);
      }
      final response = await request.close();
      if (response.statusCode != 200) throw const HttpException('设备拒绝操作');
      final bytes = <int>[];
      await for (final part in response) {
        if (bytes.length + part.length > 262144) throw const FormatException();
        bytes.addAll(part);
      }
      return utf8.decode(bytes, allowMalformed: true);
    }

    try {
      return await send().timeout(_deadline);
    } finally {
      client.close(force: true);
    }
  }

  Future<void> _command(
    String action, [
    Map<String, String> args = const {},
  ]) async {
    final params = {'InstanceID': '0', ...args}.entries
        .map((e) => '<${e.key}>${XmlText(e.value).toXmlString()}</${e.key}>')
        .join();
    final result = await _request(
      control,
      soap: '$service#$action',
      body:
          '<?xml version="1.0" encoding="utf-8"?>'
          '<s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/" s:encodingStyle="http://schemas.xmlsoap.org/soap/encoding/"><s:Body>'
          '<u:$action xmlns:u="$service">$params</u:$action></s:Body></s:Envelope>',
    );
    if (!result.contains('${action}Response')) throw const FormatException();
  }

  Future<void> play() => _command('Play', {'Speed': '1'});
  Future<void> pause() => _command('Pause');
  Future<void> stop() => _command('Stop');
  Future<void> setMedia(Uri uri) => _command('SetAVTransportURI', {
    'CurrentURI': uri.toString(),
    'CurrentURIMetaData': '',
  });
  Future<void> seek(Duration offset) {
    String two(int n) => n.toString().padLeft(2, '0');
    return _command('Seek', {
      'Unit': 'REL_TIME',
      'Target':
          '${two(offset.inHours)}:${two(offset.inMinutes % 60)}:${two(offset.inSeconds % 60)}',
    });
  }
}

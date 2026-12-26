import '../../../core/network/api_transport.dart';
import '../../../core/network/site_url.dart';

class AccountDeviceSession {
  AccountDeviceSession.fromJson(Map<String, dynamic> json)
    : id = _text(json['id']),
      device = _text(json['device'], '未知设备'),
      client = _text(json['browser'], '未知客户端'),
      ip = _text(json['ip']),
      status = _text(json['status']),
      current = json['current'] == true,
      created = DateTime.tryParse(_text(json['created_at'])),
      lastSeen = DateTime.tryParse(_text(json['last_seen_at']));

  final String id, device, client, ip, status;
  final bool current;
  final DateTime? created, lastSeen;

  bool get canRevoke =>
      !current &&
      status == 'active' &&
      RegExp(r'^[a-zA-Z0-9_-]+$').hasMatch(id);

  static String _text(Object? raw, [String fallback = '']) =>
      raw is String && raw.trim().isNotEmpty ? raw.trim() : fallback;
}

class DeviceSessionsResult {
  const DeviceSessionsResult(this.entries, this.hasMore);
  final List<AccountDeviceSession> entries;
  final bool hasMore;
}

class DeviceSessionsFailure implements Exception {
  const DeviceSessionsFailure(this.status);
  final int? status;
}

class DeviceSessionsApi {
  DeviceSessionsApi(this.transport, this.base);
  final ApiTransport transport;
  final Uri base;
  static const path = '/api/account/sessions';

  Future<Map<String, dynamic>> _send(
    String method,
    String path,
    String cookie,
    CancelToken cancel,
  ) async {
    final response = await transport.send(
      ApiRequest(
        method: method,
        url: SiteUrl.endpoint(base, path),
        headers: {'Cookie': cookie, 'Accept': 'application/json'},
      ),
      cancelToken: cancel,
    );
    if (response.statusCode != 200) {
      throw DeviceSessionsFailure(response.statusCode);
    }
    final data = response.jsonBody;
    if (data == null) throw const DeviceSessionsFailure(null);
    return data;
  }

  Future<DeviceSessionsResult> list(
    String cookie,
    CancelToken cancel, {
    int page = 1,
  }) async {
    final data = await _send(
      'GET',
      '$path?page=$page&page_size=20',
      cookie,
      cancel,
    );
    final rows = data['sessions'];
    if (rows is! List ||
        rows.any((row) => row is! Map<String, dynamic>) ||
        data['has_more'] is! bool) {
      throw const DeviceSessionsFailure(null);
    }
    return DeviceSessionsResult(
      rows
          .cast<Map<String, dynamic>>()
          .map(AccountDeviceSession.fromJson)
          .toList(),
      data['has_more'] as bool,
    );
  }

  Future<void> revoke(
    String cookie,
    CancelToken cancel,
    AccountDeviceSession entry,
  ) async {
    if (!entry.canRevoke) throw ArgumentError('该设备不能从此入口撤销');
    final data = await _send(
      'DELETE',
      '$path/${Uri.encodeComponent(entry.id)}',
      cookie,
      cancel,
    );
    if (data['ok'] != true ||
        data['revoked'] != 1 ||
        data['current'] != false) {
      throw const DeviceSessionsFailure(null);
    }
  }

  Future<void> revokeOthers(String cookie, CancelToken cancel) async {
    final data = await _send('POST', '$path/revoke-others', cookie, cancel);
    if (data['ok'] != true ||
        data['revoked'] is! int ||
        (data['revoked'] as int) < 0) {
      throw const DeviceSessionsFailure(null);
    }
  }
}

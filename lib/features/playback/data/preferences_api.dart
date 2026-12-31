import '../../../core/network/api_failure.dart';
import '../../../core/network/api_transport.dart';
import '../../../core/network/site_url.dart';
import '../../live/data/live_playback_policy.dart';

/// `/api/user/preferences` 契约（阶段 10 主责路径）：
/// - `GET` → `{"blockAdEnabled": bool}`（无记录默认 true）；
/// - `POST` body `{"blockAdEnabled": bool}` → 回读同形；
/// - body 缺 blockAdEnabled / 非布尔 → 400「无效的去广告设置」；
/// - 未登录 → 401。
/// 仅同步去广告偏好；倍速、音量、宽屏等其余偏好只存本地。
class PreferencesApi {
  PreferencesApi(this._transport, this._base);

  final ApiTransport _transport;
  final Uri _base;

  Future<ApiResponse> _send(
    String method,
    Uri url,
    String? cookie, {
    String? body,
  }) => _transport.send(
    ApiRequest(
      method: method,
      url: url,
      headers: <String, String>{
        'Accept': 'application/json',
        if (body != null) 'Content-Type': 'application/json',
        if (cookie != null && cookie.isNotEmpty) 'Cookie': cookie,
      },
      body: body,
    ),
  );

  bool _ok(ApiResponse response) =>
      response.statusCode >= 200 && response.statusCode < 300;

  /// 读取去广告开关。返回 null 表示不可用（未登录或失败），调用方保留本地值。
  Future<bool?> fetchBlockAd(String? cookie) async {
    final response = await _send(
      'GET',
      SiteUrl.endpoint(_base, '/api/user/preferences'),
      cookie,
    );
    if (!_ok(response)) {
      throw ApiException(
        kind: ApiFailureKind.http,
        status: response.statusCode,
        message: '读取播放偏好失败：HTTP ${response.statusCode}',
      );
    }
    final json = response.jsonBody;
    final value = json?['blockAdEnabled'];
    return value is bool ? value : null;
  }

  /// 写去广告开关；成功返回服务器回读值。
  Future<bool> saveBlockAd(bool enabled, String? cookie) async {
    final response = await _send(
      'POST',
      SiteUrl.endpoint(_base, '/api/user/preferences'),
      cookie,
      body: '{"blockAdEnabled":$enabled}',
    );
    if (response.statusCode == 400) {
      throw const ApiException(
        kind: ApiFailureKind.http,
        status: 400,
        message: '无效的去广告设置',
      );
    }
    if (!_ok(response)) {
      throw ApiException(
        kind: ApiFailureKind.http,
        status: response.statusCode,
        message: '保存播放偏好失败：HTTP ${response.statusCode}',
      );
    }
    final json = response.jsonBody;
    final value = json?['blockAdEnabled'];
    return value is bool ? value : enabled;
  }

  /// 回读账号级直播播放偏好；null 表示尚未设置。
  Future<LivePlaybackMode?> fetchLivePlaybackMode(String? cookie) async {
    final response = await _send(
      'GET',
      SiteUrl.endpoint(_base, '/api/live/preferences'),
      cookie,
    );
    if (!_ok(response)) {
      throw ApiException(
        kind: ApiFailureKind.http,
        status: response.statusCode,
        message: '读取直播播放偏好失败：HTTP ${response.statusCode}',
      );
    }
    final data = response.jsonBody?['data'];
    return data is Map ? LivePlaybackMode.parse(data['global']) : null;
  }

  /// 保存账号级直播播放偏好（source 为空字符串）。
  Future<void> saveLivePlaybackMode(
    LivePlaybackMode mode,
    String? cookie,
  ) async {
    final response = await _send(
      'POST',
      SiteUrl.endpoint(_base, '/api/live/preferences'),
      cookie,
      body: '{"source":"","mode":"${mode.name}"}',
    );
    if (!_ok(response)) {
      throw ApiException(
        kind: ApiFailureKind.http,
        status: response.statusCode,
        message: '保存直播播放偏好失败：HTTP ${response.statusCode}',
      );
    }
  }
}

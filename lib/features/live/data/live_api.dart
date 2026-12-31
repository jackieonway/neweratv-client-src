import '../../../core/network/api_failure.dart';
import '../../../core/network/api_transport.dart';
import '../../../core/network/site_url.dart';
import 'live_models.dart';
import 'live_playback_policy.dart';

/// 站点直播接口契约（NewEraTV `d78b2b7` routes/live.rs）：
/// - `GET /api/live/sources` → `{success, data: [LiveSource]}`（disabled 已过滤）；
/// - `GET /api/live/channels?source=` → `{success, data: [LiveChannel]}`；
///   缺 source → 400「缺少直播源参数」；未知源 → 404「频道信息未找到」；
/// - `GET /api/live/epg?source=&tvgId=` → `{success, data: {tvgId, source, epgUrl, programs}}`；
///   源未命中缓存 → success + 空 programs（节目单缺失仍可播放）；
/// - `GET /api/live/precheck?url=&moontv-source=` → `{success, type: m3u8|mp4|flv}`；
///   缺 url → 400；来源不存在 → 404；上游失败 → 500 `{error, message}`。
/// 代理路径（登记，客户端按媒体路径拼接）：
/// - `/api/proxy/m3u8?url=&moontv-source=&allowCORS=&native=`；
/// - `/api/proxy/segment|key|logo?url=&moontv-source=`；缺 url → 400，未知源 → 404。
class LiveApi {
  LiveApi(this._transport, this._base);

  final ApiTransport _transport;
  final Uri _base;

  Future<ApiResponse> _get(String path, String? cookie) => _transport.send(
    ApiRequest(
      method: 'GET',
      url: SiteUrl.endpoint(_base, path),
      headers: <String, String>{
        'Accept': 'application/json',
        if (cookie != null && cookie.isNotEmpty) 'Cookie': cookie,
      },
    ),
  );

  void _assertOk(ApiResponse response) {
    if (response.statusCode >= 200 && response.statusCode < 300) return;
    throw ApiException(
      kind: ApiFailureKind.http,
      status: response.statusCode,
      message: '直播请求失败：HTTP ${response.statusCode}',
    );
  }

  Object? _data(ApiResponse response) {
    final json = response.jsonBody;
    if (json == null) {
      throw const ApiException(
        kind: ApiFailureKind.parse,
        message: '直播返回不是合法 JSON',
      );
    }
    if (json['success'] != true) {
      throw const ApiException(kind: ApiFailureKind.parse, message: '直播返回失败');
    }
    return json['data'];
  }

  List<dynamic> _list(ApiResponse response, String key) {
    final data = _data(response);
    final items = data is Map ? data['data'] ?? data[key] : data;
    if (items is List) return items;
    throw const ApiException(kind: ApiFailureKind.parse, message: '直播列表格式错误');
  }

  Future<List<LiveSourceEntry>> fetchSources(String? cookie) async {
    final response = await _get('/api/live/sources', cookie);
    _assertOk(response);
    return _list(response, 'sources')
        .whereType<Map>()
        .map(
          (item) => LiveSourceEntry.fromJson(Map<String, dynamic>.from(item)),
        )
        .toList();
  }

  Future<List<LiveChannelEntry>> fetchChannels(
    String source,
    String? cookie,
  ) async =>
      (await fetchChannelsWithPolicy(source, cookie)).channels;

  /// 频道列表与 P03 策略契约：`policy`、`requiresUpgrade` 与 `lineId`。
  Future<LiveChannelsResult> fetchChannelsWithPolicy(
    String source,
    String? cookie,
  ) async {
    final response = await _get(
      '/api/live/channels?source=${Uri.encodeQueryComponent(source)}',
      cookie,
    );
    _assertOk(response);
    final body = response.jsonBody;
    if (body == null || body['success'] != true) {
      throw const ApiException(kind: ApiFailureKind.parse, message: '直播返回失败');
    }
    final items = body['data'];
    if (items is! List) {
      throw const ApiException(kind: ApiFailureKind.parse, message: '直播列表格式错误');
    }
    final channels = items
        .whereType<Map>()
        .map(
          (item) => LiveChannelEntry(
            id: item['id'] is String ? item['id'] as String : '',
            tvgId: item['tvgId'] is String ? item['tvgId'] as String : '',
            name: item['name'] is String ? item['name'] as String : '',
            logo: item['logo'] is String ? item['logo'] as String : '',
            group: item['group'] is String ? item['group'] as String : '',
            url: item['url'] is String ? item['url'] as String : '',
            lineId: item['lineId'] is String ? item['lineId'] as String : null,
          ),
        )
        .where((channel) => channel.name.isNotEmpty && channel.url.isNotEmpty)
        .toList();
    final policyJson = body['policy'];
    return LiveChannelsResult(
      channels: channels,
      policy: policyJson is Map<String, dynamic>
          ? LivePlaybackPolicy.fromJson(policyJson)
          : null,
      requiresUpgrade: body['requiresUpgrade'] == true,
    );
  }

  /// 账号播放偏好：全局 source 为空字符串，分源使用来源 key。
  Future<({LivePlaybackMode? global, Map<String, LivePlaybackMode> sources})>
      fetchLivePreferences(String? cookie) async {
    final response = await _get('/api/live/preferences', cookie);
    _assertOk(response);
    final body = response.jsonBody;
    final data = body?['data'];
    final sources = <String, LivePlaybackMode>{};
    if (data is Map && data['sources'] is Map) {
      for (final entry in (data['sources'] as Map).entries) {
        final key = entry.key;
        final mode = LivePlaybackMode.parse(entry.value);
        if (key is String && mode != null) sources[key] = mode;
      }
    }
    return (
      global: data is Map ? LivePlaybackMode.parse(data['global']) : null,
      sources: sources,
    );
  }

  Future<void> saveLivePreference(
    String source,
    LivePlaybackMode? mode,
    String? cookie,
  ) async {
    final response = await _transport.send(
      ApiRequest(
        method: 'POST',
        url: SiteUrl.endpoint(_base, '/api/live/preferences'),
        headers: <String, String>{
          'Accept': 'application/json',
          'Content-Type': 'application/json',
          if (cookie != null && cookie.isNotEmpty) 'Cookie': cookie,
        },
        body: '{"source":"${_escape(source)}","mode":${mode == null ? 'null' : '"${mode.name}"'}}',
      ),
    );
    _assertOk(response);
  }

  String _escape(String value) => value
      .replaceAll('\\', '\\\\')
      .replaceAll('"', '\\"')
      .replaceAll('\n', '\\n');

  Future<List<EpgProgramEntry>> fetchEpg(
    String source,
    String tvgId,
    String? cookie,
  ) async {
    final response = await _get(
      '/api/live/epg?source=${Uri.encodeQueryComponent(source)}'
      '&tvgId=${Uri.encodeQueryComponent(tvgId)}',
      cookie,
    );
    _assertOk(response);
    final data = _data(response);
    final programs = data is Map ? data['programs'] : null;
    if (programs is! List) return const <EpgProgramEntry>[];
    return programs
        .whereType<Map>()
        .map(
          (item) => EpgProgramEntry.fromJson(Map<String, dynamic>.from(item)),
        )
        .toList();
  }

  /// 预检：成功返回媒体类型；失败抛 ApiException（404 source / 500 上游 / 400）。
  Future<LiveStreamKind> precheck(
    String url,
    String? source,
    String? cookie, {
    String? line,
  }) async {
    final query = StringBuffer(
      '/api/live/precheck?url=${Uri.encodeQueryComponent(url)}',
    );
    if (line != null && line.isNotEmpty) {
      query.write('&line=${Uri.encodeQueryComponent(line)}');
    }
    if (source != null && source.isNotEmpty) {
      query.write('&moontv-source=${Uri.encodeQueryComponent(source)}');
    }
    final response = await _get(query.toString(), cookie);
    if (response.statusCode == 404) {
      throw const ApiException(
        kind: ApiFailureKind.http,
        status: 404,
        message: '直播来源不存在',
      );
    }
    if (response.statusCode == 400) {
      throw const ApiException(
        kind: ApiFailureKind.http,
        status: 400,
        message: '预检地址无效',
      );
    }
    if (response.statusCode >= 300) {
      // 上游错误正文可能包含完整地址或临时令牌，界面只显示状态码。
      throw ApiException(
        kind: ApiFailureKind.http,
        status: response.statusCode,
        message: response.statusCode >= 500
            ? '预检失败：上游不可达（HTTP ${response.statusCode}）'
            : '预检失败：HTTP ${response.statusCode}',
      );
    }
    final json = response.jsonBody;
    if (json == null || json['success'] != true) {
      throw const ApiException(
        kind: ApiFailureKind.parse,
        message: '预检返回不是合法契约',
      );
    }
    return switch (json['type']) {
      'mp4' => LiveStreamKind.mp4,
      'flv' => LiveStreamKind.flv,
      'm3u8' => LiveStreamKind.m3u8,
      _ => LiveStreamKind.unknown,
    };
  }

  /// 媒体路径拼接：m3u8 经站点代理，私密源使用服务端不透明标识，其余直连。
  /// 遵守「站点 Cookie 不随跨域媒体请求转发」：代理请求不带 Cookie 头。
  Uri mediaUrl(Uri base, String url, LiveStreamKind kind, String? source) {
    if (kind == LiveStreamKind.m3u8 && source != null && source.isNotEmpty) {
      if (url.startsWith('lt1_')) {
        return SiteUrl.endpoint(
          base,
          '/api/proxy/m3u8?line=${Uri.encodeQueryComponent(url)}'
          '&moontv-source=${Uri.encodeQueryComponent(source)}&native=1',
        );
      }
      return SiteUrl.endpoint(
        base,
        '/api/proxy/m3u8?url=${Uri.encodeQueryComponent(url)}'
        '&moontv-source=${Uri.encodeQueryComponent(source)}&native=1',
      );
    }
    return Uri.parse(url);
  }
}

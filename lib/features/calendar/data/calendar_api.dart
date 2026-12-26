import 'dart:convert';

import '../../../core/network/api_transport.dart';
import '../../../core/network/site_url.dart';
import '../domain/beijing_clock.dart';
import 'calendar_models.dart';

/// 两条日历路径的 HTTP 契约。重定向到 /warning 或 307 视为鉴权失败。
class CalendarApi {
  CalendarApi(this._transport, this._base, this.clock);

  final ApiTransport _transport;
  final Uri _base;
  final BeijingClock clock;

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

  /// 首页旧客户端：`/api/bangumi/calendar`，重取时限来自响应头。
  Future<BangumiLoad> loadBangumi({String? cookie}) async {
    final response = await _get('/api/bangumi/calendar', cookie);
    _assertOk(response);
    final header = _header(response, 'x-calendar-revalidate-at');
    // 顶层是数组，不能走 jsonBody（仅支持对象）。
    final dynamic decoded;
    try {
      decoded = jsonDecode(response.body);
    } on FormatException {
      throw const CalendarFormatException('响应不是 JSON');
    }
    return BangumiLoad.parse(decoded, header, clock.now(), clock);
  }

  /// 动漫页聚合：`/api/anime/calendar`，按 as_of / revalidate_at 重取。
  Future<AnimeLoad> loadAnime({String? cookie}) async {
    final response = await _get('/api/anime/calendar', cookie);
    _assertOk(response);
    final body = response.jsonBody;
    if (body is! Map<String, dynamic>) {
      throw const CalendarFormatException('顶层不是对象');
    }
    return AnimeLoad.of(AnimeCalendar.parse(body, clock));
  }

  static String? _header(ApiResponse response, String name) {
    for (final entry in response.headers.entries) {
      if (entry.key.toLowerCase() == name) return entry.value;
    }
    return null;
  }

  void _assertOk(ApiResponse response) {
    if (response.statusCode >= 200 && response.statusCode < 300) return;
    throw CalendarHttpException(response.statusCode);
  }
}

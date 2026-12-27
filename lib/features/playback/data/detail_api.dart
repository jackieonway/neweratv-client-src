import 'package:html/parser.dart' show parseFragment;

import '../../../core/network/api_failure.dart';
import '../../../core/network/api_transport.dart';
import '../../../core/network/site_url.dart';
import 'playback_models.dart';
import '../../discovery/data/discovery_models.dart' show validScore;

/// 通过站点详情接口加载可播放媒体。
abstract class DetailLoader {
  Future<PlaybackMedia> load(PlaybackTarget target);
}

/// 站点模式：`GET /api/detail?id=&source=`，携带站点会话。
///
/// 契约（NewEraTV `d78b2b7` user::detail）：
/// - 缺参 → 400；非法 ID → 400；来源不存在或无权限 → 400；
/// - 未登录 → 401（require_user）；
/// - 下游失败 → 500，`{error, details}`；
/// - 成功 → SearchResult 形状 JSON（episodes / episodes_titles）。
class SiteDetailLoader implements DetailLoader {
  SiteDetailLoader(this._api, this._cookieResolver, {this.onUnauthorized});

  final DetailApi? _api;
  final String? Function() _cookieResolver;
  final void Function()? onUnauthorized;

  @override
  Future<PlaybackMedia> load(PlaybackTarget target) async {
    final api = _api;
    if (api == null) {
      // 无站点或未登录：明确走认证失败分支，不伪造详情。
      throw const ApiException(
        kind: ApiFailureKind.http,
        status: 401,
        message: '登录状态已失效，请重新登录',
      );
    }
    try {
      return await api.fetch(
        target.source,
        target.id,
        _cookieResolver(),
        fallback: target,
      );
    } on ApiException catch (error) {
      if (error.isUnauthorized) onUnauthorized?.call();
      rethrow;
    }
  }
}

class EmptyPlaybackDetail extends ApiException {
  const EmptyPlaybackDetail()
    : super(kind: ApiFailureKind.parse, message: '该来源没有可播放的视频分集');
}

/// `/api/detail` 的 HTTP 契约实现。
class DetailApi {
  DetailApi(this._transport, this._base);

  final ApiTransport _transport;
  final Uri _base;

  Future<PlaybackMedia> fetch(
    String source,
    String id,
    String? cookie, {
    PlaybackTarget? fallback,
  }) async {
    final response = await _transport.send(
      ApiRequest(
        method: 'GET',
        url: SiteUrl.endpoint(
          _base,
          '/api/detail?id=${Uri.encodeQueryComponent(id)}'
          '&source=${Uri.encodeQueryComponent(source)}',
        ),
        headers: <String, String>{
          'Accept': 'application/json',
          if (cookie != null && cookie.isNotEmpty) 'Cookie': cookie,
        },
      ),
    );

    if (response.statusCode == 401) {
      throw const ApiException(
        kind: ApiFailureKind.http,
        status: 401,
        message: '登录状态已失效，请重新登录',
      );
    }
    // 受保护 API 在站点缺少访问密码时返回 307 → /warning。
    final location = response.location;
    if (response.statusCode == 307 && (location ?? '').contains('/warning')) {
      throw const ApiException(
        kind: ApiFailureKind.http,
        status: 307,
        message: '站点缺少访问密码配置（NEWERATV_PASSWORD），无法播放',
      );
    }
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw ApiException(
        kind: ApiFailureKind.http,
        status: response.statusCode,
        message: '详情请求失败：HTTP ${response.statusCode}',
      );
    }

    final json = response.jsonBody;
    if (json == null) {
      throw const ApiException(
        kind: ApiFailureKind.parse,
        message: '详情返回不是合法 JSON',
      );
    }

    final episodes = (json['episodes'] as List? ?? const [])
        .whereType<String>()
        .toList();
    if (episodes.isEmpty) {
      throw const EmptyPlaybackDetail();
    }
    final titles = (json['episodes_titles'] as List? ?? const [])
        .map((value) => value is String ? value : '')
        .toList();

    String field(String key, [String? backup]) {
      final value = json[key];
      return value is String && value.trim().isNotEmpty
          ? value.trim()
          : backup?.trim() ?? '';
    }

    final genres = field('class', fallback?.genres);
    final category = field('type_name', fallback?.category);
    final description = _synopsis(field('desc'));
    return PlaybackMedia(
      source: json['source'] is String ? json['source'] as String : source,
      id: json['id']?.toString() ?? id,
      title: field('title', fallback?.title),
      poster: field('poster', fallback?.poster),
      sourceName: field('source_name', fallback?.sourceName),
      year: field('year', fallback?.year),
      episodes: episodes,
      episodeTitles: titles,
      category: category.isEmpty ? genres : category,
      genres: genres,
      score: validScore(json['rate'] ?? json['score'] ?? json['douban_score']),
      doubanId: int.tryParse(json['douban_id']?.toString() ?? ''),
      desc: description.isNotEmpty
          ? description
          : _synopsis(fallback?.description ?? ''),
    );
  }
}

/// 站点返回的简介可能带有 HTML 标签、实体或多余空行。
String _synopsis(String raw) {
  if (raw.isEmpty) return '';
  var text = raw;
  if (text.contains('<') || text.contains('&')) {
    final fragment = parseFragment(
      text.replaceAll(
        RegExp(r'<(?:br\s*/?|/p|/div)>', caseSensitive: false),
        '\n',
      ),
    );
    for (final element in fragment.querySelectorAll('script, style')) {
      element.remove();
    }
    text = fragment.text ?? '';
  }
  return text
      .replaceAll('\u00a0', ' ')
      .replaceAll(RegExp(r'\n\s*\n+'), '\n\n')
      .trim();
}

import 'dart:convert';

import '../../../core/network/api_transport.dart';
import '../../local/data/local_models.dart';
import 'detail_api.dart' show DetailLoader;
import 'playback_models.dart';

/// 本地模式详情加载器：直接查订阅源的公开 `ac=videolist` 接口，
/// 不访问任何站点私有 `/api/*` 路径，不携带 Cookie。
class LocalDetailLoader implements DetailLoader {
  LocalDetailLoader(this._client, this._sourcesResolver);

  final LocalDetailClient _client;
  final List<LocalSearchSource> Function() _sourcesResolver;

  @override
  Future<PlaybackMedia> load(PlaybackTarget target) async {
    LocalSearchSource? site;
    for (final candidate in _sourcesResolver()) {
      if (candidate.key == target.source) {
        site = candidate;
        break;
      }
    }
    if (site == null) {
      throw LocalDetailException('来源 ${target.source} 已不在当前订阅中');
    }
    return _client.fetch(site, target.id);
  }
}

class LocalDetailClient {
  LocalDetailClient(this._transport);

  final ApiTransport _transport;

  Future<PlaybackMedia> fetch(LocalSearchSource site, String id) async {
    final url = Uri.parse(
      '${site.api}?ac=videolist&ids=${Uri.encodeQueryComponent(id)}',
    );
    final response = await _transport.send(
      ApiRequest(
        method: 'GET',
        url: url,
        headers: const <String, String>{'Accept': 'application/json'},
      ),
    );
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw LocalDetailException('HTTP ${response.statusCode}');
    }
    final dynamic decoded;
    try {
      decoded = jsonDecode(response.body);
    } on FormatException {
      throw const LocalDetailException('返回不是 JSON');
    }
    final list = decoded is Map ? decoded['list'] : null;
    if (list is! List || list.isEmpty) {
      throw const LocalDetailException('该来源没有返回详情');
    }
    final item = list.first;
    if (item is! Map) {
      throw const LocalDetailException('详情条目形状无效');
    }
    final playUrl = item['vod_play_url'] is String
        ? item['vod_play_url'] as String
        : '';
    var extracted = extractEpisodes(playUrl);
    if (extracted.episodes.isEmpty) {
      final content = item['vod_content'] is String
          ? item['vod_content'] as String
          : '';
      extracted = episodesFromDescription(content);
    }
    if (extracted.episodes.isEmpty) {
      throw const LocalDetailException('该来源没有可播放的视频分集');
    }
    return PlaybackMedia(
      source: site.key,
      id: id,
      title: item['vod_name'] is String ? item['vod_name'] as String : '',
      poster: item['vod_pic'] is String ? item['vod_pic'] as String : '',
      sourceName: site.name,
      year: item['vod_year'] is String ? item['vod_year'] as String : '',
      episodes: extracted.episodes,
      episodeTitles: extracted.titles,
      desc: item['vod_content'] is String ? item['vod_content'] as String : '',
    );
  }
}

/// 与后端 `extract_episodes`（downstream.rs:236）同契约：
/// `$$$` 分组，组内 `标题$URL` 以 `#` 分隔，只收 `.m3u8`，取最大组。
EpisodeSet extractEpisodes(String vodPlayUrl) {
  final episodes = <String>[];
  final titles = <String>[];
  if (vodPlayUrl.isEmpty) return EpisodeSet(episodes, titles);
  for (final group in vodPlayUrl.split('\$\$\$')) {
    final groupEpisodes = <String>[];
    final groupTitles = <String>[];
    for (final titleUrl in group.split('#')) {
      final parts = titleUrl.split('\$');
      if (parts.length == 2 && parts[1].endsWith('.m3u8')) {
        groupTitles.add(parts[0]);
        groupEpisodes.add(parts[1]);
      }
    }
    if (groupEpisodes.length > episodes.length) {
      episodes
        ..clear()
        ..addAll(groupEpisodes);
      titles
        ..clear()
        ..addAll(groupTitles);
    }
  }
  return EpisodeSet(episodes, titles);
}

/// 简介里兜底抽取 m3u8 链接（兼容 `$` 前缀写法）。
EpisodeSet episodesFromDescription(String content) {
  if (content.isEmpty) return EpisodeSet(const [], const []);
  final pattern = RegExp('(https?://[^\\s"\'<>]+\\.m3u8)');
  final links = pattern
      .allMatches(content)
      .map((match) => match.group(1)!)
      .toList();
  return EpisodeSet(links, <String>[]);
}

class EpisodeSet {
  const EpisodeSet(this.episodes, this.titles);

  final List<String> episodes;
  final List<String> titles;
}

class LocalDetailException implements Exception {
  const LocalDetailException(this.message);

  final String message;

  @override
  String toString() => '本地详情获取失败：$message';
}

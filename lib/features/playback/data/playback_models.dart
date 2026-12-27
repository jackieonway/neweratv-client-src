import '../../search/data/search_models.dart';

/// 点播目标身份。点播身份永远 `source+id`，标题仅用于找回候选。
class PlaybackTarget {
  const PlaybackTarget({
    required this.source,
    required this.id,
    required this.title,
    required this.searchTitle,
    this.poster = '',
    this.sourceName = '',
    this.year = '',
    this.description = '',
    this.category = '',
    this.genres = '',
    this.episode,
    this.alternatives,
    this.episodeCount,
  });

  factory PlaybackTarget.fromResult(
    SearchResult item, {
    String? searchTitle,
    String? poster,
    String? category,
    String? genres,
    List<PlaybackTarget>? alternatives,
  }) => PlaybackTarget(
    source: item.source,
    id: item.id,
    title: item.title,
    searchTitle: searchTitle ?? item.title,
    poster: (poster?.isNotEmpty ?? false) ? poster! : item.poster,
    sourceName: item.sourceName,
    year: item.year,
    description: item.desc ?? '',
    category: (item.typeName?.trim().isNotEmpty ?? false)
        ? item.typeName!.trim()
        : category ?? '',
    genres: (item.className?.trim().isNotEmpty ?? false)
        ? item.className!.trim()
        : genres ?? '',
    episodeCount: item.episodes.length,
    alternatives: alternatives,
  );

  final String description, category, genres;
  final String source;
  final String id;
  final String title;
  final String searchTitle;
  final String poster;
  final String sourceName;
  final String year;

  /// 用户显式选择的集（1 起）；null 表示按观看记录或第 1 集开始。
  final int? episodeCount;
  final int? episode;
  final List<PlaybackTarget>? alternatives;
}

/// 详情加载后的可播放媒体。episodes 与 episodeTitles 一一对应。
class PlaybackMedia {
  const PlaybackMedia({
    required this.source,
    required this.id,
    required this.title,
    required this.poster,
    required this.sourceName,
    required this.year,
    required this.episodes,
    required this.episodeTitles,
    this.desc = '',
    this.genres = '',
    this.doubanId,
    this.category = '',
    this.score = '',
  });

  final String source;
  final String id;
  final String title;
  final String poster;
  final String sourceName;
  final String year;
  final List<String> episodes;
  final List<String> episodeTitles;
  final String desc;
  final int? doubanId;
  final String category, genres, score;

  int get episodeCount => episodes.length;

  bool hasEpisode(int index) => index >= 0 && index < episodes.length;

  String episodeTitle(int index) =>
      index >= 0 &&
          index < episodeTitles.length &&
          episodeTitles[index].isNotEmpty
      ? episodeTitles[index]
      : '第 ${index + 1} 集';

  String get key => '$source+$id';
}

/// 播放状态机阶段。
enum PlaybackPhase {
  idle,
  loadingDetail,
  ready,
  loadingMedia,
  playing,
  paused,
  failed,
}

/// 可区分失败类别：认证失败与解码失败必须分开提示。
enum PlaybackErrorKind {
  /// 登录态失效（401）。
  auth,

  /// 站点缺少访问密码，网关 307 → /warning。
  siteWarning,

  /// 媒体解码失败（容器/编码不受支持）。
  decode,

  /// 媒体网络加载失败。
  network,

  /// 所选或记录指向的集在本源不存在。
  missingEpisode,

  /// 来源没有任何可播放分集。
  emptySource,

  /// 响应不是合法契约。
  parse,

  /// 请求被新目标替换。
  cancelled,
}

class PlaybackError {
  const PlaybackError({required this.kind, required this.message});

  final PlaybackErrorKind kind;
  final String message;

  @override
  String toString() => 'PlaybackError(${kind.name}, $message)';
}

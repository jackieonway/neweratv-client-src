/// 榜单条目。豆瓣 ID 不是片源 ID，不能直接用于详情或播放。
class DiscoveryItem {
  const DiscoveryItem({
    required this.id,
    required this.title,
    required this.poster,
    required this.rate,
    required this.year,
    this.category = '',
    this.genres = '',
    this.sourceId = '',
    this.sourceName = '',
  });

  final String id;
  final String title;
  final String poster;
  final String rate;
  final String year;
  final String category;
  final String genres;
  String get caption => [
    if (year.isNotEmpty) year,
    if (category.isNotEmpty) category,
    if (validScore(rate).isNotEmpty) '$rate 分',
  ].join('　');
  final String sourceId;
  final String sourceName;
}

/// 路由意图。推荐元数据只能产生“找片意图”，确定记录才产生“续看意图”。
enum MediaIntentKind { search, resume }

class MediaIntent {
  const MediaIntent({
    required this.kind,
    required this.title,
    required this.query,
    this.sourceId = '',
    this.id = '',
  });

  final MediaIntentKind kind;
  final String title;
  final String query;
  final String sourceId;
  final String id;

  static MediaIntent fromRecommendation(DiscoveryItem item) => MediaIntent(
    kind: MediaIntentKind.search,
    title: item.title,
    query: item.title,
  );

  static MediaIntent fromResume({
    required String title,
    required String sourceId,
    required String id,
    required String searchTitle,
  }) => MediaIntent(
    kind: MediaIntentKind.resume,
    title: title,
    query: searchTitle.isEmpty ? title : searchTitle,
    sourceId: sourceId,
    id: id,
  );

  @override
  String toString() =>
      'MediaIntent(${kind.name}, title: $title, source: $sourceId, id: $id)';
}

/// 分类项。基础四项固定，自定义项来自站点 PublicConfig。
class MediaCategory {
  const MediaCategory({
    required this.key,
    required this.label,
    required this.type,
    this.query = '',
    this.custom = false,
  });

  final String key;
  final String label;
  final String type;
  final String query;
  final bool custom;
}

const List<MediaCategory> kBuiltinCategories = <MediaCategory>[
  MediaCategory(key: 'movie', label: '电影', type: 'movie', query: '电影'),
  MediaCategory(key: 'tv', label: '剧集', type: 'tv', query: '电视剧'),
  MediaCategory(key: 'anime', label: '动漫', type: 'tv', query: '动漫'),
  MediaCategory(key: 'variety', label: '综艺', type: 'tv', query: '综艺'),
];

String validScore(Object? raw) {
  final value = raw?.toString().trim() ?? '';
  final number = double.tryParse(value);
  return number != null && number > 0 && number <= 10 ? value : '';
}

enum HomeShelf {
  movie('热门电影', 'movie', '热门', '全部', '电影'),
  tv('热门剧集', 'tv', 'tv', 'tv', '剧集'),
  variety('热门综艺', 'tv', 'show', 'show', '综艺');

  const HomeShelf(this.title, this.kind, this.category, this.type, this.label);
  final String title, kind, category, type, label;
}

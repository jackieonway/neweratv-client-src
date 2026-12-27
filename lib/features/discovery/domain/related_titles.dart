import '../data/discovery_models.dart';

/// 站点通常只返回榜单的标题和年份，按类型请求的结果也保留请求时的分类。
typedef RelatedQuery = ({String kind, String? category, String? format});

const _genres = [
  '剧情',
  '喜剧',
  '动作',
  '爱情',
  '科幻',
  '悬疑',
  '惊悚',
  '恐怖',
  '犯罪',
  '战争',
  '历史',
  '奇幻',
  '冒险',
  '家庭',
  '音乐',
  '运动',
  '传记',
  '纪录片',
  '古装',
  '武侠',
  '灾难',
  '儿童',
];

final _genrePattern = RegExp([..._genres, '纪录', '动画', '动漫', '番剧'].join('|'));

Set<String> _tags(String value) => {
  for (final match in _genrePattern.allMatches(value))
    switch (match[0]!) {
      '纪录' => '纪录片',
      '动漫' || '番剧' => '动画',
      final tag => tag,
    },
};

String? _kind(String value) {
  if (value.contains('综艺')) return '综艺';
  if (value.contains('电影') || value == 'movie') return '电影';
  if (value.contains('动漫') || value.contains('番剧') || value.contains('动画')) {
    return '动漫';
  }
  if (value.endsWith('片')) return '电影';
  // 片源可能只提供题材列表，去掉题材中的“剧”再识别剧集。
  if (value == 'tv' ||
      value.replaceAll(RegExp('剧情|喜剧|戏剧|悲剧'), '').contains('剧')) {
    return '剧集';
  }
  return null;
}

RelatedQuery? relatedQuery(String category, String genres) {
  final type = _kind(category);
  final tags = _tags('$category $genres');
  if (type == '动漫' || (type == null && tags.contains('动画'))) {
    return (kind: 'tv', category: '动画', format: '电视剧');
  }
  if (type == '综艺') return (kind: 'tv', category: null, format: '综艺');
  if (type == '剧集') {
    return (kind: 'tv', category: tags.firstOrNull, format: '电视剧');
  }
  if (tags.isNotEmpty) {
    return (kind: 'movie', category: tags.first, format: null);
  }
  // 纯电影分类可直接复用已有精选，类型未知时保持原顺序。
  return null;
}

String normalizedTitle(String title) => title
    .toLowerCase()
    .replaceAll(RegExp(r'\s+'), '')
    .replaceFirst(RegExp(r'[（(](粤语|国语|普通话)(版)?[）)]$'), '');

/// 优先取四个同类，精选不足时再用同类补位。相同相关度下优先年份接近，其次保留原榜单顺序。
List<DiscoveryItem> relatedTitles({
  required String title,
  required String category,
  required String genres,
  required String year,
  required List<DiscoveryItem> featured,
  required Iterable<DiscoveryItem> candidates,
  int? doubanId,
}) {
  final kind = _kind(category);
  final tags = _tags('$category $genres');
  final currentYear = int.tryParse(year) ?? 0;
  final ranked = <({DiscoveryItem item, int score, int distance, int order})>[];
  for (final (order, item) in candidates.indexed) {
    final candidateKind = _kind(item.category);
    final overlap = _tags('${item.category} ${item.genres}')
        .intersection(tags)
        .length;
    final sameKind = kind != null && kind == candidateKind;
    if (!sameKind && overlap == 0) continue;
    final candidateYear = int.tryParse(item.year) ?? 0;
    ranked.add((
      item: item,
      score: overlap * 2 + (sameKind ? 1 : 0),
      distance: currentYear <= 0
          ? 0
          : candidateYear <= 0
          ? 10000
          : (currentYear - candidateYear).abs(),
      order: order,
    ));
  }
  ranked.sort((a, b) {
    if (a.score != b.score) return b.score.compareTo(a.score);
    if (a.distance != b.distance) return a.distance.compareTo(b.distance);
    return a.order.compareTo(b.order);
  });

  final names = {'', normalizedTitle(title)};
  final ids = {if (doubanId != null && doubanId > 0) '$doubanId'};
  final result = <DiscoveryItem>[];
  void add(DiscoveryItem item) {
    final name = normalizedTitle(item.title);
    final id = item.sourceId.isEmpty ? item.id : '';
    if (names.contains(name) || ids.contains(id)) return;
    names.add(name);
    if (id.isNotEmpty) ids.add(id);
    result.add(item);
  }

  for (final entry in ranked) {
    add(entry.item);
    if (result.length == 4) break;
  }
  for (final item in featured) {
    add(item);
    if (result.length == 6) break;
  }
  if (result.length < 6) {
    for (final entry in ranked) {
      add(entry.item);
      if (result.length == 6) break;
    }
  }
  return result;
}

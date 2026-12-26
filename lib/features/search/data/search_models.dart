import 'dart:convert';

/// 搜索结果与服务端 `SearchResult` 契约一致。
/// 同名跨年是不同条目：分组身份永远包含 source + id + year。
class SearchResult {
  const SearchResult({
    required this.id,
    required this.title,
    required this.poster,
    required this.episodes,
    required this.source,
    required this.sourceName,
    required this.year,
    this.className,
    this.desc,
    this.typeName,
    this.doubanId,
  });

  final String id;
  final String title;
  final String poster;
  final List<String> episodes;
  final String source;
  final String sourceName;
  final String year;
  final String? className;
  final String? desc;
  final String? typeName;
  final int? doubanId;

  /// 去重身份：同名跨年不合并，跨源也不合并。
  String get identity => '$source|$id|$title|$year';

  static SearchResult fromJson(Map<String, dynamic> json) => SearchResult(
    doubanId: int.tryParse(json['douban_id']?.toString() ?? ''),
    id: json['id']?.toString() ?? '',
    title: json['title'] is String ? json['title'] as String : '',
    poster: json['poster'] is String ? json['poster'] as String : '',
    episodes: (json['episodes'] as List? ?? const [])
        .whereType<String>()
        .toList(),
    source: json['source'] is String ? json['source'] as String : '',
    sourceName: json['source_name'] is String
        ? json['source_name'] as String
        : (json['sourceName'] is String ? json['sourceName'] as String : ''),
    year: json['year'] is String ? json['year'] as String : '',
    className: json['class'] is String ? json['class'] as String : null,
    desc: json['desc'] is String ? json['desc'] as String : null,
    typeName: json['type_name'] is String ? json['type_name'] as String : null,
  );
}

class SearchSuggestion {
  const SearchSuggestion({
    required this.text,
    required this.type,
    required this.score,
  });

  final String text;
  final String type;
  final double score;

  static SearchSuggestion fromJson(Map<String, dynamic> json) =>
      SearchSuggestion(
        text: json['text'] is String ? json['text'] as String : '',
        type: json['type'] is String ? json['type'] as String : 'suggestion',
        score: (json['score'] as num?)?.toDouble() ?? 0,
      );
}

/// SSE 事件：`start → source_result|source_error → complete`。
sealed class SearchEvent {
  const SearchEvent();
}

class SearchStarted extends SearchEvent {
  const SearchStarted({required this.query, required this.totalSources});

  final String query;
  final int totalSources;
}

class SearchSourceResult extends SearchEvent {
  const SearchSourceResult({
    required this.source,
    required this.sourceName,
    required this.results,
  });

  final String source;
  final String sourceName;
  final List<SearchResult> results;
}

class SearchSourceError extends SearchEvent {
  const SearchSourceError({
    required this.source,
    required this.sourceName,
    required this.error,
  });

  final String source;
  final String sourceName;
  final String error;
}

class SearchCompleted extends SearchEvent {
  const SearchCompleted({
    required this.totalResults,
    required this.completedSources,
  });

  final int totalResults;
  final int completedSources;
}

/// 解析单条 SSE 事件 JSON；未知类型忽略返回 null。
SearchEvent? parseSearchEvent(Map<String, dynamic> json) {
  switch (json['type']) {
    case 'start':
      return SearchStarted(
        query: json['query'] is String ? json['query'] as String : '',
        totalSources: (json['totalSources'] as num?)?.toInt() ?? 0,
      );
    case 'source_result':
      return SearchSourceResult(
        source: json['source'] is String ? json['source'] as String : '',
        sourceName: json['sourceName'] is String
            ? json['sourceName'] as String
            : '',
        results: (json['results'] as List? ?? const [])
            .whereType<Map>()
            .map(
              (item) => SearchResult.fromJson(Map<String, dynamic>.from(item)),
            )
            .toList(),
      );
    case 'source_error':
      return SearchSourceError(
        source: json['source'] is String ? json['source'] as String : '',
        sourceName: json['sourceName'] is String
            ? json['sourceName'] as String
            : '',
        error: json['error'] is String ? json['error'] as String : '',
      );
    case 'complete':
      return SearchCompleted(
        totalResults: (json['totalResults'] as num?)?.toInt() ?? 0,
        completedSources: (json['completedSources'] as num?)?.toInt() ?? 0,
      );
    default:
      return null;
  }
}

/// 把 SSE 文本块（以空行分隔）解析为事件列表。
List<SearchEvent> parseSseBlock(String block) {
  final events = <SearchEvent>[];
  for (final line in block.split('\n')) {
    final trimmed = line.trim();
    if (!trimmed.startsWith('data:')) continue;
    final payload = trimmed.substring(5).trim();
    if (payload.isEmpty) continue;
    try {
      final decoded = jsonDecode(payload);
      if (decoded is Map) {
        final event = parseSearchEvent(Map<String, dynamic>.from(decoded));
        if (event != null) events.add(event);
      }
    } on FormatException {
      // 跳过坏块，不让单条坏事件中断整条流。
    }
  }
  return events;
}

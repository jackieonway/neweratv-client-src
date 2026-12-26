import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../../core/network/api_transport.dart';
import '../../local/data/local_models.dart';
import '../data/local_search.dart';
import '../data/search_api.dart';
import '../data/search_models.dart';

enum SearchPhase { idle, loading, streaming, done, failed }

/// 可区分的失败/空态：零命中、无源、部分失败、中断、错误。
enum SearchOutcome { none, zeroHits, noSources, partial, aborted, error }

enum SearchSort { relevance, yearDesc, episodesDesc }

class SourceSearchState {
  const SourceSearchState({
    required this.source,
    required this.sourceName,
    this.results = const <SearchResult>[],
    this.error,
    this.loading = false,
  });

  final String source;
  final String sourceName;
  final List<SearchResult> results;
  final String? error;
  final bool loading;

  SourceSearchState copyWith({
    List<SearchResult>? results,
    String? error,
    bool? loading,
  }) => SourceSearchState(
    source: source,
    sourceName: sourceName,
    results: results ?? this.results,
    error: error ?? this.error,
    loading: loading ?? this.loading,
  );

  bool get failed => error != null;
}

class SearchCoordinator extends ChangeNotifier {
  SearchCoordinator({
    this.localClient,
    required List<LocalSearchSource> Function() sourcesResolver,
    required String? Function() cookieResolver,
  }) : _localSources = sourcesResolver,
       _cookie = cookieResolver;

  final LocalSearchClient? localClient;
  final List<LocalSearchSource> Function() _localSources;
  final String? Function() _cookie;

  bool localMode = false;

  /// 站点搜索 API；本地模式必须为 null，禁止访问站点私有接口。
  SearchApi? siteApi;

  SearchPhase _phase = SearchPhase.idle;
  SearchOutcome _outcome = SearchOutcome.none;
  final Map<String, SourceSearchState> _sources = <String, SourceSearchState>{};
  int _totalSources = 0;
  String _query = '';
  String _titleFilter = '';
  String _sourceFilter = '';
  String _yearFilter = '';
  SearchSort _sort = SearchSort.relevance;
  List<SearchSuggestion> _suggestions = const <SearchSuggestion>[];
  int _seq = 0;
  int _suggestionRequest = 0;
  StreamSubscription<SearchEvent>? _subscription;
  CancelToken? _cancelToken;
  int _seenTotal = 0;

  /// 已收到的结果条数（含未过滤），供聚合进度展示。
  int get seenTotal => _seenTotal;

  SearchPhase get phase => _phase;
  SearchOutcome get outcome => _outcome;
  int get totalSources => _totalSources;
  String get query => _query;
  String get titleFilter => _titleFilter;
  String get sourceFilter => _sourceFilter;
  String get yearFilter => _yearFilter;
  SearchSort get sort => _sort;
  List<SearchSuggestion> get suggestions => _suggestions;

  /// 每源状态，按来源键稳定排序，避免列表跳动。
  List<SourceSearchState> get sources {
    final list = _sources.values.toList();
    list.sort((a, b) => a.source.compareTo(b.source));
    return list;
  }

  /// 聚合后的去重结果（同名跨年不合并，同源同 id 同年才合并）。
  List<SearchResult> get results {
    final seen = <String>{};
    final flat = <SearchResult>[];
    for (final state in _sources.values) {
      for (final item in state.results) {
        if (seen.add(item.identity)) flat.add(item);
      }
    }
    final filtered = flat.where(_matchesFilter).toList()..sort(_compare);
    return filtered;
  }

  bool _matchesFilter(SearchResult item) {
    if (_sourceFilter.isNotEmpty && item.source != _sourceFilter) return false;
    if (_yearFilter.isNotEmpty && item.year != _yearFilter) return false;
    if (_titleFilter.isNotEmpty &&
        !item.title.toLowerCase().contains(_titleFilter.toLowerCase())) {
      return false;
    }
    return true;
  }

  int _compare(SearchResult a, SearchResult b) {
    switch (_sort) {
      case SearchSort.relevance:
        return 0;
      case SearchSort.yearDesc:
        return b.year.compareTo(a.year);
      case SearchSort.episodesDesc:
        return b.episodes.length.compareTo(a.episodes.length);
    }
  }

  void setTitleFilter(String value) {
    _titleFilter = value.trim();
    notifyListeners();
  }

  void setSourceFilter(String value) {
    _sourceFilter = value;
    notifyListeners();
  }

  void setYearFilter(String value) {
    _yearFilter = value.trim();
    notifyListeners();
  }

  void setSort(SearchSort value) {
    _sort = value;
    notifyListeners();
  }

  void clear() {
    _seq++;
    _subscription?.cancel();
    _subscription = null;
    _cancelToken?.cancel();
    _cancelToken = null;
    _phase = SearchPhase.idle;
    _outcome = SearchOutcome.none;
    _sources.clear();
    _totalSources = 0;
    _seenTotal = 0;
    _query = '';
    _titleFilter = '';
    _yearFilter = '';
    _sourceFilter = '';
    _suggestionRequest++;
    _suggestions = [];
    notifyListeners();
  }

  Future<List<SearchSuggestion>> loadSuggestions(String text) async {
    final request = ++_suggestionRequest;
    final api = siteApi;
    if (localMode || api == null || text.trim().isEmpty) {
      _suggestions = const <SearchSuggestion>[];
      notifyListeners();
      return _suggestions;
    }
    try {
      final suggestions = await api.suggestions(text.trim(), _cookie());
      if (request != _suggestionRequest) return _suggestions;
      _suggestions = suggestions;
    } on Object {
      if (request != _suggestionRequest) return _suggestions;
      _suggestions = const <SearchSuggestion>[];
    }
    notifyListeners();
    return _suggestions;
  }

  /// 发起搜索：新查询取消旧流，旧事件因 seq 守卫被丢弃。
  Future<void> submit(String text) async {
    final query = text.trim();
    if (query.isEmpty) return;
    final seq = ++_seq;
    _subscription?.cancel();
    _subscription = null;
    _cancelToken?.cancel();
    final token = _cancelToken = CancelToken();
    _query = query;
    _suggestionRequest++;
    _suggestions = [];
    _titleFilter = '';
    _yearFilter = '';
    _sourceFilter = '';
    _sort = SearchSort.relevance;
    _sources.clear();
    _totalSources = 0;
    _seenTotal = 0;
    _outcome = SearchOutcome.none;
    _phase = SearchPhase.loading;
    notifyListeners();

    if (localMode) {
      await _runLocalSearch(query, seq);
      return;
    }
    final api = siteApi;
    if (api == null) {
      _phase = SearchPhase.failed;
      _outcome = SearchOutcome.error;
      notifyListeners();
      return;
    }
    await _runSiteSearch(api, seq, token);
  }

  Future<void> _runLocalSearch(String query, int seq) async {
    final client = localClient;
    final sites = _localSources();
    if (client == null || sites.isEmpty) {
      _phase = SearchPhase.done;
      _outcome = _totalSources == 0 ? SearchOutcome.noSources : _outcome;
      notifyListeners();
      return;
    }
    _totalSources = sites.length;
    for (final site in sites) {
      _sources[site.key] = SourceSearchState(
        source: site.key,
        sourceName: site.name,
        loading: true,
      );
    }
    _phase = SearchPhase.streaming;
    notifyListeners();

    await Future.wait(<Future<void>>[
      for (final site in sites)
        client
            .searchSource(site, query)
            .then((results) {
              if (seq != _seq) return;
              _sources[site.key] = _sources[site.key]!.copyWith(
                results: results,
                loading: false,
              );
              _seenTotal += results.length;
            })
            .catchError((Object error) {
              if (seq != _seq) return;
              _sources[site.key] = _sources[site.key]!.copyWith(
                error: error.toString(),
                loading: false,
              );
            }),
    ]);
    if (seq != _seq) return;
    _finish();
  }

  Future<void> _runSiteSearch(SearchApi api, int seq, CancelToken token) async {
    try {
      final events = api.stream(query, _cookie());
      await for (final event in events) {
        if (seq != _seq || token.isCancelled) return;
        _handleEvent(event);
        notifyListeners();
      }
      if (seq != _seq) return;
      _finish();
    } on Object catch (error) {
      if (seq != _seq) return;
      _phase = SearchPhase.failed;
      _outcome = SearchOutcome.error;
      _message = error.toString();
      notifyListeners();
    }
  }

  String? _message;

  String? get message => _message;

  void _handleEvent(SearchEvent event) {
    switch (event) {
      case SearchStarted(:final totalSources):
        _totalSources = totalSources;
        if (totalSources == 0) _outcome = SearchOutcome.noSources;
      case SearchSourceResult(:final source, :final sourceName, :final results):
        _sources[source] = SourceSearchState(
          source: source,
          sourceName: sourceName,
          results: results,
        );
        _seenTotal += results.length;
      case SearchSourceError(:final source, :final sourceName, :final error):
        _sources[source] = SourceSearchState(
          source: source,
          sourceName: sourceName,
          error: error,
        );
      case SearchCompleted():
        _phase = SearchPhase.done;
    }
  }

  void _finish() {
    _phase = SearchPhase.done;
    final anyFailed = _sources.values.any((s) => s.failed);
    final anyResults = _sources.values.any((s) => s.results.isNotEmpty);
    if (_totalSources == 0) {
      _outcome = SearchOutcome.noSources;
    } else if (!anyResults) {
      _outcome = SearchOutcome.zeroHits;
    } else if (anyFailed) {
      _outcome = SearchOutcome.partial;
    } else {
      _outcome = SearchOutcome.none;
    }
    notifyListeners();
  }

  /// 单源重试：站点模式走 /api/search/one；本地模式重查该源。
  /// 已有结果保留，仅更新目标源。
  Future<void> retrySource(String sourceId) async {
    final seq = ++_seq;
    final existing = _sources[sourceId];
    if (existing == null || _query.isEmpty) return;
    _sources[sourceId] = existing.copyWith(loading: true, error: null);
    notifyListeners();

    try {
      if (localMode) {
        final client = localClient;
        LocalSearchSource? site;
        for (final candidate in _localSources()) {
          if (candidate.key == sourceId) {
            site = candidate;
            break;
          }
        }
        if (client == null || site == null) {
          _sources[sourceId] = SourceSearchState(
            source: existing.source,
            sourceName: existing.sourceName,
            results: existing.results,
            error: '本地来源不可用',
          );
          notifyListeners();
          return;
        }
        final results = await client.searchSource(site, _query);
        if (seq != _seq) return;
        _sources[sourceId] = SourceSearchState(
          source: existing.source,
          sourceName: existing.sourceName,
          results: results,
        );
      } else {
        final api = siteApi;
        if (api == null) return;
        final results = await api.retryOne(_query, sourceId, _cookie());
        if (seq != _seq) return;
        if (results == null) {
          // search_one 404/无结果：保留原结果但标记失败，不吞已有结果。
          _sources[sourceId] = SourceSearchState(
            source: existing.source,
            sourceName: existing.sourceName,
            results: existing.results,
            error: '来源未返回结果',
          );
        } else {
          _sources[sourceId] = SourceSearchState(
            source: existing.source,
            sourceName: existing.sourceName,
            results: results,
          );
        }
      }
    } on Object catch (error) {
      if (seq != _seq) return;
      _sources[sourceId] = SourceSearchState(
        source: existing.source,
        sourceName: existing.sourceName,
        results: existing.results,
        error: error.toString(),
      );
    }
    // 重试只影响单源：整体 outcome 重新评估，其他源结果保持不变。
    if (_phase == SearchPhase.done) _finish();
    notifyListeners();
  }

  @override
  void dispose() {
    _suggestionRequest++;
    _seq++;
    _subscription?.cancel();
    _cancelToken?.cancel();
    super.dispose();
  }
}

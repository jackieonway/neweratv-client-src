import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../data/discovery_api.dart';
import '../data/discovery_models.dart';
import 'related_titles.dart';
import '../../playback/data/playback_models.dart';

/// 发现数据缓存按站点 + 过滤条件分区，切站或权限变化后不复用旧结果。
class DiscoveryCache {
  final Map<String, List<DiscoveryItem>> _items =
      <String, List<DiscoveryItem>>{};
  final Map<String, int> _timestamps = <String, int>{};

  String key(String siteId, String signature) => '$siteId|$signature';

  List<DiscoveryItem>? get(String siteId, String signature) =>
      _items[key(siteId, signature)];

  int? timestamp(String siteId, String signature) =>
      _timestamps[key(siteId, signature)];

  void put(String siteId, String signature, List<DiscoveryItem> items) {
    final key = this.key(siteId, signature);
    _items[key] = List<DiscoveryItem>.from(items);
    _timestamps[key] = DateTime.now().millisecondsSinceEpoch;
  }

  void clearSite(String siteId) {
    _items.removeWhere((key, _) => key.startsWith('$siteId|'));
    _timestamps.removeWhere((key, _) => key.startsWith('$siteId|'));
  }
}

typedef LibraryFilters = ({
  String? genre,
  String? year,
  String? region,
  String? sort,
});

const LibraryFilters emptyLibraryFilters = (
  genre: null,
  year: null,
  region: null,
  sort: null,
);

/// 首页与片库共享的发现状态。返回列表时筛选条件仍保存在控制器中。
class DiscoveryController extends ChangeNotifier {
  DiscoveryController({
    this.api,
    required this.siteId,
    this.customCategories = const <MediaCategory>[],
    this.proxyType = '',
    DiscoveryCache? cache,
  }) : _cache = cache ?? DiscoveryCache();

  final DiscoveryCache _cache;
  final _shelves = <HomeShelf, List<DiscoveryItem>>{};
  final _loading = <HomeShelf>{}, _failed = <HomeShelf>{};
  int _scope = 0;
  List<DiscoveryItem> shelf(HomeShelf row) => _shelves[row] ?? const [];
  bool shelfFailed(HomeShelf row) => _failed.contains(row);
  bool shelfLoading(HomeShelf row) => _loading.contains(row);
  Future<void> loadShelf(HomeShelf row, {bool refresh = false}) async {
    final client = api;
    final scope = _scope;
    if (client == null ||
        _loading.contains(row) ||
        (!refresh && _shelves.containsKey(row))) {
      return;
    }
    _loading.add(row);
    _failed.remove(row);
    notifyListeners();
    try {
      final list = await client.categories(row.kind, row.category, row.type);
      if (scope == _scope) _shelves[row] = list;
    } catch (_) {
      if (scope == _scope) _failed.add(row);
    } finally {
      if (scope == _scope) {
        _loading.remove(row);
        notifyListeners();
      }
    }
  }

  List<DiscoveryItem> get highlights {
    final result = <DiscoveryItem>[];
    final seen = <String>{};
    for (final row in HomeShelf.values) {
      for (final item in shelf(row)) {
        if (seen.add('${item.title}|${item.year}')) {
          result.add(item);
          break;
        }
      }
    }
    for (final item in featured) {
      if (seen.add('${item.title}|${item.year}')) result.add(item);
    }
    return result;
  }

  DiscoveryItem? metadata(PlaybackMedia media) =>
      matchMetadata(media.title, media.year, media.doubanId);
  DiscoveryItem? matchMetadata(String title, String year, [int? id]) {
    final all = [
      ...featured,
      ...items,
      for (final row in HomeShelf.values) ...shelf(row),
    ];

    if (id != null && id > 0) {
      return all.where((x) => x.id == '$id').firstOrNull;
    }
    if (year.isEmpty) return null;
    final matches = all.where(
      (x) =>
          x.id.isNotEmpty &&
          x.year == year &&
          normalizedTitle(x.title) == normalizedTitle(title),
    );
    return matches.map((x) => x.id).toSet().length == 1 ? matches.first : null;
  }

  final _related = <RelatedQuery, List<DiscoveryItem>>{};
  final _fetchingRelated = <RelatedQuery>{};
  bool loadingRelated(RelatedQuery? query) => _fetchingRelated.contains(query);

  Future<void> loadRelated(RelatedQuery query) async {
    final client = api;
    final scope = _scope;
    if (client == null ||
        _related.containsKey(query) ||
        !_fetchingRelated.add(query)) {
      return;
    }
    notifyListeners();
    try {
      final result = await client.recommends(
        query.kind,
        category: query.category,
        format: query.format,
      );
      if (_scope == scope) _related[query] = result;
    } on Exception {
      // 未加载到同类榜单时继续使用已有片库与精选，下次进入可重试。
    } finally {
      if (_scope == scope) {
        _fetchingRelated.remove(query);
        notifyListeners();
      }
    }
  }

  List<DiscoveryItem> recommendations({
    required String title,
    required String category,
    required String genres,
    required String year,
    int? doubanId,
  }) => relatedTitles(
    title: title,
    category: category,
    genres: genres,
    year: year,
    doubanId: doubanId,
    featured: featured,
    candidates: [
      ...?_related[relatedQuery(category, genres)],
      ...featured,
      ...items,
      for (final row in HomeShelf.values) ...shelf(row),
    ],
  );

  Future<PlaybackTarget?> resolveHome(DiscoveryItem item) async {
    final client = api;
    final scope = _scope;
    if (client == null) return null;
    if (item.sourceId.isNotEmpty && item.id.isNotEmpty) {
      return PlaybackTarget(
        source: item.sourceId,
        category: item.category,
        genres: item.genres,
        id: item.id,
        title: item.title,
        searchTitle: item.title,
        year: item.year,
        poster: item.poster,
        sourceName: item.sourceName,
      );
    }
    final results = await client.resolve(item.title);
    if (scope != _scope) return null;
    final douban = int.tryParse(item.id);
    final matches = results
        .where(
          (r) =>
              r.id.isNotEmpty &&
              r.source.isNotEmpty &&
              r.episodes.isNotEmpty &&
              (douban == null ||
                  douban <= 0 ||
                  (r.doubanId ?? 0) <= 0 ||
                  r.doubanId == douban) &&
              normalizedTitle(r.title) == normalizedTitle(item.title) &&
              (item.year.isEmpty || r.year == item.year),
        )
        .toList();
    if (matches.isEmpty || matches.map((r) => r.year).toSet().length > 1) {
      return null;
    }
    matches.sort((a, b) {
      if (douban != null &&
          douban > 0 &&
          (a.doubanId == douban) != (b.doubanId == douban)) {
        return a.doubanId == douban ? -1 : 1;
      }
      final exact =
          (b.title == item.title ? 1 : 0) - (a.title == item.title ? 1 : 0);
      return exact != 0
          ? exact
          : b.episodes.length.compareTo(a.episodes.length);
    });
    return PlaybackTarget.fromResult(
      matches.first,
      searchTitle: item.title,
      poster: item.poster,
      category: item.category,
      genres: item.genres,
      alternatives: [
        for (final result in matches.skip(1))
          PlaybackTarget.fromResult(
            result,
            searchTitle: item.title,
            category: item.category,
            genres: item.genres,
          ),
      ],
    );
  }

  DiscoveryApi? api;
  String siteId;
  List<MediaCategory> customCategories;
  String proxyType;

  MediaCategory? _selected;
  List<DiscoveryItem> _featured = <DiscoveryItem>[];
  List<DiscoveryItem> _items = <DiscoveryItem>[];
  String? _featuredError;
  String? _itemsError;
  int _featuredRequest = 0;
  int _pageRequest = 0;
  bool _featuredLoading = false;
  bool _itemsLoading = false;
  bool _hasMore = true;
  int _pageStart = 0;
  final Map<String, String> _filtersByCategory = <String, String>{};
  final _facets = <String, LibraryFilters>{};
  LibraryFilters get facets => _facets[_selected?.key] ?? emptyLibraryFilters;

  Future<void> applyFacets(LibraryFilters value) async {
    final key = _selected?.key;
    if (key == null) return;
    _filtersByCategory.remove(key);
    _facets[key] = value;
    await loadPage(refresh: true);
  }

  MediaIntent? _lastIntent;

  MediaCategory? get selected => _selected;
  List<DiscoveryItem> get featured => List<DiscoveryItem>.from(_featured);
  List<DiscoveryItem> get items => List<DiscoveryItem>.from(_items);
  String? get featuredError => _featuredError;
  String? get itemsError => _itemsError;
  bool get isFeaturedLoading => _featuredLoading;
  bool get isItemsLoading => _itemsLoading;
  bool get hasMore => _hasMore;
  MediaIntent? get lastIntent => _lastIntent;
  String? get filter =>
      _selected == null ? null : _filtersByCategory[_selected!.key];

  List<MediaCategory> get categories => <MediaCategory>[
    ...kBuiltinCategories,
    ...customCategories,
  ];

  void bind({
    required DiscoveryApi? api,
    required String siteId,
    List<MediaCategory> customCategories = const <MediaCategory>[],
    String proxyType = '',
  }) {
    final sameSpace =
        siteId == this.siteId &&
        api?.cookie == this.api?.cookie &&
        (api == null) == (this.api == null);
    if (!sameSpace) {
      _scope++;
      _shelves.clear();
      _related.clear();
      _fetchingRelated.clear();
      _failed.clear();
      _loading.clear();
      _cache.clearSite(this.siteId);
      _facets.clear();
      _filtersByCategory.clear();
      _featuredRequest++;
      _pageRequest++;
      _featured = [];
      _featuredLoading = false;
      _itemsLoading = false;
      _featuredError = null;
      _lastIntent = null;
    }
    this.api = api;
    this.siteId = siteId;
    this.customCategories = customCategories;
    this.proxyType = proxyType;
    if (sameSpace &&
        (_selected == null ||
            categories.any(
              (c) =>
                  c.key == _selected!.key &&
                  c.query == _selected!.query &&
                  c.type == _selected!.type,
            ))) {
      notifyListeners();
      return;
    }
    _pageRequest++;
    _itemsLoading = false;
    _selected = null;
    _items = <DiscoveryItem>[];
    _itemsError = null;
    _pageStart = 0;
    _hasMore = true;
    notifyListeners();
  }

  @override
  void dispose() {
    _scope++;
    _featuredRequest++;
    _pageRequest++;
    super.dispose();
  }

  Future<void> loadFeatured({bool forceNetwork = false}) async {
    final api = this.api;
    if (api == null) return;
    final request = ++_featuredRequest;
    _featuredLoading = true;
    _featuredError = null;
    notifyListeners();
    try {
      const signature = 'featured|movie|20';
      final cached = forceNetwork ? null : _cache.get(siteId, signature);
      if (cached != null) {
        _featured = cached;
      } else {
        final fetched = await api.recommends('movie', limit: 20);
        if (request != _featuredRequest) return;
        _featured = fetched;
        _cache.put(siteId, signature, fetched);
      }
    } on Object catch (error) {
      if (request != _featuredRequest) return;
      _featuredError = '精选加载失败：${error.toString()}';
    } finally {
      if (request == _featuredRequest) {
        _featuredLoading = false;
        // 精选失败不清除已加载的片库列表。
        notifyListeners();
      }
    }
  }

  Future<void> selectCategory(MediaCategory category) async {
    if (_selected?.key == category.key) return;
    _selected = category;
    _items = <DiscoveryItem>[];
    _itemsError = null;
    _pageStart = 0;
    _hasMore = true;
    await loadPage(refresh: true);
  }

  Future<void> applyFilter(String value) async {
    final selected = _selected;
    if (selected == null) return;
    _facets.remove(selected.key);
    _filtersByCategory[selected.key] = value;
    _items = <DiscoveryItem>[];
    _pageStart = 0;
    _hasMore = true;
    // 筛选变更立即重载，避免提交后停留在空网格。
    await loadPage(refresh: true);
  }

  /// 服务端 `recommends` 仅识别 year/sort/label：四位年份 → year，
  /// douban 排序键（T/R/S）→ sort，其余按标签 label 传递。
  ({String? year, String? sort, String? label}) _parseFilter(String raw) {
    if (RegExp(r'^\d{4}$').hasMatch(raw)) {
      return (year: raw, sort: null, label: null);
    }
    if (raw == 'T' || raw == 'R' || raw == 'S') {
      return (year: null, sort: raw, label: null);
    }
    return (year: null, sort: null, label: raw.isEmpty ? null : raw);
  }

  String _signature(MediaCategory category, LibraryFilters filters) =>
      jsonEncode([
        'items',
        category.key,
        _filtersByCategory[category.key],
        filters.genre,
        filters.year,
        filters.region,
        filters.sort,
        _pageStart,
      ]);

  Future<void> loadPage({
    bool refresh = false,
    bool forceNetwork = false,
  }) async {
    final api = this.api;
    final category =
        _selected ?? (categories.isEmpty ? null : categories.first);
    if (api == null || category == null) return;
    if ((_itemsLoading || _itemsError != null) && !refresh) return;
    if (!refresh && !_hasMore) return;

    if (refresh) {
      _pageStart = 0;
      _items = <DiscoveryItem>[];
    }
    final request = ++_pageRequest;
    _itemsLoading = true;
    _itemsError = null;
    notifyListeners();

    try {
      final filters = _facets[category.key] ?? emptyLibraryFilters;
      final signature = _signature(category, filters);
      final cached = forceNetwork ? null : _cache.get(siteId, signature);
      final filterRaw = _filtersByCategory[category.key] ?? '';
      final List<DiscoveryItem> fetched;
      if (cached != null) {
        fetched = cached;
      } else if (filterRaw.isEmpty &&
          filters == emptyLibraryFilters &&
          category.custom) {
        fetched = await api.douban(
          category.type,
          category.query,
          pageStart: _pageStart,
        );
      } else if (filterRaw.isEmpty &&
          filters == emptyLibraryFilters &&
          category.key != 'anime') {
        final (group, type) = switch (category.key) {
          'movie' => ('热门', '全部'),
          'tv' => ('tv', 'tv'),
          'variety' => ('show', 'show'),
          _ => (category.query, category.type),
        };
        fetched = await api.categories(
          category.type,
          group,
          type,
          start: _pageStart,
          limit: 16,
        );
      } else {
        // 组合筛选走 recommends（服务端契约：year/sort/label），分类词作为 category。
        final parsed = _parseFilter(filterRaw);
        fetched = await api.recommends(
          category.type,
          start: _pageStart,
          limit: 16,
          category: category.key == 'anime'
              ? '动画'
              : category.custom
              ? category.query
              : null,
          format: switch (category.key) {
            'anime' || 'tv' => '电视剧',
            'variety' => '综艺',
            _ => null,
          },
          year: filters.year ?? parsed.year,
          region: filters.region,
          sort: filters.sort ?? parsed.sort,
          label: filters.genre ?? parsed.label,
        );
      }
      if (request != _pageRequest) return;
      if (cached == null) _cache.put(siteId, signature, fetched);

      final seen = _items.map((item) => item.id).toSet();
      final previousCount = _items.length;
      for (final item in fetched) {
        if (seen.add(item.id)) _items.add(item);
      }
      _pageStart += fetched.length;
      // 返回不足一页或没有新增条目时结束翻页，避免死循环。
      _hasMore = fetched.length >= 16 && _items.length > previousCount;
    } on Object catch (error) {
      if (request != _pageRequest) return;
      _itemsError = '列表加载失败：${error.toString()}';
    } finally {
      if (request == _pageRequest) {
        _itemsLoading = false;
        notifyListeners();
      }
    }
  }

  Future<void> refresh() async {
    // 下拉刷新与重试必须强制联网，避免永远读到旧缓存。
    await Future.wait(<Future<void>>[
      loadFeatured(forceNetwork: true),
      loadPage(refresh: true, forceNetwork: true),
    ]);
  }

  void emitFromRecommendation(DiscoveryItem item) {
    _lastIntent = MediaIntent.fromRecommendation(item);
    notifyListeners();
  }

  void emitFromResume({
    required String title,
    required String sourceId,
    required String id,
    required String searchTitle,
  }) {
    _lastIntent = MediaIntent.fromResume(
      title: title,
      sourceId: sourceId,
      id: id,
      searchTitle: searchTitle,
    );
    notifyListeners();
  }
}

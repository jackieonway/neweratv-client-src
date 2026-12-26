import 'package:flutter/material.dart';

import '../../../core/widgets/dawn_layout.dart';
import '../../../core/app_name.dart';
import '../../../core/theme/player_v2.dart';
import 'dawn_poster.dart';

import '../../calendar/data/calendar_models.dart';
import '../../calendar/domain/calendar_controller.dart';
import '../../profile/data/personal_models.dart';
import '../../profile/domain/personal_controller.dart';
import '../../playback/data/playback_models.dart';
import '../../playback/playback_launcher.dart';
import '../data/discovery_models.dart';
import '../domain/discovery_controller.dart';
import 'discovery_widgets.dart';
import 'spotlight.dart';
import '../../profile/ui/personal_data_page.dart';

/// 首页：推荐、继续播放、电影、剧集、新番和综艺。各榜单独立加载。
class HomePage extends StatefulWidget {
  const HomePage({
    super.key,
    required this.controller,
    required this.personalController,
    required this.animeCalendarController,
    required this.bangumiCalendarController,
    this.playbackLauncher,
    this.connect,
    this.subscribe,
    this.openLibrary,
    this.openSearch,
    this.onSearch,
    this.onLive,
  });

  final DiscoveryController controller;
  final PersonalController personalController;
  final CalendarController<AnimeLoad> animeCalendarController;
  final CalendarController<BangumiLoad> bangumiCalendarController;
  final PlaybackLauncher? playbackLauncher;
  final VoidCallback? connect, subscribe, openLibrary, openSearch;
  final ValueChanged<String>? onSearch;
  final ValueChanged<FavoriteEntry>? onLive;

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  final ScrollController _scroll = ScrollController();

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onChanged);
    widget.personalController.addListener(_onChanged);

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (widget.controller.api != null) {
        widget.animeCalendarController.loadIfNeeded();
        widget.bangumiCalendarController.loadIfNeeded();
      }
      widget.controller.loadFeatured();
      for (final row in HomeShelf.values) {
        widget.controller.loadShelf(row);
      }
    });
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onChanged);
    widget.personalController.removeListener(_onChanged);
    _scroll.dispose();
    super.dispose();
  }

  void _onChanged() {
    if (mounted) setState(() {});
  }

  void _resume(PlayRecordEntry record) {
    final launcher = widget.playbackLauncher;
    final parts = record.key.split('+');
    final sourceId = parts.isEmpty ? '' : parts.first;
    final id = parts.length > 1 ? parts.sublist(1).join('+') : '';
    if (launcher != null && sourceId.isNotEmpty && id.isNotEmpty) {
      // 确定记录 = 续看意图：直达详情并按记录恢复。
      launcher(
        context,
        PlaybackTarget(
          source: sourceId,
          id: id,
          title: record.title,
          poster: record.cover,
          sourceName: record.sourceName,
          year: record.year,
          searchTitle: record.searchTitle.isEmpty
              ? record.title
              : record.searchTitle,
          episode: record.index,
        ),
      );
      return;
    }
    widget.controller.emitFromResume(
      title: record.title,
      sourceId: sourceId,
      id: id,
      searchTitle: record.searchTitle,
    );
  }

  bool _resolving = false;
  final _expanded = <String>{};

  Future<void> _play(DiscoveryItem item) async {
    if (_resolving) return;
    final launch = widget.playbackLauncher;
    if (launch == null) {
      widget.controller.emitFromRecommendation(item);
      widget.onSearch?.call(item.title);
      return;
    }
    setState(() => _resolving = true);
    try {
      final target = await widget.controller.resolveHome(item);
      if (!mounted || ModalRoute.of(context)?.isCurrent == false) return;
      if (target == null) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('没有匹配的可用片源，请选择其他影片')));
        return;
      }
      launch(context, target);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('片源加载失败，请稍后重试')));
      }
    } finally {
      if (mounted) setState(() => _resolving = false);
    }
  }

  Widget _more(String label, VoidCallback tap) => TextButton(
    style: TextButton.styleFrom(
      foregroundColor: PlayerPalette.of(context).muted,
      padding: EdgeInsets.zero,
      minimumSize: const Size(52, 44),
    ),
    onPressed: tap,
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          label,
          style: const TextStyle(fontSize: 13, fontWeight: FontWeight.normal),
        ),
        const Icon(Icons.chevron_right, size: 18),
      ],
    ),
  );
  Widget _shelf(HomeShelf row) {
    final c = widget.controller;
    final items = c.shelfFailed(row) ? const <DiscoveryItem>[] : c.shelf(row);
    return _posterShelf(
      row.title,
      items,
      loading: c.shelfLoading(row),
      issue: c.shelfFailed(row) ? '本栏加载失败' : '本栏暂无内容',
      onRetry: () => c.loadShelf(row, refresh: true),
    );
  }

  Widget _todayAnime() {
    final anime = widget.animeCalendarController;
    final bangumi = widget.bangumiCalendarController;
    final today = anime.currentWeekday;
    final day = anime.value?.value.calendar.days
        .where((day) => day.weekday == today)
        .firstOrNull;
    final items = <DiscoveryItem>[];
    final seen = <String>{};
    for (final card in day?.items ?? const <AnimeCard>[]) {
      if (!card.valid || !seen.add(card.workId)) continue;
      // 日历作品标识不是豆瓣或片源 ID，仍通过首页的片名匹配播放。
      items.add(
        DiscoveryItem(
          id: '',
          title: card.title,
          poster: card.poster ?? '',
          year: card.year,
          rate: card.rating?.toStringAsFixed(1) ?? '',
          category: '动漫',
        ),
      );
    }
    final useFallback =
        items.isEmpty && day?.complete != true && !anime.loading;
    final weekday = bangumi.currentWeekday;
    if (useFallback) {
      final group = bangumi.value?.value.groups
          .where((group) => group.weekdayEn == weekday)
          .firstOrNull;
      for (final item in group?.items ?? const <BangumiItem>[]) {
        if (item.displayName.trim().isEmpty ||
            (item.id > 0 && !seen.add('bangumi:${item.id}'))) {
          continue;
        }
        items.add(
          DiscoveryItem(
            id: '',
            title: item.displayName,
            poster: item.image,
            year: item.year,
            rate: item.score?.toStringAsFixed(1) ?? '',
            category: '动漫',
          ),
        );
      }
    }
    final failed = day == null && weekday == null;
    final auth = failed && (anime.auth || bangumi.auth);
    return _posterShelf(
      '新番放送',
      items,
      loading: anime.loading || (useFallback && bangumi.loading),
      issue: auth
          ? '登录后可查看排期'
          : failed
          ? '放送排期暂不可用'
          : day?.complete == false
          ? '今日排期待确认'
          : '今日暂无放送',
      onRetry: !auth && (failed || day?.complete == false)
          ? () {
              anime.refresh();
              bangumi.refresh();
            }
          : null,
    );
  }

  Widget _posterShelf(
    String title,
    List<DiscoveryItem> items, {
    required bool loading,
    required String issue,
    VoidCallback? onRetry,
  }) {
    final c = widget.controller;
    final more = _expanded.contains(title);
    final count = widePage(context) ? 8 : 6;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        DawnSection(
          title,
          action: items.length <= count
              ? null
              : _more(
                  more ? '收起' : '更多',
                  () => setState(() {
                    if (more) {
                      _expanded.remove(title);
                    } else {
                      _expanded.add(title);
                    }
                  }),
                ),
        ),
        if (loading)
          const LinearProgressIndicator()
        else if (items.isEmpty && onRetry != null)
          SectionIssue(message: issue, onRetry: onRetry)
        else if (items.isEmpty)
          Text(issue, style: TextStyle(color: PlayerPalette.of(context).muted))
        else
          DawnGrid([
            for (final item in items.take(more ? items.length : count))
              DawnPoster(
                title: item.title,
                url: item.poster,
                caption: item.caption,
                api: c.api,
                proxyType: c.proxyType,
                tap: () => _play(item),
              ),
          ]),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    final wide = widePage(context);
    final p = PlayerPalette.of(context);
    final records =
        widget.personalController.snapshot?.records.values.toList() ??
        <PlayRecordEntry>[];
    records.sort((a, b) => b.saveTime.compareTo(a.saveTime));
    final highlights = controller.highlights;
    final inset = wide ? 28.0 : 18.0;
    return Material(
      color: p.background,
      child: ListView(
        key: const PageStorageKey<String>('home-list'),
        controller: _scroll,
        padding: EdgeInsets.fromLTRB(inset, 0, inset, 32),
        children: [
          if (widget.openSearch != null)
            Padding(
              padding: EdgeInsets.symmetric(vertical: wide ? 17 : 10),
              child: Row(
                children: [
                  Image.asset('assets/brand/dawn-mark.png', width: 34),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      AppName.of(context),
                      style: TextStyle(
                        color: p.ink,
                        fontSize: 23,
                        fontWeight: FontWeight.bold,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  IconButton(
                    tooltip: '搜索影片',
                    onPressed: widget.openSearch,
                    icon: Icon(Icons.search, color: p.ink),
                  ),
                ],
              ),
            ),
          Spotlight(
            api: controller.api,
            proxyType: controller.proxyType,
            items: highlights,
            recent: highlights.isEmpty ? records.firstOrNull : null,
            resume: () => _resume(records.first),
            search: _play,
            connect: widget.connect,
            subscribe: widget.subscribe,
            local: controller.siteId == 'local',
            loading: controller.isFeaturedLoading,
          ),
          if (_resolving) const LinearProgressIndicator(),
          if (records.isNotEmpty) ...[
            DawnSection(
              '继续播放',
              action: _more(
                '记录',
                () => Navigator.push(
                  context,
                  MaterialPageRoute<void>(
                    builder: (_) => PersonalDataPage(
                      section: PersonalSection.history,
                      controller: widget.personalController,
                      playbackLauncher: widget.playbackLauncher,
                      onSearch: (q) {
                        Navigator.pop(context);
                        widget.onSearch?.call(q);
                      },
                      onLive: (item) {
                        Navigator.pop(context);
                        widget.onLive?.call(item);
                      },
                    ),
                  ),
                ),
              ),
            ),
            DawnGrid([
              for (final r in records.take(2))
                ResumeCard(
                  key: ValueKey('resume-${r.key}'),
                  record: r,
                  api: controller.api,
                  proxyType: controller.proxyType,
                  onTap: () => _resume(r),
                ),
            ]),
          ],
          if (controller.api != null) ...[
            _shelf(HomeShelf.movie),
            _shelf(HomeShelf.tv),
            ListenableBuilder(
              listenable: Listenable.merge([
                widget.animeCalendarController,
                widget.bangumiCalendarController,
              ]),
              builder: (_, _) => _todayAnime(),
            ),
            _shelf(HomeShelf.variety),
          ],
        ],
      ),
    );
  }
}

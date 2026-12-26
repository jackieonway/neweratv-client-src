import 'package:neweratv/features/live/ui/live_lobby.dart';
import 'package:neweratv/features/live/domain/live_controller.dart';
import 'package:neweratv/features/discovery/domain/discovery_controller.dart';
import 'package:flutter/material.dart';

import '../../../core/widgets/dawn_layout.dart';
import '../../../core/theme/player_v2.dart';
import '../../discovery/ui/dawn_poster.dart';
import '../../playback/ui/vod_info.dart';

import '../../search/ui/search_history_view.dart';
import '../../../core/widgets/state_views.dart';
import '../data/personal_models.dart';
import '../../playback/playback_launcher.dart';
import '../../playback/data/playback_models.dart';
import '../../../core/navigation/responsive_layout.dart';
import '../domain/personal_controller.dart';

/// 我的资料库：两种模式共用同一套界面，读取失败显式报错而非空列表。
enum PersonalSection { history, saved }

class PersonalDataPage extends StatefulWidget {
  const PersonalDataPage({
    super.key,
    required this.controller,
    this.playbackLauncher,
    this.discovery,
    this.live,
    this.onLive,
    this.onSearch,
    this.embedded = false,
    this.section,
  });
  final PlaybackLauncher? playbackLauncher;
  final ValueChanged<FavoriteEntry>? onLive;
  final ValueChanged<String>? onSearch;
  final bool embedded;
  final PersonalSection? section;

  void play(
    BuildContext context,
    String key,
    String title,
    String poster,
    String name,
    String year,
    String searchTitle, [
    int? episode,
  ]) {
    final split = key.indexOf('+');
    if (split < 1 || split == key.length - 1) return;
    playbackLauncher?.call(
      context,
      PlaybackTarget(
        source: key.substring(0, split),
        id: key.substring(split + 1),
        title: title,
        poster: poster,
        sourceName: name,
        year: year,
        searchTitle: searchTitle.isEmpty ? title : searchTitle,
        episode: episode,
      ),
    );
  }

  final DiscoveryController? discovery;
  final LiveController? live;
  final PersonalController controller;

  @override
  State<PersonalDataPage> createState() => _PersonalDataPageState();
}

class _PersonalDataPageState extends State<PersonalDataPage> {
  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onChanged);
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onChanged);
    super.dispose();
  }

  void _onChanged() {
    if (mounted) setState(() {});
  }

  Future<ProgressChoice?> _chooseProgress(
    PlayRecordEntry local,
    PlayRecordEntry server,
  ) {
    if (!mounted) return Future.value();
    String position(PlayRecordEntry entry) =>
        '第${entry.index}集 · ${entry.playTime ~/ 60}分${entry.playTime % 60}秒';
    return showDialog<ProgressChoice>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: const Text('选择保留的进度'),
        content: Text(
          '${local.title}\n本机 ${position(local)}\n服务器 ${position(server)}',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog),
            child: const Text('稍后处理'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialog, ProgressChoice.local),
            child: const Text('用本机覆盖'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialog, ProgressChoice.server),
            child: const Text('保留服务器进度'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    if (widget.section != null && controller.snapshot != null) {
      final data = controller.snapshot!;
      final saved = widget.section == PersonalSection.saved;
      final records = data.records.values.toList()
        ..sort((a, b) => b.saveTime.compareTo(a.saveTime));
      final fav = data.favorites.values.toList()
        ..sort((a, b) => b.saveTime.compareTo(a.saveTime));
      final p = PlayerPalette.of(context);
      return Scaffold(
        backgroundColor: p.background,
        body: SafeArea(
          child: DawnPage(
            title: saved ? '收藏夹' : '观看记录',
            back: true,
            action: IconButton(
              tooltip: '管理资料库',
              icon: const Icon(Icons.more_horiz),
              onPressed: () => Navigator.push(
                context,
                MaterialPageRoute<void>(
                  builder: (ctx) => PersonalDataPage(
                    controller: controller,
                    playbackLauncher: widget.playbackLauncher,
                    onLive: (item) {
                      Navigator.pop(ctx);
                      widget.onLive?.call(item);
                    },
                    onSearch: (title) {
                      Navigator.pop(ctx);
                      widget.onSearch?.call(title);
                    },
                  ),
                ),
              ),
            ),
            children: [
              DawnGrid([
                if (saved)
                  for (final e in fav.where(
                    (f) => f.origin == FavoriteOrigin.vod,
                  ))
                    DawnPoster(
                      title: e.title,
                      url: e.cover,
                      caption:
                          widget.discovery
                              ?.matchMetadata(e.title, e.year)
                              ?.caption ??
                          '${e.year} · ${e.sourceName}',
                      tap: () => widget.play(
                        context,
                        e.key,
                        e.title,
                        e.cover,
                        e.sourceName,
                        e.year,
                        e.searchTitle,
                      ),
                    )
                else
                  for (final e in records)
                    DawnPoster(
                      title: e.title,
                      url: e.cover,
                      caption: '第 ${e.index} 集 · 已看 ${e.playTime ~/ 60} 分钟',
                      progress: e.totalTime > 0
                          ? e.playTime / e.totalTime
                          : null,
                      tap: () => widget.play(
                        context,
                        e.key,
                        e.title,
                        e.cover,
                        e.sourceName,
                        e.year,
                        e.searchTitle,
                        e.index,
                      ),
                    ),
              ]),
              if (saved) ...[
                const DawnSection('收藏的频道'),
                for (final e in fav.where(
                  (f) => f.origin == FavoriteOrigin.live,
                ))
                  ListenableBuilder(
                    listenable: widget.live ?? controller,
                    builder: (context, _) {
                      final live = widget.live;
                      final ch = live?.channels
                          .where(
                            (v) =>
                                'live:${resourceKey(live.selectedSource ?? '', v.id)}' ==
                                e.key,
                          )
                          .firstOrNull;
                      final active =
                          ch != null && live?.currentChannel?.id == ch.id;
                      return ListTile(
                        contentPadding: EdgeInsets.zero,
                        selected: active,
                        selectedTileColor: p.soft,
                        selectedColor: p.accent,
                        leading: ch == null
                            ? ChannelLogo.url(e.cover)
                            : ChannelLogo(ch),
                        title: Text(
                          e.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        subtitle: Text(
                          active
                              ? live?.nowProgram?.title ?? e.sourceName
                              : e.sourceName,
                        ),
                        onTap: () => widget.onLive?.call(e),
                        trailing: Icon(
                          active ? Icons.equalizer : Icons.play_circle_outline,
                        ),
                      );
                    },
                  ),
              ] else if (data.history.isNotEmpty) ...[
                const DawnSection('最近搜索'),
                Wrap(
                  spacing: 8,
                  children: [
                    for (final term in data.history.take(10))
                      VodPill(term, () => widget.onSearch?.call(term)),
                  ],
                ),
              ],
              if (saved ? fav.isEmpty : records.isEmpty)
                Text(saved ? '暂无收藏' : '暂无观看记录'),
            ],
          ),
        ),
      );
    }
    return Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: !widget.embedded,
        title: Text(widget.embedded ? '本地资料库' : '我的资料库'),
        actions: controller.api == null
            ? null
            : [
                IconButton(
                  key: const ValueKey<String>('personal-replay-button'),
                  tooltip: '同步待写入',
                  onPressed: controller.isBusy
                      ? null
                      : () =>
                            controller.replayPending(resolve: _chooseProgress),
                  icon: const Icon(Icons.cloud_upload_outlined),
                ),
                IconButton(
                  key: const ValueKey<String>('personal-sync-button'),
                  tooltip: '从服务器同步',
                  onPressed: controller.isBusy || controller.pending.isNotEmpty
                      ? null
                      : controller.syncFromServer,
                  icon: const Icon(Icons.sync_rounded),
                ),
              ],
      ),
      body: Column(
        children: [
          if (controller.message != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
              child: Text(
                controller.message!,
                style: Theme.of(context).textTheme.bodyMedium,
              ),
            ),
          Expanded(
            child: Padding(
              padding: EdgeInsets.symmetric(
                horizontal: ResponsiveLayout.gutter(
                  MediaQuery.sizeOf(context).width,
                ),
              ),
              child: _buildBody(context, controller),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildBody(BuildContext context, PersonalController controller) {
    if (controller.loadError != null) {
      return AppErrorView(
        message: controller.loadError!,
        onRetry: controller.restore,
        retryLabel: '重新读取',
      );
    }
    final snapshot = controller.snapshot;
    if (snapshot == null && !controller.loaded) {
      return const AppLoadingView(label: '正在读取本地资料…');
    }
    final data = snapshot ?? const PersonalSnapshot();
    return DefaultTabController(
      length: 4,
      child: Column(
        children: [
          const TabBar(
            isScrollable: true,
            tabs: [
              Tab(text: '观看记录'),
              Tab(text: '点播收藏'),
              Tab(text: '直播收藏'),
              Tab(text: '搜索历史'),
            ],
          ),
          Expanded(
            child: TabBarView(
              children: [
                _RecordList(
                  controller: controller,
                  snapshot: data,
                  page: widget,
                ),
                _FavoriteList(
                  controller: controller,
                  snapshot: data,
                  page: widget,
                  origin: FavoriteOrigin.vod,
                ),
                _FavoriteList(
                  controller: controller,
                  snapshot: data,
                  page: widget,
                  origin: FavoriteOrigin.live,
                ),
                SearchHistoryView(
                  controller: controller,
                  onSearch: widget.onSearch,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _RecordList extends StatelessWidget {
  const _RecordList({
    required this.controller,
    required this.page,
    required this.snapshot,
  });

  final PersonalController controller;
  final PersonalDataPage page;
  final PersonalSnapshot snapshot;

  @override
  Widget build(BuildContext context) => Column(
    children: [
      Align(
        alignment: Alignment.centerRight,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: OutlinedButton.icon(
            key: const ValueKey<String>('personal-clear-records-button'),
            onPressed: controller.isBusy || snapshot.records.isEmpty
                ? null
                : controller.clearRecords,
            icon: const Icon(Icons.delete_sweep_outlined),
            label: const Text('清空观看记录'),
          ),
        ),
      ),
      Expanded(
        child: snapshot.records.isEmpty
            ? const AppEmptyView(title: '暂无观看记录', icon: Icons.history_rounded)
            : ListView.builder(
                itemCount: snapshot.records.length,
                itemBuilder: (context, index) {
                  final entry = snapshot.records.values.toList()[index];
                  return ListTile(
                    onTap: page.playbackLauncher == null
                        ? null
                        : () => page.play(
                            context,
                            entry.key,
                            entry.title,
                            entry.cover,
                            entry.sourceName,
                            entry.year,
                            entry.searchTitle,
                            entry.index,
                          ),
                    leading: ClipRRect(
                      borderRadius: BorderRadius.circular(8),
                      child: Image.asset(
                        'assets/scenes/${const ['coast', 'snow', 'train', 'island'][index % 4]}.png',
                        width: 72,
                        height: 46,
                        fit: BoxFit.cover,
                      ),
                    ),
                    title: Text(entry.title),
                    subtitle: Text('${entry.sourceName} · 第 ${entry.index} 集'),
                    trailing: IconButton(
                      tooltip: '删除',
                      onPressed: () => controller.deleteRecord(entry.key),
                      icon: const Icon(Icons.close_rounded),
                    ),
                  );
                },
              ),
      ),
    ],
  );
}

class _FavoriteList extends StatelessWidget {
  const _FavoriteList({
    required this.controller,
    required this.page,
    required this.snapshot,
    required this.origin,
  });

  final PersonalController controller;
  final PersonalDataPage page;
  final PersonalSnapshot snapshot;
  final FavoriteOrigin origin;

  @override
  Widget build(BuildContext context) {
    final entries = snapshot.favorites.values
        .where((item) => item.origin == origin)
        .toList();
    return Column(
      children: [
        Align(
          alignment: Alignment.centerRight,
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: OutlinedButton.icon(
              key: ValueKey<String>(
                origin == FavoriteOrigin.vod
                    ? 'personal-clear-vod-button'
                    : 'personal-clear-live-button',
              ),
              onPressed: controller.isBusy || entries.isEmpty
                  ? null
                  : () => controller.clearFavorites(origin),
              icon: const Icon(Icons.delete_sweep_outlined),
              label: Text('清空${origin.label}收藏'),
            ),
          ),
        ),
        Expanded(
          child: entries.isEmpty
              ? AppEmptyView(
                  title: '暂无${origin.label}收藏',
                  icon: Icons.bookmark_border_rounded,
                )
              : ListView.builder(
                  itemCount: entries.length,
                  itemBuilder: (context, index) {
                    final entry = entries[index];
                    return ListTile(
                      onTap: () => origin == FavoriteOrigin.vod
                          ? page.play(
                              context,
                              entry.key,
                              entry.title,
                              entry.cover,
                              entry.sourceName,
                              entry.year,
                              entry.searchTitle,
                            )
                          : page.onLive?.call(entry),
                      leading: Icon(
                        origin == FavoriteOrigin.live
                            ? Icons.live_tv
                            : Icons.movie_outlined,
                      ),
                      title: Text(entry.title),
                      subtitle: Text(entry.sourceName),
                      trailing: IconButton(
                        tooltip: '取消收藏',
                        onPressed: () => controller.removeFavorite(entry.key),
                        icon: const Icon(Icons.bookmark_remove_outlined),
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }
}

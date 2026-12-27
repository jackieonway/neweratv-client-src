import '../../../core/navigation/tv_navigation.dart';

import 'package:flutter/material.dart';

import '../../../core/theme/player_v2.dart';
import '../../../core/widgets/player_sheet.dart';
import '../../profile/data/personal_models.dart';
import '../data/live_models.dart';
import '../domain/live_controller.dart';

class LiveLobby extends StatefulWidget {
  const LiveLobby({
    super.key,
    required this.controller,
    this.lastId,
    required this.onTune,
  });
  final String? lastId;
  final LiveController controller;
  final void Function(LiveChannelEntry, String?) onTune;
  @override
  State<LiveLobby> createState() => _LiveLobbyState();
}

class _LiveLobbyState extends State<LiveLobby> {
  String? group;
  bool favorites = false;
  final scroll = ScrollController();
  final _lastFocus = FocusNode(debugLabel: "tv-last-channel");
  @override
  void initState() {
    super.initState();
    if (widget.lastId != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && TvNavigation.enabled(context)) {
          locate(MediaQuery.orientationOf(context) == Orientation.landscape);
        }
      });
    }
  }

  @override
  void dispose() {
    _lastFocus.dispose();
    scroll.dispose();
    super.dispose();
  }

  static const savedGroup = '\u0000saved';
  void locate(bool wide) {
    filter(null);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !scroll.hasClients) return;
      final index = widget.controller.channels.indexWhere(
        (c) => c.id == widget.lastId,
      );
      if (index < 0) return;
      final pos = scroll.position;
      scroll.jumpTo(
        ((index ~/ (wide ? 5 : 2)) * 130 + 213 - pos.viewportDimension / 2)
            .clamp(0.0, pos.maxScrollExtent),
      );
      if (TvNavigation.enabled(context)) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted &&
              _lastFocus.context != null &&
              ModalRoute.isCurrentOf(context) == true) {
            _lastFocus.requestFocus();
          }
        });
      }
    });
  }

  void filter(String? value, {bool saved = false}) {
    setState(() {
      group = value;
      favorites = saved;
    });
    if (scroll.hasClients) scroll.jumpTo(0);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([widget.controller.personal]),
    builder: (context, _) {
      final c = widget.controller, p = PlayerPalette.of(context);
      final wide = MediaQuery.orientationOf(context) == Orientation.landscape;
      final source = c.sources
          .where((s) => s.key == c.selectedSource)
          .firstOrNull;
      bool saved(LiveChannelEntry ch) =>
          c.personal?.snapshot?.favorites.containsKey(
            'live:${resourceKey(c.selectedSource ?? '', ch.id)}',
          ) ??
          false;
      final channels = c.channels.indexed
          .where(
            (pair) => favorites
                ? saved(pair.$2)
                : group == null || pair.$2.groupKey == group,
          )
          .toList();
      final label = favorites ? '收藏' : group ?? '全部';
      final info = TextStyle(
        color: p.muted,
        fontSize: 12,
        height: 14 / 12,
        letterSpacing: 0,
      );
      return ColoredBox(
        color: p.background,
        child: CustomScrollView(
          controller: scroll,
          slivers: [
            SliverToBoxAdapter(
              child: PlayerHeading(
                '电视直播',
                action: IconButton(
                  tooltip: '我的收藏',
                  onPressed: () => filter(null, saved: !favorites),
                  icon: FavoriteMark(selected: favorites),
                ),
              ),
            ),
            SliverPadding(
              padding: EdgeInsets.symmetric(horizontal: wide ? 28 : 18),
              sliver: SliverToBoxAdapter(
                child: Column(
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Row(
                            children: [
                              Flexible(
                                child: LivePicker(
                                  id: 'source',
                                  label: source?.name ?? '选择来源',
                                  items: {
                                    for (final s in c.sources) s.key: s.name,
                                  },
                                  selected: c.selectedSource,
                                  choose: (v) {
                                    if (v != c.selectedSource) {
                                      filter(null);
                                      c.selectSource(v);
                                    }
                                  },
                                ),
                              ),
                              const SizedBox(width: 8),
                              Flexible(
                                child: LivePicker(
                                  id: 'group',
                                  label: label == '全部' ? '全部分组' : label,
                                  items: {
                                    '': '全部分组',
                                    for (final g in c.groups.keys) g: g,
                                    savedGroup: '收藏',
                                  },
                                  selected: favorites
                                      ? savedGroup
                                      : group ?? '',
                                  choose: (v) => filter(
                                    v.isEmpty || v == savedGroup ? null : v,
                                    saved: v == savedGroup,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),

                        IconButton(
                          tooltip: '刷新',
                          style: IconButton.styleFrom(
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          ),
                          color: p.ink,
                          iconSize: 22,
                          constraints: const BoxConstraints.tightFor(
                            width: 44,
                            height: 44,
                          ),
                          onPressed: c.loadSources,
                          icon: CustomPaint(
                            size: const Size.square(22),
                            painter: _Refresh(p.ink),
                          ),
                        ),
                        IconButton(
                          tooltip: '定位当前频道',
                          style: IconButton.styleFrom(
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          ),
                          color: p.ink,
                          iconSize: 22,
                          constraints: const BoxConstraints.tightFor(
                            width: 44,
                            height: 44,
                          ),
                          onPressed: () => locate(wide),
                          icon: const Icon(
                            Icons.my_location_outlined,
                            size: 20,
                          ),
                        ),
                      ],
                    ),
                    Padding(
                      padding: const EdgeInsets.only(top: 10, bottom: 14),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Expanded(
                            child: Text(
                              '$label频道',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: info,
                            ),
                          ),
                          Text('按频道顺序', style: info),
                        ],
                      ),
                    ),
                    if (channels.isEmpty)
                      Text(favorites ? '暂无收藏' : '该来源暂无频道', style: info),
                  ],
                ),
              ),
            ),
            SliverPadding(
              padding: EdgeInsets.fromLTRB(
                wide ? 28 : 18,
                0,
                wide ? 28 : 18,
                20,
              ),
              sliver: SliverGrid.builder(
                itemCount: channels.length,
                findChildIndexCallback: (key) {
                  final i = channels.indexWhere(
                    (v) => ValueKey(v.$2.id) == key,
                  );
                  return i < 0 ? null : i;
                },
                gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: wide ? 5 : 2,
                  mainAxisExtent: 116,
                  crossAxisSpacing: 14,
                  mainAxisSpacing: 14,
                ),
                itemBuilder: (context, index) {
                  final (i, ch) = channels[index];
                  final favorite = saved(ch);
                  return Semantics(
                    key: ValueKey(ch.id),
                    selected: favorite,
                    button: true,
                    child: Material(
                      color: p.surface,
                      borderRadius: BorderRadius.circular(15),
                      clipBehavior: Clip.antiAlias,
                      child: InkWell(
                        key: ValueKey('live-channel-${ch.id}'),
                        focusNode:
                            TvNavigation.enabled(context) &&
                                ch.id == widget.lastId
                            ? _lastFocus
                            : null,
                        onTap: () =>
                            widget.onTune(ch, favorites ? savedGroup : group),
                        child: Stack(
                          children: [
                            Positioned.fill(
                              child: Ink(
                                decoration: BoxDecoration(
                                  gradient: LinearGradient(
                                    begin: Alignment.topLeft,
                                    end: Alignment.bottomRight,
                                    colors: [
                                      p.surface,
                                      Color.alphaBlend(
                                        const Color(0x0a858999),
                                        p.surface,
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                            Positioned(
                              left: 12,
                              top: 10,
                              child: Text(
                                '${i + 1}'.padLeft(2, '0'),
                                style: info.copyWith(fontSize: 10),
                              ),
                            ),
                            Positioned(
                              right: 13,
                              top: 13,
                              child: favorite
                                  ? Icon(
                                      Icons.favorite,
                                      size: 14,
                                      color: p.accent,
                                    )
                                  : const DecoratedBox(
                                      decoration: BoxDecoration(
                                        color: Color(0xff58d7ac),
                                        shape: BoxShape.circle,
                                        boxShadow: [
                                          BoxShadow(
                                            color: Color(0x2058d7ac),
                                            spreadRadius: 3,
                                          ),
                                        ],
                                      ),
                                      child: SizedBox.square(dimension: 6),
                                    ),
                            ),
                            Center(
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  ChannelLogo(ch),
                                  const SizedBox(height: 10),
                                  Padding(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 8,
                                    ),
                                    child: Text(
                                      ch.name,
                                      style: TextStyle(
                                        color: p.ink,
                                        fontSize: 14,
                                        fontWeight: FontWeight.w500,
                                        letterSpacing: 0,
                                      ),
                                      overflow: TextOverflow.ellipsis,
                                      maxLines: 1,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      );
    },
  );
}

class ChannelLogo extends StatelessWidget {
  ChannelLogo(LiveChannelEntry channel, {Key? key, bool fallbackName = false})
    : this.url(
        channel.logo,
        key: key,
        name: fallbackName ? channel.name : null,
      );
  const ChannelLogo.url(this.url, {super.key, this.name});
  final String url;
  final String? name;
  @override
  Widget build(BuildContext context) {
    final placeholder = name != null
        ? Center(
            child: Text(
              name!,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: PlayerPalette.of(context).ink,
                fontWeight: FontWeight.bold,
              ),
            ),
          )
        : Image.asset(
            'assets/brand/dawn-mark.png',
            fit: BoxFit.contain,
            excludeFromSemantics: true,
          );
    final uri = Uri.tryParse(url);
    return SizedBox(
      width: 80,
      height: 26,
      child: uri != null && uri.scheme == 'https' && uri.host.isNotEmpty
          ? Image.network(
              url,
              fit: BoxFit.contain,
              errorBuilder: (_, _, _) => placeholder,
            )
          : placeholder,
    );
  }
}

class LivePicker extends StatelessWidget {
  final bool compact;
  const LivePicker({
    this.compact = false,
    super.key,
    required this.id,
    required this.label,
    required this.items,
    required this.selected,
    required this.choose,
  });
  final String id, label;
  final Map<String, String> items;
  final String? selected;
  final ValueChanged<String> choose;
  @override
  Widget build(BuildContext context) {
    final p = PlayerPalette.of(context);
    return InkWell(
      key: ValueKey('live-$id-picker'),
      onTap: () async {
        final result = await showPlayerSheet<String>(
          context,
          id == 'group' ? '频道分组' : '直播来源',
          Builder(
            builder: (sheet) => Column(
              children: [
                for (final e in items.entries)
                  InkWell(
                    key: id == 'group'
                        ? ValueKey<(String, String?)>(('live-group', e.key))
                        : ValueKey('live-source-${e.key}'),
                    onTap: () => Navigator.pop(sheet, e.key),
                    child: Container(
                      constraints: const BoxConstraints(minHeight: 57),
                      decoration: BoxDecoration(
                        color: e.key == selected ? p.soft : null,
                        borderRadius: BorderRadius.circular(9),
                        border: Border(bottom: BorderSide(color: p.line)),
                      ),
                      padding: EdgeInsets.symmetric(
                        horizontal: e.key == selected ? 10 : 0,
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              e.value,
                              style: TextStyle(
                                color: e.key == selected ? p.accent : p.ink,
                              ),
                            ),
                          ),
                          if (e.key == selected)
                            Icon(Icons.check, color: p.accent, size: 18),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          ),
        );
        if (context.mounted && result != null) choose(result);
      },
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 3),
        child: Container(
          height: 38,
          padding: EdgeInsets.symmetric(horizontal: compact ? 4 : 14),
          decoration: BoxDecoration(
            color: p.surface,
            borderRadius: BorderRadius.circular(30),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(
                child: Text(
                  label,
                  overflow: TextOverflow.ellipsis,
                  maxLines: 1,
                  style: TextStyle(
                    color: p.ink,
                    fontSize: 13,
                    letterSpacing: 0,
                  ),
                ),
              ),
              SizedBox(width: compact ? 1 : 7),
              Icon(
                Icons.keyboard_arrow_down,
                color: p.ink,
                size: compact ? 14 : 18,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Refresh extends CustomPainter {
  const _Refresh(this.color);
  final Color color;
  @override
  void paint(Canvas c, Size size) {
    final pen = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.65
      ..strokeJoin = StrokeJoin.round
      ..strokeCap = StrokeCap.round
      ..color = color;
    for (var i = 0; i < 2; i++) {
      c.drawPath(
        Path()
          ..moveTo(2, 9)
          ..cubicTo(4, 1, 13, 0, 18, 6)
          ..lineTo(20, 9)
          ..moveTo(20, 4)
          ..lineTo(20, 9)
          ..lineTo(15, 9),
        pen,
      );
      c.translate(22, 22);
      c.scale(-1, -1);
    }
  }

  @override
  bool shouldRepaint(_Refresh old) => old.color != color;
}

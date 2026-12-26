import 'package:neweratv/core/widgets/player_sheet.dart';
import 'package:flutter/material.dart';

import '../theme/player_v2.dart';

bool widePage(BuildContext context) =>
    MediaQuery.orientationOf(context) == Orientation.landscape;

class DawnPage extends StatelessWidget {
  const DawnPage({
    super.key,
    required this.title,
    required this.children,
    this.back = false,
    this.action,
    this.narrow = true,
    this.scroll,
  });
  final String title;
  final List<Widget> children;
  final bool back, narrow;
  final Widget? action;
  final ScrollController? scroll;
  @override
  Widget build(BuildContext context) {
    final p = PlayerPalette.of(context);
    final wide = widePage(context);
    final edge = wide ? 28.0 : 18.0;
    return Material(
      color: p.background,
      child: SingleChildScrollView(
        controller: scroll,
        child: Column(
          children: [
            Padding(
              padding: EdgeInsets.fromLTRB(
                edge - (back ? 10 : 0),
                wide ? 19 : 16,
                edge,
                wide ? 19 : 9,
              ),
              child: Row(
                children: [
                  if (back)
                    SizedBox.square(
                      dimension: 44,
                      child: IconButton(
                        tooltip: '返回',
                        onPressed: () => Navigator.maybePop(context),
                        icon: Icon(Icons.chevron_left, color: p.ink),
                      ),
                    ),
                  Expanded(
                    child: Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: p.ink,
                        fontSize: 25,
                        fontWeight: FontWeight.bold,
                        height: 1.4,
                      ),
                    ),
                  ),
                  ?action,
                ],
              ),
            ),
            Center(
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  maxWidth: narrow ? 650 : double.infinity,
                ),
                child: Padding(
                  padding: EdgeInsets.fromLTRB(edge, 0, edge, 28),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: children,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class DawnSection extends StatelessWidget {
  const DawnSection(this.title, {super.key, this.action});
  final String title;
  final Widget? action;
  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.only(
      top: action == null ? 22 : 13,
      bottom: action == null ? 14 : 5,
    ),
    child: Row(
      children: [
        Expanded(
          child: Text(
            title,
            style: TextStyle(
              fontSize: 19,
              fontWeight: FontWeight.bold,
              color: PlayerPalette.of(context).ink,
            ),
          ),
        ),
        ?action,
      ],
    ),
  );
}

class DawnBox extends StatelessWidget {
  const DawnBox(this.rows, {super.key});
  final List<Widget> rows;
  @override
  Widget build(BuildContext context) {
    final p = PlayerPalette.of(context);
    return Material(
      color: p.surface,
      borderRadius: BorderRadius.circular(15),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14),
        child: Column(
          children: [
            for (final (i, row) in rows.indexed) ...[
              if (i != 0) Divider(height: 1, color: p.line),
              row,
            ],
          ],
        ),
      ),
    );
  }
}

class DawnRow extends StatelessWidget {
  const DawnRow(
    this.title, {
    super.key,
    this.subtitle,
    this.tap,
    this.trailing,
  });
  final String title;
  final String? subtitle;
  final VoidCallback? tap;
  final Widget? trailing;
  @override
  Widget build(BuildContext context) {
    final p = PlayerPalette.of(context);
    return InkWell(
      onTap: tap,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 56),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: TextStyle(color: p.ink, fontSize: 14)),
                  if (subtitle != null)
                    Text(
                      subtitle!,
                      style: TextStyle(fontSize: 12, color: p.muted),
                    ),
                ],
              ),
            ),
            trailing ?? Icon(Icons.chevron_right, color: p.muted, size: 18),
          ],
        ),
      ),
    );
  }
}

ButtonStyle dawnAction() => FilledButton.styleFrom(
  shape: const StadiumBorder(),
  backgroundBuilder: (context, states, child) => DecoratedBox(
    decoration: BoxDecoration(
      borderRadius: BorderRadius.circular(40),
      gradient: states.contains(WidgetState.disabled)
          ? null
          : const LinearGradient(
              colors: [Color(0xffffbb75), Color(0xffff934b)],
            ),
    ),
    child: child,
  ),
  minimumSize: const Size(88, 44),
  backgroundColor: const Color(0xffffa35a),
  foregroundColor: const Color(0xff251304),
);

Future<bool> confirmAction(
  BuildContext context,
  String title,
  String message,
  String action,
) async =>
    await showPlayerSheet<bool>(
      context,
      title,
      Builder(
        builder: (sheet) => Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: double.infinity,
              child: Text(
                message,
                style: TextStyle(
                  color: PlayerPalette.of(sheet).muted,
                  height: 1.6,
                ),
              ),
            ),
            const SizedBox(height: 16),
            Wrap(
              spacing: 12,
              children: [
                FilledButton(
                  style: dawnAction(),
                  onPressed: () => Navigator.pop(sheet, true),
                  child: Text(action),
                ),
                TextButton(
                  onPressed: () => Navigator.pop(sheet, false),
                  child: const Text('取消'),
                ),
              ],
            ),
          ],
        ),
      ),
    ) ??
    false;

Widget dawnSwitch({
  Key? controlKey,
  required bool value,
  required ValueChanged<bool>? onChanged,
}) => SizedBox(
  width: 48,
  height: 48,
  child: Transform.scale(
    scale: .85,
    transformHitTests: false,
    child: Switch(
      key: controlKey,
      value: value,
      onChanged: onChanged,
      activeTrackColor: const Color(0xffff9e4a),
      inactiveTrackColor: const Color(0xff626772),
      inactiveThumbColor: Colors.white,
      activeThumbColor: Colors.white,
      trackOutlineColor: const WidgetStatePropertyAll(Colors.transparent),
    ),
  ),
);

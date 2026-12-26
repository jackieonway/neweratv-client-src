import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// 仅在电视入口启用。焦点环绘制在导航器上方，不改变控件的尺寸和命中区。
class TvNavigation extends StatefulWidget {
  const TvNavigation({super.key, required this.child});
  final Widget child;

  static bool enabled(BuildContext context) =>
      context.findAncestorStateOfType<_TvNavigationState>() != null;

  @override
  State<TvNavigation> createState() => _TvNavigationState();
}

final _direction = {
  LogicalKeyboardKey.arrowDown: TraversalDirection.down,
  LogicalKeyboardKey.arrowUp: TraversalDirection.up,
  LogicalKeyboardKey.arrowLeft: TraversalDirection.left,
  LogicalKeyboardKey.arrowRight: TraversalDirection.right,
};
final _confirm = {
  LogicalKeyboardKey.select,
  LogicalKeyboardKey.enter,
  LogicalKeyboardKey.numpadEnter,
  LogicalKeyboardKey.gameButtonA,
};

class _TvNavigationState extends State<TvNavigation> {
  final _ring = ValueNotifier<Rect?>(null);
  final _canvas = GlobalKey();
  bool _queued = false;

  @override
  void initState() {
    super.initState();
    FocusManager.instance
      ..addListener(_schedule)
      ..addEarlyKeyEventHandler(_key);
    _schedule();
  }

  @override
  void dispose() {
    FocusManager.instance
      ..removeListener(_schedule)
      ..removeEarlyKeyEventHandler(_key);
    _ring.dispose();
    super.dispose();
  }

  void _schedule() {
    if (_queued || !mounted) return;
    _queued = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _queued = false;
      if (!mounted) return;
      final node = primaryFocus;
      final box = _canvas.currentContext?.findRenderObject();
      final target = node?.context?.findRenderObject();
      if (node is FocusScopeNode ||
          box is! RenderBox ||
          target is! RenderBox ||
          !target.attached ||
          !target.hasSize ||
          !box.hasSize ||
          node?.context?.findAncestorStateOfType<_TvControlsState>()?._hidden ==
              true) {
        _ring.value = null;
        return;
      }
      final rect = MatrixUtils.transformRect(
        target.getTransformTo(box),
        target.paintBounds,
      );
      _ring.value = rect.isFinite && !rect.isEmpty ? rect : null;
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  KeyEventResult _key(KeyEvent event) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    if (event is KeyRepeatEvent && _confirm.contains(key)) {
      return KeyEventResult.handled;
    }
    final node = primaryFocus;
    if (node == null) return KeyEventResult.ignored;
    if (node.context?.findAncestorStateOfType<_TvControlsState>()?._hidden ==
        true) {
      return KeyEventResult.ignored;
    }
    if (node is FocusScopeNode &&
        (_direction.containsKey(key) || _confirm.contains(key))) {
      node.nextFocus();
      return KeyEventResult.handled;
    }
    final input = node.context?.findAncestorStateOfType<EditableTextState>();
    if (input != null) {
      if (key == LogicalKeyboardKey.select ||
          key == LogicalKeyboardKey.gameButtonA) {
        input.requestKeyboard();
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.arrowDown ||
          key == LogicalKeyboardKey.arrowUp) {
        if (node.focusInDirection(_direction[key]!)) {
          unawaited(
            SystemChannels.textInput.invokeMethod<void>('TextInput.hide'),
          );
          return KeyEventResult.handled;
        }
      }
    }
    _schedule();
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    _schedule();
    final media = MediaQuery.of(context);
    final inset = EdgeInsets.symmetric(
      horizontal: media.size.width * .035,
      vertical: media.size.height * .035,
    );
    return ColoredBox(
      color: Colors.black,
      child: Padding(
        padding: inset,
        child: MediaQuery(
          data: media.copyWith(
            size: inset.deflateSize(media.size),
            navigationMode: NavigationMode.directional,
          ),
          child: NotificationListener<ScrollNotification>(
            onNotification: (n) {
              _schedule();
              return false;
            },
            child: CustomPaint(
              key: _canvas,
              foregroundPainter: _Ring(_ring),
              child: Shortcuts(
                shortcuts: const {
                  SingleActivator(LogicalKeyboardKey.gameButtonA):
                      ActivateIntent(),
                  SingleActivator(LogicalKeyboardKey.gameButtonB):
                      DismissIntent(),
                },
                child: widget.child,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Ring extends CustomPainter {
  _Ring(this.rect) : super(repaint: rect);
  final ValueNotifier<Rect?> rect;
  @override
  void paint(Canvas canvas, Size size) {
    final r = rect.value;
    if (r == null || !r.overlaps(Offset.zero & size)) return;
    final shape = RRect.fromRectAndRadius(
      r.inflate(2),
      const Radius.circular(10),
    );
    final pen = Paint()..style = PaintingStyle.stroke;
    canvas.drawRRect(
      shape,
      pen
        ..strokeWidth = 6
        ..color = Colors.black,
    );
    canvas.drawRRect(
      shape,
      pen
        ..strokeWidth = 3
        ..color = const Color(0xffffbe69),
    );
  }

  @override
  bool shouldRepaint(_Ring oldDelegate) => oldDelegate.rect != rect;
}

/// 一个播放区域对应一个按键处理器。弹层、其他路由和锁屏不抢按键。
class TvControls extends StatefulWidget {
  const TvControls({
    super.key,
    required this.child,
    required this.playing,
    required this.toggle,
    this.step,
    this.seek,
    this.blocked = false,
  });
  final Widget child;
  final bool playing, blocked;
  final VoidCallback toggle;
  final ValueChanged<int>? step, seek;
  @override
  State<TvControls> createState() => _TvControlsState();
}

class _TvControlsState extends State<TvControls> {
  Timer? _timer;
  bool _hidden = false;
  late final bool _tv;
  final _focus = FocusNode(debugLabel: 'tv-controls', skipTraversal: true);
  @override
  void initState() {
    super.initState();
    _tv = TvNavigation.enabled(context);
    if (_tv) {
      FocusManager.instance.addEarlyKeyEventHandler(_key);
      _arm();
    }
  }

  @override
  void didUpdateWidget(TvControls oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_tv &&
        (oldWidget.blocked != widget.blocked ||
            oldWidget.playing != widget.playing)) {
      _hidden = false;
      _arm();
    }
  }

  void _arm() {
    _timer?.cancel();
    if (widget.playing && !widget.blocked) {
      _timer = Timer(const Duration(seconds: 6), () {
        if (mounted &&
            _focus.hasFocus &&
            ModalRoute.isCurrentOf(context) == true) {
          setState(() => _hidden = true);
          context.findAncestorStateOfType<_TvNavigationState>()?._schedule();
        }
      });
    }
  }

  KeyEventResult _key(KeyEvent e) {
    if (!mounted ||
        widget.blocked ||
        e is KeyUpEvent ||
        ModalRoute.isCurrentOf(context) != true) {
      return KeyEventResult.ignored;
    }
    final k = e.logicalKey;
    final action = switch (k) {
      LogicalKeyboardKey.mediaPlayPause => widget.toggle,
      LogicalKeyboardKey.mediaPlay => widget.playing ? null : widget.toggle,
      LogicalKeyboardKey.mediaPause => widget.playing ? widget.toggle : null,
      LogicalKeyboardKey.channelUp || LogicalKeyboardKey.mediaTrackNext =>
        widget.step == null ? null : () => widget.step!(1),
      LogicalKeyboardKey.channelDown || LogicalKeyboardKey.mediaTrackPrevious =>
        widget.step == null ? null : () => widget.step!(-1),
      LogicalKeyboardKey.mediaFastForward =>
        widget.seek == null ? null : () => widget.seek!(10),
      LogicalKeyboardKey.mediaRewind =>
        widget.seek == null ? null : () => widget.seek!(-10),
      _ => null,
    };
    if (action == null && !_direction.containsKey(k) && !_confirm.contains(k)) {
      return KeyEventResult.ignored;
    }
    _arm();
    if (_hidden) {
      setState(() => _hidden = false);
      context.findAncestorStateOfType<_TvNavigationState>()?._schedule();
      return KeyEventResult.handled;
    }
    if (action == null) return KeyEventResult.ignored;
    if (e is KeyDownEvent) action();
    return KeyEventResult.handled;
  }

  @override
  void dispose() {
    _timer?.cancel();
    if (_tv) FocusManager.instance.removeEarlyKeyEventHandler(_key);
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _tv
      ? Focus(
          focusNode: _focus,
          onFocusChange: (has) {
            if (has) _arm();
          },
          child: Opacity(opacity: _hidden ? 0 : 1, child: widget.child),
        )
      : widget.child;
}

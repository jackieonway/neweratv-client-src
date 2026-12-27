import 'package:flutter/material.dart';

/// 系统音量使用设备实际档位，播放器音量使用 0 到 1 的连续值。
class VolumePopup extends StatefulWidget {
  const VolumePopup({super.key, required this.initial, required this.write});
  final double initial;
  final Future<double?> Function(double) write;

  @override
  State<VolumePopup> createState() => _VolumePopupState();
}

class _VolumePopupState extends State<VolumePopup> {
  late double _level = widget.initial;
  bool _writing = false;
  bool _failed = false;
  double? _pending;

  Future<void> _change(double value) async {
    setState(() {
      _level = value;
      _failed = false;
    });
    _pending = value;
    if (_writing) return;
    _writing = true;
    try {
      while (_pending != null) {
        final target = _pending!;
        _pending = null;
        final applied = await widget.write(target);
        if (mounted && _pending == null) {
          setState(() {
            _failed = applied == null;
            if (applied != null) _level = applied.clamp(0.0, 1.0);
          });
        }
      }
    } finally {
      _writing = false;
    }
  }

  @override
  Widget build(BuildContext context) => SafeArea(
    minimum: const EdgeInsets.all(12),
    child: Align(
      alignment: Alignment.centerRight,
      child: Material(
        color: const Color(0xed191c22),
        borderRadius: BorderRadius.circular(30),
        child: SizedBox(
          width: 64,
          height: 242,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 13),
            child: Column(
              children: [
                Text(
                  _failed ? '不可用' : '${(_level * 100).round()}%',
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                Expanded(
                  child: RotatedBox(
                    key: const ValueKey('fullscreen-volume'),
                    quarterTurns: 3,
                    child: Directionality(
                      textDirection: TextDirection.ltr,
                      child: Slider(
                        autofocus: true,
                        value: _level,
                        activeColor: const Color(0xffffa35a),
                        inactiveColor: Colors.white24,
                        semanticFormatterCallback: (value) =>
                            '音量 ${(value * 100).round()}%',
                        onChanged: _change,
                      ),
                    ),
                  ),
                ),
                Icon(
                  _level == 0
                      ? Icons.volume_off_rounded
                      : Icons.volume_up_rounded,
                  color: Colors.white,
                  size: 20,
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}

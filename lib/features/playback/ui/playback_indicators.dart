import 'package:flutter/material.dart';

class PlaybackLevelIndicator extends StatelessWidget {
  const PlaybackLevelIndicator({
    super.key,
    required this.brightness,
    required this.level,
    required this.unavailable,
  });

  final bool brightness, unavailable;
  final double? level;

  @override
  Widget build(BuildContext context) {
    final value = level;
    final label = brightness ? '亮度' : '音量';
    final text = unavailable
        ? '不可用'
        : value == null
        ? '…'
        : '${(value * 100).round()}%';
    final icon = brightness
        ? Icons.light_mode_rounded
        : value == 0
        ? Icons.volume_off_rounded
        : (value ?? 1) < .5
        ? Icons.volume_down_rounded
        : Icons.volume_up_rounded;
    return IgnorePointer(
      child: Align(
        alignment: brightness ? Alignment.centerLeft : Alignment.centerRight,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Container(
              width: 56,
              padding: const EdgeInsets.symmetric(vertical: 14),
              decoration: BoxDecoration(
                color: const Color(0xbf000000),
                borderRadius: BorderRadius.circular(28),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(icon, color: Colors.white, size: 24),
                  if (!unavailable) ...[
                    const SizedBox(height: 10),
                    RotatedBox(
                      quarterTurns: -1,
                      child: SizedBox(
                        width: 100,
                        child: LinearProgressIndicator(
                          value: value,
                          color: Colors.white,
                          backgroundColor: Colors.white30,
                          borderRadius: BorderRadius.circular(4),
                        ),
                      ),
                    ),
                  ],
                  const SizedBox(height: 8),
                  Text(
                    text,
                    semanticsLabel: '$label $text',
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 14,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class PlaybackSpeedIndicator extends StatelessWidget {
  const PlaybackSpeedIndicator({super.key});

  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: Align(
      alignment: Alignment.topCenter,
      child: Container(
        margin: const EdgeInsets.only(top: 12),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
        decoration: BoxDecoration(
          color: const Color(0xbf000000),
          borderRadius: BorderRadius.circular(24),
        ),
        child: const Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              '2×',
              semanticsLabel: '临时 2 倍速播放',
              style: TextStyle(
                color: Colors.white,
                fontSize: 20,
                fontWeight: FontWeight.bold,
              ),
            ),
            SizedBox(width: 6),
            Icon(Icons.fast_forward_rounded, color: Colors.white, size: 28),
          ],
        ),
      ),
    ),
  );
}

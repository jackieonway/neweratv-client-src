import 'package:flutter_test/flutter_test.dart';
import 'package:neweratv/features/playback/data/linux_media_adapter.dart';
import 'package:neweratv/features/playback/data/media_player_adapter.dart';

void main() {
  test('Linux 仅探测安全硬解器，保留软件回退', () {
    expect(LinuxMediaAdapter.videoConfiguration.hwdec, 'auto-safe');
    expect(
      LinuxMediaAdapter.videoConfiguration.enableHardwareAcceleration,
      isTrue,
    );
  });

  test('Linux 缺解码器有修复提示，媒体错误不回显原地址', () {
    const source = 'https://media.invalid/segment?token=private';
    final decode = LinuxMediaAdapter.failure('Unable to find decoder $source');
    expect(decode.kind, MediaFailureKind.decode);
    expect(decode.message, contains('FFmpeg'));
    final network = LinuxMediaAdapter.failure('Connection refused $source');
    expect(network.kind, MediaFailureKind.network);
    for (final failure in [decode, network]) {
      expect(failure.message, isNot(contains('private')));
    }
  });
}

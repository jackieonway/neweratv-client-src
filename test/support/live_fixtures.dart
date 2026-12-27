import 'dart:async';
import 'dart:convert';

import 'package:neweratv/core/network/api_transport.dart';
import 'package:neweratv/features/live/data/live_api.dart';

import 'fake_transport.dart';

Map<String, String> fixtureChannel(
  String name, {
  String id = '1',
  String group = '',
  String tvgId = '',
  String? url,
}) => {
  'id': id,
  'name': name,
  'url': url ?? 'https://example.invalid/$id.m3u8',
  'group': group,
  'tvgId': tvgId,
};

LiveApi liveApi({
  Map<String, String> sources = const {'main': '来源一'},
  required FutureOr<List<Map<String, String>>> Function(String source) channels,
}) => LiveApi(
  FakeTransport(
    handler: (req, _) async {
      final data = switch (req.url.path) {
        '/api/live/sources' => [
          for (final s in sources.entries)
            {
              'key': s.key,
              'name': s.value,
              'url': 'https://example.invalid/${s.key}',
            },
        ],
        '/api/live/channels' => await channels(
          req.url.queryParameters['source']!,
        ),
        '/api/live/epg' => {'programs': []},
        '/api/live/precheck' => null,
        _ => throw StateError('意外请求 ${req.url.path}'),
      };
      return ApiResponse(
        statusCode: 200,
        headers: const {},
        body: jsonEncode({'success': true, 'data': data, 'type': 'm3u8'}),
      );
    },
  ),
  Uri.parse('https://example.invalid'),
);

LiveApi previewChannels(List<String> names, {bool international = false}) =>
    liveApi(
      sources: const {'main': '中国频道', 'other': '备用'},
      channels: (source) => [
        for (final (i, n) in names.indexed)
          fixtureChannel(
            '${source == 'other' ? '备用' : ''}$n',
            id: '${i + 1}',
            group: n.startsWith('CCTV')
                ? '央视'
                : international
                ? (n == 'CGTN' ? '国际' : '卫视')
                : '其他',
            url: 'https://example.invalid/$i.m3u8',
          ),
      ],
    );

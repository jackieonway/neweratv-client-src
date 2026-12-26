/// 本地 M3U 直播列表解析（#EXTM3U / #EXTINF 属性约定）。
/// 本地模式不访问任何站点私有 `/api/*` 路径。
class ParsedLiveM3U {
  const ParsedLiveM3U(this.channels, this.epgUrl);

  final List<ParsedM3UChannel> channels;
  final String epgUrl;
}

class ParsedM3UChannel {
  const ParsedM3UChannel({
    required this.name,
    required this.url,
    required this.tvgId,
    required this.logo,
    required this.group,
  });

  final String name;
  final String url;
  final String tvgId;
  final String logo;
  final String group;
}

String _attribute(String line, String key) {
  final pattern = RegExp('$key="([^"]*)"', caseSensitive: false);
  final match = pattern.firstMatch(line);
  return match?.group(1) ?? '';
}

/// 解析 M3U 文本。无效条目（无名称或无 URL）跳过；重复 URL 去重。
ParsedLiveM3U parseLiveM3U(String body) {
  final channels = <ParsedM3UChannel>[];
  var epgUrl = '';
  String? pendingName;
  String pendingTvgId = '';
  String pendingLogo = '';
  String pendingGroup = '';
  final seenUrls = <String>{};

  for (final rawLine in body.split('\n')) {
    final line = rawLine.trim();
    if (line.isEmpty) continue;
    if (line.startsWith('#EXTM3U')) {
      epgUrl = _attribute(line, 'url-tvg');
      if (epgUrl.isEmpty) epgUrl = _attribute(line, 'x-tvg-url');
      continue;
    }
    if (line.startsWith('#EXTINF')) {
      final commaIndex = line.indexOf(',');
      if (commaIndex < 0) {
        // 格式异常行忽略，不清空待定条目：下一个 URL 仍归属前一个 EXTINF。
        continue;
      }
      pendingName = line.substring(commaIndex + 1).trim();
      pendingTvgId = _attribute(line, 'tvg-id');
      pendingLogo = _attribute(line, 'tvg-logo');
      pendingGroup = _attribute(line, 'group-title');
      continue;
    }
    if (line.startsWith('#')) continue;
    // 非 # 行 = 媒体 URL。
    final name = pendingName;
    pendingName = null;
    if (name == null || name.isEmpty) continue;
    final url = line;
    if (!seenUrls.add(url)) continue;
    channels.add(
      ParsedM3UChannel(
        name: name,
        url: url,
        tvgId: pendingTvgId,
        logo: pendingLogo,
        group: pendingGroup,
      ),
    );
    pendingTvgId = '';
    pendingLogo = '';
    pendingGroup = '';
  }
  return ParsedLiveM3U(channels, epgUrl);
}

/// 把 M3U 解析结果转成统一频道模型。id 取 tvgId（缺省用序号）。
List<Map<String, String>> m3uChannelsToContract(ParsedLiveM3U parsed) => [
  for (var i = 0; i < parsed.channels.length; i++)
    <String, String>{
      'id': '${i + 1}',
      'tvgId': parsed.channels[i].tvgId,
      'name': parsed.channels[i].name,
      'logo': parsed.channels[i].logo,
      'group': parsed.channels[i].group,
      'url': parsed.channels[i].url,
    },
];

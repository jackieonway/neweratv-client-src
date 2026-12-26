import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../data/discovery_api.dart';

/// 内容海报不借用装饰图；凭据只经 DiscoveryApi 发送给本站图片代理。
class ContentPoster extends StatefulWidget {
  const ContentPoster({
    super.key,
    required this.url,
    this.api,
    this.proxyType = '',
  });

  final String url;
  final DiscoveryApi? api;
  final String proxyType;

  @override
  State<ContentPoster> createState() => _ContentPosterState();
}

class _ContentPosterState extends State<ContentPoster> {
  (DiscoveryApi, Uri)? _request;
  Future<Uint8List>? _bytes;

  @override
  Widget build(BuildContext context) {
    final fallback = ColoredBox(
      color: Theme.of(context).colorScheme.surfaceContainerHighest,
      child: const Center(child: Icon(Icons.image_not_supported_outlined)),
    );
    final api = widget.api;
    final uri = api == null
        ? Uri.tryParse(widget.url.trim())
        : api.imageUri(widget.url, widget.proxyType);
    if (uri == null ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        (uri.scheme != 'http' && uri.scheme != 'https')) {
      return fallback;
    }
    if (api != null && api.isImageProxy(uri)) {
      final key = (api, uri);
      if (_request != key) {
        _request = key;
        _bytes = api.fetchPoster(uri);
      }
      return FutureBuilder<Uint8List>(
        key: ObjectKey(_bytes),
        future: _bytes,
        builder: (_, snapshot) {
          final bytes = snapshot.data;
          return bytes == null
              ? fallback
              : Image.memory(
                  bytes,
                  fit: BoxFit.cover,
                  excludeFromSemantics: true,
                  errorBuilder: (_, _, _) => fallback,
                );
        },
      );
    }
    final proxy = api?.imageUri(widget.url, 'server');
    return Image.network(
      uri.toString(),
      headers: uri.host.endsWith('.doubanio.com')
          ? const {'Referer': 'https://movie.douban.com/'}
          : null,
      fit: BoxFit.cover,
      excludeFromSemantics: true,
      errorBuilder: (_, _, _) =>
          api != null &&
              proxy != null &&
              proxy != uri &&
              api.isImageProxy(proxy)
          ? ContentPoster(url: widget.url, api: api, proxyType: 'server')
          : fallback,
    );
  }
}

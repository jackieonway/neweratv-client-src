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
    this.placeholderAlignment = Alignment.center,
  });

  final String url;
  final DiscoveryApi? api;
  final String proxyType;
  final Alignment placeholderAlignment;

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
      child: Align(
        alignment: widget.placeholderAlignment,
        child: FractionallySizedBox(
          widthFactor: .45,
          heightFactor: .45,
          child: Center(
            child: Image.asset(
              'assets/brand/dawn-mark.png',
              width: 96,
              height: 96,
              fit: BoxFit.contain,
              excludeFromSemantics: true,
            ),
          ),
        ),
      ),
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
          ? ContentPoster(
              url: widget.url,
              api: api,
              proxyType: 'server',
              placeholderAlignment: widget.placeholderAlignment,
            )
          : fallback,
    );
  }
}

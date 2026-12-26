import 'package:flutter/material.dart';

import '../../core/app_name.dart';

import '../../core/navigation/responsive_layout.dart';

/// 一级页通用头部。管理入口只放在「我的」与「设置」，不占据普通观众首屏。

class DestinationHeader extends StatefulWidget {
  const DestinationHeader({
    super.key,
    required this.title,
    this.hideSearch = false,
    required this.account,
    required this.onAccount,
    required this.onSearch,
    required this.child,
  });

  final String title, account;
  final bool hideSearch;
  final VoidCallback onAccount;
  final ValueChanged<String> onSearch;
  final Widget child;

  static const String infoDialogTag = 'destination-info-dialog';
  static const String infoButtonTag = 'destination-info-button';
  static const String infoButtonFocusLabel = 'destination-info-button-focus';

  @override
  State<DestinationHeader> createState() => _DestinationHeaderState();
}

class _DestinationHeaderState extends State<DestinationHeader> {
  final _query = TextEditingController();
  final FocusNode _infoFocus = FocusNode(
    debugLabel: DestinationHeader.infoButtonFocusLabel,
  );

  @override
  void dispose() {
    _query.dispose();
    _infoFocus.dispose();
    super.dispose();
  }

  void _submit(String query) {
    _query.clear();
    widget.onSearch(query);
  }

  void _showInfo(BuildContext context) {
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        key: const ValueKey<String>(DestinationHeader.infoDialogTag),
        title: Text('${widget.title}说明'),
        content: const Text('在「我的」连接站点，或在「设置」添加本地订阅。使用搜索查找片源，播放进度保存在当前空间。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('关闭'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    final compact = width <= 800;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          height: compact ? 68 : 84,
          child: Padding(
            padding: EdgeInsets.symmetric(
              horizontal: ResponsiveLayout.gutter(width),
            ),
            child: Row(
              children: [
                IconButton(
                  key: const ValueKey(DestinationHeader.infoButtonTag),
                  focusNode: _infoFocus,
                  tooltip: '页面说明',
                  onPressed: () => _showInfo(context),
                  padding: EdgeInsets.zero,
                  alignment: Alignment.centerLeft,
                  icon: Image.asset(
                    'assets/brand/dawn-mark.png',
                    width: compact ? 32 : 40,
                    excludeFromSemantics: true,
                  ),
                ),
                Expanded(
                  flex: compact ? 1 : 3,
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        AppName.of(context),
                        semanticsLabel: '${widget.title}页面标题',
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.onSurface,
                          fontSize: compact ? 21 : 26,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                  ),
                ),
                if (!compact) ...[
                  Expanded(
                    flex: 5,
                    child: Center(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 438),
                        child: widget.hideSearch || widget.title == '搜索'
                            ? const SizedBox.shrink()
                            : TextField(
                                controller: _query,
                                onSubmitted: _submit,
                                textInputAction: TextInputAction.search,
                                decoration: InputDecoration(
                                  hintText: '搜索影片、剧集...',
                                  contentPadding: const EdgeInsets.symmetric(
                                    horizontal: 24,
                                    vertical: 12,
                                  ),
                                  enabledBorder: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(30),
                                    borderSide: BorderSide.none,
                                  ),
                                  suffixIcon: IconButton(
                                    onPressed: () => _submit(_query.text),
                                    tooltip: '搜索',
                                    icon: const Icon(Icons.search, size: 22),
                                  ),
                                ),
                              ),
                      ),
                    ),
                  ),
                  const Spacer(flex: 2),
                ],
                const SizedBox(width: 8),
                OutlinedButton(
                  onPressed: widget.onAccount,
                  style: OutlinedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                  ),
                  child: Text('${widget.account} · 我的'),
                ),
              ],
            ),
          ),
        ),
        Expanded(child: widget.child),
      ],
    );
  }
}

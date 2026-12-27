import 'package:neweratv/core/widgets/dawn_layout.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/theme/player_v2.dart';
import '../../../core/widgets/player_sheet.dart';

import '../../profile/data/personal_models.dart';
import '../domain/playback_controller.dart';

class VodSkipSettings extends StatefulWidget {
  const VodSkipSettings({super.key, required this.controller});
  final PlaybackController controller;

  @override
  State<VodSkipSettings> createState() => _VodSkipSettingsState();
}

class _VodSkipSettingsState extends State<VodSkipSettings> {
  late final int _episode;
  late final _media = widget.controller.media;
  late final String _scope;
  late final _config = widget.controller.skipConfiguration;
  late final _intro = TextEditingController(text: '${_config?.introTime ?? 0}');
  late final _outro = TextEditingController(text: '${_config?.outroTime ?? 0}');
  late bool _enabled = _config?.enable ?? false;
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _episode = widget.controller.selectedEpisode;
    _scope = widget.controller.personal.spaceKey;
  }

  bool _isCurrent() {
    final c = widget.controller;
    if (_media != null &&
        identical(_media, c.media) &&
        _scope == c.personal.spaceKey &&
        _episode == c.selectedEpisode &&
        !c.switching) {
      return true;
    }
    setState(() => _error = '播放内容或账号已切换，请重新打开设置');
    return false;
  }

  void _mark(bool intro) {
    if (!_isCurrent()) return;
    final controller = widget.controller;
    final duration = controller.duration;
    final position = controller.position;
    final knownDuration = duration != null && duration > Duration.zero;
    if ((!intro && !knownDuration) ||
        position <= Duration.zero ||
        (knownDuration && position >= duration)) {
      setState(() => _error = '请在影片播放或暂停时选择有效位置');
      return;
    }
    // 片尾只存整秒，向上取整使起点不晚于标记位置，避免保存后立刻跳集。
    final seconds = intro
        ? position.inSeconds
        : ((duration! - position).inMicroseconds /
                  Duration.microsecondsPerSecond)
              .ceil();
    if (seconds == 0) {
      setState(() => _error = '跳过时长需要至少一秒');
      return;
    }
    setState(() {
      editing = null;
      (intro ? _intro : _outro).text = '$seconds';
      _enabled = true;
      _error = null;
    });
  }

  Future<void> _save({bool remove = false}) async {
    if (_saving || !_isCurrent()) return;
    final controller = widget.controller;
    final intro = remove ? 0 : int.tryParse(_intro.text);
    final outro = remove ? 0 : int.tryParse(_outro.text);
    if (intro == null || outro == null || intro < 0 || outro < 0) {
      setState(() => _error = '请输入非负的整秒数');
      return;
    }
    final duration = controller.duration;
    if (_enabled &&
        duration != null &&
        duration > Duration.zero &&
        (intro > duration.inSeconds ||
            outro > duration.inSeconds ||
            Duration(seconds: intro + outro) >= duration)) {
      setState(() => _error = '片头和片尾总长必须小于正片时长');
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    final deleting = intro == 0 && outro == 0;
    final ok = deleting
        ? await controller.deleteSkipConfiguration()
        : await controller.saveSkipConfiguration(
            SkipConfigEntry(
              enable: _enabled,
              introTime: intro,
              outroTime: outro,
            ),
          );
    if (!mounted) return;
    if (ok) {
      Navigator.of(context).pop();
    } else {
      setState(() {
        _saving = false;
        _error = deleting ? '无法删除跳过设置，请重试' : '无法保存跳过设置，请重试';
      });
    }
  }

  @override
  void dispose() {
    _intro.dispose();
    _outro.dispose();
    super.dispose();
  }

  String? editing;
  Widget timer(String name, TextEditingController field) {
    final p = PlayerPalette.of(context);
    void step(int delta) {
      setState(() => editing = null);
      field.text = ((int.tryParse(field.text) ?? 0) + delta)
          .clamp(0, 86400)
          .toString();
    }

    final kind = name == '片头' ? 'intro' : 'outro';
    Widget control(int delta) => SizedBox.square(
      dimension: 44,
      child: IconButton(
        key: ValueKey('$kind-${delta < 0 ? 'minus' : 'plus'}'),
        tooltip: '$name${delta < 0 ? '减少' : '增加'}五秒',
        style: IconButton.styleFrom(
          backgroundColor: p.surface,
          foregroundColor: p.ink,
          iconSize: 16,
        ),
        onPressed: _saving ? null : () => step(delta),
        icon: Icon(delta < 0 ? Icons.remove : Icons.add),
      ),
    );
    return Container(
      height: 57,
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: p.line)),
      ),
      child: Row(
        children: [
          Expanded(
            child: TextButton(
              key: ValueKey('$kind-mark'),
              style: TextButton.styleFrom(
                alignment: Alignment.centerLeft,
                foregroundColor: p.accent,
                padding: EdgeInsets.zero,
              ),
              onPressed: _saving ? null : () => _mark(kind == 'intro'),
              child: Text(
                name,
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
            ),
          ),
          control(-5),
          SizedBox(
            width: 70,
            height: 48,
            child: editing == kind
                ? TextField(
                    autofocus: true,
                    controller: field,
                    textAlign: TextAlign.center,
                    enabled: !_saving,
                    onTapOutside: (_) => setState(() => editing = null),
                    onSubmitted: (_) => setState(() => editing = null),
                    decoration: const InputDecoration(
                      isDense: true,
                      border: InputBorder.none,
                    ),
                    keyboardType: TextInputType.number,
                    inputFormatters: [
                      FilteringTextInputFormatter.digitsOnly,
                      LengthLimitingTextInputFormatter(6),
                    ],
                  )
                : TextButton(
                    key: ValueKey('$kind-seconds'),
                    style: TextButton.styleFrom(
                      foregroundColor: p.ink,
                      padding: EdgeInsets.zero,
                    ),
                    onPressed: _saving
                        ? null
                        : () => setState(() => editing = kind),
                    child: Text(
                      skipStamp(int.tryParse(field.text) ?? 0),
                      style: const TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
          ),
          control(5),
          IconButton(
            key: ValueKey('$kind-clear'),
            onPressed: _saving
                ? null
                : () => setState(() {
                    editing = null;
                    field.text = '0';
                    _error = null;
                  }),
            tooltip: '清除$name',
            icon: const Icon(Icons.delete_outline_rounded, size: 19),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = PlayerPalette.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          '${_media?.title ?? ''} · ${_media?.sourceName ?? ''} · 仅当前账号',
          style: TextStyle(color: p.muted),
        ),
        const SizedBox(height: 16),
        SizedBox(
          height: 57,
          child: Row(
            children: [
              const Expanded(child: Text('片头片尾')),
              dawnSwitch(
                controlKey: const ValueKey('skip-enabled'),
                value: _enabled,
                onChanged: _saving ? null : (v) => setState(() => _enabled = v),
              ),
            ],
          ),
        ),
        timer('片头', _intro),
        timer('片尾', _outro),
        const SizedBox(height: 18),
        Text(
          '点「片头」标记正片起点，点「片尾」标记片尾起点。保存后对本片当前来源的所有集数生效。',
          style: TextStyle(color: p.muted, fontSize: 13, height: 1.7),
        ),
        if (_error case final error?)
          Text(
            error,
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        const SizedBox(height: 16),
        Row(
          children: [
            TextButton(
              style: TextButton.styleFrom(
                backgroundColor: p.surface,
                foregroundColor: p.ink,
                minimumSize: const Size(64, 44),
              ),
              onPressed: _saving
                  ? null
                  : _config != null
                  ? () => _save(remove: true)
                  : () => setState(() {
                      _intro.text = '0';
                      _outro.text = '0';
                      _enabled = false;
                      editing = null;
                      _error = null;
                    }),
              child: Text(_config != null ? '删除设置' : '重置'),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: FilledButton(
                style: dawnAction(),
                onPressed: _saving ? null : _save,
                child: const Text('保存设置'),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

String skipStamp(int seconds) =>
    '${(seconds ~/ 60).toString().padLeft(2, '0')}:${(seconds % 60).toString().padLeft(2, '0')}';
void openSkip(BuildContext context, PlaybackController c) =>
    showPlayerSheet<void>(context, '跳过片头与片尾', VodSkipSettings(controller: c));

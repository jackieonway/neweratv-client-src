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
  late final _media = widget.controller.media;
  late final _scope = widget.controller.personal.spaceKey;
  late final _config = widget.controller.skipConfiguration;
  late final _intro = TextEditingController(text: '${_config?.introTime ?? 0}');
  late final _outro = TextEditingController(text: '${_config?.outroTime ?? 0}');
  late bool _enabled = _config?.enable ?? false;
  bool _saving = false;
  String? _error;

  Future<void> _save() async {
    final controller = widget.controller;
    final intro = int.tryParse(_intro.text);
    final outro = int.tryParse(_outro.text);
    if (_media == null ||
        !identical(_media, controller.media) ||
        _scope != controller.personal.spaceKey) {
      setState(() => _error = '播放内容或账号已切换，请重新打开设置');
      return;
    }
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
    final ok = await controller.saveSkipConfiguration(
      SkipConfigEntry(enable: _enabled, introTime: intro, outroTime: outro),
    );
    if (!mounted) return;
    if (ok) {
      Navigator.of(context).pop();
    } else {
      setState(() {
        _saving = false;
        _error = '无法保存跳过设置，请重试';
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
            child: Text(
              '$name时长',
              style: TextStyle(color: p.ink, fontWeight: FontWeight.bold),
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
          '以秒为单位调整，应用于本片同一来源的所有集数。续看时优先恢复已有进度。',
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
                  : () {
                      _intro.text = '0';
                      _outro.text = '0';
                    },
              child: const Text('重置'),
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

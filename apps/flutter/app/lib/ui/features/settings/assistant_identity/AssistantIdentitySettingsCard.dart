// ignore_for_file: file_names
import 'dart:async';

import 'package:flutter/material.dart';

import 'AssistantIdentityStore.dart';

/// Manual in-app editor for the assistant's name, how it addresses the
/// user, and the wake word(s). Everything is typed by the user here and
/// saved locally; nothing is hardcoded.
class AssistantIdentitySettingsCard extends StatefulWidget {
  const AssistantIdentitySettingsCard({super.key});

  @override
  State<AssistantIdentitySettingsCard> createState() =>
      _AssistantIdentitySettingsCardState();
}

class _AssistantIdentitySettingsCardState
    extends State<AssistantIdentitySettingsCard> {
  static const _tealBlue = Color(0xFF0E9BB5);

  final _assistantNameController = TextEditingController();
  final _userAddressController = TextEditingController();
  final _wakeWordsController = TextEditingController();
  bool _wakeEnabled = false;
  bool _loaded = false;
  bool _savedFlash = false;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void dispose() {
    _assistantNameController.dispose();
    _userAddressController.dispose();
    _wakeWordsController.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final identity = await AssistantIdentityStore.load();
    if (!mounted) return;
    setState(() {
      _assistantNameController.text = identity.assistantName;
      _userAddressController.text = identity.userAddressName;
      _wakeWordsController.text = identity.wakeWords.join('，');
      _wakeEnabled = identity.wakeEnabled;
      _loaded = true;
    });
  }

  Future<void> _save() async {
    final wakeWords = _wakeWordsController.text
        .split(RegExp(r'[,，、;；\s]+'))
        .map((word) => word.trim())
        .where((word) => word.isNotEmpty)
        .toList(growable: false);
    await AssistantIdentityStore.save(
      AssistantIdentity(
        assistantName: _assistantNameController.text.trim(),
        userAddressName: _userAddressController.text.trim(),
        wakeWords: wakeWords,
        wakeEnabled: _wakeEnabled,
      ),
    );
    if (!mounted) return;
    setState(() => _savedFlash = true);
    unawaited(
      Future<void>.delayed(const Duration(seconds: 2)).then((_) {
        if (mounted) setState(() => _savedFlash = false);
      }),
    );
  }

  Widget _field({
    required TextEditingController controller,
    required String label,
    required String hint,
    required IconData icon,
  }) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: TextField(
        controller: controller,
        enabled: _loaded,
        textInputAction: TextInputAction.done,
        onSubmitted: (_) => unawaited(_save()),
        decoration: InputDecoration(
          labelText: label,
          hintText: hint,
          prefixIcon: Icon(icon, color: _tealBlue),
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(14)),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(14),
            borderSide: const BorderSide(color: _tealBlue, width: 1.6),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Text(
          '在这里手动填写，保存后它就按你定的名字和称呼来。',
          style: TextStyle(color: scheme.onSurfaceVariant),
        ),
        const SizedBox(height: 12),
        _field(
          controller: _assistantNameController,
          label: '助手名字',
          hint: '比如：小蓝',
          icon: Icons.smart_toy_outlined,
        ),
        _field(
          controller: _userAddressController,
          label: '它怎么称呼我',
          hint: '比如：主人 / 你的名字',
          icon: Icons.person_outline_rounded,
        ),
        _field(
          controller: _wakeWordsController,
          label: '唤醒词',
          hint: '比如：小蓝小蓝（多个用逗号隔开）',
          icon: Icons.record_voice_over_outlined,
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          dense: true,
          visualDensity: VisualDensity.compact,
          title: const Text('语音唤醒'),
          subtitle: const Text(
            '打开后，在应用内点麦克风说话时，句首的唤醒词会被识别并去掉；'
            '只说唤醒词会继续聆听等你说指令。后台常驻喊醒暂未支持。',
          ),
          value: _wakeEnabled,
          onChanged: _loaded
              ? (value) {
                  setState(() => _wakeEnabled = value);
                  unawaited(_save());
                }
              : null,
        ),
        const SizedBox(height: 4),
        FilledButton.icon(
          onPressed: _loaded ? () => unawaited(_save()) : null,
          style: FilledButton.styleFrom(backgroundColor: _tealBlue),
          icon: Icon(_savedFlash ? Icons.check_rounded : Icons.save_outlined),
          label: Text(_savedFlash ? '已保存' : '保存'),
        ),
      ],
    );
  }
}

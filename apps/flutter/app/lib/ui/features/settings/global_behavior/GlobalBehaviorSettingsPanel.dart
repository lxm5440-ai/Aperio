// ignore_for_file: file_names

import 'dart:async';

import 'package:flutter/material.dart';

import '../../../../data/preferences/UserPreferencesManager.dart';
import '../../../../l10n/generated/app_localizations.dart';
import '../../../main/layout/NavigationLayoutMetrics.dart';
import '../app_access/AppAccessSettingsCard.dart';
import '../assistant_identity/AssistantIdentitySettingsCard.dart';
import '../components/SettingsCategoryList.dart';
import '../models/SettingsModels.dart';
import 'AppLanguageControl.dart';

class GlobalBehaviorSettingsPanel extends StatefulWidget {
  const GlobalBehaviorSettingsPanel({super.key, this.anchor});

  /// Deep-link anchor: opens the matching subpage straight away —
  /// [SettingsAnchor.assistant] the 专属助手 page, [SettingsAnchor
  /// .shizukuProbe] the 备份与检测 page where the Shizuku 读界面测试
  /// card lives. Back returns to this entry list.
  final SettingsAnchor? anchor;

  @override
  State<GlobalBehaviorSettingsPanel> createState() =>
      _GlobalBehaviorSettingsPanelState();
}

class _GlobalBehaviorSettingsPanelState
    extends State<GlobalBehaviorSettingsPanel> {
  SettingsAnchor? _handledAnchor;

  @override
  void initState() {
    super.initState();
    _scheduleAnchorOpen();
  }

  @override
  void didUpdateWidget(covariant GlobalBehaviorSettingsPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.anchor != widget.anchor) {
      _scheduleAnchorOpen();
    }
  }

  void _scheduleAnchorOpen() {
    final anchor = widget.anchor;
    if (anchor == null || anchor == _handledAnchor) {
      return;
    }
    _handledAnchor = anchor;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) {
        return;
      }
      switch (anchor) {
        case SettingsAnchor.assistant:
          _openSubPage(context, _entries[0]);
        case SettingsAnchor.shizukuProbe:
          _openSubPage(context, _entries[5]);
      }
    });
  }

  /// Entry list only (v2.3.46): the old single long page split into
  /// small subpages, one entry per function group.
  static final List<_AssistantEntry> _entries = <_AssistantEntry>[
    const _AssistantEntry(
      title: '专属助手',
      subtitle: '名字 · 称呼 · 唤醒词 · 状态灯',
      icon: Icons.smart_toy_outlined,
      child: AssistantIdentitySettingsCard(
        section: AssistantIdentitySection.identity,
      ),
    ),
    const _AssistantEntry(
      title: '语音与悬浮',
      subtitle: '朗读 · 光点 · 小窗 · 头像',
      icon: Icons.record_voice_over_outlined,
      child: AssistantIdentitySettingsCard(
        section: AssistantIdentitySection.voiceFloating,
      ),
    ),
    const _AssistantEntry(
      title: '应用接入',
      subtitle: '选哪些应用能被操作',
      icon: Icons.apps_outlined,
      child: AppAccessSettingsCard(section: AppAccessSection.apps),
    ),
    const _AssistantEntry(
      title: '直达方式',
      subtitle: '深链直达开关',
      icon: Icons.bolt_outlined,
      child: AppAccessSettingsCard(section: AppAccessSection.direct),
    ),
    const _AssistantEntry(
      title: '语言与聊天习惯',
      subtitle: '语言 · 输入习惯',
      icon: Icons.language_outlined,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          AppLanguageControl(),
          _ChatScrollNavigatorSideControl(),
          _EnterSendsMessageControl(),
          _LongPastedTextBehaviorControl(),
        ],
      ),
    ),
    const _AssistantEntry(
      title: '备份与检测',
      subtitle: '配置备份 · 界面检测 · 无障碍',
      icon: Icons.backup_outlined,
      child: AssistantIdentitySettingsCard(
        section: AssistantIdentitySection.backup,
      ),
    ),
  ];

  void _openSubPage(BuildContext context, _AssistantEntry entry) {
    unawaited(
      Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => _AssistantSubPage(entry: entry),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 20),
      children: <Widget>[
        Material(
          color: colorScheme.surfaceContainerLow,
          borderRadius: BorderRadius.circular(16),
          clipBehavior: Clip.antiAlias,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              for (var i = 0; i < _entries.length; i++) ...<Widget>[
                if (i > 0)
                  Divider(
                    height: 1,
                    thickness: 1,
                    indent: 62,
                    endIndent: 14,
                    color: colorScheme.outlineVariant.withValues(alpha: 0.35),
                  ),
                SettingsCategoryTile(
                  spec: SettingsCategorySpec(
                    title: _entries[i].title,
                    subtitle: _entries[i].subtitle,
                    description: '',
                    icon: _entries[i].icon,
                  ),
                  colorIndex: i,
                  selected: false,
                  onTap: () => _openSubPage(context, _entries[i]),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

class _AssistantEntry {
  const _AssistantEntry({
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.child,
  });

  final String title;
  final String subtitle;
  final IconData icon;
  final Widget child;
}

/// One small subpage of 助手与手机操控.
class _AssistantSubPage extends StatelessWidget {
  const _AssistantSubPage({required this.entry});

  final _AssistantEntry entry;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(entry.title)),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 20),
        children: <Widget>[entry.child],
      ),
    );
  }
}

class _ChatScrollNavigatorSideControl extends StatelessWidget {
  const _ChatScrollNavigatorSideControl();

  /// Changes the physical side of the message rail independently of the theme.
  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return ValueListenableBuilder<bool>(
      valueListenable: UserPreferencesManager.chatScrollNavigatorOnLeft,
      builder: (context, enabled, _) => SwitchListTile(
        key: const ValueKey('settings.chatScrollNavigatorOnLeft'),
        contentPadding: EdgeInsets.zero,
        dense: true,
        visualDensity: VisualDensity.compact,
        title: Text(l10n.settingsGlobalBehaviorChatScrollNavigatorOnLeft),
        value: enabled,
        onChanged: (value) => unawaited(
          const UserPreferencesManager().saveChatScrollNavigatorOnLeft(value),
        ),
      ),
    );
  }
}

class _GlobalBehaviorSettingSwitch extends StatelessWidget {
  const _GlobalBehaviorSettingSwitch({
    required this.title,
    required this.value,
    required this.onChanged,
  });

  final String title;
  final bool value;
  final ValueChanged<bool> onChanged;

  /// Builds a compact switch row for one global behavior preference.
  @override
  Widget build(BuildContext context) {
    return SwitchListTile(
      contentPadding: EdgeInsets.zero,
      dense: true,
      visualDensity: VisualDensity.compact,
      title: Text(title),
      value: value,
      onChanged: onChanged,
    );
  }
}

class _EnterSendsMessageControl extends StatelessWidget {
  const _EnterSendsMessageControl();

  /// Builds the shared Enter switch using the existing layout default if unset.
  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return ValueListenableBuilder<bool?>(
      valueListenable: UserPreferencesManager.enterSendsMessage,
      builder: (context, enabled, _) => SwitchListTile(
        key: const ValueKey('settings.enterSendsMessage'),
        contentPadding: EdgeInsets.zero,
        dense: true,
        visualDensity: VisualDensity.compact,
        title: Text(l10n.settingsGlobalBehaviorEnterSendsMessage),
        value: enabled ?? useTabletLayoutForContext(context),
        onChanged: (value) => unawaited(
          const UserPreferencesManager().saveEnterSendsMessage(value),
        ),
      ),
    );
  }
}

class _LongPastedTextBehaviorControl extends StatefulWidget {
  const _LongPastedTextBehaviorControl();

  /// Creates the mutable state for the long-paste preference controls.
  @override
  State<_LongPastedTextBehaviorControl> createState() =>
      _LongPastedTextBehaviorControlState();
}

class _LongPastedTextBehaviorControlState
    extends State<_LongPastedTextBehaviorControl> {
  final UserPreferencesManager _preferences = const UserPreferencesManager();

  /// Starts loading persisted long-paste preferences for the settings controls.
  @override
  void initState() {
    super.initState();
    unawaited(_loadSettings());
  }

  /// Loads the persisted long-paste preferences into the shared settings value.
  Future<void> _loadSettings() async {
    try {
      await _preferences.loadLongPastedTextInputSettings();
    } catch (error, stackTrace) {
      debugPrint(
        'Unable to load long pasted text preferences: $error\n$stackTrace',
      );
    }
  }

  /// Persists one complete long-paste preference value.
  Future<void> _saveSettings({
    required bool enabled,
    required int threshold,
  }) async {
    try {
      await _preferences.saveLongPastedTextInputSettings(
        enabled: enabled,
        threshold: threshold,
      );
    } catch (error, stackTrace) {
      debugPrint(
        'Unable to save long pasted text preferences: $error\n$stackTrace',
      );
    }
  }

  /// Builds the switch and threshold slider for long pasted text conversion.
  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return ValueListenableBuilder<LongPastedTextInputSettings>(
      valueListenable: UserPreferencesManager.longPastedTextInputSettings,
      builder: (context, settings, _) {
        return Column(
          children: <Widget>[
            _GlobalBehaviorSettingSwitch(
              title: l10n.settingsGlobalBehaviorLongPastedTextAsAttachment,
              value: settings.enabled,
              onChanged: (enabled) {
                UserPreferencesManager.longPastedTextInputSettings.value =
                    LongPastedTextInputSettings(
                      enabled: enabled,
                      threshold: settings.threshold,
                    );
                unawaited(
                  _saveSettings(
                    enabled: enabled,
                    threshold: settings.threshold,
                  ),
                );
              },
            ),
            _GlobalBehaviorValueSlider(
              label: l10n.settingsGlobalBehaviorLongPastedTextThreshold,
              value: settings.threshold.toDouble(),
              min: UserPreferencesManager.longPastedTextInputMinimumThreshold
                  .toDouble(),
              max: UserPreferencesManager.longPastedTextInputMaximumThreshold
                  .toDouble(),
              divisions:
                  (UserPreferencesManager.longPastedTextInputMaximumThreshold -
                      UserPreferencesManager
                          .longPastedTextInputMinimumThreshold) ~/
                  UserPreferencesManager.longPastedTextInputThresholdStep,
              valueText: l10n
                  .settingsGlobalBehaviorLongPastedTextThresholdValue(
                    settings.threshold,
                  ),
              onChanged: (value) {
                final threshold = value.round();
                UserPreferencesManager.longPastedTextInputSettings.value =
                    LongPastedTextInputSettings(
                      enabled: settings.enabled,
                      threshold: threshold,
                    );
              },
              onChangeEnd: (value) {
                final threshold = value.round();
                unawaited(
                  _saveSettings(
                    enabled: settings.enabled,
                    threshold: threshold,
                  ),
                );
              },
            ),
          ],
        );
      },
    );
  }
}

class _GlobalBehaviorValueSlider extends StatelessWidget {
  const _GlobalBehaviorValueSlider({
    required this.label,
    required this.value,
    required this.min,
    required this.max,
    required this.divisions,
    required this.valueText,
    required this.onChanged,
    required this.onChangeEnd,
  });

  final String label;
  final double value;
  final double min;
  final double max;
  final int divisions;
  final String valueText;
  final ValueChanged<double> onChanged;
  final ValueChanged<double> onChangeEnd;

  /// Builds a labeled slider with its selected value.
  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Column(
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(child: Text(label)),
              Text(
                valueText,
                style: TextStyle(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
          Slider(
            value: value.clamp(min, max).toDouble(),
            min: min,
            max: max,
            divisions: divisions,
            label: valueText,
            onChanged: onChanged,
            onChangeEnd: onChangeEnd,
          ),
        ],
      ),
    );
  }
}

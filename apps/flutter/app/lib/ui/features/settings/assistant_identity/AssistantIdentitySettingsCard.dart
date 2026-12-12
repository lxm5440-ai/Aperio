// ignore_for_file: file_names
import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker_platform_interface/image_picker_platform_interface.dart';
import 'package:path_provider/path_provider.dart';

import 'AperioHotConfig.dart';
import 'AssistantIdentityStore.dart';
import 'HealthStatusLights.dart';
import 'SamsungBatteryGuide.dart';
import '../global_behavior/UiNodeProbeCard.dart';

/// Which slice of the card to render. The 助手与手机操控 page split
/// into small subpages (v2.3.46), each showing one section; [all]
/// keeps the old single long card. Every section loads/saves the
/// whole identity through the same controllers, so a section that
/// hides a field never resets it.
enum AssistantIdentitySection {
  all,

  /// 专属助手： status lights, name/address/wake word/device model,
  /// wake switches.
  identity,

  /// 语音与悬浮： auto-read, sensitivity, floating dot/window,
  /// dual avatars, virtual-avatar circle, avatar pickers.
  voiceFloating,

  /// 备份与检测： config backup/hot config + UI-node probe.
  backup,

  /// 头像与名字 only, embedded at the top of 设备空间 (the settings
  /// identity card jumps there since v2.3.46).
  identityEdit,
}

/// Manual in-app editor for the assistant's name, how it addresses the
/// user, and the wake word(s). Everything is typed by the user here and
/// saved locally; nothing is hardcoded.
class AssistantIdentitySettingsCard extends StatefulWidget {
  const AssistantIdentitySettingsCard({
    super.key,
    this.section = AssistantIdentitySection.all,
  });

  final AssistantIdentitySection section;

  @override
  State<AssistantIdentitySettingsCard> createState() =>
      _AssistantIdentitySettingsCardState();
}

class _AssistantIdentitySettingsCardState
    extends State<AssistantIdentitySettingsCard> {
  static const _accentBlue = Color(0xFF5E9CC4);

  final _assistantNameController = TextEditingController();
  final _userAddressController = TextEditingController();
  final _wakeWordsController = TextEditingController();
  final _deviceModelController = TextEditingController();
  bool _wakeEnabled = false;
  int _wakeSensitivity = 1;
  int _aiAvatarStyle = 0;
  int _userAvatarStyle = 0;
  String _aiAvatarImagePath = '';
  // 后台常驻唤醒 / 自动朗读 / 悬浮小光点 / 双头像 / 操作悬浮小窗 are
  // real switches on this card (same store as 设置首页), so no local
  // copy is held that could go stale.
  static const _assistantChannel = MethodChannel('app.operit/assistant');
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
    _deviceModelController.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final identity = await AssistantIdentityStore.load();
    if (!mounted) return;
    setState(() {
      _assistantNameController.text = identity.assistantName;
      _userAddressController.text = identity.userAddressName;
      _wakeWordsController.text = identity.wakeWords.join('，');
      _deviceModelController.text = identity.deviceModelOverride;
      _wakeEnabled = identity.wakeEnabled;
      _wakeSensitivity = identity.wakeSensitivity;
      _aiAvatarStyle = identity.aiAvatarStyle;
      _userAvatarStyle = identity.userAvatarStyle;
      _aiAvatarImagePath = identity.aiAvatarImagePath;
      _loaded = true;
    });
  }

  Future<void> _save() async {
    final wakeWords = _wakeWordsController.text
        .split(RegExp(r'[,，、;；\s]+'))
        .map((word) => word.trim())
        .where((word) => word.isNotEmpty)
        .toList(growable: false);
    // copyWith on the current identity, not a fresh AssistantIdentity(...):
    // fields this card does not edit (e.g. accessibilityEnabled, toggled in
    // 功能中心) must survive a save here instead of resetting to defaults.
    await AssistantIdentityStore.save(
      AssistantIdentityStore.current.value.copyWith(
        assistantName: _assistantNameController.text.trim(),
        userAddressName: _userAddressController.text.trim(),
        wakeWords: wakeWords,
        wakeEnabled: _wakeEnabled,
        wakeSensitivity: _wakeSensitivity,
        aiAvatarStyle: _aiAvatarStyle,
        userAvatarStyle: _userAvatarStyle,
        aiAvatarImagePath: _aiAvatarImagePath,
        deviceModelOverride: _deviceModelController.text.trim(),
        // Switches edited elsewhere and the legacy userAvatarImagePath
        // are intentionally absent: copyWith keeps the current values.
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

  /// Picks a gallery image, copies it into app documents (so it survives
  /// gallery cleanup) and saves it as the AI custom avatar. The user
  /// avatar image has exactly one home — 设置 → 个人资料
  /// (theme customUserAvatarUri) — so it is not picked here anymore.
  Future<void> _pickAvatarImage() async {
    try {
      final file = await ImagePickerPlatform.instance.getImageFromSource(
        source: ImageSource.gallery,
      );
      if (file == null || !mounted) return;
      final docs = await getApplicationDocumentsDirectory();
      // Timestamped name so Image.file cache never shows the old pick.
      final target = File(
        '${docs.path}/avatar_ai_custom'
        '_${DateTime.now().millisecondsSinceEpoch}.img',
      );
      await target.writeAsBytes(await file.readAsBytes(), flush: true);
      if (!mounted) return;
      setState(() => _aiAvatarImagePath = target.path);
      await _save();
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('选图失败，请重试')));
    }
  }

  void _clearAvatarImage() {
    setState(() => _aiAvatarImagePath = '');
    unawaited(_save());
  }

  /// Preset chips (gradient dot + name) plus custom-image actions.
  Widget _avatarPicker({
    required String label,
    required int style,
    required String imagePath,
    required bool allowCustomImage,
    required ValueChanged<int> onStyleChanged,
  }) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Text(label),
              const SizedBox(width: 8),
              if (imagePath.isNotEmpty)
                ClipOval(
                  child: Image.file(
                    File(imagePath),
                    width: 28,
                    height: 28,
                    fit: BoxFit.cover,
                    errorBuilder: (context, error, stackTrace) =>
                        const SizedBox(width: 28, height: 28),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: <Widget>[
              for (var i = 0; i < assistantAvatarPresetNames.length; i++)
                ChoiceChip(
                  avatar: Container(
                    width: 16,
                    height: 16,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      gradient: LinearGradient(
                        colors: <Color>[
                          Color(assistantAvatarPresetColors[i][0]),
                          Color(assistantAvatarPresetColors[i][1]),
                        ],
                      ),
                    ),
                  ),
                  label: Text(assistantAvatarPresetNames[i]),
                  selected: imagePath.isEmpty && style == i,
                  onSelected: _loaded
                      ? (_) {
                          onStyleChanged(i);
                          if (allowCustomImage) _clearAvatarImage();
                        }
                      : null,
                ),
              if (allowCustomImage) ...<Widget>[
                ActionChip(
                  avatar: const Icon(Icons.photo_library_outlined, size: 16),
                  label: Text(imagePath.isEmpty ? '自定义图片' : '换一张图'),
                  onPressed: _loaded
                      ? () => unawaited(_pickAvatarImage())
                      : null,
                ),
                if (imagePath.isNotEmpty)
                  ActionChip(
                    avatar: const Icon(Icons.clear_rounded, size: 16),
                    label: const Text('用预设'),
                    onPressed: _loaded ? _clearAvatarImage : null,
                  ),
              ],
            ],
          ),
        ],
      ),
    );
  }

  /// Real switch row: toggling here saves through the same store
  /// (and native side effects) as the settings-home switches.
  Widget _featureCenterRow({
    required String title,
    required String subtitle,
    required bool Function(AssistantIdentity identity) select,
    required AssistantIdentity Function(
      AssistantIdentity identity,
      bool value,
    )
    update,
    Future<void> Function(bool value)? onToggled,
  }) {
    return ValueListenableBuilder<AssistantIdentity>(
      valueListenable: AssistantIdentityStore.current,
      builder: (context, identity, _) {
        return SwitchListTile(
          contentPadding: EdgeInsets.zero,
          dense: true,
          visualDensity: VisualDensity.compact,
          title: Text(
            title,
            style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 15),
          ),
          subtitle: Text(subtitle),
          value: select(identity),
          onChanged: _loaded
              ? (value) async {
                  await AssistantIdentityStore.save(update(identity, value));
                  await onToggled?.call(value);
                }
              : null,
        );
      },
    );
  }

  Future<void> _channel(String method) async {
    try {
      await _assistantChannel.invokeMethod<bool>(method);
    } catch (_) {
      // No assistant channel on desktop/tests; saved state applies
      // next launch on Android.
    }
  }

  /// Enabling the dot without the overlay permission used to fail
  /// silently; say so and jump to the system toggle instead.
  Future<void> _toggleDot(bool value) async {
    if (!value) {
      await _channel('hideFloatingDot');
      return;
    }
    var granted = true;
    try {
      granted =
          await _assistantChannel.invokeMethod<bool>(
            'overlayPermissionGranted',
          ) ??
          true;
    } catch (_) {}
    if (!granted) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('还差悬浮窗权限：打开「显示在其他应用上层」后光点才会出现'),
          ),
        );
      }
      await _channel('openOverlaySettings');
      return;
    }
    await _channel('showFloatingDot');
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
          prefixIcon: Icon(icon, color: _accentBlue),
          filled: true,
          fillColor: _accentBlue.withValues(alpha: 0.05),
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 14,
            vertical: 14,
          ),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(16),
            borderSide: BorderSide(
              color: _accentBlue.withValues(alpha: 0.25),
            ),
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(16),
            borderSide: BorderSide(
              color: _accentBlue.withValues(alpha: 0.25),
            ),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(16),
            borderSide: const BorderSide(color: _accentBlue, width: 1.6),
          ),
        ),
      ),
    );
  }

  /// Teal section header: accent bar + semibold title, one rhythm
  /// for the whole settings card.
  Widget _sectionHeader(String title) {
    return Padding(
      padding: const EdgeInsets.only(top: 14, bottom: 8),
      child: Row(
        children: <Widget>[
          Container(
            width: 4,
            height: 16,
            decoration: BoxDecoration(
              color: _accentBlue,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          const SizedBox(width: 8),
          Text(
            title,
            style: const TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w700,
              color: _accentBlue,
            ),
          ),
        ],
      ),
    );
  }

  Widget _saveButton() {
    return FilledButton.icon(
      onPressed: _loaded ? () => unawaited(_save()) : null,
      style: FilledButton.styleFrom(backgroundColor: _accentBlue),
      icon: Icon(_savedFlash ? Icons.check_rounded : Icons.save_outlined),
      label: Text(_savedFlash ? '已保存' : '保存'),
    );
  }

  /// 专属助手： status lights + identity/wake fields + wake switches.
  List<Widget> _identitySection() {
    return <Widget>[
      _sectionHeader('自检状态灯'),
      const HealthStatusLights(),
      _sectionHeader('身份与唤醒'),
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
        hint: '比如：小欧小欧（留空默认）',
        icon: Icons.record_voice_over_outlined,
      ),
      _field(
        controller: _deviceModelController,
        label: '设备型号（选填）',
        hint: '识别不对时填，如：小米 14',
        icon: Icons.phone_android_outlined,
      ),
      SwitchListTile(
        contentPadding: EdgeInsets.zero,
        dense: true,
        visualDensity: VisualDensity.compact,
        title: const Text(
          '语音唤醒',
          style: TextStyle(fontWeight: FontWeight.w600, fontSize: 15),
        ),
        subtitle: const Text('只说唤醒词会继续听指令'),
        value: _wakeEnabled,
        onChanged: _loaded
            ? (value) {
                setState(() => _wakeEnabled = value);
                unawaited(_save());
              }
            : null,
      ),
      _featureCenterRow(
        title: '后台常驻唤醒（实验）',
        subtitle: '息屏听唤醒词；需电池不受限制',
        select: (identity) => identity.backgroundWakeEnabled,
        update: (identity, value) =>
            identity.copyWith(backgroundWakeEnabled: value),
        onToggled: (value) =>
            _channel(value ? 'startBackgroundWake' : 'stopBackgroundWake'),
      ),
      const SizedBox(height: 4),
      _saveButton(),
    ];
  }

  /// 语音与悬浮： auto-read, sensitivity, dot/window, avatars.
  List<Widget> _voiceFloatingSection() {
    return <Widget>[
      _featureCenterRow(
        title: '自动朗读回答',
        subtitle: '每条新回答自动朗读',
        select: (identity) => identity.autoReadReplies,
        update: (identity, value) =>
            identity.copyWith(autoReadReplies: value),
      ),
      Padding(
        padding: const EdgeInsets.only(bottom: 4),
        child: Row(
          children: <Widget>[
            const Text('唤醒灵敏度'),
            const SizedBox(width: 12),
            SegmentedButton<int>(
              segments: const <ButtonSegment<int>>[
                ButtonSegment<int>(value: 0, label: Text('灵敏')),
                ButtonSegment<int>(value: 1, label: Text('均衡')),
                ButtonSegment<int>(value: 2, label: Text('防误触')),
              ],
              selected: <int>{_wakeSensitivity},
              onSelectionChanged: _loaded
                  ? (selection) {
                      setState(() => _wakeSensitivity = selection.first);
                      unawaited(_save());
                    }
                  : null,
            ),
          ],
        ),
      ),
      _featureCenterRow(
        title: '悬浮小光点',
        subtitle: '切出应用出现，点开小窗',
        select: (identity) => identity.floatingDotEnabled,
        update: (identity, value) =>
            identity.copyWith(floatingDotEnabled: value),
        onToggled: (value) async {
          await _toggleDot(value);
        },
      ),
      Align(
        alignment: Alignment.centerLeft,
        child: Wrap(
          spacing: 8,
          children: <Widget>[
            TextButton.icon(
              onPressed: _loaded
                  ? () => unawaited(
                        _assistantChannel
                            .invokeMethod<bool>('openBatterySettings')
                            .catchError((Object _) => false),
                      )
                  : null,
              icon: const Icon(Icons.battery_saver_outlined),
              label: const Text('电池不受限制设置'),
            ),
            TextButton.icon(
              onPressed: _loaded
                  ? () => unawaited(
                        Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) => const SamsungBatteryGuidePage(),
                          ),
                        ),
                      )
                  : null,
              icon: const Icon(Icons.phone_android_outlined),
              label: const Text('白名单引导'),
            ),
            TextButton.icon(
              onPressed: _loaded
                  ? () async {
                      await _save();
                      await _assistantChannel
                          .invokeMethod<bool>('startBackgroundWake')
                          .catchError((Object _) => false);
                      if (!mounted) return;
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(
                          content: Text('已启动唤醒聆听，息屏说唤醒词试试；失败看通知或复制日志'),
                        ),
                      );
                    }
                  : null,
              icon: const Icon(Icons.mic_outlined),
              label: const Text('测试唤醒'),
            ),
            TextButton.icon(
              onPressed: _loaded
                  ? () async {
                      final log = await _assistantChannel
                          .invokeMethod<String>('getWakeDiagnostics')
                          .catchError((Object _) => '读取日志失败');
                      await Clipboard.setData(
                        ClipboardData(text: log ?? '暂无唤醒日志'),
                      );
                      if (!mounted) return;
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text('唤醒日志已复制，可粘贴反馈')),
                      );
                    }
                  : null,
              icon: const Icon(Icons.copy_outlined),
              label: const Text('复制唤醒日志'),
            ),
          ],
        ),
      ),
      _featureCenterRow(
        title: '聊天双头像',
        subtitle: '消息旁显示头像',
        select: (identity) => identity.showAvatars,
        update: (identity, value) => identity.copyWith(showAvatars: value),
      ),
      _featureCenterRow(
        title: '虚拟形象大圆',
        subtitle: '聊天页右下大圆，默认关',
        select: (identity) => identity.showVirtualAvatar,
        update: (identity, value) =>
            identity.copyWith(showVirtualAvatar: value),
      ),
      // Avatar pickers folded by default so this subpage is not one
      // long strip; detail stays editable even while switches are off.
      ExpansionTile(
        tilePadding: EdgeInsets.zero,
        childrenPadding: EdgeInsets.zero,
        title: const Text(
          '头像样式',
          style: TextStyle(fontWeight: FontWeight.w600, fontSize: 15),
        ),
        children: <Widget>[
          _avatarPicker(
            label: 'AI 头像 / 虚拟形象',
            style: _aiAvatarStyle,
            imagePath: _aiAvatarImagePath,
            allowCustomImage: true,
            onStyleChanged: (value) =>
                setState(() => _aiAvatarStyle = value),
          ),
          _avatarPicker(
            label: '我的头像底色（没设图片时）',
            style: _userAvatarStyle,
            imagePath: '',
            allowCustomImage: false,
            onStyleChanged: (value) =>
                setState(() => _userAvatarStyle = value),
          ),
          const Padding(
            padding: EdgeInsets.only(bottom: 8),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text(
                '我的头像图片在个人资料里换',
                style: TextStyle(fontSize: 12.5),
              ),
            ),
          ),
        ],
      ),
      _featureCenterRow(
        title: '操作悬浮小窗',
        subtitle: '操作其他应用时缩成小窗',
        select: (identity) => identity.floatingWindowEnabled,
        update: (identity, value) =>
            identity.copyWith(floatingWindowEnabled: value),
      ),
      Align(
        alignment: Alignment.centerLeft,
        child: TextButton.icon(
          onPressed: _loaded
              ? () => unawaited(
                    _assistantChannel
                        .invokeMethod<bool>('openOverlaySettings')
                        .catchError((Object _) => false),
                  )
              : null,
          icon: const Icon(Icons.picture_in_picture_alt_outlined),
          label: const Text('悬浮窗权限设置'),
        ),
      ),
      const SizedBox(height: 4),
      _saveButton(),
    ];
  }

  /// 备份与检测： config backup/hot config + UI-node probe.
  List<Widget> _backupSection() {
    return const <Widget>[
      AperioHotConfigPanel(),
      SizedBox(height: 12),
      UiNodeProbeCard(),
    ];
  }

  /// 头像与名字 only (设备空间 top): name field + AI avatar picker.
  List<Widget> _identityEditSection() {
    return <Widget>[
      _field(
        controller: _assistantNameController,
        label: '助手名字',
        hint: '比如：小欧',
        icon: Icons.smart_toy_outlined,
      ),
      _avatarPicker(
        label: 'AI 头像 / 虚拟形象',
        style: _aiAvatarStyle,
        imagePath: _aiAvatarImagePath,
        allowCustomImage: true,
        onStyleChanged: (value) => setState(() => _aiAvatarStyle = value),
      ),
      const SizedBox(height: 4),
      _saveButton(),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final children = switch (widget.section) {
      AssistantIdentitySection.identity => _identitySection(),
      AssistantIdentitySection.voiceFloating => _voiceFloatingSection(),
      AssistantIdentitySection.backup => _backupSection(),
      AssistantIdentitySection.identityEdit => _identityEditSection(),
      AssistantIdentitySection.all => <Widget>[
          ..._identitySection(),
          _sectionHeader('语音与悬浮'),
          ..._voiceFloatingSection(),
          _sectionHeader('配置备份与热更新'),
          ..._backupSection(),
        ],
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: children,
    );
  }
}

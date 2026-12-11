// ignore_for_file: file_names
import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker_platform_interface/image_picker_platform_interface.dart';
import 'package:path_provider/path_provider.dart';

import '../../../../core/application/OperitBuildIdentity.dart';
import 'AperioHotConfig.dart';
import 'AssistantIdentityStore.dart';
import 'HealthStatusLights.dart';
import 'SamsungBatteryGuide.dart';
import '../global_behavior/UiNodeProbeCard.dart';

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
  static const _warmOrange = Color(0xFFE8875A);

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
          prefixIcon: Icon(icon, color: _warmOrange),
          filled: true,
          fillColor: _warmOrange.withValues(alpha: 0.05),
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 14,
            vertical: 14,
          ),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(16),
            borderSide: BorderSide(
              color: _warmOrange.withValues(alpha: 0.25),
            ),
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(16),
            borderSide: BorderSide(
              color: _warmOrange.withValues(alpha: 0.25),
            ),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(16),
            borderSide: const BorderSide(color: _warmOrange, width: 1.6),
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
              color: _warmOrange,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          const SizedBox(width: 8),
          Text(
            title,
            style: const TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w700,
              color: _warmOrange,
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Align(
          alignment: Alignment.centerLeft,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
            decoration: BoxDecoration(
              color: _warmOrange.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(999),
              border: Border.all(color: _warmOrange.withValues(alpha: 0.35)),
            ),
            child: Text(
              '当前版本 $operitBuildMarker',
              style: const TextStyle(
                color: _warmOrange,
                fontSize: 12.5,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ),
        const SizedBox(height: 8),
        Text(
          '在这里手动填写，保存后它就按你定的名字和称呼来。',
          style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 13),
        ),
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
          hint: '比如：小欧小欧（留空默认小欧小欧，多个用逗号隔开）',
          icon: Icons.record_voice_over_outlined,
        ),
        _field(
          controller: _deviceModelController,
          label: '设备型号（选填）',
          hint: '自动识别不对时填，如：小米 14 / Galaxy S20 Ultra，方便快速适配',
          icon: Icons.phone_android_outlined,
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          dense: true,
          visualDensity: VisualDensity.compact,
          title: const Text('语音唤醒', style: TextStyle(fontWeight: FontWeight.w600, fontSize: 15)),
          subtitle: const Text(
            '打开后，在应用内点麦克风说话时，句首的唤醒词会被识别并去掉；'
            '只说唤醒词会继续聆听等你说指令。',
          ),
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
          subtitle:
              '默认关。打开后会有常驻通知和麦克风指示，息屏也能听唤醒词；'
              '唤醒小模型已内置，息屏说唤醒词即可唤起；改唤醒词保存后把上面开关关开一次生效。'
              '还需在电池设置里把本应用设为不受限制，并加入永不休眠应用（部分机型）；'
              '重启或覆盖安装后需打开一次应用恢复。耗电取决于模型与环境音。',
          select: (identity) => identity.backgroundWakeEnabled,
          update: (identity, value) =>
              identity.copyWith(backgroundWakeEnabled: value),
          onToggled: (value) =>
              _channel(value ? 'startBackgroundWake' : 'stopBackgroundWake'),
        ),

        _sectionHeader('语音与悬浮'),
        _featureCenterRow(
          title: '自动朗读回答',
          subtitle:
              '打开后，每条新回答都会自动朗读（语音问的和打字问的都算）；'
              '关掉则只显示文字，想听时点回答旁的朗读按钮。朗读声音在设置 → 语音与识别里换。',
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
          subtitle:
              '常驻小光点（无字）：App在前台时隐藏，切出去自动出现；点开是小窗（说话/全屏/缩回）。'
              '需要悬浮窗权限，电池设为不受限制。默认开。',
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
                              builder: (_) =>
                                  const SamsungBatteryGuidePage(),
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
          title: '虚拟形象',
          subtitle:
              '开：聊天里显示双头像和悬浮虚拟形象，点 AI 头像开始/结束语音。'
              '关：全部隐藏，只看文字。每个人需求不一样，按自己喜好开关。',
          select: (identity) => identity.showAvatars,
          update: (identity, value) =>
              identity.copyWith(showAvatars: value),
        ),
        // Detail stays editable even while the switch is off, so the
        // look can be prepared before turning it on above.
        _avatarPicker(
          label: 'AI 头像 / 虚拟形象',
          style: _aiAvatarStyle,
          imagePath: _aiAvatarImagePath,
          allowCustomImage: true,
          onStyleChanged: (value) => setState(() => _aiAvatarStyle = value),
        ),
        _avatarPicker(
          label: '我的头像底色（没设图片时）',
          style: _userAvatarStyle,
          imagePath: '',
          allowCustomImage: false,
          onStyleChanged: (value) => setState(() => _userAvatarStyle = value),
        ),
        const Padding(
          padding: EdgeInsets.only(bottom: 8),
          child: Text(
            '我的头像图片只在设置 → 个人资料里换，这里只选没图片时的底色。',
            style: TextStyle(fontSize: 12.5),
          ),
        ),
        _featureCenterRow(
          title: '操作悬浮小窗',
          subtitle:
              '它操作其他应用时自动缩成半透明小窗，你能看着它操作；小窗上有停止按钮，点小窗回对话，操作结束自动回来。'
              '需要悬浮窗权限，电池设为不受限制，否则小窗可能被杀；没权限时只在应用内显示状态。',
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
        FilledButton.icon(
          onPressed: _loaded ? () => unawaited(_save()) : null,
          style: FilledButton.styleFrom(backgroundColor: _warmOrange),
          icon: Icon(_savedFlash ? Icons.check_rounded : Icons.save_outlined),
          label: Text(_savedFlash ? '已保存' : '保存'),
        ),
        _sectionHeader('配置备份与热更新'),
        const AperioHotConfigPanel(),
        const SizedBox(height: 12),
        const UiNodeProbeCard(),
      ],
    );
  }
}

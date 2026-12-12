// ignore_for_file: file_names

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../main/navigation/AppNavigationModels.dart';
import '../../main/screens/OperitScreens.dart';
import '../../main/screens/ScreenRouteRegistry.dart';
import '../settings/app_access/AppAccessStore.dart';
import '../settings/assistant_identity/AssistantIdentityStore.dart';
import '../settings/models/SettingsModels.dart';

/// 功能中心: the switches that have no other home, as plain grouped
/// list rows on the settings home (early-version list style, no
/// square cards).
///
/// Embedded only in the workbench — settings home no longer carries a
/// second copy, and pure jump cards （模型/用量/插件/工作流/角色/记忆…)
/// were removed because those destinations already have their own
/// entries. Each remaining card shows the *real* state (read from the
/// same stores the settings pages use) and toggles right on the card
/// through load -> copyWith -> save, so nothing else in the identity
/// file is touched; 专属助手 / Shizuku 测试 deep-link with a
/// [SettingsAnchor] so the settings page scrolls straight to the
/// section where their detailed controls live, instead of dropping
/// the user at the top of 全局行为 to hunt for them.
class FeatureCenter extends StatefulWidget {
  const FeatureCenter({super.key});

  @override
  State<FeatureCenter> createState() => _FeatureCenterState();
}

class _FeatureCenterState extends State<FeatureCenter> {
  static const _assistantChannel = MethodChannel('app.operit/assistant');
  // 固定浅蓝水彩主题色（见 OperitTheme.dart），状态字也用深蓝不用旧暖橙。
  static const _accent = Color(0xFF5E9CC4);
  static const _status = Color(0xFF2E5A7A);

  @override
  void initState() {
    super.initState();
    unawaited(AssistantIdentityStore.load());
    unawaited(AppAccessStore.load());
  }

  void _openSettings(SettingsCategory category, {SettingsAnchor? anchor}) {
    final entry = ScreenRouteRegistry.toEntry(
      screen: SettingsScreenRoute(category: category, anchor: anchor),
    );
    AppRouterGateway.navigate(
      routeId: entry.routeId,
      args: entry.args,
      source: entry.source,
    );
  }

  void _message(String text) {
    if (!mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(
      SnackBar(content: Text(text), behavior: SnackBarBehavior.floating),
    );
  }

  Future<void> _saveIdentity(AssistantIdentity next) =>
      AssistantIdentityStore.save(next);

  Future<void> _channel(String method) async {
    try {
      await _assistantChannel.invokeMethod<bool>(method);
    } catch (_) {
      // Desktop/tests have no assistant channel; the saved switch state
      // still applies next launch on Android.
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
      _message('还差悬浮窗权限：打开「显示在其他应用上层」后光点才会出现');
      await _channel('openOverlaySettings');
      return;
    }
    await _channel('showFloatingDot');
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<AssistantIdentity>(
      valueListenable: AssistantIdentityStore.current,
      builder: (context, identity, _) {
        return ValueListenableBuilder<AppAccessConfig>(
          valueListenable: AppAccessStore.current,
          builder: (context, access, _) =>
              _buildSections(context, identity, access),
        );
      },
    );
  }

  Widget _buildSections(
    BuildContext context,
    AssistantIdentity identity,
    AppAccessConfig access,
  ) {
    final wakeWord = identity.wakeWords.isEmpty
        ? '小欧小欧'
        : identity.wakeWords.first;
    final assistantName = identity.assistantName.trim().isEmpty
        ? '未命名'
        : identity.assistantName.trim();
    final accessStatus = access.restrictToSelected
        ? '仅允许已选 ${access.allowedApps.length} 个应用'
        : access.deniedApps.isEmpty
        ? '全部应用可操作'
        : '已屏蔽 ${access.deniedApps.length} 个应用';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        _section(context, '语音与唤醒', <Widget>[
          _row(
          context,
          icon: Icons.mic_none_outlined,
          title: '后台常驻唤醒',
          subtitle: '息屏喊「$wakeWord」直接说话',
          value: identity.backgroundWakeEnabled,
          onChanged: (value) async {
            await _saveIdentity(
              identity.copyWith(backgroundWakeEnabled: value),
            );
            await _channel(value ? 'startBackgroundWake' : 'stopBackgroundWake');
          },
          onTap: () => _openSettings(SettingsCategory.globalBehavior),
        ),
          _row(
          context,
          icon: Icons.record_voice_over_outlined,
          title: '自动朗读回答',
          subtitle: '每条新回答自动读出来，可随时停止',
          value: identity.autoReadReplies,
          onChanged: (value) =>
              _saveIdentity(identity.copyWith(autoReadReplies: value)),
          onTap: () => _openSettings(SettingsCategory.globalBehavior),
        ),
        ]),
        _section(context, '悬浮与形象', <Widget>[
          _row(
          context,
          icon: Icons.lightbulb_outline,
          title: '悬浮小光点',
          subtitle: '常驻光点，点开小窗打字/看进程，长按语音',
          value: identity.floatingDotEnabled,
          onChanged: (value) async {
            await _saveIdentity(identity.copyWith(floatingDotEnabled: value));
            await _toggleDot(value);
          },
          onTap: () => _openSettings(SettingsCategory.globalBehavior),
        ),
          _row(
          context,
          icon: Icons.picture_in_picture_alt_outlined,
          title: '操作悬浮小窗',
          subtitle: '它操作其他应用时缩成小窗，可看可停',
          value: identity.floatingWindowEnabled,
          onChanged: (value) =>
              _saveIdentity(identity.copyWith(floatingWindowEnabled: value)),
          onTap: () => _openSettings(SettingsCategory.globalBehavior),
        ),
          _row(
          context,
          icon: Icons.face_outlined,
          title: '聊天双头像',
          subtitle: identity.aiAvatarImagePath.isNotEmpty
              ? '已用自定义图片，点进去换'
              : '预设「${assistantAvatarPresetNames[identity.aiAvatarStyle.clamp(0, assistantAvatarPresetNames.length - 1)]}」，点进去换',
          value: identity.showAvatars,
          onChanged: (value) =>
              _saveIdentity(identity.copyWith(showAvatars: value)),
          onTap: () => _openSettings(SettingsCategory.globalBehavior),
        ),
        ]),
        _section(context, '自动化与权限', <Widget>[
          _row(
          context,
          icon: Icons.apps_outlined,
          title: '应用接入',
          subtitle: '你选哪些应用它才能操作，硬拦截',
          status: accessStatus,
          value: access.restrictToSelected,
          onChanged: (value) async {
            if (value && access.allowedApps.isEmpty) {
              // Seeding needs the installed-app list, which lives on the
              // settings card; turning it on blind would block everything.
              _message('先去应用接入里选好应用，再开「仅允许已选」');
              _openSettings(SettingsCategory.globalBehavior);
              return;
            }
            await AppAccessStore.save(
              access.copyWith(restrictToSelected: value),
            );
          },
          onTap: () => _openSettings(SettingsCategory.globalBehavior),
        ),
          _row(
          context,
          icon: Icons.bolt_outlined,
          title: '无障碍通道',
          subtitle: '默认仅 Shizuku 一条路；打开后才可使用无障碍，关掉立即回到仅 Shizuku',
          status: identity.accessibilityEnabled ? '无障碍' : '仅 Shizuku',
          value: identity.accessibilityEnabled,
          onChanged: (value) =>
              _saveIdentity(identity.copyWith(accessibilityEnabled: value)),
          onTap: () => _openSettings(SettingsCategory.globalBehavior),
        ),
        ]),
        _section(context, '直达', <Widget>[
          _row(
            context,
            icon: Icons.badge_outlined,
            title: '专属助手',
            subtitle: '「$assistantName」· 唤醒词「$wakeWord」',
            status: identity.wakeEnabled ? '唤醒已开' : '唤醒已关',
            onTap: () => _openSettings(
              SettingsCategory.globalBehavior,
              anchor: SettingsAnchor.assistant,
            ),
          ),
          _row(
            context,
            icon: Icons.screen_search_desktop_outlined,
            title: 'Shizuku 读界面测试',
            subtitle: '免无障碍读按钮与坐标',
            status: '去测试',
            onTap: () => _openSettings(
              SettingsCategory.globalBehavior,
              anchor: SettingsAnchor.shizukuProbe,
            ),
          ),
        ]),
      ],
    );
  }

  /// One type per section: small title + one grouped list container.
  Widget _section(BuildContext context, String title, List<Widget> rows) {
    final colorScheme = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 18, 4, 8),
          child: Text(
            title,
            style: Theme.of(context).textTheme.titleSmall?.copyWith(
              fontWeight: FontWeight.w700,
              color: colorScheme.onSurfaceVariant,
            ),
          ),
        ),
        Material(
          color: colorScheme.surfaceContainerLow,
          borderRadius: BorderRadius.circular(16),
          clipBehavior: Clip.antiAlias,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              for (var i = 0; i < rows.length; i++) ...<Widget>[
                if (i > 0)
                  Divider(
                    height: 1,
                    thickness: 1,
                    indent: 62,
                    endIndent: 14,
                    color: colorScheme.outlineVariant.withValues(alpha: 0.35),
                  ),
                rows[i],
              ],
            ],
          ),
        ),
      ],
    );
  }

  /// Plain list row: icon tile, title + subtitle, switch or chevron.
  Widget _row(
    BuildContext context, {
    required IconData icon,
    required String title,
    required String subtitle,
    required VoidCallback onTap,
    bool? value,
    ValueChanged<bool>? onChanged,
    String? status,
  }) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final subtitleText = status == null || value == null
        ? subtitle
        : '$subtitle · $status';
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 11, 10, 11),
        child: Row(
          children: <Widget>[
            Container(
              width: 36,
              height: 36,
              decoration: BoxDecoration(
                color: _accent.withValues(alpha: isDark ? 0.3 : 0.13),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Icon(icon, color: _accent, size: 20),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodyLarge?.copyWith(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subtitleText,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
            if (value != null && onChanged != null)
              Switch(value: value, onChanged: onChanged)
            else ...<Widget>[
              if (status != null)
                Text(
                  status,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: _status,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              Icon(
                Icons.chevron_right_rounded,
                size: 20,
                color: theme.colorScheme.onSurfaceVariant.withValues(
                  alpha: 0.6,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

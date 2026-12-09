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

/// 功能中心: the switches that have no other home, in one place.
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
  static const _teal = Color(0xFF0E9BB5);
  static const _warm = Color(0xFFC2410C);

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
        _sectionTitle(context, '语音与唤醒'),
        _card(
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
        _card(
          context,
          icon: Icons.record_voice_over_outlined,
          title: '自动朗读回答',
          subtitle: '每条新回答自动读出来，可随时停止',
          value: identity.autoReadReplies,
          onChanged: (value) =>
              _saveIdentity(identity.copyWith(autoReadReplies: value)),
          onTap: () => _openSettings(SettingsCategory.globalBehavior),
        ),
        _sectionTitle(context, '悬浮与形象'),
        _card(
          context,
          icon: Icons.lightbulb_outline,
          title: '悬浮小光点',
          subtitle: '常驻光点，点开小窗打字/看进程，长按语音',
          value: identity.floatingDotEnabled,
          onChanged: (value) async {
            await _saveIdentity(identity.copyWith(floatingDotEnabled: value));
            await _channel(value ? 'showFloatingDot' : 'hideFloatingDot');
          },
          onTap: () => _openSettings(SettingsCategory.globalBehavior),
        ),
        _card(
          context,
          icon: Icons.picture_in_picture_alt_outlined,
          title: '操作悬浮小窗',
          subtitle: '它操作其他应用时缩成小窗，可看可停',
          value: identity.floatingWindowEnabled,
          onChanged: (value) =>
              _saveIdentity(identity.copyWith(floatingWindowEnabled: value)),
          onTap: () => _openSettings(SettingsCategory.globalBehavior),
        ),
        _card(
          context,
          icon: Icons.face_outlined,
          title: '虚拟形象 / 双头像',
          subtitle: identity.aiAvatarImagePath.isNotEmpty
              ? '已用自定义图片，点进去换'
              : '预设「${assistantAvatarPresetNames[identity.aiAvatarStyle.clamp(0, assistantAvatarPresetNames.length - 1)]}」，点进去换',
          value: identity.showAvatars,
          onChanged: (value) =>
              _saveIdentity(identity.copyWith(showAvatars: value)),
          onTap: () => _openSettings(SettingsCategory.globalBehavior),
        ),
        _sectionTitle(context, '自动化与权限'),
        _card(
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
        _card(
          context,
          icon: Icons.bolt_outlined,
          title: '仅 Shizuku 模式',
          subtitle: '界面读取/操作全走 Shizuku，不再提示无障碍关闭',
          status: identity.shizukuOnlyMode ? '已开启' : '双后端',
          value: identity.shizukuOnlyMode,
          onChanged: (value) =>
              _saveIdentity(identity.copyWith(shizukuOnlyMode: value)),
          onTap: () => _openSettings(SettingsCategory.globalBehavior),
        ),
        _sectionTitle(context, '直达'),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Expanded(
              child: _squareCard(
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
            ),
            const SizedBox(width: 10),
            Expanded(
              child: _squareCard(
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
            ),
          ],
        ),
      ],
    );
  }

  Widget _sectionTitle(BuildContext context, String title) {
    return Padding(
      padding: const EdgeInsets.only(top: 18, bottom: 8),
      child: Text(
        title,
        style: Theme.of(
          context,
        ).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700),
      ),
    );
  }

  /// 无开关的直达项做成方框卡（像核心模块），一眼看完。
  Widget _squareCard(
    BuildContext context, {
    required IconData icon,
    required String title,
    required String subtitle,
    required String status,
    required VoidCallback onTap,
  }) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final cardColor = Color.alphaBlend(
      (isDark ? const Color(0xFF4A3623) : const Color(0xFFFFF6E8)).withValues(
        alpha: isDark ? 0.45 : 0.8,
      ),
      theme.colorScheme.surfaceContainerLow,
    );
    return Material(
      color: cardColor,
      borderRadius: BorderRadius.circular(20),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(20),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: _teal.withValues(alpha: isDark ? 0.3 : 0.13),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(icon, color: _teal, size: 22),
              ),
              const SizedBox(height: 10),
              Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                subtitle,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 6),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(
                  color: _warm.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  status,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: _warm,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _card(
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
    final cardColor = Color.alphaBlend(
      (isDark ? const Color(0xFF4A3623) : const Color(0xFFFFF6E8)).withValues(
        alpha: isDark ? 0.45 : 0.8,
      ),
      theme.colorScheme.surfaceContainerLow,
    );
    final on = value ?? false;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
        color: cardColor,
        borderRadius: BorderRadius.circular(18),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(18),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
            child: Row(
              children: <Widget>[
                Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: _teal.withValues(alpha: isDark ? 0.3 : 0.13),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Icon(icon, color: _teal, size: 22),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Row(
                        children: <Widget>[
                          Flexible(
                            child: Text(
                              title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.titleSmall?.copyWith(
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                          if (value != null) ...<Widget>[
                            const SizedBox(width: 8),
                            Container(
                              width: 8,
                              height: 8,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: on
                                    ? _teal
                                    : theme.colorScheme.outlineVariant,
                              ),
                            ),
                            const SizedBox(width: 4),
                            Text(
                              on ? '已开' : '已关',
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: on
                                    ? _teal
                                    : theme.colorScheme.onSurfaceVariant,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ],
                      ),
                      const SizedBox(height: 2),
                      Text(
                        subtitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                      if (status != null) ...<Widget>[
                        const SizedBox(height: 4),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: _warm.withValues(alpha: 0.12),
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Text(
                            status,
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: _warm,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                if (value != null && onChanged != null)
                  Switch(value: value, onChanged: onChanged)
                else
                  Icon(
                    Icons.chevron_right,
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

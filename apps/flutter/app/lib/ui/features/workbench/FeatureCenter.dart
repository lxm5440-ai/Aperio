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

/// 功能中心: every hidden capability in one intuitive place.
///
/// Each card shows an icon, a one-line explanation and the *real* state
/// (read from the same stores the settings pages use). Common switches
/// toggle right on the card through load -> copyWith -> save, so nothing
/// else in the identity file is touched; the rest deep-link to the
/// original settings category / plugin route. No fake switches: features
/// without a switch (model auto-fallback, Canvas) are explanation cards
/// that jump to where they live.
class FeatureCenter extends StatefulWidget {
  const FeatureCenter({super.key, this.onOpenSettingsCategory});

  /// When hosted inside Settings, open the category in-place instead of
  /// pushing a new settings route.
  final ValueChanged<SettingsCategory>? onOpenSettingsCategory;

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

  void _openSettings(SettingsCategory category) {
    final inPlace = widget.onOpenSettingsCategory;
    if (inPlace != null) {
      inPlace(category);
      return;
    }
    final entry = ScreenRouteRegistry.toEntry(
      screen: SettingsScreenRoute(category: category),
    );
    AppRouterGateway.navigate(
      routeId: entry.routeId,
      args: entry.args,
      source: entry.source,
    );
  }

  void _openRoute(String routeId, String title) {
    if (AppRouteDiscoveryGateway.contains(routeId)) {
      AppRouterGateway.navigate(routeId: routeId);
      return;
    }
    _message('「$title」尚未启用，已为你打开包管理');
    AppRouterGateway.navigate(routeId: 'native.package_manager');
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
        _card(
          context,
          icon: Icons.badge_outlined,
          title: '专属助手',
          subtitle: '名字「$assistantName」· 唤醒词「$wakeWord」· 灵敏度与测试日志',
          status: identity.wakeEnabled ? '唤醒已开' : '唤醒已关',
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
        _card(
          context,
          icon: Icons.screen_search_desktop_outlined,
          title: 'Shizuku 读界面测试',
          subtitle: '免无障碍读按钮文字与坐标，含唤醒日志复制',
          status: '去测试',
          onTap: () => _openSettings(SettingsCategory.globalBehavior),
        ),
        _card(
          context,
          icon: Icons.admin_panel_settings_outlined,
          title: '工具与权限',
          subtitle: 'AI 权限模式、MCP 超时与授权清单',
          status: '去设置',
          onTap: () => _openSettings(SettingsCategory.tools),
        ),
        _sectionTitle(context, '模型与用量'),
        _card(
          context,
          icon: Icons.swap_horiz_outlined,
          title: '模型自动切换',
          subtitle: '限流/额度不足时自动切备用云端模型重试',
          status: '恒开',
          onTap: () => _openSettings(SettingsCategory.model),
        ),
        _card(
          context,
          icon: Icons.smart_toy_outlined,
          title: '模型与语音',
          subtitle: '云端模型、看图模型、TTS/STT 配置',
          status: '去设置',
          onTap: () => _openSettings(SettingsCategory.model),
        ),
        _card(
          context,
          icon: Icons.memory_outlined,
          title: '本地语音模型',
          subtitle: '本地识别/朗读小模型下载与管理',
          status: '去设置',
          onTap: () => _openSettings(SettingsCategory.localModels),
        ),
        _card(
          context,
          icon: Icons.query_stats_outlined,
          title: 'Token 用量',
          subtitle: '今日用量、额度与费用统计',
          status: '查看',
          onTap: () => _openSettings(SettingsCategory.usage),
        ),
        _sectionTitle(context, '对话增强'),
        _card(
          context,
          icon: Icons.article_outlined,
          title: 'Canvas 画布',
          subtitle: '对话顶栏打开，预览/编辑最后一条回复',
          status: '去对话',
          onTap: () => AppRouterGateway.navigate(routeId: 'native.ai_chat'),
        ),
        _card(
          context,
          icon: Icons.bolt_outlined,
          title: '快捷词条',
          subtitle: '输入框上方 chips，可改可删、按内容推荐',
          status: '去对话',
          onTap: () => AppRouterGateway.navigate(routeId: 'native.ai_chat'),
        ),
        _sectionTitle(context, '扩展与数据'),
        _card(
          context,
          icon: Icons.extension_outlined,
          title: '插件 / MCP / 市场',
          subtitle: '全部插件保留，启用、安装与市场都在这',
          status: '打开',
          onTap: () =>
              AppRouterGateway.navigate(routeId: 'native.package_manager'),
        ),
        _card(
          context,
          icon: Icons.account_tree_outlined,
          title: '工作流',
          subtitle: '自动化流程与执行记录',
          status: '打开',
          onTap: () => _openRoute(
            'toolpkg:com.operit.workflow:ui:workflow',
            '工作流',
          ),
        ),
        _card(
          context,
          icon: Icons.person_outline,
          title: '角色卡',
          subtitle: '创建角色、群聊与人设',
          status: '打开',
          onTap: () => _openRoute(
            'toolpkg:com.operit.character_cards:ui:main',
            '角色卡',
          ),
        ),
        _card(
          context,
          icon: Icons.psychology_outlined,
          title: '记忆中心',
          subtitle: '每个角色的记忆库',
          status: '打开',
          onTap: () => _openRoute(
            'toolpkg:com.operit.character_cards:ui:memory',
            '记忆中心',
          ),
        ),
        _card(
          context,
          icon: Icons.backup_outlined,
          title: '数据备份与同步',
          subtitle: '会话导出、快照导入、诊断日志',
          status: '去设置',
          onTap: () => _openSettings(SettingsCategory.data),
        ),
        _card(
          context,
          icon: Icons.palette_outlined,
          title: '外观与主题',
          subtitle: '暖色治愈/青蓝、壁纸、气泡与字体',
          status: '去设置',
          onTap: () => _openSettings(SettingsCategory.appearance),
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

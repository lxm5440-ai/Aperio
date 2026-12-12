// ignore_for_file: file_names

import 'package:flutter/material.dart';

import '../../../../l10n/generated/app_localizations.dart';

/// Defines host-owned settings; plugin editors register their own navigation.
enum SettingsCategory {
  profile,
  model,
  localModels,
  usage,
  tts,
  tools,
  workspace,
  globalBehavior,
  appearance,
  data,
  taskLog,
  accessLinks,
  about,
}

/// A named subpage inside a settings category that a deep link can open
/// straight away, so direct-entry cards （功能中心's 专属助手 / Shizuku 测试）
/// land on their controls instead of the category entry list.
/// Both current anchors live in [SettingsCategory.globalBehavior]:
/// [assistant] is the 专属助手 subpage, [shizukuProbe] is the 备份与检测
/// subpage holding the Shizuku 读界面测试 card.
enum SettingsAnchor {
  assistant,
  shizukuProbe,
}

class SettingsCategorySpec {
  const SettingsCategorySpec({
    required this.title,
    required this.subtitle,
    required this.description,
    required this.icon,
  });

  final String title;
  final String subtitle;
  final String description;
  final IconData icon;

  /// Resolves the localized presentation specification for a category.
  static SettingsCategorySpec of(
    SettingsCategory category,
    AppLocalizations l10n,
  ) {
    return switch (category) {
      SettingsCategory.profile => SettingsCategorySpec(
        title: l10n.settingsUserProfileTitle,
        subtitle: l10n.settingsUserProfileSubtitle,
        description: l10n.settingsUserProfileDescription,
        icon: Icons.account_circle_outlined,
      ),
      SettingsCategory.model => SettingsCategorySpec(
        title: l10n.settingsCategoryModelTitle,
        subtitle: l10n.settingsCategoryModelSubtitle,
        description: l10n.settingsCategoryModelDescription,
        icon: Icons.smart_toy_outlined,
      ),
      SettingsCategory.localModels => SettingsCategorySpec(
        title: l10n.settingsCategoryLocalModelsTitle,
        subtitle: l10n.settingsCategoryLocalModelsSubtitle,
        description: l10n.settingsCategoryLocalModelsDescription,
        icon: Icons.memory_outlined,
      ),
      SettingsCategory.usage => SettingsCategorySpec(
        title: l10n.settingsUsageReportTitle,
        subtitle: l10n.settingsUsageReportSubtitle,
        description: l10n.settingsDataDetailedStatsDescription,
        icon: Icons.query_stats_outlined,
      ),
      SettingsCategory.tts => SettingsCategorySpec(
        title: l10n.settingsCategorySpeechTitle,
        subtitle: l10n.settingsCategorySpeechSubtitle,
        description: l10n.settingsCategorySpeechDescription,
        icon: Icons.record_voice_over_outlined,
      ),
      SettingsCategory.tools => SettingsCategorySpec(
        title: l10n.settingsCategoryToolsTitle,
        subtitle: l10n.settingsCategoryToolsSubtitle,
        description: l10n.settingsCategoryToolsDescription,
        icon: Icons.admin_panel_settings_outlined,
      ),
      SettingsCategory.workspace => SettingsCategorySpec(
        title: l10n.settingsCategoryWorkspaceTitle,
        subtitle: l10n.settingsCategoryWorkspaceSubtitle,
        description: l10n.settingsCategoryWorkspaceDescription,
        icon: Icons.folder_outlined,
      ),
      // Hardcoded like 任务日志： the old 全局行为 page is presented as
      // 助手与手机操控 under 能力， so the home list stays short.
      SettingsCategory.globalBehavior => const SettingsCategorySpec(
        title: '助手与手机操控',
        subtitle: '专属助手 · 语音与悬浮 · 应用接入',
        description: '助手、唤醒、光点与应用接入',
        icon: Icons.smart_toy_outlined,
      ),
      SettingsCategory.appearance => SettingsCategorySpec(
        title: l10n.settingsCategoryAppearanceTitle,
        subtitle: l10n.settingsCategoryAppearanceSubtitle,
        description: l10n.settingsCategoryAppearanceDescription,
        icon: Icons.palette_outlined,
      ),
      SettingsCategory.data => SettingsCategorySpec(
        title: l10n.settingsCategoryDataTitle,
        subtitle: l10n.settingsCategoryDataSubtitle,
        description: l10n.settingsCategoryDataDescription,
        icon: Icons.backup_outlined,
      ),
      // Hardcoded like the settings group titles; this page is a
      // local audit log, not yet localized.
      SettingsCategory.taskLog => const SettingsCategorySpec(
        title: '任务日志',
        subtitle: '每次任务的路径与判定',
        description: '任务过程与判定（已脱敏）',
        icon: Icons.receipt_long_outlined,
      ),
      SettingsCategory.accessLinks => SettingsCategorySpec(
        title: l10n.settingsCategoryAccessLinksTitle,
        subtitle: l10n.settingsCategoryAccessLinksSubtitle,
        description: l10n.settingsCategoryAccessLinksDescription,
        icon: Icons.devices_outlined,
      ),
      SettingsCategory.about => SettingsCategorySpec(
        title: l10n.settingsCategoryAboutTitle,
        subtitle: l10n.settingsCategoryAboutSubtitle,
        description: l10n.settingsCategoryAboutDescription,
        icon: Icons.info_outline,
      ),
    };
  }
}

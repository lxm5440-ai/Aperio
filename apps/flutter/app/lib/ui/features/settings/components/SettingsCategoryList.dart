// ignore_for_file: file_names

import 'package:flutter/material.dart';

import '../../../../l10n/generated/app_localizations.dart';
import '../models/SettingsModels.dart';

/// Settings home / sidebar, early-version list style: every group is
/// one section (one type per section) shown as a plain grouped list —
/// small section title, one rounded container, icon + title rows with
/// dividers and a chevron. No overview square cards, no tab chips;
/// all existing categories are visible by scrolling, nothing new added.
class SettingsCategoryList extends StatelessWidget {
  const SettingsCategoryList({
    super.key,
    required this.selectedCategory,
    required this.onCategorySelected,
    this.isPhoneHome = true,
  });

  final SettingsCategory? selectedCategory;
  final ValueChanged<SettingsCategory> onCategorySelected;

  /// Phone home hides Token 用量 (its entry lives at the chat top bar,
  /// one entry per function); the wide sidebar has no chat top bar,
  /// so it keeps the usage row.
  final bool isPhoneHome;

  static const List<_SettingsCategoryGroup> _groups =
      <_SettingsCategoryGroup>[
        _SettingsCategoryGroup(
          title: 'AI与模型',
          categories: <SettingsCategory>[
            SettingsCategory.profile,
            SettingsCategory.model,
            SettingsCategory.tts,
            SettingsCategory.localModels,
            SettingsCategory.usage,
          ],
        ),
        _SettingsCategoryGroup(
          title: '工具与权限',
          categories: <SettingsCategory>[
            SettingsCategory.tools,
            SettingsCategory.workspace,
          ],
        ),
        _SettingsCategoryGroup(
          title: '显示与交互',
          categories: <SettingsCategory>[
            SettingsCategory.globalBehavior,
            SettingsCategory.appearance,
          ],
        ),
        _SettingsCategoryGroup(
          title: '数据与系统',
          categories: <SettingsCategory>[
            SettingsCategory.accessLinks,
            SettingsCategory.data,
            SettingsCategory.taskLog,
            SettingsCategory.about,
          ],
        ),
      ];

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        for (final group in _groups) ...<Widget>[
          _groupTitle(context, group.title),
          _groupContainer(context, group, l10n),
        ],
      ],
    );
  }

  Widget _groupTitle(BuildContext context, String title) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 18, 4, 8),
      child: Text(
        title,
        style: Theme.of(context).textTheme.titleSmall?.copyWith(
          fontWeight: FontWeight.w700,
          color: Theme.of(context).colorScheme.onSurfaceVariant,
        ),
      ),
    );
  }

  Widget _groupContainer(
    BuildContext context,
    _SettingsCategoryGroup group,
    AppLocalizations l10n,
  ) {
    final colorScheme = Theme.of(context).colorScheme;
    final visible = group.categories
        .where(
          (category) =>
              !isPhoneHome || category != SettingsCategory.usage,
        )
        .toList(growable: false);
    return Material(
      color: colorScheme.surfaceContainerLow,
      borderRadius: BorderRadius.circular(16),
      clipBehavior: Clip.antiAlias,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          for (var i = 0; i < visible.length; i++) ...<Widget>[
            if (i > 0)
              Divider(
                height: 1,
                thickness: 1,
                indent: 62,
                endIndent: 14,
                color: colorScheme.outlineVariant.withValues(alpha: 0.35),
              ),
            SettingsCategoryTile(
              spec: SettingsCategorySpec.of(visible[i], l10n),
              colorIndex: visible[i].index,
              selected: selectedCategory == visible[i],
              onTap: () => onCategorySelected(visible[i]),
            ),
          ],
        ],
      ),
    );
  }
}

class _SettingsCategoryGroup {
  const _SettingsCategoryGroup({required this.title, required this.categories});

  final String title;
  final List<SettingsCategory> categories;
}

/// One plain list row: colored icon tile, title + subtitle, chevron.
class SettingsCategoryTile extends StatelessWidget {
  const SettingsCategoryTile({
    super.key,
    required this.spec,
    required this.selected,
    required this.onTap,
    this.colorIndex = 0,
  });

  final SettingsCategorySpec spec;
  final bool selected;
  final VoidCallback onTap;
  final int colorIndex;

  static const List<Color> _tileColors = <Color>[
    Color(0xFF7C5CFC),
    Color(0xFF2F7CF6),
    Color(0xFF18A957),
    Color(0xFFF2994A),
    Color(0xFF0E9BB5),
    Color(0xFFEB5757),
  ];

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final tileColor = _tileColors[colorIndex % _tileColors.length];
    return Ink(
      color: selected
          ? colorScheme.secondaryContainer.withValues(alpha: 0.55)
          : Colors.transparent,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 11, 10, 11),
          child: Row(
            children: <Widget>[
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: tileColor,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(spec.icon, size: 20, color: Colors.white),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      spec.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodyLarge?.copyWith(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      spec.subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              Icon(
                Icons.chevron_right_rounded,
                size: 20,
                color: colorScheme.onSurfaceVariant.withValues(alpha: 0.6),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

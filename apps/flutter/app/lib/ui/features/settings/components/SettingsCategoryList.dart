// ignore_for_file: file_names

import 'package:flutter/material.dart';
import 'package:operit_ui/operit_ui.dart';

import '../../../../l10n/generated/app_localizations.dart';
import '../../../theme/OperitGlassSurface.dart';
import '../models/SettingsModels.dart';
import 'SettingsOverviewCards.dart';

/// Settings home / sidebar: overview cards (phone only), tab chips for the
/// four category groups, and the active group's entries in one grouped
/// card container with dividers between rows.
class SettingsCategoryList extends StatefulWidget {
  const SettingsCategoryList({
    super.key,
    required this.selectedCategory,
    required this.onCategorySelected,
    this.showOverviewCards = true,
  });

  final SettingsCategory? selectedCategory;
  final ValueChanged<SettingsCategory> onCategorySelected;

  /// The wide sidebar hides the overview cards; the detail pane already
  /// shows the model / usage information.
  final bool showOverviewCards;

  @override
  State<SettingsCategoryList> createState() => _SettingsCategoryListState();
}

class _SettingsCategoryListState extends State<SettingsCategoryList> {
  // Tab titles are hardcoded zh, like the AssistantIdentity card; entry
  // titles/subtitles still come from SettingsCategorySpec + l10n.
  static const List<_SettingsCategoryGroup> _groups =
      <_SettingsCategoryGroup>[
        _SettingsCategoryGroup(
          title: 'AI与模型',
          categories: <SettingsCategory>[
            SettingsCategory.profile,
            SettingsCategory.model,
            SettingsCategory.localModels,
            SettingsCategory.usage,
            SettingsCategory.tts,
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
            SettingsCategory.about,
          ],
        ),
      ];

  late int _selectedTabIndex = _tabIndexFor(widget.selectedCategory);

  static int _tabIndexFor(SettingsCategory? category) {
    if (category == null) {
      return 0;
    }
    final index = _groups.indexWhere(
      (group) => group.categories.contains(category),
    );
    return index < 0 ? 0 : index;
  }

  @override
  void didUpdateWidget(covariant SettingsCategoryList oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Follow programmatic selection changes (e.g. wide layout deep links);
    // manual tab taps do not change selectedCategory, so they stick.
    if (widget.selectedCategory != oldWidget.selectedCategory &&
        widget.selectedCategory != null) {
      _selectedTabIndex = _tabIndexFor(widget.selectedCategory);
    }
  }

  void _handleCategorySelected(SettingsCategory category) {
    final tabIndex = _tabIndexFor(category);
    if (tabIndex != _selectedTabIndex) {
      setState(() {
        _selectedTabIndex = tabIndex;
      });
    }
    widget.onCategorySelected(category);
  }

  /// Shares one control blur across the non-overlapping category tiles.
  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final colorScheme = Theme.of(context).colorScheme;
    final group = _groups[_selectedTabIndex];
    // 当前模型 / 今日 Token 只保留顶部概览卡一处入口，列表里不再重复；
    // 宽屏隐藏概览卡时列表条目照常显示，保证入口不丢。
    final visibleCategories = group.categories
        .where(
          (category) =>
              !widget.showOverviewCards ||
              (category != SettingsCategory.model &&
                  category != SettingsCategory.usage),
        )
        .toList(growable: false);
    return ThemeGlassSurfaceGroup(
      child: ListView(
        padding: const EdgeInsets.fromLTRB(12, 12, 12, 16),
        children: <Widget>[
          if (widget.showOverviewCards) ...<Widget>[
            SettingsOverviewCards(
              onCategorySelected: _handleCategorySelected,
            ),
            const SizedBox(height: 14),
          ],
          // 功能中心只在工作台内嵌一份，设置首页不再放副本，避免入口重复。
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: <Widget>[
                for (var i = 0; i < _groups.length; i++) ...<Widget>[
                  if (i > 0) const SizedBox(width: 8),
                  _SettingsTabChip(
                    title: _groups[i].title,
                    selected: i == _selectedTabIndex,
                    onTap: () {
                      if (i != _selectedTabIndex) {
                        setState(() {
                          _selectedTabIndex = i;
                        });
                      }
                    },
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 12),
          OperitGlassSurface(
            color: colorScheme.surfaceContainerHighest.withValues(
              alpha: 0.34,
            ),
            layer: OperitGlassSurfaceLayer.control,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(
              color: colorScheme.outlineVariant.withValues(alpha: 0.18),
            ),
            material: true,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                for (var i = 0; i < visibleCategories.length; i++) ...<Widget>[
                  if (i > 0)
                    Divider(
                      height: 1,
                      thickness: 1,
                      indent: 62,
                      endIndent: 12,
                      color: colorScheme.outlineVariant.withValues(
                        alpha: 0.35,
                      ),
                    ),
                  SettingsCategoryTile(
                    spec: SettingsCategorySpec.of(visibleCategories[i], l10n),
                    selected:
                        widget.selectedCategory == visibleCategories[i],
                    onTap: () =>
                        _handleCategorySelected(visibleCategories[i]),
                  ),
                ],
              ],
            ),
          ),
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

class _SettingsTabChip extends StatelessWidget {
  const _SettingsTabChip({
    required this.title,
    required this.selected,
    required this.onTap,
  });

  final String title;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    return Material(
      color: Colors.transparent,
      child: Ink(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(999),
          color: selected
              ? colorScheme.secondaryContainer
              : colorScheme.surfaceContainerHighest.withValues(alpha: 0.34),
          border: Border.all(
            color: selected
                ? colorScheme.secondary.withValues(alpha: 0.24)
                : colorScheme.outlineVariant.withValues(alpha: 0.18),
          ),
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(999),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            child: Text(
              title,
              maxLines: 1,
              style: theme.textTheme.labelLarge?.copyWith(
                color: selected
                    ? colorScheme.onSecondaryContainer
                    : colorScheme.onSurfaceVariant,
                fontWeight: FontWeight.w800,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// One row inside the grouped card container; the container owns the
/// surface/border, rows only paint their selected background.
class SettingsCategoryTile extends StatelessWidget {
  const SettingsCategoryTile({
    super.key,
    required this.spec,
    required this.selected,
    required this.onTap,
  });

  final SettingsCategorySpec spec;
  final bool selected;
  final VoidCallback onTap;

  /// Builds a selectable tile for one settings category.
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final foreground = selected
        ? colorScheme.onSecondaryContainer
        : colorScheme.onSurface;
    return Ink(
      color: selected
          ? colorScheme.secondaryContainer.withValues(alpha: 0.65)
          : Colors.transparent,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 10, 10),
          child: Row(
            children: <Widget>[
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(13),
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: <Color>[
                      colorScheme.primary.withValues(alpha: 0.20),
                      colorScheme.secondary.withValues(alpha: 0.12),
                    ],
                  ),
                ),
                child: Icon(
                  spec.icon,
                  size: 19,
                  color: selected ? foreground : colorScheme.primary,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      spec.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: foreground,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      spec.subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: selected
                            ? foreground
                            : foreground.withValues(alpha: 0.70),
                      ),
                    ),
                  ],
                ),
              ),
              Icon(
                Icons.chevron_right_rounded,
                size: 20,
                color: foreground.withValues(alpha: 0.45),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

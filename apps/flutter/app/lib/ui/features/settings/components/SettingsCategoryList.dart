// ignore_for_file: file_names

import 'package:flutter/material.dart';

import '../../../../l10n/generated/app_localizations.dart';
import '../models/SettingsModels.dart';

/// Settings home / sidebar, early-version list style: every group is
/// one section (one type per section) shown as a plain grouped list —
/// small section title, one rounded container, icon + title rows with
/// dividers and a chevron. No overview square cards, no tab chips;
/// all existing categories are visible by scrolling, nothing new added.
class SettingsCategoryList extends StatefulWidget {
  const SettingsCategoryList({
    super.key,
    required this.selectedCategory,
    required this.onCategorySelected,
    this.isPhoneHome = true,
    this.fillHeight = false,
  });

  final SettingsCategory? selectedCategory;
  final ValueChanged<SettingsCategory> onCategorySelected;

  /// Phone home hides Token 用量 (its entry lives at the chat top bar,
  /// one entry per function); the wide sidebar has no chat top bar,
  /// so it keeps the usage row.
  final bool isPhoneHome;

  /// Phone home: search box stays pinned at the very top while the
  /// category list scrolls under it, so it can never be lost.
  final bool fillHeight;

  @override
  State<SettingsCategoryList> createState() => _SettingsCategoryListState();
}

class _SettingsCategoryListState extends State<SettingsCategoryList> {
  final TextEditingController _searchController = TextEditingController();
  String _query = '';

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  /// Extra search words per category, so typing a switch's name
  /// （光点/虚拟形象/唤醒…) lands on the one page that owns it.
  static const Map<SettingsCategory, String> _keywords =
      <SettingsCategory, String>{
        SettingsCategory.profile: '个人资料 头像 昵称',
        SettingsCategory.model: '模型 api 密钥 供应商',
        SettingsCategory.tts: '语音 朗读 识别 麦克风',
        SettingsCategory.localModels: '本地模型 离线',
        SettingsCategory.usage: '用量 token 统计',
        SettingsCategory.tools: '工具 权限 插件 工具调用 打开应用 确认 询问',
        SettingsCategory.workspace: '工作区 终端 文件',
        SettingsCategory.globalBehavior:
            '专属助手 唤醒词 光点 悬浮光点 悬浮 虚拟形象 头像 自动朗读 无障碍 shizuku root 应用接入 设备型号 电池 停止 取消',
        SettingsCategory.appearance: '外观 主题 壁纸 字体 气泡 头像形状',
        SettingsCategory.accessLinks: '设备连接 远程',
        SettingsCategory.data: '数据 备份 导出 导入 任务日志 错误日志',
        SettingsCategory.taskLog: '任务日志 记录 历史',
        SettingsCategory.about: '关于 版本 更新',
      };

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
    final query = _query.trim().toLowerCase();
    bool matches(SettingsCategory category) {
      if (query.isEmpty) return true;
      final spec = SettingsCategorySpec.of(category, l10n);
      final haystack =
          '${spec.title} ${spec.subtitle} ${_keywords[category] ?? ''}'
              .toLowerCase();
      return haystack.contains(query);
    }

    final groups = <_SettingsCategoryGroup>[
      for (final group in _groups)
        if (group.categories.any(matches))
          _SettingsCategoryGroup(
            title: group.title,
            categories: group.categories.where(matches).toList(),
          ),
    ];
    final searchBox = Padding(
      padding: const EdgeInsets.only(top: 14, bottom: 2),
      child: TextField(
        controller: _searchController,
        onChanged: (value) => setState(() => _query = value),
        textInputAction: TextInputAction.search,
        decoration: InputDecoration(
          hintText: '搜索设置，如：光点、虚拟形象、唤醒、任务日志',
          prefixIcon: const Icon(Icons.search_rounded, size: 20),
          suffixIcon: _query.isEmpty
              ? null
              : IconButton(
                  icon: const Icon(Icons.close_rounded, size: 18),
                  tooltip: '清空搜索',
                  onPressed: () => setState(() {
                    _searchController.clear();
                    _query = '';
                  }),
                ),
          isDense: true,
          filled: true,
          fillColor: Theme.of(context).colorScheme.surfaceContainerLow,
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(14),
            borderSide: BorderSide.none,
          ),
        ),
      ),
    );
    final listChildren = <Widget>[
      if (groups.isEmpty)
        const Padding(
          padding: EdgeInsets.fromLTRB(4, 20, 4, 8),
          child: Text('没找到，换个词试试'),
        ),
      for (final group in groups) ...<Widget>[
        _groupTitle(context, group.title),
        _groupContainer(context, group, l10n),
      ],
      const SizedBox(height: 24),
    ];
    if (widget.fillHeight) {
      // Search pinned at the very top; only the list scrolls.
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          searchBox,
          Expanded(child: ListView(children: listChildren)),
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[searchBox, ...listChildren],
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
              !widget.isPhoneHome || category != SettingsCategory.usage,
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
              selected: widget.selectedCategory == visible[i],
              onTap: () => widget.onCategorySelected(visible[i]),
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

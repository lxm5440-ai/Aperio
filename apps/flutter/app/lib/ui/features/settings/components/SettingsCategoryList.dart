// ignore_for_file: file_names

import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';

import '../../../../core/application/OperitBuildIdentity.dart';
import '../../../../l10n/generated/app_localizations.dart';
import '../assistant_identity/AssistantIdentityStore.dart';
import '../models/SettingsModels.dart';

/// Settings home / sidebar: search pinned at the top, then the assistant
/// identity card (avatar + name + one status line, tapping opens 设备空间
/// where avatar/name are edited at the top — the card itself holds no
/// switches), then plain grouped lists in four
/// sections （AI与模型 / 能力 / 外观与交互 / 数据与系统）. Every existing
/// category stays reachable by scrolling; nothing new is invented and
/// each switch lives on exactly one category page.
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
  void initState() {
    super.initState();
    unawaited(AssistantIdentityStore.load());
  }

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
        SettingsCategory.accessLinks: '设备空间 设备连接 远程 头像 名字 小欧',
        SettingsCategory.data: '数据 备份 导出 导入 任务日志 错误日志',
        SettingsCategory.taskLog: '任务日志 记录 历史',
        SettingsCategory.about: '关于 版本 更新',
      };

  // Four sections only. The old 全局行为 page sits in 能力 as
  // 助手与手机操控 (entry list of small subpages); the identity card
  // above jumps to 设备空间 (avatar/name edit at its top), not there.
  // 个人资料 moves to 数据与系统 so the top card is the one identity
  // entry. Token 用量 stays hidden on the phone home (chat top bar).
  static const List<_SettingsCategoryGroup> _groups =
      <_SettingsCategoryGroup>[
        _SettingsCategoryGroup(
          title: 'AI与模型',
          categories: <SettingsCategory>[
            SettingsCategory.model,
            SettingsCategory.tts,
            SettingsCategory.localModels,
          ],
        ),
        _SettingsCategoryGroup(
          title: '能力',
          categories: <SettingsCategory>[
            SettingsCategory.globalBehavior,
            SettingsCategory.tools,
            SettingsCategory.workspace,
          ],
        ),
        _SettingsCategoryGroup(
          title: '外观与交互',
          categories: <SettingsCategory>[SettingsCategory.appearance],
        ),
        _SettingsCategoryGroup(
          title: '数据与系统',
          categories: <SettingsCategory>[
            SettingsCategory.profile,
            SettingsCategory.accessLinks,
            SettingsCategory.data,
            SettingsCategory.taskLog,
            SettingsCategory.usage,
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
      if (query.isEmpty) ...<Widget>[
        const SizedBox(height: 12),
        _AssistantIdentityHeader(
          onTap: () =>
              widget.onCategorySelected(SettingsCategory.accessLinks),
        ),
      ],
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
    Color(0xFF5E9CC4),
    Color(0xFF4C8BB5),
    Color(0xFF6FA8C9),
    Color(0xFF3E7396),
    Color(0xFF7FB3D5),
    Color(0xFF5486A8),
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

/// Assistant identity card at the very top of Settings: avatar, editable
/// name (edited at the top of 设备空间, reached by tapping) and one
/// status line. Display only — no switches here.
class _AssistantIdentityHeader extends StatelessWidget {
  const _AssistantIdentityHeader({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    return ValueListenableBuilder<AssistantIdentity>(
      valueListenable: AssistantIdentityStore.current,
      builder: (context, identity, _) {
        final name = identity.assistantName.trim();
        final displayName = name.isEmpty
            ? '小欧 · Aperio'
            : (name.contains('Aperio') ? name : '$name · Aperio');
        final version = operitBuildMarker.split(' ').first;
        final preset = assistantAvatarPresetColors[identity.aiAvatarStyle
            .clamp(0, assistantAvatarPresetColors.length - 1)];
        return Material(
          color: colorScheme.surfaceContainerLow,
          borderRadius: BorderRadius.circular(20),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 12, 14),
              child: Row(
                children: <Widget>[
                  Container(
                    width: 56,
                    height: 56,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      gradient: LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: <Color>[Color(preset[0]), Color(preset[1])],
                      ),
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: identity.aiAvatarImagePath.isNotEmpty
                        ? Image.file(
                            File(identity.aiAvatarImagePath),
                            fit: BoxFit.cover,
                            errorBuilder: (context, error, stackTrace) =>
                                _initial(name),
                          )
                        : _initial(name),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(
                          displayName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          '本机运行中 · $version',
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
                    size: 22,
                    color: colorScheme.onSurfaceVariant.withValues(alpha: 0.6),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _initial(String name) {
    return Center(
      child: Text(
        name.isEmpty ? '小欧' : name.characters.first,
        style: const TextStyle(
          color: Colors.white,
          fontSize: 17,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}

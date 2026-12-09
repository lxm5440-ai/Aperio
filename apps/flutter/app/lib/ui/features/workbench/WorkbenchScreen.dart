// ignore_for_file: file_names

import 'dart:async';

import 'package:flutter/material.dart';

import '../../../core/bridge/ProxyCoreRuntimeBridge.dart';
import '../../../core/proxy/generated/CoreProxyClients.g.dart';
import '../../../core/proxy/generated/CoreProxyModels.g.dart' as core_proxy;
import '../../main/components/SidebarChatCreation.dart';
import '../../main/navigation/AppNavigationModels.dart';
import '../../main/screens/OperitScreens.dart';
import '../../main/screens/ScreenRouteRegistry.dart';
import '../settings/models/SettingsModels.dart';
import '../chat/components/NewChatIntro.dart';
import '../chat/viewmodel/ChatSelectionTransition.dart';
import 'FeatureCenter.dart';

/// One core module card on the workbench.
///
/// [routeIdCandidates] are tried in order against the live route catalog;
/// the first registered one wins. If none is registered (plugin disabled
/// or not installed yet) the tap explains that and opens the package
/// manager instead of landing on a dead page. A module with
/// [anchorFeatureCenter] instead scrolls to the 功能中心 section embedded
/// below on this page — its only host — rather than opening a route.
class _WorkbenchModule {
  const _WorkbenchModule({
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.accent,
    this.routeIdCandidates = const <String>[],
    this.anchorFeatureCenter = false,
    this.settingsCategory,
  });

  final String title;
  final String subtitle;
  final IconData icon;
  final Color accent;
  final List<String> routeIdCandidates;
  final bool anchorFeatureCenter;

  /// When set, the card deep-links into that settings category instead of
  /// opening the settings home — e.g. Token 用量 goes straight to the
  /// usage page, so the workbench does not duplicate the sidebar's
  /// plain 设置 entry.
  final SettingsCategory? settingsCategory;
}

const List<_WorkbenchModule> _coreModules = <_WorkbenchModule>[
  _WorkbenchModule(
    title: '工作流',
    subtitle: '自动化流程与执行记录',
    icon: Icons.account_tree_outlined,
    accent: Color(0xFFD97706),
    routeIdCandidates: <String>['toolpkg:com.operit.workflow:ui:workflow'],
  ),
  _WorkbenchModule(
    title: '包管理',
    subtitle: '插件、扩展与市场',
    icon: Icons.extension_outlined,
    accent: Color(0xFF92400E),
    routeIdCandidates: <String>['native.package_manager'],
  ),
  _WorkbenchModule(
    title: '功能中心',
    subtitle: '常用开关就在下方',
    icon: Icons.tune_outlined,
    accent: Color(0xFFC2410C),
    anchorFeatureCenter: true,
  ),
  _WorkbenchModule(
    title: 'Token 用量',
    subtitle: '今日消耗与费用明细',
    icon: Icons.bar_chart_outlined,
    accent: Color(0xFFB45309),
    settingsCategory: SettingsCategory.usage,
  ),
];

/// Native workbench hub: start a chat, jump into a core module, or reopen
/// a recent conversation. Recent conversations come straight from the chat
/// runtime's history stream — the same source the drawer uses — so the
/// list is always real and stays live while the page is kept alive.
class WorkbenchScreen extends StatefulWidget {
  const WorkbenchScreen({super.key});

  @override
  State<WorkbenchScreen> createState() => _WorkbenchScreenState();
}

class _WorkbenchScreenState extends State<WorkbenchScreen> {
  static const GeneratedCoreProxyClients _clients = GeneratedCoreProxyClients(
    ProxyCoreRuntimeBridge(),
  );

  final TextEditingController _searchController = TextEditingController();
  final GlobalKey _featureCenterKey = GlobalKey();
  String _query = '';
  bool _creatingChat = false;
  String? _switchingChatId;

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  void _showMessage(String message) {
    if (!mounted) {
      return;
    }
    final messenger = ScaffoldMessenger.of(context);
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(
      SnackBar(content: Text(message), behavior: SnackBarBehavior.floating),
    );
  }

  /// Opens a module by its real routeId, pushing it above the workbench so
  /// back returns here. Unregistered routes fall back to the package
  /// manager with an explanation instead of failing silently.
  void _openModule(_WorkbenchModule module) {
    if (module.anchorFeatureCenter) {
      _scrollToFeatureCenter();
      return;
    }
    final category = module.settingsCategory;
    if (category != null) {
      final entry = ScreenRouteRegistry.toEntry(
        screen: SettingsScreenRoute(category: category),
      );
      AppRouterGateway.navigate(
        routeId: entry.routeId,
        args: entry.args,
        source: entry.source,
      );
      return;
    }
    for (final routeId in module.routeIdCandidates) {
      if (AppRouteDiscoveryGateway.contains(routeId)) {
        AppRouterGateway.navigate(routeId: routeId);
        return;
      }
    }
    _showMessage('「${module.title}」尚未启用，已为你打开包管理');
    AppRouterGateway.navigate(routeId: 'native.package_manager');
  }

  /// Scrolls to the embedded 功能中心 section (its only host) instead of
  /// opening a second copy of it somewhere else.
  void _scrollToFeatureCenter() {
    final targetContext = _featureCenterKey.currentContext;
    if (targetContext == null) {
      return;
    }
    unawaited(
      Scrollable.ensureVisible(
        targetContext,
        duration: const Duration(milliseconds: 350),
        curve: Curves.easeOut,
        alignment: 0.05,
      ),
    );
  }

  /// Creates a fresh conversation (reusing an existing empty one first, so
  /// repeated taps don't stack blank chats) and switches to the chat page.
  Future<void> _createNewChat() async {
    if (_creatingChat) {
      return;
    }
    setState(() => _creatingChat = true);
    newChatIntroArmed.value = true;
    try {
      final chatCore = _clients.chatRuntimeHolderMain;
      String? currentChatId;
      try {
        currentChatId = await chatCore.currentChatIdFlow().first;
      } catch (_) {
        currentChatId = null;
      }
      final reusableChatId = await reusableEmptyChatId(
        chatRuntimeHolderMain: chatCore,
        currentChatId: currentChatId,
        workspaceId: null,
      );
      if (reusableChatId != null) {
        if (reusableChatId != currentChatId) {
          ChatSelectionTransition.begin(reusableChatId);
          AppRouterGateway.resetTo(routeId: 'native.ai_chat');
          await chatCore.switchChat(chatId: reusableChatId);
        } else {
          AppRouterGateway.resetTo(routeId: 'native.ai_chat');
        }
        return;
      }
      await chatCore.createNewChat(
        setAsCurrentChat: true,
        sourceChatId: null,
        parentChatId: null,
        workspaceId: null,
        input: null,
      );
      AppRouterGateway.resetTo(routeId: 'native.ai_chat');
    } catch (error) {
      newChatIntroArmed.value = false;
      _showMessage('新建对话失败：$error');
    } finally {
      if (mounted) {
        setState(() => _creatingChat = false);
      }
    }
  }

  /// Switches to an existing conversation and shows the chat page, in the
  /// same order the drawer does (activate route, then switch chat).
  Future<void> _openChat(core_proxy.ChatHistoryListItem history) async {
    if (_switchingChatId != null) {
      return;
    }
    setState(() => _switchingChatId = history.id);
    try {
      ChatSelectionTransition.begin(history.id);
      AppRouterGateway.resetTo(routeId: 'native.ai_chat');
      await _clients.chatRuntimeHolderMain.switchChat(chatId: history.id);
    } catch (error) {
      ChatSelectionTransition.complete(history.id);
      _showMessage('打开对话失败：$error');
    } finally {
      if (mounted) {
        setState(() => _switchingChatId = null);
      }
    }
  }

  bool _matches(String text) {
    final query = _query.trim().toLowerCase();
    return query.isEmpty || text.toLowerCase().contains(query);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    // Warm beige / deep warm-brown surfaces that follow the app theme.
    final pageBackground = Color.alphaBlend(
      (isDark ? const Color(0xFF3A2A1C) : const Color(0xFFF3E3CE)).withValues(
        alpha: isDark ? 0.55 : 0.65,
      ),
      colorScheme.surface,
    );
    final cardColor = Color.alphaBlend(
      (isDark ? const Color(0xFF4A3623) : const Color(0xFFFFF6E8)).withValues(
        alpha: isDark ? 0.45 : 0.8,
      ),
      colorScheme.surfaceContainerLow,
    );
    final modules = _coreModules
        .where((module) => _matches('${module.title} ${module.subtitle}'))
        .toList(growable: false);

    return ColoredBox(
      color: pageBackground,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
        children: <Widget>[
          Text(
            'Aperio 工作台',
            style: theme.textTheme.headlineSmall?.copyWith(
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            '工作流、插件与常用开关，一处直达',
            style: theme.textTheme.bodyMedium?.copyWith(
              color: colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 16),
          FilledButton.icon(
            onPressed: _creatingChat ? null : () => unawaited(_createNewChat()),
            icon: _creatingChat
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.add_comment_outlined),
            label: Text(_creatingChat ? '正在新建…' : '新建对话'),
            style: FilledButton.styleFrom(
              backgroundColor: isDark
                  ? const Color(0xFFB45309)
                  : const Color(0xFFC2410C),
              foregroundColor: Colors.white,
              padding: const EdgeInsets.symmetric(vertical: 14),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
              ),
            ),
          ),
          const SizedBox(height: 16),
          SearchBar(
            controller: _searchController,
            hintText: '搜索最近对话或模块',
            leading: const Icon(Icons.search),
            trailing: <Widget>[
              if (_query.isNotEmpty)
                IconButton(
                  icon: const Icon(Icons.clear),
                  tooltip: '清除搜索',
                  onPressed: () {
                    _searchController.clear();
                    setState(() => _query = '');
                  },
                ),
            ],
            elevation: const WidgetStatePropertyAll<double>(0),
            backgroundColor: WidgetStatePropertyAll<Color>(cardColor),
            shape: WidgetStatePropertyAll<OutlinedBorder>(
              RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
              ),
            ),
            onChanged: (value) => setState(() => _query = value),
          ),
          const SizedBox(height: 20),
          Text(
            '核心模块',
            style: theme.textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 10),
          if (modules.isEmpty)
            _EmptyHint(cardColor: cardColor, text: '没有匹配的模块')
          else
            LayoutBuilder(
              builder: (context, constraints) {
                final columns = constraints.maxWidth >= 700 ? 4 : 2;
                return GridView.count(
                  crossAxisCount: columns,
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  mainAxisSpacing: 10,
                  crossAxisSpacing: 10,
                  childAspectRatio: columns == 4 ? 1.35 : 1.5,
                  children: <Widget>[
                    for (final module in modules)
                      _ModuleCard(
                        module: module,
                        cardColor: cardColor,
                        isDark: isDark,
                        onTap: () => _openModule(module),
                      ),
                  ],
                );
              },
            ),
          const SizedBox(height: 20),
          Text(
            '功能中心',
            key: _featureCenterKey,
            style: theme.textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.w700,
            ),
          ),
          Text(
            '藏得深的功能都在这，状态真实、开关可直接切',
            style: theme.textTheme.bodySmall?.copyWith(
              color: colorScheme.onSurfaceVariant,
            ),
          ),
          const FeatureCenter(),
          const SizedBox(height: 20),
          Text(
            '最近对话',
            style: theme.textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 10),
          StreamBuilder<List<core_proxy.ChatHistoryListItem>>(
            stream: _clients.chatRuntimeHolderMain.chatHistoryListItemsFlow(),
            builder: (context, snapshot) {
              if (snapshot.hasError) {
                return _EmptyHint(
                  cardColor: cardColor,
                  text: '最近对话加载失败：${snapshot.error}',
                );
              }
              final histories = snapshot.data;
              if (histories == null) {
                return const Padding(
                  padding: EdgeInsets.symmetric(vertical: 24),
                  child: Center(child: CircularProgressIndicator()),
                );
              }
              final visible = histories
                  .where((history) => _matches(_chatTitle(history)))
                  .take(6)
                  .toList(growable: false);
              if (visible.isEmpty) {
                return _EmptyHint(
                  cardColor: cardColor,
                  text: _query.trim().isEmpty
                      ? '暂无对话，点上方「新建对话」开始'
                      : '没有匹配的对话',
                );
              }
              return StreamBuilder<String?>(
                stream: _clients.chatRuntimeHolderMain.currentChatIdFlow(),
                builder: (context, currentSnapshot) {
                  final currentChatId = currentSnapshot.data;
                  return Column(
                    children: <Widget>[
                      for (final history in visible) ...<Widget>[
                        _RecentChatTile(
                          history: history,
                          title: _chatTitle(history),
                          subtitle: _chatSubtitle(history),
                          isCurrent: history.id == currentChatId,
                          isSwitching: history.id == _switchingChatId,
                          cardColor: cardColor,
                          onTap: () => unawaited(_openChat(history)),
                        ),
                        const SizedBox(height: 8),
                      ],
                    ],
                  );
                },
              );
            },
          ),
        ],
      ),
    );
  }

  String _chatTitle(core_proxy.ChatHistoryListItem history) {
    final title = history.title.trim();
    return title.isEmpty ? '未命名对话' : title;
  }

  String _chatSubtitle(core_proxy.ChatHistoryListItem history) {
    final parts = <String>['${history.messageCount} 条消息'];
    final when = _formatUpdatedAt(history.updatedAt);
    if (when != null) {
      parts.add(when);
    }
    final workspaceName = history.workspaceName?.trim() ?? '';
    if (workspaceName.isNotEmpty) {
      parts.add(workspaceName);
    }
    return parts.join(' · ');
  }

  /// Formats the runtime's epoch timestamp (seconds or milliseconds).
  String? _formatUpdatedAt(String raw) {
    final value = int.tryParse(raw.trim());
    if (value == null || value <= 0) {
      return null;
    }
    final millis = value > 100000000000 ? value : value * 1000;
    final time = DateTime.fromMillisecondsSinceEpoch(millis);
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final day = DateTime(time.year, time.month, time.day);
    final clock =
        '${time.hour.toString().padLeft(2, '0')}:'
        '${time.minute.toString().padLeft(2, '0')}';
    if (day == today) {
      return '今天 $clock';
    }
    if (day == today.subtract(const Duration(days: 1))) {
      return '昨天 $clock';
    }
    if (time.year == now.year) {
      return '${time.month}月${time.day}日 $clock';
    }
    return '${time.year}年${time.month}月${time.day}日';
  }
}

class _ModuleCard extends StatelessWidget {
  const _ModuleCard({
    required this.module,
    required this.cardColor,
    required this.isDark,
    required this.onTap,
  });

  final _WorkbenchModule module;
  final Color cardColor;
  final bool isDark;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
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
            mainAxisAlignment: MainAxisAlignment.center,
            children: <Widget>[
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: module.accent.withValues(alpha: isDark ? 0.3 : 0.14),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(module.icon, color: module.accent, size: 22),
              ),
              const SizedBox(height: 10),
              Text(
                module.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                module.subtitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _RecentChatTile extends StatelessWidget {
  const _RecentChatTile({
    required this.history,
    required this.title,
    required this.subtitle,
    required this.isCurrent,
    required this.isSwitching,
    required this.cardColor,
    required this.onTap,
  });

  final core_proxy.ChatHistoryListItem history;
  final String title;
  final String subtitle;
  final bool isCurrent;
  final bool isSwitching;
  final Color cardColor;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Material(
      color: cardColor,
      borderRadius: BorderRadius.circular(16),
      child: ListTile(
        onTap: isSwitching ? null : onTap,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        leading: Icon(
          history.pinned
              ? Icons.push_pin_outlined
              : Icons.chat_bubble_outline,
          color: isCurrent
              ? const Color(0xFFC2410C)
              : theme.colorScheme.onSurfaceVariant,
        ),
        title: Text(
          title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: theme.textTheme.bodyLarge?.copyWith(
            fontWeight: isCurrent ? FontWeight.w700 : FontWeight.w500,
          ),
        ),
        subtitle: Text(
          subtitle,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        trailing: isSwitching
            ? const SizedBox(
                width: 20,
                height: 20,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            : isCurrent
            ? const Chip(
                label: Text('当前'),
                visualDensity: VisualDensity.compact,
                materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
              )
            : const Icon(Icons.chevron_right),
      ),
    );
  }
}

class _EmptyHint extends StatelessWidget {
  const _EmptyHint({required this.cardColor, required this.text});

  final Color cardColor;
  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
      decoration: BoxDecoration(
        color: cardColor,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Text(
        text,
        textAlign: TextAlign.center,
        style: theme.textTheme.bodyMedium?.copyWith(
          color: theme.colorScheme.onSurfaceVariant,
        ),
      ),
    );
  }
}

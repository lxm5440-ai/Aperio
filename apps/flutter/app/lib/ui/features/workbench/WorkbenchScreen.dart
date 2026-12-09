// ignore_for_file: file_names

import 'dart:async';

import 'package:flutter/material.dart';

import '../../../core/bridge/ProxyCoreRuntimeBridge.dart';
import '../../../core/proxy/generated/CoreProxyClients.g.dart';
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
/// manager instead of landing on a dead page.
class _WorkbenchModule {
  const _WorkbenchModule({
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.accent,
    this.routeIdCandidates = const <String>[],
    this.settingsCategory,
  });

  final String title;
  final String subtitle;
  final IconData icon;
  final Color accent;
  final List<String> routeIdCandidates;

  /// When set, the card deep-links into that settings category instead of
  /// opening the settings home — e.g. Token 用量 goes straight to the
  /// usage page, so the workbench does not duplicate the sidebar's
  /// plain 设置 entry.
  final SettingsCategory? settingsCategory;
}

/// Core modules only carry destinations that have no other entry on this
/// page: 工作流 is reached from the 新建对话 dialog's two-way choice, and
/// 功能中心 is embedded right below — neither gets a duplicate card here.
const List<_WorkbenchModule> _coreModules = <_WorkbenchModule>[
  _WorkbenchModule(
    title: 'Token 用量',
    subtitle: '消耗统计与额度',
    icon: Icons.data_usage_outlined,
    accent: Color(0xFFD97706),
    settingsCategory: SettingsCategory.usage,
  ),
  _WorkbenchModule(
    title: '包管理',
    subtitle: '插件、扩展与市场',
    icon: Icons.extension_outlined,
    accent: Color(0xFF92400E),
    routeIdCandidates: <String>['native.package_manager'],
  ),
];

/// The workflow destination behind the 新建对话 dialog's 工作流 option.
/// Kept out of [_coreModules] so the dialog stays the single workflow
/// entry on this page.
const _WorkbenchModule _workflowModule = _WorkbenchModule(
  title: '工作流',
  subtitle: '自动化流程与执行记录',
  icon: Icons.account_tree_outlined,
  accent: Color(0xFFD97706),
  routeIdCandidates: <String>['toolpkg:com.operit.workflow:ui:workflow'],
);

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

  bool _creatingChat = false;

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

  /// Creates a fresh conversation (reusing an existing empty one first, so
  /// repeated taps don't stack blank chats) and switches to the chat page.
  /// 新建对话先选类型：一般对话直接建；工作流直接进工作流页面。
  Future<void> _showNewChatDialog() async {
    final choice = await showDialog<String>(
      context: context,
      builder: (context) => SimpleDialog(
        // 关闭入口只留右上角 X，不再加「取消」按钮，避免重复。
        title: Row(
          children: <Widget>[
            const Expanded(child: Text('新建对话')),
            IconButton(
              icon: const Icon(Icons.close),
              tooltip: '关闭',
              onPressed: () => Navigator.of(context).pop(),
            ),
          ],
        ),
        children: <Widget>[
          SimpleDialogOption(
            onPressed: () => Navigator.of(context).pop('chat'),
            child: const ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Icon(Icons.chat_bubble_outline),
              title: Text('一般对话'),
              subtitle: Text('普通聊天，不绑定工作区'),
            ),
          ),
          SimpleDialogOption(
            onPressed: () => Navigator.of(context).pop('workflow'),
            child: const ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Icon(Icons.folder_special_outlined),
              title: Text('工作流'),
              subtitle: Text('直接进入工作流'),
            ),
          ),
        ],
      ),
    );
    if (!mounted || choice == null) return;
    if (choice == 'chat') {
      await _createNewChat();
      return;
    }
    _openModule(_workflowModule);
  }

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
            '用量、插件与常用开关，一处直达',
            style: theme.textTheme.bodyMedium?.copyWith(
              color: colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 16),
          FilledButton.icon(
            onPressed: _creatingChat ? null : () => unawaited(_showNewChatDialog()),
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
          const SizedBox(height: 20),
          Text(
            '核心模块',
            style: theme.textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 10),
          LayoutBuilder(
            builder: (context, constraints) {
              return GridView.count(
                crossAxisCount: 2,
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                mainAxisSpacing: 10,
                crossAxisSpacing: 10,
                childAspectRatio: constraints.maxWidth >= 700 ? 2.6 : 1.5,
                children: <Widget>[
                  for (final module in _coreModules)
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
        ],
      ),
    );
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


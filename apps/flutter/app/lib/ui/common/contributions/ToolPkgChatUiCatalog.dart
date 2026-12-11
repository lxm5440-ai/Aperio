// ignore_for_file: file_names

import '../../../core/proxy/generated/CoreProxyClients.g.dart';
import '../../../core/proxy/generated/CoreProxyModels.g.dart' as core_proxy;
import '../../../data/model_selection/AgentModelSelectorRepository.dart';
import '../../../data/toolpkg/ToolPkgPublicApiClient.dart';
import '../../features/chat/components/workspace/WorkspaceOverviewModels.dart';
import 'ChatModelSelection.dart';

/// Reads registered display contracts without retaining plugin business records.
class ToolPkgChatUiCatalog {
  /// Binds discovery to the actual receiving runtime and host display language.
  const ToolPkgChatUiCatalog({required this.clients, this.useEnglish = false});

  final GeneratedCoreProxyClients clients;
  final bool useEnglish;

  ToolPkgPublicApiClient get _api =>
      ToolPkgPublicApiClient(clients: clients);

  /// Reads model rules from the actual execution configuration owner for
  /// this chat. Implemented in the data layer; kept here for call sites
  /// that already hold a catalog.
  Future<ChatModelSelection> loadModelSelection({
    required String? chatId,
  }) => AgentModelSelectorRepository(
    clients: clients,
  ).loadModelSelection(chatId: chatId);

  /// Resolves selector, identity, and background display data from actual owners.
  Future<
    ({
      core_proxy.ChatDisplayIdentity? identity,
      ({core_proxy.ToolPkgUiRoute route, Object? input})? avatarAction,
      String? backgroundUri,
    })
  >
  loadContext({required String? chatId}) async {
    const api = 'chat.context.actions';
    final owners = await _api.owners(api);
    final routes = await _routes();
    core_proxy.ChatDisplayIdentity? identity;
    ({core_proxy.ToolPkgUiRoute route, Object? input})? resolvedAvatarAction;
    String? backgroundUri;
    for (final owner in owners) {
      final data = _api.object(
        await _api.invoke(owner, api, <String, Object?>{'chatId': chatId}),
        'chat context',
      );
      _api.fields(data, const <String>{
        'identity',
        'backgroundUri',
      }, 'chat context');
      final rawIdentity = data['identity'];
      if (rawIdentity != null) {
        if (identity != null) {
          throw StateError('Multiple API owners published a chat identity.');
        }
        final display = _api.object(rawIdentity, 'identity');
        _api.fields(display, <String>{
          'title',
          'avatarUri',
          if (display.containsKey('avatarAction')) 'avatarAction',
          // Older producers used action for the same avatar preview route.
          if (display.containsKey('action')) 'action',
        }, 'identity');
        if (display['avatarAction'] != null && display['action'] != null) {
          throw StateError(
            'Identity cannot publish two avatar preview actions.',
          );
        }
        final avatarAction = display['avatarAction'] ?? display['action'];
        identity = core_proxy.ChatDisplayIdentity.fromJson(display);
        resolvedAvatarAction = avatarAction == null
            ? null
            : _action(avatarAction, owner, routes);
      }
      final background = _api.nullableText(data['backgroundUri'], 'backgroundUri');
      if (background != null) {
        if (backgroundUri != null) {
          throw StateError('Multiple API owners published a chat background.');
        }
        backgroundUri = background;
      }
    }
    return (
      identity: identity,
      avatarAction: resolvedAvatarAction,
      backgroundUri: backgroundUri,
    );
  }

  /// Reads owner sections directly into the workspace's display records.
  Future<List<WorkspaceContributionUsage>> loadWorkspaceUsages({
    required List<core_proxy.ChatHistoryListItem> chats,
  }) async {
    const api = 'chat.list.sections';
    final owners = await _api.owners(api);
    final routes = await _routes();
    final knownChatIds = chats.map((chat) => chat.id).toSet();
    final sections = <WorkspaceContributionUsage>[];
    final payload = <String, Object?>{
      'chats': chats
          .map(
            (chat) => <String, Object?>{
              'id': chat.id,
              'title': chat.title,
              'updatedAt': chat.updatedAt,
              'displayOrder': chat.displayOrder,
              'workspaceId': chat.workspaceId,
              'workspaceName': chat.workspaceName,
              'locked': chat.locked,
              'pinned': chat.pinned,
            },
          )
          .toList(growable: false),
    };
    for (final owner in owners) {
      final data = _api.object(await _api.invoke(owner, api, payload), 'chat sections');
      _api.fields(data, const <String>{'sections'}, 'chat sections');
      final ids = <String>{};
      for (final raw in _api.list(data['sections'], 'sections')) {
        final section = _api.object(raw, 'section');
        _api.fields(section, const <String>{
          'id',
          'title',
          'avatarUri',
          'chatIds',
          'selection',
          'preview',
        }, 'section');
        final id = _api.identity(section['id'], 'section.id');
        if (!ids.add(id)) throw const FormatException('Duplicate section ID.');
        final chatIds = _api.list(
          section['chatIds'],
          'section.chatIds',
        ).map((value) => _api.identity(value, 'chat ID')).toList(growable: false);
        if (chatIds.toSet().length != chatIds.length ||
            chatIds.any((chatId) => !knownChatIds.contains(chatId))) {
          throw const FormatException(
            'A section contains duplicate or unknown chat IDs.',
          );
        }
        final preview = _action(section['preview'], owner, routes);
        sections.add(
          WorkspaceContributionUsage(
            ownerPackageName: owner,
            sectionId: id,
            title: _api.text(section['title'], 'section.title'),
            avatarUri: _api.nullableText(section['avatarUri'], 'section.avatarUri'),
            conversationCount: chatIds.length,
            previewRoute: preview.route,
            previewInput: preview.input,
          ),
        );
      }
    }
    return List<WorkspaceContributionUsage>.unmodifiable(sections);
  }

  /// Invokes the same section owner's binding API only after a chat exists.
  Future<void> writeBinding({
    required String ownerPackageName,
    required String chatId,
    required Object? selection,
  }) async {
    const api = 'chat.configuration.binding.write';
    final names = await clients.application
        .packageManager()
        .getToolPkgPublicApis(packageName: ownerPackageName);
    if (!names.contains(api)) {
      throw StateError('Section owner does not publish $api.');
    }
    await _api.invoke(ownerPackageName, api, <String, Object?>{
      'chatId': chatId,
      'selection': selection,
    });
  }

  /// Reads registered Compose routes from the same canonical package manager.
  Future<List<core_proxy.ToolPkgUiRoute>> _routes() => clients.application
      .packageManager()
      .getToolPkgUiRoutes(runtime: 'compose_dsl', useEnglish: useEnglish);

  /// Accepts only the generic route and input fields of a declared presentation.
  ({core_proxy.ToolPkgUiRoute route, Object? input}) _action(
    Object? raw,
    String owner,
    List<core_proxy.ToolPkgUiRoute> routes,
  ) {
    final data = _api.object(raw, 'presentation action');
    _api.fields(data, const <String>{'routeId', 'input'}, 'presentation action');
    return _resolveAction(owner, data['routeId'], data['input'], routes);
  }

  /// Requires exactly one route belonging to the actual publishing package.
  ({core_proxy.ToolPkgUiRoute route, Object? input}) _resolveAction(
    String owner,
    Object? routeId,
    Object? input,
    List<core_proxy.ToolPkgUiRoute> routes,
  ) {
    final id = _api.identity(routeId, 'routeId');
    final matches = routes.where(
      (route) => route.containerPackageName == owner && route.routeId == id,
    );
    if (matches.length != 1) {
      throw StateError('Unregistered or ambiguous owner route: $owner/$id');
    }
    return (route: matches.single, input: input);
  }

}

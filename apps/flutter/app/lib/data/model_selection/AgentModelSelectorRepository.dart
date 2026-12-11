// ignore_for_file: file_names

import 'dart:async';

import '../../core/logging/ClientLogger.dart';
import '../../core/model_selection/ChatModelSelection.dart';
import '../../core/proxy/generated/CoreProxyClients.g.dart';
import '../../core/proxy/generated/CoreProxyModels.g.dart' as core_proxy;
import '../toolpkg/ToolPkgPublicApiClient.dart';

export '../../core/model_selection/ChatModelSelection.dart';

/// Immutable snapshot the model selector renders; produced only by
/// [AgentModelSelectorRepository] so UI never fetches or caches itself.
class AgentModelSelectorData {
  const AgentModelSelectorData({
    required this.providers,
    required this.summaries,
    required this.thinkingSettings,
    required this.selection,
  });

  final ChatModelSelection selection;
  final List<core_proxy.ProviderProfile> providers;

  /// Settings each configured model runs with, catalog values included.
  final List<core_proxy.ProviderModelSummary> summaries;

  /// Requires an actual single model before exposing controls for that model.
  core_proxy.FunctionModelBinding get currentBinding =>
      selection.singleBinding ??
      (throw StateError('Conversation uses multiple models.'));

  /// The chat model's thinking levels and the level it uses.
  final core_proxy.ModelThinkingSettings? thinkingSettings;

  AgentModelSelectorData withThinkingSettings(
    core_proxy.ModelThinkingSettings? settings,
  ) => AgentModelSelectorData(
    providers: providers,
    summaries: summaries,
    thinkingSettings: settings,
    selection: selection,
  );
}

class _AgentModelSelectorCache {
  final Map<String?, AgentModelSelectorData> entries =
      <String?, AgentModelSelectorData>{};
  final Map<String?, Future<AgentModelSelectorData>> inFlight =
      <String?, Future<AgentModelSelectorData>>{};
}

/// Data layer for the chat model selector: selection rules, provider
/// profiles, summaries, thinking settings, per-bridge cache and in-flight
/// coalescing. UI widgets only render [AgentModelSelectorData].
class AgentModelSelectorRepository {
  AgentModelSelectorRepository({required this.clients})
    : _api = ToolPkgPublicApiClient(clients: clients);

  final GeneratedCoreProxyClients clients;
  final ToolPkgPublicApiClient _api;

  static final Expando<_AgentModelSelectorCache> _cacheByBridge =
      Expando<_AgentModelSelectorCache>('agentModelSelectorCache');

  _AgentModelSelectorCache get _cache =>
      _cacheByBridge[clients.bridge] ??= _AgentModelSelectorCache();

  /// Returns whether the model is reserved for UI control instead of chat.
  static bool isDisallowedChatModel(String modelId) =>
      modelId.toLowerCase().contains('autoglm');

  AgentModelSelectorData? cached(String? chatId) => _cache.entries[chatId];

  AgentModelSelectorData? updateCachedThinkingSettings(
    String? chatId,
    core_proxy.ModelThinkingSettings settings,
  ) {
    final existing = _cache.entries[chatId];
    if (existing == null) return null;
    final updated = existing.withThinkingSettings(settings);
    _cache.entries[chatId] = updated;
    return updated;
  }

  /// Preloads selector data so opening the popup renders immediately.
  void prewarm(String? chatId, {bool forceRefresh = false}) {
    unawaited(
      fetch(chatId, forceRefresh: forceRefresh).then((_) {}, onError: (_) {}),
    );
  }

  /// Shares one load and keeps cleanup on the same Future observed by callers.
  Future<AgentModelSelectorData> fetch(
    String? chatId, {
    bool forceRefresh = false,
  }) {
    final cache = _cache;
    if (!forceRefresh) {
      final existing = cache.inFlight[chatId];
      if (existing != null) return existing;
    }
    late final Future<AgentModelSelectorData> future;
    future = _load(chatId)
        .then((data) {
          cache.entries[chatId] = data;
          return data;
        })
        .whenComplete(() {
          if (identical(cache.inFlight[chatId], future)) {
            cache.inFlight.remove(chatId);
          }
        });
    return cache.inFlight[chatId] = future;
  }

  /// Loads selectable models even when the current binding no longer exists.
  Future<AgentModelSelectorData> _load(String? chatId) async {
    final results = await Future.wait<Object?>(<Future<Object?>>[
      loadModelSelection(chatId: chatId),
      clients.preferencesModelConfigManager.getProviderProfiles(),
      clients.preferencesModelConfigManager.getAllModelSummaries(),
    ]);
    final selection = results[0]! as ChatModelSelection;
    final providers = results[1]! as List<core_proxy.ProviderProfile>;
    final summaries = results[2]! as List<core_proxy.ProviderModelSummary>;
    final binding = selection.singleBinding;
    final currentModelExists = providers.any(
      (provider) =>
          provider.id == binding?.providerId &&
          provider.models.any((model) => model.id == binding?.modelId),
    );
    final thinkingSettings = binding != null && currentModelExists
        ? await clients.preferencesModelConfigManager
              .getThinkingSettingsForModel(
                providerId: binding.providerId,
                modelId: binding.modelId,
              )
        : null;
    return AgentModelSelectorData(
      providers: providers,
      summaries: summaries,
      thinkingSettings: thinkingSettings,
      selection: selection,
    );
  }

  /// Reads model rules from the actual execution configuration owner for this chat.
  Future<ChatModelSelection> loadModelSelection({
    required String? chatId,
  }) async {
    final timer = Stopwatch()..start();
    var stage = 'binding';
    var bindingMs = 0;
    var ownersMs = 0;
    var declarationsMs = 0;
    var invocationMs = 0;
    try {
      final global = chatId == null
          ? await clients.preferencesFunctionalConfigManager
                .getModelBindingForFunction(
                  functionType: core_proxy.FunctionType.chat,
                )
          : await clients.chatRuntimeHolderMain.chatModelBinding(
              chatId: chatId,
            );
      bindingMs = timer.elapsedMilliseconds;
      stage = 'owners';
      final owners = await _api.owners('chat.configuration.resolve');
      ownersMs = timer.elapsedMilliseconds - bindingMs;
      if (owners.isEmpty) {
        return ChatModelSelection(
          globalBinding: global,
          participants: const [],
        );
      }
      if (owners.length != 1) {
        throw StateError('Multiple chat configuration owners.');
      }
      final owner = owners.single;
      const api = 'chat.model.selection';
      stage = 'declarations';
      final apis = await clients.application
          .packageManager()
          .getToolPkgPublicApis(packageName: owner);
      declarationsMs = timer.elapsedMilliseconds - bindingMs - ownersMs;
      if (!apis.contains(api)) {
        throw StateError('Chat configuration owner does not publish $api.');
      }
      stage = 'invocation';
      final data = _api.object(
        await _api.invoke(owner, api, <String, Object?>{
          'chatId': chatId,
          'defaultModelBinding': <String, Object?>{
            'providerId': global.providerId,
            'modelId': global.modelId,
          },
        }),
        'chat model selection',
      );
      invocationMs =
          timer.elapsedMilliseconds - bindingMs - ownersMs - declarationsMs;
      stage = 'decode';
      _api.fields(data, const {'participants'}, 'chat model selection');
      final participants = <ChatParticipantModel>[];
      final ids = <String>{};
      for (final raw in _api.list(data['participants'], 'participants')) {
        final participant = _api.object(raw, 'participant model');
        _api.fields(participant, const {
          'id',
          'name',
          'binding',
          'followsGlobal',
        }, 'participant model');
        final id = _api.identity(participant['id'], 'participant.id');
        if (!ids.add(id)) {
          throw const FormatException('Duplicate model participant.');
        }
        final followsGlobal = participant['followsGlobal'];
        if (followsGlobal is! bool) {
          throw const FormatException('followsGlobal must be a boolean.');
        }
        final binding = _api.object(participant['binding'], 'model binding');
        _api.fields(binding, const {'providerId', 'modelId'}, 'model binding');
        final providerId = _api.identity(binding['providerId'], 'providerId');
        final modelId = _api.identity(binding['modelId'], 'modelId');
        if (followsGlobal &&
            (providerId != global.providerId || modelId != global.modelId)) {
          throw const FormatException(
            'Global participant has a different model binding.',
          );
        }
        participants.add(
          ChatParticipantModel(
            id: id,
            name: _api.identity(participant['name'], 'participant.name'),
            followsGlobal: followsGlobal,
            binding: core_proxy.FunctionModelBinding(
              providerId: providerId,
              modelId: modelId,
              followsChat: false,
            ),
          ),
        );
      }
      if (participants.isEmpty) {
        throw const FormatException(
          'Chat model selection has no participants.',
        );
      }
      return ChatModelSelection(
        globalBinding: global,
        participants: List.unmodifiable(participants),
      );
    } finally {
      if (timer.elapsedMilliseconds >= 200 && ClientLogger.isInitialized) {
        ClientLogger.v(
          'chat_render.modelSelection chatId=$chatId elapsedMs=${timer.elapsedMilliseconds} '
          'stage=$stage bindingMs=$bindingMs ownersMs=$ownersMs '
          'declarationsMs=$declarationsMs invocationMs=$invocationMs',
          tag: 'ChatRenderTrace',
          verboseLevel: VerboseLevel.level2,
        );
      }
    }
  }
}

/// Preloads model selector data for [chatId] so opening the popup renders
/// immediately. Kept as a top-level entry for composer call sites.
void prewarmAgentModelSelectorData(
  GeneratedCoreProxyClients clients,
  String? chatId, {
  bool forceRefresh = false,
}) {
  AgentModelSelectorRepository(
    clients: clients,
  ).prewarm(chatId, forceRefresh: forceRefresh);
}

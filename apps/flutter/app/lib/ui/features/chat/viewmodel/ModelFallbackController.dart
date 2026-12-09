// ignore_for_file: file_names

import '../../../../core/proxy/generated/CoreProxyClients.g.dart';
import '../../../../core/proxy/generated/CoreProxyModels.g.dart' as core_proxy;
import '../../../common/ApiErrorText.dart';
import 'ChatViewModel.dart';

/// Automatic chat-model fallback on quota / rate-limit failures.
///
/// When a turn ends in a terminal error that looks like HTTP 429/402 or a
/// quota/balance problem, the chat function binding is switched to the next
/// configured model (skipping the current one and AutoGLM, which cannot be
/// the chat model) and the failed AI message is regenerated. At most two
/// fallbacks happen per user turn, and a failed message that already made
/// tool calls is never auto-regenerated (its side effects may have run).
class ModelFallbackController {
  ModelFallbackController({required this.clients});

  final GeneratedCoreProxyClients clients;

  static const int maxFallbacksPerTurn = 2;

  bool _inFlight = false;
  int? _turnKey;
  int _fallbackCount = 0;
  final Set<String> _triedModelKeys = <String>{};
  String? _handledSignature;

  /// Clears the dedupe signature once the chat leaves the error state, so a
  /// second failure of the regenerated message can fall back again while
  /// repeated emissions of the same error cannot.
  void noteNonError() {
    _handledSignature = null;
  }

  static bool isQuotaOrRateLimitError(String errorText) {
    final status = apiErrorHttpStatus(errorText);
    if (status == 429 || status == 402) {
      return true;
    }
    final lower = errorText.toLowerCase();
    if (RegExp(r'\b(429|402)\b').hasMatch(lower)) {
      return true;
    }
    const keywords = <String>[
      'quota',
      'rate limit',
      'rate_limit',
      'too many requests',
      'insufficient balance',
      'insufficient_balance',
      'insufficient quota',
      'billing',
      '额度',
      '限流',
      '余额不足',
      '欠费',
      '请求过于频繁',
    ];
    return keywords.any(lower.contains);
  }

  /// Attempts one fallback for the failed turn. Returns true when a model
  /// switch + regeneration was started.
  Future<bool> maybeFallback({
    required String chatId,
    required String errorText,
    required List<ChatUiMessage> messages,
    required Future<void> Function(int messageTimestamp) regenerate,
    required void Function(String message) toast,
  }) async {
    if (_inFlight || !isQuotaOrRateLimitError(errorText)) {
      return false;
    }
    ChatUiMessage? lastUser;
    ChatUiMessage? lastAi;
    for (final message in messages.reversed) {
      if (lastUser == null && message.sender == 'user') {
        lastUser = message;
      }
      if (lastAi == null && message.sender == 'ai') {
        lastAi = message;
      }
      if (lastUser != null && lastAi != null) {
        break;
      }
    }
    // The failed reply must belong to the latest user turn; if the message
    // window has not caught up yet, wait for the next state/message update
    // instead of regenerating an older reply.
    if (lastUser == null ||
        lastAi == null ||
        lastAi.timestamp <= lastUser.timestamp) {
      return false;
    }
    if (_turnKey != lastUser.timestamp) {
      _turnKey = lastUser.timestamp;
      _fallbackCount = 0;
      _triedModelKeys.clear();
      _handledSignature = null;
    }
    final signature = '$chatId/${lastUser.timestamp}/${lastAi.timestamp}';
    if (_handledSignature == signature ||
        _fallbackCount >= maxFallbacksPerTurn) {
      return false;
    }
    final hasToolCalls = lastAi.parts.any(
      (part) =>
          part.kind == core_proxy.MessagePartKind.toolCall ||
          part.kind == core_proxy.MessagePartKind.toolResult,
    );
    if (hasToolCalls) {
      _handledSignature = signature;
      return false;
    }

    _inFlight = true;
    try {
      final functionManager = clients.preferencesFunctionalConfigManager;
      final modelManager = clients.preferencesModelConfigManager;
      final binding = await functionManager.getModelBindingForFunction(
        functionType: core_proxy.FunctionType.chat,
      );
      final providers = await modelManager.getProviderProfiles();
      final providerIds = providers.map((provider) => provider.id).toSet();
      final summaries = await modelManager.getAllModelSummaries();
      final currentKey = '${binding.providerId}/${binding.modelId}';
      _triedModelKeys.add(currentKey);

      // Prefer the next configured model after the current one, wrapping
      // around, so repeated fallbacks walk the list instead of bouncing.
      final currentIndex = summaries.indexWhere(
        (model) =>
            model.providerId == binding.providerId &&
            model.modelId == binding.modelId,
      );
      final ordered = <int>[
        for (var offset = 1; offset <= summaries.length; offset++)
          (currentIndex + offset) % summaries.length,
      ];
      ({String providerId, String modelId})? candidate;
      for (final index in ordered) {
        final model = summaries[index];
        final key = '${model.providerId}/${model.modelId}';
        if (model.providerId.isEmpty ||
            model.modelId.isEmpty ||
            model.modelId.toLowerCase().contains('autoglm') ||
            _triedModelKeys.contains(key) ||
            (providerIds.isNotEmpty &&
                !providerIds.contains(model.providerId))) {
          continue;
        }
        candidate = (providerId: model.providerId, modelId: model.modelId);
        break;
      }
      _handledSignature = signature;
      if (candidate == null) {
        toast('当前模型限流/额度不足，且没有可切换的备用模型');
        return false;
      }
      await functionManager.setModelForFunction(
        functionType: core_proxy.FunctionType.chat,
        providerId: candidate.providerId,
        modelId: candidate.modelId,
      );
      _triedModelKeys.add('${candidate.providerId}/${candidate.modelId}');
      _fallbackCount += 1;
      toast(
        '模型限流/额度不足，已切换到 ${candidate.modelId} 并重试'
        '（$_fallbackCount/$maxFallbacksPerTurn）',
      );
      await regenerate(lastAi.timestamp);
      return true;
    } catch (error) {
      _handledSignature = signature;
      toast('自动切换备用模型失败：$error');
      return false;
    } finally {
      _inFlight = false;
    }
  }
}

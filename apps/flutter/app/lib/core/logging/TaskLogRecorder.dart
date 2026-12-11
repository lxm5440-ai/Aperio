// ignore_for_file: file_names

import 'dart:async';

import 'package:flutter/services.dart';

import '../proxy/generated/CoreProxyModels.g.dart' as core_proxy;
import 'TaskLog.dart';

/// Records every task (user turn) into [TaskLogStore]: the request,
/// each step on the path (thinking / tool call / tool result / status
/// / user steer), and the final verdict.
///
/// One observer per chat watches the same message/state flows the chat
/// screen uses. It stays alive briefly after a verdict so a queued
/// message that Core dequeues on its own still gets recorded as the
/// next task, then expires to avoid holding Core watches forever.
/// Recording is best-effort: any failure here must never break chat.
class TaskLogRecorder {
  TaskLogRecorder._();

  static const MethodChannel _assistantChannel =
      MethodChannel('app.operit/assistant');

  /// Tells native whether a task is running: leaving Aperio pops
  /// the mini-window only then; manual switch-out shows the dot.
  static void _notifyNative() {
    final active = _observers.values.any((o) => o.isRunning);
    unawaited(
      _assistantChannel
          .invokeMethod<bool>('setTaskActive', <String, Object>{
            'active': active,
          })
          .catchError((Object _) => false),
    );
  }

  static void _appendHistory(String text) {
    if (text.trim().isEmpty) return;
    unawaited(
      _assistantChannel
          .invokeMethod<bool>('appendOverlayHistory', <String, Object>{
            'text': text.trim(),
          })
          .catchError((Object _) => false),
    );
  }

  static final Map<String, _ChatTaskObserver> _observers =
      <String, _ChatTaskObserver>{};

  /// Starts recording a task the user just sent (also used for
  /// regenerate / edit-and-resend). If a task is already running in
  /// this chat, the text is kept as the next task's title and noted
  /// as a step on the running one.
  static void beginTask({
    required String chatId,
    required String title,
    required Stream<List<core_proxy.ChatMessage>> messages,
    required Stream<core_proxy.ChatState> states,
  }) {
    try {
      _observer(chatId, messages, states).beginTask(title);
      _appendHistory('我：$title');
      _notifyNative();
    } catch (_) {}
  }

  /// Ensures an observer exists without starting a task, e.g. for a
  /// queued message: when Core later dequeues it and processing
  /// starts, it is recorded under [pendingTitle].
  static void watchChat({
    required String chatId,
    required String pendingTitle,
    required Stream<List<core_proxy.ChatMessage>> messages,
    required Stream<core_proxy.ChatState> states,
  }) {
    try {
      _observer(chatId, messages, states).pendingTitle = pendingTitle;
    } catch (_) {}
  }

  /// User steered the running task with extra guidance.
  static void noteSupplement(String chatId, String text) {
    _observers[chatId]?.noteUserStep('用户纠偏', text);
  }

  /// User pressed stop; the verdict becomes cancelled when Core
  /// settles back to idle/completed.
  static void noteCancelled(String chatId) {
    _observers[chatId]?.noteCancelled();
  }

  /// The send itself was rejected before Core accepted the task.
  static void noteSendFailed(String chatId, Object error) {
    _observers[chatId]?.finish(TaskVerdict.failed, '发送失败：$error');
  }

  static _ChatTaskObserver _observer(
    String chatId,
    Stream<List<core_proxy.ChatMessage>> messages,
    Stream<core_proxy.ChatState> states,
  ) {
    final existing = _observers[chatId];
    if (existing != null) {
      existing.touch();
      return existing;
    }
    // Cap concurrent watches; evict the longest-idle observer.
    if (_observers.length >= 4) {
      final idle = _observers.values.where((o) => !o.isRunning).toList()
        ..sort((a, b) => a.lastActivityMs.compareTo(b.lastActivityMs));
      if (idle.isNotEmpty) {
        idle.first.dispose();
        _observers.remove(idle.first.chatId);
      }
    }
    final observer = _ChatTaskObserver(
      chatId: chatId,
      messages: messages,
      states: states,
      onExpired: () => _observers.remove(chatId),
    );
    _observers[chatId] = observer;
    return observer;
  }
}

class _ChatTaskObserver {
  _ChatTaskObserver({
    required this.chatId,
    required Stream<List<core_proxy.ChatMessage>> messages,
    required Stream<core_proxy.ChatState> states,
    required this.onExpired,
  }) : _startedAtMs = DateTime.now().millisecondsSinceEpoch {
    _messagesSub = messages.listen(_onMessages, onError: (Object _) {});
    _statesSub = states.listen(_onState, onError: (Object _) {});
    touch();
  }

  final String chatId;
  final void Function() onExpired;
  final int _startedAtMs;

  late final StreamSubscription<List<core_proxy.ChatMessage>> _messagesSub;
  late final StreamSubscription<core_proxy.ChatState> _statesSub;

  TaskLogEntry? _current;
  String? pendingTitle;
  bool _sawProcessing = false;
  bool _cancelRequested = false;
  bool _baselineDone = false;
  bool _firstStateSeen = false;
  bool _disposed = false;
  int lastActivityMs = DateTime.now().millisecondsSinceEpoch;

  final Set<String> _seenParts = <String>{};
  final Map<String, TaskLogStep> _thinkingSteps = <String, TaskLogStep>{};

  /// Steps that arrived before their task was known to have started
  /// (message flow can beat the state flow); replayed on start.
  final List<TaskLogStep> _pendingSteps = <TaskLogStep>[];
  String _lastUserText = '';
  String _lastAiText = '';
  Timer? _expiryTimer;
  Timer? _persistTimer;
  Timer? _stuckTimer;

  bool get isRunning => _current != null;

  void touch() {
    lastActivityMs = DateTime.now().millisecondsSinceEpoch;
    _expiryTimer?.cancel();
    if (!isRunning) {
      // Keep watching a while for queued/next turns, then let go.
      _expiryTimer = Timer(const Duration(minutes: 15), dispose);
    }
  }

  void dispose() {
    if (_disposed) {
      return;
    }
    _disposed = true;
    _expiryTimer?.cancel();
    _persistTimer?.cancel();
    _stuckTimer?.cancel();
    unawaited(_messagesSub.cancel());
    unawaited(_statesSub.cancel());
    onExpired();
  }

  void beginTask(String title) {
    touch();
    if (_current != null) {
      pendingTitle = title;
      noteUserStep('用户补充（排队/追加）', title);
      return;
    }
    _start(title);
  }

  void noteUserStep(String title, String text) {
    touch();
    final current = _current;
    if (current == null) {
      pendingTitle = text;
      return;
    }
    _addStep(
      TaskLogStep(
        atMs: DateTime.now().millisecondsSinceEpoch,
        kind: 'user',
        title: title,
        detail: text,
      ),
    );
    _persist(immediate: true);
  }

  void noteCancelled() {
    if (_current == null) {
      return;
    }
    _cancelRequested = true;
    _addStep(
      TaskLogStep(
        atMs: DateTime.now().millisecondsSinceEpoch,
        kind: 'user',
        title: '用户停止任务',
      ),
    );
    _persist(immediate: true);
  }

  void finish(TaskVerdict verdict, String detail) {
    final current = _current;
    if (current == null) {
      return;
    }
    _current = null;
    _sawProcessing = false;
    _cancelRequested = false;
    _stuckTimer?.cancel();
    current.verdict = verdict;
    current.endedAtMs = DateTime.now().millisecondsSinceEpoch;
    current.verdictDetail = detail;
    unawaited(TaskLogStore.instance.upsert(current));
    if (detail.trim().isNotEmpty) {
      TaskLogRecorder._appendHistory('小欧：${detail.trim()}');
    }
    touch();
    TaskLogRecorder._notifyNative();
  }

  void _start(String title) {
    final now = DateTime.now().millisecondsSinceEpoch;
    final entry = TaskLogEntry(
      id: '$chatId-$now',
      chatId: chatId,
      title: title.trim().isEmpty ? '任务' : title.trim(),
      startedAtMs: now,
    );
    _current = entry;
    _sawProcessing = false;
    _cancelRequested = false;
    _lastAiText = '';
    _expiryTimer?.cancel();
    // Replay steps that raced ahead of the state flow.
    for (final step in _pendingSteps) {
      if (now - step.atMs < 60000) {
        entry.steps.add(step);
      }
    }
    _pendingSteps.clear();
    _stuckTimer?.cancel();
    _stuckTimer = Timer(const Duration(minutes: 60), () {
      finish(TaskVerdict.interrupted, '长时间未收到完成状态，按中断记录');
    });
    unawaited(TaskLogStore.instance.upsert(entry));
    TaskLogRecorder._notifyNative();
  }

  void _onState(core_proxy.ChatState state) {
    if (_disposed || state.currentChatId != chatId) {
      return;
    }
    final tag = state.inputProcessingState.tag;
    final processing = tag != 'Idle' && tag != 'Completed' && tag != 'Error';
    if (processing) {
      _firstStateSeen = true;
      touch();
      if (_current == null) {
        // A turn Core started on its own (queued message dequeued,
        // voice, plugin): record it under the pending/last request.
        _start(
          pendingTitle ??
              (_lastUserText.isEmpty ? '任务' : _lastUserText),
        );
        pendingTitle = null;
      }
      _sawProcessing = true;
      return;
    }
    final isFirstState = !_firstStateSeen;
    _firstStateSeen = true;
    if (_current == null) {
      return;
    }
    if (!_sawProcessing) {
      // The first snapshot after subscribing can still show the
      // previous turn's terminal state; a later Completed/Error is
      // this task finishing faster than the processing snapshot.
      if (isFirstState || tag == 'Idle') {
        return;
      }
    }
    if (tag == 'Error') {
      final message = state.inputProcessingState.message.trim();
      finish(
        TaskVerdict.failed,
        message.isEmpty ? '处理出错' : message,
      );
    } else if (_cancelRequested) {
      finish(TaskVerdict.cancelled, '用户停止，未继续执行');
    } else if (tag == 'Completed' || _lastAiText.trim().isNotEmpty) {
      finish(
        TaskVerdict.success,
        _lastAiText.trim().isEmpty ? '已完成' : _lastAiText.trim(),
      );
    } else {
      finish(TaskVerdict.interrupted, '未收到完成状态，也没有生成回复');
    }
  }

  void _onMessages(List<core_proxy.ChatMessage> messages) {
    if (_disposed) {
      return;
    }
    var changed = false;
    final sorted = messages.toList()
      ..sort((a, b) => a.timestamp.compareTo(b.timestamp));
    for (final message in sorted) {
      if (message.sender == 'user') {
        final text = _messageText(message);
        if (text.isNotEmpty) {
          _lastUserText = text;
        }
        continue;
      }
      if (message.sender != 'ai') {
        continue;
      }
      final parts = message.parts.toList()
        ..sort((a, b) => a.sequence.compareTo(b.sequence));
      for (final part in parts) {
        final key =
            '${message.timestamp}|${part.partId}|${part.sequence}|${part.kind.name}';
        final isNew = _seenParts.add(key);
        // First snapshot: history from before this observer existed
        // is baseline, not steps of a new task.
        if (!_baselineDone && message.timestamp < _startedAtMs - 5000) {
          continue;
        }
        // Empty thinking/status/markdown parts may fill in later;
        // do not mark them seen yet.
        if (part.content.trim().isEmpty &&
            part.kind != core_proxy.MessagePartKind.toolCall &&
            part.kind != core_proxy.MessagePartKind.toolResult) {
          _seenParts.remove(key);
          continue;
        }
        if (part.kind == core_proxy.MessagePartKind.thinking && !isNew) {
          // Thinking streams in: keep the recorded excerpt current.
          final step = _thinkingSteps[key];
          if (step != null && step.detail != part.content) {
            step.detail = part.content;
            changed = true;
          }
          continue;
        }
        if (part.kind == core_proxy.MessagePartKind.markdown) {
          if (part.content.trim().isNotEmpty &&
              (_current != null ||
                  message.timestamp >= _startedAtMs - 5000)) {
            _lastAiText = part.content;
          }
          if (isNew && part.content.trim().isNotEmpty) {
            changed = _recordStep(
              TaskLogStep(
                atMs: DateTime.now().millisecondsSinceEpoch,
                kind: 'status',
                title: '生成回复',
              ),
              onceTitle: '生成回复',
            ) || changed;
          }
          continue;
        }
        if (!isNew) {
          continue;
        }
        final step = _stepForPart(part);
        if (step != null) {
          if (part.kind == core_proxy.MessagePartKind.thinking) {
            _thinkingSteps[key] = step;
          }
          changed = _recordStep(step) || changed;
        }
      }
    }
    _baselineDone = true;
    if (changed && _current != null) {
      touch();
      _persist();
    }
  }

  /// Adds [step] to the running task, or buffers it briefly when the
  /// task start has not been observed yet. Returns whether anything
  /// was recorded.
  bool _recordStep(TaskLogStep step, {String? onceTitle}) {
    final current = _current;
    if (current == null) {
      if (onceTitle == null) {
        _pendingSteps.add(step);
        if (_pendingSteps.length > 50) {
          _pendingSteps.removeRange(0, _pendingSteps.length - 50);
        }
      }
      return false;
    }
    if (onceTitle != null &&
        current.steps.any((s) => s.title == onceTitle)) {
      return false;
    }
    _addStep(step);
    return true;
  }

  void _addStep(TaskLogStep step) {
    final current = _current;
    if (current == null) {
      return;
    }
    current.steps.add(step);
    if (current.steps.length > TaskLogStore.maxStepsPerEntry) {
      current.steps.removeRange(
        0,
        current.steps.length - TaskLogStore.maxStepsPerEntry,
      );
    }
  }

  TaskLogStep? _stepForPart(core_proxy.MessagePart part) {
    final now = DateTime.now().millisecondsSinceEpoch;
    switch (part.kind) {
      case core_proxy.MessagePartKind.thinking:
        if (part.content.trim().isEmpty) {
          return null;
        }
        return TaskLogStep(
          atMs: now,
          kind: 'thinking',
          title: '思考',
          detail: part.content,
        );
      case core_proxy.MessagePartKind.toolCall:
        final name = part.toolName?.trim();
        final params = part.attributes.entries
            .map((e) => '${e.key}=${e.value}')
            .join('；');
        return TaskLogStep(
          atMs: now,
          kind: 'toolCall',
          title: '调用工具 ${name == null || name.isEmpty ? '工具' : name}',
          detail: params.isNotEmpty ? params : part.content,
        );
      case core_proxy.MessagePartKind.toolResult:
        final name = part.toolName?.trim();
        final status = part.attributes['status']?.trim().toLowerCase();
        return TaskLogStep(
          atMs: now,
          kind: 'toolResult',
          title: '工具结果 ${name == null || name.isEmpty ? '工具' : name}',
          detail: part.content,
          ok: status == null || status.isEmpty || status == 'success',
        );
      case core_proxy.MessagePartKind.status:
        if (part.content.trim().isEmpty) {
          return null;
        }
        return TaskLogStep(
          atMs: now,
          kind: 'status',
          title: '状态',
          detail: part.content,
        );
      case core_proxy.MessagePartKind.markdown:
        return null;
    }
  }

  String _messageText(core_proxy.ChatMessage message) {
    final parts = message.parts.toList()
      ..sort((a, b) => a.sequence.compareTo(b.sequence));
    return parts
        .where((p) => p.kind == core_proxy.MessagePartKind.markdown)
        .map((p) => p.content)
        .join()
        .trim();
  }

  /// Coalesces streaming bursts: at most one disk write per second
  /// while steps stream in; verdicts/user actions write at once.
  void _persist({bool immediate = false}) {
    final current = _current;
    if (current == null) {
      return;
    }
    if (immediate) {
      _persistTimer?.cancel();
      _persistTimer = null;
      unawaited(TaskLogStore.instance.upsert(current));
      return;
    }
    if (_persistTimer != null) {
      return;
    }
    _persistTimer = Timer(const Duration(seconds: 1), () {
      _persistTimer = null;
      final entry = _current;
      if (entry != null) {
        unawaited(TaskLogStore.instance.upsert(entry));
      }
    });
  }
}

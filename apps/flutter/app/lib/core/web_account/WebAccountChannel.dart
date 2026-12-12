// ignore_for_file: file_names

import 'WebAccountProvider.dart';
import 'WebToolCallParser.dart';

// 网页账号通道的任务编排：发提示词 → 解析 → 调工具 → 回喂结果 → 循环。
//
// 传输层（在 WebView 里打字发送、等回复）由界面层注入 [WebAccountTransport]；
// 工具执行由调用方注入。这样编排逻辑可单测，也不绑死某个网页。
//
// 失败策略（不静默失败）：
// - 解析失败：把错误回喂模型重试，最多 [maxParseRetries] 次；
// - 仍失败：调用 [WebAccountFallback] 回退到当前 API 模型，并带中文说明；
//   没配回退就抛 [WebAccountException] 中文报错；
// - 登录过期/限流由传输层抛 [WebAccountException]（needsRelogin），直接上抛，
//   不重试、不回退掩盖——用户要先重新登录。

/// 把一条提示词发进网页并返回模型回复原文。
/// 登录过期/限流/网页改版时抛 [WebAccountException]。
typedef WebAccountTransport = Future<String> Function(String prompt);

/// 执行一个工具，返回给模型看的结果文本。
typedef WebToolExecutor =
    Future<String> Function(String name, Map<String, Object?> arguments);

/// 回退到当前 API 模型继续任务，返回最终答复。[noticeZh] 说明为什么回退。
typedef WebAccountFallback =
    Future<String> Function(String task, String noticeZh);

class WebAccountTaskResult {
  const WebAccountTaskResult({
    required this.reply,
    required this.toolCalls,
    this.fellBackToApi = false,
    this.noticeZh,
  });

  final String reply;

  /// 实际执行过的工具名（按顺序），供界面/日志展示。
  final List<String> toolCalls;

  final bool fellBackToApi;

  /// 回退或接受非结构化答复时的中文说明；正常完成为 null。
  final String? noticeZh;
}

class WebAccountChannel {
  const WebAccountChannel({
    required this.transport,
    required this.executeTool,
    this.fallback,
    this.maxParseRetries = 2,
    this.maxToolSteps = 12,
  });

  final WebAccountTransport transport;
  final WebToolExecutor executeTool;
  final WebAccountFallback? fallback;

  /// 解析失败回喂重试次数（任务要求 1-2 次）。
  final int maxParseRetries;

  /// 防打转：工具步数上限，超了就停下说明，不无限循环烧额度。
  final int maxToolSteps;

  Future<WebAccountTaskResult> runTask({
    required String task,
    required List<WebToolSpec> tools,
  }) async {
    final history = <String>[];
    final executed = <String>[];
    var prompt = buildWebToolPrompt(task: task, tools: tools);

    for (var step = 0; step <= maxToolSteps; step++) {
      final reply = await _sendAndParse(prompt);
      switch (reply) {
        case WebFinalReply(:final text, :final unstructured):
          return WebAccountTaskResult(
            reply: text,
            toolCalls: executed,
            noticeZh: unstructured
                ? '网页模型没按格式回复，已按纯文本答复接受。'
                : null,
          );
        case WebToolCall(:final name, :final arguments):
          if (step == maxToolSteps) {
            return _fallbackOrThrow(
              task,
              executed,
              '网页通道工具步数超过 $maxToolSteps 步还没完成，已停下。',
            );
          }
          final known = tools.any((tool) => tool.name == name);
          final result = known
              ? await executeTool(name, arguments)
              : '工具 $name 不存在，只能用提示词里列出的工具。';
          if (known) {
            executed.add(name);
          }
          history.add('已调用工具 $name，参数 $arguments，结果：$result');
          prompt = buildWebToolPrompt(
            task: task,
            tools: tools,
            history: history,
          );
        case WebParseFailure():
          // _sendAndParse 已重试并处理，这里只剩回退/报错。
          return _fallbackOrThrow(
            task,
            executed,
            '网页模型连续 ${maxParseRetries + 1} 次没按工具格式回复'
            '（${reply.reasonZh}）。',
          );
      }
    }
    return _fallbackOrThrow(task, executed, '网页通道步数异常，已停下。');
  }

  /// 发送并解析；解析失败回喂重试。登录过期/限流异常直接上抛。
  Future<WebModelReply> _sendAndParse(String prompt) async {
    var currentPrompt = prompt;
    WebParseFailure? lastFailure;
    for (var attempt = 0; attempt <= maxParseRetries; attempt++) {
      final raw = await transport(currentPrompt);
      final parsed = parseWebModelReply(raw);
      if (parsed is! WebParseFailure) {
        return parsed;
      }
      lastFailure = parsed;
      currentPrompt = buildWebRetryPrompt(parsed);
    }
    // 重试用完仍是纯文本答复：接受为最终答复（带说明），别白白回退。
    final failure = lastFailure!;
    if (failure.plainText.trim().isNotEmpty &&
        !failure.plainText.contains('{')) {
      return WebFinalReply(failure.plainText.trim(), unstructured: true);
    }
    return failure;
  }

  Future<WebAccountTaskResult> _fallbackOrThrow(
    String task,
    List<String> executed,
    String reasonZh,
  ) async {
    final fallback = this.fallback;
    if (fallback == null) {
      throw WebAccountException(
        '$reasonZh 没有可回退的 API 模型，请先在模型配置里配好 API，或换回 API 模型再试。',
      );
    }
    final notice = '$reasonZh 已自动回退到当前 API 模型继续。';
    final reply = await fallback(task, notice);
    return WebAccountTaskResult(
      reply: reply,
      toolCalls: executed,
      fellBackToApi: true,
      noticeZh: notice,
    );
  }
}

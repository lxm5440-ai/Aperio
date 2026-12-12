// ignore_for_file: file_names

import 'dart:convert';

// 网页账号通道的工具调用格式约束与容错解析。
//
// 网页版模型没有原生 function calling，只能靠提示词强约束它只回一个
// JSON 对象，再在这里容错解析：
// - 去 markdown 代码块包裹、提取第一个完整 JSON 对象；
// - 修常见错误：中文引号/标点、尾随逗号、未加引号的键、单引号字符串、
//   注释、Python 式 True/False/None；
// - 形状校验：`{"tool":"工具名","arguments":{...}}` 或 `{"reply":"最终答复"}`。
// 解析失败返回 [WebParseFailure]，由通道把错误回喂模型重试，仍失败再回退 API。

/// 一个可供网页模型调用的工具说明（只用于拼提示词）。
class WebToolSpec {
  const WebToolSpec({
    required this.name,
    required this.description,
    this.parametersHint = '{}',
  });

  final String name;
  final String description;

  /// 参数形状提示，如 `{"city":"城市名"}`，给模型照着填。
  final String parametersHint;
}

sealed class WebModelReply {
  const WebModelReply();
}

/// 模型要求调用工具。
class WebToolCall extends WebModelReply {
  const WebToolCall(this.name, this.arguments);

  final String name;
  final Map<String, Object?> arguments;
}

/// 模型给出最终答复（任务完成）。
class WebFinalReply extends WebModelReply {
  const WebFinalReply(this.text, {this.unstructured = false});

  final String text;

  /// true = 没按 JSON 格式回、是纯文本（通道重试后仍如此才接受）。
  final bool unstructured;
}

/// 解析失败。[reasonZh] 回喂给模型纠正，也可直接给用户看。
class WebParseFailure extends WebModelReply {
  const WebParseFailure(this.reasonZh, {this.plainText = ''});

  final String reasonZh;

  /// 原文里疑似纯文本答复的部分（没有 JSON 时），供通道兜底接受。
  final String plainText;
}

/// 拼强格式约束提示词。[history] 是已发生的对话/工具结果，逐条原样带上。
String buildWebToolPrompt({
  required String task,
  required List<WebToolSpec> tools,
  List<String> history = const <String>[],
}) {
  final buffer = StringBuffer()
    ..writeln('你是一个能调用工具办事的助手。严格按下面格式回复，不要加任何解释、')
    ..writeln('不要用 markdown 代码块包裹，每次只输出一个 JSON 对象，二选一：')
    ..writeln('1) 要调用工具时：{"tool":"工具名","arguments":{参数}}')
    ..writeln('2) 任务完成、给最终答复时：{"reply":"答复内容"}')
    ..writeln('一次只能调用一个工具；等工具结果回来再决定下一步。')
    ..writeln()
    ..writeln('可用工具：');
  for (final tool in tools) {
    buffer.writeln('- ${tool.name}：${tool.description} 参数示例 ${tool.parametersHint}');
  }
  if (history.isNotEmpty) {
    buffer
      ..writeln()
      ..writeln('到目前为止的进展：');
    for (final entry in history) {
      buffer.writeln(entry);
    }
  }
  buffer
    ..writeln()
    ..writeln('任务：$task')
    ..writeln('现在只输出一个 JSON 对象。');
  return buffer.toString();
}

/// 解析失败后回喂模型的纠正提示。
String buildWebRetryPrompt(WebParseFailure failure) {
  return '你上一条回复格式不对：${failure.reasonZh}。'
      '请重新只输出一个 JSON 对象，不要解释、不要 markdown 包裹：'
      '调用工具用 {"tool":"工具名","arguments":{参数}}，'
      '完成任务用 {"reply":"答复内容"}。';
}

/// 解析网页模型的一条回复文本。
WebModelReply parseWebModelReply(String raw) {
  final text = raw.trim();
  if (text.isEmpty) {
    return const WebParseFailure('回复是空的');
  }
  final unfenced = _stripMarkdownFences(text);
  final jsonText = _extractFirstJsonObject(unfenced);
  if (jsonText == null) {
    return WebParseFailure('没有找到 JSON 对象', plainText: text);
  }
  Object? decoded;
  try {
    decoded = jsonDecode(jsonText);
  } on FormatException {
    try {
      decoded = jsonDecode(_repairJson(jsonText));
    } on FormatException catch (error) {
      return WebParseFailure('JSON 写错了（${error.message}）', plainText: text);
    }
  }
  if (decoded is! Map) {
    return WebParseFailure('JSON 不是对象', plainText: text);
  }
  final map = decoded.map((key, value) => MapEntry('$key', value));

  final reply = map['reply'] ?? map['answer'] ?? map['final'];
  if (reply is String && reply.trim().isNotEmpty) {
    return WebFinalReply(reply.trim());
  }

  final toolName = map['tool'] ?? map['name'] ?? map['function'];
  if (toolName is String && toolName.trim().isNotEmpty) {
    final rawArgs =
        map['arguments'] ?? map['args'] ?? map['parameters'] ?? map['input'];
    if (rawArgs == null) {
      return WebToolCall(toolName.trim(), const <String, Object?>{});
    }
    if (rawArgs is Map) {
      return WebToolCall(
        toolName.trim(),
        rawArgs.map((key, value) => MapEntry<String, Object?>('$key', value)),
      );
    }
    if (rawArgs is String) {
      try {
        final inner = jsonDecode(rawArgs);
        if (inner is Map) {
          return WebToolCall(
            toolName.trim(),
            inner.map(
              (key, value) => MapEntry<String, Object?>('$key', value),
            ),
          );
        }
      } on FormatException {
        // 落到下面统一报错。
      }
    }
    return WebParseFailure('工具参数不是 JSON 对象', plainText: text);
  }

  return WebParseFailure(
    'JSON 里既没有 "tool" 也没有 "reply" 字段',
    plainText: text,
  );
}

/// 去掉 ```json ... ``` 包裹；有代码块就取第一块内容，没有就原样返回。
String _stripMarkdownFences(String text) {
  final fence = RegExp(r'```(?:json)?\s*\n?([\s\S]*?)```');
  final match = fence.firstMatch(text);
  if (match != null) {
    return match.group(1)!.trim();
  }
  // 只有开头围栏、没结尾的情况。
  return text.replaceFirst(RegExp(r'^```(?:json)?\s*\n?'), '').trim();
}

/// 提取第一个括号平衡的 {...}（字符串内的括号不算）。
String? _extractFirstJsonObject(String text) {
  final start = text.indexOf('{');
  if (start < 0) {
    return null;
  }
  var depth = 0;
  String? quote;
  var escaped = false;
  for (var i = start; i < text.length; i++) {
    final char = text[i];
    if (escaped) {
      escaped = false;
      continue;
    }
    if (quote != null) {
      if (char == r'\') {
        escaped = true;
      } else if (char == quote) {
        quote = null;
      }
      continue;
    }
    if (char == '"' || char == "'") {
      quote = char;
    } else if (char == '{') {
      depth++;
    } else if (char == '}') {
      depth--;
      if (depth == 0) {
        return text.substring(start, i + 1);
      }
    }
  }
  // 没闭合：把剩下的全给修复环节试试（可能只是少个右括号）。
  return text.substring(start);
}

/// 修模型常犯的 JSON 错误。只在严格解析失败后用，修不好就如实报错。
String _repairJson(String source) {
  var text = source
      .replaceAll('“', '"')
      .replaceAll('”', '"')
      .replaceAll('‘', "'")
      .replaceAll('’', "'")
      .replaceAll('：', ':')
      .replaceAll('，', ',');
  text = _stripCommentsAndConvertSingleQuotes(text);
  // 未加引号的键：{tool: "x"} -> {"tool": "x"}
  text = text.replaceAllMapped(
    RegExp(r'([{,]\s*)([A-Za-z_][A-Za-z0-9_]*)(\s*:)'),
    (match) => '${match.group(1)}"${match.group(2)}"${match.group(3)}',
  );
  // Python 式字面量（只在值位置粗略替换，字符串内误伤概率低）。
  text = text
      .replaceAll(RegExp(r':\s*True\b'), ': true')
      .replaceAll(RegExp(r':\s*False\b'), ': false')
      .replaceAll(RegExp(r':\s*None\b'), ': null');
  // 尾随逗号。
  text = text.replaceAll(RegExp(r',\s*([}\]])'), r'$1');
  // 少闭合括号就补齐。
  final open = '{'.allMatches(text).length;
  final close = '}'.allMatches(text).length;
  if (open > close) {
    text = text + ('}' * (open - close));
  }
  return text;
}

/// 去掉 // 与 /* */ 注释，并把单引号字符串转成双引号（转义内部双引号）。
String _stripCommentsAndConvertSingleQuotes(String source) {
  final buffer = StringBuffer();
  var i = 0;
  while (i < source.length) {
    final char = source[i];
    final next = i + 1 < source.length ? source[i + 1] : '';
    if (char == '/' && next == '/') {
      while (i < source.length && source[i] != '\n') {
        i++;
      }
      continue;
    }
    if (char == '/' && next == '*') {
      i += 2;
      while (i + 1 < source.length &&
          !(source[i] == '*' && source[i + 1] == '/')) {
        i++;
      }
      i += 2;
      continue;
    }
    if (char == '"' || char == "'") {
      final quote = char;
      buffer.write('"');
      i++;
      while (i < source.length && source[i] != quote) {
        final inner = source[i];
        if (inner == r'\' && i + 1 < source.length) {
          // 单引号字符串里的 \' 转双引号后不用转义；其余转义原样保留。
          if (quote == "'" && source[i + 1] == "'") {
            buffer.write("'");
          } else {
            buffer.write(inner);
            buffer.write(source[i + 1]);
          }
          i += 2;
          continue;
        }
        if (inner == '"' && quote == "'") {
          buffer.write(r'\"');
        } else {
          buffer.write(inner);
        }
        i++;
      }
      buffer.write('"');
      i++; // 跳过结束引号（越界也无妨，循环条件会停）。
      continue;
    }
    buffer.write(char);
    i++;
  }
  return buffer.toString();
}

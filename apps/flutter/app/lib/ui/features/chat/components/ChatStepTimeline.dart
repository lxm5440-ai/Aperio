// ignore_for_file: file_names

import 'package:flutter/material.dart';

import '../../../../core/proxy/generated/CoreProxyModels.g.dart' as core_proxy;
import '../viewmodel/ChatViewModel.dart';

/// Compact step timeline under an assistant message, derived only from the
/// message parts Core actually exposes (thinking / toolCall / toolResult /
/// markdown). No timings or token counts are invented; a plain text reply
/// with no thinking or tool parts renders nothing.
class ChatStepTimeline extends StatelessWidget {
  const ChatStepTimeline({super.key, required this.message});

  final ChatUiMessage message;

  @override
  Widget build(BuildContext context) {
    if (message.sender != 'ai') {
      return const SizedBox.shrink();
    }
    var thinkingCount = 0;
    var toolResultCount = 0;
    var hasMarkdown = false;
    final toolNames = <String>[];
    for (final part in message.parts) {
      switch (part.kind) {
        case core_proxy.MessagePartKind.thinking:
          if (part.content.trim().isNotEmpty) {
            thinkingCount += 1;
          }
        case core_proxy.MessagePartKind.toolCall:
          final name = part.toolName?.trim();
          toolNames.add(name == null || name.isEmpty ? '工具' : name);
        case core_proxy.MessagePartKind.toolResult:
          toolResultCount += 1;
        case core_proxy.MessagePartKind.markdown:
          if (part.content.trim().isNotEmpty) {
            hasMarkdown = true;
          }
        case core_proxy.MessagePartKind.status:
          break;
      }
    }
    if (thinkingCount == 0 && toolNames.isEmpty) {
      return const SizedBox.shrink();
    }
    final steps = <String>[
      if (thinkingCount > 0) '理解 · 思考 $thinkingCount 段',
      if (toolNames.isNotEmpty)
        '工具调用 ${toolNames.length} 次'
            '（${toolNames.take(3).join('、')}'
            '${toolNames.length > 3 ? ' 等' : ''}）',
      if (toolResultCount > 0 && toolResultCount != toolNames.length)
        '工具结果 $toolResultCount 个',
      if (hasMarkdown) '生成回复',
    ];
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 2, 16, 8),
      child: Wrap(
        spacing: 4,
        runSpacing: 4,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: <Widget>[
          for (var index = 0; index < steps.length; index++) ...<Widget>[
            if (index > 0)
              Text(
                '→',
                style: theme.textTheme.labelSmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: BoxDecoration(
                color: theme.colorScheme.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(999),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Icon(
                    Icons.check_circle_outline,
                    size: 13,
                    color: theme.colorScheme.primary,
                  ),
                  const SizedBox(width: 4),
                  Text(steps[index], style: theme.textTheme.labelSmall),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

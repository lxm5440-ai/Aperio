// ignore_for_file: file_names

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../../core/host/FileShareService.dart';
import '../../../../core/logging/TaskLog.dart';

/// 任务日志：每一次任务的请求、路径（每一步结果）和最终判定，
/// 落盘保存（已脱敏），随时可查看列表与详情，可分享或清空。
class TaskLogSettingsPanel extends StatefulWidget {
  const TaskLogSettingsPanel({super.key, this.store});

  /// Injectable for tests; defaults to the shared store.
  final TaskLogStore? store;

  @override
  State<TaskLogSettingsPanel> createState() => _TaskLogSettingsPanelState();
}

class _TaskLogSettingsPanelState extends State<TaskLogSettingsPanel> {
  TaskLogStore get _store => widget.store ?? TaskLogStore.instance;

  @override
  void initState() {
    super.initState();
    unawaited(_store.load());
  }

  Rect _shareOrigin() {
    final box = context.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) {
      return const Rect.fromLTWH(0, 0, 1, 1);
    }
    return box.localToGlobal(Offset.zero) & box.size;
  }

  Future<void> _share(String text, String name) async {
    try {
      await FileShareService.shareBytes(
        bytes: Uint8List.fromList(utf8.encode(text)),
        name: name,
        mimeType: 'text/plain',
        sharePositionOrigin: _shareOrigin(),
      );
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('分享失败：$error')));
      }
    }
  }

  Future<void> _confirmClear() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('清空任务日志？'),
        content: const Text('全部任务记录将被删除，无法恢复。进行中的任务会继续记录。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('清空'),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      await _store.clear();
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('任务日志已清空')));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ValueListenableBuilder<int>(
      valueListenable: _store.revision,
      builder: (context, _, _) {
        final entries = _store.entries;
        return ListView(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 20),
          children: [
            Text(
              '每次任务的路径、每步结果和最终判定都会落盘保存（密钥等敏感信息已脱敏），'
              '最多保留最近 ${TaskLogStore.maxEntries} 条。点任意一条看详情。',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: entries.isEmpty
                        ? null
                        : () => _share(
                            _store.exportText(),
                            'aperio-task-log-${DateTime.now().millisecondsSinceEpoch}.log',
                          ),
                    icon: const Icon(Icons.share_outlined, size: 18),
                    label: const Text('分享全部（已脱敏）'),
                  ),
                ),
                const SizedBox(width: 8),
                OutlinedButton.icon(
                  onPressed: entries.isEmpty ? null : _confirmClear,
                  icon: const Icon(Icons.delete_outline, size: 18),
                  label: const Text('清空'),
                ),
              ],
            ),
            const SizedBox(height: 12),
            if (entries.isEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 48),
                child: Column(
                  children: [
                    Icon(
                      Icons.receipt_long_outlined,
                      size: 40,
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                    const SizedBox(height: 8),
                    Text(
                      '暂无任务记录\n发一条消息让助手办事，这里就会记下全过程',
                      textAlign: TextAlign.center,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              )
            else
              for (final entry in entries) _entryTile(context, entry),
          ],
        );
      },
    );
  }

  Widget _entryTile(BuildContext context, TaskLogEntry entry) {
    final theme = Theme.of(context);
    final (icon, color) = _verdictStyle(context, entry.verdict);
    final duration = entry.duration;
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: ListTile(
        leading: Icon(icon, color: color),
        title: Text(
          entry.title.isEmpty ? '任务' : entry.title,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
        ),
        subtitle: Text(
          '${entry.verdict.label} · ${_formatTime(entry.startedAtMs)}'
          '${duration == null ? '' : ' · ${TaskLogStore.formatDuration(duration)}'}'
          ' · ${entry.steps.length} 步\n${entry.pathSummary}',
          maxLines: 3,
          overflow: TextOverflow.ellipsis,
        ),
        isThreeLine: true,
        trailing: const Icon(Icons.chevron_right),
        onTap: () => Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => _TaskLogDetailPage(store: _store, entryId: entry.id),
          ),
        ),
      ),
    );
  }
}

class _TaskLogDetailPage extends StatelessWidget {
  const _TaskLogDetailPage({required this.store, required this.entryId});

  final TaskLogStore store;
  final String entryId;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ValueListenableBuilder<int>(
      valueListenable: store.revision,
      builder: (context, _, _) {
        TaskLogEntry? entry;
        for (final candidate in store.entries) {
          if (candidate.id == entryId) {
            entry = candidate;
            break;
          }
        }
        return Scaffold(
          appBar: AppBar(
            title: const Text('任务详情'),
            actions: [
              if (entry != null) ...[
                IconButton(
                  tooltip: '复制',
                  icon: const Icon(Icons.copy_outlined),
                  onPressed: () async {
                    await Clipboard.setData(
                      ClipboardData(text: store.exportText(entry)),
                    );
                    if (context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text('已复制，可粘贴反馈')),
                      );
                    }
                  },
                ),
                IconButton(
                  tooltip: '分享',
                  icon: const Icon(Icons.share_outlined),
                  onPressed: () async {
                    final box = context.findRenderObject() as RenderBox?;
                    final origin = box != null && box.hasSize
                        ? box.localToGlobal(Offset.zero) & box.size
                        : const Rect.fromLTWH(0, 0, 1, 1);
                    try {
                      await FileShareService.shareBytes(
                        bytes: Uint8List.fromList(
                          utf8.encode(store.exportText(entry)),
                        ),
                        name:
                            'aperio-task-${entry!.startedAtMs}.log',
                        mimeType: 'text/plain',
                        sharePositionOrigin: origin,
                      );
                    } catch (error) {
                      if (context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(content: Text('分享失败：$error')),
                        );
                      }
                    }
                  },
                ),
              ],
            ],
          ),
          body: entry == null
              ? const Center(child: Text('这条记录已被清空'))
              : ListView(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 20),
                  children: [
                    Text(
                      entry.title.isEmpty ? '任务' : entry.title,
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      '开始：${_formatTime(entry.startedAtMs)}'
                      '${entry.endedAtMs == null ? '' : '\n结束：${_formatTime(entry.endedAtMs!)}'}'
                      '${entry.duration == null ? '' : ' · 用时 ${TaskLogStore.formatDuration(entry.duration!)}'}'
                      '\n路径：${entry.pathSummary}',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 16),
                    Text(
                      '执行过程（${entry.steps.length} 步）',
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 8),
                    if (entry.steps.isEmpty)
                      Text(
                        '暂无步骤记录',
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      )
                    else
                      for (var i = 0; i < entry.steps.length; i++)
                        _stepTile(context, i, entry.steps[i]),
                    const SizedBox(height: 16),
                    Card(
                      color: theme.colorScheme.surfaceContainerHighest
                          .withValues(alpha: 0.5),
                      child: Padding(
                        padding: const EdgeInsets.all(14),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Icon(
                                  _verdictStyle(context, entry.verdict).$1,
                                  color: _verdictStyle(
                                    context,
                                    entry.verdict,
                                  ).$2,
                                  size: 20,
                                ),
                                const SizedBox(width: 8),
                                Text(
                                  '最终判定：${entry.verdict.label}',
                                  style: theme.textTheme.titleSmall?.copyWith(
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ],
                            ),
                            if (entry.verdictDetail.isNotEmpty) ...[
                              const SizedBox(height: 8),
                              SelectableText(entry.verdictDetail),
                            ],
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
        );
      },
    );
  }

  Widget _stepTile(BuildContext context, int index, TaskLogStep step) {
    final theme = Theme.of(context);
    final (icon, color) = switch (step.ok) {
      true => (Icons.check_circle_outline, theme.colorScheme.primary),
      false => (Icons.error_outline, theme.colorScheme.error),
      null => (Icons.circle_outlined, theme.colorScheme.onSurfaceVariant),
    };
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 18, color: color),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${index + 1}. ${step.title} · ${_formatClock(step.atMs)}',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
                if (step.detail.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: SelectableText(
                      step.detail,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

(IconData, Color) _verdictStyle(BuildContext context, TaskVerdict verdict) {
  final scheme = Theme.of(context).colorScheme;
  return switch (verdict) {
    TaskVerdict.running => (Icons.hourglass_top_outlined, scheme.primary),
    TaskVerdict.success => (Icons.check_circle_outline, scheme.primary),
    TaskVerdict.failed => (Icons.error_outline, scheme.error),
    TaskVerdict.cancelled => (
      Icons.cancel_outlined,
      scheme.onSurfaceVariant,
    ),
    TaskVerdict.interrupted => (
      Icons.warning_amber_outlined,
      scheme.tertiary,
    ),
  };
}

String _formatTime(int ms) {
  final time = DateTime.fromMillisecondsSinceEpoch(ms).toLocal();
  String two(int value) => value.toString().padLeft(2, '0');
  return '${time.month}月${time.day}日 ${two(time.hour)}:${two(time.minute)}:${two(time.second)}';
}

String _formatClock(int ms) {
  final time = DateTime.fromMillisecondsSinceEpoch(ms).toLocal();
  String two(int value) => value.toString().padLeft(2, '0');
  return '${two(time.hour)}:${two(time.minute)}:${two(time.second)}';
}

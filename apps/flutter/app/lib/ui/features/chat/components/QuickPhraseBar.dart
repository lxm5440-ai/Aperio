// ignore_for_file: file_names

import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';

import '../../../../core/proxy/generated/CoreProxyClients.g.dart';
import '../viewmodel/ChatViewModel.dart';

/// Editable quick-phrase chips shown above the chat input.
///
/// Saved phrases persist through the Core preference storage (the same
/// file-backed store the settings store uses), so they survive
/// restarts without a platform-specific file API. Context recommendations
/// are derived locally from the last messages and are never persisted.
class QuickPhraseBar extends StatefulWidget {
  const QuickPhraseBar({
    super.key,
    required this.clients,
    required this.messages,
    required this.onSend,
  });

  final GeneratedCoreProxyClients clients;
  final List<ChatUiMessage> messages;

  /// Sends [text] through the existing composer send path.
  final ValueChanged<String> onSend;

  static const List<String> defaultPhrases = <String>[
    '今天天气怎么样',
    '现在几点，电量多少',
    '定明天早上的闹钟',
    '新建任务',
  ];

  @override
  State<QuickPhraseBar> createState() => _QuickPhraseBarState();
}

class _QuickPhraseBarState extends State<QuickPhraseBar> {
  static const String _prefsFile = 'user_preferences.preferences.json';
  static const String _prefsKey = 'quick_phrases_v1';

  List<String> _phrases = List<String>.of(QuickPhraseBar.defaultPhrases);
  bool _loaded = false;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    try {
      final values = await widget.clients.preferencesPreferenceStorageManager
          .getPreferences(fileName: _prefsFile, keys: <String>[_prefsKey]);
      final raw = values[_prefsKey];
      if (raw is String && raw.isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is List) {
          final phrases = decoded
              .whereType<String>()
              .map((phrase) => phrase.trim())
              .where((phrase) => phrase.isNotEmpty)
              .toList(growable: false);
          if (mounted) {
            setState(() {
              _phrases = phrases;
              _loaded = true;
            });
            return;
          }
        }
      }
    } catch (_) {
      // A broken preference value must never block the composer; defaults stay.
    }
    if (mounted) {
      setState(() => _loaded = true);
    }
  }

  Future<void> _persist() async {
    try {
      await widget.clients.preferencesPreferenceStorageManager.setPreferences(
        fileName: _prefsFile,
        values: <String, Object?>{_prefsKey: jsonEncode(_phrases)},
      );
    } catch (_) {
      // Keep the in-memory list usable even if persistence fails once.
    }
  }

  void _updatePhrases(List<String> phrases) {
    setState(() => _phrases = phrases);
    unawaited(_persist());
  }

  /// Rule-based follow-ups from the most recent user/assistant text.
  List<String> get _recommendations {
    final recent = widget.messages.reversed
        .where((message) => message.sender == 'user' || message.sender == 'ai')
        .take(2)
        .map((message) => message.displayText)
        .join('\n')
        .toLowerCase();
    if (recent.trim().isEmpty) {
      return const <String>[];
    }
    final rules = <(List<String>, List<String>)>[
      (
        <String>['天气', '气温', '下雨', '温度'],
        <String>['明天天气怎么样', '出门穿什么合适', '需要带伞吗'],
      ),
      (
        <String>['闹钟', '提醒我', '定时'],
        <String>['把闹钟改到明天早上7点', '取消刚才的闹钟', '再定一个10分钟后的提醒'],
      ),
      (
        <String>['代码', '报错', '函数', 'bug', '异常'],
        <String>['解释一下这段代码', '帮我优化这段代码', '哪里可能有问题'],
      ),
      (
        <String>['任务', '待办', 'todo'],
        <String>['列出我的任务', '把刚才的任务标记完成'],
      ),
      (
        <String>['翻译', '英文', '英语'],
        <String>['再翻译成英文', '换个更口语的说法'],
      ),
      (
        <String>['总结', '文章', '要点'],
        <String>['提炼三个要点', '用一句话总结'],
      ),
      (
        <String>['电量', '几点', '时间'],
        <String>['今天是星期几', '明天有什么安排'],
      ),
    ];
    for (final (keywords, suggestions) in rules) {
      if (keywords.any(recent.contains)) {
        return suggestions
            .where((suggestion) => !_phrases.contains(suggestion))
            .take(3)
            .toList(growable: false);
      }
    }
    return const <String>[];
  }

  Future<void> _showManageDialog() async {
    final addController = TextEditingController();
    await showDialog<void>(
      context: context,
      builder: (dialogContext) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            void refresh(List<String> phrases) {
              _updatePhrases(phrases);
              setDialogState(() {});
            }

            return AlertDialog(
              title: const Text('快捷词条'),
              content: SizedBox(
                width: 420,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 420),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      Flexible(
                        child: _phrases.isEmpty
                            ? const Padding(
                                padding: EdgeInsets.symmetric(vertical: 16),
                                child: Text('暂无词条，在下面添加一条吧'),
                              )
                            : ListView.builder(
                                shrinkWrap: true,
                                itemCount: _phrases.length,
                                itemBuilder: (context, index) {
                                  final phrase = _phrases[index];
                                  return ListTile(
                                    dense: true,
                                    title: Text(phrase),
                                    trailing: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: <Widget>[
                                        IconButton(
                                          icon: const Icon(Icons.edit_outlined),
                                          tooltip: '编辑',
                                          onPressed: () async {
                                            final edited =
                                                await _showEditPhraseDialog(
                                                  phrase,
                                                );
                                            if (edited != null &&
                                                edited.isNotEmpty) {
                                              final next =
                                                  List<String>.of(_phrases);
                                              next[index] = edited;
                                              refresh(next);
                                            }
                                          },
                                        ),
                                        IconButton(
                                          icon: const Icon(
                                            Icons.delete_outline,
                                          ),
                                          tooltip: '删除',
                                          onPressed: () {
                                            final next = List<String>.of(
                                              _phrases,
                                            )..removeAt(index);
                                            refresh(next);
                                          },
                                        ),
                                      ],
                                    ),
                                  );
                                },
                              ),
                      ),
                      const SizedBox(height: 8),
                      Row(
                        children: <Widget>[
                          Expanded(
                            child: TextField(
                              controller: addController,
                              decoration: const InputDecoration(
                                hintText: '输入新词条',
                                isDense: true,
                              ),
                              onSubmitted: (_) => _addPhrase(
                                addController,
                                refresh,
                              ),
                            ),
                          ),
                          IconButton(
                            icon: const Icon(Icons.add),
                            tooltip: '添加',
                            onPressed: () =>
                                _addPhrase(addController, refresh),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
              actions: <Widget>[
                TextButton(
                  onPressed: () => refresh(
                    List<String>.of(QuickPhraseBar.defaultPhrases),
                  ),
                  child: const Text('恢复默认'),
                ),
                FilledButton(
                  onPressed: () => Navigator.of(dialogContext).pop(),
                  child: const Text('完成'),
                ),
              ],
            );
          },
        );
      },
    );
    addController.dispose();
  }

  void _addPhrase(
    TextEditingController controller,
    void Function(List<String>) refresh,
  ) {
    final text = controller.text.trim();
    if (text.isEmpty || _phrases.contains(text)) {
      return;
    }
    refresh(<String>[..._phrases, text]);
    controller.clear();
  }

  Future<String?> _showEditPhraseDialog(String initial) async {
    final controller = TextEditingController(text: initial);
    final result = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('编辑词条'),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: const InputDecoration(isDense: true),
          onSubmitted: (value) =>
              Navigator.of(dialogContext).pop(value.trim()),
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () =>
                Navigator.of(dialogContext).pop(controller.text.trim()),
            child: const Text('保存'),
          ),
        ],
      ),
    );
    controller.dispose();
    return result;
  }

  @override
  Widget build(BuildContext context) {
    final recommendations = _recommendations;
    return SizedBox(
      height: 40,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        children: <Widget>[
          for (final phrase in _phrases)
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: GestureDetector(
                onLongPress: _loaded ? _showManageDialog : null,
                child: ActionChip(
                  label: Text(phrase),
                  onPressed: () => widget.onSend(phrase),
                ),
              ),
            ),
          for (final suggestion in recommendations)
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: ActionChip(
                avatar: const Icon(Icons.auto_awesome, size: 16),
                label: Text('推荐 · $suggestion'),
                onPressed: () => widget.onSend(suggestion),
              ),
            ),
          IconButton(
            icon: const Icon(Icons.tune, size: 20),
            tooltip: '管理快捷词条（长按词条也可）',
            visualDensity: VisualDensity.compact,
            onPressed: _loaded ? _showManageDialog : null,
          ),
        ],
      ),
    );
  }
}

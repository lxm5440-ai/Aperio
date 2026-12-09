// ignore_for_file: file_names
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../assistant_identity/AssistantIdentityStore.dart';

/// 无障碍-free 界面读取检测卡片：通过 Shizuku 界面服务读一次当前窗口的
/// 节点树（text/desc/id/可点击/坐标），把中文结果和节点样本显示出来。
/// 不需要开启无障碍；Shizuku 未运行/配对证书过期时显示重新配对指引。
/// 接入方式：在设置详情页的任意卡片列表里放 `const UiNodeProbeCard()`。
class UiNodeProbeCard extends StatefulWidget {
  const UiNodeProbeCard({super.key});

  @override
  State<UiNodeProbeCard> createState() => _UiNodeProbeCardState();
}

class _UiNodeProbeCardState extends State<UiNodeProbeCard> {
  static const _assistantChannel = MethodChannel('app.operit/assistant');

  bool _probing = false;
  String? _message;
  bool _ok = false;
  List<String> _sampleLines = const <String>[];

  Future<void> _probe() async {
    if (_probing) return;
    setState(() {
      _probing = true;
      _message = '正在通过 Shizuku 读取当前界面节点树…';
      _sampleLines = const <String>[];
    });
    try {
      final raw = await _assistantChannel.invokeMethod<String>(
        'probeUiNodeTree',
      );
      final decoded = jsonDecode(raw ?? '{}');
      final map = decoded is Map ? decoded : const <String, Object?>{};
      final sample = map['sample'];
      final lines = <String>[];
      if (sample is List) {
        for (final entry in sample) {
          if (entry is! Map) continue;
          final text = '${entry['text'] ?? ''}';
          final desc = '${entry['contentDesc'] ?? ''}';
          final id = '${entry['resourceId'] ?? ''}';
          final label = text.isNotEmpty
              ? text
              : (desc.isNotEmpty ? desc : id);
          if (label.isEmpty) continue;
          lines.add(
            '${entry['isClickable'] == true ? '可点击' : '节点'} · $label · ${entry['bounds'] ?? ''}',
          );
        }
      }
      if (!mounted) return;
      setState(() {
        _ok = map['ok'] == true;
        final shizukuOnly = AssistantIdentityStore.current.value.shizukuOnlyMode;
        _message = '${map['message'] ?? '检测完成'}'
            '${shizukuOnly ? '' : (map['accessibilityCompanionEnabled'] == true ? '（无障碍伴侣当前已开启，可作备用通道）' : '（无障碍伴侣未开启）')}';
        _sampleLines = lines;
      });
    } on PlatformException catch (error) {
      if (!mounted) return;
      setState(() {
        _ok = false;
        _message = '检测失败：${error.message ?? error.code}';
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _ok = false;
        _message = '检测失败：$error';
      });
    } finally {
      if (mounted) setState(() => _probing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text('界面读取检测（无需无障碍）', style: theme.textTheme.titleMedium),
            const SizedBox(height: 8),
            ValueListenableBuilder<AssistantIdentity>(
              valueListenable: AssistantIdentityStore.current,
              builder: (context, identity, _) => Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    identity.shizukuOnlyMode
                        ? '仅 Shizuku 模式已开：全走 Shizuku，不再提示无障碍关闭。'
                        : '双后端：优先 Shizuku，读不到时改用无障碍伴侣（仅读取）。',
                  ),
                  // Read-only here: the switch itself lives in
                  // 工作台 · 功能中心, this card is the detailed test.
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    dense: true,
                    title: const Text('仅 Shizuku 模式'),
                    subtitle: const Text('开关在工作台 · 功能中心，这里只看状态、做检测。'),
                    trailing: Chip(
                      label: Text(identity.shizukuOnlyMode ? '已开' : '已关'),
                      visualDensity: VisualDensity.compact,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            FilledButton(
              onPressed: _probing ? null : _probe,
              child: Text(_probing ? '检测中…' : '检测节点树读取'),
            ),
            if (_message != null) ...<Widget>[
              const SizedBox(height: 12),
              Text(
                _message!,
                style: TextStyle(
                  color: _ok
                      ? theme.colorScheme.primary
                      : theme.colorScheme.error,
                ),
              ),
            ],
            for (final line in _sampleLines) ...<Widget>[
              const SizedBox(height: 4),
              Text(line, style: theme.textTheme.bodySmall),
            ],
          ],
        ),
      ),
    );
  }
}

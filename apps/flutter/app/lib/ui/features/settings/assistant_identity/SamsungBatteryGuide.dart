// ignore_for_file: file_names
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// 三星电池白名单引导：后台常驻唤醒 / 悬浮小光点被 One UI 杀掉时，
/// 按步骤把本应用设为「不受限制」并加入「永不休眠应用」。
///
/// 复用现有保活入口：按钮走 MainActivity 的 `openBatterySettings`
/// （豁免弹窗 → 应用电池页 → 通用列表的回退链，见
/// AndroidBatterySettings.kt），状态走 `isBatteryWhitelisted`。
/// 接入方式：在 AssistantIdentitySettingsCard 现有「电池不受限制设置」
/// 按钮旁加一个入口，`Navigator.push` 到本页即可（见 stage35 报告）。
class SamsungBatteryGuidePage extends StatefulWidget {
  const SamsungBatteryGuidePage({super.key});

  @override
  State<SamsungBatteryGuidePage> createState() =>
      _SamsungBatteryGuidePageState();
}

class _SamsungBatteryGuidePageState extends State<SamsungBatteryGuidePage>
    with WidgetsBindingObserver {
  static const _assistantChannel = MethodChannel('app.operit/assistant');

  bool? _whitelisted;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_refresh());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Returning from the system battery page: re-check right away.
    if (state == AppLifecycleState.resumed) unawaited(_refresh());
  }

  Future<void> _refresh() async {
    final value = await _assistantChannel
        .invokeMethod<bool>('isBatteryWhitelisted')
        .catchError((Object _) => null);
    if (mounted) setState(() => _whitelisted = value);
  }

  Future<void> _openBatterySettings() async {
    final opened = await _assistantChannel
        .invokeMethod<bool>('openBatterySettings')
        .catchError((Object _) => false);
    if (!mounted) return;
    if (opened != true) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('打不开电池设置，请手动到 设置 → 应用程序 → 本应用 → 电池'),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final whitelisted = _whitelisted;
    return Scaffold(
      appBar: AppBar(title: const Text('电池白名单引导')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: <Widget>[
          Card(
            child: ListTile(
              leading: Icon(
                whitelisted == true
                    ? Icons.battery_charging_full
                    : Icons.battery_alert_outlined,
                color: whitelisted == true
                    ? theme.colorScheme.primary
                    : theme.colorScheme.error,
              ),
              title: Text(
                whitelisted == null
                    ? '正在检测电池优化状态…'
                    : whitelisted
                    ? '已不受电池优化限制'
                    : '还受电池优化限制，后台唤醒可能被杀',
              ),
              subtitle: const Text('检测的是系统豁免状态；「永不休眠」需在系统设置里再确认一次。'),
            ),
          ),
          const SizedBox(height: 16),
          Text('按顺序做这三步', style: theme.textTheme.titleMedium),
          const SizedBox(height: 8),
          const _GuideStep(
            index: 1,
            title: '点下面的按钮，允许不受限制',
            body: '系统会弹出电池优化豁免确认，点「允许」。没弹窗就进入应用电池页，把使用情况选为「不受限制」。',
          ),
          const _GuideStep(
            index: 2,
            title: '加入永不休眠应用',
            body:
                '打开 设置 → 电池 → 后台使用限制 → 永不休眠应用，点 + 把本应用加进去。'
                '这一步没有系统弹窗，只能手动加；不加的话息屏久了仍可能被休眠。',
          ),
          const _GuideStep(
            index: 3,
            title: '回到这里确认',
            body: '返回本页，上面的状态应变成「已不受电池优化限制」。然后去测试唤醒：息屏说唤醒词。'
                '重启或覆盖安装后，打开一次应用恢复常驻聆听。',
          ),
          const SizedBox(height: 16),
          FilledButton.icon(
            onPressed: () => unawaited(_openBatterySettings()),
            icon: const Icon(Icons.battery_saver_outlined),
            label: const Text('打开电池不受限制设置'),
          ),
          const SizedBox(height: 8),
          TextButton.icon(
            onPressed: () => unawaited(_refresh()),
            icon: const Icon(Icons.refresh),
            label: const Text('重新检测'),
          ),
        ],
      ),
    );
  }
}

class _GuideStep extends StatelessWidget {
  const _GuideStep({
    required this.index,
    required this.title,
    required this.body,
  });

  final int index;
  final String title;
  final String body;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          CircleAvatar(
            radius: 14,
            backgroundColor: theme.colorScheme.primaryContainer,
            child: Text('$index', style: theme.textTheme.labelMedium),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(title, style: theme.textTheme.titleSmall),
                const SizedBox(height: 4),
                Text(body, style: theme.textTheme.bodyMedium),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

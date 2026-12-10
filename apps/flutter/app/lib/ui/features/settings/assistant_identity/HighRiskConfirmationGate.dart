// ignore_for_file: file_names

import 'package:flutter/material.dart';

/// High-risk confirmation gate (Dart side).
///
/// What already exists: the native UI server intercepts sensitive
/// clicks （支付/删除/发送/授权/转账） before executing them and tells
/// the model to ask the user, then retry the identical click within
/// 10 minutes. This file adds the missing Dart-side classification so
/// the same categories are named consistently, plus the overlay
/// confirm payload: the confirm/cancel buttons live in the floating
/// mini-window and must be tapped manually — a voice "确认" never
/// confirms. Query/navigation work is classified silent and executes
/// without any confirmation.
///
/// Native/plugin callers can ask Dart via the `overlayHighRiskConfirm`
/// channel method (handled in AIChatScreen) with `{label, packageName}`
/// and receive [HighRiskDecision.toChannelMap]; after the user taps in
/// the mini-window the native side reports back
/// `overlayHighRiskConfirmResult` with `{confirmed, category}` and
/// only then retries the original action.
enum HighRiskCategory {
  none,
  transfer,
  order,
  delete,
  systemSettings,
  sendMessage,
  authorization,
}

extension HighRiskCategoryLabel on HighRiskCategory {
  String get label => switch (this) {
    HighRiskCategory.none => '普通操作',
    HighRiskCategory.transfer => '转账/付款',
    HighRiskCategory.order => '下单/购买',
    HighRiskCategory.delete => '删除',
    HighRiskCategory.systemSettings => '改系统设置',
    HighRiskCategory.sendMessage => '发送消息',
    HighRiskCategory.authorization => '授权',
  };

  String get wireName => name;
}

class HighRiskDecision {
  const HighRiskDecision({
    required this.category,
    required this.silent,
    required this.reason,
  });

  final HighRiskCategory category;

  /// Query/navigation: execute quietly, report in the overlay.
  final bool silent;
  final String reason;

  bool get requiresConfirmation =>
      !silent && category != HighRiskCategory.none;

  Map<String, Object> toChannelMap({required String actionLabel}) =>
      <String, Object>{
        'category': category.wireName,
        'categoryLabel': category.label,
        'silent': silent,
        'requiresConfirmation': requiresConfirmation,
        'reason': reason,
        if (requiresConfirmation)
          'confirmOverlay': HighRiskConfirmationGate.confirmOverlayPayload(
            category: category,
            actionLabel: actionLabel,
          ),
      };
}

class HighRiskConfirmationGate {
  HighRiskConfirmationGate._();

  /// Matches the native gate: one confirmation, one action, 10 minutes.
  static const int confirmExpiryMinutes = 10;

  // Checked in order: 删除订单 must classify as delete, not order;
  // 确认订单 as order. Keep destructive verbs first.
  static const List<(HighRiskCategory, List<String>)> _rules =
      <(HighRiskCategory, List<String>)>[
        (
          HighRiskCategory.delete,
          <String>[
            '删除',
            '清空',
            '移除',
            '注销账号',
            '格式化',
            '卸载',
            '清空回收站',
            '永久删除',
          ],
        ),
        (
          HighRiskCategory.transfer,
          <String>[
            '转账',
            '汇款',
            '付款',
            '支付',
            '确认付款',
            '立即支付',
            '收款',
            '提现',
            '充值',
          ],
        ),
        (
          HighRiskCategory.order,
          <String>[
            '下单',
            '提交订单',
            '确认订单',
            '立即购买',
            '去结算',
            '结算',
            '订票',
            '预订',
            '购买',
          ],
        ),
        (
          HighRiskCategory.systemSettings,
          <String>[
            '改系统设置',
            '修改系统设置',
            '关闭权限',
            '开启权限',
            '授予权限',
            '设为默认',
            '默认应用',
            '无障碍开关',
            '悬浮窗权限',
            '电池不受限制',
            '允许安装',
            '恢复出厂',
          ],
        ),
        (
          HighRiskCategory.authorization,
          <String>['授权', '允许访问', '同意并继续', '绑定账号'],
        ),
        (
          HighRiskCategory.sendMessage,
          <String>['发送消息', '发送', '发给', '回复消息'],
        ),
      ];

  /// Read-only intent: query / search / route / navigation. These run
  /// silently (background, overlay report) unless a high-risk verb is
  /// also present — e.g. 查路线 silent, 订票到贵阳 is an order.
  static const List<String> _silentHints = <String>[
    '查询',
    '查一下',
    '查查',
    '搜索',
    '搜一下',
    '路线',
    '怎么走',
    '导航',
    '查看',
    '看一下',
    '打开',
    '附近',
    '天气',
    '几点',
    '多少',
  ];

  static HighRiskDecision classify(String label, {String packageName = ''}) {
    final text = label.trim();
    if (text.isEmpty) {
      return const HighRiskDecision(
        category: HighRiskCategory.none,
        silent: true,
        reason: '无动作描述，按普通操作处理',
      );
    }
    for (final (category, keywords) in _rules) {
      for (final keyword in keywords) {
        if (text.contains(keyword)) {
          // 发送 is too broad alone （发送位置/发送文件 in a query flow
          // still sends something, so it stays gated); only pure
          // read-only phrasing escapes, and only for sendMessage when
          // the label is clearly a query about messages.
          if (category == HighRiskCategory.sendMessage &&
              (text.contains('查') || text.contains('看'))) {
            continue;
          }
          return HighRiskDecision(
            category: category,
            silent: false,
            reason: '命中高风险分类「${category.label}」（关键词：$keyword）',
          );
        }
      }
    }
    final silent = _silentHints.any(text.contains);
    return HighRiskDecision(
      category: HighRiskCategory.none,
      silent: silent,
      reason: silent ? '查询/导航类，静默执行并在浮层汇报' : '普通操作，无需确认',
    );
  }

  /// Payload for the native mini-window confirm card. Buttons are
  /// manual-tap only; there is deliberately no voice-confirm path.
  static Map<String, Object> confirmOverlayPayload({
    required HighRiskCategory category,
    required String actionLabel,
  }) => <String, Object>{
    'phase': 'confirm',
    'category': category.wireName,
    'categoryLabel': category.label,
    'text': '高风险操作确认（${category.label}）：$actionLabel\n请在小窗里手动点「确认执行」或「取消」，语音不能代替确认。',
    'buttons': <Map<String, String>>[
      <String, String>{'id': 'confirm', 'label': '确认执行'},
      <String, String>{'id': 'cancel', 'label': '取消'},
    ],
    'manualTapOnly': true,
    'voiceConfirmAllowed': false,
    'expiryMinutes': confirmExpiryMinutes,
    'resultCallback': 'overlayHighRiskConfirmResult',
  };

  /// In-app fallback when no overlay is available (desktop, no
  /// overlay permission): same manual-tap rule, plain dialog.
  static Future<bool> showInAppConfirmDialog(
    BuildContext context, {
    required HighRiskCategory category,
    required String actionLabel,
  }) async {
    final confirmed = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => AlertDialog(
        title: Text('高风险操作确认（${category.label}）'),
        content: Text('$actionLabel\n\n确认后才会执行；取消则什么都不会发生。'),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('确认执行'),
          ),
        ],
      ),
    );
    return confirmed ?? false;
  }
}

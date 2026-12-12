// ignore_for_file: file_names

import 'dart:async';
import 'dart:convert';

import 'package:webview_all/webview_all.dart';

import '../../core/web_account/WebAccountPageScript.dart';
import '../../core/web_account/WebAccountProvider.dart';

/// 在内嵌网页里把一条提示词发出去并等回复的驱动层，
/// 设置页试发与对话页网页通道共用这一份（脚本见 WebAccountPageScript）。
///
/// 每一步都有界：填入要回读确认、发送要确认输入框清空、等回复有总超时
/// 并通过 [onProgress] 报已等秒数，绝不无限卡在「发送中」。
/// 失败抛 [WebAccountException]，messageZh 直接给用户看。
class WebAccountPageDriver {
  WebAccountPageDriver({
    required this.controller,
    required this.provider,
    this.onProgress,
  });

  final WebViewController controller;
  final WebAccountProvider provider;

  /// 中文进度说明（填入/发送/等回复已等 N 秒），界面直接显示。
  final void Function(String messageZh)? onProgress;

  bool _cancelled = false;

  /// 用户取消：下一次轮询时抛中文取消说明停下。
  void cancel() => _cancelled = true;

  bool get cancelled => _cancelled;

  static const Duration _replyTimeout = Duration(seconds: 90);
  static const Duration _pollInterval = Duration(milliseconds: 1500);

  /// 读当前网址+页面文字判断登录过期/限流；没异常返回 null。
  Future<WebAccountStatus?> detectProblem() async {
    final url = await controller.currentUrl() ?? '';
    final text = await evalString(
      'document.body ? document.body.innerText.slice(0, 3000) : ""',
    );
    return detectWebAccountProblem(url: url, pageText: text);
  }

  Future<bool> hasInput() async =>
      await evalString(webAccountHasInputScript(provider)) == 'yes';

  /// 发送一条提示词并返回回复原文（WebAccountTransport 形状）。
  Future<String> sendPrompt(String prompt) async {
    _throwIfCancelled();
    final before = await evalString(webAccountLastReplyScript(provider));

    // 1) 填入并回读确认。
    onProgress?.call('正在把内容填进${provider.displayName}输入框…');
    var fill = await evalString(webAccountFillScript(provider, prompt));
    if (fill == 'fill-failed') {
      // 框架可能还没渲染完/刚重渲染把值冲掉，等一下重填一次。
      await Future<void>.delayed(const Duration(milliseconds: 800));
      _throwIfCancelled();
      fill = await evalString(webAccountFillScript(provider, prompt));
    }
    if (fill == 'no-input') {
      final problem = await detectProblem();
      throw WebAccountException(
        problem == WebAccountStatus.sessionExpired
            ? '登录已过期，找不到聊天输入框，请重新登录。'
            : '找不到聊天输入框，网页可能改版或还没进聊天页，通道暂时失效。',
        status: problem == WebAccountStatus.sessionExpired
            ? WebAccountStatus.sessionExpired
            : WebAccountStatus.pageChanged,
        needsRelogin: problem == WebAccountStatus.sessionExpired,
      );
    }
    if (fill != 'filled') {
      throw const WebAccountException(
        '内容填不进网页输入框（网页可能改版），请在网页里手动确认后重试。',
        status: WebAccountStatus.pageChanged,
      );
    }

    // 2) 等框架重渲染：React 受控框填值后发送按钮要下一帧才变可用，
    //    同一 tick 点发送/回车读到的还是空内容——这是之前卡住的主因。
    await Future<void>.delayed(const Duration(milliseconds: 700));
    _throwIfCancelled();

    // 3) 发送并确认输入框清空；没清空再补一次发送，仍不行明确报错，
    //    不再傻等回复超时。
    onProgress?.call('已填入，正在发送…');
    var sent = false;
    for (var attempt = 0; attempt < 2 && !sent; attempt++) {
      final how = await evalString(webAccountSendScript(provider));
      if (how == 'no-input') {
        throw const WebAccountException(
          '发送时输入框不见了，网页可能正在跳转，请稍后重试。',
          status: WebAccountStatus.pageChanged,
        );
      }
      for (var i = 0; i < 6; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 700));
        _throwIfCancelled();
        final state = await evalString(
          webAccountInputStateScript(provider),
        );
        if (state == 'empty' || state == 'gone') {
          sent = true;
          break;
        }
      }
    }
    if (!sent) {
      throw const WebAccountException(
        '内容已填入但没能发送出去（发送按钮/回车都没生效，网页可能改版），'
        '请在网页里手动点发送，或换回 API 模型。',
        status: WebAccountStatus.pageChanged,
      );
    }

    // 4) 轮询等回复：文本变化后连续两次相同视为生成完成；总超时 90 秒，
    //    期间每轮报进度，登录过期/限流立刻停下说明。
    final startedAt = DateTime.now();
    String? lastSeen;
    var stableCount = 0;
    while (true) {
      _throwIfCancelled();
      final waited = DateTime.now().difference(startedAt);
      if (waited > _replyTimeout) {
        throw const WebAccountException(
          '等回复超时（90 秒），网页可能还在生成或已卡住，请手动看一眼后重试。',
          status: WebAccountStatus.pageChanged,
        );
      }
      onProgress?.call('已发送，等${provider.displayName}回复…已等 ${waited.inSeconds} 秒');
      await Future<void>.delayed(_pollInterval);
      final problem = await detectProblem();
      if (problem == WebAccountStatus.sessionExpired) {
        throw const WebAccountException(
          '登录已过期，请重新登录后再试。',
          status: WebAccountStatus.sessionExpired,
          needsRelogin: true,
        );
      }
      if (problem == WebAccountStatus.rateLimited) {
        throw const WebAccountException(
          '被限流了（发太快或额度用完），请稍后再试，或换回 API 模型。',
          status: WebAccountStatus.rateLimited,
        );
      }
      final reply = await evalString(webAccountLastReplyScript(provider));
      if (reply.isEmpty || reply == before) {
        continue;
      }
      if (reply == lastSeen) {
        stableCount++;
        if (stableCount >= 2) {
          return reply;
        }
      } else {
        lastSeen = reply;
        stableCount = 0;
      }
    }
  }

  void _throwIfCancelled() {
    if (_cancelled) {
      throw const WebAccountException('已取消发送。');
    }
  }

  /// 执行 JS 并把结果统一成字符串（各平台返回值形态不一）。
  Future<String> evalString(String script) async {
    try {
      final result = await controller.runJavaScriptReturningResult(script);
      if (result is String) {
        if (result.length >= 2 && result.startsWith('"')) {
          try {
            final decoded = jsonDecode(result);
            if (decoded is String) {
              return decoded;
            }
          } on FormatException {
            return result;
          }
        }
        return result;
      }
      return result?.toString() ?? '';
    } catch (_) {
      return '';
    }
  }
}

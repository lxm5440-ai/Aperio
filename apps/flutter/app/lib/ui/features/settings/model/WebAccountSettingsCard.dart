// ignore_for_file: file_names

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:webview_all/webview_all.dart';

import '../../../../core/web_account/WebAccountChannel.dart';
import '../../../../core/web_account/WebAccountProvider.dart';
import '../../../../core/web_account/WebAccountStore.dart';
import '../../../../core/web_account/WebToolCallParser.dart';
import '../../../common/WebAccountPageDriver.dart';

/// 网页端账号通道（实验）设置卡片，放在模型配置页。
///
/// 登录在内嵌 WebView 里完成，会话由 WebView 保存在本机；这里不存密码。
/// 诚实标注：非官方接口、可能限流/封号、各家费用不同，都写在界面上。
class WebAccountSettingsCard extends StatefulWidget {
  const WebAccountSettingsCard({super.key});

  @override
  State<WebAccountSettingsCard> createState() => _WebAccountSettingsCardState();
}

class _WebAccountSettingsCardState extends State<WebAccountSettingsCard> {
  final TextEditingController _customUrlController = TextEditingController();
  bool _customUrlSeeded = false;

  @override
  void initState() {
    super.initState();
    unawaited(WebAccountStore.load());
  }

  @override
  void dispose() {
    _customUrlController.dispose();
    super.dispose();
  }

  Future<void> _save(WebAccountConfig config) async {
    try {
      await WebAccountStore.save(config);
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('保存失败：$error')));
      }
    }
  }

  Future<void> _openLoginPage(WebAccountConfig config) async {
    // 自定义网址以输入框当前内容为准（还没按回车保存也算）。
    if (config.provider.isCustom) {
      config = config.copyWith(customUrl: _customUrlController.text.trim());
      await _save(config);
    }
    final url = config.activeUrl;
    if (url.isEmpty || Uri.tryParse(url)?.hasScheme != true) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('先填一个有效的网址（https:// 开头）')));
      return;
    }
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => WebAccountLoginPage(config: config),
      ),
    );
    await WebAccountStore.load(force: true);
  }

  Future<void> _clearSession() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('清除网页登录状态？'),
        content: const Text(
          '会清掉内嵌网页的全部 Cookie，网页账号要重新登录；'
          '应用里其他网页（如工作区浏览器）的登录状态也会一起清掉。',
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('清除'),
          ),
        ],
      ),
    );
    if (confirmed != true) {
      return;
    }
    await WebViewCookieManager().clearCookies();
    final config = WebAccountStore.current.value;
    await _save(
      config.copyWith(statuses: const <String, WebAccountStatus>{}),
    );
    if (mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('已清除，下次打开要重新登录')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ValueListenableBuilder<WebAccountConfig>(
      valueListenable: WebAccountStore.current,
      builder: (context, config, _) {
        if (!_customUrlSeeded && config.customUrl.isNotEmpty) {
          _customUrlSeeded = true;
          _customUrlController.text = config.customUrl;
        }
        final provider = config.provider;
        final status = config.statusOf(provider.id);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('启用网页账号通道（实验）'),
              subtitle: const Text('用网页登录态做任务，不替代 API'),
              value: config.enabled,
              onChanged: (value) =>
                  unawaited(_save(config.copyWith(enabled: value))),
            ),
            const SizedBox(height: 4),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: <Widget>[
                for (final candidate in webAccountProviders)
                  ChoiceChip(
                    label: Text(candidate.displayName),
                    selected: candidate.id == provider.id,
                    onSelected: (_) => unawaited(
                      _save(config.copyWith(providerId: candidate.id)),
                    ),
                  ),
              ],
            ),
            if (provider.isCustom) ...<Widget>[
              const SizedBox(height: 12),
              TextField(
                controller: _customUrlController,
                keyboardType: TextInputType.url,
                decoration: const InputDecoration(
                  labelText: '聊天网页地址',
                  hintText: 'https://…',
                  border: OutlineInputBorder(),
                ),
                onSubmitted: (value) =>
                    unawaited(_save(config.copyWith(customUrl: value.trim()))),
              ),
            ],
            const SizedBox(height: 12),
            Text(provider.billingNote, style: theme.textTheme.bodySmall),
            const SizedBox(height: 4),
            Text(
              '非官方接口：模拟打字发送，改版可能失效，也可能触发限流/验证码/封号。'
              '登录只存本机。Google 登录被拦时改用邮箱。',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.error,
              ),
            ),
            const SizedBox(height: 12),
            Row(
              children: <Widget>[
                Icon(
                  status == WebAccountStatus.signedIn
                      ? Icons.check_circle_outline
                      : Icons.info_outline,
                  size: 18,
                  color: status == WebAccountStatus.signedIn
                      ? theme.colorScheme.primary
                      : theme.colorScheme.error,
                ),
                const SizedBox(width: 6),
                Expanded(child: Text('${provider.displayName}：${status.labelZh}')),
              ],
            ),
            const SizedBox(height: 12),
            Row(
              children: <Widget>[
                FilledButton.icon(
                  onPressed: () => unawaited(_openLoginPage(config)),
                  icon: const Icon(Icons.login),
                  label: Text(
                    status == WebAccountStatus.sessionExpired
                        ? '重新登录'
                        : '打开登录页',
                  ),
                ),
                const SizedBox(width: 8),
                OutlinedButton(
                  onPressed: () => unawaited(_clearSession()),
                  child: const Text('清除登录状态'),
                ),
              ],
            ),
          ],
        );
      },
    );
  }
}

/// 内嵌登录页：用户自己登录；底部可检测状态、试发一条验证通道。
/// 试发走完整的「强格式提示词 → 解析 → 失败重试」编排，
/// 试发失败只在这里提示；对话页正式发送失败会回退 API 模型。
class WebAccountLoginPage extends StatefulWidget {
  const WebAccountLoginPage({super.key, required this.config});

  final WebAccountConfig config;

  @override
  State<WebAccountLoginPage> createState() => _WebAccountLoginPageState();
}

class _WebAccountLoginPageState extends State<WebAccountLoginPage> {
  late final WebViewController _controller;
  bool _loading = true;
  bool _busy = false;
  WebAccountPageDriver? _driver;
  String _statusText = '在网页里登录你的账号，登录好点下面「检测状态」。';

  WebAccountProvider get _provider => widget.config.provider;

  @override
  void initState() {
    super.initState();
    _controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      // 去掉 WebView 标记的普通浏览器 UA，否则多家登录页直接拒绝打开。
      ..setUserAgent(
        'Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 '
        '(KHTML, like Gecko) Chrome/126.0.0.0 Mobile Safari/537.36',
      )
      ..setNavigationDelegate(
        NavigationDelegate(
          onPageStarted: (_) {
            if (mounted) {
              setState(() => _loading = true);
            }
          },
          onPageFinished: (_) {
            if (mounted) {
              setState(() => _loading = false);
            }
            unawaited(_detectAndRecord(quiet: true));
          },
          onWebResourceError: (error) {
            if (mounted && error.isForMainFrame == true) {
              setState(
                () => _statusText = '网页打开失败：${error.description}。检查网络/代理后重试。',
              );
            }
          },
        ),
      )
      ..loadRequest(Uri.parse(widget.config.activeUrl));
  }

  /// 读当前网址+页面文字，判断登录过期/限流/已登录并记录状态。
  Future<WebAccountStatus> _detectAndRecord({bool quiet = false}) async {
    final driver = WebAccountPageDriver(
      controller: _controller,
      provider: _provider,
    );
    final problem = await driver.detectProblem();
    final hasInput = await driver.hasInput();
    final status =
        problem ??
        (hasInput ? WebAccountStatus.signedIn : WebAccountStatus.unknown);
    // 自动检测（页面刚加载完）没结论时不覆盖已有状态，免得误报未登录。
    if (!quiet || status != WebAccountStatus.unknown) {
      await WebAccountStore.recordStatus(_provider.id, status);
    }
    if (mounted && !quiet) {
      setState(() {
        _statusText = switch (status) {
          WebAccountStatus.signedIn => '已登录，通道可用。可以返回，或试发一条验证。',
          WebAccountStatus.sessionExpired => '还没登录或登录已过期，请在上方网页里重新登录。',
          WebAccountStatus.rateLimited => '页面提示限流/验证，请稍后再试，或先在网页里手动处理。',
          WebAccountStatus.pageChanged => '网页结构异常，通道可能已失效。',
          WebAccountStatus.unknown => '还没检测到聊天输入框，登录完成后到聊天页再检测。',
        };
      });
    }
    return status;
  }

  Future<void> _testSend() async {
    setState(() {
      _busy = true;
      _statusText = '正在试发（模拟打字发送，等网页回复）…';
    });
    final driver = WebAccountPageDriver(
      controller: _controller,
      provider: _provider,
      onProgress: (message) {
        if (mounted && _busy) {
          setState(() => _statusText = message);
        }
      },
    );
    _driver = driver;
    final channel = WebAccountChannel(
      transport: driver.sendPrompt,
      executeTool: (name, arguments) async => '测试工具已执行，参数 $arguments',
      fallback: (task, notice) async =>
          '（骨架提示：正式接线后这里会回退当前 API 模型继续，$notice）',
    );
    try {
      final result = await channel
          .runTask(
            task: '这是通道测试：请调用工具 ping，参数 message 填「通道正常」，'
                '拿到工具结果后用 reply 回复测试结论。',
            tools: const <WebToolSpec>[
              WebToolSpec(
                name: 'ping',
                description: '通道测试工具',
                parametersHint: '{"message":"任意文字"}',
              ),
            ],
          )
          // 试发总超时：多轮发送每轮都有界，这里再兜一层，
          // 绝不无限卡在「试发中」。
          .timeout(
            const Duration(minutes: 5),
            onTimeout: () => throw const WebAccountException(
              '试发超时（5 分钟还没完成），网页可能卡住了，请刷新页面后重试。',
              status: WebAccountStatus.pageChanged,
            ),
          );
      await WebAccountStore.recordStatus(
        _provider.id,
        WebAccountStatus.signedIn,
      );
      if (mounted) {
        setState(() {
          _statusText =
              '试发完成。工具调用：${result.toolCalls.isEmpty ? '无' : result.toolCalls.join('、')}；'
              '答复：${result.reply}'
              '${result.noticeZh == null ? '' : '\n${result.noticeZh}'}';
        });
      }
    } on WebAccountException catch (error) {
      if (error.status != WebAccountStatus.unknown) {
        await WebAccountStore.recordStatus(_provider.id, error.status);
      }
      if (mounted) {
        setState(() {
          _statusText = error.needsRelogin
              ? '${error.messageZh} 你已经在登录页了，登录好再试发。'
              : error.messageZh;
        });
      }
    } catch (error) {
      if (mounted) {
        setState(() => _statusText = '试发失败：$error');
      }
    } finally {
      _driver = null;
      if (mounted) {
        setState(() => _busy = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text('${_provider.displayName}登录（实验）'),
        actions: <Widget>[
          IconButton(
            tooltip: '刷新',
            icon: const Icon(Icons.refresh),
            onPressed: () => unawaited(_controller.reload()),
          ),
        ],
      ),
      body: Column(
        children: <Widget>[
          if (_loading) const LinearProgressIndicator(),
          Expanded(child: WebViewWidget(controller: _controller)),
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  Text(_statusText),
                  const SizedBox(height: 8),
                  Row(
                    children: <Widget>[
                      OutlinedButton(
                        onPressed: _busy
                            ? null
                            : () => unawaited(_detectAndRecord()),
                        child: const Text('检测状态'),
                      ),
                      const SizedBox(width: 8),
                      FilledButton(
                        onPressed: _busy ? null : () => unawaited(_testSend()),
                        child: Text(_busy ? '试发中…' : '试发一条测试'),
                      ),
                      if (_busy) ...<Widget>[
                        const SizedBox(width: 8),
                        OutlinedButton(
                          onPressed: () => _driver?.cancel(),
                          child: const Text('取消试发'),
                        ),
                      ],
                    ],
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

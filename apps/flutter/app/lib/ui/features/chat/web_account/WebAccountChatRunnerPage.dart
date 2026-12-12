// ignore_for_file: file_names

import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:webview_all/webview_all.dart';

import '../../../../core/proxy/generated/CoreProxyClients.g.dart';
import '../../../../core/proxy/generated/CoreProxyModels.g.dart' as core_proxy;
import '../../../../core/web_account/WebAccountChannel.dart';
import '../../../../core/web_account/WebAccountProvider.dart';
import '../../../../core/web_account/WebAccountStore.dart';
import '../../../../core/web_account/WebToolCallParser.dart';
import '../../../common/WebAccountPageDriver.dart';

/// 对话页网页通道一轮发送的结果，交回对话页处理。
class WebAccountChatOutcome {
  const WebAccountChatOutcome({this.reply, this.fallbackNoticeZh});

  /// 网页模型给出的最终答复（成功时非空）。
  final String? reply;

  /// 需要改用 API 模型继续时给用户的中文说明。
  final String? fallbackNoticeZh;

  bool get shouldFallbackToApi => fallbackNoticeZh != null;
}

/// 对话页选中网页账号后发消息打开的运行页（实验）。
///
/// 网页可见：用户能看到模拟打字/发送全过程，登录过期可直接在页里重登。
/// 成功后答复由对话页写进对话历史；失败（非登录问题）自动回退 API。
/// 工具只开放只读常用项（时间/设备/定位/通知/应用列表/使用时长/音乐状态），
/// 不开放打开应用等会绕过应用接入白名单的操作。
class WebAccountChatRunnerPage extends StatefulWidget {
  const WebAccountChatRunnerPage({
    super.key,
    required this.config,
    required this.task,
    required this.clients,
  });

  final WebAccountConfig config;
  final String task;

  /// Core 工具执行入口（只读常用工具）。
  final GeneratedCoreProxyClients clients;

  @override
  State<WebAccountChatRunnerPage> createState() =>
      _WebAccountChatRunnerPageState();
}

class _WebAccountChatRunnerPageState extends State<WebAccountChatRunnerPage> {
  late final WebViewController _controller;
  WebAccountPageDriver? _driver;
  bool _loading = true;
  bool _running = false;
  bool _started = false;
  String _statusText = '正在打开网页…';
  String? _reply;
  String? _noticeZh;
  bool _needsRelogin = false;

  WebAccountProvider get _provider => widget.config.provider;

  @override
  void initState() {
    super.initState();
    _controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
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
            if (!_started) {
              _started = true;
              // 等网页框架渲染完再找输入框，免得误报找不到。
              unawaited(
                Future<void>.delayed(
                  const Duration(milliseconds: 1200),
                ).then((_) => _run()),
              );
            }
          },
          onWebResourceError: (error) {
            if (mounted && error.isForMainFrame == true && !_running) {
              setState(
                () => _statusText = '网页打开失败：${error.description}。检查网络/代理后重试。',
              );
            }
          },
        ),
      )
      ..loadRequest(Uri.parse(widget.config.activeUrl));
  }

  Future<void> _run() async {
    if (_running || !mounted) {
      return;
    }
    setState(() {
      _running = true;
      _needsRelogin = false;
      _statusText = '正在通过${_provider.displayName}发送（实验）…';
    });
    final driver = WebAccountPageDriver(
      controller: _controller,
      provider: _provider,
      onProgress: (message) {
        if (mounted && _running) {
          setState(() => _statusText = message);
        }
      },
    );
    _driver = driver;
    final channel = WebAccountChannel(
      transport: driver.sendPrompt,
      // 只读常用工具走 Core 执行；解析失败重试后由 fallback 回退 API。
      executeTool: _executeTool,
      fallback: (task, notice) async =>
          throw WebAccountException(notice, status: WebAccountStatus.pageChanged),
    );
    try {
      final result = await channel
          .runTask(
            task: widget.task,
            tools: _webTools,
          )
          .timeout(
            const Duration(minutes: 6),
            onTimeout: () => throw const WebAccountException(
              '网页通道超时（6 分钟还没完成），已改用 API 模型继续。',
              status: WebAccountStatus.pageChanged,
            ),
          );
      await WebAccountStore.recordStatus(
        _provider.id,
        WebAccountStatus.signedIn,
      );
      if (mounted) {
        setState(() {
          _reply = result.reply;
          _noticeZh = result.noticeZh;
          _statusText = '已收到${_provider.displayName}回复（实验通道）。'
              '点「完成」返回对话，回复会写进对话历史。';
        });
      }
    } on WebAccountException catch (error) {
      if (error.status != WebAccountStatus.unknown) {
        await WebAccountStore.recordStatus(_provider.id, error.status);
      }
      if (!mounted) {
        return;
      }
      if (error.needsRelogin) {
        // 登录过期不自动回退掩盖：留在本页让用户重登，或手动改用 API。
        setState(() {
          _needsRelogin = true;
          _statusText = '${error.messageZh}请在上方网页里重新登录，'
              '登录好点「重新发送」；也可以改用 API 模型。';
        });
      } else if (driver.cancelled) {
        setState(() => _statusText = '已取消。可以重新发送，或改用 API 模型。');
      } else {
        // 其余失败自动回退 API，并把中文原因带回对话页提示。
        Navigator.of(context).pop(
          WebAccountChatOutcome(
            fallbackNoticeZh: error.messageZh.contains('已自动回退')
                ? error.messageZh
                : '${error.messageZh}已自动改用 API 模型继续。',
          ),
        );
      }
    } catch (error) {
      if (mounted) {
        Navigator.of(context).pop(
          WebAccountChatOutcome(
            fallbackNoticeZh: '网页通道失败（$error），已自动改用 API 模型继续。',
          ),
        );
      }
    } finally {
      _driver = null;
      if (mounted) {
        setState(() => _running = false);
      }
    }
  }


  /// 网页通道开放的只读常用工具（current_time 本地执行，其余走 Core）。
  static const List<WebToolSpec> _webTools = <WebToolSpec>[
    WebToolSpec(
      name: 'current_time',
      description: '获取当前日期时间',
      parametersHint: '{}',
    ),
    WebToolSpec(
      name: 'device_info',
      description: '获取设备信息（型号、系统、电量等）',
      parametersHint: '{}',
    ),
    WebToolSpec(
      name: 'get_device_location',
      description: '获取当前定位（含地址）',
      parametersHint: '{"timeout":10,"include_address":true}',
    ),
    WebToolSpec(
      name: 'get_notifications',
      description: '查看当前通知',
      parametersHint: '{"limit":10}',
    ),
    WebToolSpec(
      name: 'list_installed_apps',
      description: '列出已安装应用',
      parametersHint: '{"include_system_apps":false}',
    ),
    WebToolSpec(
      name: 'get_app_usage_time',
      description: '查看应用使用时长',
      parametersHint: '{"since_hours":24,"limit":10}',
    ),
    WebToolSpec(
      name: 'music_status',
      description: '查看当前音乐播放状态',
      parametersHint: '{}',
    ),
  ];

  Future<String> _executeTool(
    String name,
    Map<String, Object?> arguments,
  ) async {
    if (name == 'current_time') {
      return '当前时间：${DateTime.now()}';
    }
    try {
      final result = await widget.clients.application
          .aiToolHandler()
          .executeTool(
            tool: core_proxy.CoreOperitToolsToolExecutionManagerAiTool(
              name: name,
              parameters: arguments.entries
                  .map(
                    (entry) =>
                        core_proxy
                            .CoreOperitToolsToolExecutionManagerToolParameter(
                              name: entry.key,
                              value: entry.value?.toString() ?? '',
                            ),
                  )
                  .toList(growable: false),
            ),
          )
          .timeout(const Duration(seconds: 60));
      if (!result.success) {
        return '工具 $name 执行失败：${result.error ?? '未知错误'}。'
            '请直接用 reply 说明，或换个办法。';
      }
      final value = result.result.value;
      final text = value is core_proxy.StringResultData
          ? value.value
          : const JsonEncoder.withIndent('  ').convert(result.result.toJson());
      // 回喂网页有长度上限，结果太长截断并明说。
      return text.length > 4000
          ? '${text.substring(0, 4000)}\n…（结果太长已截断）'
          : text;
    } catch (error) {
      return '工具 $name 执行出错：$error。请直接用 reply 说明。';
    }
  }

  void _finish() {
    Navigator.of(context).pop(WebAccountChatOutcome(reply: _reply));
  }

  void _useApi() {
    _driver?.cancel();
    Navigator.of(context).pop(
      const WebAccountChatOutcome(
        fallbackNoticeZh: '已改用 API 模型发送这条消息。',
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text('${_provider.displayName}通道（实验）'),
        actions: <Widget>[
          IconButton(
            tooltip: '刷新',
            icon: const Icon(Icons.refresh),
            onPressed: _running ? null : () => unawaited(_controller.reload()),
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
                  if (_noticeZh != null) ...<Widget>[
                    const SizedBox(height: 4),
                    Text(_noticeZh!),
                  ],
                  if (_reply != null) ...<Widget>[
                    const SizedBox(height: 8),
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxHeight: 180),
                      child: SingleChildScrollView(
                        child: SelectableText(_reply!),
                      ),
                    ),
                  ],
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: <Widget>[
                      if (_running)
                        OutlinedButton(
                          onPressed: () => _driver?.cancel(),
                          child: const Text('取消发送'),
                        ),
                      if (!_running && _reply == null)
                        FilledButton(
                          onPressed: () => unawaited(_run()),
                          child: Text(_needsRelogin ? '登录好，重新发送' : '重新发送'),
                        ),
                      if (_reply != null) ...<Widget>[
                        OutlinedButton(
                          onPressed: () => unawaited(
                            Clipboard.setData(ClipboardData(text: _reply!)),
                          ),
                          child: const Text('复制回复'),
                        ),
                        FilledButton(
                          onPressed: _finish,
                          child: const Text('完成'),
                        ),
                      ],
                      OutlinedButton(
                        onPressed: _useApi,
                        child: const Text('改用 API 模型'),
                      ),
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

import 'package:flutter_test/flutter_test.dart';
import 'package:operit2/core/web_account/WebAccountChannel.dart';
import 'package:operit2/core/web_account/WebAccountPageScript.dart';
import 'package:operit2/core/web_account/WebAccountProvider.dart';
import 'package:operit2/core/web_account/WebAccountStore.dart';
import 'package:operit2/core/web_account/WebToolCallParser.dart';

void main() {
  group('parseWebModelReply', () {
    test('标准工具调用', () {
      final reply = parseWebModelReply(
        '{"tool":"open_map","arguments":{"from":"罗甸","to":"三都"}}',
      );
      expect(reply, isA<WebToolCall>());
      final call = reply as WebToolCall;
      expect(call.name, 'open_map');
      expect(call.arguments['to'], '三都');
    });

    test('去 markdown 包裹并提取首个 JSON', () {
      final reply = parseWebModelReply(
        '好的，我来调用：\n```json\n{"tool":"ping","arguments":{}}\n```\n请稍等',
      );
      expect(reply, isA<WebToolCall>());
      expect((reply as WebToolCall).name, 'ping');
    });

    test('修中文引号、尾随逗号、未加引号的键、单引号', () {
      final reply = parseWebModelReply(
        "{tool: 'ping', arguments: {message: “通道正常”,},}",
      );
      expect(reply, isA<WebToolCall>());
      final call = reply as WebToolCall;
      expect(call.arguments['message'], '通道正常');
    });

    test('参数是 JSON 字符串、别名字段', () {
      final reply = parseWebModelReply(
        '{"name":"ping","arguments":"{\\"message\\":\\"hi\\"}"}',
      );
      expect(reply, isA<WebToolCall>());
      expect((reply as WebToolCall).arguments['message'], 'hi');
    });

    test('最终答复', () {
      final reply = parseWebModelReply('{"reply":"已完成"}');
      expect(reply, isA<WebFinalReply>());
      expect((reply as WebFinalReply).text, '已完成');
    });

    test('纯文本无 JSON 是解析失败并带原文', () {
      final reply = parseWebModelReply('我已经帮你查好了，路线是……');
      expect(reply, isA<WebParseFailure>());
      expect((reply as WebParseFailure).plainText, contains('查好了'));
    });

    test('字符串里的括号不干扰提取', () {
      final reply = parseWebModelReply(
        '{"reply":"结果 {不是 JSON} 完成"} 后面还有话',
      );
      expect(reply, isA<WebFinalReply>());
      expect((reply as WebFinalReply).text, '结果 {不是 JSON} 完成');
    });
  });

  group('WebAccountChannel', () {
    const tools = <WebToolSpec>[
      WebToolSpec(name: 'ping', description: '测试', parametersHint: '{}'),
    ];

    test('工具调用后回喂结果并完成', () async {
      final prompts = <String>[];
      final replies = <String>[
        '{"tool":"ping","arguments":{"message":"hi"}}',
        '{"reply":"完成"}',
      ];
      final channel = WebAccountChannel(
        transport: (prompt) async {
          prompts.add(prompt);
          return replies.removeAt(0);
        },
        executeTool: (name, arguments) async => 'pong',
      );
      final result = await channel.runTask(task: '测试', tools: tools);
      expect(result.reply, '完成');
      expect(result.toolCalls, <String>['ping']);
      expect(prompts.last, contains('pong'));
      expect(result.fellBackToApi, isFalse);
    });

    test('解析失败回喂重试后成功', () async {
      final replies = <String>['{"foo":1}', '{"reply":"好了"}'];
      var sends = 0;
      final channel = WebAccountChannel(
        transport: (prompt) async {
          sends++;
          if (sends == 2) {
            expect(prompt, contains('格式不对'));
          }
          return replies.removeAt(0);
        },
        executeTool: (name, arguments) async => '',
      );
      final result = await channel.runTask(task: '测试', tools: tools);
      expect(result.reply, '好了');
      expect(sends, 2);
    });

    test('重试用完仍失败自动回退 API 并带中文说明', () async {
      var sends = 0;
      final channel = WebAccountChannel(
        transport: (prompt) async {
          sends++;
          return '{"foo":$sends}';
        },
        executeTool: (name, arguments) async => '',
        fallback: (task, notice) async => 'API 答复（$notice）',
      );
      final result = await channel.runTask(task: '测试', tools: tools);
      expect(sends, 3); // 首发 + 2 次重试
      expect(result.fellBackToApi, isTrue);
      expect(result.reply, contains('已自动回退到当前 API 模型'));
      expect(result.noticeZh, contains('回退'));
    });

    test('没配回退时中文报错不静默', () async {
      final channel = WebAccountChannel(
        transport: (prompt) async => '{"foo":1}',
        executeTool: (name, arguments) async => '',
      );
      await expectLater(
        channel.runTask(task: '测试', tools: tools),
        throwsA(
          isA<WebAccountException>().having(
            (error) => error.messageZh,
            'messageZh',
            contains('没有可回退的 API 模型'),
          ),
        ),
      );
    });

    test('登录过期直接上抛不重试不回退', () async {
      var sends = 0;
      final channel = WebAccountChannel(
        transport: (prompt) async {
          sends++;
          throw const WebAccountException(
            '登录已过期，请重新登录后再试。',
            status: WebAccountStatus.sessionExpired,
            needsRelogin: true,
          );
        },
        executeTool: (name, arguments) async => '',
        fallback: (task, notice) async => '不该走到这里',
      );
      await expectLater(
        channel.runTask(task: '测试', tools: tools),
        throwsA(
          isA<WebAccountException>().having(
            (error) => error.needsRelogin,
            'needsRelogin',
            isTrue,
          ),
        ),
      );
      expect(sends, 1);
    });

    test('纯文本答复重试后接受并说明', () async {
      final channel = WebAccountChannel(
        transport: (prompt) async => '路线查好了，全程约两小时。',
        executeTool: (name, arguments) async => '',
        fallback: (task, notice) async => '不该回退',
      );
      final result = await channel.runTask(task: '查路线', tools: tools);
      expect(result.reply, contains('两小时'));
      expect(result.fellBackToApi, isFalse);
      expect(result.noticeZh, contains('纯文本'));
    });
  });

  group('detectWebAccountProblem', () {
    test('登录页网址判过期', () {
      expect(
        detectWebAccountProblem(
          url: 'https://chatgpt.com/auth/login',
          pageText: '',
        ),
        WebAccountStatus.sessionExpired,
      );
    });

    test('限流文案判限流', () {
      expect(
        detectWebAccountProblem(
          url: 'https://chat.deepseek.com/',
          pageText: '请求过于频繁，请稍后再试',
        ),
        WebAccountStatus.rateLimited,
      );
    });

    test('正常聊天页无异常', () {
      expect(
        detectWebAccountProblem(
          url: 'https://chat.deepseek.com/',
          pageText: '有什么可以帮你？',
        ),
        isNull,
      );
    });
  });
  group('网页注入脚本（React 受控输入框）', () {
    final deepseek = webAccountProviderById('deepseek');

    test('填入脚本走 execCommand + 原生 setter + InputEvent 并回读', () {
      final script = webAccountFillScript(deepseek, '你好"世界');
      expect(script, contains("execCommand('insertText'"));
      expect(script, contains('HTMLTextAreaElement.prototype'));
      expect(script, contains("new InputEvent('input'"));
      expect(script, contains('fill-failed'));
      // 提示词经 JSON 编码嵌入，引号不会冲破脚本。
      expect(script, contains(r'你好\"世界'));
    });

    test('发送脚本多选择器兜底 + 回车兜底', () {
      final script = webAccountSendScript(deepseek);
      expect(script, contains('class*=\"send\"'));
      expect(script, contains("key: 'Enter'"));
      expect(script, contains('aria-disabled'));
    });

    test('各家都有发送选择器或通用兜底', () {
      for (final provider in webAccountProviders) {
        expect(webAccountSendScript(provider), contains('Enter'));
        expect(webAccountInputSelectors(provider), isNotEmpty);
      }
    });
  });

  group('对话页选中状态持久化', () {
    test('chatSelected 往返不丢', () {
      const config = WebAccountConfig(
        enabled: true,
        providerId: 'deepseek',
        chatSelected: true,
      );
      final restored = WebAccountConfig.fromJson(config.toJson());
      expect(restored.chatSelected, isTrue);
      expect(restored.enabled, isTrue);
    });
  });
}

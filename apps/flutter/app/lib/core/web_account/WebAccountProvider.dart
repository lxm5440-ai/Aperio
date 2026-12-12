// ignore_for_file: file_names

/// 网页端账号通道（实验）：用各家网页版登录态发消息，尽量像 API 一样做任务。
///
/// 诚实标注（界面上也要原样告诉用户）：
/// - 这不是各家官方接口，是在内嵌网页里模拟真人打字发送；网页改版就可能失效。
/// - 自动化操作网页可能触发各家限流、验证码，严重时可能封号，风险自担。
/// - ChatGPT / Claude 网页版好用的模型一般要 Plus / Pro 等付费订阅；
///   DeepSeek 网页版走账号余额/免费额度；豆包是免费额度。都不是「免费无限」。
/// - 登录会话只存在本机 WebView 的 Cookie / 本地存储里，不上传、不进日志。
library;

/// 一个可选的网页账号来源。自定义网址时 [id] 为 `custom`，网址由用户填。
class WebAccountProvider {
  const WebAccountProvider({
    required this.id,
    required this.displayName,
    required this.chatUrl,
    required this.billingNote,
    this.inputSelectors = const <String>[],
    this.sendButtonSelectors = const <String>[],
    this.replySelectors = const <String>[],
  });

  final String id;
  final String displayName;

  /// 打开即进聊天页（未登录会自己跳登录页）的网址。
  final String chatUrl;

  /// 费用说明，中文白话，直接显示给用户。
  final String billingNote;

  /// 输入框候选选择器（按优先级）。空 = 只用通用启发式。
  /// 各家网页改版后这里可能失效，失效时通道会明确报错，不会假装成功。
  final List<String> inputSelectors;

  /// 发送按钮候选选择器。找不到时回退到模拟回车。
  final List<String> sendButtonSelectors;

  /// 助手回复节点候选选择器。空 = 通用启发式（取页面新增的最长文本块）。
  final List<String> replySelectors;

  bool get isCustom => id == customId;

  static const String customId = 'custom';
}

/// 内置可选账号。顺序即界面顺序。
const List<WebAccountProvider> webAccountProviders = <WebAccountProvider>[
  WebAccountProvider(
    id: 'deepseek',
    displayName: 'DeepSeek 网页版',
    chatUrl: 'https://chat.deepseek.com/',
    billingNote: '走 DeepSeek 账号余额/免费额度，不是无限免费。',
    inputSelectors: <String>['textarea'],
    // DeepSeek 发送是无文字图标按钮，类名带 send；找不到时驱动层再按
    // 输入框容器内的图标按钮/回车兜底。
    sendButtonSelectors: <String>[
      'div[role="button"][class*="send"]',
      'button[class*="send"]',
    ],
    replySelectors: <String>['.ds-markdown'],
  ),
  WebAccountProvider(
    id: 'chatgpt',
    displayName: 'ChatGPT 网页版',
    chatUrl: 'https://chatgpt.com/',
    billingNote: '好用的模型一般要 ChatGPT Plus 等付费订阅，免费版限流较严。',
    inputSelectors: <String>['#prompt-textarea', 'div[contenteditable="true"]'],
    sendButtonSelectors: <String>[
      'button[data-testid="send-button"]',
      'button[data-testid="composer-submit-button"]',
      'button[aria-label="Send prompt"]',
    ],
    replySelectors: <String>['div[data-message-author-role="assistant"]'],
  ),
  WebAccountProvider(
    id: 'claude',
    displayName: 'Claude 网页版',
    chatUrl: 'https://claude.ai/new',
    billingNote: '好用的模型一般要 Claude Pro 等付费订阅，免费版额度有限。',
    inputSelectors: <String>['div[contenteditable="true"]'],
    sendButtonSelectors: <String>[
      'button[aria-label="Send message"]',
      'button[aria-label="Send Message"]',
    ],
    replySelectors: <String>['.font-claude-message'],
  ),
  WebAccountProvider(
    id: 'doubao',
    displayName: '豆包网页版',
    chatUrl: 'https://www.doubao.com/chat/',
    billingNote: '豆包免费额度内可用，超了会限流。',
    inputSelectors: <String>['textarea'],
    sendButtonSelectors: <String>[
      'button[class*="send"]',
      'div[role="button"][class*="send"]',
    ],
  ),
  WebAccountProvider(
    id: WebAccountProvider.customId,
    displayName: '自定义网址',
    chatUrl: '',
    billingNote: '自己填一个聊天网页地址，费用和规则看对方网站。',
  ),
];

WebAccountProvider webAccountProviderById(String id) {
  for (final provider in webAccountProviders) {
    if (provider.id == id) {
      return provider;
    }
  }
  return webAccountProviders.first;
}

/// 通道状态。界面据此提示，绝不静默失败。
enum WebAccountStatus {
  /// 还没登录过 / 没验证过。
  unknown,

  /// 最近一次打开确认是已登录的聊天页。
  signedIn,

  /// 登录过期或被踢下线，要重新登录。
  sessionExpired,

  /// 被限流（发太快/额度用完/触发风控）。
  rateLimited,

  /// 网页结构变了，找不到输入框或回复（通道失效，不等于账号问题）。
  pageChanged,
}

extension WebAccountStatusText on WebAccountStatus {
  String get labelZh => switch (this) {
    WebAccountStatus.unknown => '未登录/未验证',
    WebAccountStatus.signedIn => '已登录',
    WebAccountStatus.sessionExpired => '登录已过期，请重新登录',
    WebAccountStatus.rateLimited => '被限流了，请稍后再试或换回 API',
    WebAccountStatus.pageChanged => '网页改版，通道暂时失效',
  };
}

/// 通道失败，[messageZh] 直接给用户看；[needsRelogin] 时界面给一键跳登录页。
class WebAccountException implements Exception {
  const WebAccountException(
    this.messageZh, {
    this.status = WebAccountStatus.unknown,
    this.needsRelogin = false,
  });

  final String messageZh;
  final WebAccountStatus status;
  final bool needsRelogin;

  @override
  String toString() => messageZh;
}

/// 从网址和页面文本粗判登录过期/限流。宁可误报提醒，也不静默失败。
/// 返回 null 表示没看出异常。
WebAccountStatus? detectWebAccountProblem({
  required String url,
  required String pageText,
}) {
  final lowerUrl = url.toLowerCase();
  const loginUrlMarks = <String>[
    '/login',
    '/signin',
    '/sign-in',
    '/auth/',
    'accounts.google.com',
    'login.microsoftonline.com',
  ];
  if (loginUrlMarks.any(lowerUrl.contains)) {
    return WebAccountStatus.sessionExpired;
  }
  final text = pageText.toLowerCase();
  const rateLimitMarks = <String>[
    'too many requests',
    'rate limit',
    '请求过于频繁',
    '操作过于频繁',
    '额度已用完',
    '用量已达上限',
    '已达到使用上限',
    '稍后再试',
    'try again later',
    'unusual activity',
    '异常活动',
    '人机验证',
    'verify you are human',
  ];
  if (rateLimitMarks.any(text.contains)) {
    return WebAccountStatus.rateLimited;
  }
  const expiredMarks = <String>[
    'session expired',
    '登录已过期',
    '登录过期',
    '请重新登录',
    'please log in again',
    'sign in to continue',
  ];
  if (expiredMarks.any(text.contains)) {
    return WebAccountStatus.sessionExpired;
  }
  return null;
}

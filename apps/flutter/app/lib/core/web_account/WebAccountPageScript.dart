// ignore_for_file: file_names

import 'dart:convert';

import 'WebAccountProvider.dart';

// 网页账号通道注入脚本（纯字符串拼装，可单测）。
//
// DeepSeek / 豆包 / ChatGPT / Claude 都是 React（或类 React）受控输入框，
// 旧逻辑「填值后同一 tick 立刻点发送/回车」会卡住：React 状态还没更新，
// 发送按钮仍是禁用态、回车处理读到的还是空内容，于是消息根本没发出去，
// 上层只能干等回复超时，看起来就是「模拟打字卡住没发送」。
// 现在拆成三步，由驱动层串起来并逐步验证：
// 1. [webAccountFillScript] 填入并回读确认文字真的进去了；
// 2. 驱动层等一小段时间让框架重渲染（按钮变可用）；
// 3. [webAccountSendScript] 多选择器找发送按钮，找不到再回车兜底；
// 4. [webAccountInputStateScript] 确认输入框已清空（=真的发出去了），
//    没清空就明确报错，不再无限等回复。

/// 输入框候选：各家专用在前，通用启发式兜底。
List<String> webAccountInputSelectors(WebAccountProvider provider) => <String>[
  ...provider.inputSelectors,
  'textarea',
  'div[contenteditable="true"]',
  '[role="textbox"]',
];

/// 回复节点候选：各家专用在前，通用启发式兜底。
List<String> webAccountReplySelectors(WebAccountProvider provider) =>
    provider.replySelectors.isEmpty
    ? const <String>['[class*="markdown"]', '[class*="message"]', 'article']
    : provider.replySelectors;

const String _findInputJs = r'''
  function __waFindInput(selectors) {
    for (var s = 0; s < selectors.length; s++) {
      var nodes = document.querySelectorAll(selectors[s]);
      for (var i = 0; i < nodes.length; i++) {
        var el = nodes[i];
        var rect = el.getBoundingClientRect();
        // offsetParent 对 fixed 定位元素为 null，不能只靠它判可见。
        if (rect.width > 0 && rect.height > 0 &&
            getComputedStyle(el).visibility !== 'hidden') {
          return el;
        }
      }
    }
    return null;
  }
  function __waInputText(el) {
    if (!el) return '';
    if (el.tagName === 'TEXTAREA' || el.tagName === 'INPUT') {
      return el.value || '';
    }
    return el.innerText || el.textContent || '';
  }
''';

/// 页面里有没有聊天输入框：返回 'yes' / 'no'。
String webAccountHasInputScript(WebAccountProvider provider) =>
    '''
(function(){
$_findInputJs
  return __waFindInput(${jsonEncode(webAccountInputSelectors(provider))})
    ? 'yes' : 'no';
})()
''';

/// 把 [text] 填进输入框。返回：
/// - 'filled'：回读确认文字已在框里；
/// - 'no-input'：找不到输入框；
/// - 'fill-failed'：填了但被框架回滚/没进去。
String webAccountFillScript(WebAccountProvider provider, String text) =>
    '''
(function(){
$_findInputJs
  var input = __waFindInput(${jsonEncode(webAccountInputSelectors(provider))});
  if (!input) return 'no-input';
  var text = ${jsonEncode(text)};
  input.focus();
  var isField = input.tagName === 'TEXTAREA' || input.tagName === 'INPUT';
  // 先全选删除旧草稿，再优先用 execCommand insertText：
  // 它走浏览器原生编辑管线，会触发 beforeinput/input，React 受控框能感知。
  try { document.execCommand('selectAll', false, null); } catch (e) {}
  var inserted = false;
  try {
    inserted = document.execCommand('insertText', false, text);
  } catch (e) { inserted = false; }
  if (!inserted || __waInputText(input).indexOf(text.slice(0, 20)) < 0) {
    if (isField) {
      // React 兼容写法：绕过框架挂在节点上的 value 拦截器，
      // 用原型原生 setter 赋值，再派发带 data 的 InputEvent，
      // 框架的值追踪器才会看到变化并触发 onChange。
      var proto = input.tagName === 'TEXTAREA'
        ? window.HTMLTextAreaElement.prototype
        : window.HTMLInputElement.prototype;
      var descriptor = Object.getOwnPropertyDescriptor(proto, 'value');
      if (descriptor && descriptor.set) {
        descriptor.set.call(input, text);
      } else {
        input.value = text;
      }
      input.dispatchEvent(new InputEvent('input', {
        bubbles: true, cancelable: true,
        inputType: 'insertText', data: text
      }));
      input.dispatchEvent(new Event('change', {bubbles: true}));
    } else {
      input.textContent = text;
      input.dispatchEvent(new InputEvent('input', {
        bubbles: true, cancelable: true,
        inputType: 'insertText', data: text
      }));
    }
  }
  // 光标移到末尾，免得回车/发送处理读到选区异常。
  try {
    if (isField && input.setSelectionRange) {
      input.setSelectionRange(text.length, text.length);
    }
  } catch (e) {}
  return __waInputText(input).indexOf(text.slice(0, 20)) >= 0
    ? 'filled' : 'fill-failed';
})()
''';

/// 点发送按钮（多选择器兜底），找不到可用按钮再模拟回车。
/// 返回 'clicked' / 'enter' / 'no-input' / 'no-send'。
String webAccountSendScript(WebAccountProvider provider) =>
    '''
(function(){
$_findInputJs
  var input = __waFindInput(${jsonEncode(webAccountInputSelectors(provider))});
  if (!input) return 'no-input';
  function usable(el) {
    if (!el || el.disabled) return false;
    if (el.getAttribute('aria-disabled') === 'true') return false;
    var cls = (el.className && el.className.baseVal !== undefined)
      ? el.className.baseVal : (el.className || '');
    if (/disabled/i.test(cls)) return false;
    var rect = el.getBoundingClientRect();
    return rect.width > 0 && rect.height > 0;
  }
  function tryClick(el) {
    if (!usable(el)) return false;
    el.click();
    return true;
  }
  // 1) 各家专用选择器。
  var sendSelectors = ${jsonEncode(provider.sendButtonSelectors)};
  for (var b = 0; b < sendSelectors.length; b++) {
    var nodes = document.querySelectorAll(sendSelectors[b]);
    for (var n = 0; n < nodes.length; n++) {
      if (tryClick(nodes[n])) return 'clicked';
    }
  }
  // 2) 通用：aria-label/title/类名带 send/发送 的按钮类元素。
  var generic = document.querySelectorAll(
    'button, [role="button"], button[type="submit"]');
  for (var k = 0; k < generic.length; k++) {
    var label = (generic[k].getAttribute('aria-label') || '') + ' ' +
      (generic[k].title || '') + ' ' +
      (generic[k].getAttribute('data-testid') || '');
    var cls2 = (generic[k].className || '');
    if ((/send|发送/i.test(label) || /send/i.test(cls2)) &&
        tryClick(generic[k])) {
      return 'clicked';
    }
  }
  // 3) 输入框所在容器内带图标的最后一个可用按钮（DeepSeek/豆包的发送
  //    常是无文字的圆形图标 div，靠位置兜底）。
  var scope = input;
  for (var depth = 0; depth < 5 && scope; depth++) {
    scope = scope.parentElement;
    if (!scope) break;
    var inScope = scope.querySelectorAll('button, [role="button"]');
    for (var j = inScope.length - 1; j >= 0; j--) {
      if (inScope[j].querySelector('svg') && tryClick(inScope[j])) {
        return 'clicked';
      }
    }
    if (inScope.length > 0) break;
  }
  // 4) 回车兜底：keydown/keypress/keyup 全套，派发到输入框本身。
  input.focus();
  var types = ['keydown', 'keypress', 'keyup'];
  for (var t = 0; t < types.length; t++) {
    input.dispatchEvent(new KeyboardEvent(types[t], {
      key: 'Enter', code: 'Enter', keyCode: 13, which: 13,
      bubbles: true, cancelable: true
    }));
  }
  return 'enter';
})()
''';

/// 输入框当前状态：'gone'（找不到）/ 'empty'（已清空，多半已发送）/
/// 'has-text'（文字还在，没发出去）。
String webAccountInputStateScript(WebAccountProvider provider) =>
    '''
(function(){
$_findInputJs
  var input = __waFindInput(${jsonEncode(webAccountInputSelectors(provider))});
  if (!input) return 'gone';
  return __waInputText(input).trim().length === 0 ? 'empty' : 'has-text';
})()
''';

/// 最后一个助手回复节点的文本（没有返回空串）。
String webAccountLastReplyScript(WebAccountProvider provider) =>
    '''
(function(){
  var selectors = ${jsonEncode(webAccountReplySelectors(provider))};
  for (var s = 0; s < selectors.length; s++) {
    var nodes = document.querySelectorAll(selectors[s]);
    if (nodes.length > 0) {
      return (nodes[nodes.length - 1].innerText || '').trim();
    }
  }
  return '';
})()
''';

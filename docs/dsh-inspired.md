# 借鉴 deepseek-harness-android-app（MIT）

来源：woaiys3/deepseek-harness-android-app，MIT 许可证。以下为思路借鉴，未复制其代码。

1. 虚拟屏后台操作：Operit 原有 DisplayWindow/VirtualDisplay 实现仍在
   （tools/apps/builtin/android-ui-server），新增 launch_background_app
   工具一键虚拟屏打开+选窗+读屏，浮层看画面，主屏不受影响。
2. 工具结构化回报：tap/click_element 返回 report{hit,pageChanged,
   before,after,verification}，页面未变化明确提示不要假报成功。
3. AI 浏览器 DOM 快照差分：web_dom_snapshot 静态 HTML 结构化提取，
   同 URL 只回变化行。JS 渲染页不完整，如实标注。
4. 内核自检+修复账本：self_check 检查窗口/读屏/虚拟屏通道，
   账本保留最近 50 条随结果返回。诊断页 UI 未接，账本先在工具层。
5. 悬浮球动作可配置：operit_overlay 偏好 dot_single_action/
   dot_long_action/dot_double_action，值 mini|voice|chat|none，
   默认单击小窗、长按语音、双击回对话。设置 UI 入口未加。

# 早间播报插件方案（morning_brief）

基于 `docs/android-host-event-schedules.md` 与
`docs/proactive-message-diagnostics.md` 及现成插件
`plugins/packages/external/proactive_messages/` 的调研结论。

## 可行性

- 定时唤醒插件代码：`ToolPkg.registerHostEventHook` interval hook
  （Android AlarmManager 落地），每分钟 tick 检查本地时间。
- 主动消息：`Tools.Chat.scheduleMessage/deliverPrepared`，宿主持久化、
  重启恢复；但 `generation` 是提交时提前生成且不执行工具，
  拿不到到点实时天气/日程，所以播报内容必须在 tick 时现取。
- 朗读：`Tools.Tts.speak({text, waitForCompletion:true})` 用宿主已配语音。
- 天气：插件内 HTTP 取数（复用 daily_life 的 search_weather 思路，
  更稳是接天气 API）。
- 缺口：插件类型里无系统日历读取 API；读手机系统日历需本体加
  Calendar Provider 权限/API，或插件自存日程/提醒。先做自存提醒版。

## 可靠性边界（不承诺准点必播）

- 存储未就绪时触发被跳过（WaitingForStorage），连续失败指数退避；
  不保证 exactly-once。息屏/三星杀后台需真机实测，并配合电池白名单引导。
- `delivered` 仅表示消息入库，不等于用户看见；通知独立字段。

## 实现骨架

`plugins/packages/external/morning_brief/`：manifest.json +
src/main.ts（interval hook + 设置工具）+ src/service.ts
（判时/日期幂等键 → 取天气+自存提醒 → 组稿 → Tts.speak +
deliverPrepared 留痕）。dist/main.js 由
`plugins/tools/sync_plugin_packages.py` 编译，勿手写；
启用前先跑该脚本生成 dist 并在真机验收：设 1 分钟后时间 →
听到播报 → 对话里有留痕。

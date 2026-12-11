# Flutter 分层与架构优化路线

体检结论（2026-12-11）：`ui/` 约 21.5 万行、`core/` 约 2.2 万行、
`data/` 仅 875 行，业务逻辑住在界面里是最大长期风险；`setState`
约 1469 处。优化按收益排序，分批推进，每批只做可验证的搬迁，
不改行为。

## 分层约定

- `lib/core/`：领域逻辑与状态容器，不依赖 widget 树。
  例：`core/model_selection/`（选择规则、显示名、状态容器）。
- `lib/data/`：数据出口。仓库、缓存、ToolPkg 公共 API 客户端、
  偏好存储。UI 不直接抓数据、不自己缓存。
  例：`data/model_selection/AgentModelSelectorRepository.dart`、
  `data/toolpkg/ToolPkgPublicApiClient.dart`。
- `lib/ui/`：只渲染与转发用户意图；高刷新状态用统一容器
  （`ChangeNotifier` + `ListenableBuilder`），不散落 `setState`。
- 旧路径保留 re-export 垫片，避免一次性改几十处 import；
  新代码直接 import core/data 的规范路径。

## 第一批（v2.3.31+117）

以超重文件 `AgentModelSelectorPopup.dart`（2516 行、26 个类）开刀：

1. 选择规则/显示名下沉 `core/model_selection/`。
2. 数据/缓存/预热/思考设置更新下沉
   `data/model_selection/AgentModelSelectorRepository.dart`；
   ToolPkg 公共 API 的 owner 解析、调用与严格 JSON 校验抽到
   `data/toolpkg/ToolPkgPublicApiClient.dart`，UI 目录类只委托。
3. 弹窗与内嵌菜单两份重复状态合并为
   `core/model_selection/AgentModelSelectorController.dart`。
4. 新增 `test/model_selection_architecture_test.dart`
   （core 逻辑单测 + 状态容器 widget test）。

## 后续批次（按收益）

1. 继续拆超重 UI：`ModelSettingsPanel.dart`（9166 行）、
   `AppearanceSettingsPanel.dart`（5022 行）、`AIChatScreen.dart`
   （4686 行）、`WorkspacePanel.dart`（2521 行）——先抽数据获取与
   纯逻辑，再拆渲染组件。
2. 数据层补齐：聊天流、同步进度、设备面板的统一数据出口，
   替代 UI 直连 core proxy。
3. 高刷新状态容器：聊天流/同步进度/设备面板从 `setState`
   迁到统一容器（同第一批模式）。
4. UI widget test：聊天输入、工作区面板、设置页优先补。

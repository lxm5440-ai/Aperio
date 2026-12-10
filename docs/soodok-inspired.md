# 借鉴 Soodok/Deepseek-Harness-Local-Android（MIT）

来源：Soodok/Deepseek-Harness-Local-Android，MIT 许可证。以下为思路借鉴，未复制其代码。博采众长，好的吸收、风险高的跳过或降级为框架。

1. 能力细粒度开关默认关：新能力逐项授权，capability_switch 本会话开启，
   未开启调用返回 CAPABILITY_DISABLED 不绕过。
2. 自描述能力目录单源：CAPABILITY_CATALOG 一份数据生成工具清单与开关
   状态，提示词/工具表/代码不三处不一致。
3. 主动提醒闸门 proactive_gate：锁屏/静音/Doze/冷却判断，紧急可越
   静音冷却、不越锁屏隐私。
4. 通知摘要不读正文 notification_digest：只聚合数量与最近时间，
   传入的标题/正文字段一律丢弃。
5. 屏幕变化检测 screen_change：控件集合比对只回变化比例与区域，
   不保存截图。
6. AI 操作可视化 action_preview：点击前回报位置/动作/命中元素供
   浮层标记；原生浮层画标记待接，工具层先行。
7. 危险操作可撤销 safe_delete：删除先隔离登记可恢复，关键系统
   进程/包（systemui/settings/Shizuku/Aperio 自身）直接拒绝；
   不直接删文件，宿主执行前仍需用户确认。
8. 轻量按需下载 on_demand_runtime：插件/模型/工具链组件目录与
   状态框架，大组件不塞 APK；实际下载由宿主执行，未假装已下载。

跳过/降级：完整 Alpine/Ubuntu 容器与编译链（体积与保活代价高，
与随身语音助手定位不符）、无障碍为主的通道（与仅 Shizuku 单通道
冲突）。

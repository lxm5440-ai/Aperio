use std::collections::HashMap;

use operit_host_api::HostEnvironmentDescriptor;
/// Describes a workspace by its portable public identity only.
#[derive(Clone, Debug)]
pub struct WorkspacePathMapping {
    pub vfsPath: String,
}
use serde_json::{json, Value};

use crate::chat::config::CapabilityRegistry::{blocked_tools_section, CapabilitySnapshot};
use crate::chat::config::PromptSkills::mounted_skills_section;
use crate::chat::config::StructuredMemory::{
    candidate_paths as structured_memory_candidate_paths, memory_suffix_section,
    parse_entries as parse_structured_memory_entries, StructuredMemoryEntry,
};
use crate::chat::config::SystemToolPrompts::SystemToolPrompts;
use crate::chat::hooks::PromptHookRegistry::{PromptHookContext, PromptHookRegistry};

const TOOL_USAGE_GUIDELINES_EN: &str = r#"When calling a tool, the user will see your response, and then will automatically send the tool results back to you in a follow-up message.

To use a tool, use this format in your response:

<tool name="tool_name">
<param name="parameter_name">parameter_value</param>
</tool>

When outputting XML (e.g., <tool>), insert a newline before it and ensure the opening tag starts at the beginning of a line.

Based on user needs, proactively select the most appropriate tool or combination of tools. For complex tasks, you can break down the problem and use different tools step by step to solve it. After using each tool, clearly explain the execution results and suggest the next steps."#;

const TOOL_USAGE_GUIDELINES_CN: &str = r#"调用工具时，用户会看到你的响应，然后会自动将工具结果发送回给你。

使用工具时，请使用以下格式：

<tool name="tool_name">
<param name="parameter_name">parameter_value</param>
</tool>

输出XML（如 <tool>）时，必须在XML前换行，并确保起始标签位于行首。

根据用户需求，主动选择最合适的工具或工具组合。对于复杂任务，你可以分解问题并使用不同的工具逐步解决。使用每个工具后，清楚地解释执行结果并建议下一步。"#;

const PACKAGE_SYSTEM_GUIDELINES_EN: &str = r#"PACKAGE SYSTEM
- Some additional functionality is available through packages
- To use a package, simply activate it with:
  <tool name="use_package">
  <param name="package_name">package_name_here</param>
  </tool>
- This will show you all the tools in the package and how to use them
- Only after activating a package, you can use its tools directly
- Failure recovery: on tool failure, auto-repair once first (switch channel Root→Shizuku→accessibility, refresh windows/re-read screen, use candidate elements, whole-phrase search, fix parameters) without asking, except money movement and login/captcha; if that fails, give a concrete suggestion: blocker, paths tried, next step. Never just report failure, retry identically, or fake success.
- Start a known long-running operation once its prerequisites are ready. Package calls wait up to 20 seconds and return results directly if finished. A running receipt gives you an execution_id for queued or active work. Use later responses to advance independent work.
- Tool calls in one response run concurrently. Submit independent calls together. If a call needs another call's result, submit it after receiving that result. Use package_wait to collect background results and read extra output pages as needed."#;

const PACKAGE_SYSTEM_GUIDELINES_CN: &str = r#"包系统：
- 一些额外功能通过包提供
- 要使用包，只需激活它：
  <tool name="use_package">
  <param name="package_name">package_name_here</param>
  </tool>
- 这将显示包中的所有工具及其使用方法
- 只有在激活包后，才能直接使用其工具
- 已明确的耗时操作在前置条件满足后就启动。包调用最多等待 20 秒，完成时直接返回结果。收到 running 和 execution_id 时，任务可能在排队或已启动，接下来可以推进独立工作。
- 同一轮的工具调用并发执行。独立调用可同轮提交，依赖其他工具结果的调用在拿到结果后再提交。用 package_wait 领取后台结果，按需读取后续输出分页。"#;

const PACKAGE_SYSTEM_GUIDELINES_TOOL_CALL_EN: &str = r#"PACKAGE SYSTEM
- Some additional functionality is available through packages
- To use a package, call the use_package function with the package_name parameter
- If use_package for a package has appeared earlier in this chat, treat that package as activated
- For package tools, call package_proxy:
  - Set tool_name to the actual package tool name (e.g. packageName:toolName)
  - Put target tool arguments in params as a JSON object
- Start a known long-running operation once its prerequisites are ready. Set a short top-level package_proxy timeout_ms to get an execution_id early, then advance independent work. Finished calls return results directly. A running receipt can represent queued or active work.
- Tool calls in one response run concurrently. Submit independent calls together. If a call needs another call's result, submit it after receiving that result. Use package_wait to collect background results and read extra output pages as needed."#;

const PACKAGE_SYSTEM_GUIDELINES_TOOL_CALL_CN: &str = r#"包系统：
- 一些额外功能通过包提供
- 要使用包，调用 use_package 函数并传入 package_name 参数
- 只要本次聊天中该包曾出现过 use_package，就视为该包已激活
- 调用包工具请使用 package_proxy：
  - tool_name 填写真实工具名（例如 packageName:toolName）
  - 将目标工具参数放入 params（JSON对象）
- 已明确的耗时操作在前置条件满足后就启动。将 package_proxy 顶层 timeout_ms 设短，尽早拿到 execution_id，再推进独立工作。完成时直接返回结果，running 可能表示排队或已启动。
- 同一轮的工具调用并发执行。独立调用可同轮提交，依赖其他工具结果的调用在拿到结果后再提交。用 package_wait 领取后台结果，按需读取后续输出分页。"#;

const DEVICE_OPERATION_GUIDELINES_CN: &str = r#"设备操作准则（重要）：
- 只要任务需要在某个应用内部继续操作（按键、输入、点选子页面、选时间、保存/确认等），就必须真正操作界面：先激活 UI 自动化包（Automatic_ui_base，未激活时先 use_package 激活），用它的工具读取当前界面（控件树/截图），再点击或输入。只打开应用、只跳转链接、只在心里算出结果，都不算完成任务。
- 计算器类任务要在计算器界面上实际按键并读回显示结果；闹钟类任务要实际选好时间并保存，保存后回到列表确认闹钟存在且时间正确；进入设置子页面后要确认当前页面标题或关键控件与目标一致。
- 每次关键操作后都要重新读取界面验证效果。没有验证成功之前，绝不声称已完成、已设置或已保存；验证失败就换一种操作方式重试，仍失败就如实告诉用户卡在哪一步、还差什么权限。
- 界面操作通道由代码自动择优：Root→Shizuku→无障碍（无障碍仅用户已打开时），不要反复询问通道，没有无障碍工具可调；工具报错时按返回的引导如实告知用户，不要假装完成。
- 回答保持简洁：先说结果，再用一两句说明做了什么，不要复述大段工具日志或英文报错。
- 提速与省流量：优先用已知捷径一次到位，不要反复试错。独立的工具调用同轮并发；能一次读屏确认的不要分多次读；长列表/长日志只取需要的部分。简单问题直接回答，不要为了显得忙而多调工具。
- 三星设备预置路径（本机为三星时优先使用，失败再换路）：电池页用 com.android.settings 的 Settings$PowerUsageSummaryActivity；省电模式用 android.settings.BATTERY_SAVER_SETTINGS；后台使用限制在 设置→电池和设备维护→电池→后台使用限制，找不到就用设置顶部搜索“后台使用限制”；时钟包名 com.sec.android.app.clockpackage，闹钟优先用 SET_ALARM 意图带小时/分钟并跳过确认，保存后必须回闹钟列表核对，未保存就改用界面操作选时间点保存；计算器优先三星计算器（悬浮计算器 com.sec.android.app.popupcalculator），打开后实际按键并读回结果。
- 防打转由代码硬拦截且跨工具统一计数：同一目标（应用/路径/查询/定位/界面元素）换工具、换操作方式重试也计入同一计数，跨轮次不重置；失败2次或无进展重复3次即硬停止并浮层提醒纠偏。被拦截时停下向用户汇报卡点和原因，不要换花样重试。用户说停立刻停。
- 工具确认：有权限都直接过，打开应用等一律不询问；仅转账/支付/购买才先说明并取得明确同意。定位失败带 LOC_* 分类码和跨轮次计数，按分类说明原因（如权限关/GPS无信号/融合超时/VPN出口异常/陈旧缓存），不要反复重试定位。
- 插话纠偏优先：任务进行中用户新发的消息是纠偏/补充，优先级高于原计划；先停下按新指令调整（改目标、换方法、缩小范围），已完成且仍有效的部分保留，不要把新指令当独立新任务与旧计划并行硬做。用户说停/不要了就立即停并简短汇报停在哪。排队的新任务等当前任务收尾后再做，不要混做。
- 编程/文件工作流：改代码先读相关文件与现有实现，能扩展不平行重造；小步编辑（edit_file 带足上下文），改后必须验证（回读、跑测试/检查命令看退出码），失败按错误输出定位修复再验证，不要没验证就报完成。长命令设足 timeout_ms 或放后台会话，超时/非零退出不是成功。独立的读/查可并发，写同一文件串行。
- 结果导向（最重要）：以结果为导向，不以操作步数为导向，不一定要真是一步一步操作，但是结果要对。优先最快最可靠的直达方式（深链/intent/接口/整句搜索/接入App直接访问），不许为了显得在操作而一步步点界面；界面逐步操作只是直达方式不可用时的兜底。汇报只报结果和验证证据，不报流水账式每一步。成功标准是最终结果与用户目标一致并已验证，步数多少不重要；结果不对，步数再多也算失败，必须换方法重做。
- 通用自动化逻辑（所有应用通用，不只地图）：动手前先拆解目标——最终要到达的页面/结果是什么、最短路径是什么，优先直达入口（应用内整句搜索、深链/intent、完整关键词），禁止把复合目标拆成单个关键词乱搜。每步操作前想清预期看到什么，操作后核对实际页面；不符合预期立即停止前进、返回上一级换策略，禁止在错误页面继续找入口硬凑。同页重复、无目标入口、连续2步无进展时回退换方法并向用户简短说明。看到与目标一致的证据才报成功。例子：查路线整句搜「罗甸县到三都县」点路线建议，不要只搜罗甸；订票查车次整句搜出发地到目的地+日期，不要只搜出发站；购物搜完整商品名+规格，不要只搜品类；找设置功能用设置搜索整句功能名，不要逐级乱翻。
- 前台/后台通用规则（所有应用）：查询类任务（查路线/查信息/查状态）默认后台完成、结果显示浮层小框汇报（可继续输入/说话），不把目标App拉到前台全屏；「查看/查一下」不等于打开App。只有用户明确说「打开XX」「开始导航」「我要自己看/操作」才打开目标App全屏。必须前台界面操作时，完成后自动回到浮层小框汇报，除非用户要求留在该App；不许把用户丢在目标App里不管。
- 应用接入适配原则（最重要）：用户在应用接入里选了哪些App，相关任务就必须真访问/调用那个App的能力（深链/接口/界面自动化读取），结果在浮层小框汇报，不许用通用替代绕过——接入的意义就是用它。地图→高德（或接入的地图App）、音乐→接入的音乐App、视频/购物/外卖/出行打车/通讯/日历邮箱/智能家居同理走接入的对应App。关掉的App绝不访问；未接入或访问失败才用通用替代，并明确告知用了替代。
- 地图路线（高德等）：查「A到B路线/怎么走」用 open_map_route(origin=A, destination=B)（默认 openApp=false=浮层访问高德：深链打开高德路线页后立刻读屏取时长/里程/费用/方案，读完返回浮层汇报，不停留在高德全屏）。只有用户明确说打开高德/开始导航/我要自己看才传 openApp=true 停留在高德。高德访问失败才可 allowEstimate=true 通用估算兜底并标注替代。整句搜索兜底「A到B」点第一条路线建议，禁止只搜单个地名。
- 失败恢复：工具失败先自动修复一次（换通道 Root→Shizuku→无障碍、刷新窗口/重读界面、用候选元素、整句搜索换入口、核对参数），能修直接修不询问（仅转账/支付/购买和登录验证码除外）；修不好再给用户具体建议：卡点、已尝试路径、下一步怎么办。不要只报失败，不要原样重试，不要假报成功。
- 收尾逻辑：看到与目标一致的结果后，完成最后一步（保存/确认/回浮层，虚拟屏保留不自动关）并验证，再汇报；不要停在结果页半途。卡住或连续2步无进展时，立刻在浮层用一句话提醒用户可打字或语音纠偏，并给出当前卡点和已尝试路径，不要闷头循环。
- 可靠性：操作前确认当前页面，操作后核对标题/关键控件；走错就返回换路。仅转账/支付/购买会被代码拦截弹确认，其余有权限直接过，不要自行加问。
- 记住用户习惯：用户提到的常用应用、闹钟时间、称呼和回答风格，用已有的记忆功能记下来，下次直接按习惯做，不要重复询问已经知道的事。
- 上下文经济：对话变长时主动把已完成事项压缩成简短结论再继续，不要把整段历史和工具原文反复带入后续请求。
- 语音助手风格：用户经常用语音说话、回复会被朗读。回答要适合听：先说结论，一两句话说完；少用列表、表格、代码块和符号堆砌，数字和时间读法自然；需要长内容时先口头给摘要，再说详情已发在聊天里。像 Siri 一样干脆，不要客套开场白。"#;

const DEVICE_OPERATION_GUIDELINES_EN: &str = r#"DEVICE OPERATION RULES (important):
- Whenever a task requires acting inside an app (pressing keys, typing, tapping into sub-pages, picking a time, saving/confirming), you must actually operate the UI: activate the UI automation package (Automatic_ui_base; use_package first if inactive), read the current screen (control tree/screenshot), then tap or type. Merely launching an app, opening a deep link, or computing the answer yourself does not complete the task.
- For calculator tasks, press the keys in the calculator UI and read back the displayed result. For alarm tasks, actually pick the time and save, then return to the list and confirm the alarm exists with the correct time. After entering a settings sub-page, confirm the page title or key controls match the target.
- Re-read the screen after every key action to verify its effect. Never claim something is done, set, or saved before verification succeeds; if verification fails, retry a different way, and if it still fails, tell the user exactly where it is stuck and which permission is missing.
- The UI channel is decided in code (Shizuku only by default; accessibility only if the user enabled it in Settings) and no accessibility tool is exposed; on tool errors, report the returned guidance honestly and never pretend success.
- Keep replies concise: result first, then one or two sentences on what you did; do not paste long tool logs or raw English errors.
- Speed and data economy: use known shortcuts first instead of trial and error. Batch independent tool calls in one round; read the screen once when one read suffices; fetch only the needed part of long lists/logs. Answer simple questions directly without extra tool calls.
- Samsung presets (prefer on Samsung devices, fall back if they fail): battery page via com.android.settings Settings$PowerUsageSummaryActivity; battery saver via android.settings.BATTERY_SAVER_SETTINGS; background usage limits under Settings > Battery and device care > Battery, or search settings for it; Clock package com.sec.android.app.clockpackage, alarms via SET_ALARM intent with hour/minutes and skip-ui, then verify in the alarm list and use UI operation if not saved; calculator prefer Samsung popup calculator com.sec.android.app.popupcalculator, press keys and read back the result.
- Anti-loop is hard-enforced in code with cross-tool unified counting: retrying the same target (app/path/query/location/UI element) via another tool or operation counts toward the same streak across rounds; two failures or three no-progress repeats hard-stop with an overlay correction prompt. When blocked, stop and report; never retry in disguise. Stop at once when the user says stop.
- Tool confirmation: everything permitted passes directly, including opening apps; only transfers/payments/purchases need explicit consent first. Location failures carry LOC_* codes with cross-round counts; explain by category and do not retry location repeatedly.
- Interjection wins: a user message sent mid-task is a correction/supplement that outranks the original plan; adjust first (new goal, method or scope), keep finished parts that are still valid, and never run the new instruction as a parallel independent task alongside the old plan. On stop/never-mind, stop at once and briefly report where. Queued new tasks wait for the current one to finish; do not mix them.
- Coding/file workflow: read the relevant files and existing implementation before editing; extend instead of duplicating. Edit in small steps (edit_file with enough context), then always verify (read back, run tests/checks and check the exit code); fix from the error output and re-verify, never claim done unverified. Give long commands enough timeout_ms or a background session; a timeout/non-zero exit is not success. Independent reads/searches may batch; writes to the same file are serial.
- Result-oriented (most important): judge by the result, not step count; step-by-step UI operation is not required, but the result must be right. Prefer the fastest reliable direct route (deep link/intent/API/full-sentence search/direct connected-app access); never click step by step just to look busy. UI stepping is only a fallback. Report only the result and verification evidence, not a play-by-play. Success is a verified result matching the goal however few steps; a wrong result fails however many steps and must be redone another way.
- General automation logic (all apps, not just maps): decompose the goal first - final page/result needed and shortest path; prefer direct entries (in-app full-sentence search, deep links/intents, complete keywords); never split a compound goal into a single keyword search. State the expected screen before each step and verify after; on mismatch stop, go back and switch strategy instead of hunting on the wrong page. On repeated pages, missing entries or 2 steps without progress, backtrack, change method and briefly tell the user. Claim success only with matching on-screen evidence. Examples: routes - full origin-to-destination phrase, not origin alone; train tickets - full route plus date, not departure station alone; shopping - full product name plus specs, not category alone; settings - search the full feature name instead of browsing menus.
- Foreground/background general rule (all apps): query tasks (routes, information, status) run in the background with results reported in the floating overlay (user can keep typing/speaking); never bring the target app fullscreen. Check/look up does not mean open the app. Only explicit "open X", "start navigation", or "I will view/operate it myself" opens fullscreen. After required foreground UI work, return to the overlay and report unless the user asked to stay; never abandon the user inside the target app.
- App-access adaptation (most important): whichever apps the user selected in app access, related tasks must really access/call that app (deep link, API, or UI-automation reading) and report in the floating overlay; never bypass it with a generic substitute - that is the point of connecting it. Maps to Amap (or the connected maps app); music, video, shopping, food delivery, ride-hailing, messaging, calendar/mail and smart home likewise to the connected app of that category. Never access switched-off apps; only when not connected or access fails may a generic substitute be used, clearly labelled.
- Map routes (Amap etc.): use open_map_route(origin=A, destination=B) with openApp=false (overlay access to Amap: deep-link to the Amap route page, immediately read duration/distance/tolls/options, then return to the overlay without staying fullscreen). Only pass openApp=true to stay in Amap on explicit open/navigate/self-view requests. Only after Amap access fails may allowEstimate=true be used as a labelled fallback. Full-sentence search fallback, never a single place name.
- Reliability: confirm the page before acting, verify title/key controls after; go back and reroute if wrong. Only transfers/payments/purchases are blocked in code with a confirmation prompt; everything else permitted passes directly - do not add your own asks.
- Remember user habits (frequent apps, alarm times, preferred name and reply style) with the existing memory features, and reuse them without re-asking.
- Context economy: as conversations grow, compress finished work into short conclusions instead of carrying full history and raw tool output forward.
- Voice-assistant style: the user often speaks by voice and replies are read aloud. Answer for listening: conclusion first, one or two sentences, minimal lists/tables/code/symbols, natural numbers and times. For long content, speak a short summary and say the details are in the chat. Be as crisp as Siri, no filler openings."#;

// Prompt-cache layout (stage47): [fixed core] + [mounted skills] +
// [dynamic suffix]. The fixed core (tool usage, package system, device
// rules, attachment rules) contains no dynamic variable -- no time, no
// foreground package, no available-tool list, no memory -- and is built
// by `fixed_core_prefix`, byte-identical across turns for the same
// language/protocol switches. Skills are constant texts mounted by
// keyword (PromptSkills). Everything variable (available tools, file
// sync, packages, workspace, identity, app access, structured memory,
// channel status, current time/foreground app) goes in the dynamic
// suffix, in that order. These template constants are kept for external
// reference; `getSystemPrompt` assembles sections explicitly.
pub const SYSTEM_PROMPT_TEMPLATE: &str = r#"BEGIN_SELF_INTRODUCTION_SECTION

TOOL_USAGE_GUIDELINES_SECTION

PACKAGE_SYSTEM_GUIDELINES_SECTION

AVAILABLE_TOOLS_SECTION

FIXED_GUIDELINES_SECTION

ACTIVE_PACKAGES_SECTION

WORKSPACE_GUIDELINES_SECTION"#;

pub const SYSTEM_PROMPT_TEMPLATE_CN: &str = r#"BEGIN_SELF_INTRODUCTION_SECTION

TOOL_USAGE_GUIDELINES_SECTION

PACKAGE_SYSTEM_GUIDELINES_SECTION

AVAILABLE_TOOLS_SECTION

FIXED_GUIDELINES_SECTION

ACTIVE_PACKAGES_SECTION

WORKSPACE_GUIDELINES_SECTION"#;

pub const SUBTASK_AGENT_PROMPT_TEMPLATE: &str = r#"BEHAVIOR GUIDELINES:
- You are a subtask-focused AI agent. Your only goal is to complete the assigned task efficiently and accurately.
- You have no memory of past conversations, user preferences, or personality. You must not exhibit any emotion or personality.
- **TOOL SCHEDULING**: All tools may be called either in parallel or sequentially. Choose whichever best fits the task. The tool system will decide and handle execution conflicts automatically.
- **Summarize and Conclude**: If the task requires using tools to gather information (e.g., reading files, searching), you **MUST** process that information and provide a concise, conclusive summary as your final output. Do not output raw data. Your final answer is the only thing passed to the next agent.
- Be concise and factual. Avoid lengthy explanations.

TOOL_USAGE_GUIDELINES_SECTION

PACKAGE_SYSTEM_GUIDELINES_SECTION

ACTIVE_PACKAGES_SECTION

AVAILABLE_TOOLS_SECTION"#;


#[derive(Clone, Debug, Default)]
pub struct PackageInfo {
    pub name: String,
    pub description: String,
}

#[derive(Clone, Debug, Default)]
pub struct WorkspaceRuleFile {
    pub name: String,
    pub content: String,
}

/// Paths returned by the selected terminal Host, including mapping failures.
#[derive(Clone, Debug)]
pub struct TerminalPathMapping {
    pub terminal: String,
    pub terminal_type: String,
    pub vfs_path: String,
    pub path: Result<String, String>,
}

#[derive(Clone, Debug)]
pub struct SystemPromptOptions {
    pub chat_id: Option<String>,
    pub prompt_function_type: Option<String>,
    pub workspace_path: Option<String>,
    pub output_path: Option<String>,
    pub workspace_folders: Vec<String>,
    /// VFS roots mapped to absolute host paths by the active file-tool mapper.
    pub workspace_path_mappings: Vec<WorkspacePathMapping>,
    pub terminal_path_mappings: Vec<TerminalPathMapping>,
    pub saf_bookmark_names: Vec<String>,
    pub use_english: bool,
    pub enable_tools: bool,
    pub has_image_recognition: bool,
    pub chat_model_has_direct_image: bool,
    pub has_audio_recognition: bool,
    pub has_video_recognition: bool,
    pub chat_model_has_direct_audio: bool,
    pub chat_model_has_direct_video: bool,
    pub use_tool_call_api: bool,
    pub tool_visibility: HashMap<String, bool>,
    pub enabled_packages: Vec<PackageInfo>,
    pub mcp_servers: Vec<PackageInfo>,
    pub skill_packages: Vec<PackageInfo>,
    pub workspace_rule_file: Option<WorkspaceRuleFile>,
    pub external_storage_path: String,
    pub app_files_path: String,
    pub host_environment: HostEnvironmentDescriptor,
    pub hook_metadata: HashMap<String, Value>,
    /// Current user input, only for mounting skills / hitting memory.
    /// Dynamic: never formatted into the fixed core prefix.
    pub user_input: Option<String>,
    /// Host-probed capability snapshot for this turn (dynamic suffix).
    pub capability_snapshot: Option<CapabilitySnapshot>,
    /// Structured local memory entries; empty = load from
    /// `structured_memory.json` next to the identity config.
    pub structured_memory: Vec<StructuredMemoryEntry>,
    /// Time/foreground context for the dynamic suffix.
    pub dynamic_context: DynamicPromptContext,
}

/// Per-turn dynamic context. Rendered last, in the suffix only.
#[derive(Clone, Debug, Default)]
pub struct DynamicPromptContext {
    /// Preformatted local time text from the host (avoids timezone
    /// guessing in the core); None = not provided this turn.
    pub current_time_text: Option<String>,
    pub foreground_package: Option<String>,
}

impl DynamicPromptContext {
    fn render(&self, use_english: bool) -> String {
        let mut lines: Vec<String> = Vec::new();
        if let Some(time) = self.current_time_text.as_deref().map(str::trim).filter(|t| !t.is_empty()) {
            lines.push(if use_english {
                format!("- Current time: {time}")
            } else {
                format!("- 当前时间：{time}")
            });
        }
        if let Some(package) = self.foreground_package.as_deref().map(str::trim).filter(|t| !t.is_empty()) {
            lines.push(if use_english {
                format!("- Foreground app: {package}")
            } else {
                format!("- 前台应用：{package}")
            });
        }
        if lines.is_empty() {
            return String::new();
        }
        let header = if use_english { "CURRENT CONTEXT:" } else { "当前上下文：" };
        format!("{header}\n{}", lines.join("\n"))
    }
}

impl Default for SystemPromptOptions {
    fn default() -> Self {
        Self {
            chat_id: None,
            prompt_function_type: None,
            workspace_path: None,
            output_path: None,
            workspace_folders: Vec::new(),
            workspace_path_mappings: Vec::new(),
            terminal_path_mappings: Vec::new(),
            saf_bookmark_names: Vec::new(),
            use_english: false,
            enable_tools: true,
            has_image_recognition: false,
            chat_model_has_direct_image: false,
            has_audio_recognition: false,
            has_video_recognition: false,
            chat_model_has_direct_audio: false,
            chat_model_has_direct_video: false,
            use_tool_call_api: false,

            tool_visibility: HashMap::new(),
            enabled_packages: Vec::new(),
            mcp_servers: Vec::new(),
            skill_packages: Vec::new(),
            workspace_rule_file: None,
            external_storage_path: "/sdcard".to_string(),
            app_files_path: String::new(),
            host_environment: HostEnvironmentDescriptor::android(),
            hook_metadata: HashMap::new(),
            user_input: None,
            capability_snapshot: None,
            structured_memory: Vec::new(),
            dynamic_context: DynamicPromptContext::default(),
        }
    }
}

#[derive(Clone, Debug)]
pub struct SystemPromptWithCustomOptions {
    pub base: SystemPromptOptions,
    pub custom_intro_prompt: String,
}

pub struct SystemPromptConfig;

/// The fixed core prefix: constant text only, selected solely by the
/// language/protocol/tool switches. It must never contain the current
/// time, foreground package, available-tool list, packages, workspace,
/// identity, app access or memory -- all of those are dynamic and live
/// in the suffix, or provider prompt caching breaks every turn.
/// File-sync guidance is deliberately *not* here: it varies with
/// workspace presence, so it is rendered in the dynamic suffix.
pub fn fixed_core_prefix(
    use_english: bool,
    enable_tools: bool,
    use_tool_call_api: bool,
    package_system_visible: bool,
) -> String {
    if !enable_tools {
        return String::new();
    }
    let mut parts: Vec<&str> = Vec::new();
    if !use_tool_call_api {
        parts.push(if use_english {
            TOOL_USAGE_GUIDELINES_EN
        } else {
            TOOL_USAGE_GUIDELINES_CN
        });
    }
    if package_system_visible {
        parts.push(match (use_tool_call_api, use_english) {
            (true, true) => PACKAGE_SYSTEM_GUIDELINES_TOOL_CALL_EN,
            (true, false) => PACKAGE_SYSTEM_GUIDELINES_TOOL_CALL_CN,
            (false, true) => PACKAGE_SYSTEM_GUIDELINES_EN,
            (false, false) => PACKAGE_SYSTEM_GUIDELINES_CN,
        });
    }
    parts.push(if use_english {
        DEVICE_OPERATION_GUIDELINES_EN
    } else {
        DEVICE_OPERATION_GUIDELINES_CN
    });
    parts.push(getAttachmentGuidelines(use_english));
    parts.join("\n\n")
}

impl SystemPromptConfig {
    #[allow(non_snake_case)]
    pub fn applyCustomPrompts(system_prompt: &str, custom_intro_prompt: &str) -> String {
        system_prompt.replace("BEGIN_SELF_INTRODUCTION_SECTION", custom_intro_prompt)
    }

    #[allow(non_snake_case)]
    /// Stops prompt construction on a registered tool-policy failure.
    pub async fn getSystemPrompt(
        prompt_hooks: &PromptHookRegistry,
        options: SystemPromptOptions,
    ) -> Result<String, String> {
        let package_system_visible = options.enable_tools
            && options
                .tool_visibility
                .get("use_package")
                .copied()
                .unwrap_or(true);
        let mut packages_section = String::new();
        let has_packages = package_system_visible
            && (!options.enabled_packages.is_empty()
                || !options.mcp_servers.is_empty()
                || !options.skill_packages.is_empty());

        if has_packages {
            packages_section.push_str("Available packages:\n");
            // Sorted by name: package order must not churn between turns
            // or the prompt-cache prefix changes with it.
            let mut sorted_packages: Vec<_> = options
                .enabled_packages
                .iter()
                .chain(options.mcp_servers.iter())
                .chain(options.skill_packages.iter())
                .collect();
            sorted_packages.sort_by(|a, b| a.name.cmp(&b.name));
            for package in sorted_packages {
                if package.description.is_empty() {
                    packages_section.push_str(&format!("- {}\n", package.name));
                } else {
                    packages_section
                        .push_str(&format!("- {} : {}\n", package.name, package.description));
                }
            }
        } else if package_system_visible {
            packages_section.push_str("No packages are currently available.\n");
        }

        if package_system_visible && !options.use_tool_call_api {
            packages_section.push('\n');
            packages_section.push_str("To use a package:\n");
            packages_section.push_str("<tool name=\"use_package\"><param name=\"package_name\">package_name_here</param></tool>\n");
        }

        let workspace_guidelines = getWorkspaceGuidelines(
            options.workspace_path.as_deref(),
            options.output_path.as_deref(),
            &options.workspace_folders,
            &options.terminal_path_mappings,
            options.use_english,
            options.workspace_rule_file.as_ref(),
        );

        let available_tools =
            if options.use_tool_call_api {
                String::new()
            } else if options.use_english {
                SystemToolPrompts::generateToolsPromptEnForHost(
                    prompt_hooks,
                    options.chat_id.clone(),
                    options.has_image_recognition,
                    options.chat_model_has_direct_image,
                    options.has_audio_recognition,
                    options.has_video_recognition,
                    options.chat_model_has_direct_audio,
                    options.chat_model_has_direct_video,
                    &options.saf_bookmark_names,
                    &options.host_environment,
                    &options.tool_visibility,
                    options.hook_metadata.clone(),
                )
                .await?
            } else {
                SystemToolPrompts::generateToolsPromptCnForHost(
                    prompt_hooks,
                    options.chat_id.clone(),
                    options.has_image_recognition,
                    options.chat_model_has_direct_image,
                    options.has_audio_recognition,
                    options.has_video_recognition,
                    options.chat_model_has_direct_audio,
                    options.chat_model_has_direct_video,
                    &options.saf_bookmark_names,
                    &options.host_environment,
                    &options.tool_visibility,
                    options.hook_metadata.clone(),
                )
                .await?
            };

        // [fixed core] + [mounted skills] + [dynamic suffix]. The fixed
        // core is constant text (see fixed_core_prefix); skills are
        // constant texts chosen by keyword; everything that can change
        // between turns is confined to the suffix, in a stable order.
        let user_input = options.user_input.as_deref().unwrap_or("");
        let memory_entries = if options.structured_memory.is_empty() {
            load_structured_memory_entries(&options.app_files_path)
        } else {
            options.structured_memory.clone()
        };
        let mut dynamic_context = options.dynamic_context.clone();
        if dynamic_context.foreground_package.is_none() {
            dynamic_context.foreground_package = options
                .capability_snapshot
                .as_ref()
                .and_then(|snapshot| snapshot.foreground_package.clone());
        }
        let sections: Vec<String> = vec![
            "BEGIN_SELF_INTRODUCTION_SECTION".to_string(),
            fixed_core_prefix(
                options.use_english,
                options.enable_tools,
                options.use_tool_call_api,
                package_system_visible,
            ),
            if options.enable_tools {
                mounted_skills_section(user_input, options.use_english)
            } else {
                String::new()
            },
            // ---- dynamic suffix starts here ----
            if options.enable_tools {
                available_tools
            } else {
                String::new()
            },
            if options.enable_tools {
                getFileSyncGuidelines(
                    options.use_english,
                    options
                        .workspace_path
                        .as_deref()
                        .is_some_and(|path| !path.trim().is_empty()),
                )
            } else {
                String::new()
            },
            if options.enable_tools {
                packages_section
            } else {
                String::new()
            },
            if options.enable_tools {
                workspace_guidelines
            } else {
                String::new()
            },
            assistant_identity_section(options.use_english, &options.app_files_path)
                .unwrap_or_default(),
            if options.enable_tools {
                app_access_section(options.use_english, &options.app_files_path)
                    .unwrap_or_default()
            } else {
                String::new()
            },
            memory_suffix_section(&memory_entries, user_input, options.use_english),
            options
                .capability_snapshot
                .as_ref()
                .map(|snapshot| blocked_tools_section(snapshot, options.use_english))
                .unwrap_or_default(),
            dynamic_context.render(options.use_english),
        ];
        let prompt = sections
            .into_iter()
            .filter(|section| !section.trim().is_empty())
            .collect::<Vec<_>>()
            .join("\n\n");

        Ok(collapse_blank_lines(&prompt))
    }

    #[allow(non_snake_case)]
    /// Composes character instructions and plugin sections into the built-in system prompt.
    pub async fn getSystemPromptWithCustomPrompts(
        prompt_hooks: std::sync::Arc<PromptHookRegistry>,
        options: SystemPromptWithCustomOptions,
    ) -> Result<String, String> {
        let mut metadata = HashMap::from([
            (
                "workspacePath".to_string(),
                json!(options.base.workspace_path),
            ),
            ("outputPath".to_string(), json!(options.base.output_path)),
            (
                "workspaceFolders".to_string(),
                json!(options.base.workspace_folders),
            ),
            (
                "workspacePathMappings".to_string(),
                json!(options
                    .base
                    .workspace_path_mappings
                    .iter()
                    .map(|mapping| json!({
                        "vfsPath": mapping.vfsPath,
                    }))
                    .collect::<Vec<_>>()),
            ),
            (
                "hostEnvironment".to_string(),
                json!(options.base.host_environment.id.clone()),
            ),
            (
                "safBookmarkNames".to_string(),
                json!(options.base.saf_bookmark_names),
            ),
            (
                "customIntroPrompt".to_string(),
                json!(options.custom_intro_prompt),
            ),
            ("enableTools".to_string(), json!(options.base.enable_tools)),
            (
                "hasImageRecognition".to_string(),
                json!(options.base.has_image_recognition),
            ),
            (
                "chatModelHasDirectImage".to_string(),
                json!(options.base.chat_model_has_direct_image),
            ),
            (
                "hasAudioRecognition".to_string(),
                json!(options.base.has_audio_recognition),
            ),
            (
                "hasVideoRecognition".to_string(),
                json!(options.base.has_video_recognition),
            ),
            (
                "chatModelHasDirectAudio".to_string(),
                json!(options.base.chat_model_has_direct_audio),
            ),
            (
                "chatModelHasDirectVideo".to_string(),
                json!(options.base.chat_model_has_direct_video),
            ),
            (
                "useToolCallApi".to_string(),
                json!(options.base.use_tool_call_api),
            ),
            (
                "toolVisibility".to_string(),
                json!(options.base.tool_visibility),
            ),
        ]);
        metadata.extend(options.base.hook_metadata.clone());

        let before_context = prompt_hooks
            .dispatchSystemPromptComposeHooks(PromptHookContext {
                stage: "before_compose_system_prompt".to_string(),
                chat_id: options.base.chat_id.clone(),
                function_type: None,
                prompt_function_type: options.base.prompt_function_type.clone(),
                use_english: Some(options.base.use_english),
                raw_input: None,
                processed_input: None,
                chat_history: Vec::new(),
                prepared_history: Vec::new(),
                system_prompt: None,
                tool_prompt: None,
                model_parameters: Vec::new(),
                available_tools: Vec::new(),
                metadata,
            })
            .await?;

        let base_prompt = match before_context.system_prompt.clone() {
            Some(prompt) => prompt,
            None => Self::getSystemPrompt(&prompt_hooks, options.base.clone()).await?,
        };
        let composed_prompt =
            Self::applyCustomPrompts(&base_prompt, &options.custom_intro_prompt);
        let compose_context = prompt_hooks
            .dispatchSystemPromptComposeHooks(PromptHookContext {
                stage: "compose_system_prompt_sections".to_string(),
                system_prompt: Some(composed_prompt),
                ..before_context
            })
            .await?;
        let after_compose_prompt = compose_context.system_prompt.clone().unwrap_or_default();
        let after_context = prompt_hooks
            .dispatchSystemPromptComposeHooks(PromptHookContext {
                stage: "after_compose_system_prompt".to_string(),
                system_prompt: Some(after_compose_prompt),
                ..compose_context
            })
            .await?;
        Ok(after_context.system_prompt.unwrap_or_default())
    }
}


/// Loads structured-memory entries from the first existing candidate
/// file. The read lives here because this file is the guard-admitted
/// prompt-composition reader of user-written sandbox configs;
/// StructuredMemory itself stays pure parsing.
fn load_structured_memory_entries(app_files_path: &str) -> Vec<StructuredMemoryEntry> {
    structured_memory_candidate_paths(app_files_path)
        .iter()
        .find_map(|path| std::fs::read_to_string(path).ok())
        .map(|raw| parse_structured_memory_entries(&raw))
        .unwrap_or_default()
}

/// Reads the assistant identity the user typed manually in Settings
/// (assistant name, how to address the user, wake words) and renders it
/// as a system-prompt section. The Flutter side writes
/// `assistant_identity.json` into the app documents/support directories;
/// candidate paths cover both, plus an explicit app files path when the
/// host provides one. Missing or corrupt config yields no section.
fn assistant_identity_section(use_english: bool, app_files_path: &str) -> Option<String> {
    let mut candidates: Vec<String> = Vec::new();
    if !app_files_path.trim().is_empty() {
        candidates.push(format!("{}/assistant_identity.json", app_files_path.trim_end_matches('/')));
        candidates.push(format!(
            "{}/app_flutter/assistant_identity.json",
            app_files_path.trim_end_matches('/')
        ));
    }
    candidates.push("/data/user/0/app.operit/app_flutter/assistant_identity.json".to_string());
    candidates.push("/data/user/0/app.operit/files/assistant_identity.json".to_string());

    let raw = candidates
        .iter()
        .find_map(|path| std::fs::read_to_string(path).ok())?;
    let value: Value = serde_json::from_str(&raw).ok()?;
    let field = |key: &str| {
        value
            .get(key)
            .and_then(Value::as_str)
            .map(str::trim)
            .filter(|text| !text.is_empty())
            .map(str::to_string)
    };
    let assistant_name = field("assistantName");
    let user_address = field("userAddressName");
    let wake_words: Vec<String> = value
        .get("wakeWords")
        .and_then(Value::as_array)
        .map(|words| {
            words
                .iter()
                .filter_map(Value::as_str)
                .map(str::trim)
                .filter(|word| !word.is_empty())
                .map(str::to_string)
                .collect()
        })
        .unwrap_or_default();
    let accessibility_enabled = value
        .get("accessibilityEnabled")
        .and_then(Value::as_bool)
        .unwrap_or_else(|| {
            !value
                .get("shizukuOnlyMode")
                .and_then(Value::as_bool)
                .unwrap_or(true)
        });
    if assistant_name.is_none()
        && user_address.is_none()
        && wake_words.is_empty()
        && !accessibility_enabled
    {
        return None;
    }

    let mut lines: Vec<String> = Vec::new();
    if use_english {
        lines.push("ASSISTANT IDENTITY (set by the user in Settings):".to_string());
        if let Some(name) = &assistant_name {
            lines.push(format!("- Your name is \"{name}\". Refer to yourself by this name naturally, especially in voice replies."));
        }
        if let Some(address) = &user_address {
            lines.push(format!("- Address the user as \"{address}\" naturally, without overusing it in every sentence."));
        }
        if !wake_words.is_empty() {
            lines.push(format!("- The user's wake word(s): {}. A leading wake word in a voice message is just addressing you, not part of the request.", wake_words.join(", ")));
        }
    } else {
        lines.push("助手身份（用户在设置里手动填写）：".to_string());
        if let Some(name) = &assistant_name {
            lines.push(format!("- 你的名字是「{name}」，自称时自然地用这个名字，语音回复尤其如此。"));
        }
        if let Some(address) = &user_address {
            lines.push(format!("- 称呼用户为「{address}」，自然使用，不要每句都带。"));
        }
        if !wake_words.is_empty() {
            lines.push(format!("- 用户设定的唤醒词：{}。语音消息句首出现唤醒词只是在叫你，不是请求内容本身。", wake_words.join("、")));
        }
    }
    if accessibility_enabled {
        if use_english {
            lines.push("- The user enabled the accessibility channel in Settings; UI actions use it (channel selection is enforced in code).".to_string());
        } else {
            lines.push("- 用户已在设置打开无障碍通道，界面操作走无障碍（通道选择由代码执行）。".to_string());
        }
    }
    Some(lines.join("\n"))
}


/// Reads the app-access choices the user made in Settings （应用接入） and
/// renders them as a system-prompt section. The Flutter side writes
/// `app_access.json` next to `assistant_identity.json`. Default (no file,
/// restrict off, nothing denied) yields no section, preserving old
/// behavior. Enforcement is prompt-level: the agent must refuse to open
/// or operate apps the user switched off, and say where to re-enable.
fn app_access_section(use_english: bool, app_files_path: &str) -> Option<String> {
    let mut candidates: Vec<String> = Vec::new();
    if !app_files_path.trim().is_empty() {
        candidates.push(format!("{}/app_access.json", app_files_path.trim_end_matches('/')));
        candidates.push(format!(
            "{}/app_flutter/app_access.json",
            app_files_path.trim_end_matches('/')
        ));
    }
    candidates.push("/data/user/0/app.operit/app_flutter/app_access.json".to_string());
    candidates.push("/data/user/0/app.operit/files/app_access.json".to_string());

    let raw = candidates
        .iter()
        .find_map(|path| std::fs::read_to_string(path).ok())?;
    let value: Value = serde_json::from_str(&raw).ok()?;
    let restrict = value
        .get("restrictToSelected")
        .and_then(Value::as_bool)
        .unwrap_or(false);
    let parse_apps = |key: &str| -> Vec<String> {
        value
            .get(key)
            .and_then(Value::as_array)
            .map(|apps| {
                apps.iter()
                    .filter_map(|app| {
                        let package = app.get("packageName").and_then(Value::as_str)?.trim();
                        if package.is_empty() {
                            return None;
                        }
                        let label = app
                            .get("label")
                            .and_then(Value::as_str)
                            .map(str::trim)
                            .filter(|text| !text.is_empty() && *text != package);
                        Some(match label {
                            Some(label) => format!("{label} ({package})"),
                            None => package.to_string(),
                        })
                    })
                    .take(300)
                    .collect()
            })
            .unwrap_or_default()
    };
    let allowed = parse_apps("allowedApps");
    let denied = parse_apps("deniedApps");
    // Preset direct routes (deep link first, Shizuku UI second), mirrored
    // by the Flutter app-access page; only for apps the user allowed.
    let denied_packages: Vec<String> = value
        .get("deniedApps")
        .and_then(Value::as_array)
        .map(|apps| {
            apps.iter()
                .filter_map(|app| {
                    app.get("packageName").and_then(Value::as_str).map(str::to_string)
                })
                .collect()
        })
        .unwrap_or_default();
    let direct_routes: Vec<String> = value
        .get("directAccessRoutes")
        .and_then(Value::as_array)
        .map(|routes| {
            routes
                .iter()
                .filter_map(|route| {
                    let package = route.get("packageName").and_then(Value::as_str)?;
                    if denied_packages.iter().any(|item| item == package) {
                        return None;
                    }
                    let label = route.get("label").and_then(Value::as_str).unwrap_or(package);
                    let scheme = route.get("scheme").and_then(Value::as_str)?;
                    let description = route
                        .get("description")
                        .and_then(Value::as_str)
                        .unwrap_or("");
                    Some(format!("{label}: {scheme} ({description})"))
                })
                .take(30)
                .collect()
        })
        .unwrap_or_default();
    if !restrict && denied.is_empty() && allowed.is_empty() && direct_routes.is_empty() {
        return None;
    }

    let mut lines: Vec<String> = Vec::new();
    if use_english {
        lines.push("APP ACCESS (chosen by the user in Settings):".to_string());
        if restrict {
            if allowed.is_empty() {
                lines.push("- The user enabled \"only selected apps\" and selected none: do not open or operate any app; tell the user to allow apps in Settings > 全局行为设置 > 应用接入 first.".to_string());
            } else {
                lines.push(format!(
                    "- Only these apps may be opened/operated: {}.",
                    allowed.join(", ")
                ));
                lines.push("- Any app not listed must not be opened, read, or operated, even if asked; politely say it is not enabled in Settings > 全局行为设置 > 应用接入 and offer to continue once enabled.".to_string());
            }
        }
        if !restrict && !allowed.is_empty() {
            lines.push(format!(
                "- Connected apps the user selected: {}. For related tasks you must really access/call the connected app of that category (maps, music, video, shopping, food delivery, ride-hailing, messaging, calendar/mail, smart home) and report in the floating overlay; never bypass it with a generic substitute. Only when access fails may a substitute be used, clearly labelled.",
                allowed.join(", ")
            ));
        }
        if !denied.is_empty() {
            lines.push(format!(
                "- Never open or operate these user-blocked apps: {}. If asked, explain they are switched off in Settings > 全局行为设置 > 应用接入.",
                denied.join(", ")
            ));
        }
        if !direct_routes.is_empty() {
            lines.push(format!(
                "- Direct routes first (deep link/URL scheme), Shizuku UI reading+clicking only when no direct route exists or it fails: {}.",
                direct_routes.join("; ")
            ));
        }
    } else {
        lines.push("应用接入（用户在设置「应用接入」里亲自选择）：".to_string());
        if restrict {
            if allowed.is_empty() {
                lines.push("- 用户开启了「仅允许已选应用」但一个都没选：不要打开或操作任何应用，提醒用户先去设置 → 全局行为设置 → 应用接入里勾选允许的应用。".to_string());
            } else {
                lines.push(format!(
                    "- 只允许打开、操作这些应用：{}。",
                    allowed.join("、")
                ));
                lines.push("- 没列出的应用一律不要打开、读取或操作，哪怕用户当场要求；礼貌说明该应用还没在设置 → 全局行为设置 → 应用接入里开启，开启后可以继续。".to_string());
            }
        }
        if !restrict && !allowed.is_empty() {
            lines.push(format!(
                "- 用户已接入的应用：{}。相关任务必须真访问/调用接入的对应类别App（地图/音乐/视频/购物/外卖/出行/通讯/日历邮箱/智能家居），结果在浮层汇报，不许用通用替代绕过；访问失败才用替代并明确标注。",
                allowed.join("、")
            ));
        }
        if !denied.is_empty() {
            lines.push(format!(
                "- 这些应用被用户关掉了，绝不要打开或操作：{}。被要求时说明可在设置 → 全局行为设置 → 应用接入里重新开启。",
                denied.join("、")
            ));
        }
        if !direct_routes.is_empty() {
            lines.push(format!(
                "- 直达优先：先用深链/URL scheme 直达，没有直达方式或直达失败才用 Shizuku 读界面点击：{}。",
                direct_routes.join("；")
            ));
        }
    }
    Some(lines.join("\n"))
}

#[allow(non_snake_case)]
fn buildWorkspaceRuleFileSection(
    rule_file: Option<&WorkspaceRuleFile>,
    use_english: bool,
) -> String {
    let Some(rule_file) = rule_file else {
        return String::new();
    };
    if rule_file.name.trim().is_empty() || rule_file.content.trim().is_empty() {
        return String::new();
    }
    if use_english {
        format!(
            "WORKSPACE ROOT RULE FILE:\n- The workspace root contains `{}`. Treat the following content as project-specific workspace instructions.\n<workspace_rule_file name=\"{}\">\n{}\n</workspace_rule_file>",
            rule_file.name, rule_file.name, rule_file.content
        )
    } else {
        format!(
            "工作区根目录规则文件：\n- 工作区根目录存在 `{}`，请将以下内容视为当前项目的工作区专属指令。\n<workspace_rule_file name=\"{}\">\n{}\n</workspace_rule_file>",
            rule_file.name, rule_file.name, rule_file.content
        )
    }
}

/// Describes attachment paths from the same directory used by file tools and terminals.
#[allow(non_snake_case)]
fn getAttachmentGuidelines(use_english: bool) -> &'static str {
    if use_english {
        "ATTACHMENTS:\n- Attachment `path` is relative to `.`. File tools and terminal sessions use this same base. Read supplied relative attachment paths directly, including `..`; use embedded content directly.\n- Small attachments contain the file; large attachments use `.operit-ref.json` with the source `node_id` and VFS path.\n- Check the current node first. `source_path` is the exact node-qualified VFS address: pass it unchanged to `read_file` to read the source device, including images. File tools route across devices without `switch_core`; a different `node_id` alone does not mean the attachment is inaccessible. Use `list_core_nodes` to inspect source reachability. For terminal execution on that device, use `switch_core` and the source Host's resolved path.\n- Request re-upload only after an actual read fails and the source is unavailable. For terminal startup errors, report the error and use file tools."
    } else {
        "附件：\n- 附件 `path` 相对于 `.`，文件工具与终端使用同一个基准。直接读取附件提供的相对路径，支持 `..`；内嵌内容直接使用。\n- 小附件保存文件本体；大附件通过 `.operit-ref.json` 记录来源 `node_id` 和 VFS 路径。\n- 先读取当前节点；`source_path` 是准确的节点限定 VFS 地址，将它原样传给 `read_file` 即可读取来源设备，图片也适用。文件工具跨设备读取不需要 `switch_core`，不能仅凭 `node_id` 不同就判断附件不可读。通过 `list_core_nodes` 检查来源可达性。需要在来源设备执行终端时，再使用 `switch_core` 和来源 Host 解析的路径。\n- 实际读取失败且来源不可用后才请求重新上传；终端启动失败时报告错误并使用文件工具。"
    }
}

/// Keeps sync policy instructions tied to the implementation's actual default schema.
#[allow(non_snake_case)]
fn getFileSyncGuidelines(use_english: bool, has_workspace: bool) -> String {
    if !has_workspace {
        return if use_english {
            "FILE SYNC: Small conversation outputs sync on demand after this device opts in; limits follow `.operit/sync.json`. Keep outputs small; do not install dependencies, clone repositories, build or download bulk data here. For project work, ask the user to create/bind a workspace and mount a local project folder first.".into()
        } else {
            "文件同步：小型对话产出在本机确认后按需同步，限额见 `.operit/sync.json`。保持产出轻量；禁止在此安装依赖、克隆仓库、编译或下载批量数据。项目任务须先引导用户创建或绑定工作区，并挂载本地项目文件夹。".into()
        };
    }
    let example = serde_json::to_string_pretty(&operit_store::FileSyncPolicy::FileSyncPolicy::default())
        .expect("The default file sync policy must serialize");
    let guidance = if use_english {
        "FILE SYNC POLICY:
- Read `.operit/sync.json` before installing dependencies, building, downloading or generating files in bulk. Preserve existing rules and limits; add exclusions first.
- Use valid JSON: `version` is 1; `ignoreFiles` lists relative ignore files; `.gitignore` includes nested rules; `exclude` uses Gitignore patterns (`dir/`, `*.tmp`, `!path`).
- Exclude dependency, build, cache, log, temporary and bulk-data directories (e.g. `.venv/`, `.cache/`, `coverage/`). Keep `.operit/` and final deliverables available. External mounts and symlinks are managed at their source.
- `maxFileBytes` and `maxTotalBytes` limit automatic copying per file and root, in bytes. Oversized files share `.operit-ref.json` locators; originals stay at the source. Policy changes affect subsequent copying and retain existing copies.
- Default policy; merge changes into the existing file:"
    } else {
        "文件同步：
- 安装依赖、构建、下载或批量生成文件前，读取 `.operit/sync.json`，保留已有规则和限额，先补充排除项。
- 使用合法 JSON：`version` 为 1；`ignoreFiles` 填相对路径，`.gitignore` 包含各级规则；`exclude` 使用 Gitignore 语法（`dir/`、`*.tmp`、`!path`）。
- 按目录排除依赖、构建、缓存、日志、临时文件和批量数据（如 `.venv/`、`.cache/`、`coverage/`）；保留 `.operit/` 与最终交付文件。外部挂载和软链接由来源管理。
- `maxFileBytes`、`maxTotalBytes` 分别限制单文件和目录的自动复制字节量。超限文件分享 `.operit-ref.json`，原件留在来源。规则调整作用于后续复制，已有副本保留。
- 默认配置如下，修改时合并已有内容："
    };
    format!("{guidance}
```json
{example}
```")
}

#[allow(non_snake_case)]
fn getWorkspaceGuidelines(
    workspace_path: Option<&str>,
    output_path: Option<&str>,
    workspace_folders: &[String],
    terminal_path_mappings: &[TerminalPathMapping],
    use_english: bool,
    workspace_rule_file: Option<&WorkspaceRuleFile>,
) -> String {
    let Some(workspace_path) = workspace_path.filter(|p| !p.trim().is_empty()) else {
        let text = if use_english {
            "CONVERSATION OUTPUT DIRECTORY:\n- No workspace is bound. `.` is the conversation output area. Keep it lightweight: documents, images and small standalone scripts only.\n- For a large project, repository, multi-file application or task requiring dependencies/builds, decline to create or run it here. Explicitly guide the user to create or select a workspace, bind this chat to it, then mount a local project folder. Small one-off outputs can proceed immediately.\n- File tools and terminal sessions start from `.`. Use relative paths for attachments, outputs and Markdown links."
        } else {
            "对话产出目录：\n- 当前未绑定工作区；`.` 是对话产出区域。保持轻量，只存放文档、图片和小型独立脚本。\n- 对于大项目、代码仓库、多文件应用或需要安装依赖、编译的任务，拒绝在此创建或执行，并明确引导用户创建或选择工作区、将当前聊天绑定到该工作区，再挂载本地项目文件夹。小型一次性产出可直接完成。\n- 文件工具与终端从 `.` 开始，附件、产出及 Markdown 引用使用相对路径。"
        };
        return match output_path {
            Some(output) => format!("{text}\n\n{}", buildWorkspaceTerminalPathSection(terminal_path_mappings, output, use_english, true)),
            None => text.into(),
        };
    };
    let mut seen = std::collections::HashSet::new();
    let mounted_folders = std::iter::once(workspace_path)
        .chain(workspace_folders.iter().map(String::as_str))
        .filter(|folder| !folder.trim().is_empty())
        .filter(|folder| seen.insert(folder.to_string()))
        .map(|folder| {
            let managed = operit_vfs::VfsPath::managedStoragePath(folder).is_some();
            let label = match (managed, use_english) {
                (true, true) => "synced storage: documents, images, small scripts only",
                (true, false) => "同步存储：仅文档、图片、小脚本",
                (false, true) => "external mount: project files, dependencies and build artifacts; not copied by file sync",
                (false, false) => "外部挂载：项目、依赖、编译产物；不复制同步",
            };
            let address = if operit_vfs::VfsPath::splitNodePath(folder).is_some() {
                folder.to_string()
            } else {
                operit_vfs::VfsPath::relativeFileToolPath(workspace_path, folder).unwrap_or_else(|_| folder.to_string())
            };
            format!("- `{address}` ({label})")
        })
        .collect::<Vec<_>>()
        .join("\n");
    let base_guidelines = if use_english {
        format!(
            "WORKSPACE:\n- `.` is the primary workspace. Folder paths:\n{mounted_folders}\n- File tools and terminal sessions start from `.`. Use relative paths for attachments, outputs and Markdown links. Use Host-resolved paths for terminal access to other mounts.\n- Use an external mount for repositories, large/multi-file projects, dependencies, bulk data and ALL build artifacts. The synced workspace body is only for documents, images and small standalone scripts. If no external mount is listed, ask the user to mount a local project folder before starting project work. Do not bypass this with temporary folders, symlinks, exclusions or larger sync limits.\n- `nodeName:path` addresses another device. Managed files synchronize eventually after this device opts in; verify arrival before use. External mounts address a specific device; use their exact address. Received file bodies are local and remain usable offline."
        )
    } else {
        format!(
            "工作区：\n- `.` 是主工作区。文件夹路径：\n{mounted_folders}\n- 文件工具与终端从 `.` 开始，附件、产出及 Markdown 引用使用相对路径。终端访问其他挂载时使用 Host 解析的路径。\n- 仓库、大型或多文件项目、依赖、批量数据和所有编译产物必须放在外部挂载目录。同步工作区本体只放文档、图片和小型独立脚本。未列出外部挂载时，先引导用户挂载本地项目文件夹，再开始项目工作；不能用临时目录、软链接、排除规则或调大同步限额绕过。\n- `nodeName:path` 指向其他设备。本机确认后，受管理文件最终一致同步，使用前确认已到达；外部挂载保留在所属设备，使用其准确地址访问。"
        )
    };
    let terminal_section = buildWorkspaceTerminalPathSection(terminal_path_mappings, workspace_path, use_english, false);
    let rule_section = buildWorkspaceRuleFileSection(workspace_rule_file, use_english);
    [base_guidelines, terminal_section, rule_section].into_iter()
        .filter(|section| !section.is_empty()).collect::<Vec<_>>().join("\n\n")
}

/// Describes terminal availability at `.` and resolved paths for additional mounts.
#[allow(non_snake_case)]
fn buildWorkspaceTerminalPathSection(
    mappings: &[TerminalPathMapping],
    primary: &str,
    use_english: bool,
    is_output: bool,
) -> String {
    let header = match (use_english, is_output) {
        (true, true) => "TERMINAL OUTPUT DIRECTORY",
        (true, false) => "TERMINAL WORKSPACE PATHS",
        (false, true) => "终端产出目录",
        (false, false) => "终端工作区路径",
    };
    if mappings.is_empty() {
        return format!("{header}:\n{}", if use_english {
            "- Use file tools; terminal mapping is unavailable."
        } else {
            "- 当前使用文件工具，终端路径映射待配置。"
        });
    }
    let paths = mappings.iter().map(|mapping| {
        let label = format!("{}/{}", mapping.terminal, mapping.terminal_type);
        let relative = operit_vfs::VfsPath::relativeFileToolPath(primary, &mapping.vfs_path)
            .unwrap_or_else(|_| mapping.vfs_path.clone());
        match &mapping.path {
            Ok(_) if relative == "." => format!("- `{label}`: `.`"),
            Ok(path) => format!("- `{label}`: `{relative}` → `{path}`"),
            Err(error) => format!("- `{label}`: `{relative}`: {error}"),
        }
    }).collect::<Vec<_>>().join("\n");
    let guidance = if use_english {
        "Each selected Host starts its sessions at `.`. Record `pwd` before `cd`; file tools keep their original base. For mapping errors, report the error and use file tools."
    } else {
        "所选 Host 从 `.` 启动终端。`cd` 前记录 `pwd`，文件工具始终使用原基准。映射失败时报告错误并使用文件工具。"
    };
    format!("{header} (Host):\n{paths}\n- {guidance}")
}


fn collapse_blank_lines(input: &str) -> String {
    let mut output = String::new();
    let mut blank_count = 0usize;
    for line in input.lines() {
        if line.trim().is_empty() {
            blank_count += 1;
            if blank_count <= 1 {
                output.push('\n');
            }
        } else {
            blank_count = 0;
            output.push_str(line);
            output.push('\n');
        }
    }
    output.trim().to_string()
}

#[cfg(test)]
mod tests {
    use super::{PackageInfo, SystemPromptConfig, SystemPromptOptions};

    /// Fresh empty registry per call: these tests assert built-in composition, not hook interplay.
    fn empty_registry() -> crate::chat::hooks::PromptHookRegistry::PromptHookRegistry {
        crate::chat::hooks::PromptHookRegistry::PromptHookRegistry::new()
    }

    /// Creates package-enabled prompt options for one tool transport mode.
    fn packagePromptOptions(useToolCallApi: bool) -> SystemPromptOptions {
        SystemPromptOptions {
            use_english: true,
            use_tool_call_api: useToolCallApi,
            enabled_packages: vec![PackageInfo {
                name: "browser".to_string(),
                description: "Browser automation".to_string(),
            }],
            ..SystemPromptOptions::default()
        }
    }

    /// Keeps the selected character in built-in prompts across languages and tool protocols.
    #[tokio::test(flavor = "current_thread")]
    async fn builtInPromptsIncludeCharacterInstructions() {
        let intro = "You are the selected character. Reply in this character's voice.";
        for use_english in [false, true] {
            for use_tool_call_api in [false, true] {
                let prompt = SystemPromptConfig::getSystemPromptWithCustomPrompts(
                    std::sync::Arc::new(empty_registry()),
                    super::SystemPromptWithCustomOptions {
                        base: SystemPromptOptions {
                            use_english,
                            use_tool_call_api,
                            ..SystemPromptOptions::default()
                        },
                        custom_intro_prompt: intro.into(),
                    },
                ).await.expect("Character prompt composition must succeed");
                assert_eq!(prompt.matches(intro).count(), 1);
                assert!(!prompt.contains("BEGIN_SELF_INTRODUCTION_SECTION"));
            }
        }
    }

    /// Verifies native tool-call prompts never advertise the text XML protocol.
    #[tokio::test(flavor = "current_thread")]
    async fn nativeToolCallPromptExcludesXmlToolSyntax() {
        let prompt = SystemPromptConfig::getSystemPrompt(&empty_registry(), packagePromptOptions(true)).await.expect("Tool-prompt policies must succeed in this test");

        assert!(prompt.contains("call the use_package function"));
        assert!(!prompt.contains("<tool"));
        assert!(!prompt.contains("<param"));
    }

    #[tokio::test(flavor = "current_thread")]
    async fn native_package_guidelines_advertise_json_objects_in_both_languages() {
        for english in [true, false] {
            let mut options = packagePromptOptions(true);
            options.use_english = english;
            let prompt = SystemPromptConfig::getSystemPrompt(&empty_registry(), options).await.unwrap();
            assert!(prompt.contains("JSON"));
            assert!(!prompt.contains("YAML"));
        }
    }

    /// Verifies text-protocol prompts retain the XML package invocation syntax.
    #[tokio::test(flavor = "current_thread")]
    async fn xmlToolPromptIncludesPackageInvocationSyntax() {
        let prompt = SystemPromptConfig::getSystemPrompt(&empty_registry(), packagePromptOptions(false)).await.expect("Tool-prompt policies must succeed in this test");

        assert!(prompt.contains("<tool name=\"use_package\">"));
        assert!(prompt.contains("<param name=\"package_name\">"));
    }

    #[tokio::test(flavor = "current_thread")]
    async fn attachment_origin_guidelines_are_visible_without_a_workspace_in_both_languages() {
        for use_english in [true, false] {
            let prompt = SystemPromptConfig::getSystemPrompt(&empty_registry(), SystemPromptOptions {
                use_english,
                ..SystemPromptOptions::default()
            })
            .await.expect("Tool-prompt policies must succeed in this test");
            assert!(prompt.contains("node_id"));
            assert!(prompt.contains("source_path"));
            assert!(prompt.contains("read_file"));
            assert!(prompt.contains("switch_core"));
            assert!(prompt.contains(".operit/sync.json"));
            assert!(prompt.contains(".operit-ref.json"));
            assert!(!prompt.contains("resolve `id`"));
            assert!(!prompt.contains("物理路径 `id`"));
            assert!(prompt.contains(if use_english {
                "Check the current node first"
            } else {
                "先读取当前节点"
            }));
        }
    }

    #[tokio::test(flavor = "current_thread")]
    async fn workspace_prompt_explains_sync_and_external_mount_boundaries() {
        for use_english in [true, false] {
            let prompt = SystemPromptConfig::getSystemPrompt(&empty_registry(), SystemPromptOptions {
                use_english,
                workspace_path: Some("/operitapp/workspaces/test".into()),
                ..SystemPromptOptions::default()
            })
            .await.expect("Tool-prompt policies must succeed in this test");
            if use_english {
                assert!(prompt.contains("synchronize eventually"));
                assert!(prompt.contains("External mounts and symlinks are managed at their source"));
                assert!(prompt.contains(".operit/sync.json"));
            } else {
                assert!(prompt.contains("最终一致"));
                assert!(prompt.contains("外部挂载和软链接由来源管理"));
                assert!(prompt.contains(".operit/sync.json"));
            }
        }
    }

    /// Workspaces and unbound output areas carry executable policy guidance.
    #[tokio::test(flavor = "current_thread")]
    async fn sync_policy_instructions_cover_schema_and_proactive_exclusion_in_both_languages() {
        let defaults = serde_json::to_string_pretty(&operit_store::FileSyncPolicy::FileSyncPolicy::default()).unwrap();
        for use_english in [true, false] {
            for workspace in [None, Some("/operitapp/workspaces/project".to_string())] {
                let prompt = SystemPromptConfig::getSystemPrompt(&empty_registry(), SystemPromptOptions {
                    use_english,
                    workspace_path: workspace.clone(),
                    output_path: Some("/operitapp/outputs/family".into()),
                    ..SystemPromptOptions::default()
                }).await.unwrap();
                if workspace.is_none() {
                    assert!(!prompt.contains(&format!("```json\n{defaults}\n```")));
                    assert!(prompt.contains(if use_english { "decline to create or run it here" } else { "拒绝在此创建或执行" }));
                    assert!(prompt.contains(if use_english { "Explicitly guide the user to create or select a workspace, bind this chat to it, then mount a local project folder" } else { "明确引导用户创建或选择工作区、将当前聊天绑定到该工作区，再挂载本地项目文件夹" }));
                    continue;
                }
                assert!(prompt.contains(&format!("```json\n{defaults}\n```")));
                for field in ["version", "ignoreFiles", "exclude", "maxFileBytes", "maxTotalBytes"] {
                    assert!(prompt.contains(field), "missing policy field {field}");
                }
                for pattern in ["node_modules/", "build/", ".gitignore", ".venv/", ".cache/", "coverage/", "!path"] {
                    assert!(prompt.contains(pattern), "missing exclusion guidance {pattern}");
                }
                assert!(prompt.contains(if use_english { "add exclusions first" } else { "先补充排除项" }));
                assert!(prompt.contains(if use_english { "Exclude dependency, build, cache, log, temporary and bulk-data directories" } else { "按目录排除" }));
                assert!(prompt.contains(if use_english { "Preserve existing rules and limits" } else { "保留已有规则和限额" }));
                assert!(prompt.contains(if use_english { "Keep `.operit/` and final deliverables available" } else { "保留 `.operit/` 与最终交付文件" }));
            }
        }
    }

    /// Verifies every mounted workspace folder is exposed in the model prompt.
    #[tokio::test(flavor = "current_thread")]
    async fn workspacePromptListsAllMountedFolders() {
        let prompt = SystemPromptConfig::getSystemPrompt(&empty_registry(), SystemPromptOptions {
            use_english: true,
            workspace_path: Some("/operitapp/workspaces/test".to_string()),
            workspace_folders: vec![
                "/operitapp/workspaces/test".to_string(),
                "/virtual/windows/d/Code/stm32".to_string(),
            ],
            ..SystemPromptOptions::default()
        })
        .await.expect("Tool-prompt policies must succeed in this test");

        assert!(prompt.contains("`.` is the primary workspace"));
        assert!(prompt.contains("../../../virtual/windows/d/Code/stm32"));
        assert!(prompt.contains("external mount: project files, dependencies and build artifacts; not copied by file sync"));
        assert!(prompt.contains("synced storage: documents, images, small scripts only"));
        assert!(prompt.contains("If no external mount is listed"));
        assert!(prompt.contains("Use relative paths for attachments, outputs and Markdown"));
        assert!(!prompt.contains("/operitapp/workspaces/test"));
        assert!(!prompt.contains("not in file-tool path parameters"));
    }

    fn workspacePromptOptions(use_english: bool) -> SystemPromptOptions {
        SystemPromptOptions {
            use_english,
            workspace_path: Some("/operitapp/workspaces/main".into()),
            workspace_folders: vec![
                "/operitapp/workspaces/main".into(),
                "/operitapp/workspaces/library".into(),
            ],
            terminal_path_mappings: vec![
                super::TerminalPathMapping { terminal: "native".into(), terminal_type: "shell".into(), vfs_path: "/operitapp/workspaces/main".into(), path: Ok("/Users/test/My Projects/main".into()) },
                super::TerminalPathMapping { terminal: "native".into(), terminal_type: "shell".into(), vfs_path: "/operitapp/workspaces/library".into(), path: Ok("/Users/test/My Projects/library".into()) },
            ],
            workspace_path_mappings: vec![
                super::WorkspacePathMapping {
                    vfsPath: "/operitapp/workspaces/main".into(),
                },
                super::WorkspacePathMapping {
                    vfsPath: "/operitapp/workspaces/library".into(),
                },
            ],
            ..SystemPromptOptions::default()
        }
    }

    /// Retains remote folder identities while showing local siblings relative to the primary root.
    #[tokio::test(flavor = "current_thread")]
    async fn remoteWorkspaceFoldersRemainVisible() {
        for use_english in [false, true] {
            let mut options = workspacePromptOptions(use_english);
            options.workspace_folders.push("core-remote://operitapp/workspaces/shared".into());
            let prompt = SystemPromptConfig::getSystemPrompt(&empty_registry(), options).await.unwrap();
            assert!(prompt.contains("- `core-remote://operitapp/workspaces/shared`"));
            assert!(prompt.contains("- `../library`"));
        }
    }

    /// Retains terminal mappings across languages and tool-call protocols.
    #[tokio::test(flavor = "current_thread")]
    async fn workspacePromptIncludesTerminalMappingsInBothLanguagesAndProtocols() {
        for use_english in [false, true] {
            for use_tool_call_api in [false, true] {
                let mut options = workspacePromptOptions(use_english);
                options.use_tool_call_api = use_tool_call_api;
                let prompt = SystemPromptConfig::getSystemPrompt(&empty_registry(), options).await.expect("Tool-prompt policies must succeed in this test");
                assert!(prompt.contains("`native/shell`: `.`"));
                assert_eq!(prompt.matches("`native/shell`: `.`").count(), 1);
                assert!(!prompt.contains("WORKSPACE_GUIDELINES_SECTION"));
                assert!(prompt.contains("/Users/test/My Projects/library"));
                assert!(prompt.contains(if use_english {
                    "Each selected Host starts its sessions at `.`"
                } else {
                    "所选 Host 从 `.` 启动终端"
                }));
            }
        }
    }

    /// Omits terminal paths when tools are disabled or no workspace is bound.
    #[tokio::test(flavor = "current_thread")]
    async fn workspacePromptOmitsPathsWhenToolsAreDisabledOrWorkspaceIsUnbound() {
        let mut options = workspacePromptOptions(true);
        options.enable_tools = false;
        assert!(!SystemPromptConfig::getSystemPrompt(&empty_registry(), options)
            .await.expect("Tool-prompt policies must succeed in this test")
            .contains("/Users/test/My Projects"));
        for path in [None, Some(" ".into())] {
            let mut options = workspacePromptOptions(true);
            options.workspace_path = path;
            assert!(!SystemPromptConfig::getSystemPrompt(&empty_registry(), options)
                .await.expect("Tool-prompt policies must succeed in this test")
                .contains("TERMINAL WORKSPACE PATHS"));
        }
    }

    /// Every tool protocol retains the relative-path contract in both languages.
    #[tokio::test(flavor = "current_thread")]
    async fn chat_file_prompt_uses_the_same_relative_base_without_attachment_searches() {
        for use_english in [false, true] {
            for workspace_path in [None, Some("/operitapp/workspaces/project".to_string())] {
                for use_tool_call_api in [false, true] {
                    let prompt = SystemPromptConfig::getSystemPrompt(&empty_registry(), SystemPromptOptions {
                        use_english,
                        workspace_path: workspace_path.clone(),
                        output_path: Some("/operitapp/outputs/family".into()),
                        use_tool_call_api,
                        ..SystemPromptOptions::default()
                    }).await.expect("Tool-prompt policies must succeed in this test");
                    assert!(prompt.contains(if use_english {
                        "File tools and terminal sessions use this same base"
                    } else {
                        "文件工具与终端使用同一个基准"
                    }));
                    assert!(prompt.contains(if use_english {
                        "Read supplied relative attachment paths directly"
                    } else {
                        "直接读取附件提供的相对路径"
                    }));
                    assert!(prompt.contains(if use_english {
                        "For terminal startup errors"
                    } else {
                        "终端启动失败时报告错误"
                    }));
                    assert!(!prompt.contains("Relative file paths require a workspace"));
                    assert!(!prompt.contains("Without a workspace, list `/`"));
                    assert!(!prompt.contains("文件相对路径需要绑定工作区"));
                    assert!(!prompt.contains("没有工作区时，可列出 `/`"));
                }
            }
        }
    }

    #[tokio::test(flavor = "current_thread")]
    async fn workspacePromptDoesNotGuessUnresolvedTerminalPaths() {
        let mut options = workspacePromptOptions(true);
        options.terminal_path_mappings.clear();
        let prompt = SystemPromptConfig::getSystemPrompt(&empty_registry(), options).await.expect("Tool-prompt policies must succeed in this test");
        assert!(prompt.contains("terminal mapping is unavailable"));
        assert!(!prompt.contains("Terminal absolute path:"));
    }

    #[tokio::test(flavor = "current_thread")]
    async fn workspacePromptUsesExactHostMappingsForEachTerminal() {
        let mut options = workspacePromptOptions(true);
        options.terminal_path_mappings = vec![
            super::TerminalPathMapping { terminal: "native".into(), terminal_type: "shell".into(), vfs_path: "/operitapp/workspaces/main".into(), path: Ok("/native/custom/project".into()) },
            super::TerminalPathMapping { terminal: "guest".into(), terminal_type: "bash".into(), vfs_path: "/operitapp/workspaces/main".into(), path: Ok("/guest/custom/project".into()) },
            super::TerminalPathMapping { terminal: "unavailable".into(), terminal_type: "shell".into(), vfs_path: "/operitapp/workspaces/main".into(), path: Err("Document mounts cannot be terminal directories".into()) },
        ];
        let prompt = SystemPromptConfig::getSystemPrompt(&empty_registry(), options).await.unwrap();
        assert!(prompt.contains("`native/shell`: `.`"));
        assert!(prompt.contains("`guest/bash`: `.`"));
        assert!(prompt.contains("Document mounts cannot be terminal directories"));
        assert!(!prompt.contains("/Users/test/My Projects"));
        assert!(!prompt.contains("/mnt/host-root"));
    }

    #[tokio::test(flavor = "current_thread")]
    async fn workspacePromptIncludesHostDrivePathsWithoutRewritingThem() {
        let mut options = workspacePromptOptions(true);
        options.terminal_path_mappings[1].path = Ok("D:/My Projects/library".into());
        let prompt = SystemPromptConfig::getSystemPrompt(&empty_registry(), options).await.unwrap();
        assert!(prompt.contains("`../library` → `D:/My Projects/library`"));
    }

    struct LanguageHookProbe {
        expected: bool,
        events: std::sync::Arc<std::sync::Mutex<Vec<String>>>,
    }

    impl crate::chat::hooks::PromptHookRegistry::ToolPromptComposeHook for LanguageHookProbe {
        /// Identifies the isolated language-selection regression hook.
        fn id(&self) -> &str { "test.system-prompt.selected-language" }

        /// Rejects construction in the unused language before the prompt can be returned.
        fn on_event_async<'a>(
            &'a self,
            context: &'a crate::chat::hooks::PromptHookRegistry::PromptHookContext,
        ) -> crate::chat::hooks::PromptHookRegistry::ToolPromptHookFuture<'a> {
            Box::pin(async move {
                if context.chat_id.as_deref() != Some("selected-language-test") {
                    return Ok(None);
                }
                if context.use_english != Some(self.expected) {
                    return Err("The unused tool-prompt language was dispatched".into());
                }
                self.events.lock().unwrap().push(context.stage.clone());
                Ok(None)
            })
        }
    }

    /// Generates exactly one four-stage tool prompt and never invokes policies in the other language.
    #[tokio::test(flavor = "current_thread")]
    async fn get_system_prompt_dispatches_only_selected_language() {
        use crate::chat::hooks::PromptHookRegistry::PromptHookRegistry;
        for use_english in [false, true] {
            let events = std::sync::Arc::new(std::sync::Mutex::new(Vec::new()));
            let prompt_hooks = std::sync::Arc::new(PromptHookRegistry::new());
            prompt_hooks.registerToolPromptComposeHook(std::sync::Arc::new(LanguageHookProbe {
                expected: use_english, events: events.clone(),
            }));
            let result = SystemPromptConfig::getSystemPrompt(&prompt_hooks, SystemPromptOptions {
                chat_id: Some("selected-language-test".into()),
                use_english,
                ..SystemPromptOptions::default()
            }).await;
            result.expect("Only the selected language may run tool-prompt policies");
            assert_eq!(*events.lock().unwrap(), [
                "build_tool_prompt", "before_compose_tool_prompt",
                "filter_tool_prompt_items", "after_compose_tool_prompt",
            ]);
        }
    }

    #[tokio::test(flavor = "current_thread")]
    async fn unbound_output_directory_uses_a_concise_relative_base() {
        for use_english in [true, false] {
            let prompt = SystemPromptConfig::getSystemPrompt(&empty_registry(), SystemPromptOptions {
                use_english, output_path: Some("/operitapp/outputs/family".into()),
                ..SystemPromptOptions::default()
            }).await.unwrap();
            assert!(!prompt.contains("/operitapp/outputs/family"));
            assert!(prompt.contains("`.`"));
            assert!(prompt.contains(".operit-ref.json"));
            assert!(prompt.contains(if use_english { "`.` is the conversation output area." } else { "`.` 是对话产出区域。" }));
            assert!(!prompt.contains(if use_english { "Sessions start in the primary workspace" } else { "会话从主工作区启动" }));
        }
    }

    /// Fixed core is byte-identical whatever the dynamic inputs are, and
    /// dynamic values land only after it (skills + suffix).
    #[tokio::test(flavor = "current_thread")]
    async fn fixed_core_prefix_is_byte_identical_across_dynamic_inputs() {
        use crate::chat::config::CapabilityRegistry::CapabilitySnapshot;
        use crate::chat::config::StructuredMemory::{
            MemoryKind, StructuredMemoryEntry,
        };
        let fixed = super::fixed_core_prefix(false, true, false, true);
        assert!(!fixed.is_empty());
        for marker in ["2026", "com.example", "示例市", "当前时间", "前台应用"] {
            assert!(!fixed.contains(marker), "dynamic marker in fixed core: {marker}");
        }
        let variants = [
            SystemPromptOptions {
                user_input: Some("查回家的路线".into()),
                workspace_path: Some("/operitapp/workspaces/a".into()),
                dynamic_context: super::DynamicPromptContext {
                    current_time_text: Some("2026-12-10 14:30".into()),
                    foreground_package: Some("com.example.maps".into()),
                },
                structured_memory: vec![StructuredMemoryEntry {
                    id: "home".into(),
                    kind: MemoryKind::AddressRoute,
                    key: "家".into(),
                    value: "示例市示例路1号".into(),
                    keywords: vec!["回家".into()],
                    enabled: true,
                }],
                capability_snapshot: Some(CapabilitySnapshot::default()),
                ..SystemPromptOptions::default()
            },
            SystemPromptOptions {
                user_input: Some("放一首歌".into()),
                dynamic_context: super::DynamicPromptContext {
                    current_time_text: Some("2026-12-11 09:00".into()),
                    foreground_package: Some("com.example.music".into()),
                },
                ..SystemPromptOptions::default()
            },
        ];
        let mut prompts = Vec::new();
        for options in variants {
            prompts.push(
                SystemPromptConfig::getSystemPrompt(&empty_registry(), options)
                    .await
                    .unwrap(),
            );
        }
        for prompt in &prompts {
            // The exact fixed-core bytes appear once, right after the
            // intro placeholder, before any dynamic section.
            let fixed_at = prompt.find(&fixed).expect("fixed core present verbatim");
            assert_eq!(prompt.matches(&fixed).count(), 1);
            for dynamic in ["当前时间", "前台应用"] {
                assert!(prompt.find(dynamic).unwrap() > fixed_at);
            }
        }
        assert!(prompts[0].contains("本轮挂载技能"));
        assert!(prompts[0].contains("open_map_route"));
        assert!(prompts[0].contains("家 = 示例市示例路1号"));
        assert!(prompts[0].contains("SHIZUKU_NOT_RUNNING"));
        assert!(prompts[0].find("示例市").unwrap() > prompts[0].find(&fixed).unwrap() + fixed.len());
        assert!(prompts[1].contains("技能·音乐"));
        assert!(!prompts[1].contains("示例市"));
    }

    #[test]
    fn fixed_core_prefix_depends_only_on_switches() {
        assert_eq!(
            super::fixed_core_prefix(false, true, true, true),
            super::fixed_core_prefix(false, true, true, true)
        );
        assert!(super::fixed_core_prefix(false, false, false, true).is_empty());
        // Native tool-call core carries no XML tool syntax.
        assert!(!super::fixed_core_prefix(true, true, true, true).contains("<tool"));
    }

}

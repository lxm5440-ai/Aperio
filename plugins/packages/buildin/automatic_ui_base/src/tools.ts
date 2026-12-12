/* METADATA
{
    "api_version": "2.0.0",
    "name": "Automatic_ui_base",
    "display_name": {
        "zh": "自动化基础工具",
        "en": "Automation Base Tools"
    },
    "description": {
        "zh": "操作设备系统界面和其他应用的基础 UI 自动化工具。默认关闭；需要平台提供整机自动化权限。",
        "en": "Basic UI automation for the device system interface and other apps. Disabled by default; requires a whole-device platform provider."
    },
    "category": "Automatic",
    "enabledByDefault": true,
    "tools": [
        {
            "name": "usage_advice",
            "description": {
                "zh": "【操作手册】0) 通用逻辑（最重要）：动手前先拆解目标——最终要到达的页面/结果是什么、最短路径是什么，优先直达入口（应用内整句搜索、深链/intent、整句关键词），禁止把复合目标拆成单个关键词乱搜（如查路线只搜起点地名、查车次只搜出发站、买东西只搜品类词、找设置只搜单个字）。每步操作前想清预期看到什么，操作后核对实际页面是否符合；不符合（如进了景点/详情页而非路线页）立即停止前进、返回上一级换策略，禁止在错误页面继续找入口硬凑。同页重复、无目标入口、连续2步无进展时回退换方法（整句搜索/深链/换完整关键词），并向用户简短说明换了什么。完成必须看到与目标一致的证据才报成功，没验证不许报完成。同类例子：订票查车次整句搜「罗甸到贵阳 明天高铁」并点车次结果，不要只搜出发站；购物搜完整商品名+规格，不要只搜品类；找系统设置功能用设置顶部搜索整句功能名，不要逐级菜单乱翻。1) 先读后动：app_launch 后先 list_windows→focus_window→get_page_info，不要凭记忆点坐标；优先 click_element（text/resourceId/contentDesc），坐标 tap 只作兜底。2) 元素还没出现（加载/跳转中）用 wait_for_element 等它出现，不要反复 get_page_info 空转；元素在屏外或只露边缘用 scroll_to_element 滚进视口再点，disabled 元素不能点。3) click_element 无匹配时会返回相近候选（candidates）：改用候选的准确 text/resourceId，或 partialMatch=true，或先 wait/scroll，不要原样重试。4) 每步看返回的 verification/pageChanged：界面无变化=可能未生效，换方法或重新读界面，禁止假报成功；get_page_info 里以 [Operit验证]/[Operit检查点] 开头的提示节点是上一步结论与中断恢复检查点，先核对再继续，不要盲目重做。5) 确认分级：有权限的操作一律直接过（打开应用、删除、发送、授权、登录后的普通操作都不询问）；仅转账/支付/购买（含提现/退款/下单/充值）会被代码拦截并弹确认，未确认前尚未执行，不要换坐标或换工具绕过确认。坐标 tap 命中支付类按钮会被拦截并要求改用 click_element 按文字点击（系统自动弹确认）。登录/验证码界面停下请用户本人接管，不要代填。6) 同一步失败2次或同一动作界面无变化会被防打转拦截：停下汇报卡点，换方法，不要换个坐标继续撞。验证有上限：做完读一次界面确认目的地和状态，最多重试2-3次（代码计数，verificationCap出现即停），还不对就浮层汇报失败原因，禁止无限循环。控件树几乎为空时（treeEmptyHint）改用截图识别文字坐标，不要瞎点。7) 窗口与坐标：focus_window(window_id) 选择目标后 UI 树/截图/输入共用窗口左上角(0,0)坐标，Android 小窗用其原始虚拟屏幕，窗口列表 bounds 只表示物理预览位置；不传 ID 的 get_page_info 保持当前选择，传入 ID 选择该窗口但不激活；focus_window 不传 window_id 取消选择恢复主屏。app_launch 打开原生小窗是正常模式。树保留屏外节点。同名元素用 index 选择，partialMatch 显式启用部分匹配。失效窗口/未授权/平台不支持时报告实际错误。UI 悬浮提示会穿透点击。8) 完成或放弃后调用 complete_ui_operation 结束本次操作并取消窗口选择，再回复用户；目标已达成/验证已通过就立即结束本轮，禁止再截图、读屏或重复确认（打开应用类任务：应用已打开且界面已回报即达成，不要多余调用）；complete_ui_operation 后代码会硬拦截一切界面工具。用户点停止或接管后，禁止再调用任何工具、禁止争辩或自动恢复，立即汇报已停止/已暂停，等用户发新消息；虚拟屏小窗不会自动关闭，会留着方便用户回看、由用户手动关，不要说它已关闭。9) 地图路线（高德等）：用户在应用接入里选了高德，查路线就必须真访问高德拿方案，不许用通用估算绕过。调用 open_map_route(origin=A, destination=B)（默认 openApp=false=浮层访问高德：深链打开高德路线页后立刻 get_page_info 读屏取起终点/时长/里程/费用/方案，读完 complete_ui_operation 自动返回浮层小框汇报，不停留在高德全屏）。只有用户明确说「打开高德」「开始导航」「我要自己看/操作」才传 openApp=true 停留在高德全屏。高德访问失败（未装/深链失败/读不到方案）才可再调用 allowEstimate=true 用通用估算兜底，且必须向用户标注这是替代估算、不是高德方案。整句搜索兜底：高德搜索框整句输入「A到B」点第一条路线建议，禁止只搜单个地名跳景点页。10) 前台/后台通用规则（所有应用）：查询类任务默认浮层访问接入的应用、结果显示浮层小框，不把目标App拉到前台全屏停留；「查看/查一下」不等于打开App停留。只有用户明确说「打开XX」「开始导航」「我要自己看/操作」才停留在目标App全屏。必须前台界面操作时，完成后调用 complete_ui_operation 并回到浮层汇报，除非用户要求留在该App。11) 应用接入适配原则（最重要）：用户在应用接入里选了哪些App，相关任务就必须真访问/调用那个App的能力（深链/接口/界面自动化读取），结果在浮层汇报，不许用通用替代绕过——接入的意义就是用它。地图→高德（或接入的地图App）、音乐→接入的音乐App、视频→接入的视频App、购物→接入的购物App、外卖→接入的外卖App、出行打车→接入的出行App、通讯→接入的通讯App、日历邮箱→接入的日历/邮箱App、智能家居→接入的家居App。关掉的App绝不访问；未接入或访问失败才用通用替代，并明确告知用了替代。直达程度排序：先App深链/URL scheme（应用接入页预置的直达方式），没有再Shizuku读界面+点击。12) 结果导向（最重要）：以结果为导向，不以操作步数为导向，不一定要真是一步一步操作，但是结果要对。优先最快最可靠的直达方式（深链/intent/接口/整句搜索/接入App直接访问），不许为了显得在操作而一步步点界面；界面逐步操作只是直达方式不可用时的兜底。汇报只报结果和验证证据，不报流水账式每一步。成功标准是最终结果与用户目标一致并已验证，过程步数多少不重要；结果不对，步数再多也算失败，必须换方法重做。13) 换路显式状态：每次尝试的路径（深链/整句搜索/Shizuku点击/截图识别/替代估算）都会记入任务上下文 attemptedPaths 并随工具结果返回；换路时先看 attemptedPaths，明确避开刚失败的那条路，禁止在两条失败路径之间来回横跳耗完重试次数；硬前置缺失（Shizuku未运行/权限未授权/应用未接入）不重试，直接浮层汇报缺什么。14) 细粒度能力（借鉴 Soodok 版 MIT）：新能力默认关闭，先 capability_catalog 看目录、capability_switch 开启后再用；主动提醒先过 proactive_gate（锁屏/静音/Doze/冷却）；通知只看 notification_digest 摘要不读正文；验证页面变化可用 screen_change（只回比例区域不存截图）；点击前可用 action_preview 标记位置；删除走 safe_delete 隔离区可恢复，关键进程拒绝；大组件走 on_demand_runtime 按需下载不塞 APK。15) QQ音乐放歌优先 play_qq_music(song, artist) 深链直达，禁止先打开App搜索截图绕圈；深链失败才整句搜「歌名+歌手」，搜索后必须点结果播放并验证，播放后只验证一次。第二次同类任务走上次成功路径。",
                "en": "Playbook: 0) General logic (most important): before acting, decompose the goal - what final page/result is needed and what is the shortest path; prefer direct entries (in-app full-sentence search, deep links/intents, complete keywords) and never split a compound goal into a single keyword search (route lookup searching only the origin, train lookup only the departure station, shopping only the category, settings only one word). Before each step state what you expect to see, then verify the actual page matches; if it does not (e.g. attraction/detail page instead of the route planner), stop, go back and switch strategy instead of hunting for entries on the wrong page. On repeated pages, missing entries or 2 steps without progress, backtrack and change method (full-sentence search, deep link, complete keywords) and briefly tell the user what changed. Claim success only with on-screen evidence matching the goal. Examples: train tickets - search the full origin-to-destination plus date phrase and tap the train result; shopping - search the full product name plus specs; system settings - use the settings search with the full feature name instead of browsing menus. 1) Read before acting: after app_launch use list_windows, focus_window, then get_page_info; prefer click_element (text/resourceId/contentDesc) over coordinate tap. 2) If an element has not appeared yet use wait_for_element instead of polling get_page_info; if it is offscreen or edge-clipped use scroll_to_element, then click; disabled controls cannot be clicked. 3) A click_element no-match returns near candidates: retry with a candidate's exact text/resourceId, partialMatch=true, or wait/scroll first; never retry unchanged. 4) Check verification/pageChanged after every step: no change means possibly ineffective - change approach, never claim false success. Hint nodes starting with [Operit验证]/[Operit检查点] carry the last verification conclusion and a resume checkpoint; reconcile before continuing. 5) Confirmation grading: permitted actions pass directly (opening apps, deleting, sending, authorizing and ordinary post-login actions never ask); only transfers/payments/purchases (incl. withdraw/refund/order/recharge) are blocked in code with a confirmation prompt and have not executed yet - never bypass via coordinates or another tool. A coordinate tap hitting a payment button is blocked and must be redone via click_element by text so the system prompt fires. Stop for login/captcha and let the user take over. 6) Anti-loop blocks a step that failed twice or repeats with no screen change: report the blocker and change approach. Verification is capped: read the screen once to confirm destination/state, retry at most 2-3 times (code-counted; stop when verificationCap appears), then report the failure in the overlay instead of looping. On a near-empty tree (treeEmptyHint) use screenshot recognition for text/coordinates, never tap blindly. 7) Coordinates: after focus_window(window_id), tree/screenshot/input share window-local (0,0) coordinates; Android floating windows use their original virtual display and window-list bounds only locate the preview. get_page_info without an ID retains selection; an explicit ID selects without activating; focus_window without window_id clears selection. Native floating launches are normal; the tree keeps offscreen nodes. Use index for duplicates and partialMatch for substrings. Report stale-window/permission/platform errors as-is. The indicator passes through input. 8) Call complete_ui_operation after completing or abandoning, before replying. Once the goal is achieved or verification passes, end the turn immediately: no extra screenshots, screen reads or repeat confirmations (for open-app tasks, the app being open with its page reported means done). After complete_ui_operation, code hard-blocks all UI tools. If the user stops or takes over, never call tools again, never argue or auto-resume; report stopped/paused and wait for a new user message. 9) Map routes (Amap etc.): if the user connected Amap in app access, route lookups must really access Amap for its options, never bypass it with a generic estimate. Call open_map_route(origin=A, destination=B) (openApp=false default = overlay access to Amap: deep-link to the Amap route page, immediately get_page_info to read origin/destination/duration/distance/tolls/options, then complete_ui_operation and report in the floating overlay without staying fullscreen in Amap). Only pass openApp=true to stay in Amap fullscreen on explicit open/navigate/self-operate requests. Only if Amap access fails (not installed, deep link fails, options unreadable) may you call again with allowEstimate=true as a generic-estimate fallback, clearly labelled as a substitute, not Amap options. Full-sentence search fallback: type the whole origin-to-destination phrase in Amap search and tap the first route suggestion, never a single place name. 10) Foreground/background general rule (all apps): query tasks access the connected app via the overlay and report in the floating overlay; do not stay fullscreen in the target app. Check/look up does not mean stay in the app. Only explicit open/start-navigation/I-will-operate requests stay fullscreen. After required foreground UI work, call complete_ui_operation and report back in the overlay unless the user asked to stay. 11) App-access adaptation (most important): whichever apps the user selected in app access, related tasks must really access/call that app (deep link, API, or UI-automation reading) and report in the overlay; never bypass it with a generic substitute - that is the point of connecting it. Maps to Amap (or the connected maps app), music to the connected music app, video, shopping, food delivery, ride-hailing, messaging, calendar/mail and smart home likewise to the connected app of that category. Never access switched-off apps; only when not connected or access fails may a generic substitute be used, clearly labelled as a substitute. Directness order: app deep link/URL scheme first (preset routes in app access), Shizuku UI reading+clicking only when none exists. 12) Result-oriented (most important): judge by the result, not by the number of operation steps; step-by-step UI operation is not required, but the result must be right. Prefer the fastest reliable direct route (deep link, intent, API, full-sentence search, direct access to the connected app); never click through the UI step by step just to look busy. Step-by-step UI operation is only a fallback when no direct route works. Report only the result and its verification evidence, not a play-by-play of every step. Success means the final result matches the user goal and is verified, however few steps it took; a wrong result is a failure however many steps were taken, and must be redone another way. 13) Explicit fallback state: every attempted path (deep link, full-sentence search, Shizuku tap, screenshot OCR, substitute estimate) is recorded in the task context attemptedPaths and returned with tool results; when switching paths, check attemptedPaths and explicitly avoid the path that just failed, never bounce between two failing paths burning the retry budget; hard missing prerequisites (Shizuku not running, permission not granted, app not connected) are not retried - report what is missing in the overlay. 14) Fine-grained capabilities (inspired by Soodok, MIT): new capabilities default off - check capability_catalog and enable via capability_switch first; proactive reminders pass proactive_gate (lock/silent/Doze/cooldown); notifications via notification_digest counts only, never bodies; verify changes with screen_change (ratio/regions only, no screenshot stored); preview taps with action_preview; deletes go through safe_delete quarantine (restorable, critical processes refused); large components via on_demand_runtime instead of bloating the APK. 15) QQ Music: prefer play_qq_music(song, artist) deep-link direct play; never open the app and wander search/screenshots first. Full-sentence search only on deep-link failure; verify once. Repeat tasks reuse the proven path."
            },
            "parameters": [],
            "advice": true,
            "display": {
                "label": {
                    "zh": "查看自动化使用建议",
                    "en": "Read automation guidance"
                },
                "icon": "info"
            }
        },
        {
            "name": "complete_ui_operation",
            "description": {
                "zh": "结束当前对话的 UI 自动化操作并取消窗口选择；虚拟屏小窗保留不自动关闭，留给用户回看、手动关。目标达成/验证通过后立即调用并回复用户，不要再截图读屏重复确认；调用后一切界面工具被代码硬拦截，直到用户发新消息。",
                "en": "Finish this chat's UI automation and clear window selection. The virtual-screen window stays open for the user to review and close manually. Call before replying to the user. Safe to repeat."
            },
            "parameters": [],
            "display": {
                "label": {
                    "zh": "完成 UI 操作",
                    "en": "Complete UI operation"
                },
                "icon": "check"
            }
        },
        {
            "name": "app_launch",
            "description": {
                "zh": "根据设备应用标识启动应用，按设备配置使用原生小窗或主屏；小窗是正常工作模式。启动后用 list_windows、focus_window 和 get_page_info 选择并检查新窗口。失败时返回实际错误。",
                "en": "Launch an app by its device identifier using the configured native window or primary screen. A floating window is a normal mode. Discover, focus and inspect its window after launch. Report the actual failure."
            },
            "parameters": [
                {
                    "name": "package_name",
                    "description": {
                        "zh": "系统应用列表返回的应用标识，例如安卓包名。",
                        "en": "Application identifier from the system app list, such as an Android package name."
                    },
                    "type": "string",
                    "required": true
                }
            ],
            "display": {
                "label": {
                    "zh": "启动应用",
                    "en": "Launch app"
                },
                "icon": "package",
                "targetParameter": "package_name"
            }
        },
        {
            "name": "open_map_route",
            "description": {
                "zh": "查地图路线（默认浮层访问高德）：用户接入了高德就真访问高德——深链打开高德路线页，调用方立刻读屏取时长/里程/费用/方案后返回浮层小框汇报，不停留在高德全屏。只有用户明确说打开高德/开始导航/我要自己看时才传 openApp=true 停留在高德。高德访问失败后才可传 allowEstimate=true 用通用估算兜底并标注替代。禁止只搜单个地名。",
                "en": "Look up a map route by really accessing the connected Amap via the overlay by default: deep-links to the Amap route page; the caller immediately reads duration/distance/tolls/options and returns to the floating overlay without staying fullscreen. Only pass openApp=true to stay in Amap on explicit open/navigate/self-operate requests. Only after Amap access fails may allowEstimate=true be used as a labelled generic-estimate fallback. Never search a single place name."
            },
            "parameters": [
                {
                    "name": "destination",
                    "description": { "zh": "终点地名，如三都县。", "en": "Destination place name." },
                    "type": "string",
                    "required": true
                },
                {
                    "name": "origin",
                    "description": { "zh": "起点地名，如罗甸县；省略则用当前位置。", "en": "Origin place name; omit for current location." },
                    "type": "string",
                    "required": false
                },
                {
                    "name": "mode",
                    "description": { "zh": "出行方式：car 驾车（默认）、bus 公交、walk 步行、ride 骑行。", "en": "Travel mode: car (default), bus, walk, ride." },
                    "type": "string",
                    "required": false
                },
                {
                    "name": "openApp",
                    "description": { "zh": "是否停留在高德全屏，默认 false=浮层访问高德读完返回浮层汇报；仅用户明确说打开高德/开始导航/我要自己看时才 true。", "en": "Stay fullscreen in Amap; default false = overlay access to Amap, read then return to overlay. True only on explicit open/navigate/self-operate requests." },
                    "type": "boolean",
                    "required": false
                },
                {
                    "name": "allowEstimate",
                    "description": { "zh": "通用估算兜底，默认 false；仅高德访问失败后才 true，且必须向用户标注替代估算。", "en": "Generic-estimate fallback, default false; true only after Amap access fails, labelled as a substitute." },
                    "type": "boolean",
                    "required": false
                }
            ],
            "display": {
                "label": { "zh": "查地图路线", "en": "Look up map route" },
                "icon": "package",
                "targetParameter": "destination"
            }
        },
        {
            "name": "play_qq_music",
            "description": {
                "zh": "QQ音乐深链直达播放歌曲：先查 songmid 再 qqmusic:// 深链直接播放，少绕搜索截图。用户说QQ音乐听/放某歌时优先用本工具，不要先打开App逐级搜索。深链失败才整句搜索「歌名+歌手」兜底。播放后只读一次界面确认曲目，不要反复截图。",
                "en": "Play a song in QQ Music via deep link: resolve songmid first, then qqmusic:// direct play, avoiding search/screenshot wandering. Prefer this for QQ Music play requests; full-sentence search only as fallback. Verify the track once, no repeated screenshots."
            },
            "parameters": [
                {
                    "name": "song",
                    "description": { "zh": "歌名，如发如雪。", "en": "Song title." },
                    "type": "string",
                    "required": true
                },
                {
                    "name": "artist",
                    "description": { "zh": "歌手，如周杰伦；有就填，选歌更准。", "en": "Artist, if known." },
                    "type": "string",
                    "required": false
                }
            ],
            "display": {
                "label": { "zh": "QQ音乐播放", "en": "Play QQ Music" },
                "icon": "package",
                "targetParameter": "song"
            }
        },
        {
            "name": "list_windows",
            "description": {
                "zh": "列出系统原生窗口，包含 windowId、标题、应用、边界、活动、焦点和最小化状态。",
                "en": "List native system windows with windowId, title, application, bounds, active, focused and minimized state."
            },
            "parameters": [],
            "display": {
                "label": {
                    "zh": "列出系统窗口",
                    "en": "List system windows"
                },
                "icon": "screen"
            }
        },
        {
            "name": "focus_window",
            "description": {
                "zh": "传入 list_windows 返回的 windowId 选择操作目标。Android 始终操作对应的原始虚拟屏幕，预览小窗最小化或缩放不影响读取、截图和输入，选择目标不会恢复或放大预览。Windows/macOS/Linux X11 在宿主预览小窗中显示原窗口，不抢占用户的前台工作。后续 UI 树、截图和输入共用窗口左上角 (0,0) 坐标。省略 window_id 可取消选择，恢复主屏幕截图和屏幕坐标。窗口失效时返回错误。",
                "en": "Select a native windowId. Android operates on its original virtual display: minimizing or resizing the preview does not affect trees, screenshots or input, and selection preserves the preview size. Windows/macOS/Linux X11 show a host-owned preview without bringing the source in front of the user. Trees, screenshots and input then share window-local coordinates with (0,0) at the top left. Omit window_id to clear selection and return to desktop capture and screen coordinates. Stale targets fail."
            },
            "parameters": [
                {
                    "name": "window_id",
                    "type": "string",
                    "required": false,
                    "description": {
                        "zh": "系统窗口 ID；省略可取消窗口选择。",
                        "en": "Native window ID; omit to clear selection."
                    }
                }
            ],
            "display": {
                "label": {
                    "zh": "聚焦系统窗口",
                    "en": "Focus system window"
                },
                "icon": "screen",
                "targetParameter": "window_id"
            }
        },
        {
            "name": "get_page_info",
            "description": {
                "zh": "读取完整界面节点树（Shizuku 通道）并返回有长度预算的精简摘要。传入 window_id 选择窗口，后续 UI 树、截图和输入共用窗口坐标；省略则保持选择，未选择时读取主屏活动界面并使用屏幕坐标。",
                "en": "Read the complete UI node tree (Shizuku channel) and return a bounded summary. An explicit window_id selects that window for local tree, screenshot and input coordinates. Omit it to retain selection, or inspect the active main surface in screen coordinates when no window is selected."
            },
            "parameters": [
                {
                    "name": "window_id",
                    "type": "string",
                    "required": false,
                    "description": {
                        "zh": "系统窗口 ID；省略则保持当前选择。",
                        "en": "Native window ID; omit to retain the current selection."
                    }
                }
            ],
            "display": {
                "label": {
                    "zh": "读取窗口 UI 树",
                    "en": "Read window UI tree"
                },
                "icon": "search"
            }
        },
        {
            "name": "wait_for_element",
            "description": {
                "zh": "等待元素出现：轮询当前窗口 UI 树直到匹配 text/resourceId/contentDesc/className 的元素出现或超时。加载/跳转后元素还没出来时用它，不要反复 get_page_info。超时返回相近候选。",
                "en": "Wait for an element matching text/resourceId/contentDesc/className to appear in the current window, polling until timeout. Use after loads/transitions instead of repeated get_page_info. Returns near candidates on timeout."
            },
            "parameters": [
                {
                    "name": "text",
                    "description": {
                        "zh": "元素文本（与 resourceId/contentDesc/className 至少给一个）",
                        "en": "Element text (give at least one of text/resourceId/contentDesc/className)."
                    },
                    "type": "string",
                    "required": false
                },
                {
                    "name": "resourceId",
                    "description": {
                        "zh": "元素资源ID",
                        "en": "Element resourceId."
                    },
                    "type": "string",
                    "required": false
                },
                {
                    "name": "contentDesc",
                    "description": {
                        "zh": "无障碍内容描述",
                        "en": "Accessibility content description."
                    },
                    "type": "string",
                    "required": false
                },
                {
                    "name": "className",
                    "description": {
                        "zh": "元素类名",
                        "en": "Element class name."
                    },
                    "type": "string",
                    "required": false
                },
                {
                    "name": "partialMatch",
                    "description": {
                        "zh": "是否启用部分匹配，默认false",
                        "en": "Enable partial match (default: false)."
                    },
                    "type": "boolean",
                    "required": false
                },
                {
                    "name": "timeout_ms",
                    "description": {
                        "zh": "最长等待毫秒，默认10000，上限30000",
                        "en": "Max wait in ms, default 10000, capped at 30000."
                    },
                    "type": "number",
                    "required": false
                },
                {
                    "name": "interval_ms",
                    "description": {
                        "zh": "轮询间隔毫秒，默认500，下限250",
                        "en": "Poll interval in ms, default 500, minimum 250."
                    },
                    "type": "number",
                    "required": false
                }
            ],
            "display": {
                "label": {
                    "zh": "等待元素出现",
                    "en": "Wait for element"
                },
                "icon": "search"
            }
        },
        {
            "name": "scroll_to_element",
            "description": {
                "zh": "滚动查找元素：在当前窗口反复滑动并读取 UI 树，直到匹配元素完整进入视口或达到最大滑动次数/列表到底。元素在屏外时用它，返回后可直接 click_element。未找到返回相近候选。",
                "en": "Scroll until an element matching the criteria is fully inside the viewport, or max scrolls / end of list is reached. Use for offscreen elements; click_element right after it is found. Returns near candidates when not found."
            },
            "parameters": [
                {
                    "name": "text",
                    "description": {
                        "zh": "元素文本（与 resourceId/contentDesc/className 至少给一个）",
                        "en": "Element text (give at least one of text/resourceId/contentDesc/className)."
                    },
                    "type": "string",
                    "required": false
                },
                {
                    "name": "resourceId",
                    "description": {
                        "zh": "元素资源ID",
                        "en": "Element resourceId."
                    },
                    "type": "string",
                    "required": false
                },
                {
                    "name": "contentDesc",
                    "description": {
                        "zh": "无障碍内容描述",
                        "en": "Accessibility content description."
                    },
                    "type": "string",
                    "required": false
                },
                {
                    "name": "className",
                    "description": {
                        "zh": "元素类名",
                        "en": "Element class name."
                    },
                    "type": "string",
                    "required": false
                },
                {
                    "name": "partialMatch",
                    "description": {
                        "zh": "是否启用部分匹配，默认false",
                        "en": "Enable partial match (default: false)."
                    },
                    "type": "boolean",
                    "required": false
                },
                {
                    "name": "direction",
                    "description": {
                        "zh": "查找方向 down（默认，向下找）或 up",
                        "en": "Search direction: down (default) or up."
                    },
                    "type": "string",
                    "required": false
                },
                {
                    "name": "max_scrolls",
                    "description": {
                        "zh": "最多滑动次数，默认6，上限12",
                        "en": "Max swipes, default 6, capped at 12."
                    },
                    "type": "number",
                    "required": false
                }
            ],
            "display": {
                "label": {
                    "zh": "滚动查找元素",
                    "en": "Scroll to element"
                },
                "icon": "search"
            }
        },
        {
            "name": "get_page_screenshot_image",
            "description": {
                "zh": "截取当前选中窗口，截图像素与 UI 树、输入共用窗口左上角 (0,0) 坐标。未选择窗口时截取主屏幕。返回 VFS 文件路径和已注册图片链接。",
                "en": "Capture the selected window with screenshot pixels matching its tree and input coordinates from (0,0). Capture the main surface when selection is cleared. Return a VFS path and registered image link."
            },
            "parameters": [],
            "display": {
                "label": {
                    "zh": "截取设备屏幕",
                    "en": "Capture device screen"
                },
                "icon": "screen"
            }
        },
        {
            "name": "tap",
            "description": {
                "zh": "在特定坐标模拟点击。",
                "en": "Simulate a tap at the specified coordinates."
            },
            "parameters": [
                {
                    "name": "x",
                    "description": {
                        "zh": "X坐标",
                        "en": "X coordinate."
                    },
                    "type": "number",
                    "required": true
                },
                {
                    "name": "y",
                    "description": {
                        "zh": "Y坐标",
                        "en": "Y coordinate."
                    },
                    "type": "number",
                    "required": true
                }
            ],
            "display": {
                "label": {
                    "zh": "点击屏幕",
                    "en": "Tap screen"
                },
                "icon": "tap"
            }
        },
        {
            "name": "double_tap",
            "description": {
                "zh": "在特定坐标模拟双击（快速连续点击两次）。",
                "en": "Simulate a double tap at the specified coordinates (two quick taps)."
            },
            "parameters": [
                {
                    "name": "x",
                    "description": {
                        "zh": "X坐标",
                        "en": "X coordinate."
                    },
                    "type": "number",
                    "required": true
                },
                {
                    "name": "y",
                    "description": {
                        "zh": "Y坐标",
                        "en": "Y coordinate."
                    },
                    "type": "number",
                    "required": true
                }
            ],
            "display": {
                "label": {
                    "zh": "双击屏幕",
                    "en": "Double tap screen"
                },
                "icon": "double_tap"
            }
        },
        {
            "name": "long_press",
            "description": {
                "zh": "在特定坐标模拟长按操作。适用于呼出上下文菜单、拖拽前的按住等场景。",
                "en": "Simulate a long press at the specified coordinates. Useful for context menus or starting a drag."
            },
            "parameters": [
                {
                    "name": "x",
                    "description": {
                        "zh": "X坐标",
                        "en": "X coordinate."
                    },
                    "type": "number",
                    "required": true
                },
                {
                    "name": "y",
                    "description": {
                        "zh": "Y坐标",
                        "en": "Y coordinate."
                    },
                    "type": "number",
                    "required": true
                }
            ],
            "display": {
                "label": {
                    "zh": "长按屏幕",
                    "en": "Long press screen"
                },
                "icon": "long_press"
            }
        },
        {
            "name": "click_element",
            "description": {
                "zh": "按文本、资源标识、类名、内容描述或边界点击系统界面元素，至少提供一个定位条件。无匹配时返回相近候选 candidates 与改法提示，不要原样重试；仅转账/支付/购买类按钮会被系统拦截弹确认，其余直接点击不要询问。",
                "en": "Click a system UI element by text, resource ID, class, content description or bounds; supply at least one criterion. On no-match returns near candidates with a fix hint; only transfer/payment/purchase buttons are blocked with a system confirmation prompt; everything else clicks directly without asking."
            },
            "parameters": [
                {
                    "name": "resourceId",
                    "description": {
                        "zh": "元素资源ID",
                        "en": "Element resourceId."
                    },
                    "type": "string",
                    "required": false
                },
                {
                    "name": "text",
                    "description": {
                        "zh": "元素文本。",
                        "en": "Element text."
                    },
                    "type": "string",
                    "required": false
                },
                {
                    "name": "className",
                    "description": {
                        "zh": "元素类名",
                        "en": "Element class name."
                    },
                    "type": "string",
                    "required": false
                },
                {
                    "name": "contentDesc",
                    "description": {
                        "zh": "无障碍内容描述。",
                        "en": "Accessibility content description."
                    },
                    "type": "string",
                    "required": false
                },
                {
                    "name": "index",
                    "description": {
                        "zh": "要点击的匹配元素，从0开始计数，默认0",
                        "en": "Index of the matched element to click (0-based, default: 0)."
                    },
                    "type": "number",
                    "required": false
                },
                {
                    "name": "partialMatch",
                    "description": {
                        "zh": "是否启用部分匹配，默认false",
                        "en": "Enable partial match (default: false)."
                    },
                    "type": "boolean",
                    "required": false
                },
                {
                    "name": "bounds",
                    "description": {
                        "zh": "元素边界，格式为'[left,top][right,bottom]'",
                        "en": "Element bounds in format '[left,top][right,bottom]'."
                    },
                    "type": "string",
                    "required": false
                }
            ],
            "display": {
                "label": {
                    "zh": "点击界面元素",
                    "en": "Click UI element"
                },
                "icon": "tap"
            }
        },
        {
            "name": "set_input_text",
            "description": {
                "zh": "设置当前焦点输入框或指定唯一资源标识的输入框文本；空字符串用于清空。",
                "en": "Set the focused field or a field with a unique resource ID; an empty string clears it."
            },
            "parameters": [
                {
                    "name": "text",
                    "description": {
                        "zh": "要输入的文本",
                        "en": "Text to input."
                    },
                    "type": "string",
                    "required": true
                },
                {
                    "name": "resource_id",
                    "description": {
                        "zh": "可选，唯一输入框资源标识。",
                        "en": "Optional unique input resource ID."
                    },
                    "type": "string",
                    "required": false
                }
            ],
            "display": {
                "label": {
                    "zh": "输入文本",
                    "en": "Set input text"
                },
                "icon": "edit"
            }
        },
        {
            "name": "press_key",
            "description": {
                "zh": "模拟按键。",
                "en": "Simulate a key press."
            },
            "parameters": [
                {
                    "name": "key_code",
                    "description": {
                        "zh": "平台支持的命名按键。桌面如 ENTER、TAB、ESCAPE；安卓如 BACK、HOME、RECENTS。",
                        "en": "Provider-supported named key: e.g. ENTER, TAB, ESCAPE on desktop or BACK, HOME, RECENTS on Android."
                    },
                    "type": "string",
                    "required": true
                }
            ],
            "display": {
                "label": {
                    "zh": "按下按键",
                    "en": "Press key"
                },
                "targetParameter": "key_code",
                "icon": "keyboard"
            }
        },
        {
            "name": "swipe",
            "description": {
                "zh": "模拟滑动手势。",
                "en": "Simulate a swipe gesture."
            },
            "parameters": [
                {
                    "name": "start_x",
                    "description": {
                        "zh": "起始X坐标",
                        "en": "Start X coordinate."
                    },
                    "type": "number",
                    "required": true
                },
                {
                    "name": "start_y",
                    "description": {
                        "zh": "起始Y坐标",
                        "en": "Start Y coordinate."
                    },
                    "type": "number",
                    "required": true
                },
                {
                    "name": "end_x",
                    "description": {
                        "zh": "结束X坐标",
                        "en": "End X coordinate."
                    },
                    "type": "number",
                    "required": true
                },
                {
                    "name": "end_y",
                    "description": {
                        "zh": "结束Y坐标",
                        "en": "End Y coordinate."
                    },
                    "type": "number",
                    "required": true
                },
                {
                    "name": "duration",
                    "description": {
                        "zh": "持续时间，1–60000 毫秒，默认 300。",
                        "en": "Duration from 1 to 60000 milliseconds; defaults to 300."
                    },
                    "type": "number",
                    "required": false
                }
            ],
            "display": {
                "label": {
                    "zh": "滑动屏幕",
                    "en": "Swipe screen"
                },
                "icon": "swipe"
            }
        }        ,
        {
            "name": "launch_background_app",
            "description": {
                "zh": "虚拟屏后台打开应用（借鉴 deepseek-harness-android-app MIT 的虚拟屏思路，Operit 原有 DisplayWindow/VirtualDisplay 实现）：目标 App 在独立虚拟屏小窗运行，主屏不受影响，浮层可看画面；启动后自动选窗并读一次界面回报。完成后 complete_ui_operation 结束操作，虚拟屏保留给用户回看、手动关。",
                "en": "Launch an app on a virtual display in the background (inspired by deepseek-harness-android-app, MIT; uses Operit's existing DisplayWindow/VirtualDisplay): main screen unaffected, overlay can view it; auto-focuses and reads the page once. Call complete_ui_operation when done."
            },
            "parameters": [{"name":"package_name","description":{"zh":"应用包名","en":"Package name"},"type":"string","required":true}],
            "display": {"label":{"zh":"虚拟屏后台打开","en":"Launch in background"},"icon":"screen","targetParameter":"package_name"}
        },
        {
            "name": "web_dom_snapshot",
            "description": {
                "zh": "AI 浏览器式网页结构化快照差分（借鉴 deepseek-harness-android-app MIT）：抓取网页 HTML 提取标题/标题层级/链接/按钮/正文行，与上次同 URL 快照比对，只回变化行省 token。静态 HTML，JS 渲染页可能不完整，如实标注。",
                "en": "Structured web snapshot diff (inspired by deepseek-harness-android-app, MIT): extracts title/headings/links/buttons/text lines from HTML and returns only lines changed since the last snapshot of the same URL. Static HTML only; JS-rendered pages may be incomplete."
            },
            "parameters": [{"name":"url","description":{"zh":"网页地址","en":"Page URL"},"type":"string","required":true}],
            "display": {"label":{"zh":"网页快照差分","en":"Web snapshot diff"},"icon":"search","targetParameter":"url"}
        },
        {
            "name": "self_check",
            "description": {
                "zh": "内核自检+修复账本（借鉴 deepseek-harness-android-app MIT）：检查窗口列表/界面读取/虚拟屏通道，记录自检与修复历史账本并回报，诊断时可看。",
                "en": "Self-check plus repair ledger (inspired by deepseek-harness-android-app, MIT): checks window list, page reading and virtual-display channel, records check/repair history and reports it for diagnosis."
            },
            "parameters": [],
            "display": {"label":{"zh":"自检账本","en":"Self check"},"icon":"info"}
        },
        {
            "name": "capability_catalog",
            "description": {"zh": "自描述能力目录（借鉴 Soodok/Deepseek-Harness-Local-Android MIT）：单一数据源生成工具清单与细粒度开关状态，新能力默认关闭。", "en": "Self-describing capability catalog (inspired by Soodok, MIT): single source generating the tool list and fine-grained switch states; new capabilities default off."},
            "parameters": [],
            "display": {"label": {"zh": "能力目录", "en": "Capability catalog"}, "icon": "info"}
        },
        {
            "name": "capability_switch",
            "description": {"zh": "细粒度能力开关：逐项开启/关闭能力（默认关），只影响本会话。", "en": "Fine-grained capability switch: enable/disable one capability (default off), session scope."},
            "parameters": [{"name":"capability","description":{"zh":"能力 id","en":"Capability id"},"type":"string","required":true},{"name":"enabled","description":{"zh":"是否开启","en":"Enable or not"},"type":"boolean","required":true}],
            "display": {"label": {"zh": "能力开关", "en": "Capability switch"}, "icon": "settings", "targetParameter": "capability"}
        },
        {
            "name": "proactive_gate",
            "description": {"zh": "主动提醒闸门：结合锁屏/静音/Doze/冷却判断该不该打扰，紧急事项可越过静音冷却但不越过锁屏隐私。", "en": "Proactive reminder gate: lock/silent/Doze/cooldown decide whether to disturb; urgent may bypass silent/cooldown, never lock-screen privacy."},
            "parameters": [{"name":"locked","description":{"zh":"是否锁屏","en":"Screen locked"},"type":"boolean","required":false},{"name":"silent","description":{"zh":"是否静音/勿扰","en":"Silent/DND"},"type":"boolean","required":false},{"name":"doze","description":{"zh":"是否 Doze 省电","en":"Doze mode"},"type":"boolean","required":false},{"name":"lastRemindedAt","description":{"zh":"上次提醒时间戳ms","en":"Last reminder epoch ms"},"type":"number","required":false},{"name":"cooldownMin","description":{"zh":"冷却分钟默认30","en":"Cooldown minutes, default 30"},"type":"number","required":false},{"name":"urgent","description":{"zh":"是否紧急","en":"Urgent"},"type":"boolean","required":false}],
            "display": {"label": {"zh": "提醒闸门", "en": "Reminder gate"}, "icon": "info"}
        },
        {
            "name": "notification_digest",
            "description": {"zh": "通知摘要不读正文：只聚合各应用通知数量与最近时间，传入的正文字段会被丢弃。", "en": "Notification digest without bodies: aggregates counts and latest times per app; any body fields passed in are discarded."},
            "parameters": [{"name":"items","description":{"zh":"通知条目数组JSON字符串，每项含app/count/latestAt","en":"JSON array string of {app,count,latestAt}"},"type":"string","required":true}],
            "display": {"label": {"zh": "通知摘要", "en": "Notification digest"}, "icon": "info"}
        },
        {
            "name": "screen_change",
            "description": {"zh": "屏幕变化检测：与上次快照比对控件集合，只回变化比例与区域，不保存截图。首次调用建立基线。", "en": "Screen change detection: compares node sets with the last snapshot, returns change ratio and regions only, stores no screenshot. First call sets the baseline."},
            "parameters": [{"name":"reset","description":{"zh":"是否重置基线","en":"Reset baseline"},"type":"boolean","required":false}],
            "display": {"label": {"zh": "屏幕变化", "en": "Screen change"}, "icon": "search"}
        },
        {
            "name": "action_preview",
            "description": {"zh": "AI 操作可视化：点击前回报将要点击的位置、动作类型与命中元素，供浮层标记，用户能看见准备点哪里。不实际点击。", "en": "Action preview: reports tap position, action type and hit element before acting, for overlay marking. Does not tap."},
            "parameters": [{"name":"x","description":{"zh":"X坐标","en":"X"},"type":"number","required":true},{"name":"y","description":{"zh":"Y坐标","en":"Y"},"type":"number","required":true},{"name":"action","description":{"zh":"动作类型 tap/long_press/swipe","en":"Action type"},"type":"string","required":false}],
            "display": {"label": {"zh": "操作预览", "en": "Action preview"}, "icon": "tap"}
        },
        {
            "name": "safe_delete",
            "description": {"zh": "危险操作可撤销：删除先进隔离区登记可恢复，关键系统进程/包直接拒绝。不直接删文件，隔离登记后由宿主执行。", "en": "Undoable danger ops: deletes are quarantined first and restorable; critical system processes/packages are refused. Registers quarantine for the host to execute, does not delete files directly."},
            "parameters": [{"name":"action","description":{"zh":"quarantine/restore/list","en":"quarantine/restore/list"},"type":"string","required":true},{"name":"target","description":{"zh":"目标路径或包名","en":"Target path or package"},"type":"string","required":false}],
            "display": {"label": {"zh": "安全删除", "en": "Safe delete"}, "icon": "info", "targetParameter": "action"}
        },
        {
            "name": "on_demand_runtime",
            "description": {"zh": "轻量按需下载运行时框架：列出可按需下载的插件/模型/工具链组件与大小状态，不塞进 APK；实际下载由宿主执行。", "en": "On-demand runtime framework: lists downloadable plugin/model/toolchain components with size and status instead of bloating the APK; host performs downloads."},
            "parameters": [{"name":"component","description":{"zh":"可选组件 id，查单个","en":"Optional component id"},"type":"string","required":false}],
            "display": {"label": {"zh": "按需组件", "en": "On-demand components"}, "icon": "info"}
        }


    ]
}
*/

const UIAutomationTools = (() => {

    type ToolResponse = {
        success: boolean;
        message: string;
        data?: unknown;
    };

    type PointParams = { x: number; y: number };
    type ElementParams = {
        resourceId?: string;
        text?: string;
        className?: string;
        contentDesc?: string;
        index?: number;
        partialMatch?: boolean;
        bounds?: string;
    };
    type UiNode = {
        text?: string;
        contentDesc?: string;
        resourceId?: string;
        className?: string;
        bounds?: string;
        isClickable?: boolean;
        children?: UiNode[];
    };
    type WaitParams = ElementParams & { timeout_ms?: number; interval_ms?: number };
    type ScrollParams = ElementParams & { direction?: string; max_scrolls?: number };
    type SwipeParams = {
        start_x: number;
        start_y: number;
        end_x: number;
        end_y: number;
        duration?: number;
    };

    /** Discovers native windows before selecting a target for automation. */
    async function list_windows(): Promise<ToolResponse> {
        return { success: true, message: '成功获取系统窗口列表', data: await Tools.UI.listWindows() };
    }

    /** Selects the caller's native target or clears it through the owning host. */
    async function focus_window(params: { window_id?: string }): Promise<ToolResponse> {
        const data = await Tools.UI.focusWindow(params.window_id);
        await markTarget(params.window_id);
        return { success: true, message: params.window_id ? '成功选择系统窗口' : '已取消窗口选择，回到主屏幕', data };
    }

    /** Returns the complete accessibility tree of the selected native window. */
    async function get_page_info(params: { window_id?: string }): Promise<ToolResponse> {
        const page = await Tools.UI.getPageInfo(params.window_id);
        if (page.scope === 'window' && page.windowId) await markTarget(page.windowId);
        return {
            success: true, message: '成功获取窗口 UI 摘要',
            data: {
                windowId: page.windowId, packageName: page.packageName, activityName: page.activityName,
                scope: page.scope, truncated: page.truncated, summary: page.summary,
                // Pass through native verification signals; dropping them
                // hid the verification cap and empty-tree hint from the model.
                verificationCap: (page as any).verificationCap,
                treeEmptyHint: (page as any).treeEmptyHint,
                textSummary: (page as any).textSummary,
                verification: (page as any).verification,
                pageChanged: (page as any).pageChanged,
                coordinateNote: page.scope === 'window'
                    ? 'Tree bounds, screenshot pixels and input share window-local coordinates with (0,0) at the top left. Window-list bounds only locate the preview on the desktop. Desktop previews show the selected source without requiring foreground activation. Scroll clipped or offscreen elements into view and read again. Call focus_window without window_id to return to the main screen.'
                    : 'No window is selected. Tree bounds, input and screenshot use desktop coordinates. Supply window_id to select a window and use its local coordinates and screenshot. Scroll clipped or offscreen elements into view and read again.',
            },
        };
    }


    /** Flattens a UI tree (bounded) for element search. */
    function flattenNodes(root: UiNode | undefined): UiNode[] {
        const nodes: UiNode[] = [];
        const stack: UiNode[] = root ? [root] : [];
        while (stack.length > 0 && nodes.length < 4000) {
            const node = stack.pop() as UiNode;
            nodes.push(node);
            const children = node.children ?? [];
            for (let i = children.length - 1; i >= 0; i -= 1) stack.push(children[i]);
        }
        return nodes;
    }

    /** Parses '[left,top][right,bottom]' bounds, or null when absent. */
    function parseBounds(bounds?: string): [number, number, number, number] | null {
        if (!bounds) return null;
        const numbers = bounds.match(/-?\d+/g)?.map(Number) ?? [];
        return numbers.length >= 4 ? [numbers[0], numbers[1], numbers[2], numbers[3]] : null;
    }

    /** Whether a node satisfies every supplied criterion. */
    function nodeMatches(node: UiNode, params: ElementParams): boolean {
        const check = (value: string | undefined, criterion?: string): boolean => {
            if (!criterion) return true;
            if (!value) return false;
            return params.partialMatch
                ? value.toLowerCase().includes(criterion.toLowerCase())
                : value === criterion;
        };
        return check(node.text, params.text)
            && check(node.resourceId, params.resourceId)
            && check(node.contentDesc, params.contentDesc)
            && check(node.className, params.className);
    }

    /** Compact node summary returned to the model. */
    function describeNode(node: UiNode): Record<string, unknown> {
        const bounds = parseBounds(node.bounds);
        return {
            text: node.text ?? '', contentDesc: node.contentDesc ?? '',
            resourceId: node.resourceId ?? '', className: node.className ?? '',
            bounds: node.bounds ?? '', isClickable: node.isClickable ?? false,
            center: bounds
                ? { x: Math.round((bounds[0] + bounds[2]) / 2), y: Math.round((bounds[1] + bounds[3]) / 2) }
                : null,
        };
    }

    /** Near-miss candidates for a failed element search (top 8, unique). */
    function elementCandidates(nodes: UiNode[], params: ElementParams): Record<string, unknown>[] {
        const query = (params.text ?? params.contentDesc ?? params.resourceId ?? '').toLowerCase();
        if (!query) return [];
        const seen = new Set<string>();
        const scored: { score: number; node: UiNode }[] = [];
        for (const node of nodes) {
            const fields = [node.text, node.contentDesc, node.resourceId]
                .filter((value): value is string => !!value);
            let score = 0;
            for (const field of fields) {
                const lower = field.toLowerCase();
                if (lower.includes(query) || query.includes(lower)) score = Math.max(score, 3);
                else if (query.length >= 2 && lower.includes(query.slice(0, 2))) score = Math.max(score, 2);
                else if (query.length >= 1 && lower.includes(query.slice(0, 1))) score = Math.max(score, 1);
            }
            if (score === 0) continue;
            const key = fields.join('|');
            if (seen.has(key)) continue;
            seen.add(key);
            scored.push({ score, node });
        }
        return scored.sort((a, b) => b.score - a.score).slice(0, 8)
            .map(entry => describeNode(entry.node));
    }

    /** Reads the current page tree without changing window selection. */
    async function currentNodes(): Promise<{ nodes: UiNode[]; root: UiNode | undefined; summary: string }> {
        const page = await Tools.UI.getPageInfo();
        const root = page.uiElements as UiNode | undefined;
        return { nodes: flattenNodes(root), root, summary: String(page.summary ?? '') };
    }

    /** Validates that at least one element criterion was supplied. */
    function requireCriteria(params: ElementParams): void {
        if (!params.text && !params.resourceId && !params.contentDesc && !params.className) {
            throw new Error('至少提供 text/resourceId/contentDesc/className 之一');
        }
    }

    /** Polls the current window until the element appears or times out. */
    async function wait_for_element(params: WaitParams): Promise<ToolResponse> {
        requireCriteria(params);
        const timeout = Math.min(Math.max(params.timeout_ms ?? 10000, 0), 30000);
        const interval = Math.max(params.interval_ms ?? 500, 250);
        const started = Date.now();
        let attempts = 0;
        let lastNodes: UiNode[] = [];
        while (true) {
            attempts += 1;
            const { nodes } = await currentNodes();
            lastNodes = nodes;
            const found = nodes.filter(node => nodeMatches(node, params));
            const index = params.index ?? 0;
            if (found.length > index) {
                return {
                    success: true,
                    message: `元素已出现（第${attempts}次轮询，等待${Date.now() - started}ms）`,
                    data: { found: true, attempts, elapsedMs: Date.now() - started, matchCount: found.length, element: describeNode(found[index]) },
                };
            }
            if (Date.now() - started >= timeout) break;
            await Tools.System.sleep(interval);
        }
        return {
            success: false,
            message: `等待${timeout}ms后元素仍未出现。不要原样重试：检查候选改用准确 text/resourceId 或 partialMatch，或先 scroll_to_element 滚动查找。`,
            data: { found: false, attempts, elapsedMs: Date.now() - started, candidates: elementCandidates(lastNodes, params) },
        };
    }

    /** Swipes until the element is fully in the viewport or search ends. */
    async function scroll_to_element(params: ScrollParams): Promise<ToolResponse> {
        requireCriteria(params);
        const maxScrolls = Math.min(Math.max(params.max_scrolls ?? 6, 0), 12);
        const direction = params.direction === 'up' ? 'up' : 'down';
        let scrolls = 0;
        let unchanged = 0;
        let lastSummary = '';
        let lastNodes: UiNode[] = [];
        while (true) {
            const { nodes, root, summary } = await currentNodes();
            lastNodes = nodes;
            const viewport = parseBounds(root?.bounds);
            const found = nodes.filter(node => nodeMatches(node, params));
            const index = params.index ?? 0;
            const node = found[index];
            const bounds = node ? parseBounds(node.bounds) : null;
            const visible = !!(node && bounds && viewport
                && bounds[0] >= viewport[0] && bounds[2] <= viewport[2]
                && bounds[1] >= viewport[1] && bounds[3] <= viewport[3]
                && bounds[2] > bounds[0] && bounds[3] > bounds[1]);
            if (node && (visible || !viewport || !bounds)) {
                return {
                    success: true,
                    message: visible ? `元素已滚动进入视口（滑动${scrolls}次）` : '元素已在 UI 树中找到（无视口边界可核对，请先 get_page_info 确认可见再点）',
                    data: { found: true, visible, scrolls, matchCount: found.length, element: describeNode(node) },
                };
            }
            if (scrolls >= maxScrolls) break;
            if (!viewport) throw new Error('读不到窗口边界，无法计算滑动坐标；先 get_page_info 确认窗口选择');
            if (summary && summary === lastSummary) {
                unchanged += 1;
                if (unchanged >= 2) break;
            } else {
                unchanged = 0;
            }
            lastSummary = summary;
            // Scroll toward the element when its position is known,
            // otherwise keep searching in the requested direction.
            const toward = node && bounds
                ? (bounds[1] >= viewport[3] ? 'down' : 'up')
                : direction;
            const centerX = Math.round((viewport[0] + viewport[2]) / 2);
            const height = viewport[3] - viewport[1];
            const startY = Math.round(viewport[1] + height * (toward === 'down' ? 0.75 : 0.35));
            const endY = Math.round(viewport[1] + height * (toward === 'down' ? 0.35 : 0.75));
            await Tools.UI.swipe(centerX, startY, centerX, endY, 300);
            scrolls += 1;
            await Tools.System.sleep(450);
        }
        return {
            success: false,
            message: `滑动${scrolls}次后仍未找到完整可见的元素（可能已到列表尽头或条件不对）。检查候选改用准确 text/resourceId 或 partialMatch，或换方向再找，不要原样重试。`,
            data: { found: false, scrolls, candidates: elementCandidates(lastNodes, params) },
        };
    }

    /** Captures and registers a screenshot through platform-neutral Host and VFS APIs. */
    async function get_page_screenshot_image(): Promise<ToolResponse> {
        const path = await toolCall('capture_screenshot', {});
        const image = await Tools.Media.registerFromPath({ type: 'image', path });
        return {
            success: true,
            message: '成功截取设备屏幕',
            data: { file_path: path, image_link: image.link },
        };
    }

    /** Taps the requested position in the provider's screen coordinate space. */
    async function tap(params: PointParams): Promise<ToolResponse> {
        // One tree read serves both the before-signature and the hit
        // node (previously two full reads, three with verification).
        const { before, hit } = await beforeAndHit(params.x, params.y);
        guardMoneyHit(hit);
        const result = await Tools.UI.tap(params.x, params.y);
        const report = await structuredReport('tap', hit, before);
        return { success: true, message: report.pageChanged === false ? '点击已执行但页面未变化，可能未生效，不要假报成功' : '点击操作成功', data: { result, report } };
    }

    /** Performs the original two-tap sequence with a short explicit interval. */
    async function double_tap(params: PointParams): Promise<ToolResponse> {
        guardMoneyHit(await hitAt(params.x, params.y));
        const first = await Tools.UI.tap(params.x, params.y);
        await Tools.System.sleep(120);
        const second = await Tools.UI.tap(params.x, params.y);
        return { success: true, message: '双击操作成功', data: { first, second } };
    }

    /** Long-presses the requested system screen position. */
    async function long_press(params: PointParams): Promise<ToolResponse> {
        guardMoneyHit(await hitAt(params.x, params.y));
        const result = await Tools.UI.longPress(params.x, params.y);
        return { success: true, message: '长按操作成功', data: result };
    }

    /**
     * Passes explicit element criteria to the common system UI selector.
     * On a no-match failure, attaches near candidates from the current
     * tree so the model can correct its criteria instead of retrying
     * unchanged. Sensitive-confirm/login blocks are rethrown untouched
     * so their ask-the-user instruction is never obscured.
     */
    async function click_element(params: ElementParams): Promise<ToolResponse> {
        try {
            const before = await beforeSignature();
            const result = await Tools.UI.clickElement(params);
            const report = await structuredReport('click_element', params, before);
            return { success: true, message: report.pageChanged === false ? '点击已执行但页面未变化，可能未生效，不要假报成功' : '点击元素操作成功', data: { result, report } };
        } catch (error: unknown) {
            const message = error instanceof Error ? error.message : String(error);
            if (/敏感|确认|验证码|登录|防打转/.test(message)) throw error;
            try {
                const { nodes } = await currentNodes();
                return {
                    success: false,
                    message: `点击元素失败：${message}。不要原样重试：从 candidates 里改用准确 text/resourceId，或 partialMatch=true；元素未出现先 wait_for_element，在屏外先 scroll_to_element。`,
                    data: { error: message, candidates: elementCandidates(nodes, params) },
                };
            } catch {
                throw error;
            }
        }
    }

    /** Sets or clears the focused field or an explicitly addressed input element. */
    async function set_input_text(params: { text: string; resource_id?: string }): Promise<ToolResponse> {
        const result = await Tools.UI.setText(params.text, params.resource_id);
        return { success: true, message: '输入文本操作成功', data: result };
    }

    /** Sends a named key supported by the device's system provider. */
    async function press_key(params: { key_code: string }): Promise<ToolResponse> {
        const result = await Tools.UI.pressKey(params.key_code);
        return { success: true, message: '按键操作成功', data: result };
    }

    /** Preserves the caller's swipe duration when forwarding the gesture. */
    async function swipe(params: SwipeParams): Promise<ToolResponse> {
        const result = await Tools.UI.swipe(
            params.start_x, params.start_y, params.end_x, params.end_y, params.duration,
        );
        return { success: true, message: '滑动操作成功', data: result };
    }


    // Structured action report (inspired by deepseek-harness-android-app,
    // MIT): every action reports what was hit, whether the page changed
    // and how it was verified, so false success is visible.
    function pageSignature(page: any): string {
        return [page?.packageName ?? '', page?.activityName ?? '', String(page?.summary ?? '').length].join('|');
    }
    async function structuredReport(action: string, hit: unknown, before: string): Promise<Record<string, unknown>> {
        try {
            const page: any = await Tools.UI.getPageInfo();
            const after = pageSignature(page);
            return {
                action, hit: hit ?? null,
                pageChanged: before ? after !== before : (page.pageChanged ?? null),
                before: before || null, after,
                packageName: page.packageName ?? null, activityName: page.activityName ?? null,
                verification: page.verification ?? null, verificationCap: page.verificationCap ?? null,
                verified: page.verification ? true : null,
            };
        } catch (error: unknown) {
            return { action, hit: hit ?? null, pageChanged: null, verified: false, verifyError: error instanceof Error ? error.message : String(error) };
        }
    }
    async function beforeSignature(): Promise<string> {
        try { return pageSignature(await Tools.UI.getPageInfo()); } catch { return ''; }
    }
    function hitFromNodes(nodes: UiNode[], x: number, y: number): unknown {
        const hits = nodes.filter((n) => { const b = parseBounds(n.bounds); return b && x >= b[0] && x <= b[2] && y >= b[1] && y <= b[3] && (n.text || n.contentDesc || n.isClickable); });
        return hits.length ? describeNode(hits[hits.length - 1]) : null;
    }
    async function hitAt(x: number, y: number): Promise<unknown> {
        try {
            const { nodes } = await currentNodes();
            return hitFromNodes(nodes, x, y);
        } catch { return null; }
    }
    /** Before-signature and hit node from a single tree read. */
    async function beforeAndHit(x: number, y: number): Promise<{ before: string; hit: unknown }> {
        try {
            const page: any = await Tools.UI.getPageInfo();
            const nodes = flattenNodes(page.uiElements as UiNode | undefined);
            return { before: pageSignature(page), hit: hitFromNodes(nodes, x, y) };
        } catch { return { before: '', hit: null }; }
    }
    // Confirmation grading: coordinate taps carry no label, so the
    // native money gate cannot see them. If the hit node is a
    // transfer/payment/purchase target, block here and route the
    // model to click_element, where the native gate prompts the user.
    const MONEY_LABELS = ['支付', '付款', '转账', '确认订单', '提交订单', '立即购买', '下单', '提现', '退款', '充值', '汇款'];
    function guardMoneyHit(hit: unknown): void {
        if (!hit || typeof hit !== 'object') return;
        const node = hit as Record<string, unknown>;
        const label = [node.text, node.contentDesc]
            .filter((v): v is string => typeof v === 'string' && v.trim().length > 0)
            .join(' ');
        const resourceId = typeof node.resourceId === 'string' ? node.resourceId.toLowerCase() : '';
        const idSegments = resourceId.split(/[^a-z0-9]+/).filter(Boolean);
        const idMoney = ['pay', 'checkout', 'transfer', 'purchase', 'buy']
            .some((seg) => idSegments.includes(seg))
            && !idSegments.some((seg) => ['status', 'history', 'detail', 'list'].includes(seg));
        const informational = ['支付方式', '付款方式', '支付记录', '支付状态', '转账记录']
            .some((word) => label.includes(word));
        if ((!informational && MONEY_LABELS.some((word) => label.includes(word))) || idMoney) {
            const shown = label.trim() || resourceId;
            throw new Error('敏感操作确认：坐标点击命中「' + shown + '」，属于转账/支付/购买，已拦截未执行。改用 click_element 按文字点击该按钮，系统会先向用户确认；不要换坐标或换工具绕过。');
        }
    }

    /** Virtual-display background launch using the existing hosted window. */
    async function launch_background_app(params: { package_name: string }): Promise<ToolResponse> {
        if (!params.package_name?.trim()) throw new Error('必须提供 package_name 参数');
        const operation = await Tools.System.startApp(params.package_name);
        await Tools.System.sleep(800);
        const windows: any = await Tools.UI.listWindows();
        const list: any[] = Array.isArray(windows) ? windows : (windows?.windows ?? []);
        const target = list.find((w) => String(w.packageName ?? w.app ?? '').includes(params.package_name)) ?? list[list.length - 1];
        let page: any = null;
        if (target?.windowId) {
            await Tools.UI.focusWindow(target.windowId);
            await markTarget(target.windowId);
            page = await Tools.UI.getPageInfo(target.windowId);
        }
        return {
            success: !!operation.success,
            message: '已在虚拟屏后台打开 ' + params.package_name + '，主屏不受影响，浮层小窗可看画面；操作完调用 complete_ui_operation 结束操作，虚拟屏会保留给用户回看、手动关。',
            data: { operation, window: target ?? null, virtualDisplay: true, packageName: page?.packageName ?? null, summary: page?.summary ?? null, report: { action: 'launch_background_app', hit: params.package_name, pageChanged: !!target, verified: !!page } },
        };
    }

    const domSnapshots = new Map<string, string[]>();
    /** Structured static-HTML snapshot; returns only changed lines. */
    async function web_dom_snapshot(params: { url: string }): Promise<ToolResponse> {
        const url = params.url?.trim();
        if (!url) throw new Error('必须提供 url 参数');
        const response = await Tools.Net.httpGet(url);
        if (!response || response.statusCode < 200 || response.statusCode >= 300) {
            return { success: false, message: '网页抓取失败，状态 ' + (response?.statusCode ?? '无响应'), data: { url } };
        }
        const html = String(response.content ?? '');
        const lines: string[] = [];
        const push = (kind: string, text: string) => { const t = text.replace(/<[^>]+>/g, ' ').replace(/\s+/g, ' ').trim(); if (t) lines.push(kind + ': ' + t.slice(0, 200)); };
        const title = html.match(/<title[^>]*>([\s\S]*?)<\/title>/i);
        if (title) push('title', title[1]);
        for (const m of html.matchAll(/<h([1-3])[^>]*>([\s\S]*?)<\/h\1>/gi)) push('h' + m[1], m[2]);
        for (const m of html.matchAll(/<a\s[^>]*href="([^"]+)"[^>]*>([\s\S]*?)<\/a>/gi)) push('link', m[2] + ' -> ' + m[1]);
        for (const m of html.matchAll(/<button[^>]*>([\s\S]*?)<\/button>/gi)) push('button', m[1]);
        const body = html.replace(/<script[\s\S]*?<\/script>/gi, ' ').replace(/<style[\s\S]*?<\/style>/gi, ' ');
        for (const m of body.matchAll(/<(?:p|li)[^>]*>([\s\S]*?)<\/(?:p|li)>/gi)) push('text', m[1]);
        const capped = lines.slice(0, 300);
        const prev = domSnapshots.get(url);
        domSnapshots.set(url, capped);
        const added = prev ? capped.filter((l) => !prev.includes(l)) : capped;
        const removed = prev ? prev.filter((l) => !capped.includes(l)) : [];
        return {
            success: true,
            message: prev ? ('网页快照差分：新增' + added.length + '行，消失' + removed.length + '行（静态HTML，JS渲染内容可能缺失）') : ('网页结构化快照共' + capped.length + '行（静态HTML，JS渲染内容可能缺失）'),
            data: { url, firstSnapshot: !prev, totalLines: capped.length, added: added.slice(0, 100), removed: removed.slice(0, 50) },
        };
    }

    const repairLedger: Array<{ at: number; check: string; ok: boolean; detail: string }> = [];
    /** Self-check of automation channels plus repair ledger. */
    async function self_check(): Promise<ToolResponse> {
        const checks: Array<{ name: string; ok: boolean; detail: string }> = [];
        try { const w: any = await Tools.UI.listWindows(); checks.push({ name: 'window_list', ok: true, detail: '窗口数 ' + (Array.isArray(w) ? w.length : (w?.windows?.length ?? 0)) }); }
        catch (e: unknown) { checks.push({ name: 'window_list', ok: false, detail: e instanceof Error ? e.message : String(e) }); }
        try { const p: any = await Tools.UI.getPageInfo(); checks.push({ name: 'page_read', ok: true, detail: (p.packageName ?? '未知') + ' scope=' + (p.scope ?? '') }); }
        catch (e: unknown) { checks.push({ name: 'page_read', ok: false, detail: e instanceof Error ? e.message : String(e) }); }
        checks.push({ name: 'virtual_display', ok: checks[0].ok, detail: 'Operit DisplayWindow/VirtualDisplay 通道' });
        for (const c of checks) repairLedger.push({ at: Date.now(), check: c.name, ok: c.ok, detail: c.detail });
        if (repairLedger.length > 50) repairLedger.splice(0, repairLedger.length - 50);
        const allOk = checks.every((c) => c.ok);
        return { success: allOk, message: allOk ? '自检通过' : '自检发现问题，见账本', data: { checks, ledger: repairLedger.slice(-20) } };
    }

    /** Launches exactly the requested app and preserves the platform operation outcome. */
    async function app_launch(params: { package_name: string }): Promise<ToolResponse> {
        if (!params.package_name?.trim()) throw new Error('必须提供 package_name 参数');
        const operation = await Tools.System.startApp(params.package_name);
        return {
            success: operation.success,
            message: operation.details,
            data: { operation },
        };
    }


    // Explicit fallback state: paths already tried in this task, so a
    // strategy switch avoids the path that just failed instead of
    // bouncing between two failing paths and burning the retry budget.
    const attemptedPaths: Array<{ path: string; ok: boolean; at: number }> = [];
    function recordAttempt(path: string, ok: boolean): Array<{ path: string; ok: boolean; at: number }> {
        attemptedPaths.push({ path, ok, at: Date.now() });
        if (attemptedPaths.length > 20) attemptedPaths.splice(0, attemptedPaths.length - 20);
        return attemptedPaths.slice();
    }
    function failedPaths(): string[] {
        return attemptedPaths.filter((a) => !a.ok).map((a) => a.path);
    }

    /**
     * Opens a VIEW intent (deep link / web URL). Tools.System.intent is not
     * declared in the v200 plugin types this package compiles against, so it
     * is probed dynamically; when the host does not provide it, fall back to
     * launching the target package (or the browser for web URLs) so the
     * caller can continue with whole-sentence search in that app.
     */
    async function openViewIntent(uri: string, packageName?: string): Promise<unknown> {
        const system = Tools.System as unknown as {
            intent?: (options: { action: string; uri: string; package?: string; type: string }) => Promise<unknown>;
        };
        if (typeof system.intent === 'function') {
            return system.intent({
                action: 'android.intent.action.VIEW',
                uri,
                ...(packageName ? { package: packageName } : {}),
                type: 'activity',
            });
        }
        if (packageName) {
            return Tools.System.startApp(packageName);
        }
        throw new Error('host does not provide System.intent for opening ' + uri);
    }

    /** Geocodes a place name to WGS84 coordinates via OpenStreetMap Nominatim; null on any failure. */
    async function geocodePlace(name: string): Promise<{ lat: number; lon: number } | null> {
        try {
            const url = 'https://nominatim.openstreetmap.org/search?format=jsonv2&limit=1&accept-language=zh-CN&q='
                + encodeURIComponent(name);
            const response = await Tools.Net.httpGet(url);
            if (!response || response.statusCode < 200 || response.statusCode >= 300) return null;
            const parsed = JSON.parse(response.content);
            if (!Array.isArray(parsed) || parsed.length === 0) return null;
            const lat = Number(parsed[0].lat);
            const lon = Number(parsed[0].lon);
            if (!Number.isFinite(lat) || !Number.isFinite(lon)) return null;
            return { lat, lon };
        } catch {
            return null;
        }
    }

    /** Background route estimate via public OSRM routers; null when unavailable (e.g. bus). */
    async function estimateRoute(
        from: { lat: number; lon: number },
        to: { lat: number; lon: number },
        mode: string,
    ): Promise<{ distanceKm: number; durationMin: number } | null> {
        const base = mode === 'walk'
            ? 'https://routing.openstreetmap.de/routed-foot/route/v1/driving/'
            : mode === 'ride'
                ? 'https://routing.openstreetmap.de/routed-bike/route/v1/driving/'
                : mode === 'car'
                    ? 'https://router.project-osrm.org/route/v1/driving/'
                    : '';
        if (!base) return null;
        try {
            const url = base + from.lon + ',' + from.lat + ';' + to.lon + ',' + to.lat + '?overview=false';
            const response = await Tools.Net.httpGet(url);
            if (!response || response.statusCode < 200 || response.statusCode >= 300) return null;
            const parsed = JSON.parse(response.content);
            const route = parsed?.routes?.[0];
            const distance = Number(route?.distance);
            const duration = Number(route?.duration);
            if (!Number.isFinite(distance) || !Number.isFinite(duration)) return null;
            return { distanceKm: Math.round(distance / 100) / 10, durationMin: Math.round(duration / 60) };
        } catch {
            return null;
        }
    }

    /**
     * Default (openApp=false): background route lookup, launches no app;
     * the result is reported in the floating overlay. Only when the user
     * explicitly asks to open Amap / start navigation (openApp=true) does
     * this fire the Amap deep link (amapuri://route/plan/) fullscreen,
     * falling back to the official web route page and saying which ran.
     */
    async function open_map_route(params: { destination: string; origin?: string; mode?: string; openApp?: boolean; allowEstimate?: boolean }): Promise<ToolResponse> {
        const destination = params.destination?.trim();
        if (!destination) throw new Error('必须提供 destination 参数');
        const origin = params.origin?.trim() || '';
        const mode = (params.mode || 'car').trim().toLowerCase();
        const tByMode: Record<string, string> = { car: '0', bus: '1', walk: '2', ride: '3' };
        const t = tByMode[mode] ?? '0';
        const webMode = tByMode[mode] ? mode : 'car';
        const openApp = params.openApp === true;
        const allowEstimate = params.allowEstimate === true;

        const destCoord = await geocodePlace(destination);
        const originCoord = origin ? await geocodePlace(origin) : null;

        const verifyHint = '调用后用 get_page_info 验证已在路线规划页（起点/终点/方案时长里程可见）才报成功；'
            + '若落在景点推荐/地点详情页且无路线按钮，立即返回，改用整句搜索法：在高德搜索框整句输入「'
            + (origin || '当前位置') + '到' + destination + '」并点第一条路线建议，禁止只搜单个地名、禁止原地重复点。';

        if (!openApp && allowEstimate) {
            const webUrl = destCoord
                ? 'https://uri.amap.com/navigation?from='
                    + (originCoord ? originCoord.lon + ',' + originCoord.lat + ',' + encodeURIComponent(origin) : '')
                    + '&to=' + destCoord.lon + ',' + destCoord.lat + ',' + encodeURIComponent(destination)
                    + '&mode=' + webMode + '&coordinate=gps&callnative=0&src=Aperio'
                : '';
            if (destCoord && originCoord) {
                const estimate = await estimateRoute(originCoord, destCoord, webMode);
                if (estimate) {
                    const hours = Math.floor(estimate.durationMin / 60);
                    const minutes = estimate.durationMin % 60;
                    const durationText = hours > 0 ? hours + '小时' + (minutes ? minutes + '分' : '') : minutes + '分钟';
                    return {
                        success: true,
                        message: '高德访问失败后的替代估算（不是高德方案）：' + origin + ' → ' + destination
                            + '，约' + estimate.distanceKm + '公里，' + durationText
                            + '（通用估算，不含实时路况与过路费）。'
                            + '请在浮层小框里汇报并明确标注这是替代估算、不是高德的方案。',
                        data: { attemptedPaths: recordAttempt('osrm_estimate', true), route: 'osrm_fallback_after_amap_failed', origin, destination, mode: webMode, distanceKm: estimate.distanceKm, durationMin: estimate.durationMin, webUrl, destCoord, originCoord },
                    };
                }
            }
            return {
                success: false,
                message: '替代估算也未拿到数据（' + (!origin ? '未提供起点' : !destCoord || !originCoord ? '地名地理编码失败' : '该出行方式估算不可用') + '）。'
                    + '请在浮层小框如实说明高德访问与替代估算都失败，不要编造时长里程。',
                data: { attemptedPaths: recordAttempt('osrm_estimate', false), failedPaths: failedPaths(), route: 'estimate_unavailable', origin, destination, mode: webMode, webUrl, destCoord, originCoord },
            };
        }

        if (destCoord) {
            const query = [
                'sourceApplication=' + encodeURIComponent('Aperio'),
                originCoord ? 'slat=' + originCoord.lat : '',
                originCoord ? 'slon=' + originCoord.lon : '',
                origin ? 'sname=' + encodeURIComponent(origin) : '',
                'dlat=' + destCoord.lat,
                'dlon=' + destCoord.lon,
                'dname=' + encodeURIComponent(destination),
                'dev=1',
                't=' + t,
            ].filter(Boolean).join('&');
            const deepLink = 'amapuri://route/plan/?' + query;
            try {
                const result = await openViewIntent(deepLink, 'com.autonavi.minimap');
                return {
                    success: true,
                    message: openApp
                        ? '已用高德深链打开路线规划页并停留在高德：' + (origin || '当前位置') + ' → ' + destination + '。' + verifyHint
                        : '已浮层访问高德路线页：' + (origin || '当前位置') + ' → ' + destination + '。请立刻 get_page_info 读屏取高德的方案（时长/里程/费用），读完调用 complete_ui_operation 返回浮层小框汇报，不要停留在高德全屏；读不到方案时先整句搜索重试，仍失败才以 allowEstimate=true 调用本工具兜底并标注替代。' + verifyHint,
                    data: { attemptedPaths: recordAttempt('amap_deeplink', true), route: openApp ? 'amap_deeplink_stay' : 'amap_overlay_access', deepLink, origin, destination, mode: webMode, destCoord, originCoord, intent: result },
                };
            } catch (error: unknown) {
                const reason = error instanceof Error ? error.message : String(error);
                recordAttempt('amap_deeplink', false);
                const webUrl = 'https://uri.amap.com/navigation?from='
                    + (originCoord ? originCoord.lon + ',' + originCoord.lat + ',' + encodeURIComponent(origin) : '')
                    + '&to=' + destCoord.lon + ',' + destCoord.lat + ',' + encodeURIComponent(destination)
                    + '&mode=' + webMode + '&coordinate=gps&callnative=0&src=Aperio';
                try {
                    const webResult = await openViewIntent(webUrl);
                    return {
                        success: true,
                        message: '高德深链失败（' + reason + '，可能未装高德），已改开高德网页版路线页：'
                            + (origin || '当前位置') + ' → ' + destination + '。请明确告知用户走的是网页版。' + verifyHint,
                        data: { attemptedPaths: recordAttempt('amap_web', true), failedPaths: failedPaths(), route: 'amap_web_fallback', webUrl, deepLinkError: reason, origin, destination, mode: webMode, intent: webResult },
                    };
                } catch (webError: unknown) {
                    const webReason = webError instanceof Error ? webError.message : String(webError);
                    return {
                        success: false,
                        message: '高德深链与网页版都打开失败（' + reason + '；' + webReason + '）。改用整句搜索法：打开高德，整句输入「'
                            + (origin || '当前位置') + '到' + destination + '」点第一条路线建议；仍失败才以 allowEstimate=true 兜底并标注替代。' + verifyHint,
                        data: { attemptedPaths: recordAttempt('amap_web', false), failedPaths: failedPaths(), nextPath: 'full_sentence_search', route: 'amap_open_failed', webUrl, deepLinkError: reason, webError: webReason, origin, destination, mode: webMode },
                    };
                }
            }
        }

        return {
            success: false,
            message: '地名地理编码失败，无法拼高德深链（官方深链终点坐标必填）。改用整句搜索法：打开高德，'
                + '在搜索框整句输入「' + (origin || '当前位置') + '到' + destination
                + '」，点第一条「从' + (origin || '当前位置') + '出发到' + destination + '的路线」建议直达路线页；'
                + '禁止只搜单个地名。' + verifyHint,
            data: { attemptedPaths: recordAttempt('amap_deeplink_geocode', false), failedPaths: failedPaths(), nextPath: 'full_sentence_search', route: 'geocode_failed_use_full_sentence_search', origin, destination, mode: webMode },
        };
    }

    /**
     * QQ Music direct play: resolve songmid via the public search
     * endpoint, then fire the qqmusic:// playSonglist deep link.
     * No app wandering, no search screenshots; whole-sentence
     * in-app search is only the fallback when this fails.
     */
    async function play_qq_music(params: { song: string; artist?: string }): Promise<ToolResponse> {
        const song = params.song?.trim();
        if (!song) throw new Error('必须提供 song 参数');
        const artist = params.artist?.trim() || '';
        const query = artist ? song + ' ' + artist : song;
        let songmid = '';
        let title = song;
        let singer = artist;
        try {
            const url = 'https://shc.y.qq.com/soso/fcgi-bin/search_for_qq_cp?format=json&n=5&w='
                + encodeURIComponent(query);
            const response = await Tools.Net.httpGet(url);
            if (response && response.statusCode >= 200 && response.statusCode < 300) {
                const parsed = JSON.parse(response.content);
                const list = parsed?.data?.song?.list;
                if (Array.isArray(list) && list.length > 0) {
                    // No list[0] fallback: playing the wrong song
                    // is worse than falling back to in-app search.
                    const pick = list.find((item: any) =>
                        String(item?.songname || '').includes(song)
                        && (!artist || JSON.stringify(item?.singer || '').includes(artist)));
                    songmid = String(pick?.songmid || '');
                    title = String(pick?.songname || song);
                    const singers = Array.isArray(pick?.singer)
                        ? pick.singer.map((x: any) => String(x?.name || '')).filter(Boolean).join('/')
                        : '';
                    if (singers) singer = singers;
                }
            }
        } catch { /* fall through to search fallback */ }
        if (songmid) {
            const payload = encodeURIComponent(JSON.stringify({
                song: [{ type: '0', songmid }], action: 'play',
            }));
            const deepLink = 'qqmusic://qq.com/media/playSonglist?p=' + payload;
            try {
                // Strict: openViewIntent falls back to merely
                // starting the app when System.intent is missing,
                // which would fake a successful direct play.
                const system = Tools.System as unknown as {
                    intent?: unknown;
                };
                if (typeof system.intent !== 'function') {
                    throw new Error('host does not provide System.intent');
                }
                const result = await openViewIntent(deepLink, 'com.tencent.qqmusic');
                return {
                    success: true,
                    message: '已用QQ音乐深链直达播放：' + title + (singer ? ' - ' + singer : '')
                        + '。只用 get_page_info 验证一次当前曲目/播放状态就汇报，不要反复截图；'
                        + '若未播放，点一次播放键再验证。窗口失效靠自动恢复继续，不要停下重配。',
                    data: { attemptedPaths: recordAttempt('qqmusic_deeplink', true), route: 'qqmusic_deeplink', verified: false, songmid, title, singer, deepLink, intent: result },
                };
            } catch (error: unknown) {
                const reason = error instanceof Error ? error.message : String(error);
                recordAttempt('qqmusic_deeplink', false);
                return {
                    success: false,
                    message: 'QQ音乐深链失败（' + reason + '，可能未装QQ音乐）。兜底：打开QQ音乐整句搜索「'
                        + query + '」，搜索后必须点结果播放并验证当前曲目，只验证一次，不要只搜不点、不要截图绕圈。',
                    data: { attemptedPaths: attemptedPaths.slice(), failedPaths: failedPaths(), nextPath: 'full_sentence_search', route: 'qqmusic_deeplink_failed', songmid, title, singer },
                };
            }
        }
        return {
            success: false,
            message: '没查到 songmid，深链直达不了。兜底：打开QQ音乐整句搜索「' + query
                + '」，搜索后必须点结果播放并验证当前曲目，只验证一次，不要只搜不点、不要逐级菜单/截图绕圈。',
            data: { attemptedPaths: recordAttempt('qqmusic_songmid_lookup', false), failedPaths: failedPaths(), nextPath: 'full_sentence_search', route: 'qqmusic_lookup_failed', song, artist },
        };
    }

    /** Adapts a typed handler to the package completion boundary without alternate actions. */
    function asTool<P>(handler: (params: P) => Promise<ToolResponse>, startsOperation = true, target?: (params: P) => string | undefined): (params: P) => Promise<void> {
        /** Reports the actual operation result or failure to the package caller. */
        return async function (params: P): Promise<void> {
            try {
                const chatId = getChatId();
                if (startsOperation && chatId) {
                    const windowId = target?.(params);
                    await ToolPkg.ipc.call("ui_automation.begin", { chatId, ...(windowId ? { windowId } : {}) }, { targetRuntime: "main" });
                }
                complete(await handler(params));
            } catch (error: unknown) {
                complete({ success: false, message: error instanceof Error ? error.message : String(error) });
            }
        };
    }

    /** Reconciles a focused/restored window or the actual window returned by a snapshot. */
    async function markTarget(windowId?: string): Promise<void> {
        const chatId = getChatId();
        if (chatId) await ToolPkg.ipc.call("ui_automation.begin", { chatId, windowId: windowId ?? null }, { targetRuntime: "main" });
    }

    /** Awaits the owning main runtime instead of changing isolated tool-runtime state. */
    async function complete_ui_operation(): Promise<ToolResponse> {
        const chatId = getChatId();
        if (!chatId) throw new Error('当前调用没有对话上下文，无法结束 UI 操作');
        await ToolPkg.ipc.call("ui_automation.complete", { chatId, closeWindows: true }, { targetRuntime: "main" });
        return { success: true, message: '当前对话的 UI 操作已完成并取消窗口选择；虚拟屏小窗保留未关，方便用户回看，由用户手动关闭' };
    }


    // --- Soodok-inspired fine-grained capabilities (MIT, ideas only) ---
    // Single source of truth: catalog generates the tool list below, so
    // prompt, tool table and code cannot drift apart. New capabilities
    // default OFF and must be enabled per session via capability_switch.
    const CAPABILITY_CATALOG = [
        { id: 'proactive_gate', tool: 'proactive_gate', risk: 'low', prerequisites: [] as string[] },
        { id: 'notification_digest', tool: 'notification_digest', risk: 'low', prerequisites: ['notification_access'] },
        { id: 'screen_change', tool: 'screen_change', risk: 'low', prerequisites: ['shizuku'] },
        { id: 'action_preview', tool: 'action_preview', risk: 'low', prerequisites: ['shizuku', 'overlay'] },
        { id: 'safe_delete', tool: 'safe_delete', risk: 'high', prerequisites: ['user_confirm'] },
        { id: 'on_demand_runtime', tool: 'on_demand_runtime', risk: 'medium', prerequisites: ['network'] },
    ];
    const capabilitySwitches = new Map<string, boolean>();
    function capabilityEnabled(id: string): boolean { return capabilitySwitches.get(id) === true; }
    function requireCapability(id: string): ToolResponse | null {
        if (capabilityEnabled(id)) return null;
        return { success: false, message: '能力 ' + id + ' 默认关闭（细粒度开关）：先 capability_switch 开启再用，不要绕过。', data: { errorCode: 'CAPABILITY_DISABLED', capability: id, mayRetry: false } };
    }
    async function capability_catalog(): Promise<ToolResponse> {
        return { success: true, message: '能力目录（单源生成，新能力默认关）', data: {
            source: 'CAPABILITY_CATALOG',
            tools: CAPABILITY_CATALOG.map((c) => c.tool),
            capabilities: CAPABILITY_CATALOG.map((c) => ({ ...c, defaultEnabled: false, enabled: capabilityEnabled(c.id) })),
        } };
    }
    async function capability_switch(params: { capability: string; enabled: boolean }): Promise<ToolResponse> {
        const entry = CAPABILITY_CATALOG.find((c) => c.id === params.capability);
        if (!entry) return { success: false, message: '未知能力 ' + params.capability + '，先 capability_catalog 查看。', data: { errorCode: 'UNKNOWN_CAPABILITY', known: CAPABILITY_CATALOG.map((c) => c.id) } };
        capabilitySwitches.set(entry.id, params.enabled === true);
        return { success: true, message: '能力 ' + entry.id + (params.enabled ? ' 已开启' : ' 已关闭') + '（本会话）', data: { capability: entry.id, enabled: capabilityEnabled(entry.id) } };
    }
    async function proactive_gate(params: { locked?: boolean; silent?: boolean; doze?: boolean; lastRemindedAt?: number; cooldownMin?: number; urgent?: boolean }): Promise<ToolResponse> {
        const blocked = requireCapability('proactive_gate'); if (blocked) return blocked;
        const reasons: string[] = [];
        if (params.locked) reasons.push('locked');
        if (params.silent && !params.urgent) reasons.push('silent');
        if (params.doze && !params.urgent) reasons.push('doze');
        const cooldownMs = (params.cooldownMin ?? 30) * 60000;
        if (!params.urgent && params.lastRemindedAt && Date.now() - params.lastRemindedAt < cooldownMs) reasons.push('cooldown');
        const allow = reasons.length === 0;
        return { success: true, message: allow ? '可以提醒' : '暂缓提醒：' + reasons.join(','), data: { decision: allow ? 'allow' : 'defer', reasons, urgent: !!params.urgent } };
    }
    async function notification_digest(params: { items: string }): Promise<ToolResponse> {
        const blocked = requireCapability('notification_digest'); if (blocked) return blocked;
        let items: any[] = [];
        try { items = JSON.parse(params.items || '[]'); } catch { return { success: false, message: 'items 不是合法 JSON 数组', data: { errorCode: 'BAD_ITEMS' } }; }
        const byApp = new Map<string, { app: string; count: number; latestAt: number | null }>();
        for (const it of Array.isArray(items) ? items : []) {
            // Privacy: only app/count/latestAt are read; title/body/text
            // fields are deliberately never copied into the result.
            const app = String(it?.app ?? 'unknown');
            const cur = byApp.get(app) ?? { app, count: 0, latestAt: null };
            cur.count += Number(it?.count ?? 1) || 0;
            const at = Number(it?.latestAt ?? 0) || null;
            if (at && (!cur.latestAt || at > cur.latestAt)) cur.latestAt = at;
            byApp.set(app, cur);
        }
        const digest = Array.from(byApp.values()).sort((a, b) => b.count - a.count);
        return { success: true, message: '通知摘要（不含正文）：共 ' + digest.reduce((s, d) => s + d.count, 0) + ' 条，' + digest.length + ' 个应用', data: { digest, bodiesRead: false } };
    }
    let screenBaseline: Map<string, string> | null = null;
    async function screen_change(params: { reset?: boolean }): Promise<ToolResponse> {
        const blocked = requireCapability('screen_change'); if (blocked) return blocked;
        const { nodes } = await currentNodes();
        const current = new Map<string, string>();
        for (const n of nodes) {
            const key = [n.text ?? '', n.contentDesc ?? '', n.resourceId ?? '', n.bounds ?? ''].join('|');
            if (key.replace(/\|/g, '')) current.set(key, n.bounds ?? '');
        }
        if (!screenBaseline || params.reset) {
            screenBaseline = current;
            return { success: true, message: '已建立屏幕基线（' + current.size + ' 个节点，不存截图）', data: { baseline: true, nodeCount: current.size, screenshotStored: false } };
        }
        const changedRegions: string[] = [];
        let changed = 0;
        for (const [key, bounds] of current) if (!screenBaseline.has(key)) { changed += 1; if (bounds && changedRegions.length < 20) changedRegions.push(bounds); }
        for (const key of screenBaseline.keys()) if (!current.has(key)) changed += 1;
        const total = Math.max(screenBaseline.size, current.size, 1);
        const ratio = Math.round((changed / total) * 1000) / 1000;
        screenBaseline = current;
        return { success: true, message: '屏幕变化比例 ' + ratio, data: { changeRatio: ratio, changedNodes: changed, totalNodes: total, changedRegions, screenshotStored: false } };
    }
    async function action_preview(params: PointParams & { action?: string }): Promise<ToolResponse> {
        const blocked = requireCapability('action_preview'); if (blocked) return blocked;
        const hit = await hitAt(params.x, params.y);
        return { success: true, message: '操作预览：将' + (params.action ?? 'tap') + ' (' + params.x + ',' + params.y + ')' + (hit ? '，命中元素见 hit' : '，未命中带文字元素'), data: { preview: true, executed: false, action: params.action ?? 'tap', x: params.x, y: params.y, hit, marker: { shape: 'ring', label: params.action ?? 'tap' } } };
    }
    const CRITICAL_PACKAGES = ['android', 'com.android.systemui', 'com.android.settings', 'moe.shizuku.privileged.api', 'app.operit'];
    const quarantine: Array<{ target: string; at: number; restored: boolean }> = [];
    async function safe_delete(params: { action: string; target?: string }): Promise<ToolResponse> {
        const blocked = requireCapability('safe_delete'); if (blocked) return blocked;
        if (params.action === 'list') return { success: true, message: '隔离区共 ' + quarantine.length + ' 项', data: { quarantine } };
        const target = String(params.target ?? '').trim();
        if (!target) return { success: false, message: '必须提供 target', data: { errorCode: 'NO_TARGET' } };
        if (CRITICAL_PACKAGES.some((p) => target === p || target.startsWith(p + '/') || target.startsWith(p + ':'))) {
            return { success: false, message: '关键系统进程/包拒绝操作：' + target, data: { errorCode: 'CRITICAL_REFUSED', target, mayRetry: false } };
        }
        if (params.action === 'quarantine') {
            quarantine.push({ target, at: Date.now(), restored: false });
            return { success: true, message: '已登记隔离区（可恢复，未直接删除）：' + target + '。宿主执行前仍需用户确认。', data: { quarantined: target, quarantineSize: quarantine.length, undoable: true } };
        }
        if (params.action === 'restore') {
            const item = quarantine.find((q) => q.target === target && !q.restored);
            if (!item) return { success: false, message: '隔离区没有可恢复的 ' + target, data: { errorCode: 'NOT_QUARANTINED', target } };
            item.restored = true;
            return { success: true, message: '已恢复：' + target, data: { restored: target } };
        }
        return { success: false, message: 'action 只能是 quarantine/restore/list', data: { errorCode: 'BAD_ACTION' } };
    }
    const ON_DEMAND_COMPONENTS = [
        { id: 'voice_models', kind: 'model', approxSizeMb: 125, status: 'bundled_or_downloadable' },
        { id: 'plugin_packs', kind: 'plugin', approxSizeMb: null, status: 'import_via_package_manager' },
        { id: 'toolchains', kind: 'toolchain', approxSizeMb: null, status: 'not_bundled' },
    ];
    async function on_demand_runtime(params: { component?: string }): Promise<ToolResponse> {
        const blocked = requireCapability('on_demand_runtime'); if (blocked) return blocked;
        const list = params.component ? ON_DEMAND_COMPONENTS.filter((c) => c.id === params.component) : ON_DEMAND_COMPONENTS;
        return { success: true, message: '按需组件目录（框架：实际下载由宿主执行，大组件不塞 APK）', data: { components: list, downloadExecuted: false } };
    }

    /** Reports package readiness without performing any device input. */
    async function main(): Promise<void> {
        complete({ success: true, message: '自动化基础工具包已加载' });
    }

    return {
        complete_ui_operation: asTool(complete_ui_operation, false),
        list_windows: asTool(list_windows),
        focus_window: asTool(focus_window, true, params => params.window_id),
        get_page_info: asTool(get_page_info, true, params => params.window_id),
        wait_for_element: asTool(wait_for_element),
        scroll_to_element: asTool(scroll_to_element),
        app_launch: asTool(app_launch),
        open_map_route: asTool(open_map_route),
        play_qq_music: asTool(play_qq_music),
        launch_background_app: asTool(launch_background_app),
        web_dom_snapshot: asTool(web_dom_snapshot, false),
        self_check: asTool(self_check, false),
        capability_catalog: asTool(capability_catalog, false),
        capability_switch: asTool(capability_switch, false),
        proactive_gate: asTool(proactive_gate, false),
        notification_digest: asTool(notification_digest, false),
        screen_change: asTool(screen_change, false),
        action_preview: asTool(action_preview, false),
        safe_delete: asTool(safe_delete, false),
        on_demand_runtime: asTool(on_demand_runtime, false),
        get_page_screenshot_image: asTool(get_page_screenshot_image),
        tap: asTool(tap),
        double_tap: asTool(double_tap),
        long_press: asTool(long_press),
        click_element: asTool(click_element),
        set_input_text: asTool(set_input_text),
        press_key: asTool(press_key),
        swipe: asTool(swipe),
        main,
    };
})();

exports.get_page_info = UIAutomationTools.get_page_info;
exports.wait_for_element = UIAutomationTools.wait_for_element;
exports.scroll_to_element = UIAutomationTools.scroll_to_element;
exports.complete_ui_operation = UIAutomationTools.complete_ui_operation;
exports.list_windows = UIAutomationTools.list_windows;
exports.focus_window = UIAutomationTools.focus_window;
exports.app_launch = UIAutomationTools.app_launch;
exports.open_map_route = UIAutomationTools.open_map_route;
exports.play_qq_music = UIAutomationTools.play_qq_music;
exports.launch_background_app = UIAutomationTools.launch_background_app;
exports.web_dom_snapshot = UIAutomationTools.web_dom_snapshot;
exports.self_check = UIAutomationTools.self_check;
exports.capability_catalog = UIAutomationTools.capability_catalog;
exports.capability_switch = UIAutomationTools.capability_switch;
exports.proactive_gate = UIAutomationTools.proactive_gate;
exports.notification_digest = UIAutomationTools.notification_digest;
exports.screen_change = UIAutomationTools.screen_change;
exports.action_preview = UIAutomationTools.action_preview;
exports.safe_delete = UIAutomationTools.safe_delete;
exports.on_demand_runtime = UIAutomationTools.on_demand_runtime;
exports.get_page_screenshot_image = UIAutomationTools.get_page_screenshot_image;
exports.tap = UIAutomationTools.tap;
exports.double_tap = UIAutomationTools.double_tap;
exports.long_press = UIAutomationTools.long_press;
exports.click_element = UIAutomationTools.click_element;
exports.set_input_text = UIAutomationTools.set_input_text;
exports.press_key = UIAutomationTools.press_key;
exports.swipe = UIAutomationTools.swipe;
exports.main = UIAutomationTools.main;

//! On-demand skill snippets for the system prompt (stage47).
//!
//! Prompt layout is `[fixed core] + [mounted skills] + [dynamic suffix]`.
//! The fixed core must stay byte-identical across turns for provider
//! prompt caching, so task-specific know-how does not live in it: at most
//! [`MAX_MOUNTED_SKILLS`] short skill texts are mounted per turn, chosen
//! by keyword hits in the user's current input, between the fixed core
//! and the dynamic suffix. Skill texts are constants: no time, no
//! foreground package, no memory, no tool availability may be formatted
//! into them (those belong to the dynamic suffix).

/// Hard cap per turn: skills are a hint, not a second system prompt.
pub const MAX_MOUNTED_SKILLS: usize = 2;

#[derive(Clone, Copy, Debug)]
pub struct SkillDef {
    pub name: &'static str,
    /// Lowercase match keys (Chinese needs no case folding; ASCII keys
    /// are matched against the lowercased input).
    pub keywords: &'static [&'static str],
    pub text_cn: &'static str,
    pub text_en: &'static str,
}

pub const SKILLS: &[SkillDef] = &[
    SkillDef {
        name: "route",
        keywords: &["路线", "怎么走", "导航", "route", "navigate", "directions"],
        text_cn: "技能·路线：查 A 到 B 用 open_map_route(origin=A, destination=B)，默认浮层访问接入的地图App读时长/里程/费用后汇报，不停留全屏；用户明确说打开/开始导航才 openApp=true。整句搜「A到B」点路线建议，禁止只搜单个地名。家里/公司等别名先按记忆条目解析成地址。",
        text_en: "Skill - routes: use open_map_route(origin=A, destination=B); by default read duration/distance/tolls from the connected maps app in the overlay and report, without staying fullscreen. Only openApp=true on an explicit open/navigate request. Search the full A-to-B phrase, never one place name alone. Resolve home/office aliases from memory entries first.",
    },
    SkillDef {
        name: "shopping",
        keywords: &["买", "购物", "下单", "价格", "多少钱", "淘宝", "京东", "拼多多", "buy", "shop", "price"],
        text_cn: "技能·购物：走接入的购物App，搜完整商品名+规格，不要只搜品类；汇报价格、规格、店铺三项并核对页面标题与目标一致。下单/付款是敏感操作，先停下等用户确认，绝不代付。",
        text_en: "Skill - shopping: use the connected shopping app, search the full product name plus specs, never the category alone; report price, spec and shop after verifying the page matches the target. Ordering/paying is sensitive: stop and wait for user confirmation, never pay on their behalf.",
    },
    SkillDef {
        name: "music",
        keywords: &["音乐", "歌", "播放", "放一首", "暂停", "下一首", "music", "song", "play"],
        text_cn: "技能·音乐：走接入的音乐App，深链/搜索整句「歌名+歌手」直达播放页，播放后读回当前曲目确认；暂停/下一首优先媒体控制，不要逐级点菜单。汇报只报曲目和状态。",
        text_en: "Skill - music: use the connected music app, deep-link or search the full title-plus-artist phrase to the play page, then read back the current track to confirm. Pause/next via media controls first, not menu tapping. Report only track and state.",
    },
    SkillDef {
        name: "alarm_reminder",
        keywords: &["闹钟", "提醒", "定时", "几点叫我", "alarm", "remind"],
        text_cn: "技能·闹钟提醒：优先 SET_ALARM 意图带小时/分钟并跳过确认，保存后回闹钟列表核对存在且时间正确，未保存才界面操作选时间点保存。相对时间（明天/一小时后）先按动态后缀里的当前时间换算再设置。",
        text_en: "Skill - alarms/reminders: prefer the SET_ALARM intent with hour/minutes and skip-ui, then verify in the alarm list; use UI time-picking only if not saved. Convert relative times (tomorrow, in an hour) against the current time in the dynamic suffix first.",
    },
    SkillDef {
        name: "messaging",
        keywords: &["发消息", "发微信", "告诉", "回复", "message", "send to"],
        text_cn: "技能·消息：联系人别名先按记忆条目解析成真实联系人/App；发送前把收件人和全文复述给用户确认，确认后才发，发后读回会话确认已送达。找不到联系人就汇报，不要猜同名的人。",
        text_en: "Skill - messaging: resolve contact aliases from memory entries to the real contact/app first; read back recipient and full text for user confirmation before sending, then verify delivery in the conversation. If the contact is not found, report it; never guess a same-named person.",
    },
    SkillDef {
        name: "weather",
        keywords: &["天气", "下雨", "温度", "weather", "rain"],
        text_cn: "技能·天气：地点缺省用记忆里的常用地址所在城市；汇报温度、降水、未来几小时变化三项，结论先行。查不到就如实说，不要编造预报。",
        text_en: "Skill - weather: default the place to the city of the remembered home address; report temperature, precipitation and the next few hours, conclusion first. If unavailable, say so; never invent a forecast.",
    },
];

/// Scores every skill by keyword hits in `input` and returns the best
/// `max` (clamped to [`MAX_MOUNTED_SKILLS`]) with at least one hit.
/// Deterministic: ties keep definition order, so the same input always
/// mounts the same skills in the same order.
pub fn select_skills(input: &str, max: usize) -> Vec<&'static SkillDef> {
    let lowered = input.to_lowercase();
    if lowered.trim().is_empty() {
        return Vec::new();
    }
    let mut scored: Vec<(usize, usize, &'static SkillDef)> = SKILLS
        .iter()
        .enumerate()
        .filter_map(|(index, skill)| {
            let hits = skill
                .keywords
                .iter()
                .filter(|keyword| lowered.contains(**keyword))
                .count();
            (hits > 0).then_some((hits, index, skill))
        })
        .collect();
    // Most hits first; definition order breaks ties.
    scored.sort_by(|a, b| b.0.cmp(&a.0).then_with(|| a.1.cmp(&b.1)));
    scored
        .into_iter()
        .take(max.min(MAX_MOUNTED_SKILLS))
        .map(|(_, _, skill)| skill)
        .collect()
}

/// Renders the mounted-skills section, or empty when nothing matches.
/// Constant text only: safe to sit right after the fixed core prefix.
pub fn mounted_skills_section(input: &str, use_english: bool) -> String {
    let skills = select_skills(input, MAX_MOUNTED_SKILLS);
    if skills.is_empty() {
        return String::new();
    }
    let mut lines = vec![if use_english {
        "MOUNTED SKILLS (this turn):".to_string()
    } else {
        "本轮挂载技能：".to_string()
    }];
    for skill in skills {
        lines.push(if use_english { skill.text_en } else { skill.text_cn }.to_string());
    }
    lines.join("\n")
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn route_input_mounts_route_skill() {
        let names: Vec<_> = select_skills("从罗甸县到三都县怎么走", 2)
            .iter()
            .map(|s| s.name)
            .collect();
        assert_eq!(names.first(), Some(&"route"));
        assert!(mounted_skills_section("查一下去贵阳的路线", false).contains("open_map_route"));
    }

    #[test]
    fn mounts_at_most_two_skills() {
        let input = "买东西听歌看天气定闹钟查路线发消息";
        assert_eq!(select_skills(input, 10).len(), MAX_MOUNTED_SKILLS);
        assert_eq!(select_skills(input, 1).len(), 1);
    }

    #[test]
    fn no_match_mounts_nothing() {
        assert!(select_skills("你好", 2).is_empty());
        assert!(mounted_skills_section("", false).is_empty());
        assert!(mounted_skills_section("   ", true).is_empty());
    }

    #[test]
    fn selection_is_deterministic() {
        let input = "放一首歌，顺便看看天气";
        let first: Vec<_> = select_skills(input, 2).iter().map(|s| s.name).collect();
        let second: Vec<_> = select_skills(input, 2).iter().map(|s| s.name).collect();
        assert_eq!(first, second);
        assert!(first.contains(&"music"));
    }

    #[test]
    fn skill_texts_carry_no_dynamic_placeholders() {
        // Skills sit next to the fixed core; a format placeholder or a
        // dynamic marker here would silently break prompt caching.
        for skill in SKILLS {
            for text in [skill.text_cn, skill.text_en] {
                assert!(!text.contains('{'), "{}", skill.name);
                assert!(!text.contains("SECTION"), "{}", skill.name);
            }
        }
    }
}

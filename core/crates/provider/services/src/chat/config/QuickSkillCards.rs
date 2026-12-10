//! Quick skill-card templates (stage47 item 4) and the shared external
//! config format that the hot-update path (item 7) must reuse verbatim.
//!
//! ## Shared format: `quick_skill_cards.json`
//! One JSON object, camelCase, UTF-8. The host writes the user-edited
//! file next to `assistant_identity.json`; hot update re-reads the same
//! file and re-parses with [`parse_card_file`] + [`merge_user_cards`] —
//! no second schema, no restart. Unknown fields are ignored so newer
//! hosts can extend cards without breaking older cores.
//!
//! ```json
//! {
//!   "version": 1,
//!   "cards": [
//!     {
//!       "id": "route_query",
//!       "trigger": "查路线",
//!       "aliases": ["怎么走", "导航去"],
//!       "skill": "route",
//!       "tool": "open_map_route",
//!       "paramsTemplate": {"origin": "{origin}", "destination": "{destination}"},
//!       "enabled": true
//!     }
//!   ]
//! }
//! ```
//!
//! Field rules:
//! - `version` (required): schema version, currently `1`. A file with a
//!   higher version is rejected whole (defaults stay in effect) rather
//!   than half-applied.
//! - `id` (required, unique): merge key. A user card with a built-in id
//!   replaces that built-in; a new id appends. `"enabled": false` on a
//!   built-in id disables it without deleting the template.
//! - `trigger` (required): spoken/typed command phrase. `aliases` are
//!   extra phrases for the same card. Matching is longest-phrase-first
//!   substring, so a specific trigger beats a generic one.
//! - `skill`: name of a `PromptSkills` skill to mount when the card
//!   fires (may be empty for a bare tool call).
//! - `tool`: deep-link/tool name invoked for the card.
//! - `paramsTemplate`: string map; `{name}` placeholders are filled
//!   from the matched command's slots by the caller. Values without
//!   placeholders are literals.
//! - `enabled`: default `true`.

use std::collections::BTreeMap;

use serde::{Deserialize, Serialize};

pub const QUICK_SKILL_CARDS_VERSION: u32 = 1;
pub const QUICK_SKILL_CARDS_FILE: &str = "quick_skill_cards.json";

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase", default)]
pub struct QuickSkillCard {
    pub id: String,
    pub trigger: String,
    pub aliases: Vec<String>,
    pub skill: String,
    pub tool: String,
    pub params_template: BTreeMap<String, String>,
    pub enabled: bool,
}

impl Default for QuickSkillCard {
    fn default() -> Self {
        Self {
            id: String::new(),
            trigger: String::new(),
            aliases: Vec::new(),
            skill: String::new(),
            tool: String::new(),
            params_template: BTreeMap::new(),
            enabled: true,
        }
    }
}

impl QuickSkillCard {
    fn usable(&self) -> bool {
        !self.id.trim().is_empty()
            && !self.trigger.trim().is_empty()
            && !self.tool.trim().is_empty()
    }

    /// Longest trigger/alias phrase contained in `lowered_input`.
    fn match_len(&self, lowered_input: &str) -> Option<usize> {
        std::iter::once(self.trigger.as_str())
            .chain(self.aliases.iter().map(String::as_str))
            .map(str::trim)
            .filter(|phrase| !phrase.is_empty())
            .filter(|phrase| lowered_input.contains(&phrase.to_lowercase()))
            .map(|phrase| phrase.chars().count())
            .max()
    }
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase", default)]
pub struct QuickSkillCardFile {
    pub version: u32,
    pub cards: Vec<QuickSkillCard>,
}

impl Default for QuickSkillCardFile {
    fn default() -> Self {
        Self { version: QUICK_SKILL_CARDS_VERSION, cards: Vec::new() }
    }
}

/// Built-in templates, in the exact shared format above so the settings
/// UI can show/export them and the user file can override by `id`.
/// `open_map_route` is the verified deep-link tool; the other tool names
/// are template targets the host maps to its deep-link handlers.
pub const DEFAULT_QUICK_SKILL_CARDS_JSON: &str = r#"{
  "version": 1,
  "cards": [
    {"id": "route_query", "trigger": "查路线", "aliases": ["怎么走", "导航去"],
     "skill": "route", "tool": "open_map_route",
     "paramsTemplate": {"origin": "{origin}", "destination": "{destination}", "openApp": "false"},
     "enabled": true},
    {"id": "shopping_search", "trigger": "买", "aliases": ["搜商品", "查价格"],
     "skill": "shopping", "tool": "open_deep_link",
     "paramsTemplate": {"action": "shopping_search", "query": "{query}"},
     "enabled": true},
    {"id": "music_play", "trigger": "放歌", "aliases": ["播放", "听歌", "来一首"],
     "skill": "music", "tool": "open_deep_link",
     "paramsTemplate": {"action": "music_play", "query": "{query}"},
     "enabled": true},
    {"id": "alarm_set", "trigger": "定闹钟", "aliases": ["设闹钟", "提醒我"],
     "skill": "alarm_reminder", "tool": "set_alarm",
     "paramsTemplate": {"hour": "{hour}", "minute": "{minute}", "label": "{label}"},
     "enabled": true},
    {"id": "weather_query", "trigger": "查天气", "aliases": ["天气怎么样", "会下雨吗"],
     "skill": "weather", "tool": "open_deep_link",
     "paramsTemplate": {"action": "weather_query", "place": "{place}"},
     "enabled": true}
  ]
}"#;

/// Parses one card file. Returns `None` for malformed JSON or a schema
/// version newer than this core understands (keep defaults, never
/// half-apply). Unusable cards are dropped, the rest survive.
pub fn parse_card_file(raw: &str) -> Option<QuickSkillCardFile> {
    let mut file: QuickSkillCardFile = serde_json::from_str(raw).ok()?;
    if file.version > QUICK_SKILL_CARDS_VERSION {
        return None;
    }
    file.cards.retain(|card| card.usable());
    Some(file)
}

pub fn default_cards() -> Vec<QuickSkillCard> {
    parse_card_file(DEFAULT_QUICK_SKILL_CARDS_JSON)
        .expect("built-in quick skill cards must parse")
        .cards
}

/// Applies the user file over the built-ins: same `id` replaces,
/// new `id` appends, `enabled: false` disables. Result keeps built-in
/// order first (stable for UI and matching tie-breaks).
pub fn merge_user_cards(
    defaults: Vec<QuickSkillCard>,
    user: Option<QuickSkillCardFile>,
) -> Vec<QuickSkillCard> {
    let Some(user) = user else {
        return defaults;
    };
    let mut merged = defaults;
    for card in user.cards {
        match merged.iter_mut().find(|existing| existing.id == card.id) {
            Some(existing) => *existing = card,
            None => merged.push(card),
        }
    }
    merged
}

/// Effective card set: built-ins merged with the user file if present.
/// This is the single entry point both startup and hot update call;
/// hot update just calls it again after re-reading the file.
pub fn effective_cards(user_raw: Option<&str>) -> Vec<QuickSkillCard> {
    merge_user_cards(
        default_cards(),
        user_raw.and_then(parse_card_file),
    )
}

/// Candidate locations of the user card file next to
/// `assistant_identity.json`. Pure path construction only: native
/// filesystem I/O belongs in platform Hosts (core guard), so the host
/// reads the first existing candidate and passes the raw text to
/// [`effective_cards`].
pub fn user_cards_candidate_paths(app_files_path: &str) -> Vec<String> {
    let mut candidates: Vec<String> = Vec::new();
    if !app_files_path.trim().is_empty() {
        candidates.push(format!(
            "{}/{}",
            app_files_path.trim_end_matches('/'),
            QUICK_SKILL_CARDS_FILE
        ));
        candidates.push(format!(
            "{}/app_flutter/{}",
            app_files_path.trim_end_matches('/'),
            QUICK_SKILL_CARDS_FILE
        ));
    }
    candidates.push(format!(
        "/data/user/0/app.operit/app_flutter/{QUICK_SKILL_CARDS_FILE}"
    ));
    candidates.push(format!("/data/user/0/app.operit/files/{QUICK_SKILL_CARDS_FILE}"));
    candidates
}

/// Best enabled card for a command: longest matched trigger/alias wins,
/// card order breaks ties. `None` means no card fires (normal chat).
pub fn match_card<'a>(cards: &'a [QuickSkillCard], input: &str) -> Option<&'a QuickSkillCard> {
    let lowered = input.to_lowercase();
    if lowered.trim().is_empty() {
        return None;
    }
    cards
        .iter()
        .enumerate()
        .filter(|(_, card)| card.enabled && card.usable())
        .filter_map(|(index, card)| card.match_len(&lowered).map(|len| (len, index, card)))
        // Longest phrase wins; earliest card breaks ties (max_by alone
        // would return the last of equals).
        .max_by(|a, b| a.0.cmp(&b.0).then_with(|| b.1.cmp(&a.1)))
        .map(|(_, _, card)| card)
}

/// Fills `{name}` placeholders in a card's params template from slots.
/// Unknown placeholders are left as-is so the caller can spot the gap
/// instead of silently calling the tool with an empty argument.
pub fn fill_params(
    card: &QuickSkillCard,
    slots: &BTreeMap<String, String>,
) -> BTreeMap<String, String> {
    card.params_template
        .iter()
        .map(|(key, template)| {
            let mut value = template.clone();
            for (name, slot) in slots {
                value = value.replace(&format!("{{{name}}}"), slot);
            }
            (key.clone(), value)
        })
        .collect()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn built_in_templates_parse_and_cover_core_cards() {
        let cards = default_cards();
        assert_eq!(cards.len(), 5);
        let route = cards.iter().find(|c| c.id == "route_query").unwrap();
        assert_eq!(route.tool, "open_map_route");
        assert_eq!(route.skill, "route");
        assert!(cards.iter().all(|c| c.enabled && c.usable()));
    }

    #[test]
    fn trigger_and_alias_match_longest_first() {
        let cards = effective_cards(None);
        assert_eq!(match_card(&cards, "帮我查路线去贵阳").unwrap().id, "route_query");
        assert_eq!(match_card(&cards, "来一首周杰伦").unwrap().id, "music_play");
        assert!(match_card(&cards, "你好").is_none());
        assert!(match_card(&cards, "").is_none());
    }

    #[test]
    fn user_file_overrides_disables_and_appends() {
        let user = r#"{"version":1,"cards":[
          {"id":"music_play","trigger":"放歌","skill":"music","tool":"open_deep_link","enabled":false},
          {"id":"route_query","trigger":"出发","skill":"route","tool":"open_map_route"},
          {"id":"my_card","trigger":"开空调","skill":"","tool":"open_deep_link"}
        ]}"#;
        let cards = effective_cards(Some(user));
        assert_eq!(cards.len(), 6);
        assert!(match_card(&cards, "放歌").is_none(), "disabled card must not fire");
        assert_eq!(match_card(&cards, "出发去公司").unwrap().id, "route_query");
        assert_eq!(match_card(&cards, "开空调").unwrap().id, "my_card");
    }

    #[test]
    fn newer_schema_or_garbage_keeps_defaults() {
        assert!(parse_card_file(r#"{"version":99,"cards":[]}"#).is_none());
        assert!(parse_card_file("not json").is_none());
        assert_eq!(effective_cards(Some("not json")).len(), 5);
    }

    #[test]
    fn params_template_fills_slots_and_keeps_unknown() {
        let cards = default_cards();
        let route = cards.iter().find(|c| c.id == "route_query").unwrap();
        let slots = BTreeMap::from([
            ("origin".to_string(), "罗甸县".to_string()),
            ("destination".to_string(), "三都县".to_string()),
        ]);
        let params = fill_params(route, &slots);
        assert_eq!(params.get("origin").unwrap(), "罗甸县");
        assert_eq!(params.get("openApp").unwrap(), "false");
        let partial = fill_params(route, &BTreeMap::new());
        assert_eq!(partial.get("origin").unwrap(), "{origin}");
    }

    #[test]
    fn card_file_round_trips_in_shared_format() {
        let file = parse_card_file(DEFAULT_QUICK_SKILL_CARDS_JSON).unwrap();
        let encoded = serde_json::to_string(&file).unwrap();
        assert!(encoded.contains("\"paramsTemplate\""));
        assert_eq!(parse_card_file(&encoded), Some(file));
    }
}

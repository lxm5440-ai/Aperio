//! Structured local memory injected into the dynamic prompt suffix
//! (stage47). No existing structured-memory type was found in the Rust
//! core (habit memory today is prompt-level prose), so this defines the
//! three entry kinds the assistant actually needs and a keyword-hit
//! renderer. Entries are dynamic by definition: they are rendered only
//! into the suffix, after the fixed core and mounted skills, so they can
//! never disturb the prompt-cache prefix.
//!
//! Storage format (host-writable, same directory convention as
//! `assistant_identity.json` / `app_access.json`): `structured_memory.json`
//! containing a JSON array, camelCase:
//! `[{"id":"home","kind":"addressRoute","key":"家","value":"<address>",
//! "keywords":["家","回家","路线"],"enabled":true},
//! {"id":"mom","kind":"contactAppAlias","key":"妈妈","value":"微信联系人<name>",
//! "keywords":["妈妈"],"enabled":true},
//! {"id":"fmt","kind":"outputFormat","key":"回复格式","value":"先结论后细节",
//! "keywords":[],"enabled":true}]`
//! `outputFormat` entries with empty keywords are always injected (a
//! format preference is useless if it only appears when mentioned);
//! every other kind requires a keyword/key hit in the current input.

use serde::{Deserialize, Serialize};

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum MemoryKind {
    /// Home/office addresses and route preferences （家/公司/常用路线）.
    AddressRoute,
    /// Contact or app aliases （妈妈 -> real contact, 导航 -> Amap).
    ContactAppAlias,
    /// Output format preferences （先结论、简短、朗读友好）.
    OutputFormat,
}

impl MemoryKind {
    fn label(self, use_english: bool) -> &'static str {
        match (self, use_english) {
            (MemoryKind::AddressRoute, false) => "地址/路线偏好",
            (MemoryKind::AddressRoute, true) => "address/route preference",
            (MemoryKind::ContactAppAlias, false) => "联系人/App别名",
            (MemoryKind::ContactAppAlias, true) => "contact/app alias",
            (MemoryKind::OutputFormat, false) => "输出格式",
            (MemoryKind::OutputFormat, true) => "output format",
        }
    }
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase", default)]
pub struct StructuredMemoryEntry {
    pub id: String,
    pub kind: MemoryKind,
    /// What the user says （家 / 妈妈 / 回复格式）.
    pub key: String,
    /// What it resolves to (address, real contact/app, format rule).
    pub value: String,
    /// Extra trigger words; the key itself always counts as a trigger.
    pub keywords: Vec<String>,
    pub enabled: bool,
}

impl Default for StructuredMemoryEntry {
    fn default() -> Self {
        Self {
            id: String::new(),
            kind: MemoryKind::AddressRoute,
            key: String::new(),
            value: String::new(),
            keywords: Vec::new(),
            enabled: true,
        }
    }
}

impl StructuredMemoryEntry {
    fn usable(&self) -> bool {
        self.enabled && !self.key.trim().is_empty() && !self.value.trim().is_empty()
    }

    fn hits(&self, lowered_input: &str) -> bool {
        if self.kind == MemoryKind::OutputFormat && self.keywords.is_empty() {
            return true;
        }
        std::iter::once(self.key.as_str())
            .chain(self.keywords.iter().map(String::as_str))
            .map(str::trim)
            .filter(|word| !word.is_empty())
            .any(|word| lowered_input.contains(&word.to_lowercase()))
    }
}

/// Parses the host JSON array. Malformed input yields no entries rather
/// than failing prompt assembly; unusable entries are dropped.
pub fn parse_entries(raw: &str) -> Vec<StructuredMemoryEntry> {
    let entries: Vec<StructuredMemoryEntry> = serde_json::from_str(raw).unwrap_or_default();
    entries.into_iter().filter(|entry| entry.usable()).collect()
}

/// Loads `structured_memory.json` next to `assistant_identity.json`
/// (same candidate paths as the identity/app-access sections).
pub fn load_entries(app_files_path: &str) -> Vec<StructuredMemoryEntry> {
    let mut candidates: Vec<String> = Vec::new();
    if !app_files_path.trim().is_empty() {
        candidates.push(format!(
            "{}/structured_memory.json",
            app_files_path.trim_end_matches('/')
        ));
        candidates.push(format!(
            "{}/app_flutter/structured_memory.json",
            app_files_path.trim_end_matches('/')
        ));
    }
    candidates.push("/data/user/0/app.operit/app_flutter/structured_memory.json".to_string());
    candidates.push("/data/user/0/app.operit/files/structured_memory.json".to_string());
    candidates
        .iter()
        .find_map(|path| std::fs::read_to_string(path).ok())
        .map(|raw| parse_entries(&raw))
        .unwrap_or_default()
}

/// Cap so a large memory file cannot flood the suffix every turn.
pub const MAX_INJECTED_ENTRIES: usize = 8;

/// Renders keyword-hit entries as a dynamic-suffix section. Order is
/// stable (kind, then key) so identical hits render identically.
/// Empty when nothing hits.
pub fn memory_suffix_section(
    entries: &[StructuredMemoryEntry],
    input: &str,
    use_english: bool,
) -> String {
    let lowered = input.to_lowercase();
    let mut hits: Vec<&StructuredMemoryEntry> = entries
        .iter()
        .filter(|entry| entry.usable() && entry.hits(&lowered))
        .collect();
    if hits.is_empty() {
        return String::new();
    }
    hits.sort_by(|a, b| {
        (a.kind as u8)
            .cmp(&(b.kind as u8))
            .then_with(|| a.key.cmp(&b.key))
            .then_with(|| a.id.cmp(&b.id))
    });
    hits.truncate(MAX_INJECTED_ENTRIES);
    let mut lines = vec![if use_english {
        "REMEMBERED (structured local memory, use directly, do not re-ask):".to_string()
    } else {
        "已记住（结构化本地记忆，直接用，不要重复问）：".to_string()
    }];
    for entry in hits {
        lines.push(format!(
            "- [{}] {} = {}",
            entry.kind.label(use_english),
            entry.key.trim(),
            entry.value.trim()
        ));
    }
    lines.join("\n")
}

#[cfg(test)]
mod tests {
    use super::*;

    fn sample() -> Vec<StructuredMemoryEntry> {
        parse_entries(
            r#"[
              {"id":"home","kind":"addressRoute","key":"家","value":"示例市示例路1号","keywords":["回家","路线"]},
              {"id":"mom","kind":"contactAppAlias","key":"妈妈","value":"微信联系人示例","keywords":[]},
              {"id":"fmt","kind":"outputFormat","key":"回复格式","value":"先结论后细节","keywords":[]},
              {"id":"off","kind":"addressRoute","key":"旧家","value":"不应出现","keywords":["旧家"],"enabled":false}
            ]"#,
        )
    }

    #[test]
    fn keyword_hit_injects_only_matching_entries() {
        let section = memory_suffix_section(&sample(), "帮我查回家的路线", false);
        assert!(section.contains("家 = 示例市示例路1号"));
        assert!(!section.contains("妈妈"));
        assert!(!section.contains("不应出现"));
    }

    #[test]
    fn alias_key_itself_is_a_trigger() {
        let section = memory_suffix_section(&sample(), "给妈妈发消息", false);
        assert!(section.contains("妈妈 = 微信联系人示例"));
    }

    #[test]
    fn output_format_without_keywords_is_always_injected() {
        let section = memory_suffix_section(&sample(), "你好", false);
        assert!(section.contains("先结论后细节"));
        assert!(!section.contains("示例市"));
    }

    #[test]
    fn malformed_json_yields_no_entries() {
        assert!(parse_entries("not json").is_empty());
        assert!(parse_entries("{}").is_empty());
        assert!(memory_suffix_section(&[], "回家", false).is_empty());
    }

    #[test]
    fn rendering_is_stable_and_capped() {
        let entries: Vec<_> = (0..20)
            .map(|i| StructuredMemoryEntry {
                id: format!("e{i}"),
                kind: MemoryKind::AddressRoute,
                key: format!("地点{i}"),
                value: format!("地址{i}"),
                keywords: vec!["地点".to_string()],
                enabled: true,
            })
            .collect();
        let first = memory_suffix_section(&entries, "去地点", false);
        let second = memory_suffix_section(&entries, "去地点", false);
        assert_eq!(first, second);
        assert_eq!(first.lines().count(), MAX_INJECTED_ENTRIES + 1);
    }
}

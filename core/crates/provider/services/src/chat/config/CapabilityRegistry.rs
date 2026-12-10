//! Capability registry: code decides which tools exist for the model
//! right now; the model does not get to choose a channel it may not use.
//! Each capability declares prerequisites (Shizuku running, accessibility
//! switch, target app allowed). Per turn, `available_tools` computes the
//! visible tool set; structured error codes let the model report instead
//! of guessing. Hard rules live here, not in the prompt.

use std::collections::HashMap;

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct CapabilityState {
    pub shizuku_running: bool,
    pub accessibility_enabled: bool,
    /// None = no app-access restriction configured.
    pub target_app_allowed: Option<bool>,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Prerequisite {
    ShizukuRunning,
    AccessibilityEnabled,
    TargetAppAllowed,
}

#[derive(Clone, Copy, Debug)]
pub struct Capability {
    pub tool: &'static str,
    pub prerequisites: &'static [Prerequisite],
}

pub const CAPABILITIES: &[Capability] = &[
    Capability { tool: "ui_read_screen", prerequisites: &[Prerequisite::ShizukuRunning] },
    Capability { tool: "ui_tap", prerequisites: &[Prerequisite::ShizukuRunning, Prerequisite::TargetAppAllowed] },
    Capability { tool: "ui_accessibility_tap", prerequisites: &[Prerequisite::AccessibilityEnabled, Prerequisite::TargetAppAllowed] },
    Capability { tool: "open_deep_link", prerequisites: &[Prerequisite::TargetAppAllowed] },
];

/// Structured error code for an unmet prerequisite (model reports, not retries blindly).
pub fn error_code(prereq: Prerequisite) -> &'static str {
    match prereq {
        Prerequisite::ShizukuRunning => "SHIZUKU_NOT_RUNNING",
        Prerequisite::AccessibilityEnabled => "ACCESSIBILITY_OFF",
        Prerequisite::TargetAppAllowed => "APP_NOT_ALLOWED",
    }
}

fn met(prereq: Prerequisite, state: &CapabilityState) -> bool {
    match prereq {
        Prerequisite::ShizukuRunning => state.shizuku_running,
        Prerequisite::AccessibilityEnabled => state.accessibility_enabled,
        Prerequisite::TargetAppAllowed => state.target_app_allowed.unwrap_or(true),
    }
}

/// First unmet prerequisite's error code, or None when the tool may run.
pub fn check(tool: &str, state: &CapabilityState) -> Option<&'static str> {
    CAPABILITIES.iter().find(|c| c.tool == tool).and_then(|c| {
        c.prerequisites.iter().find(|p| !met(**p, state)).map(|p| error_code(*p))
    })
}

/// tool_visibility map for the prompt/tool assembly: only tools whose
/// prerequisites are met are visible to the model this turn. In
/// Shizuku-only mode the accessibility tool is absent, so the model
/// cannot habitually call it.
pub fn tool_visibility(state: &CapabilityState) -> HashMap<String, bool> {
    CAPABILITIES.iter().map(|c| {
        (c.tool.to_string(), c.prerequisites.iter().all(|p| met(*p, state)))
    }).collect()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn shizuku_only_hides_accessibility_tool() {
        let state = CapabilityState { shizuku_running: true, accessibility_enabled: false, target_app_allowed: None };
        let vis = tool_visibility(&state);
        assert_eq!(vis.get("ui_accessibility_tap"), Some(&false));
        assert_eq!(vis.get("ui_tap"), Some(&true));
        assert_eq!(check("ui_accessibility_tap", &state), Some("ACCESSIBILITY_OFF"));
    }

    #[test]
    fn shizuku_down_reports_structured_code() {
        let state = CapabilityState::default();
        assert_eq!(check("ui_read_screen", &state), Some("SHIZUKU_NOT_RUNNING"));
        assert_eq!(tool_visibility(&state).get("ui_read_screen"), Some(&false));
    }

    #[test]
    fn disallowed_app_blocks_tap_and_deep_link() {
        let state = CapabilityState { shizuku_running: true, accessibility_enabled: true, target_app_allowed: Some(false) };
        assert_eq!(check("ui_tap", &state), Some("APP_NOT_ALLOWED"));
        assert_eq!(check("open_deep_link", &state), Some("APP_NOT_ALLOWED"));
    }
}

//! Capability registry: code decides which tools exist for the model
//! right now; the model does not get to choose a channel it may not use.
//! Each capability declares prerequisites (Shizuku running, accessibility
//! switch, target app allowed). Per turn, `available_tools` computes the
//! visible tool set; structured error codes let the model report instead
//! of guessing. Hard rules live here, not in the prompt.
//!
//! Wiring (stage47): the host (Flutter/Kotlin) probes the device once per
//! turn and hands Rust a [`CapabilitySnapshot`] as JSON in
//! `prompt_metadata["capabilitySnapshot"]`; `EnhancedAIService`'s prompt
//! composer parses it and feeds [`tool_visibility_from_snapshot`] into
//! `SystemPromptOptions::tool_visibility`. Snapshot JSON is camelCase,
//! e.g. `{"capturedAtMs":1733800000000,"shizukuRunning":true,
//! "shizukuUiServerAlive":true,"accessibilityEnabled":false,
//! "deepLinkResolvable":true,"microphonePermission":true,
//! "overlayPermission":true,"targetAppAllowed":null,
//! "foregroundPackage":"com.autonavi.minimap"}`. Unknown fields are
//! ignored and missing booleans default to `false` (fail closed), so an
//! older host build can only hide tools, never expose a dead channel.

use std::collections::HashMap;

use serde::{Deserialize, Serialize};

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct CapabilityState {
    pub shizuku_running: bool,
    pub accessibility_enabled: bool,
    /// None = no app-access restriction configured.
    pub target_app_allowed: Option<bool>,
}

/// One host-probed snapshot of everything tool availability depends on.
/// Booleans are fail-closed (`false` = not proven available); the
/// timestamp lets callers reject a stale probe instead of trusting it.
#[derive(Clone, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase", default)]
pub struct CapabilitySnapshot {
    /// Host clock, epoch milliseconds, when the probe ran. 0 = unknown.
    pub captured_at_ms: i64,
    /// Shizuku service process is up and bound.
    pub shizuku_running: bool,
    /// The Shizuku UiServer (shell-identity UiAutomation) answered a ping.
    /// `shizuku_running` alone does not prove the UI channel works.
    pub shizuku_ui_server_alive: bool,
    /// User enabled the accessibility channel in Settings.
    pub accessibility_enabled: bool,
    /// A deep-link / intent handler resolved for the target app.
    /// None = not probed this turn (treated as resolvable, the deep-link
    /// attempt itself is the probe; failure is `Reroute`, see below).
    pub deep_link_resolvable: Option<bool>,
    pub microphone_permission: bool,
    /// SYSTEM_ALERT_WINDOW granted, floating overlay may be shown.
    pub overlay_permission: bool,
    /// None = no app-access restriction configured.
    pub target_app_allowed: Option<bool>,
    /// Dynamic context only; never part of the fixed prompt prefix.
    pub foreground_package: Option<String>,
}

impl CapabilitySnapshot {
    /// Parses the host JSON. Malformed input yields `None` (caller falls
    /// back to legacy behaviour) instead of a half-trusted snapshot.
    pub fn from_json(raw: &str) -> Option<Self> {
        serde_json::from_str(raw).ok()
    }

    /// Age of the probe, or `None` when the host sent no timestamp.
    pub fn age_ms(&self, now_ms: i64) -> Option<i64> {
        if self.captured_at_ms <= 0 {
            None
        } else {
            Some(now_ms.saturating_sub(self.captured_at_ms))
        }
    }

    /// Fresh enough to decide tool visibility. Unknown age is stale:
    /// hiding a tool for one turn beats offering a dead channel.
    pub fn is_fresh(&self, now_ms: i64, max_age_ms: i64) -> bool {
        self.age_ms(now_ms).is_some_and(|age| (0..=max_age_ms).contains(&age))
    }

    /// The UI channel is usable only when Shizuku is up *and* its
    /// UiServer answered; either one alone has produced false success.
    pub fn shizuku_ui_alive(&self) -> bool {
        self.shizuku_running && self.shizuku_ui_server_alive
    }

    pub fn to_state(&self) -> CapabilityState {
        CapabilityState {
            shizuku_running: self.shizuku_ui_alive(),
            accessibility_enabled: self.accessibility_enabled,
            target_app_allowed: self.target_app_allowed,
        }
    }
}

/// Default probe lifetime: one turn's assembly, not a session.
pub const SNAPSHOT_MAX_AGE_MS: i64 = 30_000;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Prerequisite {
    ShizukuRunning,
    ShizukuUiServerAlive,
    AccessibilityEnabled,
    TargetAppAllowed,
    DeepLinkResolvable,
    MicrophonePermission,
    OverlayPermission,
}

#[derive(Clone, Copy, Debug)]
pub struct Capability {
    pub tool: &'static str,
    pub prerequisites: &'static [Prerequisite],
}

pub const CAPABILITIES: &[Capability] = &[
    Capability { tool: "ui_read_screen", prerequisites: &[Prerequisite::ShizukuRunning, Prerequisite::ShizukuUiServerAlive] },
    Capability { tool: "ui_tap", prerequisites: &[Prerequisite::ShizukuRunning, Prerequisite::ShizukuUiServerAlive, Prerequisite::TargetAppAllowed] },
    Capability { tool: "ui_accessibility_tap", prerequisites: &[Prerequisite::AccessibilityEnabled, Prerequisite::TargetAppAllowed] },
    Capability { tool: "open_deep_link", prerequisites: &[Prerequisite::TargetAppAllowed, Prerequisite::DeepLinkResolvable] },
    Capability { tool: "open_map_route", prerequisites: &[Prerequisite::TargetAppAllowed, Prerequisite::DeepLinkResolvable] },
    Capability { tool: "voice_input", prerequisites: &[Prerequisite::MicrophonePermission] },
    Capability { tool: "floating_overlay", prerequisites: &[Prerequisite::OverlayPermission] },
];

/// How a failure must be handled. This is code policy, not a suggestion
/// the model may negotiate with.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum ErrorClass {
    /// Transient; retrying the same call may succeed (bounded retries).
    Retryable,
    /// This channel failed but another may work (deep link dead -> Shizuku
    /// UI, channel timeout -> re-probe then reroute). Retry *differently*.
    Reroute,
    /// A prerequisite the user/host must fix (Shizuku off, permission not
    /// granted, app switched off). Never retry; report immediately.
    HardMissing,
}

impl ErrorClass {
    pub fn may_retry(self) -> bool {
        matches!(self, ErrorClass::Retryable | ErrorClass::Reroute)
    }
    /// Hard-missing failures go straight to the user, no silent retries.
    pub fn report_immediately(self) -> bool {
        matches!(self, ErrorClass::HardMissing)
    }
}

/// Structured error: stable code plus its handling class.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct CapabilityError {
    pub code: &'static str,
    pub class: ErrorClass,
}

impl CapabilityError {
    pub fn may_retry(&self) -> bool {
        self.class.may_retry()
    }
    pub fn report_immediately(&self) -> bool {
        self.class.report_immediately()
    }
}

/// Structured error code for an unmet prerequisite (model reports, not retries blindly).
pub fn error_code(prereq: Prerequisite) -> &'static str {
    match prereq {
        Prerequisite::ShizukuRunning => "SHIZUKU_NOT_RUNNING",
        Prerequisite::ShizukuUiServerAlive => "SHIZUKU_UI_SERVER_DEAD",
        Prerequisite::AccessibilityEnabled => "ACCESSIBILITY_OFF",
        Prerequisite::TargetAppAllowed => "APP_NOT_ALLOWED",
        Prerequisite::DeepLinkResolvable => "DEEP_LINK_UNRESOLVABLE",
        Prerequisite::MicrophonePermission => "MIC_PERMISSION_DENIED",
        Prerequisite::OverlayPermission => "OVERLAY_PERMISSION_DENIED",
    }
}

/// Class of an unmet prerequisite. A dead UiServer while Shizuku itself
/// is up is reroutable (restart/re-pair the channel, or fall back); a
/// missing permission or a switched-off app is not fixable by retrying.
pub fn prerequisite_error(prereq: Prerequisite) -> CapabilityError {
    let class = match prereq {
        Prerequisite::ShizukuUiServerAlive | Prerequisite::DeepLinkResolvable => {
            ErrorClass::Reroute
        }
        Prerequisite::ShizukuRunning
        | Prerequisite::AccessibilityEnabled
        | Prerequisite::TargetAppAllowed
        | Prerequisite::MicrophonePermission
        | Prerequisite::OverlayPermission => ErrorClass::HardMissing,
    };
    CapabilityError { code: error_code(prereq), class }
}

/// Classifies a runtime failure code returned by a tool/channel, so the
/// retry policy is decided in code even for failures no snapshot foresaw.
/// Unknown codes are `Retryable` (bounded by the anti-loop budget).
pub fn classify_failure_code(code: &str) -> ErrorClass {
    match code {
        // Channel hung or the target app ignored the deep link: the same
        // call again is pointless, another channel may work.
        "CHANNEL_TIMEOUT" | "UI_SERVER_TIMEOUT" | "DEEP_LINK_NO_RESPONSE"
        | "DEEP_LINK_UNRESOLVABLE" | "SHIZUKU_UI_SERVER_DEAD" => ErrorClass::Reroute,
        // Only the user/host can fix these; retrying just burns the budget.
        "SHIZUKU_NOT_RUNNING" | "ACCESSIBILITY_OFF" | "APP_NOT_ALLOWED"
        | "MIC_PERMISSION_DENIED" | "OVERLAY_PERMISSION_DENIED"
        | "PERMISSION_DENIED" => ErrorClass::HardMissing,
        _ => ErrorClass::Retryable,
    }
}

fn met(prereq: Prerequisite, state: &CapabilityState) -> bool {
    match prereq {
        // Legacy state has no separate UiServer probe; `shizuku_running`
        // there already means "channel usable" (see `to_state`).
        Prerequisite::ShizukuRunning | Prerequisite::ShizukuUiServerAlive => {
            state.shizuku_running
        }
        Prerequisite::AccessibilityEnabled => state.accessibility_enabled,
        Prerequisite::TargetAppAllowed => state.target_app_allowed.unwrap_or(true),
        // Not probed in legacy state; the attempt itself is the probe.
        Prerequisite::DeepLinkResolvable => true,
        Prerequisite::MicrophonePermission | Prerequisite::OverlayPermission => true,
    }
}

fn met_snapshot(prereq: Prerequisite, snapshot: &CapabilitySnapshot) -> bool {
    match prereq {
        Prerequisite::ShizukuRunning => snapshot.shizuku_running,
        Prerequisite::ShizukuUiServerAlive => snapshot.shizuku_ui_server_alive,
        Prerequisite::AccessibilityEnabled => snapshot.accessibility_enabled,
        Prerequisite::TargetAppAllowed => snapshot.target_app_allowed.unwrap_or(true),
        Prerequisite::DeepLinkResolvable => snapshot.deep_link_resolvable.unwrap_or(true),
        Prerequisite::MicrophonePermission => snapshot.microphone_permission,
        Prerequisite::OverlayPermission => snapshot.overlay_permission,
    }
}

/// First unmet prerequisite's error code, or None when the tool may run.
pub fn check(tool: &str, state: &CapabilityState) -> Option<&'static str> {
    CAPABILITIES.iter().find(|c| c.tool == tool).and_then(|c| {
        c.prerequisites.iter().find(|p| !met(**p, state)).map(|p| error_code(*p))
    })
}

/// Like [`check`], against a snapshot, with the handling class attached.
pub fn check_snapshot(tool: &str, snapshot: &CapabilitySnapshot) -> Option<CapabilityError> {
    CAPABILITIES.iter().find(|c| c.tool == tool).and_then(|c| {
        c.prerequisites
            .iter()
            .find(|p| !met_snapshot(**p, snapshot))
            .map(|p| prerequisite_error(*p))
    })
}

/// One blocked tool and why, for the dynamic prompt suffix / overlay.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct BlockedTool {
    pub tool: &'static str,
    pub error: CapabilityError,
}

/// Tool set computed from one snapshot: what the model may call this
/// turn, and what is blocked with which structured error.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct AvailableTools {
    pub visible: Vec<&'static str>,
    pub blocked: Vec<BlockedTool>,
}

pub fn available_tools(snapshot: &CapabilitySnapshot) -> AvailableTools {
    let mut result = AvailableTools::default();
    for capability in CAPABILITIES {
        match capability
            .prerequisites
            .iter()
            .find(|p| !met_snapshot(**p, snapshot))
        {
            None => result.visible.push(capability.tool),
            Some(prereq) => result.blocked.push(BlockedTool {
                tool: capability.tool,
                error: prerequisite_error(*prereq),
            }),
        }
    }
    result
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

/// Snapshot version of [`tool_visibility`]; this is the map the prompt
/// composer merges into `SystemPromptOptions::tool_visibility`.
pub fn tool_visibility_from_snapshot(snapshot: &CapabilitySnapshot) -> HashMap<String, bool> {
    CAPABILITIES.iter().map(|c| {
        (
            c.tool.to_string(),
            c.prerequisites.iter().all(|p| met_snapshot(*p, snapshot)),
        )
    }).collect()
}

/// Short dynamic-suffix section telling the model which channels are
/// blocked and that hard-missing ones must be reported, not retried.
/// Dynamic (depends on the snapshot), so it must never enter the fixed
/// prompt prefix. Empty when nothing is blocked.
pub fn blocked_tools_section(snapshot: &CapabilitySnapshot, use_english: bool) -> String {
    // Accessibility is the optional channel: when Shizuku UI is alive,
    // its absence is the intended Shizuku-only mode, not a hard missing
    // failure to report. Only surface it when no UI channel works.
    let blocked: Vec<_> = available_tools(snapshot)
        .blocked
        .into_iter()
        .filter(|item| item.tool != "ui_accessibility_tap" || !snapshot.shizuku_ui_alive())
        .collect();
    if blocked.is_empty() {
        return String::new();
    }
    let mut lines = vec![if use_english {
        "CHANNEL STATUS (probed this turn):".to_string()
    } else {
        "通道状态（本轮探测）：".to_string()
    }];
    for item in blocked {
        let action = match (item.error.class, use_english) {
            (ErrorClass::HardMissing, true) => {
                "hard missing: do not retry, report to the user at once"
            }
            (ErrorClass::HardMissing, false) => "硬缺失：不要重试，立即向用户汇报",
            (ErrorClass::Reroute, true) => "reroute via another channel, do not repeat as-is",
            (ErrorClass::Reroute, false) => "换通道重试，不要原样重复",
            (ErrorClass::Retryable, true) => "transient: bounded retry allowed",
            (ErrorClass::Retryable, false) => "暂时性：可有限重试",
        };
        lines.push(format!("- {} unavailable [{}]: {}", item.tool, item.error.code, action));
    }
    lines.join("\n")
}

#[cfg(test)]
mod tests {
    use super::*;

    fn alive_snapshot() -> CapabilitySnapshot {
        CapabilitySnapshot {
            captured_at_ms: 1_000_000,
            shizuku_running: true,
            shizuku_ui_server_alive: true,
            accessibility_enabled: false,
            deep_link_resolvable: Some(true),
            microphone_permission: true,
            overlay_permission: true,
            target_app_allowed: None,
            foreground_package: None,
        }
    }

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

    #[test]
    fn snapshot_requires_ui_server_not_just_shizuku() {
        let mut snapshot = alive_snapshot();
        snapshot.shizuku_ui_server_alive = false;
        let tools = available_tools(&snapshot);
        assert!(!tools.visible.contains(&"ui_tap"));
        assert!(tools.visible.contains(&"open_map_route"));
        let error = check_snapshot("ui_tap", &snapshot).expect("ui_tap blocked");
        assert_eq!(error.code, "SHIZUKU_UI_SERVER_DEAD");
        assert_eq!(error.class, ErrorClass::Reroute);
        assert!(error.may_retry());
        assert!(!error.report_immediately());
        assert!(!snapshot.to_state().shizuku_running);
    }

    #[test]
    fn hard_missing_never_retries_and_reports_at_once() {
        let snapshot = CapabilitySnapshot::default();
        for tool in ["ui_read_screen", "voice_input", "floating_overlay"] {
            let error = check_snapshot(tool, &snapshot).expect("blocked by default");
            assert_eq!(error.class, ErrorClass::HardMissing, "{tool}");
            assert!(!error.may_retry(), "{tool}");
            assert!(error.report_immediately(), "{tool}");
        }
        assert_eq!(
            check_snapshot("voice_input", &snapshot).unwrap().code,
            "MIC_PERMISSION_DENIED"
        );
        assert_eq!(
            check_snapshot("floating_overlay", &snapshot).unwrap().code,
            "OVERLAY_PERMISSION_DENIED"
        );
    }

    #[test]
    fn unprobed_deep_link_stays_visible_but_dead_one_reroutes() {
        let mut snapshot = alive_snapshot();
        snapshot.deep_link_resolvable = None;
        assert!(available_tools(&snapshot).visible.contains(&"open_map_route"));
        snapshot.deep_link_resolvable = Some(false);
        let error = check_snapshot("open_map_route", &snapshot).expect("blocked");
        assert_eq!(error.code, "DEEP_LINK_UNRESOLVABLE");
        assert_eq!(error.class, ErrorClass::Reroute);
    }

    #[test]
    fn runtime_failure_codes_classify_by_handling() {
        assert_eq!(classify_failure_code("CHANNEL_TIMEOUT"), ErrorClass::Reroute);
        assert_eq!(classify_failure_code("DEEP_LINK_NO_RESPONSE"), ErrorClass::Reroute);
        assert_eq!(classify_failure_code("SHIZUKU_NOT_RUNNING"), ErrorClass::HardMissing);
        assert_eq!(classify_failure_code("MIC_PERMISSION_DENIED"), ErrorClass::HardMissing);
        assert_eq!(classify_failure_code("SCREEN_READ_FAILED"), ErrorClass::Retryable);
    }

    #[test]
    fn snapshot_json_round_trips_and_fails_closed() {
        let raw = r#"{"capturedAtMs":1000000,"shizukuRunning":true,"shizukuUiServerAlive":true,"microphonePermission":true,"foregroundPackage":"com.autonavi.minimap","futureField":1}"#;
        let snapshot = CapabilitySnapshot::from_json(raw).expect("valid snapshot");
        assert!(snapshot.shizuku_ui_alive());
        assert!(snapshot.microphone_permission);
        // Missing booleans default to false, never to available.
        assert!(!snapshot.overlay_permission);
        assert_eq!(snapshot.foreground_package.as_deref(), Some("com.autonavi.minimap"));
        assert!(CapabilitySnapshot::from_json("not json").is_none());
        let encoded = serde_json::to_string(&snapshot).unwrap();
        assert_eq!(CapabilitySnapshot::from_json(&encoded), Some(snapshot));
    }

    #[test]
    fn snapshot_freshness_uses_timestamp() {
        let snapshot = alive_snapshot();
        assert!(snapshot.is_fresh(1_000_000 + SNAPSHOT_MAX_AGE_MS, SNAPSHOT_MAX_AGE_MS));
        assert!(!snapshot.is_fresh(1_000_000 + SNAPSHOT_MAX_AGE_MS + 1, SNAPSHOT_MAX_AGE_MS));
        assert!(!CapabilitySnapshot::default().is_fresh(1_000_000, SNAPSHOT_MAX_AGE_MS));
    }

    #[test]
    fn blocked_section_marks_hard_missing_for_report() {
        let section = blocked_tools_section(&CapabilitySnapshot::default(), false);
        assert!(section.contains("SHIZUKU_NOT_RUNNING"));
        assert!(section.contains("不要重试，立即向用户汇报"));
        // Shizuku-only mode: accessibility off is intended, not reported.
        assert!(blocked_tools_section(&alive_snapshot(), false).is_empty());
    }
}

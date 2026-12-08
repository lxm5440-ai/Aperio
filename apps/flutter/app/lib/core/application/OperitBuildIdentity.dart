// ignore_for_file: file_names

import 'package:flutter/foundation.dart';

/// Matches the development identity selected by the native Debug build.
const operitDebugVariant = kDebugMode;

/// Identifies this application in Flutter surfaces and browser window titles.
const operitAppDisplayName = operitDebugVariant ? 'Operit2 Debug' : 'Operit2';

/// Acceptance marker for the v2.1.2+68 round. Shown at the top-left of
/// the chat page and in Settings so the user can confirm the new build
/// is installed: Shizuku UiAutomation screen reading without the
/// accessibility service, plus Shizuku certificate/pairing self-healing.
/// Keep in sync with pubspec.yaml version (tools/build_scripts/
/// preflight_check.py enforces this before the full build starts).
const operitBuildMarker = 'v2.1.2+68 无障碍-free·Shizuku 自愈';

// ignore_for_file: file_names

import 'package:flutter/foundation.dart';

/// Matches the development identity selected by the native Debug build.
const operitDebugVariant = kDebugMode;

/// Identifies this application in Flutter surfaces and browser window titles.
const operitAppDisplayName = operitDebugVariant ? 'Aperio Debug' : 'Aperio';

/// Acceptance marker for the v2.2.2+78 round. Shown at the top-left of
/// the chat page and in Settings so the user can confirm the new build
/// is installed: wake word goes straight into listening (no tap
/// needed) and replies auto-read behind a Settings toggle.
/// Keep in sync with pubspec.yaml version (tools/build_scripts/
/// preflight_check.py enforces this before the full build starts).
const operitBuildMarker = 'v2.2.2+78 Aperio·仅Shizuku模式';

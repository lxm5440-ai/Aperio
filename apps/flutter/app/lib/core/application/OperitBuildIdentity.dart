// ignore_for_file: file_names

import 'package:flutter/foundation.dart';

/// Matches the development identity selected by the native Debug build.
const operitDebugVariant = kDebugMode;

/// Identifies this application in Flutter surfaces and browser window titles.
const operitAppDisplayName = operitDebugVariant ? 'Aperio Debug' : 'Aperio';

/// Acceptance marker. Shown at the top-left of the chat page and in
/// Settings so the user can confirm the new build is installed.
/// Keep in sync with pubspec.yaml version (tools/build_scripts/
/// preflight_check.py enforces this before the full build starts).
const operitBuildMarker = 'v2.3.30+116 Aperio·定位分层防绕圈任务日志';

// ignore_for_file: file_names

import 'package:flutter/foundation.dart';

/// Matches the development identity selected by the native Debug build.
const operitDebugVariant = kDebugMode;

/// Identifies this application in Flutter surfaces and browser window titles.
const operitAppDisplayName = operitDebugVariant ? 'Operit2 Debug' : 'Operit2';

/// Acceptance marker for the 2026-12-08 next-round merge. Shown at the
/// top-left of the chat page and in Settings so the user can confirm the
/// new build is installed: WeChat-style dual avatars, anti-repeat device
/// operation, floating operation mini-window, wallpaper contrast fix.
const operitBuildMarker = 'v2.1.1+67 双头像·悬浮小窗·防打转';

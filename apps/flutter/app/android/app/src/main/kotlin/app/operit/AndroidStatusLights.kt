package app.operit

import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.provider.Settings

/**
 * Native side of the Dart status lights （状态灯自检）: battery
 * whitelist, autostart/background limits, overlay permission and
 * Shizuku authorization, each with a jump-to-settings intent.
 * Per-skin pages come from AndroidDeviceProfile (Samsung/Xiaomi/
 * Huawei/OPPO/vivo/...), generic Android settings are the fallback. Statuses are honest strings:
 * "granted" / "missing" / "unavailable" / "unknown" — autostart has
 * no readable API on Samsung (it lives in the per-app battery page:
 * 不受限制 / 永不休眠）, so it reports "unknown" rather than faking a
 * green light, and its jump target is that same battery page.
 */
internal object AndroidStatusLights {
    const val KEY_BATTERY = "batteryWhitelist"
    const val KEY_AUTOSTART = "autostart"
    const val KEY_OVERLAY = "overlay"
    const val KEY_SHIZUKU = "shizuku"
    const val KEY_ACCESSIBILITY = "accessibility"

    /** Whether any accessibility service of this app is enabled. */
    private fun accessibilityEnabled(context: Context): Boolean {
        val enabled = Settings.Secure.getString(
            context.contentResolver,
            Settings.Secure.ENABLED_ACCESSIBILITY_SERVICES,
        ).orEmpty()
        // Companion service may live in its own package; match ours.
        return enabled.split(':').any { it.contains("operit", ignoreCase = true) }
    }

    /** Channel-safe nested map for Dart: key -> {status, detail}. */
    fun status(context: Context): Map<String, Any?> {
        val shizuku = try {
            AndroidPrivilegeAuthorization.shizukuAuthorizationStatus()
        } catch (_: Exception) {
            ShizukuAuthorizationStatus.Unavailable
        }
        return mapOf(
            "manufacturer" to Build.MANUFACTURER,
            "device" to AndroidDeviceProfile.summary(context),
            "voiceSessionState" to WakeWordService.voiceSessionState.name,
            KEY_BATTERY to mapOf(
                "status" to if (isIgnoringBatteryOptimizations(context)) {
                    "granted"
                } else {
                    "missing"
                },
                "detail" to AndroidDeviceProfile.guidance("battery", context),
            ),
            KEY_AUTOSTART to mapOf(
                // No public API reads One UI background limits; the
                // user confirms on the battery page we jump to.
                "status" to "unknown",
                "detail" to AndroidDeviceProfile.guidance("autostart", context),
            ),
            KEY_OVERLAY to mapOf(
                "status" to if (Settings.canDrawOverlays(context)) {
                    "granted"
                } else {
                    "missing"
                },
                "detail" to AndroidDeviceProfile.guidance("overlay", context),
            ),
            KEY_SHIZUKU to mapOf(
                "status" to when (shizuku) {
                    ShizukuAuthorizationStatus.Authorized -> "granted"
                    ShizukuAuthorizationStatus.Missing -> "missing"
                    ShizukuAuthorizationStatus.Unavailable -> "unavailable"
                },
                "detail" to when (shizuku) {
                    ShizukuAuthorizationStatus.Authorized -> "Shizuku 已运行并授权"
                    ShizukuAuthorizationStatus.Missing -> "Shizuku 已运行但未授权本应用"
                    ShizukuAuthorizationStatus.Unavailable ->
                        "Shizuku 未运行（或未安装），点开后按引导启动/配对"
                },
            ),
            KEY_ACCESSIBILITY to mapOf(
                // Optional channel: off is the expected default
                // (Shizuku-only), so report unknown rather than bad.
                "status" to if (accessibilityEnabled(context)) {
                    "granted"
                } else {
                    "unknown"
                },
                "detail" to AndroidDeviceProfile.guidance("accessibility", context),
            ),
        )
    }

    /**
     * Opens the settings page for [key]; true when a page opened.
     * Candidates are tried in order and only resolvable intents run,
     * so a missing Samsung page falls through to the generic one.
     */
    fun openSetting(context: Context, key: String): Boolean {
        val candidates: List<Intent?> = when (key) {
            // Per-skin pages first, generic Android fallback inside
            // AndroidDeviceProfile (unknown skin = generic only).
            KEY_BATTERY -> AndroidDeviceProfile.settingIntents(context, "battery")
            KEY_AUTOSTART -> AndroidDeviceProfile.settingIntents(context, "autostart")
            KEY_OVERLAY -> AndroidDeviceProfile.settingIntents(context, "overlay")
            KEY_ACCESSIBILITY ->
                AndroidDeviceProfile.settingIntents(context, "accessibility")
            KEY_SHIZUKU -> listOf(
                context.packageManager
                    .getLaunchIntentForPackage("moe.shizuku.privileged.api"),
                Intent(
                    Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                    Uri.fromParts("package", context.packageName, null),
                ),
            )
            else -> return false
        }
        for (intent in candidates) {
            if (intent == null) continue
            if (intent.resolveActivity(context.packageManager) == null) continue
            try {
                context.startActivity(
                    intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
                )
                return true
            } catch (_: Exception) {
                // Try the next candidate.
            }
        }
        return false
    }
}

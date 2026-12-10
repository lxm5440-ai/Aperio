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
 * Samsung One UI pages are tried first where they exist, generic
 * Android settings are the fallback. Statuses are honest strings:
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

    private fun isSamsung(): Boolean =
        Build.MANUFACTURER.equals("samsung", ignoreCase = true)

    /** Channel-safe nested map for Dart: key -> {status, detail}. */
    fun status(context: Context): Map<String, Any?> {
        val shizuku = try {
            AndroidPrivilegeAuthorization.shizukuAuthorizationStatus()
        } catch (_: Exception) {
            ShizukuAuthorizationStatus.Unavailable
        }
        return mapOf(
            "manufacturer" to Build.MANUFACTURER,
            "voiceSessionState" to WakeWordService.voiceSessionState.name,
            KEY_BATTERY to mapOf(
                "status" to if (isIgnoringBatteryOptimizations(context)) {
                    "granted"
                } else {
                    "missing"
                },
                "detail" to if (isSamsung()) {
                    "三星：电池页选「不受限制」，并把应用加入「永不休眠」"
                } else {
                    "允许忽略电池优化，后台唤醒才不会被杀"
                },
            ),
            KEY_AUTOSTART to mapOf(
                // No public API reads One UI background limits; the
                // user confirms on the battery page we jump to.
                "status" to "unknown",
                "detail" to if (isSamsung()) {
                    "三星无自启动开关：在电池页确认「不受限制/永不休眠」即等效放行"
                } else {
                    "系统无统一自启动状态接口，请在应用详情里确认后台权限"
                },
            ),
            KEY_OVERLAY to mapOf(
                "status" to if (Settings.canDrawOverlays(context)) {
                    "granted"
                } else {
                    "missing"
                },
                "detail" to "悬浮窗权限决定唤醒后能否停留在语音小窗",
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
        )
    }

    /**
     * Opens the settings page for [key]; true when a page opened.
     * Candidates are tried in order and only resolvable intents run,
     * so a missing Samsung page falls through to the generic one.
     */
    fun openSetting(context: Context, key: String): Boolean {
        val candidates: List<Intent?> = when (key) {
            KEY_BATTERY -> batteryWhitelistIntents(context)
            KEY_AUTOSTART -> listOf(
                // One UI: per-app battery page holds 不受限制/永不休眠.
                appBatteryUsageIntent(context),
                Intent(
                    Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                    Uri.fromParts("package", context.packageName, null),
                ),
            )
            KEY_OVERLAY -> listOf(
                Intent(
                    Settings.ACTION_MANAGE_OVERLAY_PERMISSION,
                    Uri.parse("package:${context.packageName}"),
                ),
                Intent(Settings.ACTION_MANAGE_OVERLAY_PERMISSION),
            )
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

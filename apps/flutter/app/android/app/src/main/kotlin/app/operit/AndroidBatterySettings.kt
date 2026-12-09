package app.operit

import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.PowerManager
import android.provider.Settings

/** Resolves the system battery usage page for this application. */
internal fun appBatteryUsageIntent(context: Context): Intent? = Intent(
    "android.settings.VIEW_ADVANCED_POWER_USAGE_DETAIL",
    Uri.fromParts("package", context.packageName, null),
).setPackage("com.android.settings").takeIf { it.resolveActivity(context.packageManager) != null }

/** Whether Android already exempts this app from battery optimization. */
internal fun isIgnoringBatteryOptimizations(context: Context): Boolean {
    if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M) return true
    val power = context.getSystemService(PowerManager::class.java) ?: return false
    return power.isIgnoringBatteryOptimizations(context.packageName)
}

/**
 * Battery-whitelist intents in the order the Samsung guide tries them:
 * the direct exemption prompt first (one tap, works on One UI), then the
 * per-app battery usage page where Samsung exposes 不受限制 / 永不休眠，
 * then the generic optimization list as a last resort. Only intents that
 * resolve on this device are returned.
 */
internal fun batteryWhitelistIntents(context: Context): List<Intent> {
    val candidates = listOf(
        Intent(
            Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS,
            Uri.fromParts("package", context.packageName, null),
        ),
        appBatteryUsageIntent(context),
        Intent(Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS),
        Intent(
            Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
            Uri.fromParts("package", context.packageName, null),
        ),
    )
    return candidates.filterNotNull().filter {
        it.resolveActivity(context.packageManager) != null
    }
}

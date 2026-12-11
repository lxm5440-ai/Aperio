package app.operit

import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.provider.Settings
import kotlin.math.min

/**
 * Device recognition for per-model adaptation: brand/model/Android
 * version/ROM skin from Build fields plus vendor system properties,
 * and screen size for phone/tablet layout decisions.
 *
 * Settings guidance and jump targets differ a lot between skins
 * (Samsung One UI has no autostart switch, Xiaomi/Huawei/OPPO/vivo
 * hide autostart and background limits in their own managers), so
 * the status lights ask this profile instead of hard-coding Samsung.
 * Unknown devices fall back to generic Android settings pages and
 * say so honestly. Every vendor intent is resolve-checked by the
 * caller, so a wrong component simply falls through to generic.
 */
internal object AndroidDeviceProfile {

    enum class Skin(val label: String) {
        SAMSUNG("定制 Android"),
        XIAOMI("小米澎湃/MIUI"),
        HUAWEI("华为鸿蒙/EMUI"),
        HONOR("荣耀 MagicOS"),
        OPPO("OPPO ColorOS"),
        VIVO("vivo OriginOS"),
        ONEPLUS("一加 ColorOS"),
        REALME("真我 realme UI"),
        GOOGLE("原生 Android"),
        GENERIC("通用 Android（未识别皮肤）"),
    }

    private fun sysProp(name: String): String = try {
        val clazz = Class.forName("android.os.SystemProperties")
        val get = clazz.getMethod("get", String::class.java, String::class.java)
        (get.invoke(null, name, "") as? String).orEmpty()
    } catch (_: Exception) {
        ""
    }

    /** User-typed model from Settings （设备型号）, empty = auto-detect. */
    fun modelOverride(context: Context): String {
        val candidates = listOf(
            java.io.File(context.filesDir, "assistant_identity.json"),
            java.io.File(context.filesDir, "app_flutter/assistant_identity.json"),
        )
        for (file in candidates) {
            try {
                if (!file.exists()) continue
                val value = org.json.JSONObject(file.readText())
                    .optString("deviceModelOverride", "").trim()
                if (value.isNotEmpty()) return value
            } catch (_: Exception) {
            }
        }
        return ""
    }

    /** Skin implied by a user-typed model name, null = no clue. */
    private fun skinFromModelName(name: String): Skin? {
        val n = name.lowercase()
        return when {
            listOf("samsung", "galaxy", "三星", "sm-").any { n.contains(it) } ->
                Skin.SAMSUNG
            listOf("xiaomi", "redmi", "poco", "小米", "红米").any { n.contains(it) } ->
                Skin.XIAOMI
            listOf("huawei", "华为", "mate", "nova").any { n.contains(it) } ->
                Skin.HUAWEI
            listOf("honor", "荣耀").any { n.contains(it) } -> Skin.HONOR
            listOf("oneplus", "一加").any { n.contains(it) } -> Skin.ONEPLUS
            listOf("realme", "真我").any { n.contains(it) } -> Skin.REALME
            listOf("oppo", "find x", "reno").any { n.contains(it) } -> Skin.OPPO
            listOf("vivo", "iqoo").any { n.contains(it) } -> Skin.VIVO
            n.contains("pixel") -> Skin.GOOGLE
            else -> null
        }
    }

    fun skin(context: Context? = null): Skin {
        // A user-typed model wins over Build fields, so a ported ROM
        // or a generic reported model still adapts to the real phone.
        if (context != null) {
            skinFromModelName(modelOverride(context))?.let { return it }
        }
        val maker = Build.MANUFACTURER.lowercase()
        val brand = Build.BRAND.lowercase()
        return when {
            maker.contains("samsung") || sysProp("ro.build.version.oneui").isNotEmpty() ->
                Skin.SAMSUNG
            maker.contains("huawei") ||
                sysProp("ro.build.version.emui").isNotEmpty() ||
                sysProp("hw_sc.build.platform.version").isNotEmpty() -> Skin.HUAWEI
            maker.contains("honor") || brand.contains("honor") -> Skin.HONOR
            maker.contains("xiaomi") || brand in setOf("xiaomi", "redmi", "poco") ||
                sysProp("ro.miui.ui.version.name").isNotEmpty() ||
                sysProp("ro.mi.os.version.name").isNotEmpty() -> Skin.XIAOMI
            maker.contains("oneplus") || brand.contains("oneplus") -> Skin.ONEPLUS
            maker.contains("realme") || brand.contains("realme") -> Skin.REALME
            maker.contains("oppo") || brand.contains("oppo") ||
                sysProp("ro.build.version.oplusrom").isNotEmpty() ||
                sysProp("ro.coloros.version").isNotEmpty() -> Skin.OPPO
            maker.contains("vivo") || brand in setOf("vivo", "iqoo") ||
                sysProp("ro.vivo.os.version").isNotEmpty() -> Skin.VIVO
            maker.contains("google") -> Skin.GOOGLE
            else -> Skin.GENERIC
        }
    }

    /** Channel-safe device summary for the Settings self-check card. */
    fun summary(context: Context): Map<String, Any?> {
        val metrics = context.resources.displayMetrics
        val widthDp = (metrics.widthPixels / metrics.density).toInt()
        val heightDp = (metrics.heightPixels / metrics.density).toInt()
        val smallestDp = min(widthDp, heightDp)
        val skin = skin(context)
        val override = modelOverride(context)
        return mapOf(
            "manufacturer" to Build.MANUFACTURER,
            "brand" to Build.BRAND,
            "model" to override.ifEmpty { Build.MODEL },
            "autoModel" to Build.MODEL,
            "device" to Build.DEVICE,
            "androidVersion" to Build.VERSION.RELEASE,
            "sdkVersion" to Build.VERSION.SDK_INT,
            "skin" to skin.name.lowercase(),
            "skinLabel" to skin.label,
            "screenWidthDp" to widthDp,
            "screenHeightDp" to heightDp,
            "smallestWidthDp" to smallestDp,
            // Same 600dp smallest-width rule Android uses for tablets;
            // AdaptiveMainLayout switches to the resident sidebar by
            // width, the overlay result card stays half-screen.
            "isTablet" to (smallestDp >= 600),
            "formFactor" to if (smallestDp >= 600) "平板" else "手机",
        )
    }

    /** Per-skin guidance shown under each status light. */
    fun guidance(key: String, context: Context? = null): String = when (skin(context)) {
        Skin.SAMSUNG -> when (key) {
            "battery" -> "电池页选「不受限制」，并加入「永不休眠」"
            "autostart" -> "无自启动开关：电池页确认「不受限制/永不休眠」即等效放行"
            "overlay" -> "允许「显示在其他应用上层」后唤醒小窗才能停留"
            "accessibility" -> "默认不用无障碍（仅 Shizuku）；需要时在无障碍页开启本应用服务"
            else -> "按系统设置引导操作"
        }
        Skin.XIAOMI -> when (key) {
            "battery" -> "小米：省电策略选「无限制」，并允许后台运行"
            "autostart" -> "小米：在自启动管理里允许本应用自启动"
            "overlay" -> "小米：允许悬浮窗，并把后台弹出界面一并允许"
            "accessibility" -> "默认不用无障碍（仅 Shizuku）；需要时在无障碍页开启，并确认澎湃未自动关闭"
            else -> "按系统设置引导操作"
        }
        Skin.HUAWEI, Skin.HONOR -> when (key) {
            "battery" -> "华为/荣耀：应用启动管理改为手动，允许自启动、关联启动、后台活动"
            "autostart" -> "华为/荣耀：在应用启动管理里允许自启动和后台活动"
            "overlay" -> "华为/荣耀：允许悬浮窗权限"
            "accessibility" -> "默认不用无障碍（仅 Shizuku）；需要时在无障碍页开启本应用服务"
            else -> "按系统设置引导操作"
        }
        Skin.OPPO, Skin.ONEPLUS, Skin.REALME -> when (key) {
            "battery" -> "ColorOS：电池里允许后台运行，关闭自动优化/睡眠待机优化对本应用的限制"
            "autostart" -> "ColorOS：在自启动管理里允许本应用自启动"
            "overlay" -> "ColorOS：允许悬浮窗权限"
            "accessibility" -> "默认不用无障碍（仅 Shizuku）；需要时在无障碍页开启本应用服务"
            else -> "按系统设置引导操作"
        }
        Skin.VIVO -> when (key) {
            "battery" -> "vivo：后台耗电管理选「允许后台高耗电」，并加入加速白名单"
            "autostart" -> "vivo：在自启动/后台启动管理里允许本应用"
            "overlay" -> "vivo：允许悬浮窗权限"
            "accessibility" -> "默认不用无障碍（仅 Shizuku）；需要时在无障碍页开启本应用服务"
            else -> "按系统设置引导操作"
        }
        Skin.GOOGLE, Skin.GENERIC -> when (key) {
            "battery" -> "允许忽略电池优化，后台唤醒才不会被杀"
            "autostart" -> "系统无统一自启动接口，请在应用详情里确认后台权限（未识别皮肤，走通用路径）"
            "overlay" -> "允许显示在其他应用上层，唤醒小窗才能停留"
            "accessibility" -> "默认不用无障碍（仅 Shizuku）；需要时在无障碍页开启本应用服务"
            else -> "按系统设置引导操作"
        }
    }

    private fun component(pkg: String, cls: String): Intent =
        Intent().setComponent(ComponentName(pkg, cls))

    private fun appDetails(context: Context): Intent = Intent(
        Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
        Uri.fromParts("package", context.packageName, null),
    )

    /**
     * Settings-page candidates for [key] on this skin, most specific
     * first, generic Android last. Caller resolve-checks each one.
     */
    fun settingIntents(context: Context, key: String): List<Intent?> {
        val pkg = context.packageName
        val vendor: List<Intent?> = when (skin(context)) {
            Skin.XIAOMI -> when (key) {
                "autostart" -> listOf(
                    component(
                        "com.miui.securitycenter",
                        "com.miui.permcenter.autostart.AutoStartManagementActivity",
                    ),
                )
                "battery" -> listOf(
                    component(
                        "com.miui.powerkeeper",
                        "com.miui.powerkeeper.ui.HiddenAppsConfigActivity",
                    ).putExtra("package_name", pkg)
                        .putExtra("package_label", "Aperio"),
                )
                else -> emptyList()
            }
            Skin.HUAWEI, Skin.HONOR -> when (key) {
                "autostart", "battery" -> listOf(
                    component(
                        "com.huawei.systemmanager",
                        "com.huawei.systemmanager.startupmgr.ui.StartupNormalAppListActivity",
                    ),
                    component(
                        "com.huawei.systemmanager",
                        "com.huawei.systemmanager.optimize.process.ProtectActivity",
                    ),
                    component(
                        "com.hihonor.systemmanager",
                        "com.hihonor.systemmanager.startupmgr.ui.StartupNormalAppListActivity",
                    ),
                )
                else -> emptyList()
            }
            Skin.OPPO, Skin.ONEPLUS, Skin.REALME -> when (key) {
                "autostart" -> listOf(
                    component(
                        "com.coloros.safecenter",
                        "com.coloros.safecenter.permission.startup.StartupAppListActivity",
                    ),
                    component(
                        "com.oppo.safe",
                        "com.oppo.safe.permission.startup.StartupAppListActivity",
                    ),
                    component(
                        "com.coloros.safecenter",
                        "com.coloros.safecenter.startupapp.StartupAppListActivity",
                    ),
                )
                else -> emptyList()
            }
            Skin.VIVO -> when (key) {
                "autostart" -> listOf(
                    component(
                        "com.vivo.permissionmanager",
                        "com.vivo.permissionmanager.activity.BgStartUpManagerActivity",
                    ),
                    component(
                        "com.iqoo.secure",
                        "com.iqoo.secure.ui.phoneoptimize.AddWhiteListActivity",
                    ),
                )
                "battery" -> listOf(
                    component(
                        "com.iqoo.secure",
                        "com.iqoo.secure.ui.phoneoptimize.AddWhiteListActivity",
                    ),
                )
                else -> emptyList()
            }
            else -> emptyList()
        }
        val generic: List<Intent?> = when (key) {
            "battery" -> batteryWhitelistIntents(context)
            "autostart" -> listOf(appBatteryUsageIntent(context), appDetails(context))
            "overlay" -> listOf(
                Intent(
                    Settings.ACTION_MANAGE_OVERLAY_PERMISSION,
                    Uri.parse("package:$pkg"),
                ),
                Intent(Settings.ACTION_MANAGE_OVERLAY_PERMISSION),
            )
            "accessibility" -> listOf(
                Intent(Settings.ACTION_ACCESSIBILITY_SETTINGS),
                appDetails(context),
            )
            else -> listOf(appDetails(context))
        }
        return vendor + generic
    }
}

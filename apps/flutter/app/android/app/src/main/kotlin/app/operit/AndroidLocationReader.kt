package app.operit

import android.Manifest
import android.content.Context
import android.content.pm.PackageManager
import android.location.Geocoder
import android.location.Location
import android.location.LocationManager
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.os.Build
import android.os.SystemClock
import androidx.core.content.ContextCompat
import androidx.core.location.LocationManagerCompat
import androidx.core.os.CancellationSignal
import java.util.Locale
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import org.json.JSONObject

/**
 * Reads a fresh Android location after explicit runtime permission authorization.
 *
 * Failures are layered instead of one generic "定位超时": every failure carries
 * a stable code + Chinese explanation + what to do next, and counts persist in
 * SharedPreferences so they survive chat rounds and process death (跨轮次计数).
 * Two consecutive failures hard-stop further attempts for a cooldown unless
 * the permission / location-switch / VPN state changed in between, so the
 * model cannot loop on location (or switch tools to retry the same target).
 */
class AndroidLocationReader(private val activity: MainActivity) {
    private val permissionLock = Any()
    private var permissionLatch: CountDownLatch? = null
    private val readLock = Any()
    @Volatile private var cachedFix: Location? = null
    @Volatile private var cachedAtMs: Long = 0

    /** Layered location failure: stable code, Chinese meaning, next step. */
    private enum class Failure(val code: String, val zh: String, val advice: String) {
        PERMISSION_DENIED("LOC_PERMISSION_DENIED", "定位权限未授权（权限关）",
            "请用户在系统设置里给本应用打开定位权限，或直接打字/语音告诉我位置"),
        PRECISION_NOT_GRANTED("LOC_PRECISION_NOT_GRANTED", "只有粗略定位权限，没有精确位置权限",
            "请用户把定位权限改成「精确位置」，或改用粗略定位/手动告诉我位置"),
        PERMISSION_TIMEOUT("LOC_PERMISSION_TIMEOUT", "等待用户处理定位权限弹窗超时",
            "请用户先处理权限弹窗，再重试一次"),
        LOCATION_OFF("LOC_LOCATION_OFF", "系统定位开关已关闭",
            "请用户打开系统定位开关，或直接打字/语音告诉我位置"),
        GPS_NO_SIGNAL("LOC_GPS_NO_SIGNAL", "GPS 无信号（多为室内/遮挡，搜不到卫星）",
            "到室外或靠窗重试，或直接打字/语音告诉我位置，不要反复重试定位"),
        FUSED_TIMEOUT("LOC_FUSED_TIMEOUT", "融合定位超时（系统融合服务没返回结果）",
            "稍等片刻或到室外重试，或直接打字/语音告诉我位置，不要反复重试定位"),
        NETWORK_NO_FIX("LOC_NETWORK_NO_FIX", "网络定位无结果（基站/Wi-Fi 定位没返回）",
            "检查网络/Wi-Fi 是否开启，或直接打字/语音告诉我位置"),
        VPN_EXIT_SUSPECT("LOC_VPN_EXIT_SUSPECT", "疑似 VPN/代理出口异常影响网络定位或逆地理",
            "可暂时关掉 VPN/代理再试，或直接打字/语音告诉我位置"),
        STALE_CACHE_ONLY("LOC_STALE_CACHE_ONLY", "只有过旧的缓存位置（已超过10分钟，不敢当当前位置用）",
            "到室外重新定位，或直接打字/语音告诉我位置"),
        PROVIDER_UNAVAILABLE("LOC_PROVIDER_UNAVAILABLE", "没有可用的定位提供者",
            "检查系统定位设置，或直接打字/语音告诉我位置"),
        MANAGER_UNAVAILABLE("LOC_MANAGER_UNAVAILABLE", "系统定位服务不可用",
            "重启应用再试，或直接打字/语音告诉我位置"),
        HARD_STOP("LOC_HARD_STOP", "定位已连续失败，已硬停止重复定位",
            "不要再调用定位或换工具重试同一目标；请在浮层提醒用户打字或语音纠偏"),
        UNKNOWN("LOC_UNKNOWN", "定位失败（未知原因）",
            "直接打字/语音告诉我位置，或稍后再试一次"),
    }

    private class LocationFailure(val failure: Failure, val detail: String = "") :
        IllegalStateException(detail)

    companion object {
        private const val PERMISSION_REQUEST_CODE = 48261
        private const val PREFS = "location_failure_stats"
        private const val HARD_STOP_AFTER = 2
        private const val HARD_STOP_COOLDOWN_MS = 90_000L
        private const val STALE_USABLE_MS = 600_000L
    }

    /** Completes only permission requests owned by this location reader. */
    fun onRequestPermissionsResult(requestCode: Int): Boolean {
        if (requestCode != PERMISSION_REQUEST_CODE) return false
        synchronized(permissionLock) { permissionLatch?.countDown() }
        return true
    }

    // ---- persistent cross-round failure counting ---------------------------

    private fun prefs() = activity.getSharedPreferences(PREFS, Context.MODE_PRIVATE)

    private fun failureCounts(): JSONObject =
        try { JSONObject(prefs().getString("counts", "{}") ?: "{}") } catch (_: Exception) { JSONObject() }

    /** Records one failure; returns (countForCode, consecutiveFailures). */
    private fun recordFailure(failure: Failure, fingerprint: String): Pair<Int, Int> {
        val counts = failureCounts()
        val count = counts.optInt(failure.code, 0) + 1
        counts.put(failure.code, count)
        val consecutive = prefs().getInt("consecutive", 0) + 1
        prefs().edit()
            .putString("counts", counts.toString())
            .putInt("consecutive", consecutive)
            .putString("lastCode", failure.code)
            .putLong("lastAtMs", System.currentTimeMillis())
            .putString("fingerprint", fingerprint)
            .apply()
        return count to consecutive
    }

    /** Warning-only codes (stale/geocoder/vpn on a usable fix): counted, not consecutive. */
    private fun recordWarning(code: String) {
        val counts = failureCounts()
        counts.put(code, counts.optInt(code, 0) + 1)
        prefs().edit().putString("counts", counts.toString()).apply()
    }

    private fun recordSuccess() {
        prefs().edit().putInt("consecutive", 0).remove("lastCode").apply()
    }

    /** Permission + location-switch + VPN state; a change re-allows one attempt. */
    private fun stateFingerprint(manager: LocationManager?): String {
        val fine = ContextCompat.checkSelfPermission(activity, Manifest.permission.ACCESS_FINE_LOCATION)
        val coarse = ContextCompat.checkSelfPermission(activity, Manifest.permission.ACCESS_COARSE_LOCATION)
        val enabled = manager?.let { locationEnabled(it) } ?: false
        return "fine=$fine,coarse=$coarse,locOn=$enabled,vpn=${vpnActive()}"
    }

    private fun locationEnabled(manager: LocationManager): Boolean =
        if (Build.VERSION.SDK_INT >= 28) manager.isLocationEnabled
        else manager.isProviderEnabled(LocationManager.GPS_PROVIDER) ||
            manager.isProviderEnabled(LocationManager.NETWORK_PROVIDER)

    private fun vpnActive(): Boolean = try {
        val cm = activity.getSystemService(ConnectivityManager::class.java)
        val caps = cm?.activeNetwork?.let { cm.getNetworkCapabilities(it) }
        caps?.hasTransport(NetworkCapabilities.TRANSPORT_VPN) == true
    } catch (_: Exception) { false }

    /**
     * Hard stop after [HARD_STOP_AFTER] consecutive failures within the
     * cooldown, unless the state fingerprint changed (user fixed permission /
     * switch / VPN). Blocked attempts are counted under LOC_HARD_STOP and
     * shown on the overlay so the user can correct by typing or voice.
     */
    private fun enforceHardStop(manager: LocationManager?) {
        val prefs = prefs()
        val consecutive = prefs.getInt("consecutive", 0)
        if (consecutive < HARD_STOP_AFTER) return
        val lastAt = prefs.getLong("lastAtMs", 0L)
        val elapsed = System.currentTimeMillis() - lastAt
        if (elapsed >= HARD_STOP_COOLDOWN_MS) return
        if (stateFingerprint(manager) != prefs.getString("fingerprint", null)) {
            // User changed something relevant: allow a fresh attempt.
            prefs.edit().putInt("consecutive", 0).apply()
            return
        }
        val lastCode = prefs.getString("lastCode", Failure.UNKNOWN.code)
        recordWarning(Failure.HARD_STOP.code)
        val remainSec = ((HARD_STOP_COOLDOWN_MS - elapsed) / 1000).coerceAtLeast(1)
        OperationOverlayService.show(
            activity,
            "定位连续失败已停止（$lastCode）。请打字或语音告诉我你在哪，或检查定位权限/开关。",
        )
        throw IllegalStateException(
            "[${Failure.HARD_STOP.code}] ${Failure.HARD_STOP.zh}：已连续失败${consecutive}次" +
                "（上次 $lastCode），${remainSec}秒内不再重试。${Failure.HARD_STOP.advice}。" +
                "累计计数=${failureCounts()}",
        )
    }

    /** Formats a recorded failure with its code, Chinese meaning and counts. */
    private fun fail(failure: Failure, fingerprint: String, detail: String = ""): Nothing {
        val (count, consecutive) = recordFailure(failure, fingerprint)
        if (consecutive >= HARD_STOP_AFTER) {
            OperationOverlayService.show(
                activity,
                "定位失败：${failure.zh}。请打字或语音告诉我你在哪。",
            )
        }
        throw IllegalStateException(
            "[${failure.code}] ${failure.zh}" +
                (if (detail.isNotEmpty()) "（$detail）" else "") +
                "。这是该类第${count}次、连续失败第${consecutive}次（跨轮次累计）。" +
                "${failure.advice}。不要换工具对同一目标反复重试。累计计数=${failureCounts()}",
        )
    }

    // ---- authorization ------------------------------------------------------

    /** Requests the precision required by the caller without substituting a cached fix. */
    private fun authorize(highAccuracy: Boolean) {
        val required = if (highAccuracy) Manifest.permission.ACCESS_FINE_LOCATION
            else Manifest.permission.ACCESS_COARSE_LOCATION
        if (ContextCompat.checkSelfPermission(activity, required) == PackageManager.PERMISSION_GRANTED) return
        val latch = CountDownLatch(1)
        synchronized(permissionLock) {
            check(permissionLatch == null) { "A location permission request is already active" }
            permissionLatch = latch
        }
        try {
            activity.runOnUiThread {
                activity.requestPermissions(arrayOf(
                    Manifest.permission.ACCESS_FINE_LOCATION,
                    Manifest.permission.ACCESS_COARSE_LOCATION,
                ), PERMISSION_REQUEST_CODE)
            }
            if (!latch.await(60, TimeUnit.SECONDS)) {
                throw LocationFailure(Failure.PERMISSION_TIMEOUT)
            }
            if (ContextCompat.checkSelfPermission(activity, required) != PackageManager.PERMISSION_GRANTED) {
                val coarseGranted = ContextCompat.checkSelfPermission(
                    activity, Manifest.permission.ACCESS_COARSE_LOCATION,
                ) == PackageManager.PERMISSION_GRANTED
                throw LocationFailure(
                    if (highAccuracy && coarseGranted) Failure.PRECISION_NOT_GRANTED
                    else Failure.PERMISSION_DENIED,
                )
            }
        } finally {
            synchronized(permissionLock) { permissionLatch = null }
        }
    }

    // ---- read ---------------------------------------------------------------

    /** Acquires one current location with cancellation and an exact caller timeout. */
    fun read(params: JSONObject): Map<String, Any> = synchronized(readLock) { readInternal(params) }

    private fun readInternal(params: JSONObject): Map<String, Any> {
        val timeout = params.getInt("timeout")
        require(timeout > 0) { "Location timeout must be positive" }
        val highAccuracy = params.getBoolean("highAccuracy")
        val includeAddress = params.getBoolean("includeAddress")
        val manager = activity.getSystemService(LocationManager::class.java)
        enforceHardStop(manager)
        val fingerprint = stateFingerprint(manager)
        try {
            authorize(highAccuracy)
        } catch (error: LocationFailure) {
            fail(error.failure, fingerprint, error.detail)
        }
        if (manager == null) fail(Failure.MANAGER_UNAVAILABLE, fingerprint)
        if (!locationEnabled(manager)) fail(Failure.LOCATION_OFF, fingerprint)
        // 30s process cache: repeated calls never re-wake GPS.
        cachedFix?.let { c ->
            if (SystemClock.elapsedRealtime() - cachedAtMs < 30_000 &&
                (!highAccuracy || c.accuracy <= 100f)) {
                return resultMap(c, includeAddress, "cache", manager)
            }
        }
        // Fresh last-known from any provider (fused first) beats waking GPS.
        val providers = buildList {
            if (Build.VERSION.SDK_INT >= 31) add(LocationManager.FUSED_PROVIDER)
            if (highAccuracy) { add(LocationManager.GPS_PROVIDER); add(LocationManager.NETWORK_PROVIDER) }
            else { add(LocationManager.NETWORK_PROVIDER); add(LocationManager.GPS_PROVIDER) }
            add(LocationManager.PASSIVE_PROVIDER)
        }
        var stale: Location? = null
        for (p in providers) {
            val last = try { manager.getLastKnownLocation(p) } catch (_: Exception) { null } ?: continue
            if (stale == null || last.time > stale.time) stale = last
            if (System.currentTimeMillis() - last.time < 120_000 &&
                (!highAccuracy || last.accuracy <= 100f)) {
                cachedFix = last; cachedAtMs = SystemClock.elapsedRealtime()
                return resultMap(last, includeAddress, "last-known", manager)
            }
        }
        var location: Location? = null
        val attempted = mutableSetOf<String>()
        val deadline = SystemClock.elapsedRealtime() + timeout * 1000L
        for (p in providers.dropLast(1)) {
            if (!manager.isProviderEnabled(p)) continue
            val remain = deadline - SystemClock.elapsedRealtime()
            if (remain <= 500) break
            val slice = if (p == providers.first()) maxOf(1000L, remain * 2 / 5) else remain
            val cancellation = CancellationSignal()
            val completed = CountDownLatch(1)
            var fix: Location? = null
            attempted.add(p)
            try {
                LocationManagerCompat.getCurrentLocation(manager, p, cancellation,
                    ContextCompat.getMainExecutor(activity)) { loc -> fix = loc; completed.countDown() }
                if (completed.await(slice, TimeUnit.MILLISECONDS) && fix != null) {
                    location = fix; break
                }
            } catch (_: Exception) { } finally { cancellation.cancel() }
        }
        if (location == null) {
            val s = stale
            if (s != null && System.currentTimeMillis() - s.time < STALE_USABLE_MS) {
                // Usable but stale: return it loudly flagged, counted as a
                // warning, and do not reset the consecutive-failure streak.
                recordWarning("LOC_STALE_CACHE_USED")
                return resultMap(s, includeAddress, "stale", manager)
            }
            fail(classifyNoFix(manager, attempted, stale, highAccuracy), fingerprint,
                noFixDetail(manager, attempted, stale))
        }
        val loc = location
        cachedFix = loc; cachedAtMs = SystemClock.elapsedRealtime()
        return resultMap(loc, includeAddress, "live", manager)
    }

    /** Picks the primary failure layer when no live fix arrived. */
    private fun classifyNoFix(
        manager: LocationManager,
        attempted: Set<String>,
        stale: Location?,
        highAccuracy: Boolean,
    ): Failure {
        val gpsEnabled = manager.isProviderEnabled(LocationManager.GPS_PROVIDER)
        val networkEnabled = manager.isProviderEnabled(LocationManager.NETWORK_PROVIDER)
        val fusedAttempted = LocationManager.FUSED_PROVIDER in attempted
        return when {
            !locationEnabled(manager) -> Failure.LOCATION_OFF
            attempted.isEmpty() -> Failure.PROVIDER_UNAVAILABLE
            // VPN exit skews network/fused results; only blame it when GPS
            // was not the expected source, otherwise GPS is the honest layer.
            vpnActive() && !gpsEnabled && (networkEnabled || fusedAttempted) ->
                Failure.VPN_EXIT_SUSPECT
            highAccuracy && gpsEnabled && LocationManager.GPS_PROVIDER in attempted ->
                Failure.GPS_NO_SIGNAL
            stale != null -> Failure.STALE_CACHE_ONLY
            fusedAttempted -> Failure.FUSED_TIMEOUT
            LocationManager.NETWORK_PROVIDER in attempted -> Failure.NETWORK_NO_FIX
            LocationManager.GPS_PROVIDER in attempted -> Failure.GPS_NO_SIGNAL
            else -> Failure.UNKNOWN
        }
    }

    private fun noFixDetail(
        manager: LocationManager,
        attempted: Set<String>,
        stale: Location?,
    ): String {
        val parts = mutableListOf<String>()
        parts.add("已尝试=${attempted.joinToString(",").ifEmpty { "无" }}")
        parts.add("GPS开关=${manager.isProviderEnabled(LocationManager.GPS_PROVIDER)}")
        parts.add("网络定位开关=${manager.isProviderEnabled(LocationManager.NETWORK_PROVIDER)}")
        if (vpnActive()) parts.add("VPN已开启，出口可能影响网络定位/逆地理[${Failure.VPN_EXIT_SUSPECT.code}]")
        stale?.let {
            val ageMin = (System.currentTimeMillis() - it.time) / 60_000
            parts.add("最近缓存=${ageMin}分钟前/${it.provider ?: "unknown"}")
        }
        return parts.joinToString("；")
    }

    private fun resultMap(
        location: Location,
        includeAddress: Boolean,
        source: String,
        manager: LocationManager,
    ): Map<String, Any> {
        val provider = location.provider ?: "unknown"
        val address = if (includeAddress && Geocoder.isPresent()) {
            try { Geocoder(activity, Locale.getDefault())
                .getFromLocation(location.latitude, location.longitude, 1)?.firstOrNull()
            } catch (_: Exception) { null }
        } else null
        val warnings = mutableListOf<String>()
        if (source == "stale") warnings.add("LOC_STALE_CACHE_USED:缓存位置可能已过时，不要当作实时位置")
        if (includeAddress && address == null) {
            val code = if (vpnActive()) Failure.VPN_EXIT_SUSPECT.code else "LOC_GEOCODER_FAILED"
            recordWarning(code)
            warnings.add("$code:坐标已拿到但逆地理（地址解析）失败" +
                if (vpnActive()) "，VPN出口可能导致地址解析到外地" else "")
        }
        @Suppress("DEPRECATION")
        val isMock = if (Build.VERSION.SDK_INT >= 31) location.isMock
            else location.isFromMockProvider
        if (isMock) warnings.add("LOC_MOCK_LOCATION:该位置来自模拟定位")
        if (location.accuracy > 500f) warnings.add("LOC_LOW_ACCURACY:精度约${location.accuracy.toInt()}米")
        if (source != "stale") recordSuccess()
        val diagnostics = JSONObject()
            .put("source", source)
            .put("altitude", location.altitude)
            .put("speed", location.speed)
            .put("bearing", location.bearing)
            .put("ageMs", (System.currentTimeMillis() - location.time).coerceAtLeast(0))
            .put("vpnActive", vpnActive())
            .put("gpsEnabled", manager.isProviderEnabled(LocationManager.GPS_PROVIDER))
            .put("networkEnabled", manager.isProviderEnabled(LocationManager.NETWORK_PROVIDER))
            .put("warnings", warnings.joinToString("；"))
            .put("consecutiveFailures", prefs().getInt("consecutive", 0))
            .put("failureCounts", failureCounts())
        return mapOf(
            "latitude" to location.latitude,
            "longitude" to location.longitude,
            "accuracy" to location.accuracy,
            "provider" to provider,
            "timestamp" to location.time,
            "rawData" to diagnostics.toString(),
            "address" to if (address == null) "" else address.getAddressLine(0) ?: "",
            "city" to if (address == null) "" else address.locality ?: address.subAdminArea ?: "",
            "province" to if (address == null) "" else address.adminArea ?: "",
            "country" to if (address == null) "" else address.countryName ?: "",
        )
    }
}

package app.operit

import android.Manifest
import android.content.pm.PackageManager
import android.location.Geocoder
import android.location.Location
import android.location.LocationManager
import android.os.Build
import android.os.SystemClock
import androidx.core.content.ContextCompat
import androidx.core.location.LocationManagerCompat
import androidx.core.os.CancellationSignal
import java.util.Locale
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import org.json.JSONObject

/** Reads a fresh Android location after explicit runtime permission authorization. */
class AndroidLocationReader(private val activity: MainActivity) {
    private val permissionLock = Any()
    private var permissionLatch: CountDownLatch? = null
    private val readLock = Any()
    @Volatile private var cachedFix: Location? = null
    @Volatile private var cachedAtMs: Long = 0

    companion object {
        private const val PERMISSION_REQUEST_CODE = 48261
    }

    /** Completes only permission requests owned by this location reader. */
    fun onRequestPermissionsResult(requestCode: Int): Boolean {
        if (requestCode != PERMISSION_REQUEST_CODE) return false
        synchronized(permissionLock) { permissionLatch?.countDown() }
        return true
    }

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
            check(latch.await(60, TimeUnit.SECONDS)) { "Location permission request timed out" }
            check(ContextCompat.checkSelfPermission(activity, required) == PackageManager.PERMISSION_GRANTED) {
                "The requested location precision was not authorized"
            }
        } finally {
            synchronized(permissionLock) { permissionLatch = null }
        }
    }

    /** Acquires one current location with cancellation and an exact caller timeout. */
    fun read(params: JSONObject): Map<String, Any> = synchronized(readLock) { readInternal(params) }

    private fun readInternal(params: JSONObject): Map<String, Any> {
        val timeout = params.getInt("timeout")
        require(timeout > 0) { "Location timeout must be positive" }
        val highAccuracy = params.getBoolean("highAccuracy")
        val includeAddress = params.getBoolean("includeAddress")
        authorize(highAccuracy)
        val manager = activity.getSystemService(LocationManager::class.java)
            ?: error("Android LocationManager is unavailable")
        // 30s process cache: repeated calls never re-wake GPS.
        cachedFix?.let { c ->
            if (SystemClock.elapsedRealtime() - cachedAtMs < 30_000 &&
                (!highAccuracy || c.accuracy <= 100f)) {
                return resultMap(c, includeAddress, "cache")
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
                return resultMap(last, includeAddress, "last-known")
            }
        }
        var location: Location? = null
        val deadline = SystemClock.elapsedRealtime() + timeout * 1000L
        for (p in providers.dropLast(1)) {
            if (!manager.isProviderEnabled(p)) continue
            val remain = deadline - SystemClock.elapsedRealtime()
            if (remain <= 500) break
            val slice = if (p == providers.first()) maxOf(1000L, remain * 2 / 5) else remain
            val cancellation = CancellationSignal()
            val completed = CountDownLatch(1)
            var fix: Location? = null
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
            if (s != null && System.currentTimeMillis() - s.time < 600_000) {
                return resultMap(s, includeAddress, "stale")
            }
            error("定位超时且无可用缓存位置；请提醒用户打字或语音纠偏，或到室外重试")
        }
        val loc = location
        cachedFix = loc; cachedAtMs = SystemClock.elapsedRealtime()
        return resultMap(loc, includeAddress, "live")
    }

    private fun resultMap(location: Location, includeAddress: Boolean, source: String): Map<String, Any> {
        val provider = location.provider ?: "unknown"
            val address = if (includeAddress && Geocoder.isPresent()) {
                try { Geocoder(activity, Locale.getDefault())
                    .getFromLocation(location.latitude, location.longitude, 1)?.firstOrNull()
                } catch (_: Exception) { null }
            } else null
            return mapOf(
                "latitude" to location.latitude,
                "longitude" to location.longitude,
                "accuracy" to location.accuracy,
                "provider" to provider,
                "timestamp" to location.time,
                "rawData" to JSONObject(mapOf("source" to source, "altitude" to location.altitude,
                    "speed" to location.speed, "bearing" to location.bearing)).toString(),
                "address" to if (address == null) "" else address.getAddressLine(0) ?: "",
                "city" to if (address == null) "" else address.locality ?: address.subAdminArea ?: "",
                "province" to if (address == null) "" else address.adminArea ?: "",
                "country" to if (address == null) "" else address.countryName ?: "",
            )
    }
}

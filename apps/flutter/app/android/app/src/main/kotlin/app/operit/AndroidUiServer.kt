package app.operit

import android.Manifest
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.os.Binder
import android.os.Build
import android.os.Process
import android.os.ParcelFileDescriptor
import android.util.Base64
import app.operit.core.tools.system.AndroidPrivilegedCommandExecutor
import app.operit.core.tools.system.AndroidPrivilegedCommandTarget
import app.operit.windowserver.IUiServer
import java.util.UUID
import java.util.concurrent.CompletableFuture
import java.util.concurrent.TimeUnit
import org.json.JSONArray
import org.json.JSONObject

/** Deploys the uninstalled Android window payload through the existing privileged command Host. */
internal class AndroidUiServer(private val context: Context) {
    private val owner = Binder()
    @Volatile private var server: IUiServer? = null
    @Volatile private var released = false

    // Anti-repeat state: same app opens once, same failing step stops
    // after two failures, and one operation burst has a step cap.
    private var lastLaunchComponent: String? = null
    private var lastLaunchAtMs = 0L
    private var lastLaunchResult: JSONObject? = null
    private var failedSignature: String? = null
    private var failedCount = 0
    private var stepWindowStartMs = 0L
    private var stepCount = 0
    private var lastOverlayUpdateMs = 0L

    /** Selects the already-authorized platform capability without requesting permissions. */
    fun isAuthorized(): Boolean = Build.VERSION.SDK_INT >= 30 && (liveServer() != null ||
        AndroidPrivilegeAuthorization.isShizukuAuthorized() || AndroidPrivilegeAuthorization.hasRootConsent(context))

    /** Returns the cached server only while its Binder is alive; a dead
     * endpoint (e.g. killed after an overlay install) is dropped so the
     * next call redeploys a fresh server instead of failing forever. */
    @Synchronized
    private fun liveServer(): IUiServer? {
        val endpoint = server ?: return null
        if (endpoint.asBinder().isBinderAlive) return endpoint
        android.util.Log.w("OperitUiServer", "Android UI server died; will redeploy on next use")
        server = null
        return null
    }

    /** Launches an ordinary application in the Host's independently rendered native window. */
    @Synchronized
    fun launch(component: String): JSONObject {
        enforceAppAccess(component.substringBefore('/'))
        check(android.provider.Settings.canDrawOverlays(context)) { "Enable the existing Android overlay permission for native windows" }
        // Anti-repeat: the same app opens once. A repeat launch of the
        // same component within 15s returns the first result instead of
        // spawning another window/task in the background.
        val now = System.currentTimeMillis()
        val cached = lastLaunchResult
        if (component == lastLaunchComponent && cached != null &&
            now - lastLaunchAtMs < 15_000
        ) {
            android.util.Log.w(
                "OperitUiServer",
                "Anti-repeat: duplicate launch of $component ignored",
            )
            OperationOverlayService.show(context, "已打开，正在操作…")
            return JSONObject(cached.toString())
        }
        val result = call(
            requireServer(),
            JSONObject().put("operation", "launch").put("component", component),
        )
        lastLaunchComponent = component
        lastLaunchAtMs = now
        lastLaunchResult = result
        OperationOverlayService.show(
            context,
            "正在操作 ${component.substringBefore('/').substringAfterLast('.')}…",
        )
        return result
    }


    /**
     * Hard app-access block (Settings 应用接入): reads app_access.json
     * from the app sandbox and refuses to launch/operate packages the
     * user switched off, or any non-selected package when
     * restrictToSelected is on. Own package always allowed; unreadable
     * config keeps previous behavior (prompt-level rule still applies).
     */
    private fun enforceAppAccess(packageName: String?) {
        val pkg = packageName?.trim().orEmpty()
        if (pkg.isEmpty() || pkg == context.packageName) return
        val candidates = listOf(
            java.io.File(context.filesDir, "app_access.json"),
            java.io.File(context.filesDir, "app_flutter/app_access.json"),
        )
        for (file in candidates) {
            try {
                if (!file.exists()) continue
                val json = JSONObject(file.readText())
                fun packages(key: String): Set<String> {
                    val array = json.optJSONArray(key) ?: return emptySet()
                    return (0 until array.length()).mapNotNull { index ->
                        array.optJSONObject(index)?.optString("packageName")
                            ?.takeIf { it.isNotEmpty() }
                    }.toSet()
                }
                val allowed = if (json.optBoolean("restrictToSelected", false)) {
                    pkg in packages("allowedApps")
                } else {
                    pkg !in packages("deniedApps")
                }
                check(allowed) {
                    "应用接入已拦截：$pkg 未被允许操作，请在设置的应用接入里打开"
                }
                return
            } catch (error: IllegalStateException) {
                throw error
            } catch (_: Exception) {
                // Try next candidate / fall back to prompt-level rule.
            }
        }
    }

    /** Finds package references anywhere in an automation request. */
    private fun enforceAppAccessInRequest(node: Any?) {
        when (node) {
            is JSONObject -> {
                val keys = node.keys()
                while (keys.hasNext()) {
                    val key = keys.next()
                    val value = node.opt(key)
                    if (value is String && key in setOf("packageName", "package", "targetPackage")) {
                        enforceAppAccess(value)
                    } else if (value is String && key == "component") {
                        enforceAppAccess(value.substringBefore('/'))
                    } else {
                        enforceAppAccessInRequest(value)
                    }
                }
            }
            is JSONArray -> for (index in 0 until node.length()) {
                enforceAppAccessInRequest(node.opt(index))
            }
        }
    }

    /** Streams full native UI responses without requiring an installed accessibility service. */
    fun executeAutomation(request: JSONObject): JSONObject {
        enforceAppAccessInRequest(request)
        // Anti-loop guard: identical step failing twice stops the third
        // attempt with a clear report instead of spinning; a burst cap
        // stops runaway automation (80 steps / 10 minutes).
        val signature = request.optString("operation") + ":" +
            (request.optJSONObject("parameters")?.toString()?.hashCode() ?: 0)
        val step = synchronized(this) {
            check(!(signature == failedSignature && failedCount >= 2)) {
                "防打转：同一步已失败2次，已停止操作。请向用户汇报卡在哪一步和失败原因，不要再重试同一步。"
            }
            val now = System.currentTimeMillis()
            if (now - stepWindowStartMs > 600_000) {
                stepWindowStartMs = now
                stepCount = 0
            }
            stepCount += 1
            check(stepCount <= 80) {
                "防打转：操作步数已达上限（80步/10分钟），已停止。请向用户汇报进度和卡点，等用户确认再继续。"
            }
            stepCount
        }
        try {
            val endpoint = synchronized(this) { requireServer() }
            check(endpoint.asBinder().isBinderAlive) { "Android UI server disconnected" }
            val descriptor = checkNotNull(endpoint.executeAutomation(request.toString())) { "Android UI server returned no response" }
            val response = ParcelFileDescriptor.AutoCloseInputStream(descriptor).bufferedReader(Charsets.UTF_8)
                .use { JSONObject(it.readText()) }
            check(response.getBoolean("success")) { response.getString("error") }
            synchronized(this) {
                failedSignature = null
                failedCount = 0
                val now = System.currentTimeMillis()
                if (now - lastOverlayUpdateMs > 2_000) {
                    lastOverlayUpdateMs = now
                    OperationOverlayService.show(context, "正在操作…第${step}步")
                }
            }
            return response.getJSONObject("data")
        } catch (error: Exception) {
            synchronized(this) {
                if (signature == failedSignature) {
                    failedCount += 1
                } else {
                    failedSignature = signature
                    failedCount = 1
                }
            }
            throw error
        }
    }

    /** Queries live overlay geometry; a dead server never silently becomes a new session. */
    @Synchronized
    fun windows(): JSONArray {
        check(!released) { "Android window owner has been released" }
        val endpoint = liveServer() ?: return JSONArray()
        return call(endpoint, JSONObject().put("operation", "windows")).getJSONArray("windows")
    }

    /** Sends control to one exact native display belonging to this Host. */
    @Synchronized
    fun control(operation: String, windowId: String, key: String? = null): JSONObject {
        check(!released) { "Android window owner has been released" }
        val request = JSONObject().put("operation", operation).put("windowId", windowId)
        if (key != null) request.put("key", key)
        return call(checkNotNull(liveServer()) { "Android window server has not started" }, request)
    }

    /** Shares a native virtual display directly with the hardware video capture Surface. */
    @Synchronized fun attachVideoSurface(windowId: String, surface: android.view.Surface) {
        check(!released) { "Android window owner has been released" }
        checkNotNull(liveServer()) { "Android window server has not started" }.attachVideoSurface(windowId, surface)
    }

    /** Resolves privileged full-display or window capture without requesting MediaProjection. */
    fun prepareVideo(windowId: String?): JSONObject {
        val parameters = JSONObject()
        if (windowId?.startsWith("display:") == true) parameters.put("display_id", windowId.substring(8).toInt())
        else if (windowId != null) parameters.put("window_id", windowId)
        return executeAutomation(JSONObject().put("operation", "prepare_surface_video").put("parameters", parameters))
    }

    /** Validates a pinned shell capture source on the UI server's semantic worker. */
    fun checkVideo(sourceId: String) {
        executeAutomation(JSONObject().put("operation", "check_surface_video")
            .put("parameters", JSONObject().put("source_id", sourceId)))
    }

    /** Releases a display's video mirror without disturbing its existing native window. */
    @Synchronized fun detachVideoSurface(windowId: String) {
        check(!released) { "Android window owner has been released" }
        checkNotNull(liveServer()) { "Android window server has not started" }.detachVideoSurface(windowId)
    }

    /** Releases only this package's native windows after an explicit stop-app request. */
    @Synchronized
    fun closePackage(packageName: String) {
        check(!released) { "Android window owner has been released" }
        liveServer()?.let { call(it, JSONObject().put("operation", "close_package").put("packageName", packageName)) }
        if (packageName == lastLaunchComponent?.substringBefore('/')) {
            lastLaunchComponent = null
            lastLaunchResult = null
        }
        OperationOverlayService.hide(context, bringFront = false)
    }

    /** Releases hosted screens after automation completes without terminating the reusable window server. */
    @Synchronized
    fun closeWindows() {
        check(!released) { "Android window owner has been released" }
        liveServer()?.let { call(it, JSONObject().put("operation", "close_windows")) }
        lastLaunchComponent = null
        lastLaunchResult = null
        // Operation finished: hide the mini-window and return to chat.
        OperationOverlayService.hide(context, bringFront = true)
    }

    /** Disposes windows through Host scheduling without blocking Android's lifecycle thread. */
    fun release() {
        released = true
        HostTaskScheduler.execute(Runnable {
            synchronized(this) {
                server?.let { endpoint ->
                    try { call(endpoint, JSONObject().put("operation", "shutdown")) }
                    catch (error: Exception) { android.util.Log.w("OperitUiServer", "Window server shutdown failed", error) }
                }
                server = null
            }
        })
    }

    /** Validates transport errors without launching a replacement for a lost session. */
    private fun call(endpoint: IUiServer, request: JSONObject): JSONObject {
        check(endpoint.asBinder().isBinderAlive) { "Android window server disconnected; its windows are no longer available" }
        val response = JSONObject(endpoint.execute(request.toString()))
        check(response.getBoolean("success")) { response.getString("error") }
        return response.getJSONObject("data")
    }

    /** Stages a dedicated DEX archive in shell-owned tmp and receives its nonce-bound Binder. */
    private fun requireServer(): IUiServer {
        check(!released) { "Android window owner has been released" }
        liveServer()?.let { return it }
        check(Build.VERSION.SDK_INT >= 30) { "Native Android windows require Android 11 or newer" }
        val target = when {
            AndroidPrivilegeAuthorization.isShizukuAuthorized() -> AndroidPrivilegedCommandTarget.Shizuku
            AndroidPrivilegeAuthorization.hasRootConsent(context) -> AndroidPrivilegedCommandTarget.RootAuto
            else -> throw SecurityException("Native Android windows require authorized Shizuku or Root")
        }
        val nonce = UUID.randomUUID().toString()
        val directory = "/data/local/tmp/operit-ui-$nonce"
        val ready = CompletableFuture<IUiServer>()
        var directoryCreated = false
        var launched = false
        val action = context.packageName + ".UI_SERVER_READY"
        val receiver = object : BroadcastReceiver() {
            /** Accepts only the shell's targeted handoff for this exact deployment. */
            override fun onReceive(context: Context, intent: Intent) {
                if (intent.action != action || intent.getStringExtra("nonce") != nonce) return
                val binder = intent.getBundleExtra("endpoint")?.getBinder("server") ?: return
                ready.complete(IUiServer.Stub.asInterface(binder))
            }
        }
        if (Build.VERSION.SDK_INT >= 33) {
            context.registerReceiver(receiver, IntentFilter(action), Manifest.permission.DUMP, null, Context.RECEIVER_EXPORTED)
        } else {
            @Suppress("DEPRECATION")
            context.registerReceiver(receiver, IntentFilter(action), Manifest.permission.DUMP, null)
        }
        try {
            command(target, "mkdir -m 700 ${quote(directory)}")
            directoryCreated = true
            val archive = context.assets.open("companions/operit-ui-server.jar").use { it.readBytes() }
            val encoded = Base64.encodeToString(archive, Base64.NO_WRAP)
            for (chunk in encoded.chunked(24000)) {
                command(target, "printf %s ${quote(chunk)} >> ${quote("$directory/server.b64")}")
            }
            command(target, "base64 -d ${quote("$directory/server.b64")} > ${quote("$directory/server.jar")} && " +
                "chmod 444 ${quote("$directory/server.jar")} && rm ${quote("$directory/server.b64")}")
            if (target != AndroidPrivilegedCommandTarget.Shizuku) {
                command(target, "chown 2000:2000 ${quote(directory)} ${quote("$directory/server.jar")}")
            }
            val libraryDirectory = context.applicationInfo.nativeLibraryDir
            val nativeLibrary = "$libraryDirectory/liboperit_flutter_bridge.so"
            val executable = if (Process.is64Bit()) "/system/bin/app_process64" else "/system/bin/app_process32"
            command(target, "CLASSPATH=${quote("$directory/server.jar")} LD_LIBRARY_PATH=${quote(libraryDirectory)} " +
                "$executable / app.operit.uiserver.UiServerMain ${Process.myUid()} ${quote(context.packageName)} " +
                "${quote(nonce)} ${quote(nativeLibrary)} > ${quote("$directory/server.log")} 2>&1 < /dev/null &")
            launched = true
            val endpoint = ready.get(12, TimeUnit.SECONDS)
            check(endpoint.protocolVersion == 4) { "Unsupported Android UI server protocol" }
            val windowSession = Class.forName("android.view.WindowManagerGlobal")
                .getMethod("getWindowSession").invoke(null) as android.os.IInterface
            endpoint.attach(owner, windowSession.asBinder())
            server = endpoint
            return endpoint
        } catch (error: Exception) {
            if (error is InterruptedException) Thread.currentThread().interrupt()
            var diagnostic = ""
            if (launched) {
                try { diagnostic = command(target, "cat ${quote("$directory/server.log")}").trim() }
                catch (diagnosticError: Exception) { error.addSuppressed(diagnosticError) }
            }
            if (directoryCreated) try {
                command(target, "rm -f ${quote("$directory/server.jar")} ${quote("$directory/server.b64")} ${quote("$directory/server.log")} && rmdir ${quote(directory)}")
            } catch (cleanupError: Exception) { error.addSuppressed(cleanupError) }
            throw IllegalStateException("Android window server startup failed: $error\n$diagnostic".trim(), error)
        } finally { context.unregisterReceiver(receiver) }
    }

    /** Uses existing Root settings and Shizuku shell-identity enforcement for every deployment step. */
    private fun command(target: AndroidPrivilegedCommandTarget, text: String): String {
        val result = AndroidPrivilegedCommandExecutor.execute(context, target, text, timeoutMillis = 15_000,
            rootSettings = AndroidPrivilegeAuthorization.rootExecutionSettings(context))
        check(result.exitCode == 0) { "Android window server command failed: ${result.stderrText()}" }
        return result.stdout.toString(Charsets.UTF_8)
    }

    /** Quotes one opaque argument for the Android system shell. */
    private fun quote(value: String): String = "'" + value.replace("'", "'\\''") + "'"
}

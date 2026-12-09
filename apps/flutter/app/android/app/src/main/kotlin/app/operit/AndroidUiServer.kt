package app.operit

import android.Manifest
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.os.Binder
import android.os.Build
import android.os.DeadObjectException
import android.os.ParcelFileDescriptor
import android.os.Process
import android.os.RemoteException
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
    private var distinctSuccess = mutableSetOf<String>()
    private var lastSuccessAtMs = 0L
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
        // Anti-loop guard (progress-aware): identical step failing twice
        // stops the third attempt; the burst budget grows while distinct
        // steps keep succeeding (slow-but-progressing tasks are not cut
        // off), and only no-progress spinning hits the cap.
        val signature = request.optString("operation") + ":" +
            (request.optJSONObject("parameters")?.toString()?.hashCode() ?: 0)
        val step = synchronized(this) {
            check(!(signature == failedSignature && failedCount >= 2)) {
                "防打转：同一步已失败2次，已停止操作。请向用户汇报卡在哪一步和失败原因，不要再重试同一步。"
            }
            val now = System.currentTimeMillis()
            if (now - stepWindowStartMs > 900_000) {
                stepWindowStartMs = now
                stepCount = 0
                distinctSuccess.clear()
            }
            stepCount += 1
            // Base 80, +40 per 20 distinct successful steps, max 240.
            val budget = minOf(240, 80 + (distinctSuccess.size / 20) * 40)
            check(stepCount <= budget) {
                "防打转：长时间没有新进展（已操作${stepCount}步），已停止。请向用户汇报进度和卡点，等用户确认再继续。"
            }
            stepCount
        }
        try {
            val response = executeAutomationRaw(request)
            synchronized(this) {
                failedSignature = null
                failedCount = 0
                distinctSuccess.add(signature)
                lastSuccessAtMs = System.currentTimeMillis()
                val now = System.currentTimeMillis()
                if (now - lastOverlayUpdateMs > 2_000) {
                    lastOverlayUpdateMs = now
                    OperationOverlayService.show(context, "正在操作…第${step}步")
                }
            }
            return response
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

    /**
     * Transport for one automation request with dead-Binder self-heal.
     * Read-only operations are retried once on a freshly deployed server;
     * input operations are never replayed (the tap may already have
     * landed), they fail once with the stale endpoint cleared so the
     * next step reconnects.
     */
    private fun executeAutomationRaw(request: JSONObject): JSONObject {
        val operation = request.optString("operation")
        val readOnly = operation in READ_ONLY_OPERATIONS
        var attempt = 0
        while (true) {
            val endpoint = synchronized(this) { requireServer() }
            try {
                check(endpoint.asBinder().isBinderAlive) { "界面服务已断连" }
                val descriptor = checkNotNull(endpoint.executeAutomation(request.toString())) {
                    "界面服务没有返回数据"
                }
                val response = ParcelFileDescriptor.AutoCloseInputStream(descriptor)
                    .bufferedReader(Charsets.UTF_8).use { JSONObject(it.readText()) }
                check(response.getBoolean("success")) { response.getString("error") }
                return response.getJSONObject("data")
            } catch (error: Exception) {
                val dead = error is DeadObjectException || error is RemoteException ||
                    !endpoint.asBinder().isBinderAlive
                if (!dead) throw error
                forgetServer(endpoint)
                android.util.Log.w("OperitUiServer", "UI server binder died during $operation", error)
                if (readOnly && attempt == 0) {
                    attempt += 1
                    continue
                }
                throw IllegalStateException(
                    if (readOnly) "界面服务断连，自动重连后仍失败。${shizukuGuidance()}"
                    else "界面服务断连，已自动清理；为避免重复操作本次未重试，下一步会自动重连。",
                    error,
                )
            }
        }
    }

    /** Backend snapshot for settings/diagnostics; never prompts or deploys anything. */
    fun backendStatus(): JSONObject = JSONObject()
        .put("sdkInt", Build.VERSION.SDK_INT)
        .put("shizuku", AndroidPrivilegeAuthorization.shizukuAuthorizationStatus().name)
        .put("rootConsent", AndroidPrivilegeAuthorization.hasRootConsent(context))
        .put("serverAlive", liveServer() != null)
        .put("privilegedAuthorized", isAuthorized())
        .put("guidance", shizukuGuidance())

    /**
     * Minimal no-accessibility validation: reads the active window's node
     * tree through the shell-owned UiAutomation endpoint (the same
     * get_page_info the automation tools use, i.e. the system
     * UiAutomation root of the active window) and returns counts plus a
     * small sample of text/desc/id/clickable/bounds. Bypasses the
     * anti-loop step budget so a user tapping 检测 never eats automation
     * steps. Always returns JSON; failures carry Chinese guidance.
     */
    fun probeNodeTree(): JSONObject {
        val status = backendStatus()
        if (Build.VERSION.SDK_INT < 30) {
            return status.put("ok", false)
                .put("message", "无障碍-free 界面读取需要 Android 11 或更新版本；当前系统只能走无障碍伴侣。")
        }
        if (!isAuthorized()) {
            return status.put("ok", false)
                .put("message", "还没有可用的 Shizuku/Root 界面读取通道。" + shizukuGuidance())
        }
        return try {
            val page = executeAutomationRaw(
                JSONObject().put("operation", "get_page_info").put("parameters", JSONObject()),
            )
            var nodeCount = 0
            var clickableCount = 0
            var textCount = 0
            val sample = JSONArray()
            fun walk(node: JSONObject?) {
                if (node == null || nodeCount >= 4000) return
                nodeCount += 1
                val text = node.optString("text")
                val desc = node.optString("contentDesc")
                val id = node.optString("resourceId")
                val clickable = node.optBoolean("isClickable", false)
                if (clickable) clickableCount += 1
                if (text.isNotEmpty() || desc.isNotEmpty()) textCount += 1
                if (sample.length() < 15 && (text.isNotEmpty() || desc.isNotEmpty() || id.isNotEmpty() || clickable)) {
                    sample.put(
                        JSONObject()
                            .put("text", text).put("contentDesc", desc).put("resourceId", id)
                            .put("className", node.optString("className"))
                            .put("isClickable", clickable).put("bounds", node.optString("bounds")),
                    )
                }
                val children = node.optJSONArray("children") ?: return
                for (index in 0 until children.length()) walk(children.optJSONObject(index))
            }
            walk(page.optJSONObject("uiElements"))
            status.put("ok", nodeCount > 0)
                .put("backend", if (AndroidPrivilegeAuthorization.isShizukuAuthorized()) "shizuku" else "root")
                .put("packageName", page.optString("packageName"))
                .put("activityName", page.optString("activityName"))
                .put("nodeCount", nodeCount)
                .put("clickableCount", clickableCount)
                .put("textCount", textCount)
                .put("sample", sample)
                .put(
                    "message",
                    if (nodeCount > 0) {
                        "检测成功：未开无障碍，已通过 Shizuku 界面服务读到当前窗口 ${page.optString("packageName")} 的节点树" +
                            "（共 $nodeCount 个节点，$clickableCount 个可点击，$textCount 个带文字/描述）。"
                    } else {
                        "界面服务已连通但当前窗口没有返回节点，请切到一个普通应用界面再检测。"
                    },
                )
        } catch (error: Exception) {
            status.put("ok", false)
                .put("message", "检测失败：${error.message ?: error.javaClass.simpleName}。" + shizukuGuidance())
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
        clearShared(this)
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
        check(endpoint.asBinder().isBinderAlive) { "界面服务已断连，旧窗口已失效；下一步操作会自动重新部署服务。" }
        val response = try {
            JSONObject(endpoint.execute(request.toString()))
        } catch (error: DeadObjectException) {
            forgetServer(endpoint)
            throw IllegalStateException("界面服务进程已退出，已自动清理断连状态；下一步操作会自动重连，本次窗口操作未重复执行。", error)
        } catch (error: RemoteException) {
            forgetServer(endpoint)
            throw IllegalStateException("界面服务通信中断，已自动清理断连状态；下一步操作会自动重连，本次窗口操作未重复执行。", error)
        }
        check(response.getBoolean("success")) { response.getString("error") }
        return response.getJSONObject("data")
    }

    /** Drops a dead endpoint so the next call redeploys instead of reusing a stale Binder. */
    @Synchronized
    private fun forgetServer(endpoint: IUiServer) {
        if (server === endpoint) server = null
    }

    /** Stages a dedicated DEX archive in shell-owned tmp and receives its nonce-bound Binder. */
    private fun requireServer(): IUiServer {
        check(!released) { "Android window owner has been released" }
        liveServer()?.let { return it }
        check(Build.VERSION.SDK_INT >= 30) { "Native Android windows require Android 11 or newer" }
        val target = when {
            AndroidPrivilegeAuthorization.isShizukuAuthorized() -> AndroidPrivilegedCommandTarget.Shizuku
            AndroidPrivilegeAuthorization.hasRootConsent(context) -> AndroidPrivilegedCommandTarget.RootAuto
            else -> throw SecurityException("界面读取需要已授权的 Shizuku 或 Root。" + shizukuGuidance())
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
            throw IllegalStateException("界面服务启动失败：$error\n$diagnostic\n" + shizukuGuidance(), error)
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

    companion object {
        /** Operations safe to replay once after a dead-Binder reconnect. */
        private val READ_ONLY_OPERATIONS = setOf(
            "get_page_info", "list_windows", "list_displays", "get_window_frame",
        )

        @Volatile private var sharedInstance: AndroidUiServer? = null

        /**
         * One process-wide server owner, so the settings probe and the
         * automation host share the same shell UiAutomation endpoint
         * instead of deploying a second competing server process.
         */
        fun shared(context: Context): AndroidUiServer {
            sharedInstance?.let { if (!it.released) return it }
            return synchronized(this) {
                val current = sharedInstance
                if (current != null && !current.released) current
                else AndroidUiServer(context.applicationContext).also { sharedInstance = it }
            }
        }

        /** Drops the shared owner when it is released so the next probe redeploys cleanly. */
        internal fun clearShared(instance: AndroidUiServer) {
            synchronized(this) { if (sharedInstance === instance) sharedInstance = null }
        }

        /**
         * Chinese recovery guidance for the two Shizuku states that look
         * identical from the automation side: not running / pairing
         * certificate expired, and running but not authorized. Android
         * gives no separate "certificate expired" signal through
         * pingBinder, so both are named honestly instead of guessed.
         */
        fun shizukuGuidance(): String = when (AndroidPrivilegeAuthorization.shizukuAuthorizationStatus()) {
            ShizukuAuthorizationStatus.Authorized ->
                "Shizuku 已授权；若仍失败，多半是界面服务进程被系统回收，重新点一次检测会自动重连。"
            ShizukuAuthorizationStatus.Missing ->
                "Shizuku 正在运行但还没授权给本应用：打开 Shizuku，在授权管理里允许 Operit2，再回来检测。无需开启无障碍。"
            ShizukuAuthorizationStatus.Unavailable ->
                "Shizuku 未运行，或无线调试配对证书已过期：打开 Shizuku（或本应用内嵌 Shizuku）重新启动/重新配对" +
                    "（配对码在系统设置→开发者选项→无线调试里获取；三星请保持无线调试开启，重启后通常要重新配对）。" +
                    "配对成功后回来再点检测，全程不需要开启无障碍。"
        }
    }
}

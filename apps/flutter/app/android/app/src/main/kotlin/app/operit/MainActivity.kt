package app.operit

import android.content.Intent
import android.content.pm.ApplicationInfo
import android.os.Build
import android.os.Bundle
import android.util.Log
import android.view.Display
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import dev.floating_windows.FloatingWindowsPlugin

class MainActivity : FlutterActivity() {
    /** Selects the runtime fixed by this APK's build configuration. */
    val isExternalRuntime: Boolean get() = BuildConfig.OPERIT_EXTERNAL_RUNTIME
    companion object {
        private const val TAG = "OperitMainActivity"
        const val NOTIFICATION_ACTIVATION_EXTRA = "app.operit.notificationActivation"
        const val ASSISTANT_LAUNCH_EXTRA = "app.operit.assistantLaunch"
        const val OVERLAY_SEND_EXTRA = "app.operit.overlaySendText"
        /** Wake hit wants the floating voice window, not full-screen. */
        const val WAKE_OVERLAY_EXTRA = "app.operit.wakeOverlay"
        @Volatile private var activeActivity: MainActivity? = null
        @Volatile private var foreground = false

        fun currentActivity(): MainActivity? = activeActivity

        /** True while the app itself is on screen (no overlay needed). */
        fun isForeground(): Boolean = foreground
    }

    private lateinit var runtimeHost: AndroidRuntimeHost
    private lateinit var ownerSystem: OwnerSystemCapabilityChannel
    private lateinit var runtimeRouter: RuntimeMethodChannelRouter
    private lateinit var nativeCrashChannel: NativeCrashChannel
    private lateinit var incomingFileChannel: IncomingFileChannel
    private var systemSpeech: SystemSpeechRecognizer? = null
    internal val documentPickerRequest = DocumentPickerRequest()
    private var pendingNotificationActivation: Map<String, String>? = null
    private var notificationActivationReceiverReady = false
    private var assistantChannel: MethodChannel? = null
    private var pendingAssistantLaunch = false
    private var pendingWakeOverlay = false
    /** Floating voice session running: onStop must not show the dot over it. */
    @Volatile private var wakeOverlaySessionActive = false
    private var pendingOverlayText: String? = null

    /** Initializes the runtime host while Flutter owns the system bar layout. */
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        activeActivity = this
        recordNotificationActivation(intent)
        recordAssistantLaunch(intent)
        recordOverlaySend(intent)
        incomingFileChannel.receive(intent)
        requestHighestRefreshRate()
    }

    /** Refreshes host activity state without overriding Flutter system bars. */
    private val dotHandler = android.os.Handler(android.os.Looper.getMainLooper())
    private var pendingDotShow: Runnable? = null

    override fun onResume() {
        super.onResume()
        activeActivity = this
        foreground = true
        requestHighestRefreshRate()
        pendingDotShow?.let { dotHandler.removeCallbacks(it) }
        // Inside Aperio: other windows (mini/operation/voice) stay
        // hanging over the app; only the idle dot hides.
        OperationOverlayService.hideDotIfIdle(this)
    }

    override fun onStop() {
        super.onStop()
        foreground = false
        // Leaving Aperio: mini-window ONLY while a task is running;
        // manual switch-out with no task shows just the dot.
        // 300ms delay avoids flicker on quick window switches.
        if (!wakeOverlaySessionActive) {
            val runnable = Runnable {
                if (!foreground) {
                    if (OperationOverlayService.taskActive) {
                        // Task mini shows even if the idle dot is off.
                        OperationOverlayService.windowizeOnLeave(this)
                    } else if (OperationOverlayService.dotEnabledInSettings(this)) {
                        OperationOverlayService.showDot(this)
                    }
                }
            }
            pendingDotShow = runnable
            dotHandler.postDelayed(runnable, 300)
        }
    }

    override fun onDestroy() {
        if (activeActivity === this) {
            activeActivity = null
        }
        super.onDestroy()
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val runtimeHost = ensureRuntimeHost()
        val ownerSystem = ensureOwnerSystem(runtimeHost)
        FloatingWindowsPlugin.setEngineConfigurer { childEngine ->
            val childRouter = RuntimeMethodChannelRouter(this, runtimeHost, ownerSystem)
            childRouter.configure(childEngine.dartExecutor.binaryMessenger)
            childEngine.addEngineLifecycleListener(object : FlutterEngine.EngineLifecycleListener {
                override fun onPreEngineRestart() {}
                override fun onEngineWillDestroy() { childRouter.clear() }
            })
        }

        runtimeRouter = RuntimeMethodChannelRouter(this, runtimeHost, ownerSystem)
        runtimeRouter.configure(flutterEngine.dartExecutor.binaryMessenger)
        nativeCrashChannel = NativeCrashChannel(this)
        nativeCrashChannel.configure(flutterEngine.dartExecutor.binaryMessenger)
        incomingFileChannel = IncomingFileChannel(this, flutterEngine.dartExecutor.binaryMessenger)
        // Aperio self-update (delta/full APK): installed-APK path for
        // bspatch base, signing-certificate check, system installer.
        // Channel/methods mirror AperioDeltaUpdate.dart.
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "app.operit/aperio_update",
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "getInstalledApkPath" -> result.success(applicationInfo.sourceDir)
                "verifyApkSignature" -> {
                    val path = call.argument<String>("path")
                    // Parsing a 200 MB APK's certificates is quick, but
                    // keep it off the UI thread anyway.
                    Thread {
                        val ok = path != null && aperioSignatureMatches(path)
                        runOnUiThread { result.success(ok) }
                    }.start()
                }
                "installApk" -> {
                    val path = call.argument<String>("path")
                    if (path == null) {
                        result.error("BAD_PATH", "path is required", null)
                    } else {
                        try {
                            result.success(aperioInstallApk(path))
                        } catch (e: Exception) {
                            result.error("INSTALL_FAILED", e.message, null)
                        }
                    }
                }
                else -> result.notImplemented()
            }
        }
        // 系统语音识别通道（app.operit/system_speech），独立注册。
        systemSpeech = SystemSpeechRecognizer(this).also {
            it.configure(flutterEngine.dartExecutor.binaryMessenger)
        }
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "app.operit/app_access",
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "listInstalledApps" -> {
                    // Launchable apps only, so the settings list matches
                    // what the user sees on the home screen. QUERY_ALL_PACKAGES
                    // is already declared in the manifest.
                    try {
                        val pm = packageManager
                        val apps = pm.getInstalledApplications(0)
                            .filter { pm.getLaunchIntentForPackage(it.packageName) != null }
                            .map { info ->
                                mapOf(
                                    "packageName" to info.packageName,
                                    "label" to pm.getApplicationLabel(info).toString(),
                                    "isSystem" to ((info.flags and ApplicationInfo.FLAG_SYSTEM) != 0),
                                )
                            }
                            .sortedBy { (it["label"] as String).lowercase() }
                        result.success(apps)
                    } catch (e: Exception) {
                        result.error("APP_LIST_FAILED", e.message, null)
                    }
                }
                else -> result.notImplemented()
            }
        }
        assistantChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "app.operit/assistant",
        ).also { channel ->
            channel.setMethodCallHandler { call, result ->
                when (call.method) {
                    "takeOverlaySend" -> {
                        val pending = pendingOverlayText
                        pendingOverlayText = null
                        result.success(pending)
                    }
                    "takeAssistantLaunch" -> {
                        val pending = pendingAssistantLaunch
                        pendingAssistantLaunch = false
                        result.success(pending)
                    }
                    "takeWakeOverlay" -> {
                        val pending = pendingWakeOverlay
                        pendingWakeOverlay = false
                        result.success(pending)
                    }
                    "updateVoiceOverlay" -> {
                        // Dart drives the floating voice window:
                        // 在听/识别文字/思考中/回复文字/失败提示.
                        val phase = call.argument<String>("phase") ?: "listening"
                        val text = call.argument<String>("text") ?: ""
                        val level = call.argument<Double>("level")?.toFloat() ?: 0f
                        result.success(
                            OperationOverlayService.updateVoice(
                                this, phase, text, level,
                            ),
                        )
                    }
                    "hideVoiceOverlay" -> {
                        OperationOverlayService.hideVoice(this)
                        result.success(true)
                    }
                    "showResultOverlay" -> {
                        // Background task done: result mini-window,
                        // user can keep typing/speaking there.
                        val text = call.argument<String>("text") ?: ""
                        result.success(
                            OperationOverlayService.showResult(this, text),
                        )
                    }
                    "wakeVoiceDone" -> {
                        // Exchange over: WakeWordService re-arms wake
                        // listening when background wake stays enabled.
                        wakeOverlaySessionActive = false
                        WakeWordService.voiceDone(this)
                        result.success(true)
                    }
                    "startBackgroundWake" -> {
                        try { WakeWordService.start(this); result.success(true) }
                        catch (e: Exception) { result.error("WAKE_START_FAILED", e.message, null) }
                    }
                    "stopBackgroundWake" -> {
                        try { WakeWordService.stop(this); result.success(true) }
                        catch (e: Exception) { result.error("WAKE_STOP_FAILED", e.message, null) }
                    }
                    "setTtsSpeaking" -> {
                        WakeWordService.ttsSpeaking =
                            call.argument<Boolean>("speaking") ?: false
                        result.success(true)
                    }
                    "getWakeDiagnostics" -> {
                        val file = java.io.File(filesDir, "wake_diagnostics.txt")
                        result.success(
                            if (file.exists()) file.readText().take(2000)
                            else "暂无唤醒日志",
                        )
                    }
                    "openOverlaySettings" -> {
                        try {
                            val intent = Intent(
                                android.provider.Settings.ACTION_MANAGE_OVERLAY_PERMISSION,
                                android.net.Uri.parse("package:$packageName"),
                            )
                            startActivity(intent); result.success(true)
                        } catch (e: Exception) { result.error("OVERLAY_SETTINGS_FAILED", e.message, null) }
                    }
                    "automationHalt" -> {
                        // Dart stop/takeover (chat stop button, voice
                        // cancel): latch native automation immediately,
                        // before the Core cancellation round-trip.
                        AndroidUiServer.haltAutomation(
                            call.argument<String>("reason") ?: "stopped",
                        )
                        result.success(true)
                    }
                    "automationResume" -> {
                        // Only a fresh user message clears the halt.
                        AndroidUiServer.clearAutomationHalt()
                        result.success(true)
                    }
                    "setTaskActive" -> {
                        OperationOverlayService.taskActive =
                            call.argument<Boolean>("active") ?: false
                        result.success(true)
                    }
                    "appendOverlayHistory" -> {
                        OperationOverlayService.appendHistory(
                            this, call.argument<String>("text") ?: "",
                        )
                        result.success(true)
                    }
                    "showFloatingDot" -> {
                        result.success(OperationOverlayService.showDot(this))
                    }
                    "hideFloatingDot" -> {
                        OperationOverlayService.hide(this, bringFront = false)
                        result.success(true)
                    }
                    "overlayPermissionGranted" -> {
                        result.success(android.provider.Settings.canDrawOverlays(this))
                    }
                    "openShizukuApp" -> {
                        // Jump to the Shizuku app for start/pairing guidance;
                        // embedded Shizuku users get an honest error instead.
                        val launch = packageManager.getLaunchIntentForPackage(
                            "moe.shizuku.privileged.api",
                        )
                        if (launch != null) {
                            startActivity(launch.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
                            result.success(true)
                        } else {
                            result.error("SHIZUKU_NOT_INSTALLED", "Shizuku app not installed", null)
                        }
                    }
                    "probeUiNodeTree" -> {
                        // Deploying/reading through the shell UiAutomation
                        // endpoint can take seconds; never block the UI
                        // thread. Returns a JSON string (see
                        // AndroidUiServer.probeNodeTree) with a Chinese
                        // message, node counts and a node sample.
                        Thread {
                            val json = try {
                                AndroidUiServer.shared(applicationContext).probeNodeTree()
                                    .put("accessibilityEnabled", AndroidUiServer.shared(applicationContext).accessibilityEnabled())
                                    .put("accessibilityCompanionEnabled", accessibilityCompanionEnabled())
                                    .toString()
                            } catch (e: Exception) {
                                org.json.JSONObject().put("ok", false)
                                    .put("message", "检测失败：${e.message ?: e.javaClass.simpleName}")
                                    .toString()
                            }
                            runOnUiThread { result.success(json) }
                        }.start()
                    }
                    "uiBackendStatus" -> {
                        Thread {
                            val json = try {
                                AndroidUiServer.shared(applicationContext).backendStatus()
                                    .put("accessibilityEnabled", AndroidUiServer.shared(applicationContext).accessibilityEnabled())
                                    .put("accessibilityCompanionEnabled", accessibilityCompanionEnabled())
                                    .toString()
                            } catch (e: Exception) {
                                org.json.JSONObject().put("ok", false)
                                    .put("message", "状态读取失败：${e.message ?: e.javaClass.simpleName}")
                                    .toString()
                            }
                            runOnUiThread { result.success(json) }
                        }.start()
                    }
                    "openBatterySettings" -> {
                        // Samsung guide entry (see SamsungBatteryGuide):
                        // exemption prompt first, then the per-app battery
                        // page （不受限制/永不休眠）, then generic fallbacks.
                        var lastError: Exception? = null
                        var opened = false
                        for (intent in batteryWhitelistIntents(this)) {
                            try {
                                startActivity(intent); opened = true; break
                            } catch (e: Exception) { lastError = e }
                        }
                        if (opened) result.success(true)
                        else result.error(
                            "BATTERY_SETTINGS_FAILED",
                            lastError?.message ?: "no battery settings page",
                            null,
                        )
                    }
                    "isBatteryWhitelisted" -> {
                        result.success(isIgnoringBatteryOptimizations(this))
                    }
                    "getStatusLights" -> {
                        // 状态灯自检：电池白名单/自启动/悬浮窗/Shizuku
                        // 一次返回，Dart 直接渲染红绿灯（自启动为
                        // unknown，见 AndroidStatusLights 说明）。
                        result.success(AndroidStatusLights.status(this))
                    }
                    "openStatusLightSetting" -> {
                        val key = call.argument<String>("key") ?: ""
                        result.success(
                            AndroidStatusLights.openSetting(this, key),
                        )
                    }
                    else -> result.notImplemented()
                }
            }
        }
    }


    /**
     * True when the APK at [path] carries exactly the same signing
     * certificate set as the running app, so overlay install keeps data.
     */
    @Suppress("DEPRECATION")
    private fun aperioSignatureMatches(path: String): Boolean {
        return try {
            val pm = packageManager
            val mine: Set<String>
            val theirs: Set<String>
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                val flags = android.content.pm.PackageManager.GET_SIGNING_CERTIFICATES
                mine = pm.getPackageInfo(packageName, flags)
                    .signingInfo?.apkContentsSigners
                    ?.map { it.toCharsString() }?.toSet() ?: return false
                theirs = pm.getPackageArchiveInfo(path, flags)
                    ?.signingInfo?.apkContentsSigners
                    ?.map { it.toCharsString() }?.toSet() ?: return false
            } else {
                val flags = android.content.pm.PackageManager.GET_SIGNATURES
                mine = pm.getPackageInfo(packageName, flags)
                    .signatures?.map { it.toCharsString() }?.toSet() ?: return false
                theirs = pm.getPackageArchiveInfo(path, flags)
                    ?.signatures?.map { it.toCharsString() }?.toSet() ?: return false
            }
            mine.isNotEmpty() && mine == theirs
        } catch (_: Exception) {
            false
        }
    }

    /**
     * Opens the system installer for a downloaded/synthesized update APK
     * through the existing OperitOpenFileProvider grant. Returns false
     * (after opening the unknown-sources settings page) when the user
     * still has to allow Aperio to install apps; Dart keeps the APK and
     * retries. REQUEST_INSTALL_PACKAGES is declared in the manifest.
     */
    private fun aperioInstallApk(path: String): Boolean {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O &&
            !packageManager.canRequestPackageInstalls()
        ) {
            startActivity(
                Intent(
                    android.provider.Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                    android.net.Uri.parse("package:$packageName"),
                ),
            )
            return false
        }
        val apk = java.io.File(path)
        require(apk.isFile) { "update APK missing: $path" }
        val uri = OperitOpenFileProvider.uriForFile(this, apk)
        startActivity(
            Intent(Intent.ACTION_VIEW).apply {
                setDataAndType(uri, "application/vnd.android.package-archive")
                clipData = android.content.ClipData.newRawUri("Aperio update", uri)
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            },
        )
        return true
    }

    /** Whether the accessibility companion service is currently enabled in system settings. */
    private fun accessibilityCompanionEnabled(): Boolean = try {
        val manager = getSystemService(android.view.accessibility.AccessibilityManager::class.java)
        manager.getEnabledAccessibilityServiceList(
            android.accessibilityservice.AccessibilityServiceInfo.FEEDBACK_ALL_MASK,
        ).any {
            val service = it.resolveInfo.serviceInfo
            service.packageName == BuildConfig.OPERIT_ACCESSIBILITY_PACKAGE &&
                service.name == "app.operit.accessibility.UiAccessibilityService"
        }
    } catch (_: Exception) {
        false
    }

    /** Dot mini-window 发送: deliver typed text into the chat composer. */
    fun requestOverlaySend(text: String) {
        val trimmed = text.trim()
        if (trimmed.isEmpty()) return
        pendingOverlayText = trimmed
        runOnUiThread {
            try {
                assistantChannel?.invokeMethod(
                    "overlaySend",
                    mapOf("text" to trimmed),
                    object : MethodChannel.Result {
                        override fun success(result: Any?) { pendingOverlayText = null }
                        override fun error(c: String, m: String?, d: Any?) {}
                        override fun notImplemented() {}
                    },
                )
            } catch (_: Exception) {
                // Keep pending; takeOverlaySend delivers on chat bind.
            }
        }
    }

    private fun recordOverlaySend(intent: Intent?) {
        val text = intent?.getStringExtra(OVERLAY_SEND_EXTRA)?.trim()
        if (!text.isNullOrEmpty()) requestOverlaySend(text)
    }

    /**
     * Wake hit / dot long-press / mini 说话: start listening in Dart.
     * With [overlay] the exchange stays in the floating voice window
     * and this activity is never brought to the front.
     */
    fun requestWakeVoice(overlay: Boolean) {
        pendingAssistantLaunch = true
        pendingWakeOverlay = overlay
        if (overlay) wakeOverlaySessionActive = true
        runOnUiThread {
            try {
                assistantChannel?.invokeMethod(
                    "wakeVoice",
                    mapOf("overlay" to overlay),
                    object : MethodChannel.Result {
                        override fun success(result: Any?) {
                            pendingAssistantLaunch = false
                            pendingWakeOverlay = false
                        }
                        override fun error(c: String, m: String?, d: Any?) {}
                        override fun notImplemented() {}
                    },
                )
            } catch (_: Exception) {
                // Keep pending; takeAssistantLaunch delivers on bind.
            }
        }
    }

    /** Voice overlay 取消: stop listening/speaking/processing in Dart. */
    fun requestOverlayVoiceCancel(close: Boolean = false) {
        runOnUiThread {
            try {
                assistantChannel?.invokeMethod(
                    "overlayVoiceCancel",
                    mapOf("close" to close),
                )
            } catch (_: Exception) {
            }
        }
    }

    /** Voice overlay 打断: stop TTS and listen for a new command. */
    fun requestOverlayVoiceInterrupt() {
        runOnUiThread {
            try {
                assistantChannel?.invokeMethod("overlayVoiceInterrupt", null)
            } catch (_: Exception) {
            }
        }
    }

    /** Voice overlay 全屏: Dart stops driving the floating window. */
    fun requestOverlayFullscreen() {
        wakeOverlaySessionActive = false
        runOnUiThread {
            try {
                assistantChannel?.invokeMethod("overlayFullscreen", null)
            } catch (_: Exception) {
            }
        }
    }

    /** Floating mini-window 停止: halt native automation at once, then
     * cancel the current turn in Flutter. The latch lands first so the
     * next tool step is blocked even if Dart/Core cancellation lags. */
    fun requestOverlayStop() {
        AndroidUiServer.haltAutomation("stopped")
        runOnUiThread {
            try {
                assistantChannel?.invokeMethod("overlayStop", null)
            } catch (_: Exception) {
            }
        }
    }

    /** 接管: pause automatic execution immediately; the user operates
     * the device themselves and the model must not fight for control.
     * Dart cancels the turn; only a fresh user message resumes. */
    fun requestOverlayTakeover() {
        AndroidUiServer.haltAutomation("takeover")
        runOnUiThread {
            try {
                assistantChannel?.invokeMethod("overlayTakeover", null)
            } catch (_: Exception) {
            }
        }
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        systemSpeech?.dispose()
        systemSpeech = null
        if (::incomingFileChannel.isInitialized) incomingFileChannel.clear()
        try {
            if (::ownerSystem.isInitialized) {
                ownerSystem.release()
            }
            if (::runtimeRouter.isInitialized) {
                runtimeRouter.clear()
            }
        } catch (_: Exception) {
        }
        super.cleanUpFlutterEngine(flutterEngine)
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        if (systemSpeech?.onRequestPermissionsResult(requestCode, grantResults) == true) {
            return
        }
        if (::runtimeRouter.isInitialized &&
            runtimeRouter.onRequestPermissionsResult(requestCode, permissions, grantResults)
        ) {
            return
        }
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
    }

    /** Delivers document-picker results to platform channels that own the selected content stream. */
    @Deprecated("Deprecated in Android API 35")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (documentPickerRequest.onActivityResult(requestCode, resultCode, data)) return
        if (::runtimeRouter.isInitialized && runtimeRouter.onActivityResult(requestCode, resultCode)) {
            return
        }
        super.onActivityResult(requestCode, resultCode, data)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        recordNotificationActivation(intent)
        recordAssistantLaunch(intent)
        recordOverlaySend(intent)
        incomingFileChannel.receive(intent)
    }

    /**
     * Records a Siri-style assistant launch (system assist gesture,
     * voice-assist intent, or the voice home-screen shortcut) so Flutter
     * can open straight into listening, now or once its handler is ready.
     */
    private fun recordAssistantLaunch(intent: Intent?) {
        // NOTE: the wake-word service launches us with an explicit intent
        // that carries only the extra and no action. Do not bail out on a
        // null action, or wake hits open the chat without listening.
        if (intent == null) return
        val action = intent.action
        val isAssistantLaunch = action == Intent.ACTION_ASSIST ||
            action == "android.intent.action.VOICE_ASSIST" ||
            intent.getBooleanExtra(ASSISTANT_LAUNCH_EXTRA, false) ||
            intent.getStringExtra(ASSISTANT_LAUNCH_EXTRA) == "true"
        if (!isAssistantLaunch) return
        val wakeOverlay = intent.getBooleanExtra(WAKE_OVERLAY_EXTRA, false) &&
            android.provider.Settings.canDrawOverlays(this)
        if (wakeOverlay) {
            pendingWakeOverlay = true
            wakeOverlaySessionActive = true
        }
        // Keep the launch pending until Dart acknowledges it: the channel
        // may exist before the chat page has bound its handler, and a
        // fire-and-forget invoke would be lost in that window. The chat
        // page also pulls via takeAssistantLaunch when it binds.
        pendingAssistantLaunch = true
        val channel = assistantChannel ?: return
        try {
            channel.invokeMethod(
                "assistantLaunch",
                mapOf("overlay" to wakeOverlay),
                object : MethodChannel.Result {
                    override fun success(result: Any?) {
                        pendingAssistantLaunch = false
                        pendingWakeOverlay = false
                        if (wakeOverlay) {
                            // Cold wake start: the engine exists only to
                            // serve the floating voice window. Step back
                            // behind the user's previous app; the overlay
                            // (already showing 在听) stays on top. If the
                            // system refuses, we simply stay full-screen.
                            dotHandler.postDelayed({
                                try { moveTaskToBack(true) } catch (_: Exception) {}
                            }, 500)
                        }
                    }

                    override fun error(
                        errorCode: String,
                        errorMessage: String?,
                        errorDetails: Any?,
                    ) {
                        // Keep pending; takeAssistantLaunch will deliver it.
                    }

                    override fun notImplemented() {
                        // Keep pending; takeAssistantLaunch will deliver it.
                    }
                },
            )
        } catch (_: Exception) {
            // Keep pending; takeAssistantLaunch will deliver it.
        }
    }

    /** Rejects accidental local runtime creation from a module client process. */
    fun ensureHostEventRuntimeHandle(): Long {
        check(!isExternalRuntime) { "The module client does not own a local Core" }
        return ensureRuntimeHost().ensureRuntimeHandle()
    }

    fun handleRuntimeHostRequest(methodName: String, payloadJson: String): String {
        return ensureOwnerSystem(ensureRuntimeHost()).handleRuntimeHostRequest(methodName, payloadJson)
    }

    /** Returns and clears the notification activation recorded during application startup. */
    fun takeNotificationActivation(): Map<String, String>? {
        val activation = pendingNotificationActivation
        pendingNotificationActivation = null
        return activation
    }

    /** Marks the Dart notification receiver ready and dispatches the queued activation. */
    fun markNotificationActivationReceiverReady() {
        notificationActivationReceiverReady = true
        val activation = takeNotificationActivation() ?: return
        runtimeRouter.emitNotificationActivation(activation)
    }

    /** Returns the process-level Runtime host shared with the Core service. */
    private fun ensureRuntimeHost(): AndroidRuntimeHost {
        if (!::runtimeHost.isInitialized) {
            runtimeHost = AndroidCoreRuntime.get(applicationContext)
        }
        return runtimeHost
    }

    private fun ensureOwnerSystem(runtimeHost: AndroidRuntimeHost): OwnerSystemCapabilityChannel {
        if (!::ownerSystem.isInitialized) {
            ownerSystem = OwnerSystemCapabilityChannel(this, runtimeHost)
        }
        return ownerSystem
    }

    /** Parses and records the notification activation embedded in one launch intent. */
    private fun recordNotificationActivation(intent: Intent?) {
        val encodedActivation = intent?.getStringExtra(NOTIFICATION_ACTIVATION_EXTRA) ?: return
        when (
            val decoded = NotificationActivationCodec.decode(encodedActivation) { message, error ->
                Log.w(TAG, message, error)
            }
        ) {
            is NotificationActivationDecode.Accepted -> {
                if (notificationActivationReceiverReady && ::runtimeRouter.isInitialized) {
                    runtimeRouter.emitNotificationActivation(decoded.activation)
                    return
                }
                pendingNotificationActivation = decoded.activation
            }
            is NotificationActivationDecode.Rejected ->
                // The activation is discarded (WARN already logged by the codec);
                // the launch itself still proceeds.
                Unit
        }
    }

    private fun requestHighestRefreshRate() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M) {
            return
        }
        val display = currentDisplay() ?: return
        val currentMode = display.mode ?: return
        val preferredMode =
            display.supportedModes
                .filter {
                    it.physicalWidth == currentMode.physicalWidth &&
                        it.physicalHeight == currentMode.physicalHeight
                }
                .maxByOrNull { it.refreshRate }
                ?: return

        if (preferredMode.modeId == currentMode.modeId) {
            return
        }

        val attributes = window.attributes
        if (attributes.preferredDisplayModeId == preferredMode.modeId) {
            return
        }
        attributes.preferredDisplayModeId = preferredMode.modeId
        window.attributes = attributes
        Log.i(
            TAG,
            "Requested display mode ${preferredMode.physicalWidth}x${preferredMode.physicalHeight}@${preferredMode.refreshRate}Hz",
        )
    }

    @Suppress("DEPRECATION")
    private fun currentDisplay(): Display? {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            display
        } else {
            windowManager.defaultDisplay
        }
    }

}

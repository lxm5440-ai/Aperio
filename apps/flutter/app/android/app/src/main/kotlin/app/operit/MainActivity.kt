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
        @Volatile private var activeActivity: MainActivity? = null

        fun currentActivity(): MainActivity? = activeActivity
    }

    private lateinit var runtimeHost: AndroidRuntimeHost
    private lateinit var ownerSystem: OwnerSystemCapabilityChannel
    private lateinit var runtimeRouter: RuntimeMethodChannelRouter
    private lateinit var nativeCrashChannel: NativeCrashChannel
    private lateinit var incomingFileChannel: IncomingFileChannel
    internal val documentPickerRequest = DocumentPickerRequest()
    private var pendingNotificationActivation: Map<String, String>? = null
    private var notificationActivationReceiverReady = false
    private var assistantChannel: MethodChannel? = null
    private var pendingAssistantLaunch = false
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
        requestHighestRefreshRate()
        pendingDotShow?.let { dotHandler.removeCallbacks(it) }
        // Resident light dot: hidden while the app is foreground.
        OperationOverlayService.hideDotIfIdle(this)
    }

    override fun onStop() {
        super.onStop()
        // ...and it comes back by itself when the user leaves the app,
        // instead of vanishing after one trip back into the chat.
        // 300ms delay avoids flicker on quick window switches.
        if (OperationOverlayService.dotEnabledInSettings(this)) {
            val runnable = Runnable { OperationOverlayService.showDot(this) }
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
                    "probeUiNodeTree" -> {
                        // Deploying/reading through the shell UiAutomation
                        // endpoint can take seconds; never block the UI
                        // thread. Returns a JSON string (see
                        // AndroidUiServer.probeNodeTree) with a Chinese
                        // message, node counts and a node sample.
                        Thread {
                            val json = try {
                                AndroidUiServer.shared(applicationContext).probeNodeTree()
                                    .put("shizukuOnlyMode", AndroidUiServer.shared(applicationContext).shizukuOnlyMode())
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
                                    .put("shizukuOnlyMode", AndroidUiServer.shared(applicationContext).shizukuOnlyMode())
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
                        try {
                            val intent = Intent(android.provider.Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS)
                                .setData(android.net.Uri.parse("package:$packageName"))
                            startActivity(intent); result.success(true)
                        } catch (e: Exception) { result.error("BATTERY_SETTINGS_FAILED", e.message, null) }
                    }
                    else -> result.notImplemented()
                }
            }
        }
    }

    /** Whether the accessibility companion is currently enabled (fallback backend state). */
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

    /** Floating mini-window 停止: cancel the current turn in Flutter. */
    fun requestOverlayStop() {
        runOnUiThread {
            try {
                assistantChannel?.invokeMethod("overlayStop", null)
            } catch (_: Exception) {
            }
        }
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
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
        // Keep the launch pending until Dart acknowledges it: the channel
        // may exist before the chat page has bound its handler, and a
        // fire-and-forget invoke would be lost in that window. The chat
        // page also pulls via takeAssistantLaunch when it binds.
        pendingAssistantLaunch = true
        val channel = assistantChannel ?: return
        try {
            channel.invokeMethod(
                "assistantLaunch",
                null,
                object : MethodChannel.Result {
                    override fun success(result: Any?) {
                        pendingAssistantLaunch = false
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

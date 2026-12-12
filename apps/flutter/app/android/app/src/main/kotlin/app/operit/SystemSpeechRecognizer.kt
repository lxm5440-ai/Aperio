package app.operit

import android.Manifest
import android.app.Activity
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import android.speech.RecognitionListener
import android.speech.RecognitionService
import android.speech.RecognizerIntent
import android.speech.SpeechRecognizer
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel

/**
 * Android 系统语音识别（SpeechRecognizer）通道：免下载本地模型、免 API。
 *
 * 移植 ROM（如 AstroOS）上系统识别服务是否存在未知，所以 detect 如实汇报：
 * 服务列表、是否设备端、中文支持（查不到就是 unknown，绝不假装支持）。
 *
 * 通道：
 * - MethodChannel `app.operit/system_speech`：detect / start / stop /
 *   cancel / requestPermission / getPreferred / setPreferred
 * - EventChannel `app.operit/system_speech/events`：ready / partial /
 *   final / error / rms 事件（Map，含 type 字段）
 *
 * SpeechRecognizer 必须在主线程创建与调用；本类所有入口都切到主线程。
 */
class SystemSpeechRecognizer(private val activity: Activity) {
    companion object {
        const val METHOD_CHANNEL = "app.operit/system_speech"
        const val EVENT_CHANNEL = "app.operit/system_speech/events"
        private const val PERMISSION_REQUEST_CODE = 48262
        private const val PREFS_NAME = "operit_system_speech"
        private const val PREF_PREFERRED = "preferred"
        private const val LANGUAGE_QUERY_TIMEOUT_MS = 900L
    }

    private val mainHandler = Handler(Looper.getMainLooper())
    private var methodChannel: MethodChannel? = null
    private var eventChannel: EventChannel? = null
    private var eventSink: EventChannel.EventSink? = null

    private var recognizer: SpeechRecognizer? = null
    private var recognizerOnDevice = false
    private var listening = false
    private var pendingPermissionResult: MethodChannel.Result? = null

    fun configure(messenger: BinaryMessenger) {
        methodChannel = MethodChannel(messenger, METHOD_CHANNEL).also { channel ->
            channel.setMethodCallHandler { call, result ->
                when (call.method) {
                    "detect" -> detect(
                        includeLanguages = call.argument<Boolean>("includeLanguages") ?: true,
                        result = result,
                    )
                    "start" -> start(
                        language = call.argument<String>("language") ?: "zh-CN",
                        result = result,
                    )
                    "stop" -> {
                        stopListening()
                        result.success(true)
                    }
                    "cancel" -> {
                        cancelListening()
                        result.success(true)
                    }
                    "requestPermission" -> requestPermission(result)
                    "getPreferred" -> result.success(isPreferred())
                    "setPreferred" -> {
                        setPreferred(call.argument<Boolean>("preferred") ?: false)
                        result.success(true)
                    }
                    else -> result.notImplemented()
                }
            }
        }
        eventChannel = EventChannel(messenger, EVENT_CHANNEL).also { channel ->
            channel.setStreamHandler(object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                    eventSink = events
                }

                override fun onCancel(arguments: Any?) {
                    eventSink = null
                }
            })
        }
    }

    /** Releases the recognizer and channels; called from engine cleanup. */
    fun dispose() {
        mainHandler.post {
            destroyRecognizer()
            methodChannel?.setMethodCallHandler(null)
            eventChannel?.setStreamHandler(null)
            eventSink = null
            pendingPermissionResult = null
        }
    }

    // ------------------------------------------------------------------
    // 偏好（用户是否选了系统识别；原 STT 配置保留作回退）
    // ------------------------------------------------------------------

    private fun isPreferred(): Boolean =
        activity.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            .getBoolean(PREF_PREFERRED, false)

    private fun setPreferred(preferred: Boolean) {
        activity.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            .edit()
            .putBoolean(PREF_PREFERRED, preferred)
            .apply()
    }

    // ------------------------------------------------------------------
    // 检测
    // ------------------------------------------------------------------

    private fun detect(includeLanguages: Boolean, result: MethodChannel.Result) {
        mainHandler.post {
            val base = detectBase()
            if (!includeLanguages || base["available"] != true) {
                result.success(base)
                return@post
            }
            querySupportedLanguages { languages ->
                val merged = HashMap(base)
                if (languages == null) {
                    merged["languageSupport"] = "unknown"
                    merged["languages"] = emptyList<String>()
                } else {
                    merged["languages"] = languages
                    merged["languageSupport"] =
                        if (languages.any { isChineseTag(it) }) "supported" else "unsupported"
                }
                result.success(merged)
            }
        }
    }

    /** Synchronous part of detection; language support starts as unknown. */
    private fun detectBase(): Map<String, Any?> {
        val available = try {
            SpeechRecognizer.isRecognitionAvailable(activity)
        } catch (_: Exception) {
            false
        }
        val onDeviceAvailable = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            try {
                SpeechRecognizer.isOnDeviceRecognitionAvailable(activity)
            } catch (_: Exception) {
                false
            }
        } else {
            false
        }
        val services = queryRecognitionServices()
        val defaultPackage = defaultRecognitionPackage()
        val hasPermission = hasRecordPermission()
        val reason = when {
            !available && services.isEmpty() ->
                "这台设备上没有找到系统语音识别服务（移植 ROM 可能没带），系统识别用不了"
            !available ->
                "系统里有识别服务，但当前不可用（可能被禁用或缺少语言包）"
            else -> null
        }
        return mapOf(
            "available" to available,
            "onDeviceAvailable" to onDeviceAvailable,
            "sdkInt" to Build.VERSION.SDK_INT,
            "services" to services,
            "defaultServicePackage" to defaultPackage,
            "languageSupport" to "unknown",
            "languages" to emptyList<String>(),
            "hasRecordPermission" to hasPermission,
            "reason" to reason,
        )
    }

    private fun queryRecognitionServices(): List<Map<String, Any?>> {
        return try {
            val intent = Intent(RecognitionService.SERVICE_INTERFACE)
            @Suppress("DEPRECATION")
            val resolved = activity.packageManager.queryIntentServices(
                intent,
                PackageManager.GET_META_DATA,
            )
            resolved.mapNotNull { info ->
                val serviceInfo = info.serviceInfo ?: return@mapNotNull null
                mapOf<String, Any?>(
                    "packageName" to serviceInfo.packageName,
                    "label" to try {
                        info.loadLabel(activity.packageManager).toString()
                    } catch (_: Exception) {
                        serviceInfo.packageName
                    },
                )
            }.distinctBy { it["packageName"] }
        } catch (_: Exception) {
            emptyList()
        }
    }

    private fun defaultRecognitionPackage(): String? {
        return try {
            // Internal secure setting naming the default recognition service
            // component ("package/class"); absent on many ROMs.
            val raw = Settings.Secure.getString(
                activity.contentResolver,
                "voice_recognition_service",
            )
            raw?.substringBefore('/')?.takeIf { it.isNotBlank() }
        } catch (_: Exception) {
            null
        }
    }

    /**
     * Asks the default recognition service which languages it supports via
     * the voice-details broadcast. Many services never answer; null means
     * "unknown", reported honestly instead of guessed.
     */
    private fun querySupportedLanguages(callback: (List<String>?) -> Unit) {
        val intent = try {
            RecognizerIntent.getVoiceDetailsIntent(activity)
        } catch (_: Exception) {
            null
        }
        if (intent == null) {
            callback(null)
            return
        }
        var answered = false
        fun answer(languages: List<String>?) {
            if (answered) return
            answered = true
            callback(languages)
        }
        val receiver = object : BroadcastReceiver() {
            override fun onReceive(context: Context?, received: Intent?) {
                val extras = try {
                    getResultExtras(true)
                } catch (_: Exception) {
                    null
                }
                val languages = extras
                    ?.getStringArrayList(RecognizerIntent.EXTRA_SUPPORTED_LANGUAGES)
                answer(languages?.toList())
            }
        }
        try {
            activity.sendOrderedBroadcast(
                intent,
                null,
                receiver,
                mainHandler,
                Activity.RESULT_OK,
                null,
                null,
            )
        } catch (_: Exception) {
            answer(null)
            return
        }
        mainHandler.postDelayed({ answer(null) }, LANGUAGE_QUERY_TIMEOUT_MS)
    }

    private fun isChineseTag(tag: String): Boolean {
        val normalized = tag.trim().replace('_', '-').lowercase()
        return normalized == "zh" || normalized.startsWith("zh-")
    }

    // ------------------------------------------------------------------
    // 权限
    // ------------------------------------------------------------------

    private fun hasRecordPermission(): Boolean =
        Build.VERSION.SDK_INT < Build.VERSION_CODES.M ||
            activity.checkSelfPermission(Manifest.permission.RECORD_AUDIO) ==
            PackageManager.PERMISSION_GRANTED

    private fun requestPermission(result: MethodChannel.Result) {
        if (hasRecordPermission()) {
            result.success(true)
            return
        }
        if (pendingPermissionResult != null) {
            result.error("PERMISSION_REQUEST_ACTIVE", "麦克风权限请求正在进行中", null)
            return
        }
        pendingPermissionResult = result
        try {
            activity.requestPermissions(
                arrayOf(Manifest.permission.RECORD_AUDIO),
                PERMISSION_REQUEST_CODE,
            )
        } catch (e: Exception) {
            pendingPermissionResult = null
            result.error("PERMISSION_REQUEST_FAILED", e.message, null)
        }
    }

    /** Returns true when this class consumed the permission result. */
    fun onRequestPermissionsResult(requestCode: Int, grantResults: IntArray): Boolean {
        if (requestCode != PERMISSION_REQUEST_CODE) return false
        val granted = grantResults.isNotEmpty() &&
            grantResults[0] == PackageManager.PERMISSION_GRANTED
        pendingPermissionResult?.success(granted)
        pendingPermissionResult = null
        return true
    }

    // ------------------------------------------------------------------
    // 识别
    // ------------------------------------------------------------------

    private fun start(language: String, result: MethodChannel.Result) {
        mainHandler.post {
            if (!hasRecordPermission()) {
                result.error(
                    "PERMISSION_DENIED",
                    "没有麦克风权限，系统语音识别无法开始；请先在设置里授权麦克风",
                    null,
                )
                return@post
            }
            val available = try {
                SpeechRecognizer.isRecognitionAvailable(activity)
            } catch (_: Exception) {
                false
            }
            if (!available) {
                result.error(
                    "NO_SERVICE",
                    "这台设备上没有可用的系统语音识别服务",
                    null,
                )
                return@post
            }
            try {
                // Prefer the on-device recognizer (offline, no network);
                // fall back to the default (usually cloud) service.
                val preferOnDevice = Build.VERSION.SDK_INT >= Build.VERSION_CODES.S &&
                    try {
                        SpeechRecognizer.isOnDeviceRecognitionAvailable(activity)
                    } catch (_: Exception) {
                        false
                    }
                val created = if (preferOnDevice) {
                    SpeechRecognizer.createOnDeviceSpeechRecognizer(activity)
                } else {
                    SpeechRecognizer.createSpeechRecognizer(activity)
                }
                destroyRecognizer()
                recognizer = created
                recognizerOnDevice = preferOnDevice
                created.setRecognitionListener(recognitionListener)
                val intent = Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH).apply {
                    putExtra(
                        RecognizerIntent.EXTRA_LANGUAGE_MODEL,
                        RecognizerIntent.LANGUAGE_MODEL_FREE_FORM,
                    )
                    putExtra(RecognizerIntent.EXTRA_LANGUAGE, language)
                    putExtra(RecognizerIntent.EXTRA_PARTIAL_RESULTS, true)
                    putExtra(RecognizerIntent.EXTRA_MAX_RESULTS, 1)
                    putExtra(RecognizerIntent.EXTRA_CALLING_PACKAGE, activity.packageName)
                    if (preferOnDevice) {
                        putExtra(RecognizerIntent.EXTRA_PREFER_OFFLINE, true)
                    }
                }
                listening = true
                created.startListening(intent)
                result.success(mapOf("onDevice" to preferOnDevice))
            } catch (e: Exception) {
                listening = false
                destroyRecognizer()
                result.error(
                    "START_FAILED",
                    "系统语音识别启动失败：${e.message ?: e.javaClass.simpleName}",
                    null,
                )
            }
        }
    }

    private fun stopListening() {
        mainHandler.post {
            if (!listening) return@post
            try {
                recognizer?.stopListening()
            } catch (_: Exception) {
                // Final result may never arrive; Dart side times out and
                // falls back to the partial transcript.
            }
        }
    }

    private fun cancelListening() {
        mainHandler.post {
            listening = false
            try {
                recognizer?.cancel()
            } catch (_: Exception) {
            }
            destroyRecognizer()
        }
    }

    private fun destroyRecognizer() {
        val current = recognizer ?: return
        recognizer = null
        listening = false
        try {
            current.destroy()
        } catch (_: Exception) {
        }
    }

    private val recognitionListener = object : RecognitionListener {
        override fun onReadyForSpeech(params: Bundle?) {
            emit(mapOf("type" to "ready", "onDevice" to recognizerOnDevice))
        }

        override fun onBeginningOfSpeech() {
            emit(mapOf("type" to "beginning"))
        }

        override fun onRmsChanged(rmsdB: Float) {
            emit(mapOf("type" to "rms", "rms" to rmsdB.toDouble()))
        }

        override fun onBufferReceived(buffer: ByteArray?) {}

        override fun onEndOfSpeech() {
            emit(mapOf("type" to "endOfSpeech"))
        }

        override fun onError(error: Int) {
            listening = false
            val (code, message) = describeError(error)
            emit(
                mapOf(
                    "type" to "error",
                    "code" to code,
                    "message" to message,
                    "rawCode" to error,
                ),
            )
            destroyRecognizer()
        }

        override fun onResults(results: Bundle?) {
            listening = false
            val text = firstResult(results)
            emit(
                mapOf(
                    "type" to "final",
                    "text" to text,
                    "onDevice" to recognizerOnDevice,
                ),
            )
            destroyRecognizer()
        }

        override fun onPartialResults(partialResults: Bundle?) {
            val text = firstResult(partialResults)
            if (text.isNotEmpty()) {
                emit(mapOf("type" to "partial", "text" to text))
            }
        }

        override fun onEvent(eventType: Int, params: Bundle?) {}
    }

    private fun firstResult(bundle: Bundle?): String {
        val list = bundle?.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION)
        return list?.firstOrNull()?.trim().orEmpty()
    }

    /** Maps SpeechRecognizer error codes to a stable code + Chinese text. */
    private fun describeError(error: Int): Pair<String, String> = when (error) {
        SpeechRecognizer.ERROR_NETWORK_TIMEOUT ->
            "NETWORK_TIMEOUT" to "系统语音识别网络超时（云端服务连不上）"
        SpeechRecognizer.ERROR_NETWORK ->
            "NETWORK" to "系统语音识别网络错误（云端服务连不上，检查网络或代理）"
        SpeechRecognizer.ERROR_AUDIO ->
            "AUDIO" to "麦克风录音出错，系统语音识别无法继续"
        SpeechRecognizer.ERROR_SERVER ->
            "SERVER" to "系统语音识别服务返回错误"
        SpeechRecognizer.ERROR_CLIENT ->
            "CLIENT" to "系统语音识别被中断（可能被其他应用占用麦克风）"
        SpeechRecognizer.ERROR_SPEECH_TIMEOUT ->
            "SPEECH_TIMEOUT" to "没听到说话，系统语音识别已超时"
        SpeechRecognizer.ERROR_NO_MATCH ->
            "NO_MATCH" to "系统语音识别没听清（也可能是不支持中文）"
        SpeechRecognizer.ERROR_RECOGNIZER_BUSY ->
            "BUSY" to "系统语音识别正忙，请稍后再试"
        SpeechRecognizer.ERROR_INSUFFICIENT_PERMISSIONS ->
            "PERMISSION_DENIED" to "没有麦克风权限，系统语音识别无法开始"
        SpeechRecognizer.ERROR_TOO_MANY_REQUESTS ->
            "TOO_MANY_REQUESTS" to "系统语音识别请求太频繁，请稍后再试"
        SpeechRecognizer.ERROR_SERVER_DISCONNECTED ->
            "SERVER_DISCONNECTED" to "系统语音识别服务连接已断开"
        SpeechRecognizer.ERROR_LANGUAGE_NOT_SUPPORTED ->
            "LANGUAGE_NOT_SUPPORTED" to "系统语音识别不支持中文（zh-CN）"
        SpeechRecognizer.ERROR_LANGUAGE_UNAVAILABLE ->
            "LANGUAGE_UNAVAILABLE" to "系统语音识别的中文语言包不可用（可能需要先下载语言包）"
        SpeechRecognizer.ERROR_CANNOT_CHECK_SUPPORT ->
            "CANNOT_CHECK_SUPPORT" to "无法确认系统语音识别是否支持中文"
        SpeechRecognizer.ERROR_CANNOT_LISTEN_TO_DOWNLOAD_EVENTS ->
            "CLIENT" to "系统语音识别语言包下载监听失败"
        else -> "UNKNOWN" to "系统语音识别失败（错误码 $error）"
    }

    private fun emit(event: Map<String, Any?>) {
        // Listener callbacks already run on the main thread; post anyway so
        // a stray binder-thread callback cannot touch the sink off-thread.
        if (Looper.myLooper() == Looper.getMainLooper()) {
            eventSink?.success(event)
        } else {
            mainHandler.post { eventSink?.success(event) }
        }
    }
}

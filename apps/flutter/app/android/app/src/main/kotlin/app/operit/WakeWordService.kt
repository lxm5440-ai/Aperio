package app.operit

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.media.AudioFormat
import android.media.AudioRecord
import android.media.MediaRecorder
import android.media.AudioManager
import android.media.ToneGenerator
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.VibrationEffect
import android.os.Vibrator
import android.os.VibratorManager
import android.provider.Settings
import android.widget.Toast
import com.k2fsa.sherpa.onnx.FeatureConfig
import com.k2fsa.sherpa.onnx.KeywordSpotter
import com.k2fsa.sherpa.onnx.KeywordSpotterConfig
import com.k2fsa.sherpa.onnx.OnlineModelConfig
import com.k2fsa.sherpa.onnx.OnlineTransducerModelConfig
import java.io.File
import org.json.JSONObject

/**
 * Background wake-word foreground service (opt-in, default off).
 *
 * Real keyword spotting with the bundled sherpa-onnx KWS model
 * (assets/wake, packaged at build time by the fetchWakeWordModel Gradle
 * task). The wake word comes from assistant_identity.json (Settings,
 * user-editable; default 小欧小欧) and is converted to pinyin keyword
 * tokens. On a hit the user gets immediate feedback (short vibration +
 * beep) and the voice overlay (在听 + live transcript + reply text)
 * opens on top of whatever app is showing: MainActivity is NOT brought
 * to the foreground when the overlay permission is granted, so the
 * whole listen -> answer -> spoken-reply exchange stays in the
 * floating window until the user taps 全屏. This service stays in the
 * foreground (microphone type) for the duration of that session so
 * background speech capture stays legal, then re-arms wake listening
 * when the session ends and background wake is still enabled. Only
 * without the overlay permission does a hit fall back to launching
 * MainActivity full-screen, and it says so in a toast.
 *
 * Honest states: missing model, unsupported wake-word characters, or a
 * busy microphone all surface in the notification and stop the service
 * instead of pretending to listen. No wake lock is held; START_NOT_STICKY
 * so the system does not resurrect it after a kill.
 */
class WakeWordService : Service() {
    @Volatile private var listening = false
    /** True between a wake hit and Dart reporting the voice session over. */
    @Volatile private var voiceSessionActive = false
    private val mainHandler = Handler(Looper.getMainLooper())
    private var voiceTimeout: Runnable? = null
    private var worker: Thread? = null
    private var recorder: AudioRecord? = null
    private var spotter: KeywordSpotter? = null

    /**
     * Session state machine (wake first turn / continuation window /
     * barge-in / timeout fallback) and the VAD speech segmenter fed
     * from this service's single AudioRecord frame loop. Streaming
     * ASR is not wired yet (see VoiceStreamSession.kt): Dart still
     * records the whole utterance after a wake hit, so the recorder
     * is still released on hit and the segmenter only runs if a
     * listening state is ever active inside the frame loop.
     */
    private val sessionMachine = VoiceSessionMachine(object : VoiceStreamListener {
        override fun onStateChanged(
            oldState: VoiceSessionState,
            newState: VoiceSessionState,
        ) {
            voiceSessionState = newState
            android.util.Log.i(TAG, "Voice session $oldState -> $newState")
        }
    })
    private val speechSegmenter = SpeechSegmenter(listener = object : VoiceStreamListener {
        override fun onSpeechSegment(segment: SpeechSegment) {
            android.util.Log.i(
                TAG,
                "Speech segment turn=${segment.turnIndex} " +
                    "samples=${segment.pcm.size} (ASR not wired)",
            )
            sessionMachine.transition(VoiceSessionEvent.ENDPOINT)
        }
    })

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == ACTION_STOP) {
            shutdown()
            return START_NOT_STICKY
        }
        if (intent?.action == ACTION_VOICE_DONE) {
            onVoiceSessionDone()
            return START_NOT_STICKY
        }
        if (intent?.action == ACTION_CONTINUE_LISTENING) {
            onContinueListening()
            return START_NOT_STICKY
        }
        if (intent?.action == ACTION_BARGE_IN) {
            onBargeIn()
            return START_NOT_STICKY
        }
        if (listening || voiceSessionActive) return START_NOT_STICKY
        val identity = readIdentity()
        var wakeWord = identity.first
        var keywordLine = keywordLineFor(wakeWord, identity.second)
        if (keywordLine == null) {
            // Migrate unsupported words (e.g. containing letters) to default.
            wakeWord = DEFAULT_WAKE_WORD
            keywordLine = keywordLineFor(wakeWord, identity.second)
        }
        if (keywordLine == null) {
            notifyAndStop("唤醒词暂不支持，后台唤醒未生效")
            return START_NOT_STICKY
        }
        val modelDir = try {
            prepareModelDir(keywordLine)
        } catch (error: Exception) {
            android.util.Log.w(TAG, "Wake model unavailable", error)
            notifyAndStop("唤醒模型未安装，后台唤醒未生效；请在设置里查看说明")
            return START_NOT_STICKY
        }
        try {
            if (Build.VERSION.SDK_INT >= 29) {
                startForeground(
                    NOTIFICATION_ID,
                    notification("正在聆听唤醒词「$wakeWord」（低功耗模式）"),
                    ServiceInfo.FOREGROUND_SERVICE_TYPE_MICROPHONE,
                )
            } else {
                startForeground(NOTIFICATION_ID, notification("正在聆听唤醒词「$wakeWord」"))
            }
        } catch (error: Exception) {
            android.util.Log.w(TAG, "Wake word service could not start in foreground", error)
            stopSelf()
            return START_NOT_STICKY
        }
        listening = true
        sessionMachine.transition(VoiceSessionEvent.START_WAKE)
        worker = Thread({ listenLoop(modelDir, identity.second, keywordLine) }, "operit-wake-word").apply {
            isDaemon = true
            start()
        }
        // Sticky: if the system kills us under memory pressure while
        // background wake is enabled, restart and re-arm listening.
        return START_STICKY
    }

    /** Re-arms wake listening after a voice session, if still enabled. */
    private fun restartListeningIfEnabled() {
        if (!backgroundWakeEnabled()) {
            sessionMachine.transition(VoiceSessionEvent.STOP)
            stopForeground(STOP_FOREGROUND_REMOVE)
            stopSelf()
            return
        }
        // Full start path again (identity, model, foreground, worker);
        // the voiceSessionActive guard above must not block it.
        voiceSessionActive = false
        onStartCommand(Intent(this, WakeWordService::class.java), 0, 0)
        if (!listening) {
            stopForeground(STOP_FOREGROUND_REMOVE)
            stopSelf()
        }
    }

    private fun backgroundWakeEnabled(): Boolean {
        val candidates = listOf(
            File(filesDir, "assistant_identity.json"),
            File(filesDir, "app_flutter/assistant_identity.json"),
        )
        for (file in candidates) {
            try {
                if (!file.exists()) continue
                return JSONObject(file.readText())
                    .optBoolean("backgroundWakeEnabled", false)
            } catch (_: Exception) {
            }
        }
        return false
    }

    override fun onDestroy() {
        listening = false
        releaseAudio()
        super.onDestroy()
    }

    private fun listenLoop(modelDir: File, sensitivity: Int, keywordLine: String) {
        var dir = modelDir
        var lastError: Throwable? = null
        // Self-healing watchdog (idea from Shizuku community watchdog):
        // first failure re-copies the model from assets (heals a
        // truncated filesDir/wake), then backoff retries 5s/15s/45s so a
        // briefly busy microphone does not kill wake-up for good.
        // Bounded: 4 attempts total, never an infinite loop.
        val backoffMs = longArrayOf(5_000, 15_000, 45_000)
        for (attempt in 0..3) {
            try {
                listenOnce(dir, sensitivity)
                return
            } catch (error: Throwable) {
                lastError = error
                android.util.Log.w(TAG, "Wake attempt $attempt failed", error)
                releaseAudio()
                if (!listening) return
                if (attempt == 0) {
                    try {
                        File(filesDir, "wake").deleteRecursively()
                        dir = prepareModelDir(keywordLine)
                    } catch (copyError: Throwable) {
                        lastError = copyError
                    }
                }
                if (attempt < 3) {
                    writeDiagnostics("唤醒重试 ${attempt + 1}/3，${backoffMs[attempt] / 1000}秒后重试：${error.javaClass.simpleName}")
                    var waited = 0L
                    while (listening && waited < backoffMs[attempt]) {
                        Thread.sleep(250)
                        waited += 250
                    }
                    if (!listening) return
                }
            }
        }
        if (listening) {
            listening = false
            val detail = lastError?.let {
                "${it.javaClass.simpleName}: ${it.message?.take(80) ?: ""}"
            } ?: "未知错误"
            writeDiagnostics("后台唤醒启动失败（$detail）")
            notifyAndStop("后台唤醒启动失败（$detail），未生效；请在设置里重试")
        }
    }

    private fun listenOnce(modelDir: File, sensitivity: Int) {
        loadNativeLibraries()
        val (score, threshold) = when (sensitivity) {
            0 -> 2.0f to 0.15f // 灵敏
            2 -> 1.0f to 0.35f // 防误触
            else -> 1.5f to 0.25f // 均衡 (sherpa defaults)
        }
        val config = KeywordSpotterConfig(
            featConfig = FeatureConfig(sampleRate = SAMPLE_RATE, featureDim = 80),
            modelConfig = OnlineModelConfig(
                transducer = OnlineTransducerModelConfig(
                    encoder = File(modelDir, "encoder.onnx").absolutePath,
                    decoder = File(modelDir, "decoder.onnx").absolutePath,
                    joiner = File(modelDir, "joiner.onnx").absolutePath,
                ),
                tokens = File(modelDir, "tokens.txt").absolutePath,
                numThreads = 1,
                modelType = "zipformer2",
            ),
            keywordsFile = File(modelDir, "keywords.txt").absolutePath,
            keywordsScore = score,
            keywordsThreshold = threshold,
        )
        val kws = KeywordSpotter(assetManager = null, config = config)
        spotter = kws
        val stream = kws.createStream()
        try {
            // AudioRecord handling follows the sherpa-onnx KWS Android
            // example (k2-fsa/sherpa-onnx, Apache-2.0): MIC source,
            // 16kHz mono PCM16, 100ms buffers.
            var record = openRecorder()
            recorder = record
            writeDiagnostics("唤醒聆听已启动")
            val buffer = ShortArray(SAMPLE_RATE / 10)
            // Reused every 100ms frame; allocating a FloatArray per frame
            // churns GC in an always-on service.
            val samplesBuffer = FloatArray(SAMPLE_RATE / 10)
            var rebuilt = false
            var badReadSinceMs = 0L
            // Energy VAD gate: silent frames never reach the KWS model
            // (battery), and the last ~1s of audio is kept in a ring
            // pre-buffer so speech right after the wake word is not lost.
            val preBuffer = ArrayDeque<ShortArray>()
            var noiseFloor = 120.0
            while (listening) {
                val read = record.read(buffer, 0, buffer.size)
                if (read <= 0) {
                    // ERROR_INVALID_OPERATION etc.: rebuild the recorder
                    // once; continuous bad reads over 2s mean the mic is
                    // held by someone else -> fail into watchdog retry.
                    val now = System.currentTimeMillis()
                    if (badReadSinceMs == 0L) badReadSinceMs = now
                    if (!rebuilt) {
                        rebuilt = true
                        try { record.stop() } catch (_: Exception) {}
                        record.release()
                        record = openRecorder()
                        recorder = record
                        badReadSinceMs = 0L
                        continue
                    }
                    if (now - badReadSinceMs > 2_000) {
                        throw IllegalStateException("microphone read failing ($read)")
                    }
                    Thread.sleep(50)
                    continue
                }
                badReadSinceMs = 0L
                // One recorder, two consumers: while a listening
                // state is active the same frames go to the VAD
                // segmenter (0.7s endpoint) instead of KWS, and the
                // recorder is never reopened between sentences.
                // Today the loop returns on wake hit before this can
                // trigger (Dart owns the mic for whole-WAV STT); the
                // dispatch is the wiring point for streaming ASR.
                val sessionState = sessionMachine.state
                if (sessionState == VoiceSessionState.LISTENING ||
                    sessionState == VoiceSessionState.BARGE_IN_LISTENING
                ) {
                    speechSegmenter.feed(buffer.copyOf(read))
                    continue
                }
                preBuffer.addLast(buffer.copyOf(read))
                while (preBuffer.size > 10) preBuffer.removeFirst()
                var sumSq = 0.0
                for (i in 0 until read) { val v = buffer[i].toDouble(); sumSq += v * v }
                val rms = kotlin.math.sqrt(sumSq / read.coerceAtLeast(1))
                if (rms < noiseFloor * 2.2) {
                    noiseFloor = noiseFloor * 0.98 + rms * 0.02
                    continue
                }
                // While TTS is speaking, drop samples instead of decoding
                // so the assistant never wakes itself with its own voice.
                if (ttsSpeaking) continue
                val samples = if (read == buffer.size) {
                    for (i in 0 until read) samplesBuffer[i] = buffer[i] / 32768.0f
                    samplesBuffer
                } else {
                    FloatArray(read) { buffer[it] / 32768.0f }
                }
                stream.acceptWaveform(samples, SAMPLE_RATE)
                while (kws.isReady(stream)) {
                    kws.decode(stream)
                    val keyword = kws.getResult(stream).keyword
                    if (keyword.isNotEmpty()) {
                        // 1.5s hit cooldown against double triggers.
                        val now = System.currentTimeMillis()
                        if (now - lastWakeHitAtMs < 1_500) continue
                        lastWakeHitAtMs = now
                        VoiceTiming.mark(this@WakeWordService, "wake")
                        try {
                            val out = java.io.File(filesDir, "wake_prebuffer.pcm")
                            out.outputStream().use { os ->
                                for (chunk in preBuffer) for (v in chunk) {
                                    os.write(v.toInt() and 0xff); os.write((v.toInt() shr 8) and 0xff)
                                }
                            }
                        } catch (_: Exception) {}
                        onWakeHit()
                        return
                    }
                }
            }
        } finally {
            try { stream.release() } catch (_: Throwable) {}
            releaseAudio()
        }
    }

    /**
     * sherpa-onnx-jni links against libonnxruntime; loading it first
     * avoids the OrtGetApiBase UnsatisfiedLinkError seen when the
     * service cold-starts the process before any other sherpa user.
     */
    private fun loadNativeLibraries() {
        try {
            System.loadLibrary("onnxruntime")
        } catch (error: Throwable) {
            android.util.Log.w(TAG, "onnxruntime preload failed", error)
        }
    }

    /**
     * Plain MIC first (sherpa-onnx official KWS example, Apache-2.0);
     * VOICE_RECOGNITION can be claimed/processed by the system voice
     * service on Samsung and fail or go silent. It stays as fallback.
     */
    private fun openRecorder(): AudioRecord {
        val minBuffer = AudioRecord.getMinBufferSize(
            SAMPLE_RATE,
            AudioFormat.CHANNEL_IN_MONO,
            AudioFormat.ENCODING_PCM_16BIT,
        )
        var lastError: Throwable? = null
        for (source in intArrayOf(
            MediaRecorder.AudioSource.MIC,
            MediaRecorder.AudioSource.VOICE_RECOGNITION,
        )) {
            try {
                val record = AudioRecord(
                    source,
                    SAMPLE_RATE,
                    AudioFormat.CHANNEL_IN_MONO,
                    AudioFormat.ENCODING_PCM_16BIT,
                    maxOf(minBuffer, SAMPLE_RATE),
                )
                check(record.state == AudioRecord.STATE_INITIALIZED) {
                    "microphone unavailable (source=$source)"
                }
                record.startRecording()
                check(
                    record.recordingState == AudioRecord.RECORDSTATE_RECORDING,
                ) { "microphone did not start (source=$source)" }
                return record
            } catch (error: Throwable) {
                lastError = error
                android.util.Log.w(TAG, "Recorder source $source failed", error)
            }
        }
        throw lastError ?: IllegalStateException("microphone unavailable")
    }

    private fun onWakeHit() {
        listening = false
        sessionMachine.transition(VoiceSessionEvent.WAKE_HIT)
        speechSegmenter.resetSession()
        releaseAudio()
        // Immediate, unmissable confirmation that the call landed:
        // vibration + beep + the voice overlay showing 在听. The user
        // must never be left guessing whether the wake word worked.
        feedback(success = true)
        writeDiagnostics("唤醒命中，正在打开语音小窗")
        voiceSessionActive = true
        // Safety net: if Dart never reports the session over (crash,
        // killed engine), do not hold the microphone foreground
        // service forever.
        voiceTimeout?.let { mainHandler.removeCallbacks(it) }
        val timeout = Runnable {
            if (voiceSessionActive) {
                android.util.Log.w(TAG, "Voice session timed out; re-arming wake")
                onVoiceSessionDone()
            }
        }
        voiceTimeout = timeout
        mainHandler.postDelayed(timeout, VOICE_SESSION_TIMEOUT_MS)

        val activity = MainActivity.currentActivity()
        val canOverlay = Settings.canDrawOverlays(this)
        if (canOverlay) {
            // Stay in the floating window: show 在听 now, let the
            // existing voice flow drive transcript/reply updates.
            OperationOverlayService.showVoice(this, "在听，请说话…")
            updateForegroundNotification("语音小窗进行中，点全屏可打开应用")
            if (activity != null && !MainActivity.isForeground()) {
                // Engine alive in background: talk through the overlay
                // channel, never bring the app to the front.
                activity.requestWakeVoice(overlay = true)
                return
            }
            if (activity != null) {
                // Already inside the app: in-app waveform is the UI,
                // no overlay session needed.
                OperationOverlayService.hideVoice(this)
                // Keep voiceSessionActive (and the timeout backstop):
                // re-arming KWS now would fight the in-app STT for the
                // microphone. Dart reports wakeVoiceDone when the
                // exchange ends, which re-arms wake listening.
                activity.requestWakeVoice(overlay = false)
                return
            }
            // Cold start: launch only to create the engine; Dart acks
            // the overlay session and MainActivity then moves its task
            // to the back, leaving just the voice overlay visible.
            val launch = Intent(this, MainActivity::class.java)
                .setAction(Intent.ACTION_ASSIST)
                .addFlags(
                    Intent.FLAG_ACTIVITY_NEW_TASK or
                        Intent.FLAG_ACTIVITY_SINGLE_TOP or
                        Intent.FLAG_ACTIVITY_CLEAR_TOP,
                )
                .putExtra(MainActivity.ASSISTANT_LAUNCH_EXTRA, true)
                .putExtra(MainActivity.WAKE_OVERLAY_EXTRA, true)
            try {
                startActivity(launch)
                return
            } catch (error: Exception) {
                android.util.Log.w(TAG, "Cold overlay launch failed", error)
                // Fall through to the honest full-screen attempt below.
            }
        }
        // No overlay permission (or cold launch failed): say so plainly
        // and open the app full-screen instead of silently doing less.
        mainHandler.post {
            Toast.makeText(
                this,
                if (canOverlay) "已唤醒，语音小窗打开失败，正在打开应用"
                else "已唤醒；未开启悬浮窗权限，正在打开应用",
                Toast.LENGTH_LONG,
            ).show()
        }
        val launch = Intent(this, MainActivity::class.java)
            .setAction(Intent.ACTION_ASSIST)
            .addFlags(
                Intent.FLAG_ACTIVITY_NEW_TASK or
                    Intent.FLAG_ACTIVITY_SINGLE_TOP or
                    Intent.FLAG_ACTIVITY_CLEAR_TOP,
            )
            .putExtra(MainActivity.ASSISTANT_LAUNCH_EXTRA, true)
        try {
            startActivity(launch)
            // Dart reports wakeVoiceDone when the exchange ends; until
            // then this service stays foreground as microphone cover.
        } catch (error: Exception) {
            android.util.Log.w(TAG, "Could not launch assistant on wake hit", error)
            feedback(success = false)
            voiceSessionActive = false
            voiceTimeout?.let { mainHandler.removeCallbacks(it) }
            notifyAndStop("已唤醒，但打开应用失败，请手动打开 Aperio 后重试")
        }
    }

    /**
     * Dart finished speaking a reply and keeps the session open for a
     * follow-up turn: enter the continuation window instead of
     * re-arming KWS immediately. If nobody speaks within the window,
     * the timeout below falls back to wake listening (or stops).
     * No-op when no voice session is active; Dart not calling this
     * keeps the previous wakeVoiceDone behaviour unchanged.
     */
    private fun onContinueListening() {
        if (!voiceSessionActive) return
        if (sessionMachine.state == VoiceSessionState.SPEAKING) {
            sessionMachine.transition(VoiceSessionEvent.TTS_DONE)
        } else if (sessionMachine.state == VoiceSessionState.LISTENING ||
            sessionMachine.state == VoiceSessionState.BARGE_IN_LISTENING
        ) {
            sessionMachine.transition(VoiceSessionEvent.ENDPOINT)
        }
        voiceTimeout?.let { mainHandler.removeCallbacks(it) }
        val timeout = Runnable {
            if (voiceSessionActive) {
                sessionMachine.transition(VoiceSessionEvent.TIMEOUT)
                onVoiceSessionDone()
            }
        }
        voiceTimeout = timeout
        mainHandler.postDelayed(
            timeout,
            VoiceSessionMachine.CONTINUATION_WINDOW_MS,
        )
    }

    /**
     * User interrupted the spoken reply (overlay 打断）: stop treating
     * TTS as speaking and listen for the new command as the next
     * turn, with the full session timeout restored.
     */
    private fun onBargeIn() {
        if (!voiceSessionActive) return
        ttsSpeaking = false
        if (!sessionMachine.transition(VoiceSessionEvent.BARGE_IN)) {
            // Barge-in from a state the machine does not expect
            // (e.g. already listening): keep the session, just
            // restore the timeout below.
            android.util.Log.w(
                TAG,
                "Barge-in in state ${sessionMachine.state}; keeping session",
            )
        }
        speechSegmenter.resetSentence()
        voiceTimeout?.let { mainHandler.removeCallbacks(it) }
        val timeout = Runnable {
            if (voiceSessionActive) {
                sessionMachine.transition(VoiceSessionEvent.TIMEOUT)
                onVoiceSessionDone()
            }
        }
        voiceTimeout = timeout
        mainHandler.postDelayed(timeout, VOICE_SESSION_TIMEOUT_MS)
    }

    /** Dart finished the wake voice exchange (reply read, cancelled, or failed). */
    private fun onVoiceSessionDone() {
        voiceTimeout?.let { mainHandler.removeCallbacks(it) }
        voiceTimeout = null
        if (!voiceSessionActive && !listening) {
            // Session ran full-screen after this service had stopped;
            // still honour re-arming when background wake is enabled.
            restartListeningIfEnabled()
            return
        }
        voiceSessionActive = false
        sessionMachine.transition(VoiceSessionEvent.SESSION_DONE)
        speechSegmenter.resetSession()
        writeDiagnostics("语音小窗结束，恢复唤醒聆听")
        restartListeningIfEnabled()
    }

    private fun updateForegroundNotification(text: String) {
        try {
            if (Build.VERSION.SDK_INT >= 29) {
                startForeground(
                    NOTIFICATION_ID,
                    notification(text),
                    ServiceInfo.FOREGROUND_SERVICE_TYPE_MICROPHONE,
                )
            } else {
                startForeground(NOTIFICATION_ID, notification(text))
            }
        } catch (error: Exception) {
            android.util.Log.w(TAG, "Foreground notification update failed", error)
        }
    }

    /** Short vibration + beep on a hit; double buzz + low tone on failure. */
    private fun feedback(success: Boolean) {
        try {
            val vibrator: Vibrator? = if (Build.VERSION.SDK_INT >= 31) {
                getSystemService(VibratorManager::class.java)?.defaultVibrator
            } else {
                @Suppress("DEPRECATION")
                getSystemService(Vibrator::class.java)
            }
            if (Build.VERSION.SDK_INT >= 26) {
                vibrator?.vibrate(
                    if (success) {
                        VibrationEffect.createOneShot(70, VibrationEffect.DEFAULT_AMPLITUDE)
                    } else {
                        VibrationEffect.createWaveform(longArrayOf(0, 90, 80, 90), -1)
                    },
                )
            } else {
                @Suppress("DEPRECATION")
                vibrator?.vibrate(if (success) 70 else 200)
            }
        } catch (error: Exception) {
            android.util.Log.w(TAG, "Wake vibration failed", error)
        }
        try {
            val tone = ToneGenerator(AudioManager.STREAM_NOTIFICATION, 80)
            tone.startTone(
                if (success) ToneGenerator.TONE_PROP_BEEP
                else ToneGenerator.TONE_PROP_NACK,
                180,
            )
            mainHandler.postDelayed({ try { tone.release() } catch (_: Exception) {} }, 400)
        } catch (error: Exception) {
            android.util.Log.w(TAG, "Wake beep failed", error)
        }
    }

    private fun releaseAudio() {
        try {
            recorder?.stop()
        } catch (_: Exception) {
        }
        recorder?.release()
        recorder = null
        spotter?.release()
        spotter = null
    }

    private fun shutdown() {
        listening = false
        voiceSessionActive = false
        sessionMachine.transition(VoiceSessionEvent.STOP)
        speechSegmenter.resetSession()
        voiceTimeout?.let { mainHandler.removeCallbacks(it) }
        voiceTimeout = null
        releaseAudio()
        stopForeground(STOP_FOREGROUND_REMOVE)
        stopSelf()
    }

    /**
     * Copies bundled model assets to filesDir/wake; a file whose size
     * differs from the bundled asset (truncated copy from an older
     * build) is re-copied instead of trusted forever.
     */
    private fun prepareModelDir(keywordLine: String): File {
        val dir = File(filesDir, "wake").apply { mkdirs() }
        for (name in listOf("encoder.onnx", "decoder.onnx", "joiner.onnx", "tokens.txt")) {
            val bytes = assets.open("wake/$name").use { it.readBytes() }
            check(bytes.isNotEmpty()) { "empty wake asset $name" }
            val target = File(dir, name)
            if (target.exists() && target.length() == bytes.size.toLong()) continue
            target.writeBytes(bytes)
            check(target.length() == bytes.size.toLong()) { "wake copy failed $name" }
        }
        File(dir, "keywords.txt").writeText(keywordLine + "\n")
        return dir
    }

    /** Wake word + sensitivity (0 灵敏 / 1 均衡 / 2 防误触) from Settings. */
    private fun readIdentity(): Pair<String, Int> {
        val candidates = listOf(
            File(filesDir, "assistant_identity.json"),
            File(filesDir, "app_flutter/assistant_identity.json"),
        )
        for (file in candidates) {
            try {
                if (!file.exists()) continue
                val json = JSONObject(file.readText())
                val words = json.optJSONArray("wakeWords")
                val word = if (words != null && words.length() > 0) {
                    words.optString(0).trim()
                } else {
                    ""
                }
                val sensitivity = json.optInt("wakeSensitivity", 1).coerceIn(0, 2)
                return (word.ifEmpty { DEFAULT_WAKE_WORD }) to sensitivity
            } catch (_: Exception) {
                // Fall through to defaults.
            }
        }
        return DEFAULT_WAKE_WORD to 1
    }

    /** Last wake state/error, copyable from Settings for feedback. */
    private fun writeDiagnostics(text: String) {
        try {
            File(filesDir, "wake_diagnostics.txt").writeText(
                "${java.util.Date()} $text\n",
            )
        } catch (_: Exception) {
        }
    }

    private fun notifyAndStop(text: String) {
        listening = false
        sessionMachine.transition(VoiceSessionEvent.STOP)
        val manager = getSystemService(NotificationManager::class.java)
        manager?.notify(NOTIFICATION_ID + 1, notification(text))
        stopForeground(STOP_FOREGROUND_REMOVE)
        stopSelf()
    }

    private fun notification(text: String): Notification {
        val manager = getSystemService(NotificationManager::class.java)
        if (Build.VERSION.SDK_INT >= 26 && manager?.getNotificationChannel(CHANNEL_ID) == null) {
            manager?.createNotificationChannel(
                NotificationChannel(CHANNEL_ID, "语音唤醒", NotificationManager.IMPORTANCE_LOW),
            )
        }
        val openIntent = PendingIntent.getActivity(
            this, 0,
            Intent(this, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        val stopIntent = PendingIntent.getService(
            this, 1,
            Intent(this, WakeWordService::class.java).setAction(ACTION_STOP),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        val builder = if (Build.VERSION.SDK_INT >= 26) {
            Notification.Builder(this, CHANNEL_ID)
        } else {
            @Suppress("DEPRECATION") Notification.Builder(this)
        }
        return builder
            .setSmallIcon(android.R.drawable.ic_btn_speak_now)
            .setContentTitle("Operit 语音唤醒")
            .setContentText(text)
            .setContentIntent(openIntent)
            .setOngoing(true)
            .addAction(android.R.drawable.ic_media_pause, "停止聆听", stopIntent)
            .build()
    }

    companion object {
        private const val TAG = "OperitWakeWord"
        private const val CHANNEL_ID = "operit_wake_word"
        private const val NOTIFICATION_ID = 2402
        private const val SAMPLE_RATE = 16000
        const val DEFAULT_WAKE_WORD = "小欧小欧"
        const val ACTION_STOP = "app.operit.wake.STOP"
        const val ACTION_VOICE_DONE = "app.operit.wake.VOICE_DONE"
        const val ACTION_CONTINUE_LISTENING = "app.operit.wake.CONTINUE_LISTENING"
        const val ACTION_BARGE_IN = "app.operit.wake.BARGE_IN"
        private const val VOICE_SESSION_TIMEOUT_MS = 3 * 60 * 1000L

        /** True while TTS speaks; KWS drops samples (anti self-trigger). */
        @Volatile var ttsSpeaking = false

        /** Mirror of the session state machine, for status lights. */
        @Volatile var voiceSessionState: VoiceSessionState =
            VoiceSessionState.IDLE
        @Volatile private var lastWakeHitAtMs = 0L

        fun start(context: Context) {
            val intent = Intent(context, WakeWordService::class.java)
            if (Build.VERSION.SDK_INT >= 26) context.startForegroundService(intent)
            else context.startService(intent)
        }

        fun stop(context: Context) {
            context.startService(Intent(context, WakeWordService::class.java).setAction(ACTION_STOP))
        }

        /** Reply spoken; keep a follow-up listening window open. */
        fun continueListening(context: Context) {
            try {
                context.startService(
                    Intent(context, WakeWordService::class.java)
                        .setAction(ACTION_CONTINUE_LISTENING),
                )
            } catch (error: Exception) {
                android.util.Log.w(TAG, "continueListening failed", error)
            }
        }

        /** User interrupted TTS; listen for the new command. */
        fun bargeIn(context: Context) {
            try {
                context.startService(
                    Intent(context, WakeWordService::class.java)
                        .setAction(ACTION_BARGE_IN),
                )
            } catch (error: Exception) {
                android.util.Log.w(TAG, "bargeIn failed", error)
            }
        }

        /** Voice exchange over: re-arm wake listening if still enabled. */
        fun voiceDone(context: Context) {
            try {
                context.startService(
                    Intent(context, WakeWordService::class.java)
                        .setAction(ACTION_VOICE_DONE),
                )
            } catch (error: Exception) {
                android.util.Log.w(TAG, "voiceDone failed", error)
            }
        }

        /**
         * Pinyin keyword line for [wakeWord], e.g.
         * "x iǎo ōu x iǎo ōu @小欧小欧". Returns null when a character is
         * not in the built-in table (honest unsupported, never faked).
         */
        fun keywordLineFor(wakeWord: String, sensitivity: Int): String? {
            val tokens = mutableListOf<String>()
            for (char in wakeWord.trim()) {
                val pinyin = PINYIN[char] ?: return null
                tokens.addAll(pinyin.split(' '))
            }
            if (tokens.isEmpty()) return null
            return tokens.joinToString(" ") + " @" + wakeWord.trim()
        }

        // Common wake-word characters -> sherpa wenetspeech pinyin tokens
        // (initial + toned final). Extend as users pick other names.
        private val PINYIN: Map<Char, String> = mapOf(
            '小' to "x iǎo", '欧' to "ōu", '蓝' to "l án", '爱' to "ài",
            '同' to "t óng", '学' to "x ué", '你' to "n ǐ", '好' to "h ǎo",
            '智' to "zh ì", '能' to "n éng", '助' to "zh ù", '手' to "sh ǒu",
            '机' to "j ī", '器' to "q ì", '人' to "r én", '管' to "g uǎn",
            '家' to "j iā", '朋' to "p éng", '友' to "y ǒu", '伙' to "h uǒ",
            '伴' to "b àn", '精' to "j īng", '灵' to "l íng", '星' to "x īng",
            '月' to "y uè", '阳' to "y áng", '太' to "t ài", '天' to "t iān",
            '空' to "k ōng", '云' to "y ún", '风' to "f ēng", '雨' to "y ǔ",
            '雪' to "x uě", '花' to "h uā", '草' to "c ǎo", '树' to "sh ù",
            '山' to "sh ān", '水' to "sh uǐ", '海' to "h ǎi", '河' to "h é",
            '光' to "g uāng", '明' to "m íng", '亮' to "l iàng", '新' to "x īn",
            '老' to "l ǎo", '大' to "d à", '白' to "b ái", '黑' to "h ēi",
            '红' to "h óng", '黄' to "h uáng", '绿' to "l ǜ", '青' to "q īng",
            '紫' to "z ǐ", '金' to "j īn", '银' to "y ín", '宝' to "b ǎo",
            '贝' to "b èi", '猫' to "m āo", '狗' to "g ǒu", '鸟' to "n iǎo",
            '鱼' to "y ú", '龙' to "l óng", '虎' to "h ǔ", '兔' to "t ù",
            '熊' to "x ióng", '猴' to "h óu", '鹿' to "l ù", '马' to "m ǎ",
            '牛' to "n iú", '羊' to "y áng", '猪' to "zh ū", '鸡' to "j ī",
            '鸭' to "y ā", '鹅' to "é", '米' to "m ǐ", '豆' to "d òu",
            '果' to "g uǒ", '茶' to "ch á", '咖' to "k ā", '啡' to "f ēi",
            '奶' to "n ǎi", '糖' to "t áng", '心' to "x īn", '梦' to "m èng",
            '乐' to "l è", '快' to "k uài", '开' to "k āi", '关' to "g uān",
            '来' to "l ái", '去' to "q ù", '在' to "z ài", '吗' to "m a",
            '啊' to "a", '呀' to "y a", '哦' to "ò", '嗯' to "ǹg",
            '喂' to "w èi", '嘿' to "h ēi", '哈' to "h ā", '啦' to "l a",
            '子' to "z ǐ", '儿' to "ér", '哥' to "g ē", '姐' to "j iě",
            '弟' to "d ì", '妹' to "m èi", '爸' to "b à", '妈' to "m ā",
            '爷' to "y é", '叔' to "sh ū", '姨' to "y í",
            '先' to "x iān", '生' to "sh ēng", '女' to "n ǚ", '士' to "sh ì",
            '王' to "w áng", '李' to "l ǐ", '张' to "zh āng", '刘' to "l iú",
            '陈' to "ch én", '杨' to "y áng", '赵' to "zh ào", '周' to "zh ōu",
            '吴' to "w ú", '郑' to "zh èng", '林' to "l ín", '何' to "h é",
            '郭' to "g uō", '罗' to "l uó", '梁' to "li áng", '宋' to "s òng",
            '谢' to "x iè", '韩' to "h án", '唐' to "t áng", '冯' to "f éng",
            '于' to "y ú", '董' to "d ǒng", '萧' to "x iāo", '程' to "ch éng",
            '曹' to "c áo", '袁' to "y uán", '邓' to "d èng", '许' to "x ǔ",
            '傅' to "f ù", '沈' to "sh ěn", '曾' to "z ēng", '彭' to "p éng",
            '吕' to "l ǚ", '苏' to "s ū", '卢' to "l ú", '蒋' to "j iǎng",
            '蔡' to "c ài", '贾' to "j iǎ", '丁' to "d īng", '魏' to "w èi",
            '薛' to "x uē", '叶' to "y è", '阎' to "y án", '余' to "y ú",
            '潘' to "p ān", '杜' to "d ù", '戴' to "d ài", '夏' to "x ià",
            '钟' to "zh ōng", '汪' to "w āng", '田' to "t ián", '任' to "r èn",
            '姜' to "j iāng", '范' to "f àn", '方' to "f āng", '石' to "sh í",
            '姚' to "y áo", '谭' to "t án", '廖' to "l iào", '邹' to "z ōu",
            '陆' to "l ù", '郝' to "h ǎo",
            '孔' to "k ǒng", '崔' to "c uī", '康' to "k āng",
            '毛' to "m áo", '邱' to "q iū", '秦' to "q ín", '江' to "j iāng",
            '史' to "sh ǐ", '顾' to "g ù", '侯' to "h óu", '邵' to "sh ào",
            '孟' to "m èng", '万' to "w àn", '段' to "d uàn",
            '雷' to "l éi", '钱' to "q ián", '汤' to "t āng", '尹' to "y ǐn",
            '黎' to "l í", '易' to "y ì", '常' to "ch áng", '武' to "w ǔ",
            '莫' to "m ò", '贺' to "h è", '赖' to "l ài", '龚' to "g ōng",
            '文' to "w én", '鑫' to "x īn", '森' to "s ēn", '淼' to "m iǎo",
            '焱' to "y àn", '垚' to "y áo", '犇' to "b ēn", '骉' to "b iāo",
            '麤' to "c ū", '晶' to "j īng", '磊' to "l ěi", '品' to "p ǐn",
        )
    }
}

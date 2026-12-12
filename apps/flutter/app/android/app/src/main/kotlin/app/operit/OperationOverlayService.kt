package app.operit

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.animation.ValueAnimator
import android.app.Service
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.ServiceInfo
import android.graphics.Color
import android.graphics.PixelFormat
import android.graphics.drawable.GradientDrawable
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.provider.Settings
import android.view.Gravity
import android.view.MotionEvent
import android.view.View
import android.view.WindowManager
import android.view.inputmethod.EditorInfo
import android.view.inputmethod.InputMethodManager
import android.widget.Button
import android.widget.EditText
import android.widget.LinearLayout
import android.widget.ScrollView
import android.widget.TextView
import java.io.File
import org.json.JSONObject

/**
 * Translucent floating mini-window shown while the assistant operates
 * another app, so the user can watch it work instead of staring at a
 * full-screen chat. Tap the pill (or 回对话) to expand back into the
 * conversation; 停止 cancels the current turn and returns to the chat.
 * The window is draggable and, once popped, stays until the user
 * closes it manually (回对话/停止/缩回/关闭) so the result and the
 * virtual screen can be reviewed; nothing auto-dismisses on a timer.
 *
 * The idle light dot can be dragged onto the bottom ✕ cancel zone:
 * releasing there cancels the current task and hides the dot for this
 * time. Waking the assistant or leaving Aperio again restores it.
 *
 * Voice mode (MODE_VOICE) is the wake-word surface: waveform bars,
 * 在听/识别文字/思考中/回复文字 all render here so a wake hit never has
 * to jump into the full-screen app; only tapping 全屏 does. Dart drives
 * it through [updateVoice] phases (listening/thinking/speaking/done/
 * error); done/error stay readable until the user taps 关闭/全屏 or
 * wakes the assistant again.
 *
 * Honest fallback: without the overlay permission, or when the user
 * switched 操作悬浮小窗 off in Settings, [show] is a no-op and operation
 * continues with in-app status only. It never blocks automation.
 */
class OperationOverlayService : Service() {
    private var windowManager: WindowManager? = null
    private var rootView: View? = null
    private var statusView: TextView? = null
    private var layoutParams: WindowManager.LayoutParams? = null
    private var mode: String = MODE_OPERATION
    private var breathAnimator: ValueAnimator? = null
    private val mainHandler = Handler(Looper.getMainLooper())
    private var dimRunnable: Runnable? = null
    private var screenReceiver: BroadcastReceiver? = null
    private var hiddenByLock = false
    private var voiceBars: List<View> = emptyList()
    private var voicePhase: String = PHASE_LISTENING
    private var voiceActionButton: Button? = null
    private var cancelZoneView: TextView? = null
    private var cancelZoneHighlighted = false
    private var cancelHintView: TextView? = null
    private var cancelHintRunnable: Runnable? = null
    private var miniFocusInput: Boolean = true
    private var historyView: TextView? = null
    private var historyScroll: ScrollView? = null

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        when (intent?.action) {
            ACTION_HIDE -> {
                removeCancelHint()
                removeOverlay()
                stopForeground(STOP_FOREGROUND_REMOVE)
                stopSelf()
                return START_NOT_STICKY
            }
            ACTION_HIDE_DOT -> {
                // Window logic: inside Aperio, other windows (mini /
                // operation pill / voice) stay hanging over the app;
                // only the idle dot hides, it is Aperio itself.
                if (mode == MODE_DOT) {
                    removeOverlay()
                    stopForeground(STOP_FOREGROUND_REMOVE)
                    stopSelf()
                }
                return START_NOT_STICKY
            }
            else -> {
                val newMode = intent?.getStringExtra(EXTRA_MODE) ?: MODE_OPERATION
                // A background dot request must not replace the pill
                // while the assistant is operating another app.
                if (newMode == MODE_DOT && mode == MODE_OPERATION && rootView != null) {
                    return START_NOT_STICKY
                }
                // Leaving Aperio auto-windowizes to mini, but never
                // replaces a live operation pill or voice session.
                if (newMode == MODE_MINI &&
                    (mode == MODE_OPERATION || mode == MODE_VOICE) &&
                    rootView != null
                ) {
                    return START_NOT_STICKY
                }
                miniFocusInput = intent?.getBooleanExtra(EXTRA_FOCUS_INPUT, true) ?: true
                // A fresh window (wake/open) replaces the cancel hint.
                removeCancelHint()
                if (newMode != mode) { removeOverlay(); mode = newMode }
                startForegroundWithNotification(
                    intent?.getStringExtra(EXTRA_STATUS) ?: DEFAULT_STATUS,
                )
                val statusText = intent?.getStringExtra(EXTRA_STATUS)
                if (!statusText.isNullOrBlank()) {
                    lastStatus = statusText
                    if (newMode == MODE_MINI) appendHistory(this, statusText)
                }
                ensureOverlay()
                statusView?.text = statusText ?: DEFAULT_STATUS
                if (mode == MODE_VOICE) {
                    applyVoiceUpdate(
                        phase = intent?.getStringExtra(EXTRA_PHASE) ?: PHASE_LISTENING,
                        level = intent?.getFloatExtra(EXTRA_LEVEL, 0f) ?: 0f,
                    )
                }
            }
        }
        return START_NOT_STICKY
    }

    override fun onCreate() {
        super.onCreate()
        instance = this
        // Lock screen hides the dot; unlocking restores it if enabled.
        val receiver = object : BroadcastReceiver() {
            override fun onReceive(context: Context, intent: Intent) {
                when (intent.action) {
                    Intent.ACTION_SCREEN_OFF -> {
                        if (mode == MODE_DOT && rootView != null) {
                            hiddenByLock = true
                            removeOverlay()
                        }
                    }
                    Intent.ACTION_USER_PRESENT -> {
                        if (hiddenByLock) {
                            hiddenByLock = false
                            if (dotEnabledInSettings(this@OperationOverlayService)) {
                                mode = MODE_DOT
                                ensureOverlay()
                            }
                        }
                    }
                }
            }
        }
        screenReceiver = receiver
        registerReceiver(
            receiver,
            IntentFilter().apply {
                addAction(Intent.ACTION_SCREEN_OFF)
                addAction(Intent.ACTION_USER_PRESENT)
            },
        )
    }

    override fun onDestroy() {
        if (instance === this) instance = null
        dimRunnable?.let { mainHandler.removeCallbacks(it) }
        removeCancelHint()
        screenReceiver?.let { try { unregisterReceiver(it) } catch (_: Exception) {} }
        removeOverlay()
        super.onDestroy()
    }

    private fun dpPx(value: Int): Int =
        (value * resources.displayMetrics.density).toInt()

    /** Bottom ✕ zone shown only while the dot is being dragged. */
    private fun showCancelZone() {
        if (cancelZoneView != null || !Settings.canDrawOverlays(this)) return
        val wm = windowManager ?: getSystemService(WindowManager::class.java) ?: return
        windowManager = wm
        val metrics = resources.displayMetrics
        val size = dpPx(84)
        val zone = TextView(this).apply {
            text = "✕\n取消"
            gravity = Gravity.CENTER
            setTextColor(Color.WHITE)
            textSize = 15f
            typeface = android.graphics.Typeface.DEFAULT_BOLD
        }
        val params = WindowManager.LayoutParams(
            size,
            size,
            WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY,
            // Visual only: the dragged dot keeps receiving the touches.
            WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE or
                WindowManager.LayoutParams.FLAG_NOT_TOUCHABLE,
            PixelFormat.TRANSLUCENT,
        ).apply {
            gravity = Gravity.TOP or Gravity.START
            x = (metrics.widthPixels - size) / 2
            y = metrics.heightPixels - dpPx(110) - size / 2
        }
        try {
            wm.addView(zone, params)
            cancelZoneView = zone
            cancelZoneHighlighted = false
            applyCancelZoneStyle(highlighted = false)
        } catch (error: Exception) {
            android.util.Log.w(TAG, "Cancel zone add failed", error)
            cancelZoneView = null
        }
    }

    private fun applyCancelZoneStyle(highlighted: Boolean) {
        val zone = cancelZoneView ?: return
        zone.background = GradientDrawable().apply {
            shape = GradientDrawable.OVAL
            setColor(if (highlighted) 0xE6E5484D.toInt() else 0xB3333333.toInt())
            setStroke(dpPx(2), Color.WHITE)
        }
        val scale = if (highlighted) 1.15f else 1f
        zone.scaleX = scale
        zone.scaleY = scale
    }

    private fun updateCancelZoneHighlight(highlighted: Boolean) {
        if (highlighted == cancelZoneHighlighted) return
        cancelZoneHighlighted = highlighted
        applyCancelZoneStyle(highlighted)
    }

    private fun hideCancelZone() {
        val zone = cancelZoneView ?: return
        cancelZoneView = null
        cancelZoneHighlighted = false
        try {
            windowManager?.removeView(zone)
        } catch (_: Exception) {
        }
    }

    /** True when the dragged dot's centre is over the ✕ zone. */
    private fun isDotInCancelZone(
        view: View,
        params: WindowManager.LayoutParams,
    ): Boolean {
        val metrics = resources.displayMetrics
        val dx = params.x + view.width / 2 - metrics.widthPixels / 2
        val dy = params.y + view.height / 2 - (metrics.heightPixels - dpPx(110))
        val radius = dpPx(68)
        return dx * dx + dy * dy <= radius * radius
    }

    /**
     * Dot dropped on ✕: cancel the current task and hide the dot for
     * this time. Its saved position is kept, and the normal restore
     * paths bring it back — wake word (voice window) or leaving
     * Aperio again (MainActivity.onStop shows the dot/mini).
     */
    private fun cancelDotAndTask() {
        hideCancelZone()
        MainActivity.currentActivity()?.requestOverlayStop()
        // Explicit user cancel: no task is running for the dot logic
        // any more, even if the Flutter engine is not alive to say so.
        taskActive = false
        lastStatus = "已取消，光点已隐藏"
        appendHistory(this, lastStatus)
        removeOverlay()
        showCancelHint()
    }

    /** Brief bottom hint after a drag-cancel; then the service stops. */
    private fun showCancelHint() {
        removeCancelHint()
        if (!Settings.canDrawOverlays(this)) {
            stopForeground(STOP_FOREGROUND_REMOVE)
            stopSelf()
            return
        }
        val wm = windowManager ?: getSystemService(WindowManager::class.java)
        if (wm == null) {
            stopForeground(STOP_FOREGROUND_REMOVE)
            stopSelf()
            return
        }
        windowManager = wm
        val hint = TextView(this).apply {
            text = "已取消 · 唤醒或打开应用可恢复光点"
            setTextColor(Color.WHITE)
            textSize = 13f
            setPadding(dpPx(16), dpPx(10), dpPx(16), dpPx(10))
            background = GradientDrawable().apply {
                cornerRadius = dpPx(24).toFloat()
                setColor(0xD922384A.toInt())
            }
        }
        val params = WindowManager.LayoutParams(
            WindowManager.LayoutParams.WRAP_CONTENT,
            WindowManager.LayoutParams.WRAP_CONTENT,
            WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY,
            WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE or
                WindowManager.LayoutParams.FLAG_NOT_TOUCHABLE,
            PixelFormat.TRANSLUCENT,
        ).apply {
            gravity = Gravity.BOTTOM or Gravity.CENTER_HORIZONTAL
            y = dpPx(96)
        }
        try {
            wm.addView(hint, params)
        } catch (error: Exception) {
            android.util.Log.w(TAG, "Cancel hint add failed", error)
            stopForeground(STOP_FOREGROUND_REMOVE)
            stopSelf()
            return
        }
        cancelHintView = hint
        val runnable = Runnable {
            cancelHintRunnable = null
            removeCancelHint()
            // Nothing else is showing: end the foreground service so
            // the dot really stays hidden until the next restore.
            if (rootView == null) {
                stopForeground(STOP_FOREGROUND_REMOVE)
                stopSelf()
            }
        }
        cancelHintRunnable = runnable
        mainHandler.postDelayed(runnable, 1_800)
    }

    private fun removeCancelHint() {
        cancelHintRunnable?.let { mainHandler.removeCallbacks(it) }
        cancelHintRunnable = null
        val hint = cancelHintView ?: return
        cancelHintView = null
        try {
            windowManager?.removeView(hint)
        } catch (_: Exception) {
        }
    }

    /** After 3s idle at the edge, dim slightly and tuck 1/5 off-screen. */
    private fun scheduleDotDim(view: View, params: WindowManager.LayoutParams) {
        dimRunnable?.let { mainHandler.removeCallbacks(it) }
        if (mode != MODE_DOT) return
        val runnable = Runnable {
            if (mode == MODE_DOT && rootView === view) {
                val density = resources.displayMetrics.density
                val width = resources.displayMetrics.widthPixels
                view.alpha = 0.95f
                params.x = if (params.x + view.width / 2 < width / 2) {
                    -(view.width / 5)
                } else {
                    width - view.width * 4 / 5
                }
                try { windowManager?.updateViewLayout(view, params) } catch (_: Exception) {}
            }
        }
        dimRunnable = runnable
        mainHandler.postDelayed(runnable, 3_000)
    }


    private fun startForegroundWithNotification(status: String) {
        val manager = getSystemService(NotificationManager::class.java)
        if (manager.getNotificationChannel(CHANNEL_ID) == null) {
            manager.createNotificationChannel(
                NotificationChannel(
                    CHANNEL_ID,
                    "操作悬浮小窗",
                    NotificationManager.IMPORTANCE_LOW,
                ),
            )
        }
        val openIntent = PendingIntent.getActivity(
            this,
            0,
            Intent(this, MainActivity::class.java)
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        val notification: Notification = Notification.Builder(this, CHANNEL_ID)
            .setSmallIcon(android.R.drawable.ic_dialog_info)
            .setColor(WATERCOLOR_PRIMARY)
            .setContentTitle("小欧正在操作")
            .setContentText(status)
            .setContentIntent(openIntent)
            .setOngoing(true)
            .build()
        if (Build.VERSION.SDK_INT >= 29) {
            startForeground(
                NOTIFICATION_ID,
                notification,
                ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE,
            )
        } else {
            startForeground(NOTIFICATION_ID, notification)
        }
    }

    /** Bixby-style flowing glass: near-opaque light-blue watercolor
     * gradient (same palette as the in-app OperitTheme light scheme:
     * surface #F2F8FC / container #DCEEF8 / #CBE4F2) so text stays
     * readable over any wallpaper, white rim light on top. */
    private fun glassBackground(dp: (Int) -> Int): GradientDrawable =
        GradientDrawable(
            GradientDrawable.Orientation.TL_BR,
            intArrayOf(0xF7F2F8FC.toInt(), 0xF2DCEEF8.toInt(), 0xEECBE4F2.toInt()),
        ).apply {
            cornerRadius = dp(32).toFloat()
            setStroke(dp(1), 0xE6FFFFFF.toInt())
        }

    /** Inner frosted card holding the result text (Bixby inner panel). */
    private fun innerCard(dp: (Int) -> Int): GradientDrawable =
        GradientDrawable(
            GradientDrawable.Orientation.TL_BR,
            intArrayOf(0xF2FFFFFF.toInt(), 0xE6E4F1F9.toInt()),
        ).apply {
            cornerRadius = dp(22).toFloat()
            setStroke(dp(1), 0x99FFFFFF.toInt())
        }

    /** Bottom glowing orb, the Bixby-like listening anchor. */
    private fun glowOrb(dp: (Int) -> Int): View =
        View(this).apply {
            layoutParams = LinearLayout.LayoutParams(dp(58), dp(58)).apply {
                gravity = Gravity.CENTER_HORIZONTAL
                topMargin = dp(6)
            }
            background = GradientDrawable().apply {
                shape = GradientDrawable.OVAL
                gradientType = GradientDrawable.RADIAL_GRADIENT
                colors = intArrayOf(
                    0xFFFFFFFF.toInt(),
                    WATERCOLOR_HIGHLIGHT,
                    WATERCOLOR_PRIMARY,
                    WATERCOLOR_EDGE,
                )
                gradientRadius = dp(29).toFloat()
            }
            elevation = dp(10).toFloat()
        }

    private fun ensureOverlay() {
        if (rootView != null) return
        if (!Settings.canDrawOverlays(this)) return
        val wm = getSystemService(WindowManager::class.java) ?: return
        windowManager = wm

        val density = resources.displayMetrics.density
        fun dp(value: Int): Int = (value * density).toInt()

        val status = TextView(this).apply {
            text = DEFAULT_STATUS
            setTextColor(Color.WHITE)
            textSize = 13f
            maxWidth = dp(180)
            setPadding(dp(12), dp(8), dp(4), dp(8))
            // Shizuku-unavailable prompt is tappable: jump to Shizuku
            // start/pairing instead of leaving the user with no reaction.
            setOnClickListener {
                if (text?.toString()?.contains("Shizuku未运行") == true) {
                    val launch = packageManager.getLaunchIntentForPackage(
                        "moe.shizuku.privileged.api",
                    )
                    try {
                        if (launch != null) {
                            startActivity(
                                launch.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
                            )
                        } else {
                            startActivity(
                                Intent(this@OperationOverlayService, MainActivity::class.java)
                                    .addFlags(
                                        Intent.FLAG_ACTIVITY_NEW_TASK or
                                            Intent.FLAG_ACTIVITY_CLEAR_TOP,
                                    ),
                            )
                        }
                    } catch (_: Exception) {
                    }
                }
            }
        }
        statusView = status

        fun pillButton(label: String, action: () -> Unit): Button =
            Button(this).apply {
                text = label
                setTextColor(Color.WHITE)
                textSize = 13f
                setBackgroundColor(Color.TRANSPARENT)
                minWidth = 0
                minimumWidth = 0
                setPadding(dp(8), dp(4), dp(8), dp(4))
                setOnClickListener { action() }
            }

        val container = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            background = GradientDrawable().apply {
                cornerRadius = dp(24).toFloat()
                // Deep watercolor blue: the operated app stays visible around
                // and partly through the pill.
                setColor(0xD92E5A7A.toInt())
            }
            alpha = 0.92f
            if (mode == MODE_DOT) {
                // Vivid teardrop dot: watercolor-blue core, white ring, one
                // pinched corner so it reads as a marker, not a smudge,
                // on any wallpaper. No text; 44dp touch area.
                background = null
                alpha = 1f
                val dot = View(this@OperationOverlayService).apply {
                    layoutParams = LinearLayout.LayoutParams(dp(44), dp(44))
                    background = GradientDrawable().apply {
                        shape = GradientDrawable.RECTANGLE
                        // Pinched top-left corner = teardrop silhouette.
                        cornerRadii = floatArrayOf(
                            dp(6).toFloat(), dp(6).toFloat(),
                            dp(22).toFloat(), dp(22).toFloat(),
                            dp(22).toFloat(), dp(22).toFloat(),
                            dp(22).toFloat(), dp(22).toFloat(),
                        )
                        gradientType = GradientDrawable.RADIAL_GRADIENT
                        colors = intArrayOf(
                            0xFFFFFFFF.toInt(),
                            WATERCOLOR_SECONDARY,
                            WATERCOLOR_PRIMARY,
                            WATERCOLOR_EDGE,
                        )
                        gradientRadius = dp(24).toFloat()
                        setStroke(dp(2), 0xFFFFFFFF.toInt())
                    }
                    elevation = dp(6).toFloat()
                }
                addView(dot)
                breathAnimator?.cancel()
                breathAnimator = ValueAnimator.ofFloat(0.88f, 1f).apply {
                    duration = 1600
                    repeatMode = ValueAnimator.REVERSE
                    repeatCount = ValueAnimator.INFINITE
                    addUpdateListener { dot.alpha = it.animatedValue as Float }
                    start()
                }
            } else if (mode == MODE_VOICE) {
                // Wake voice window: waveform + live transcript/reply.
                // The whole exchange stays here; 全屏 is the only way in.
                orientation = LinearLayout.VERTICAL
                gravity = Gravity.START
                // 大浮层流光玻璃：近全屏宽、底色足够不透明可读。
                background = glassBackground(::dp)
                elevation = dp(16).toFloat()
                setPadding(dp(18), dp(14), dp(18), dp(14))
                val bars = (0 until 5).map { i ->
                    View(this@OperationOverlayService).apply {
                        layoutParams = LinearLayout.LayoutParams(dp(4), dp(10)).apply {
                            rightMargin = dp(3)
                        }
                        background = GradientDrawable().apply {
                            cornerRadius = dp(2).toFloat()
                            setColor(WATERCOLOR_PRIMARY)
                        }
                        tag = i
                    }
                }
                voiceBars = bars
                addView(LinearLayout(this@OperationOverlayService).apply {
                    orientation = LinearLayout.HORIZONTAL
                    gravity = Gravity.CENTER_VERTICAL
                    bars.forEach { addView(it) }
                    addView(TextView(this@OperationOverlayService).apply {
                        text = "Aperio 语音"
                        setTextColor(0xFF2E5A7A.toInt())
                        textSize = 14f
                        typeface = android.graphics.Typeface.DEFAULT_BOLD
                        setPadding(dp(6), 0, 0, 0)
                    })
                })
                status.apply {
                    text = lastStatus
                    setTextColor(0xFF22384A.toInt())
                    textSize = 16f
                    layoutParams = LinearLayout.LayoutParams(
                        LinearLayout.LayoutParams.MATCH_PARENT,
                        LinearLayout.LayoutParams.WRAP_CONTENT,
                    ).apply { topMargin = dp(10) }
                    minHeight = dp(200)
                    maxLines = 12
                    ellipsize = android.text.TextUtils.TruncateAt.END
                    background = innerCard(::dp)
                    setPadding(dp(14), dp(12), dp(14), dp(12))
                }
                addView(status)
                addView(LinearLayout(this@OperationOverlayService).apply {
                    orientation = LinearLayout.HORIZONTAL
                    layoutParams = LinearLayout.LayoutParams(
                        LinearLayout.LayoutParams.MATCH_PARENT,
                        LinearLayout.LayoutParams.WRAP_CONTENT,
                    )
                    fun voiceButton(label: String, action: () -> Unit) =
                        Button(this@OperationOverlayService).apply {
                            text = label
                            textSize = 13f
                            setTextColor(0xFF2E6E9E.toInt())
                            setBackgroundColor(Color.TRANSPARENT)
                            minWidth = 0
                            minimumWidth = 0
                            setPadding(dp(8), dp(4), dp(8), dp(4))
                            setOnClickListener { action() }
                        }
                    // Label flips 取消 (listening) <-> 打断 (speaking)
                    // <-> 关闭 (done/error, kept until manually closed).
                    val actionButton = voiceButton("取消") {
                        when (voicePhase) {
                            PHASE_SPEAKING -> {
                                MainActivity.currentActivity()
                                    ?.requestOverlayVoiceInterrupt()
                                status.text = "在听，请说话…"
                            }
                            PHASE_DONE, PHASE_ERROR -> {
                                MainActivity.currentActivity()
                                    ?.requestOverlayVoiceCancel(close = true)
                                if (dotEnabledInSettings(this@OperationOverlayService)) {
                                    showDot(this@OperationOverlayService)
                                } else {
                                    hide(this@OperationOverlayService, bringFront = false)
                                }
                            }
                            else -> MainActivity.currentActivity()
                                ?.requestOverlayVoiceCancel()
                        }
                    }
                    voiceActionButton = actionButton
                    addView(actionButton)
                    addView(voiceButton("全屏") {
                        MainActivity.currentActivity()
                            ?.requestOverlayFullscreen()
                        bringChatToFront()
                        hide(this@OperationOverlayService, bringFront = false)
                    })
                    gravity = Gravity.CENTER_HORIZONTAL
                    addView(voiceButton("关闭") {
                        MainActivity.currentActivity()
                            ?.requestOverlayVoiceCancel(close = true)
                        if (dotEnabledInSettings(this@OperationOverlayService)) {
                            showDot(this@OperationOverlayService)
                        } else {
                            hide(this@OperationOverlayService, bringFront = false)
                        }
                    })
                })
                addView(glowOrb(::dp))
            } else if (mode == MODE_MINI) {
                // Dot mini-window: type + send, watch task progress
                // (last operation status), stop / voice / fullscreen.
                orientation = LinearLayout.VERTICAL
                gravity = Gravity.START
                // 大浮层流光玻璃：近全屏宽、圆角大、底色不透明可读，
                // 结果在内层毛玻璃卡里，底部光球+输入区。
                background = glassBackground(::dp)
                elevation = dp(16).toFloat()
                setPadding(dp(18), dp(14), dp(18), dp(14))
                addView(TextView(this@OperationOverlayService).apply {
                    text = "Aperio 小窗"
                    setTextColor(0xFF2E5A7A.toInt())
                    textSize = 14f
                    typeface = android.graphics.Typeface.DEFAULT_BOLD
                })
                // History: recent chat/task records, scrollable in the
                // mini-window so leaving Aperio does not lose context.
                val historyText = TextView(this@OperationOverlayService).apply {
                    text = historyText(this@OperationOverlayService)
                    setTextColor(0xFF46657C.toInt())
                    textSize = 13f
                    setPadding(dp(12), dp(10), dp(12), dp(10))
                }
                historyView = historyText
                val historyBox = ScrollView(this@OperationOverlayService).apply {
                    layoutParams = LinearLayout.LayoutParams(
                        LinearLayout.LayoutParams.MATCH_PARENT, dp(150),
                    ).apply { topMargin = dp(8) }
                    background = innerCard(::dp)
                    addView(historyText)
                }
                historyScroll = historyBox
                addView(historyBox)
                historyBox.post { historyBox.fullScroll(View.FOCUS_DOWN) }
                status.apply {
                    text = lastStatus
                    setTextColor(0xFF22384A.toInt())
                    layoutParams = LinearLayout.LayoutParams(
                        LinearLayout.LayoutParams.MATCH_PARENT,
                        LinearLayout.LayoutParams.WRAP_CONTENT,
                    ).apply { topMargin = dp(10); bottomMargin = dp(10) }
                    minHeight = dp(220)
                    textSize = 16f
                    maxLines = 12
                    ellipsize = android.text.TextUtils.TruncateAt.END
                    background = innerCard(::dp)
                    setPadding(dp(14), dp(12), dp(14), dp(12))
                }
                addView(status)
                val input = EditText(this@OperationOverlayService).apply {
                    hint = "打字发给小欧…"
                    setTextColor(0xFF22384A.toInt())
                    setHintTextColor(0xFF6E93AC.toInt())
                    textSize = 15f
                    layoutParams = LinearLayout.LayoutParams(
                        LinearLayout.LayoutParams.MATCH_PARENT,
                        LinearLayout.LayoutParams.WRAP_CONTENT,
                    )
                    maxLines = 3
                    imeOptions = EditorInfo.IME_ACTION_SEND
                    background = GradientDrawable().apply {
                        cornerRadius = dp(24).toFloat()
                        setColor(0xF2FFFFFF.toInt())
                        setStroke(dp(1), 0x99BCD6E8.toInt())
                    }
                    setPadding(dp(16), dp(12), dp(16), dp(12))
                }
                fun sendInput() {
                    val text = input.text?.toString()?.trim().orEmpty()
                    if (text.isEmpty()) return
                    val activity = MainActivity.currentActivity()
                    if (activity != null) {
                        activity.requestOverlaySend(text)
                    } else {
                        // Engine not alive: launch with the text pending.
                        try {
                            startActivity(
                                Intent(this@OperationOverlayService, MainActivity::class.java)
                                    .addFlags(
                                        Intent.FLAG_ACTIVITY_NEW_TASK or
                                            Intent.FLAG_ACTIVITY_CLEAR_TOP or
                                            Intent.FLAG_ACTIVITY_SINGLE_TOP,
                                    )
                                    .putExtra(MainActivity.OVERLAY_SEND_EXTRA, text),
                            )
                        } catch (_: Exception) {}
                    }
                    appendHistory(this@OperationOverlayService, "我：$text")
                    historyView?.text = historyText(this@OperationOverlayService)
                    historyScroll?.post { historyScroll?.fullScroll(View.FOCUS_DOWN) }
                    input.text?.clear()
                    status.text = "已发送，正在处理…"
                    lastStatus = status.text.toString()
                }
                input.setOnEditorActionListener { _, actionId, _ ->
                    if (actionId == EditorInfo.IME_ACTION_SEND) { sendInput(); true } else false
                }
                addView(input)
                addView(LinearLayout(this@OperationOverlayService).apply {
                    orientation = LinearLayout.HORIZONTAL
                    gravity = Gravity.CENTER_HORIZONTAL
                    layoutParams = LinearLayout.LayoutParams(
                        LinearLayout.LayoutParams.MATCH_PARENT,
                        LinearLayout.LayoutParams.WRAP_CONTENT,
                    )
                    fun panelButton(label: String, action: () -> Unit) = Button(this@OperationOverlayService).apply {
                        text = label
                        textSize = 13f
                        setTextColor(0xFF2E6E9E.toInt())
                        setBackgroundColor(Color.TRANSPARENT)
                        minWidth = 0
                        minimumWidth = 0
                        setPadding(dp(8), dp(4), dp(8), dp(4))
                        setOnClickListener { action() }
                    }
                    addView(panelButton("发送") { sendInput() })
                    addView(panelButton("历史") {
                        val box = historyScroll
                        if (box != null) {
                            box.visibility = if (box.visibility == View.VISIBLE) View.GONE else View.VISIBLE
                            historyView?.text = historyText(this@OperationOverlayService)
                            box.post { box.fullScroll(View.FOCUS_DOWN) }
                        }
                    })
                    addView(panelButton("说话") {
                        startVoiceFromOverlay()
                    })
                    addView(panelButton("停止") {
                        MainActivity.currentActivity()?.requestOverlayStop()
                        status.text = "已停止"
                        lastStatus = "已停止"
                    })
                    addView(panelButton("接管") {
                        MainActivity.currentActivity()?.requestOverlayTakeover()
                        status.text = "已接管，自动执行已暂停"
                        lastStatus = "已接管，自动执行已暂停"
                    })
                    addView(panelButton("全屏") {
                        bringChatToFront()
                        hide(this@OperationOverlayService, bringFront = false)
                    })
                    addView(panelButton("缩回") { showDot(this@OperationOverlayService) })
                })
                addView(glowOrb(::dp))
                // Focus only on explicit open; auto-windowize on
                // leaving Aperio must not pop the keyboard over
                // the other app.
                if (miniFocusInput) input.post {
                    input.requestFocus()
                    val imm = getSystemService(InputMethodManager::class.java)
                    imm?.showSoftInput(input, InputMethodManager.SHOW_IMPLICIT)
                }
            } else {
                addView(status)
                addView(pillButton("停止") {
                    // 真停: native automation halts immediately and Dart
                    // cancels the turn. Stay in the target app and show
                    // 已停止 instead of yanking the user back to chat.
                    MainActivity.currentActivity()?.requestOverlayStop()
                    taskActive = false
                    status.text = "已停止"
                    lastStatus = "已停止"
                })
                addView(pillButton("接管") {
                    // 真接管: pause automatic execution at once; the
                    // user operates this app themselves and the model
                    // must not fight for control. Only a fresh user
                    // message resumes. Stay here, do not jump to chat.
                    MainActivity.currentActivity()?.requestOverlayTakeover()
                    taskActive = false
                    status.text = "已接管，自动执行已暂停"
                    lastStatus = "已接管，自动执行已暂停"
                })
                addView(pillButton("回对话") {
                    bringChatToFront()
                    hide(this@OperationOverlayService, bringFront = false)
                })
            }
        }

        val largePanel = mode == MODE_MINI || mode == MODE_VOICE
        val params = WindowManager.LayoutParams(
            if (largePanel) {
                resources.displayMetrics.widthPixels - dp(24)
            } else {
                WindowManager.LayoutParams.WRAP_CONTENT
            },
            WindowManager.LayoutParams.WRAP_CONTENT,
            WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY,
            if (mode == MODE_MINI) {
                WindowManager.LayoutParams.FLAG_NOT_TOUCH_MODAL or
                    WindowManager.LayoutParams.FLAG_WATCH_OUTSIDE_TOUCH
            } else {
                WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE
            },
            PixelFormat.TRANSLUCENT,
        ).apply {
            gravity = Gravity.TOP or Gravity.START
            val prefs = getSharedPreferences("operit_overlay", MODE_PRIVATE)
            if (largePanel) {
                // Bixby-style sheet: 12dp margins, near the top.
                x = dp(12)
                y = dp(64)
            }
            // Clamp into the current screen (rotation/fold safe).
            val metrics = resources.displayMetrics
            if (!largePanel) {
                x = prefs.getInt("x", dp(12)).coerceIn(0, maxOf(0, metrics.widthPixels - dp(48)))
                y = prefs.getInt("y", dp(120)).coerceIn(0, maxOf(0, metrics.heightPixels - dp(48)))
            }
            if (mode == MODE_MINI) {
                softInputMode = WindowManager.LayoutParams.SOFT_INPUT_ADJUST_RESIZE or
                    WindowManager.LayoutParams.SOFT_INPUT_STATE_VISIBLE
            }
        }
        layoutParams = params

        // Drag to move; a plain tap expands back into the conversation.
        var downX = 0f
        var downY = 0f
        var startX = 0
        var startY = 0
        var moved = false
        var longPressed = false
        var lastTapAtMs = 0L
        var pendingSingleTap: Runnable? = null
        var longPressRunnable: Runnable? = null
        container.setOnTouchListener { view, event ->
            when (event.action) {
                MotionEvent.ACTION_DOWN -> {
                    downX = event.rawX
                    downY = event.rawY
                    startX = params.x
                    startY = params.y
                    moved = false
                    longPressed = false
                    view.alpha = 1f
                    dimRunnable?.let { mainHandler.removeCallbacks(it) }
                    if (mode == MODE_DOT) {
                        // Long-press the dot: straight into voice.
                        val runnable = Runnable {
                            if (!moved && rootView === view) {
                                longPressed = true
                                runDotAction(dotAction("dot_long_action", "voice"))
                            }
                        }
                        longPressRunnable = runnable
                        mainHandler.postDelayed(runnable, 600)
                    }
                    true
                }
                MotionEvent.ACTION_MOVE -> {
                    val dx = (event.rawX - downX).toInt()
                    val dy = (event.rawY - downY).toInt()
                    if (kotlin.math.abs(dx) > dp(8) || kotlin.math.abs(dy) > dp(8)) {
                        if (!moved) {
                            // Dragging wins over the pending long-press.
                            longPressRunnable?.let { mainHandler.removeCallbacks(it) }
                        }
                        moved = true
                    }
                    val metrics = resources.displayMetrics
                    if (mode == MODE_MINI || mode == MODE_VOICE) {
                        params.x = dp(12)
                    } else {
                        params.x = (startX + dx).coerceIn(-view.width / 3, metrics.widthPixels - view.width * 2 / 3)
                    }
                    params.y = (startY + dy).coerceIn(0, maxOf(0, metrics.heightPixels - view.height))
                    try {
                        wm.updateViewLayout(view, params)
                    } catch (_: Exception) {
                    }
                    if (mode == MODE_DOT && moved && !longPressed) {
                        // Bottom ✕ cancel zone while dragging the dot.
                        showCancelZone()
                        updateCancelZoneHighlight(isDotInCancelZone(view, params))
                    }
                    true
                }
                MotionEvent.ACTION_UP -> {
                    longPressRunnable?.let { mainHandler.removeCallbacks(it) }
                    if (mode == MODE_DOT && moved && !longPressed &&
                        isDotInCancelZone(view, params)
                    ) {
                        // Dropped on ✕: cancel task, hide dot this
                        // time, keep its saved position for restore.
                        cancelDotAndTask()
                    } else if (!moved && !longPressed) {
                        hideCancelZone()
                        if (mode == MODE_DOT) {
                            val now = System.currentTimeMillis()
                            if (now - lastTapAtMs < 300) {
                                // Double-tap the dot: back to chat.
                                pendingSingleTap?.let { mainHandler.removeCallbacks(it) }
                                lastTapAtMs = 0L
                                runDotAction(dotAction("dot_double_action", "chat"))
                            } else {
                                lastTapAtMs = now
                                val runnable = Runnable {
                                    if (rootView === view) {
                                        runDotAction(dotAction("dot_single_action", "mini"))
                                    }
                                }
                                pendingSingleTap = runnable
                                mainHandler.postDelayed(runnable, 300)
                            }
                        } else if (mode == MODE_OPERATION) {
                            bringChatToFront()
                            hide(this@OperationOverlayService, bringFront = false)
                        }
                    } else if (moved && mode != MODE_MINI && mode != MODE_VOICE) {
                        hideCancelZone()
                        // Snap to nearest edge and remember position.
                        val width = resources.displayMetrics.widthPixels
                        params.x = if (params.x + view.width / 2 < width / 2) dp(8)
                            else width - view.width - dp(8)
                        try { wm.updateViewLayout(view, params) } catch (_: Exception) {}
                        getSharedPreferences("operit_overlay", MODE_PRIVATE).edit()
                            .putInt("x", params.x).putInt("y", params.y).apply()
                        scheduleDotDim(view, params)
                    } else {
                        hideCancelZone()
                    }
                    true
                }
                MotionEvent.ACTION_CANCEL -> {
                    longPressRunnable?.let { mainHandler.removeCallbacks(it) }
                    hideCancelZone()
                    scheduleDotDim(view, params)
                    true
                }
                else -> false
            }
        }

        try {
            wm.addView(container, params)
            rootView = container
            scheduleDotDim(container, params)
        } catch (error: Exception) {
            android.util.Log.w(TAG, "Overlay add failed; in-app status only", error)
            rootView = null
        }
    }


    // Configurable dot gestures (inspired by deepseek-harness-android-app,
    // MIT): single/long/double actions from operit_overlay prefs
    // dot_single_action/dot_long_action/dot_double_action, values
    // mini|voice|chat|none. Defaults keep previous behaviour.
    private fun dotAction(key: String, fallback: String): String =
        getSharedPreferences("operit_overlay", MODE_PRIVATE).getString(key, fallback) ?: fallback

    private fun runDotAction(action: String) {
        when (action) {
            "voice" -> startVoiceFromOverlay()
            "chat" -> { bringChatToFront(); hide(this, bringFront = false) }
            "none" -> Unit
            else -> showMini(this)
        }
    }

    /** Dot/mini 说话: talk in the voice overlay, fullscreen only as fallback. */
    private fun startVoiceFromOverlay() {
        val activity = MainActivity.currentActivity()
        if (activity != null && Settings.canDrawOverlays(this)) {
            showVoice(this, "在听，请说话…")
            activity.requestWakeVoice(overlay = true)
        } else {
            bringChatToFront(voice = true)
            hide(this, bringFront = false)
        }
    }

    /**
     * Applies a Dart-driven voice phase/level update to the window.
     * Done/error never auto-dismiss: the popped window stays for
     * review until the user taps 关闭/全屏 or wakes the assistant
     * again (which reuses this window for the next listening phase).
     */
    private fun applyVoiceUpdate(phase: String, level: Float) {
        voicePhase = phase
        val density = resources.displayMetrics.density
        fun dp(value: Int): Int = (value * density).toInt()
        val clamped = level.coerceIn(0f, 1f)
        voiceBars.forEachIndexed { i, bar ->
            val shape = 1f - kotlin.math.abs(i - 2) / 3f
            val height = when (phase) {
                PHASE_LISTENING -> dp(6) + (clamped * dp(22) * shape).toInt()
                PHASE_SPEAKING -> dp(10) + (dp(10) * shape).toInt()
                else -> dp(6)
            }
            bar.layoutParams = LinearLayout.LayoutParams(dp(4), height).apply {
                rightMargin = dp(3)
            }
            bar.alpha = if (phase == PHASE_ERROR) 0.35f else 1f
        }
        voiceActionButton?.text = when (phase) {
            PHASE_SPEAKING -> "打断"
            PHASE_DONE, PHASE_ERROR -> "关闭"
            else -> "取消"
        }
    }

    private fun removeOverlay() {
        breathAnimator?.cancel()
        breathAnimator = null
        hideCancelZone()
        voiceBars = emptyList()
        historyView = null
        historyScroll = null
        voiceActionButton = null
        val view = rootView ?: return
        rootView = null
        statusView = null
        try {
            windowManager?.removeView(view)
        } catch (_: Exception) {
        }
    }

    private fun bringChatToFront(voice: Boolean = false) {
        try {
            startActivity(
                Intent(this, MainActivity::class.java).addFlags(
                    Intent.FLAG_ACTIVITY_NEW_TASK or
                        Intent.FLAG_ACTIVITY_CLEAR_TOP or
                        Intent.FLAG_ACTIVITY_SINGLE_TOP,
                ).putExtra(MainActivity.ASSISTANT_LAUNCH_EXTRA, voice),
            )
        } catch (error: Exception) {
            android.util.Log.w(TAG, "Bring chat to front failed", error)
        }
    }

    companion object {
        private const val TAG = "OperitOverlay"
        private const val CHANNEL_ID = "operit_operation_overlay"
        private const val NOTIFICATION_ID = 4201
        // 【固定主题 · 浅蓝水彩】与 app 主题一致，以后不变（见
        // OperitTheme.dart _brandSeedColor）：光点/小窗/通知只用这套，
        // 不用旧暖色/蓝紫。改色时 Dart 与这里一起改。
        private val WATERCOLOR_PRIMARY = 0xFF5E9CC4.toInt()
        private val WATERCOLOR_SECONDARY = 0xFF9CC8E4.toInt()
        private val WATERCOLOR_EDGE = 0xFF4C8BB5.toInt()
        private val WATERCOLOR_HIGHLIGHT = 0xFFB9D9EE.toInt()
        private const val ACTION_SHOW = "app.operit.OVERLAY_SHOW"
        private const val ACTION_HIDE = "app.operit.OVERLAY_HIDE"
        private const val ACTION_HIDE_DOT = "app.operit.OVERLAY_HIDE_DOT"
        private const val EXTRA_STATUS = "status"
        private const val EXTRA_MODE = "mode"
        private const val EXTRA_PHASE = "phase"
        private const val EXTRA_LEVEL = "level"
        private const val EXTRA_FOCUS_INPUT = "focusInput"
        private const val MODE_OPERATION = "operation"
        private const val MODE_DOT = "dot"
        private const val MODE_MINI = "mini"
        private const val MODE_VOICE = "voice"
        const val PHASE_LISTENING = "listening"
        const val PHASE_THINKING = "thinking"
        const val PHASE_SPEAKING = "speaking"
        const val PHASE_DONE = "done"
        const val PHASE_ERROR = "error"

        /** Running instance, for cheap in-process voice updates. */
        @Volatile private var instance: OperationOverlayService? = null

        /** Latest task status, shown as progress in the dot mini-window. */
        @Volatile var lastStatus: String = "小欧在听候…"

        /**
         * True only while a task is actually running. Leaving Aperio
         * windowizes to the mini-window only then; a manual switch
         * out with no task shows just the dot, never pops the mini.
         */
        // No explicit setTaskActive() function here: the property's
        // synthetic setter already has that JVM signature, and an
        // explicit one is a platform declaration clash. Callers
        // assign the property directly (MainActivity channel handler).
        @Volatile var taskActive: Boolean = false

        private const val HISTORY_KEY = "overlay_history"
        private const val HISTORY_MAX = 50

        /** Appends one chat/task record to mini-window history. */
        fun appendHistory(context: Context, text: String) {
            val clean = text.trim().take(600)
            if (clean.isEmpty()) return
            try {
                val prefs = context.getSharedPreferences("operit_overlay", MODE_PRIVATE)
                val raw = prefs.getString(HISTORY_KEY, "[]") ?: "[]"
                val array = org.json.JSONArray(raw)
                if (array.length() > 0 && array.optString(array.length() - 1) == clean) return
                array.put(clean)
                while (array.length() > HISTORY_MAX) array.remove(0)
                prefs.edit().putString(HISTORY_KEY, array.toString()).apply()
            } catch (_: Exception) {}
        }

        fun historyText(context: Context): String {
            return try {
                val raw = context.getSharedPreferences("operit_overlay", MODE_PRIVATE)
                    .getString(HISTORY_KEY, "[]") ?: "[]"
                val array = org.json.JSONArray(raw)
                if (array.length() == 0) "暂无历史记录"
                else (0 until array.length()).joinToString("\n\n") { array.optString(it) }
            } catch (_: Exception) { "暂无历史记录" }
        }


        /** Foreground start can be refused from background; degrade to
         * a plain start instead of silently vanishing. */
        private fun startOverlayService(context: Context, intent: Intent) {
            try {
                if (Build.VERSION.SDK_INT >= 26) {
                    context.startForegroundService(intent)
                } else {
                    context.startService(intent)
                }
            } catch (error: Exception) {
                android.util.Log.w(TAG, "Foreground start refused, plain start", error)
                context.startService(intent)
            }
        }

        private fun startMode(context: Context, mode: String, status: String): Boolean {
            if (!Settings.canDrawOverlays(context)) return false
            return try {
                val intent = Intent(context, OperationOverlayService::class.java)
                    .setAction(ACTION_SHOW).putExtra(EXTRA_MODE, mode)
                    .putExtra(EXTRA_STATUS, status)
                startOverlayService(context, intent)
                true
            } catch (error: Exception) {
                android.util.Log.w(TAG, "Overlay start failed", error); false
            }
        }

        /** Minimized light dot; tap expands to mini window. */
        fun showDot(context: Context): Boolean = startMode(context, MODE_DOT, "")

        /** True when the user enabled 悬浮小圆点 in Settings. */
        fun dotEnabledInSettings(context: Context): Boolean {
            val candidates = listOf(
                File(context.filesDir, "assistant_identity.json"),
                File(context.filesDir, "app_flutter/assistant_identity.json"),
            )
            for (file in candidates) {
                try {
                    if (!file.exists()) continue
                    val json = JSONObject(file.readText())
                    // v2.3.24: pre-migration configs default the dot on.
                    return if (json.optBoolean("floatingDotMigrated", false)) {
                        json.optBoolean("floatingDotEnabled", true)
                    } else {
                        true
                    }
                } catch (_: Exception) {
                }
            }
            return true
        }

        /** App foreground: other windows stay hanging; hide idle dot only. */
        fun hideDotIfIdle(context: Context) {
            try {
                context.startService(
                    Intent(context, OperationOverlayService::class.java)
                        .setAction(ACTION_HIDE_DOT),
                )
            } catch (_: Exception) {
            }
        }

        fun showMini(context: Context): Boolean =
            startMode(context, MODE_MINI, lastStatus)

        /**
         * Left Aperio for another app: Aperio windowizes into the
         * mini-window (quiet, no keyboard) instead of shrinking to
         * the dot. Live operation/voice windows are kept as-is by
         * the service. Falls back to the dot without overlay perm.
         */
        fun windowizeOnLeave(context: Context): Boolean {
            // Manual switch-out with no running task: dot only.
            if (!taskActive) return showDot(context)
            if (!Settings.canDrawOverlays(context)) return false
            return try {
                val intent = Intent(context, OperationOverlayService::class.java)
                    .setAction(ACTION_SHOW).putExtra(EXTRA_MODE, MODE_MINI)
                    .putExtra(EXTRA_STATUS, lastStatus)
                    .putExtra(EXTRA_FOCUS_INPUT, false)
                startOverlayService(context, intent)
                true
            } catch (error: Exception) {
                android.util.Log.w(TAG, "Windowize failed", error); false
            }
        }

        /**
         * Background task finished: pop the mini-window with the
         * result so the user sees it without opening the app, and can
         * keep typing / speaking right there (发送/说话 buttons).
         */
        fun showResult(context: Context, result: String): Boolean {
            val text = result.trim().take(600)
            lastStatus = if (text.isEmpty()) "✅ 已完成" else "✅ 已完成\n$text"
            appendHistory(context, lastStatus)
            // taskActive is owned by Dart (setTaskActive); clearing
            // here could kill a second still-running chat task.
            return startMode(context, MODE_MINI, lastStatus)
        }

        /** Wake voice window with 在听 text; false without overlay permission. */
        fun showVoice(context: Context, status: String): Boolean =
            updateVoice(context, PHASE_LISTENING, status, 0f)

        /**
         * Drives the voice window from Dart (transcript, thinking,
         * reply text, failure). Creates the window when missing so a
         * late update never leaves the user without feedback.
         */
        fun updateVoice(
            context: Context,
            phase: String,
            status: String,
            level: Float,
        ): Boolean {
            if (!Settings.canDrawOverlays(context)) return false
            // Level/transcript updates arrive several times a second;
            // apply them in-process instead of restarting the service.
            val running = instance
            if (running != null && running.mode == MODE_VOICE &&
                running.rootView != null
            ) {
                lastStatus = status
                running.mainHandler.post {
                    running.statusView?.text = status
                    running.applyVoiceUpdate(phase, level)
                }
                return true
            }
            return try {
                val intent = Intent(context, OperationOverlayService::class.java)
                    .setAction(ACTION_SHOW)
                    .putExtra(EXTRA_MODE, MODE_VOICE)
                    .putExtra(EXTRA_STATUS, status)
                    .putExtra(EXTRA_PHASE, phase)
                    .putExtra(EXTRA_LEVEL, level)
                startOverlayService(context, intent)
                true
            } catch (error: Exception) {
                android.util.Log.w(TAG, "Voice overlay update failed", error)
                false
            }
        }

        /** Hides only the voice window (back to dot when enabled). */
        fun hideVoice(context: Context) {
            if (dotEnabledInSettings(context)) {
                showDot(context)
            } else {
                hide(context, bringFront = false)
            }
        }
        private const val DEFAULT_STATUS = "正在操作…"

        /** True when the user left 操作悬浮小窗 on (default) in Settings. */
        fun enabledInSettings(context: Context): Boolean {
            val candidates = listOf(
                File(context.filesDir, "assistant_identity.json"),
                File(context.filesDir, "app_flutter/assistant_identity.json"),
            )
            for (file in candidates) {
                try {
                    if (!file.exists()) continue
                    return JSONObject(file.readText())
                        .optBoolean("floatingWindowEnabled", true)
                } catch (_: Exception) {
                    // Try the next candidate; default stays on.
                }
            }
            return true
        }

        /**
         * Shows or updates the mini-window. Returns false (honest
         * fallback to in-app status) when permission is missing or the
         * user disabled it; never throws into the automation path.
         */
        fun show(context: Context, status: String): Boolean {
            // Do not set taskActive here: Dart owns it via
            // setTaskActive, otherwise a finished operation leaves
            // it stuck true and manual switch-out pops the mini.
            if (!Settings.canDrawOverlays(context)) return false
            if (!enabledInSettings(context)) return false
            return try {
                val intent = Intent(context, OperationOverlayService::class.java)
                    .setAction(ACTION_SHOW)
                    .putExtra(EXTRA_STATUS, status)
                startOverlayService(context, intent)
                true
            } catch (error: Exception) {
                android.util.Log.w(TAG, "Overlay show failed", error)
                false
            }
        }

        /** Hides the mini-window, optionally returning to the chat. */
        /**
         * Single-channel failure must never look like "no reaction":
         * when Shizuku is not running/authorized, the overlay says so
         * and tapping it jumps to Shizuku start/pairing guidance.
         */
        fun showShizukuUnavailable(context: Context): Boolean =
            show(context, "Shizuku未运行，点此启动")

        fun hide(context: Context, bringFront: Boolean) {
            try {
                context.startService(
                    Intent(context, OperationOverlayService::class.java)
                        .setAction(ACTION_HIDE),
                )
            } catch (_: Exception) {
                // Service may not be running; nothing to hide.
            }
            if (bringFront) {
                try {
                    context.startActivity(
                        Intent(context, MainActivity::class.java).addFlags(
                            Intent.FLAG_ACTIVITY_NEW_TASK or
                                Intent.FLAG_ACTIVITY_CLEAR_TOP or
                                Intent.FLAG_ACTIVITY_SINGLE_TOP,
                        ),
                    )
                } catch (_: Exception) {
                }
            }
        }
    }
}

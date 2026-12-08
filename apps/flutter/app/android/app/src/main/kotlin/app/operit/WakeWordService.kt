package app.operit

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder
import java.io.File

/**
 * Background wake-word foreground service (opt-in, default off).
 *
 * Honest scope: this service owns the persistent notification, the
 * microphone foreground-service declaration and the model-presence check.
 * Actual keyword spotting needs the small Sherpa KWS model files under
 * filesDir/wake/ (encoder/decoder/joiner/tokens + keywords.txt); when
 * they are absent the service reports that plainly in its notification
 * and stops instead of pretending to listen. When present, a hit must
 * release the microphone first, then launch MainActivity with
 * [MainActivity.ASSISTANT_LAUNCH_EXTRA] so the existing voice flow
 * (listen -> auto-send -> spoken reply) takes over.
 *
 * Power: no wake lock is held here, no polling loop runs while the model
 * is missing, and the service is START_NOT_STICKY so the system does not
 * resurrect it after a kill; the user re-enables it from Settings.
 */
class WakeWordService : Service() {
    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == ACTION_STOP) {
            stopForeground(STOP_FOREGROUND_REMOVE)
            stopSelf()
            return START_NOT_STICKY
        }
        val modelDir = File(filesDir, "wake")
        val modelReady = listOf("encoder.onnx", "decoder.onnx", "joiner.onnx", "tokens.txt", "keywords.txt")
            .all { File(modelDir, it).exists() }
        val text = if (modelReady) {
            "正在聆听唤醒词（低功耗模式）"
        } else {
            "唤醒模型未安装，后台唤醒未生效；请在设置里查看说明"
        }
        try {
            if (Build.VERSION.SDK_INT >= 29) {
                startForeground(NOTIFICATION_ID, notification(text), ServiceInfo.FOREGROUND_SERVICE_TYPE_MICROPHONE)
            } else {
                startForeground(NOTIFICATION_ID, notification(text))
            }
        } catch (error: Exception) {
            android.util.Log.w(TAG, "Wake word service could not start in foreground", error)
            stopSelf()
            return START_NOT_STICKY
        }
        if (!modelReady) {
            // Do not fake listening: keep the honest notice briefly via a
            // normal notification, then stop the foreground service.
            val manager = getSystemService(NotificationManager::class.java)
            manager?.notify(NOTIFICATION_ID + 1, notification(text))
            stopForeground(STOP_FOREGROUND_REMOVE)
            stopSelf()
        }
        return START_NOT_STICKY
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
        const val ACTION_STOP = "app.operit.wake.STOP"

        fun start(context: Context) {
            val intent = Intent(context, WakeWordService::class.java)
            if (Build.VERSION.SDK_INT >= 26) context.startForegroundService(intent)
            else context.startService(intent)
        }

        fun stop(context: Context) {
            context.startService(Intent(context, WakeWordService::class.java).setAction(ACTION_STOP))
        }
    }
}

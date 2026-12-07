package com.daccord_projects.daccord

import android.Manifest
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.content.pm.ServiceInfo
import android.media.session.MediaSession
import android.os.Build
import android.os.IBinder
import android.view.KeyEvent
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import androidx.core.app.ServiceCompat
import androidx.core.content.ContextCompat
import androidx.core.content.IntentCompat

/// Foreground service for active voice calls on Android. Keeps the call alive
/// when Daccord is backgrounded, exposes ongoing Mute/Unmute and Disconnect
/// notification actions (including on the lock screen), and forwards Bluetooth
/// headset button presses to Flutter without altering `AudioManager` focus or
/// routing (which `flutter_webrtc`'s `AudioSwitch` owns).
class VoiceCallService : Service() {
    private var channelName: String = "Voice call"
    private var muted: Boolean = false
    private var callStartTimeMs: Long = 0L
    private var isForeground: Boolean = false
    private var mediaSession: MediaSession? = null

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        when (intent?.action) {
            ACTION_TOGGLE_MUTE -> {
                actionListener?.invoke("toggleMute")
                return START_NOT_STICKY
            }
            ACTION_DISCONNECT -> {
                val listener = actionListener
                if (listener != null) {
                    listener.invoke("disconnect")
                } else {
                    stopSelf()
                }
                return START_NOT_STICKY
            }
            ACTION_START, ACTION_UPDATE -> {
                val requestedName = intent.getStringExtra(EXTRA_CHANNEL_NAME)
                if (!requestedName.isNullOrBlank()) {
                    channelName = requestedName
                }
                muted = intent.getBooleanExtra(EXTRA_MUTED, muted)
                if (intent.action == ACTION_START || callStartTimeMs == 0L) {
                    callStartTimeMs = System.currentTimeMillis()
                }
                ensureMediaSession()
                postOrPromoteNotification(
                    mustStartForeground = intent.getBooleanExtra(EXTRA_FOREGROUND, false),
                )
            }
            else -> {
                if (!isForeground) {
                    stopSelf()
                }
            }
        }
        return START_NOT_STICKY
    }

    override fun onDestroy() {
        releaseMediaSession()
        isForeground = false
        callStartTimeMs = 0L
        NotificationManagerCompat.from(this).cancel(NOTIFICATION_ID)
        super.onDestroy()
    }

    private fun postOrPromoteNotification(mustStartForeground: Boolean) {
        ensureNotificationChannel(this)
        val notification = buildNotification(this, channelName, muted, callStartTimeMs)

        if (mustStartForeground || canUseMicrophoneForegroundService(this)) {
            val fgsType = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                ServiceInfo.FOREGROUND_SERVICE_TYPE_MICROPHONE
            } else {
                0
            }
            try {
                ServiceCompat.startForeground(this, NOTIFICATION_ID, notification, fgsType)
                isForeground = true
                return
            } catch (_: Exception) {
                // Fall back to posting the ongoing notification directly so a
                // muted join without RECORD_AUDIO never crashes on Android 14+.
            }
        }
        postFallbackNotification(this, notification)
    }

    private fun ensureMediaSession() {
        if (mediaSession != null) return
        val session = MediaSession(this, MEDIA_SESSION_TAG).apply {
            setCallback(object : MediaSession.Callback() {
                override fun onMediaButtonEvent(mediaButtonIntent: Intent): Boolean {
                    val event = IntentCompat.getParcelableExtra(
                        mediaButtonIntent,
                        Intent.EXTRA_KEY_EVENT,
                        KeyEvent::class.java,
                    ) ?: return super.onMediaButtonEvent(mediaButtonIntent)
                    if (event.action != KeyEvent.ACTION_DOWN || event.repeatCount != 0) {
                        return super.onMediaButtonEvent(mediaButtonIntent)
                    }
                    return when (event.keyCode) {
                        KeyEvent.KEYCODE_HEADSETHOOK,
                        KeyEvent.KEYCODE_MEDIA_PLAY_PAUSE,
                        KeyEvent.KEYCODE_MUTE -> {
                            actionListener?.invoke("toggleMute")
                            true
                        }
                        KeyEvent.KEYCODE_ENDCALL,
                        KeyEvent.KEYCODE_MEDIA_STOP -> {
                            actionListener?.invoke("disconnect")
                            true
                        }
                        else -> super.onMediaButtonEvent(mediaButtonIntent)
                    }
                }
            })
            isActive = true
        }
        mediaSession = session
    }

    private fun releaseMediaSession() {
        mediaSession?.let { session ->
            session.isActive = false
            session.release()
        }
        mediaSession = null
    }

    companion object {
        private const val CHANNEL_ID = "voice-call"
        private const val NOTIFICATION_ID = 41673
        private const val MEDIA_SESSION_TAG = "DaccordVoiceCall"

        private const val ACTION_START = "com.daccord_projects.daccord.action.VOICE_START"
        private const val ACTION_UPDATE = "com.daccord_projects.daccord.action.VOICE_UPDATE"
        private const val ACTION_TOGGLE_MUTE = "com.daccord_projects.daccord.action.VOICE_TOGGLE_MUTE"
        private const val ACTION_DISCONNECT = "com.daccord_projects.daccord.action.VOICE_DISCONNECT"

        private const val EXTRA_CHANNEL_NAME = "channelName"
        private const val EXTRA_MUTED = "muted"
        private const val EXTRA_FOREGROUND = "foreground"

        @Volatile
        var actionListener: ((String) -> Unit)? = null

        fun start(context: Context, channelName: String, muted: Boolean) {
            dispatch(context, ACTION_START, channelName, muted)
        }

        fun update(context: Context, channelName: String, muted: Boolean) {
            dispatch(context, ACTION_UPDATE, channelName, muted)
        }

        fun stop(context: Context) {
            context.stopService(Intent(context, VoiceCallService::class.java))
            NotificationManagerCompat.from(context).cancel(NOTIFICATION_ID)
        }

        private fun dispatch(
            context: Context,
            action: String,
            channelName: String,
            muted: Boolean,
        ) {
            val useForeground = canUseMicrophoneForegroundService(context)
            val intent = Intent(context, VoiceCallService::class.java).apply {
                this.action = action
                putExtra(EXTRA_CHANNEL_NAME, channelName)
                putExtra(EXTRA_MUTED, muted)
                putExtra(EXTRA_FOREGROUND, useForeground)
            }
            if (useForeground) {
                try {
                    ContextCompat.startForegroundService(context, intent)
                    return
                } catch (_: Exception) {
                    // Fall through to notification-only fallback.
                }
            }
            try {
                context.startService(intent)
            } catch (_: Exception) {
                ensureNotificationChannel(context)
                postFallbackNotification(
                    context,
                    buildNotification(context, channelName, muted, System.currentTimeMillis()),
                )
            }
        }

        private fun canUseMicrophoneForegroundService(context: Context): Boolean {
            if (Build.VERSION.SDK_INT < Build.VERSION_CODES.R) return true
            return ContextCompat.checkSelfPermission(
                context,
                Manifest.permission.RECORD_AUDIO,
            ) == PackageManager.PERMISSION_GRANTED
        }

        private fun ensureNotificationChannel(context: Context) {
            if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
            val channel = NotificationChannel(
                CHANNEL_ID,
                "Voice calls",
                NotificationManager.IMPORTANCE_LOW,
            ).apply {
                description = "Ongoing voice call status and quick Mute / Disconnect controls."
                setShowBadge(false)
            }
            (context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager)
                .createNotificationChannel(channel)
        }

        private fun buildNotification(
            context: Context,
            channelName: String,
            muted: Boolean,
            callStartTimeMs: Long,
        ): Notification {
            val openApp = PendingIntent.getActivity(
                context,
                0,
                Intent(context, MainActivity::class.java)
                    .addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP),
                PendingIntent.FLAG_IMMUTABLE,
            )
            val toggleMuteIntent = PendingIntent.getService(
                context,
                1,
                Intent(context, VoiceCallService::class.java).setAction(ACTION_TOGGLE_MUTE),
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            )
            val disconnectIntent = PendingIntent.getService(
                context,
                2,
                Intent(context, VoiceCallService::class.java).setAction(ACTION_DISCONNECT),
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            )

            return NotificationCompat.Builder(context, CHANNEL_ID)
                .setContentTitle(channelName.ifBlank { "Voice call" })
                .setContentText(if (muted) "Muted" else "Voice connected")
                .setSmallIcon(R.drawable.app_icon)
                .setOngoing(true)
                .setOnlyAlertOnce(true)
                .setUsesChronometer(true)
                .setWhen(if (callStartTimeMs > 0L) callStartTimeMs else System.currentTimeMillis())
                .setPriority(NotificationCompat.PRIORITY_LOW)
                .setCategory(NotificationCompat.CATEGORY_CALL)
                .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
                .setContentIntent(openApp)
                .addAction(
                    if (muted) {
                        android.R.drawable.ic_btn_speak_now
                    } else {
                        android.R.drawable.ic_lock_silent_mode
                    },
                    if (muted) "Unmute" else "Mute",
                    toggleMuteIntent,
                )
                .addAction(
                    android.R.drawable.ic_menu_close_clear_cancel,
                    "Disconnect",
                    disconnectIntent,
                )
                .build()
        }

        private fun postFallbackNotification(context: Context, notification: Notification) {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU &&
                ContextCompat.checkSelfPermission(
                    context,
                    Manifest.permission.POST_NOTIFICATIONS,
                ) != PackageManager.PERMISSION_GRANTED
            ) {
                return
            }
            try {
                NotificationManagerCompat.from(context).notify(NOTIFICATION_ID, notification)
            } catch (_: SecurityException) {
                // Notification permission denied; call audio continues normally.
            }
        }
    }
}

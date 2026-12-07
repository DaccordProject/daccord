package com.daccord_projects.daccord

import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import androidx.core.app.NotificationCompat
import androidx.core.app.ServiceCompat
import androidx.core.content.ContextCompat

/// Foreground service with `foregroundServiceType="mediaProjection"`, required
/// on Android 14+ (API 34+) while capturing the device screen. Started only
/// after the user grants `MediaProjection` consent, and resolved via
/// [start]'s callback once `startForeground` has actually executed so
/// `flutter_webrtc`'s `getMediaProjection()` never races service startup.
class ScreenCaptureService : Service() {
    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val started = startInForeground()
        if (!started) {
            completePendingStarts(false)
            stopSelf()
            return START_NOT_STICKY
        }
        isRunning = true
        completePendingStarts(true)
        return START_NOT_STICKY
    }

    override fun onDestroy() {
        isRunning = false
        completePendingStarts(false)
        super.onDestroy()
    }

    private fun startInForeground(): Boolean {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val channel = NotificationChannel(
                CHANNEL_ID,
                "Screen sharing",
                NotificationManager.IMPORTANCE_LOW,
            ).apply {
                description = "Shown while you are sharing your screen in a Daccord call."
                setShowBadge(false)
            }
            (getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager)
                .createNotificationChannel(channel)
        }

        val openApp = PendingIntent.getActivity(
            this,
            0,
            Intent(this, MainActivity::class.java)
                .addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP),
            PendingIntent.FLAG_IMMUTABLE,
        )
        val notification = NotificationCompat.Builder(this, CHANNEL_ID)
            .setContentTitle("Daccord")
            .setContentText("You are sharing your screen")
            .setSmallIcon(R.drawable.app_icon)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setPriority(NotificationCompat.PRIORITY_LOW)
            .setCategory(NotificationCompat.CATEGORY_SERVICE)
            .setContentIntent(openApp)
            .build()

        return try {
            ServiceCompat.startForeground(
                this,
                NOTIFICATION_ID,
                notification,
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                    ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PROJECTION
                } else {
                    0
                },
            )
            true
        } catch (_: Exception) {
            false
        }
    }

    companion object {
        private const val CHANNEL_ID = "screen-capture"
        private const val NOTIFICATION_ID = 41674
        private const val START_TIMEOUT_MS = 3000L

        private val mainHandler = Handler(Looper.getMainLooper())
        private val pendingStarts = mutableListOf<(Boolean) -> Unit>()

        @Volatile
        private var isRunning = false

        fun start(context: Context, onReady: (Boolean) -> Unit) {
            mainHandler.post {
                if (isRunning) {
                    onReady(true)
                    return@post
                }
                var settled = false
                lateinit var callback: (Boolean) -> Unit
                val timeout = Runnable {
                    if (settled) return@Runnable
                    settled = true
                    pendingStarts.remove(callback)
                    onReady(false)
                }
                callback = { ready ->
                    if (!settled) {
                        settled = true
                        mainHandler.removeCallbacks(timeout)
                        onReady(ready)
                    }
                }
                pendingStarts.add(callback)
                mainHandler.postDelayed(timeout, START_TIMEOUT_MS)

                try {
                    ContextCompat.startForegroundService(
                        context,
                        Intent(context, ScreenCaptureService::class.java),
                    )
                } catch (_: Exception) {
                    pendingStarts.remove(callback)
                    mainHandler.removeCallbacks(timeout)
                    if (!settled) {
                        settled = true
                        onReady(false)
                    }
                }
            }
        }

        fun stop(context: Context) {
            isRunning = false
            context.stopService(Intent(context, ScreenCaptureService::class.java))
        }

        private fun completePendingStarts(ready: Boolean) {
            mainHandler.post {
                val callbacks = pendingStarts.toList()
                pendingStarts.clear()
                callbacks.forEach { it(ready) }
            }
        }
    }
}

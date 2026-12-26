package io.amethystecos.app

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
import android.util.Log

/**
 * Optional foreground service for background local-network connectivity.
 *
 * Started only when the user enables background mode. It shows a low
 * importance ongoing notification and keeps the process alive while Android
 * allows foreground services. It does not perform network work itself: the
 * Flutter engine already owns discovery, sockets and event listeners.
 *
 * An Android force-stop or strict battery restriction always stops it.
 */
class BackgroundService : Service() {
    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        try {
            ensureChannel()
            val notification = buildNotification()
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                startForeground(
                    NOTIFICATION_ID,
                    notification,
                    ServiceInfo.FOREGROUND_SERVICE_TYPE_CONNECTED_DEVICE,
                )
            } else {
                startForeground(NOTIFICATION_ID, notification)
            }
            running = true
        } catch (error: Exception) {
            Log.w(TAG, "Could not start the background service: ${error.message}")
            running = false
            stopSelf()
            return START_NOT_STICKY
        }
        // Do not ask Android to restart after a process kill: the Flutter
        // engine owns the sockets and is not restored by the service alone, so
        // a sticky restart would show a misleading "connected" notification
        // without any network work (PLAT-006).
        return START_NOT_STICKY
    }

    override fun onDestroy() {
        running = false
        super.onDestroy()
    }

    private fun ensureChannel() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val manager = getSystemService(NotificationManager::class.java)
            val channel = NotificationChannel(
                CHANNEL_ID,
                "Background connection",
                NotificationManager.IMPORTANCE_LOW,
            ).apply {
                description = "Shown while Amethyst Ecos stays connected in the background."
                setShowBadge(false)
            }
            manager.createNotificationChannel(channel)
        }
    }

    private fun buildNotification(): Notification {
        val openIntent = Intent(this, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
        }
        var pendingFlags = PendingIntent.FLAG_UPDATE_CURRENT
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            pendingFlags = pendingFlags or PendingIntent.FLAG_IMMUTABLE
        }
        val contentIntent = PendingIntent.getActivity(this, 0, openIntent, pendingFlags)
        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(this, CHANNEL_ID)
        } else {
            Notification.Builder(this)
        }
        return builder
            .setSmallIcon(R.drawable.ic_stat_amethyst)
            .setContentTitle("Amethyst Ecos background mode")
            .setContentText(
                "Active while the app process stays alive; Android may stop it.",
            )
            .setOngoing(true)
            .setContentIntent(contentIntent)
            .setCategory(Notification.CATEGORY_SERVICE)
            .build()
    }

    companion object {
        private const val TAG = "Amethyst"
        private const val CHANNEL_ID = "amethystecos_background"
        private const val NOTIFICATION_ID = 1001

        @Volatile
        var running: Boolean = false
            private set

        fun start(context: Context): Boolean {
            val intent = Intent(context, BackgroundService::class.java)
            return try {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                    context.startForegroundService(intent)
                } else {
                    context.startService(intent)
                }
                true
            } catch (error: Exception) {
                Log.w(TAG, "Could not request the background service: ${error.message}")
                false
            }
        }

        fun stop(context: Context): Boolean {
            return try {
                context.stopService(Intent(context, BackgroundService::class.java))
                running = false
                true
            } catch (error: Exception) {
                Log.w(TAG, "Could not stop the background service: ${error.message}")
                false
            }
        }
    }
}

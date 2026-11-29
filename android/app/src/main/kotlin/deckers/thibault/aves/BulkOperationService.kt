package deckers.thibault.aves

import android.annotation.SuppressLint
import android.app.Notification
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder
import android.os.PowerManager
import android.util.Log
import androidx.core.app.NotificationChannelCompat
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import androidx.core.app.ServiceCompat
import androidx.core.content.ContextCompat
import deckers.thibault.aves.utils.LogUtils

// Keeps the app running while a bulk operation (tagging, moving, copying, deleting...)
// is in progress, so that Android does not freeze it when the user switches to another app.
// The operation itself runs in the app as usual: this service only shows its progress.
class BulkOperationService : Service() {
    private var wakeLock: PowerManager.WakeLock? = null

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        when (intent?.action) {
            ACTION_STOP -> {
                stop()
                return START_NOT_STICKY
            }

            else -> {
                val title = intent?.getStringExtra(EXTRA_TITLE)
                val total = intent?.getIntExtra(EXTRA_TOTAL, 0) ?: 0
                val notification = buildNotification(this, title, 0, total)
                try {
                    val type = when {
                        Build.VERSION.SDK_INT >= Build.VERSION_CODES.VANILLA_ICE_CREAM -> ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PROCESSING
                        Build.VERSION.SDK_INT == Build.VERSION_CODES.UPSIDE_DOWN_CAKE -> ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC
                        else -> 0
                    }
                    ServiceCompat.startForeground(this, NOTIFICATION_ID, notification, type)
                    acquireWakeLock()
                } catch (e: Exception) {
                    Log.w(LOG_TAG, "failed to start foreground", e)
                    stopSelf()
                }
            }
        }
        return START_NOT_STICKY
    }

    override fun onTimeout(startId: Int, fgsType: Int) {
        // the system limits how long some foreground services can run
        stop()
    }

    override fun onDestroy() {
        releaseWakeLock()
        super.onDestroy()
    }

    // keeps the processor awake when the screen turns off, for at most an hour
    @SuppressLint("WakelockTimeout")
    private fun acquireWakeLock() {
        if (wakeLock?.isHeld == true) return
        val powerManager = getSystemService(Context.POWER_SERVICE) as PowerManager
        wakeLock = powerManager.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "aves:bulk_operation").apply {
            acquire(WAKE_LOCK_TIMEOUT_MILLIS)
        }
    }

    private fun releaseWakeLock() {
        wakeLock?.let { if (it.isHeld) it.release() }
        wakeLock = null
    }

    private fun stop() {
        releaseWakeLock()
        ServiceCompat.stopForeground(this, ServiceCompat.STOP_FOREGROUND_REMOVE)
        stopSelf()
    }

    companion object {
        private val LOG_TAG = LogUtils.createTag<BulkOperationService>()
        private const val NOTIFICATION_CHANNEL = "bulk_operation"
        private const val NOTIFICATION_ID = 2
        private const val ACTION_START = "start"
        private const val ACTION_STOP = "stop"
        private const val EXTRA_TITLE = "title"
        private const val EXTRA_TOTAL = "total"
        private const val WAKE_LOCK_TIMEOUT_MILLIS = 60 * 60 * 1000L

        private fun createChannel(context: Context) {
            val channel = NotificationChannelCompat.Builder(NOTIFICATION_CHANNEL, NotificationManagerCompat.IMPORTANCE_LOW)
                .setName("Operations in progress")
                .setShowBadge(false)
                .build()
            NotificationManagerCompat.from(context).createNotificationChannel(channel)
        }

        private fun buildNotification(context: Context, title: String?, done: Int, total: Int): Notification {
            createChannel(context)
            val openAppIntent = Intent(context, MainActivity::class.java).let {
                PendingIntent.getActivity(context, 0, it, PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
            }
            val contentTitle = title ?: "Working…"
            return NotificationCompat.Builder(context, NOTIFICATION_CHANNEL)
                .setContentTitle(contentTitle)
                .setTicker(contentTitle)
                .setContentText(if (total > 0) "$done of $total" else null)
                .setProgress(total, done, total <= 0)
                .setSmallIcon(R.drawable.ic_notification)
                .setOngoing(true)
                .setOnlyAlertOnce(true)
                .setSilent(true)
                .setContentIntent(openAppIntent)
                .build()
        }

        fun start(context: Context, title: String?, total: Int) {
            val intent = Intent(context, BulkOperationService::class.java)
                .setAction(ACTION_START)
                .putExtra(EXTRA_TITLE, title)
                .putExtra(EXTRA_TOTAL, total)
            ContextCompat.startForegroundService(context, intent)
        }

        @SuppressLint("MissingPermission")
        fun update(context: Context, title: String?, done: Int, total: Int) {
            val manager = NotificationManagerCompat.from(context)
            if (manager.areNotificationsEnabled()) {
                manager.notify(NOTIFICATION_ID, buildNotification(context, title, done, total))
            }
        }

        fun stop(context: Context) {
            val intent = Intent(context, BulkOperationService::class.java).setAction(ACTION_STOP)
            try {
                context.startService(intent)
            } catch (e: Exception) {
                // the service may already be gone
                context.stopService(Intent(context, BulkOperationService::class.java))
            }
        }
    }
}

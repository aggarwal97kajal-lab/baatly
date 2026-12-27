package app.baatly.baatly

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
import android.os.Build
import android.os.IBinder

/**
 * "Ongoing call". While this is up Android leaves the microphone (and camera) on
 * when BAATLY is no longer on screen, and doesn't close the app in the middle of a call.
 */
class CallService : Service() {
    companion object {
        private const val CHANNEL = "ongoing_call"

        /** Must be called while BAATLY is on screen: Android allows the microphone only then. */
        fun start(context: Context, title: String, text: String, video: Boolean): Boolean = try {
            val i = Intent(context, CallService::class.java).putExtra("title", title).putExtra("text", text).putExtra("video", video)
            context.startForegroundService(i)
            true
        } catch (e: Exception) {
            false
        }

        fun stop(context: Context) {
            context.stopService(Intent(context, CallService::class.java))
        }
    }

    override fun onBind(intent: Intent?): IBinder? = null

    private fun has(p: String) = checkSelfPermission(p) == PackageManager.PERMISSION_GRANTED

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        getSystemService(NotificationManager::class.java)
            .createNotificationChannel(NotificationChannel(CHANNEL, "Ongoing calls", NotificationManager.IMPORTANCE_LOW))
        val open = PendingIntent.getActivity(this, 2, packageManager.getLaunchIntentForPackage(packageName), PendingIntent.FLAG_IMMUTABLE)
        val note = Notification.Builder(this, CHANNEL)
            .setContentTitle(intent?.getStringExtra("title") ?: "BAATLY")
            .setContentText(intent?.getStringExtra("text") ?: "Ongoing call")
            .setSmallIcon(android.R.drawable.sym_action_call)
            .setContentIntent(open)
            .setCategory(Notification.CATEGORY_CALL)
            .setUsesChronometer(false)
            .setOngoing(true)
            .build()
        try {
            if (Build.VERSION.SDK_INT >= 30) {
                var type = 0
                if (has(Manifest.permission.RECORD_AUDIO)) type = type or ServiceInfo.FOREGROUND_SERVICE_TYPE_MICROPHONE
                if (intent?.getBooleanExtra("video", false) == true && has(Manifest.permission.CAMERA)) type = type or ServiceInfo.FOREGROUND_SERVICE_TYPE_CAMERA
                startForeground(7302, note, type)
            } else {
                startForeground(7302, note)
            }
        } catch (e: Exception) {
            // Not allowed right now: the call itself goes on, as long as BAATLY is on screen.
            stopSelf()
        }
        return START_NOT_STICKY
    }

    /** Swiped away: BAATLY is gone, and the call with it. */
    override fun onTaskRemoved(rootIntent: Intent?) {
        stopSelf()
    }
}

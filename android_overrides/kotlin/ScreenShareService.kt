package app.baatly.baatly

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.hardware.display.DisplayManager
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.view.Display

/**
 * "You are sharing your screen". Android 14+ only hands over the screen once this is
 * really up, so [ready] is called from here and nobody has to guess how long it takes.
 */
class ScreenShareService : Service() {
    companion object {
        private const val STOP = "stop"
        private const val CHANNEL = "screen_share"
        /** Told once: null when running, else what went wrong. */
        var ready: ((String?) -> Unit)? = null
        /** Sharing was ended outside the app (Stop in the notification, or by Android). */
        var stopped: (() -> Unit)? = null

        fun start(context: Context, done: (String?) -> Unit) {
            ready = done
            try {
                context.startForegroundService(Intent(context, ScreenShareService::class.java))
            } catch (e: Exception) {
                tell(e.toString())
            }
        }

        private fun tell(problem: String?) {
            val r = ready
            ready = null
            r?.invoke(problem)
        }
    }

    private var capture = -1

    /** Android's own "Stop sharing", or locking the phone, switches the captured display off. */
    private val displays = object : DisplayManager.DisplayListener {
        private fun check(id: Int) {
            val d = getSystemService(DisplayManager::class.java).getDisplay(id)
            if (d != null && d.name == "WebRTC_ScreenCapture" && d.state != Display.STATE_OFF) capture = id
            else if (id == capture) {
                capture = -1
                stopped?.invoke()
            }
        }
        override fun onDisplayAdded(id: Int) = check(id)
        override fun onDisplayChanged(id: Int) = check(id)
        override fun onDisplayRemoved(id: Int) = check(id)
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == STOP) {
            stopped?.invoke()
            return START_NOT_STICKY
        }
        try {
            val nm = getSystemService(NotificationManager::class.java)
            nm.createNotificationChannel(NotificationChannel(CHANNEL, "Screen sharing", NotificationManager.IMPORTANCE_LOW))
            val open = PendingIntent.getActivity(this, 0, packageManager.getLaunchIntentForPackage(packageName), PendingIntent.FLAG_IMMUTABLE)
            val stop = PendingIntent.getService(this, 1, Intent(this, ScreenShareService::class.java).setAction(STOP), PendingIntent.FLAG_IMMUTABLE)
            val note = Notification.Builder(this, CHANNEL)
                .setContentTitle("You are sharing your screen")
                .setSmallIcon(android.R.drawable.ic_menu_share)
                .setContentIntent(open)
                .setOngoing(true)
                .addAction(Notification.Action.Builder(null, "Stop sharing", stop).build())
                .build()
            if (Build.VERSION.SDK_INT >= 29) {
                startForeground(7301, note, ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PROJECTION)
            } else {
                startForeground(7301, note)
            }
            val dm = getSystemService(DisplayManager::class.java)
            dm.unregisterDisplayListener(displays)
            dm.registerDisplayListener(displays, Handler(Looper.getMainLooper()))
            tell(null)
        } catch (e: Exception) {
            tell(e.toString())
            stopSelf()
        }
        return START_NOT_STICKY
    }

    override fun onDestroy() {
        getSystemService(DisplayManager::class.java).unregisterDisplayListener(displays)
        super.onDestroy()
    }

    override fun onTaskRemoved(rootIntent: Intent?) {
        stopSelf()
    }
}

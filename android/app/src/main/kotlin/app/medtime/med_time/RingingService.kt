package app.medtime.med_time

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.media.AudioAttributes
import android.media.MediaPlayer
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.PowerManager

/**
 * AlarmManager only wakes the receiver. A foreground service owns playback
 * after the receiver returns, even when Flutter is no longer running.
 * Stop silences the current ring without recording an intake or cancelling
 * the next occurrence. A timeout prevents unattended phones ringing forever.
 */
class RingingService : Service() {
    companion object {
        // Accessed only on Android's main thread. Tie the wake screen to
        // this ring so a timeout or a notification action also closes it.
        var ringingAt: Long? = null
            private set
        var onSilenced: (() -> Unit)? = null

        private const val CONTROL = "ring_controls"
        private const val SNOOZE = "app.medtime.SNOOZE"
        private const val STOP = "app.medtime.STOP"
        private const val ID = 8403
        private const val TIMEOUT_MS = 60_000L

        fun createChannel(manager: NotificationManager) {
            if (Build.VERSION.SDK_INT < 26) return
            val channel = NotificationChannel(CONTROL, "Ringing alarm controls", NotificationManager.IMPORTANCE_HIGH)
            // MediaPlayer is the sole sound source. The system notification
            // exists to make the Stop command available on the lock screen.
            channel.setSound(null, null)
            channel.enableVibration(true)
            manager.createNotificationChannel(channel)
        }

        fun controlsAvailable(manager: NotificationManager): Boolean =
            Build.VERSION.SDK_INT < 26 ||
                manager.getNotificationChannel(CONTROL)?.importance != NotificationManager.IMPORTANCE_NONE

        fun snooze(context: Context, time: Long, test: Boolean): PendingIntent =
            PendingIntent.getService(context, 1,
                Intent(context, RingingService::class.java).setAction(SNOOZE)
                    .addCategory("app.medtime.snooze.$time.$test")
                    .putExtra("time", time).putExtra("test", test),
                PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)

        fun start(context: Context, test: Boolean, time: Long): Boolean {
            val intent = Intent(context, RingingService::class.java).putExtra("test", test).putExtra("time", time)
            return try {
                if (Build.VERSION.SDK_INT >= 26) context.startForegroundService(intent) != null
                else context.startService(intent) != null
            } catch (_: IllegalStateException) {
                // Inexact delivery may lack the background-start exemption.
                false
            } catch (_: SecurityException) {
                false
            }
        }
    }

    private var player: MediaPlayer? = null
    private val timer = Handler(Looper.getMainLooper())
    private val timeout = Runnable { stopSelf() }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent == null || intent.action == STOP) {
            stopSelf()
            return START_NOT_STICKY
        }

        val time = intent.getLongExtra("time", 0)
        val test = intent.getBooleanExtra("test", false)
        if (intent.action == SNOOZE) {
            if (ringingAt == time) {
                AlarmQueue(this).snooze(time, test)
                stopSelf()
            } else if (ringingAt == null) stopSelf()
            return START_NOT_STICKY
        }
        ringingAt = time
        val manager = getSystemService(NotificationManager::class.java)
        createChannel(manager)
        val stop = PendingIntent.getService(this, 0,
            Intent(this, RingingService::class.java).setAction(STOP),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
        @Suppress("DEPRECATION")
        val builder = if (Build.VERSION.SDK_INT >= 26) Notification.Builder(this, CONTROL)
            else Notification.Builder(this).setPriority(Notification.PRIORITY_HIGH)
        if (Build.VERSION.SDK_INT >= 31) {
            builder.setForegroundServiceBehavior(Notification.FOREGROUND_SERVICE_IMMEDIATE)
        }
        // Android may show a heads-up notification instead while unlocked.
        // The body is a deliberate tap, unlike automatic full-screen delivery.
        val inApp = MainActivity.visible
        if (!inApp && AlarmActivity.allowed(manager)) {
            builder.setFullScreenIntent(AlarmActivity.wake(this, time, test), true)
        }
        val notice = builder
            .setSmallIcon(android.R.drawable.ic_lock_idle_alarm)
            .setContentTitle(if (test) "MedTime test alarm" else "Medicine alarm")
            .setContentText("Tap to silence and view details")
            .setCategory(Notification.CATEGORY_ALARM)
            .setVisibility(Notification.VISIBILITY_PUBLIC)
            .setContentIntent(AlarmActivity.details(this, time, test))
            .setDeleteIntent(stop)
            .addAction(Notification.Action.Builder(null, "Snooze 5 min", snooze(this, time, test)).build())
            .addAction(Notification.Action.Builder(null, "Stop alarm", stop).build())
            .setOngoing(true)
            .build()
        startForeground(ID, notice)
        // Android usually presents a heads-up notification while unlocked.
        // When MedTime itself is visible we can show our own alarm immediately.
        if (inApp) {
            startActivity(Intent(this, AlarmActivity::class.java)
                .putExtra("time", time).putExtra("test", test)
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP))
        }

        // A second dose during playback extends the ring instead of creating
        // overlapping audio players. Never replay an old dose after a crash.
        timer.removeCallbacks(timeout)
        timer.postDelayed(timeout, TIMEOUT_MS)
        if (player == null) {
            try {
                val attributes = AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_ALARM)
                    .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION).build()
                val sound = MediaPlayer()
                player = sound
                sound.setAudioAttributes(attributes)
                sound.setWakeMode(applicationContext, PowerManager.PARTIAL_WAKE_LOCK)
                resources.openRawResourceFd(R.raw.medtime_alarm).use { file ->
                    sound.setDataSource(file.fileDescriptor, file.startOffset, file.length)
                }
                sound.isLooping = true
                sound.setOnPreparedListener { if (player === it) it.start() }
                sound.setOnErrorListener { _, _, _ -> stopSelf(); true }
                sound.prepareAsync()
            } catch (_: Exception) {
                stopSelf()
            }
        }
        return START_NOT_STICKY
    }

    override fun onDestroy() {
        timer.removeCallbacks(timeout)
        ringingAt = null
        onSilenced?.invoke()
        player?.release()
        player = null
        stopForeground(STOP_FOREGROUND_REMOVE)
        super.onDestroy()
    }
}

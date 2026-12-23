package app.medtime.med_time

import android.app.Activity
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.os.Build
import android.os.Bundle
import android.view.WindowManager
import android.widget.Button
import android.widget.TextView
import java.util.Date

/**
 * Only this small, private activity may appear over the keyguard. The Flutter
 * activity always requires normal device unlock before displaying health data.
 * Full-screen delivery is automatic, so opening this screen must not stop audio.
 */
class AlarmActivity : Activity() {
    companion object {
        const val DETAILS = "app.medtime.DETAILS"
        private const val FLAGS = PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT

        fun allowed(manager: NotificationManager) =
            Build.VERSION.SDK_INT < 34 || manager.canUseFullScreenIntent()

        // A timestamp in a category distinguishes PendingIntents even if several
        // notifications remain visible. Android ignores extras for identity.
        private fun target(context: Context, time: Long, test: Boolean, wake: Boolean) =
            Intent(context, if (wake) AlarmActivity::class.java else MainActivity::class.java)
                .setAction(DETAILS)
                .addCategory("app.medtime.alarm.$time.$test")
                .putExtra("time", time).putExtra("test", test)
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP)

        fun details(context: Context, time: Long, test: Boolean) =
            PendingIntent.getActivity(context, 0, target(context, time, test, false), FLAGS)

        fun wake(context: Context, time: Long, test: Boolean) =
            PendingIntent.getActivity(context, 1, target(context, time, test, true), FLAGS)
    }

    @Suppress("DEPRECATION")
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        if (Build.VERSION.SDK_INT >= 27) {
            setShowWhenLocked(true)
            setTurnScreenOn(true)
        } else {
            window.addFlags(WindowManager.LayoutParams.FLAG_SHOW_WHEN_LOCKED or
                WindowManager.LayoutParams.FLAG_TURN_SCREEN_ON)
        }
        window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON or WindowManager.LayoutParams.FLAG_SECURE)
        RingingService.onSilenced = dismiss
        render(intent)
    }

    private val dismiss: () -> Unit = { finish() }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        render(intent)
    }

    private fun render(source: Intent) {
        val time = source.getLongExtra("time", 0)
        val test = source.getBooleanExtra("test", false)
        if (time != RingingService.ringingAt) {
            finish()
            return
        }
        setContentView(R.layout.alarm_screen)
        findViewById<TextView>(R.id.alarm_time).text =
            android.text.format.DateFormat.getTimeFormat(this).format(Date())
        findViewById<TextView>(R.id.alarm_label).text =
            if (test) "Test alarm" else "Medicine reminder"
        findViewById<Button>(R.id.alarm_details).setOnClickListener {
            startActivity(target(this, time, test, false))
            stopService(Intent(this, RingingService::class.java))
            finish()
        }
        findViewById<Button>(R.id.alarm_snooze).setOnClickListener {
            RingingService.snooze(this, time, test).send()
            finish()
        }
        findViewById<Button>(R.id.alarm_stop).setOnClickListener {
            stopService(Intent(this, RingingService::class.java))
            finish()
        }
    }

    override fun onDestroy() {
        if (RingingService.onSilenced === dismiss) RingingService.onSilenced = null
        super.onDestroy()
    }
}

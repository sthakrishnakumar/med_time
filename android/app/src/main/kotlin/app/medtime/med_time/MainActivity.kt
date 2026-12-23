package app.medtime.med_time

import android.Manifest
import android.app.*
import android.content.*
import android.content.pm.PackageManager
import android.media.AudioAttributes
import android.media.AudioManager
import android.net.Uri
import android.os.Build
import android.provider.Settings
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel
import org.json.JSONArray
import org.json.JSONObject


/** Flutter owns the calendar. Android keeps only a private, bounded delivery queue. */
class MainActivity : FlutterActivity() {
    companion object {
        var visible = false
            private set
    }

    override fun onResume() {
        super.onResume()
        visible = true
    }

    override fun onPause() {
        visible = false
        super.onPause()
    }

    private var alarmEvents: EventChannel.EventSink? = null

    // Cold launches reach configureFlutterEngine before Dart has subscribed.
    // Leave the intent pending until onListen. Warm taps arrive in onNewIntent.
    private fun deliverAlarm() {
        val sink = alarmEvents ?: return
        if (intent.action != AlarmActivity.DETAILS) return
        val time = intent.getLongExtra("time", 0)
        val test = intent.getBooleanExtra("test", false)
        intent.action = null
        if (time <= 0 || time > 7258118400000L) return
        if (RingingService.ringingAt == time) stopService(Intent(this, RingingService::class.java))
        sink.success(if (test) -time else time)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        deliverAlarm()
    }

    private val documents = BackupDocuments(this)

    // Only consume results owned by the backup picker. Other Flutter plugins
    // rely on the activity forwarding their request codes to the engine.
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (!documents.handle(requestCode, resultCode, data)) {
            super.onActivityResult(requestCode, resultCode, data)
        }
    }

    private var permissionResult: MethodChannel.Result? = null

    override fun configureFlutterEngine(engine: FlutterEngine) {
        super.configureFlutterEngine(engine)
        EventChannel(engine.dartExecutor.binaryMessenger, "app.medtime/details")
            .setStreamHandler(object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink) {
                    alarmEvents = events
                    deliverAlarm()
                }
                override fun onCancel(arguments: Any?) { alarmEvents = null }
            })
        MethodChannel(engine.dartExecutor.binaryMessenger, "app.medtime/backups")
            .setMethodCallHandler(documents)
        MethodChannel(engine.dartExecutor.binaryMessenger, "app.medtime/alarms")
            .setMethodCallHandler { call, result ->
                val queue = AlarmQueue(this)
                try {
                    when (call.method) {
                        "directory" -> result.success(noBackupFilesDir.absolutePath)
                        "authorize", "notify" -> {
                            queue.channels()
                            if (Build.VERSION.SDK_INT >= 33 &&
                                checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED) {
                                if (permissionResult != null) {
                                    result.success("A permission request is already open.")
                                } else {
                                    permissionResult = result
                                    requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), 73)
                                }
                            } else result.success("")
                        }
                        "sync" -> {
                            val data = JSONArray(call.arguments as List<*>)
                            queue.replace(data)
                            result.success(queue.status(data))
                        }
                        "test" -> {
                            queue.channels()
                            val issue = queue.status(JSONArray().put(JSONObject().put("alarm", true)))
                            queue.arm(System.currentTimeMillis() + 10000, true, true)
                            result.success(if (issue.isEmpty()) "Test scheduled in 10 seconds." else issue)
                        }
                        else -> {
                            val action = when (call.method) {
                                "exact" -> if (Build.VERSION.SDK_INT >= 31) Settings.ACTION_REQUEST_SCHEDULE_EXACT_ALARM
                                           else Settings.ACTION_APPLICATION_DETAILS_SETTINGS
                                "fullscreen" -> if (Build.VERSION.SDK_INT >= 34)
                                    Settings.ACTION_MANAGE_APP_USE_FULL_SCREEN_INTENT
                                    else Settings.ACTION_APPLICATION_DETAILS_SETTINGS
                                "sound" -> Settings.ACTION_SOUND_SETTINGS
                                "dnd" -> "android.settings.ZEN_MODE_SETTINGS"
                                else -> Settings.ACTION_APPLICATION_DETAILS_SETTINGS
                            }
                            val intent = Intent(action)
                            if (call.method in listOf("settings", "exact", "fullscreen")) {
                                intent.data = Uri.parse("package:$packageName")
                            }
                            try { startActivity(intent) }
                            catch (_: ActivityNotFoundException) { startActivity(Intent(Settings.ACTION_SETTINGS)) }
                            result.success("")
                        }
                    }
                } catch (e: Exception) {
                    result.error("alarm", e.message, null)
                }
            }
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == 73) {
            permissionResult?.success(if (grantResults.firstOrNull() == PackageManager.PERMISSION_GRANTED) ""
                else "Notifications are disabled.")
            permissionResult = null
        }
    }
}

/**
 * Keep one alarm registered at a time. This avoids per-vendor alarm limits
 * and lets a cold BroadcastReceiver advance the queue without starting Dart.
 * Diagnostic alarms have a distinct PendingIntent and cannot replace a dose.
 */
internal class AlarmQueue(private val context: Context) {
    private val alarms = context.getSystemService(AlarmManager::class.java)
    private val notifications = context.getSystemService(NotificationManager::class.java)
    private val prefs = context.getSharedPreferences("delivery", Context.MODE_PRIVATE)
    private val alarmSound = Settings.System.DEFAULT_ALARM_ALERT_URI
    private val exact get() = Build.VERSION.SDK_INT < 31 || alarms.canScheduleExactAlarms()
    private val attributes = AudioAttributes.Builder()
        .setUsage(AudioAttributes.USAGE_ALARM)
        .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION).build()
    private val flags = PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT

    fun channels() {
        if (Build.VERSION.SDK_INT < 26) return
        RingingService.createChannel(notifications)
        val channel = NotificationChannel("alarms", "Medicine alarms", NotificationManager.IMPORTANCE_HIGH)
        channel.setSound(alarmSound, attributes)
        channel.enableVibration(true)
        channel.lockscreenVisibility = Notification.VISIBILITY_PRIVATE
        notifications.createNotificationChannel(channel)
        notifications.createNotificationChannel(NotificationChannel("normal", "Quiet reminders", NotificationManager.IMPORTANCE_DEFAULT))
    }

    /** Report device choices instead of changing global volume or DND. */
    fun status(data: JSONArray): String {
        if (data.length() == 0) return ""
        val problems = mutableListOf<String>()
        if (!notifications.areNotificationsEnabled()) problems.add("Notifications are blocked.")
        if (!exact) problems.add("Allow exact alarms to avoid delays.")
        val loud = (0 until data.length()).any { data.getJSONObject(it).getBoolean("alarm") }
        if (loud) {
            if (context.getSystemService(AudioManager::class.java).getStreamVolume(AudioManager.STREAM_ALARM) == 0)
                problems.add("Alarm volume is muted.")
            if (Build.VERSION.SDK_INT >= 26) {
                val channel = notifications.getNotificationChannel("alarms")
                if (channel.importance < NotificationManager.IMPORTANCE_DEFAULT || channel.sound == null)
                    problems.add("Medicine alarm sounds are off.")
            }
            if (!AlarmActivity.allowed(notifications))
                problems.add("Allow full-screen alarms to wake the screen.")
            if (!RingingService.controlsAvailable(notifications))
                problems.add("Allow ringing alarm controls to enable continuous sound.")
            val filter = notifications.currentInterruptionFilter
            if (filter != NotificationManager.INTERRUPTION_FILTER_ALL &&
                filter != NotificationManager.INTERRUPTION_FILTER_ALARMS)
                problems.add("Check that Do Not Disturb allows alarms.")
        }
        if (Build.VERSION.SDK_INT >= 26 && notifications.getNotificationChannel("normal").importance == NotificationManager.IMPORTANCE_NONE &&
            (0 until data.length()).any { !data.getJSONObject(it).getBoolean("alarm") })
            problems.add("Standard reminders are blocked.")
        return problems.joinToString(" ")
    }

    private fun openApp() = PendingIntent.getActivity(context, 0,
        Intent(context, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP), flags)

    private fun pending(time: Long, loud: Boolean, test: Boolean) = PendingIntent.getBroadcast(
        context, if (test) 2 else 1, Intent(context, ReminderReceiver::class.java)
            .setAction("app.medtime.RING").putExtra("time", time).putExtra("loud", loud).putExtra("test", test), flags)

    /** setAlarmClock is user-visible and reserved for opted-in audible doses.
     * With exact access revoked, keep best-effort delivery and warn in Flutter.
     */
    fun arm(time: Long, loud: Boolean, test: Boolean, token: PendingIntent = pending(time, loud, test)) {
        if (exact) {
            try {
                if (loud) alarms.setAlarmClock(AlarmManager.AlarmClockInfo(time, openApp()), token)
                else alarms.setExactAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, time, token)
                return
            } catch (_: SecurityException) {
                // Exact access may have been revoked between the check and call.
            }
        }
        alarms.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, time, token)
    }

    // A snooze is a separate one-shot delivery. Its immutable identity
    // includes the original timestamp, so it cannot replace the next dose.
    // Keep the original timestamp for navigating to the grouped dose cards.
    fun snooze(original: Long, test: Boolean) {
        val fire = System.currentTimeMillis() + 5 * 60_000L
        val token = PendingIntent.getBroadcast(context, 3,
            Intent(context, ReminderReceiver::class.java)
                .setAction("app.medtime.REPEAT")
                .addCategory("app.medtime.snooze.$original.$test")
                .putExtra("time", original).putExtra("test", test), flags)
        arm(fire, true, test, token)
    }

    fun replace(data: JSONArray) {
        channels()
        prefs.edit().putString("queue", data.toString()).apply()
        advance(data)
    }

    private fun advance(data: JSONArray) {
        val now = System.currentTimeMillis()
        for (i in 0 until data.length()) {
            val item = data.getJSONObject(i)
            val time = item.getLong("time")
            if (time > now) {
                arm(time, item.getBoolean("alarm"), false)
                return
            }
        }
        alarms.cancel(pending(0, false, false))
    }

    /** Reboot and permission broadcasts only restore future entries. A stale
     * broadcast left over from an edit cannot ring a removed occurrence.
     */
    fun receive(intent: Intent) {
        val data = JSONArray(prefs.getString("queue", "[]"))
        val repeat = intent.action == "app.medtime.REPEAT"
        if (!repeat && intent.action != "app.medtime.RING") {
            advance(data)
            return
        }
        val test = intent.getBooleanExtra("test", false)
        val time = intent.getLongExtra("time", 0)
        if (!test && !repeat) {
            val valid = (0 until data.length()).any { data.getJSONObject(it).getLong("time") == time }
            advance(data)
            if (!valid) return
        }
        if (!notifications.areNotificationsEnabled()) return
        val loud = intent.getBooleanExtra("loud", true)
        // Preserve explicit channel mutes on upgrades. Continuous playback
        // requires visible Stop controls and a permitted alarm channel.
        if (loud) {
            channels()
            val enabled = Build.VERSION.SDK_INT < 26 ||
                notifications.getNotificationChannel("alarms").let {
                    it.importance >= NotificationManager.IMPORTANCE_DEFAULT && it.sound != null
                }
            if (enabled && RingingService.controlsAvailable(notifications) &&
                RingingService.start(context, test, time)) return
        }
        // Keep standard mode and best-effort alerts for restricted devices.
        val channel = if (loud) "alarms" else "normal"
        @Suppress("DEPRECATION")
        val builder = if (Build.VERSION.SDK_INT >= 26) Notification.Builder(context, channel)
                      else Notification.Builder(context).apply {
                          if (loud) setSound(alarmSound, attributes) else setDefaults(Notification.DEFAULT_SOUND)
                          setPriority(Notification.PRIORITY_HIGH)
                      }
        val notification = builder.setSmallIcon(android.R.drawable.ic_lock_idle_alarm)
            .setContentTitle(if (test) "MedTime test" else "Medicine reminder")
            .setContentText("Tap to view details.")
            .setCategory(if (loud) Notification.CATEGORY_ALARM else Notification.CATEGORY_REMINDER)
            .setVisibility(Notification.VISIBILITY_PRIVATE)
            .setContentIntent(AlarmActivity.details(context, time, test)).setAutoCancel(true).build()
        notifications.notify(if (test) 2 else (time / 1000).toInt(), notification)
    }
}

/** Explicit receiver also runs when the activity and Flutter engine are absent. */
class ReminderReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) = AlarmQueue(context).receive(intent)
}

package cn.xiaoxi.chat

import android.app.AlarmManager
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import java.util.Calendar

fun xiRemPrefs(ctx: Context) = ctx.getSharedPreferences("xi_reminders", Context.MODE_PRIVATE)

fun xiRemRead(ctx: Context): org.json.JSONArray {
    val raw = xiRemPrefs(ctx).getString("items", "[]") ?: "[]"
    return try { org.json.JSONArray(raw) } catch (_: Exception) { org.json.JSONArray() }
}

fun xiRemWrite(ctx: Context, arr: org.json.JSONArray) {
    xiRemPrefs(ctx).edit().putString("items", arr.toString()).apply()
}

fun xiRemSchedule(ctx: Context, id: String, title: String, hour: Int, minute: Int, repeat: Boolean) {
    val am = ctx.getSystemService(Context.ALARM_SERVICE) as AlarmManager
    val intent = Intent(ctx, ReminderReceiver::class.java).apply {
        action = "cn.xiaoxi.chat.REMIND"
        putExtra("id", id)
        putExtra("title", title)
        putExtra("hour", hour)
        putExtra("minute", minute)
        putExtra("repeat", repeat)
    }
    val pi = PendingIntent.getBroadcast(
        ctx, id.hashCode(), intent,
        PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
    )
    val cal = Calendar.getInstance().apply {
        set(Calendar.HOUR_OF_DAY, hour)
        set(Calendar.MINUTE, minute)
        set(Calendar.SECOND, 0)
        set(Calendar.MILLISECOND, 0)
    }
    if (cal.timeInMillis <= System.currentTimeMillis()) cal.add(Calendar.DAY_OF_MONTH, 1)
    try {
        am.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, cal.timeInMillis, pi)
    } catch (_: Exception) {
        am.set(AlarmManager.RTC_WAKEUP, cal.timeInMillis, pi)
    }
}

fun xiRemCancel(ctx: Context, id: String) {
    val am = ctx.getSystemService(Context.ALARM_SERVICE) as AlarmManager
    val intent = Intent(ctx, ReminderReceiver::class.java).apply {
        action = "cn.xiaoxi.chat.REMIND"
        putExtra("id", id)
    }
    val pi = PendingIntent.getBroadcast(
        ctx, id.hashCode(), intent,
        PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
    )
    am.cancel(pi)
}

fun xiRemNotify(ctx: Context, title: String, id: String) {
    val nm = ctx.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
    if (Build.VERSION.SDK_INT >= 26) {
        val ch = NotificationChannel("xi-remind-v2", "生活提醒", NotificationManager.IMPORTANCE_HIGH)
        val uri = Uri.parse("android.resource://${ctx.packageName}/raw/xi_remind")
        val attrs = android.media.AudioAttributes.Builder()
            .setUsage(android.media.AudioAttributes.USAGE_NOTIFICATION)
            .setContentType(android.media.AudioAttributes.CONTENT_TYPE_SONIFICATION)
            .build()
        ch.setSound(uri, attrs)
        ch.enableVibration(true)
        nm.createNotificationChannel(ch)
    }
    val pi = PendingIntent.getActivity(
        ctx, id.hashCode(), Intent(ctx, MainActivity::class.java),
        PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
    )
    val b = if (Build.VERSION.SDK_INT >= 26) Notification.Builder(ctx, "xi-remind-v2")
    else Notification.Builder(ctx)
    val n = b.setContentTitle(title).setContentText("到点了").setSmallIcon(R.drawable.ic_launcher)
        .setContentIntent(pi).setAutoCancel(true).build()
    try { nm.notify(id.hashCode(), n) } catch (_: Exception) {}
}

class ReminderReceiver : BroadcastReceiver() {
    override fun onReceive(ctx: Context, intent: Intent) {
        if (intent.action == Intent.ACTION_BOOT_COMPLETED) {
            val arr = xiRemRead(ctx)
            for (i in 0 until arr.length()) {
                val o = arr.optJSONObject(i) ?: continue
                xiRemSchedule(ctx, o.optString("id"), o.optString("title"), o.optInt("hour"), o.optInt("minute"), o.optBoolean("repeat", true))
            }
            return
        }
        val id = intent.getStringExtra("id") ?: return
        val title = intent.getStringExtra("title") ?: "提醒"
        val hour = intent.getIntExtra("hour", 8)
        val minute = intent.getIntExtra("minute", 0)
        val repeat = intent.getBooleanExtra("repeat", true)
        xiRemNotify(ctx, title, id)
        if (repeat) xiRemSchedule(ctx, id, title, hour, minute, true)
    }
}

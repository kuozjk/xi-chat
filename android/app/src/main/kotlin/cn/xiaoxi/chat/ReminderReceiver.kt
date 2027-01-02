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
import java.io.File
import java.text.SimpleDateFormat
import java.util.Calendar
import java.util.Locale

fun xiRemPrefs(ctx: Context) = ctx.getSharedPreferences("xi_reminders", Context.MODE_PRIVATE)

fun xiRemRead(ctx: Context): org.json.JSONArray {
    val raw = xiRemPrefs(ctx).getString("items", "[]") ?: "[]"
    return try { org.json.JSONArray(raw) } catch (_: Exception) { org.json.JSONArray() }
}

fun xiRemWrite(ctx: Context, arr: org.json.JSONArray) {
    xiRemPrefs(ctx).edit().putString("items", arr.toString()).apply()
}

/**
 * 提醒闸门真状态：生活提醒总开关 + 通知页「生活提醒」开关 + 免打扰时段。
 * 以前总开关只存在 Flutter 偏好里，原生闹钟根本不知道，关了照样响；
 * 免打扰也只拦应用内通知，拦不住真闹钟。现在 Flutter 每次改动都同步到
 * 这里（reminderGate），关 = 真取消全部闹钟，开 = 按清单重排。
 */
data class XiRemGate(
    val masterOn: Boolean,
    val notifyRemind: Boolean,
    val dndOn: Boolean,
    val dndStart: Int,
    val dndEnd: Int,
) {
    /** 总开关和通知开关都开，闹钟才存在。 */
    val effectiveOn: Boolean get() = masterOn && notifyRemind
}

fun xiRemGate(ctx: Context): XiRemGate {
    val p = xiRemPrefs(ctx)
    if (p.contains("masterOn")) {
        return XiRemGate(
            masterOn = p.getBoolean("masterOn", false),
            notifyRemind = p.getBoolean("notifyRemind", true),
            dndOn = p.getBoolean("dndOn", false),
            dndStart = p.getInt("dndStart", 23),
            dndEnd = p.getInt("dndEnd", 7),
        )
    }
    // 还没同步过（升级后没打开过应用就先开机/到点）：读 Flutter 偏好文件兜底，
    // 不能默认当开着，否则用户关掉的提醒还会响。
    try {
        val f = File(ctx.filesDir, "xi_prefs.json")
        if (f.exists()) {
            val j = org.json.JSONObject(f.readText())
            return XiRemGate(
                masterOn = j.optBoolean("lifeReminders", false),
                notifyRemind = j.optBoolean("notifyRemind", true),
                dndOn = j.optBoolean("dndOn", false),
                dndStart = j.optInt("dndStart", 23).coerceIn(0, 23),
                dndEnd = j.optInt("dndEnd", 7).coerceIn(0, 23),
            )
        }
    } catch (_: Exception) { /* 读不到就按全关 */ }
    return XiRemGate(masterOn = false, notifyRemind = true, dndOn = false, dndStart = 23, dndEnd = 7)
}

/** Flutter 同步闸门：存下来并立刻让闹钟跟上（关真取消、开重排）。 */
fun xiRemSetGate(ctx: Context, gate: XiRemGate) {
    xiRemPrefs(ctx).edit()
        .putBoolean("masterOn", gate.masterOn)
        .putBoolean("notifyRemind", gate.notifyRemind)
        .putBoolean("dndOn", gate.dndOn)
        .putInt("dndStart", gate.dndStart.coerceIn(0, 23))
        .putInt("dndEnd", gate.dndEnd.coerceIn(0, 23))
        .apply()
    xiRemSyncAll(ctx)
}

/** 与 Flutter AppPrefs.inDnd 同一口径：整点粒度，跨午夜，起止相同=不生效。 */
fun xiRemInDnd(gate: XiRemGate, hour: Int = Calendar.getInstance().get(Calendar.HOUR_OF_DAY)): Boolean {
    if (!gate.dndOn) return false
    if (gate.dndStart == gate.dndEnd) return false
    return if (gate.dndStart < gate.dndEnd) hour >= gate.dndStart && hour < gate.dndEnd
    else hour >= gate.dndStart || hour < gate.dndEnd
}

private fun xiRemDateFmt() = SimpleDateFormat("yyyy-MM-dd", Locale.US)

fun xiRemToday(): String = xiRemDateFmt().format(Calendar.getInstance().time)

/** 下一次到点时刻（今天还没到就是今天，过了就是明天）+ 那天的日期。 */
fun xiRemNext(hour: Int, minute: Int): Pair<Long, String> {
    val cal = Calendar.getInstance().apply {
        set(Calendar.HOUR_OF_DAY, hour)
        set(Calendar.MINUTE, minute)
        set(Calendar.SECOND, 0)
        set(Calendar.MILLISECOND, 0)
    }
    if (cal.timeInMillis <= System.currentTimeMillis()) cal.add(Calendar.DAY_OF_MONTH, 1)
    return cal.timeInMillis to xiRemDateFmt().format(cal.time)
}

private fun xiRemPendingIntent(ctx: Context, id: String, title: String, hour: Int, minute: Int, repeat: Boolean): PendingIntent {
    val intent = Intent(ctx, ReminderReceiver::class.java).apply {
        action = "cn.xiaoxi.chat.REMIND"
        putExtra("id", id)
        putExtra("title", title)
        putExtra("hour", hour)
        putExtra("minute", minute)
        putExtra("repeat", repeat)
    }
    return PendingIntent.getBroadcast(
        ctx, id.hashCode(), intent,
        PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
    )
}

fun xiRemScheduleAt(ctx: Context, id: String, title: String, hour: Int, minute: Int, repeat: Boolean, triggerAt: Long) {
    val am = ctx.getSystemService(Context.ALARM_SERVICE) as AlarmManager
    val pi = xiRemPendingIntent(ctx, id, title, hour, minute, repeat)
    // 精确闹钟：以前 setAndAllowWhileIdle 是非精确的，系统会攒批
    // 推迟（息屏时能晚十几分钟），提醒看着就是「慢」。
    // setAlarmClock 是闹钟类应用的精确通道、不需要额外权限，
    // 还会在状态栏显示下一个闹钟；失败再退精确/非精确兜底。
    try {
        val show = PendingIntent.getActivity(
            ctx, id.hashCode(),
            Intent(ctx, MainActivity::class.java),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
        am.setAlarmClock(AlarmManager.AlarmClockInfo(triggerAt, show), pi)
        return
    } catch (_: Exception) { /* 退下面的兜底 */ }
    try {
        if (Build.VERSION.SDK_INT < 31 || am.canScheduleExactAlarms()) {
            am.setExactAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, triggerAt, pi)
        } else {
            am.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, triggerAt, pi)
        }
    } catch (_: Exception) {
        try {
            am.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, triggerAt, pi)
        } catch (_: Exception) {
            am.set(AlarmManager.RTC_WAKEUP, triggerAt, pi)
        }
    }
}

fun xiRemSchedule(ctx: Context, id: String, title: String, hour: Int, minute: Int, repeat: Boolean) {
    xiRemScheduleAt(ctx, id, title, hour, minute, repeat, xiRemNext(hour, minute).first)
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

fun xiRemRemove(ctx: Context, id: String) {
    val arr = xiRemRead(ctx)
    val out = org.json.JSONArray()
    for (i in 0 until arr.length()) {
        val o = arr.optJSONObject(i) ?: continue
        if (o.optString("id") != id) out.put(o)
    }
    xiRemWrite(ctx, out)
    xiRemCancel(ctx, id)
}

/**
 * 让闹钟与闸门+清单一致：关着就全部取消（清单留着，再开恢复）；
 * 一次性提醒带目标日期，日期已过/今天时刻已过就清掉，绝不次日复活；
 * 老版本没日期的一次性提醒先补上目标日期再排。
 */
fun xiRemSyncAll(ctx: Context) {
    val gate = xiRemGate(ctx)
    val arr = xiRemRead(ctx)
    val out = org.json.JSONArray()
    val today = xiRemToday()
    val now = System.currentTimeMillis()
    var changed = false
    for (i in 0 until arr.length()) {
        val o = arr.optJSONObject(i) ?: continue
        val id = o.optString("id")
        val title = o.optString("title")
        val hour = o.optInt("hour", 8)
        val minute = o.optInt("minute", 0)
        val repeat = o.optBoolean("repeat", true)
        if (!repeat) {
            var date = o.optString("date")
            if (date.isEmpty()) {
                date = xiRemNext(hour, minute).second
                o.put("date", date)
                changed = true
            }
            val triggerAt = try {
                xiRemDateFmt().parse(date)?.let { d ->
                    Calendar.getInstance().apply {
                        time = d
                        set(Calendar.HOUR_OF_DAY, hour)
                        set(Calendar.MINUTE, minute)
                        set(Calendar.SECOND, 0)
                        set(Calendar.MILLISECOND, 0)
                    }.timeInMillis
                }
            } catch (_: Exception) { null }
            if (triggerAt == null || date < today || triggerAt <= now) {
                // 已错过的一次性提醒直接清掉，不排到明天
                xiRemCancel(ctx, id)
                changed = true
                continue
            }
            out.put(o)
            if (gate.effectiveOn) xiRemScheduleAt(ctx, id, title, hour, minute, false, triggerAt)
            else xiRemCancel(ctx, id)
        } else {
            out.put(o)
            if (gate.effectiveOn) xiRemSchedule(ctx, id, title, hour, minute, true)
            else xiRemCancel(ctx, id)
        }
    }
    if (changed) xiRemWrite(ctx, out)
}

fun xiRemNotify(ctx: Context, title: String, id: String) {
    val nm = ctx.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
    if (Build.VERSION.SDK_INT >= 26) {
        // 渠道建好后改不了声音/震动：升一版渠道让新设置真生效，
        // 旧版删掉免得系统设置里堆一排同名渠道。
        for (old in listOf("xi-remind", "xi-remind-v2", "xi-remind-v3")) {
            try { nm.deleteNotificationChannel(old) } catch (_: Exception) {}
        }
        val ch = NotificationChannel("xi-remind-v4", "生活提醒", NotificationManager.IMPORTANCE_HIGH)
        val uri = Uri.parse("android.resource://${ctx.packageName}/raw/xi_remind")
        val attrs = android.media.AudioAttributes.Builder()
            .setUsage(android.media.AudioAttributes.USAGE_NOTIFICATION)
            .setContentType(android.media.AudioAttributes.CONTENT_TYPE_SONIFICATION)
            .build()
        ch.setSound(uri, attrs)
        ch.enableVibration(true)
        // 震动节奏拉长拉明显：默认一下太轻，口袋里根本感觉不到
        ch.vibrationPattern = longArrayOf(0, 400, 200, 400, 200, 600)
        ch.enableLights(true)
        ch.lightColor = 0xFF2F9BE8.toInt()
        ch.lockscreenVisibility = Notification.VISIBILITY_PUBLIC
        nm.createNotificationChannel(ch)
    }
    // 每条提醒一个稳定 id（同一条重复响只更新自己），且落在独立号段不撞新消息
    val notifyId = 600000 + (id.hashCode() and 0x3FFFF)
    val pi = PendingIntent.getActivity(
        ctx, notifyId, Intent(ctx, MainActivity::class.java),
        PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
    )
    val b = if (Build.VERSION.SDK_INT >= 26) Notification.Builder(ctx, "xi-remind-v4")
    else Notification.Builder(ctx)
    val n = b.setContentTitle(title).setContentText("到点了").setSmallIcon(R.drawable.ic_stat_tide_x)
        .setLargeIcon(android.graphics.drawable.Icon.createWithResource(ctx, R.drawable.ic_tide_x_foreground))
        .setColor(0xFF2F9BE8.toInt())
        // 闹钟类别+高优先级+锁屏可见：横幅弹出、不被当普通通知压下去
        .setCategory(Notification.CATEGORY_ALARM)
        .setVisibility(Notification.VISIBILITY_PUBLIC)
        .setPriority(Notification.PRIORITY_HIGH)
        .setVibrate(longArrayOf(0, 400, 200, 400, 200, 600))
        .setContentIntent(pi).setAutoCancel(true).build()
    try { nm.notify(notifyId, n) } catch (_: Exception) {}
}

class ReminderReceiver : BroadcastReceiver() {
    override fun onReceive(ctx: Context, intent: Intent) {
        if (intent.action == Intent.ACTION_BOOT_COMPLETED) {
            // 开机也过闸门：总开关关着就不排，一次性过期就清
            xiRemSyncAll(ctx)
            return
        }
        val id = intent.getStringExtra("id") ?: return
        val title = intent.getStringExtra("title") ?: "提醒"
        val hour = intent.getIntExtra("hour", 8)
        val minute = intent.getIntExtra("minute", 0)
        val repeat = intent.getBooleanExtra("repeat", true)
        val gate = xiRemGate(ctx)
        // 到点再查一遍真状态，防开关刚关、闹钟还没取消干净的竞态
        if (gate.effectiveOn && !xiRemInDnd(gate)) {
            xiRemNotify(ctx, title, id)
        }
        if (repeat) {
            // 免打扰只压这一次，每天提醒照常排明天；总开关关着则不再排，
            // 清单留着，重新打开时 xiRemSyncAll 会恢复。
            if (gate.effectiveOn) xiRemSchedule(ctx, id, title, hour, minute, true)
        } else {
            // 一次性提醒响过/被免打扰压过/错过都算完，从清单清掉，不次日再响
            xiRemRemove(ctx, id)
        }
    }
}

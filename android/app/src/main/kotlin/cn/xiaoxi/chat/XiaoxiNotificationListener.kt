package cn.xiaoxi.chat

import android.app.Notification
import android.service.notification.NotificationListenerService
import android.service.notification.StatusBarNotification

/// 通知摘要：只在用户打开开关并授权后记录最近通知的标题/摘要；
/// 验证码、银行/支付/短信/邮箱等敏感通知一律跳过，数据只在内存里。
class XiaoxiNotificationListener : NotificationListenerService() {
    override fun onNotificationPosted(sbn: StatusBarNotification?) {
        val s = sbn ?: return
        try {
            val pkg = s.packageName ?: return
            if (pkg == packageName) return
            val extras = s.notification?.extras ?: return
            val title = extras.getCharSequence(Notification.EXTRA_TITLE)?.toString() ?: ""
            val text = extras.getCharSequence(Notification.EXTRA_TEXT)?.toString() ?: ""
            if (title.isEmpty() && text.isEmpty()) return
            val label = try {
                val pm = packageManager
                pm.getApplicationLabel(pm.getApplicationInfo(pkg, 0)).toString()
            } catch (_: Exception) { pkg }
            if (isSensitive(label, title, text)) return
            val item = org.json.JSONObject()
            item.put("app", label)
            item.put("title", title.take(80))
            item.put("text", text.take(160))
            item.put("time", s.postTime)
            synchronized(lock) {
                latest.add(0, item)
                while (latest.size > 30) latest.removeAt(latest.size - 1)
            }
        } catch (_: Exception) {}
    }

    override fun onNotificationRemoved(sbn: StatusBarNotification?) {}

    companion object {
        private val lock = Any()
        private val latest = ArrayList<org.json.JSONObject>()

        fun recent(): String {
            synchronized(lock) {
                val arr = org.json.JSONArray()
                for (i in 0 until minOf(latest.size, 20)) arr.put(latest[i])
                return arr.toString()
            }
        }

        fun clear() {
            synchronized(lock) { latest.clear() }
        }

        private fun isSensitive(app: String, title: String, text: String): Boolean {
            val all = "$app $title $text"
            if (Regex("验证码|校验码|动态码|OTP|verification code", RegexOption.IGNORE_CASE).containsMatchIn(all)) return true
            val badApp = Regex("银行|支付|支付宝|云闪付|微信支付|钱包|密码|短信|信息|邮箱|医保|保险")
            return badApp.containsMatchIn(app)
        }
    }
}

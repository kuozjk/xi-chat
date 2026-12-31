package cn.xiaoxi.chat

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Intent
import android.os.Build
import android.os.Environment
import android.os.IBinder
import java.io.BufferedReader
import java.io.File
import java.io.FileOutputStream
import java.io.InputStreamReader

/**
 * 自带引擎（测试版，端口 3083）：首次从
 * /sdcard/Download/DSH-Go/xiaoxi-rootfs-arm64-v8a.tar.xz 解包到应用私有目录，
 * 之后用 proot 在应用里跑 DSH web。
 */
class EngineService : Service() {
    private var engine: Process? = null
    private var stopping = false
    private var running = false
    private var engineRestarts = 0
    private var safeMode = false
    private var lastStatus = ""
    private val port = 3083

    private fun failsFile() = File(filesDir, "engine-fails.txt")
    private fun readFails(): Int = try { failsFile().readText().trim().toInt() } catch (_: Exception) { 0 }
    private fun writeFails(n: Int) { try { failsFile().writeText(n.toString()) } catch (_: Exception) {} }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onCreate() {
        super.onCreate()
        makeChannel()
        startForeground(4242, buildNotification("正在准备运行环境…"))
        writeStatus("服务已启动，准备运行环境…")
        try {
            PhoneBridge.start(applicationContext)
        } catch (e: Exception) {
            log("phone bridge failed: " + e.message)
        }
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == "stop") {
            stopping = true
            try { engine?.destroy() } catch (_: Exception) {}
            writeStatus("已停止")
            stopForeground(STOP_FOREGROUND_REMOVE)
            stopSelf()
            return START_NOT_STICKY
        }
        if (!running) {
            running = true
            safeMode = readFails() >= 3
            if (safeMode) writeStatus("安全模式启动（连续失败后，不加载自定义补丁）…")
            else writeStatus("正在准备运行环境（第一次会久一点）…")
            Thread {
                try {
                    runEngine()
                } catch (e: Throwable) {
                    log(e.stackTraceToString())
                    setText("启动失败：" + (e.message ?: e.javaClass.simpleName))
                } finally {
                    running = false
                }
            }.start()
        } else if (lastStatus.isNotEmpty()) {
            // 服务已在跑、界面刚打开：把当前真实状态重新写一遍刷新时间，
            // 首次准备界面只认这次启动后的状态，不会被旧时间戳误判。
            writeStatus(lastStatus)
        }
        return START_STICKY
    }

    override fun onDestroy() {
        stopping = true
        try { engine?.destroy() } catch (_: Exception) {}
        super.onDestroy()
    }

    private fun makeChannel() {
        if (Build.VERSION.SDK_INT >= 26) {
            val ch = NotificationChannel("xi-engine", "XiCore 运行环境", NotificationManager.IMPORTANCE_LOW)
            getSystemService(NotificationManager::class.java).createNotificationChannel(ch)
        }
    }

    private fun buildNotification(text: String): Notification {
        val pi = PendingIntent.getActivity(
            this, 0, Intent(this, MainActivity::class.java),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
        val b = if (Build.VERSION.SDK_INT >= 26) Notification.Builder(this, "xi-engine")
        else Notification.Builder(this)
        return b.setContentTitle("XiCore")
            .setContentText(text)
            .setSmallIcon(R.drawable.ic_stat_tide_x)
            .setLargeIcon(android.graphics.drawable.Icon.createWithResource(this, R.drawable.ic_stat_tide_x))
            .setColor(0xFF2F9BE8.toInt())
            .setContentIntent(pi)
            .setOngoing(true)
            .build()
    }

    private fun writeStatus(text: String) {
        lastStatus = text
        try {
            File(filesDir, "engine-status.txt").writeText(text + "\n" + System.currentTimeMillis())
        } catch (_: Exception) {}
    }

    private fun setText(text: String) {
        writeStatus(text)
        try {
            getSystemService(NotificationManager::class.java).notify(4242, buildNotification(text))
        } catch (_: Exception) {}
    }

    /** busybox 靠命令行名字/applet 判定：在私有目录建个名为 busybox 的软链接指向 nativeLibraryDir 里的本体。 */
    private fun busyboxPath(): File {
        val lib = File(applicationInfo.nativeLibraryDir, "libxi_busybox.so")
        val link = File(filesDir, "busybox")
        try {
            if (lib.exists()) {
                try { java.nio.file.Files.deleteIfExists(link.toPath()) } catch (_: Exception) {}
                java.nio.file.Files.createSymbolicLink(link.toPath(), lib.toPath())
                return link
            }
        } catch (e: Exception) {
            log("symlink busybox failed: " + e.message)
        }
        try {
            if (!link.exists()) {
                assets.open("busybox").use { inp -> FileOutputStream(link).use { inp.copyTo(it) } }
                link.setExecutable(true)
            }
            return link
        } catch (_: Exception) {}
        return lib
    }

    // 日志缓冲+轮转：以前逐行 appendText 开关文件且无限增长，引擎刷日志时拖卡整机
    private val logBuf = StringBuilder()
    private var logLastFlush = 0L
    @Synchronized
    private fun log(line: String) {
        logBuf.append(line).append('\n')
        val now = System.currentTimeMillis()
        if (logBuf.length < 8192 && now - logLastFlush < 2000) return
        logLastFlush = now
        try {
            val f = File(filesDir, "engine.log")
            if (f.length() > 512 * 1024) {
                val tail = f.readText().takeLast(128 * 1024)
                f.writeText(tail)
            }
            f.appendText(logBuf.toString())
        } catch (_: Exception) {}
        logBuf.setLength(0)
    }

    private fun webToken(): String {
        val f = File(filesDir, "web_token.txt")
        return try {
            // 新装随机生成令牌（本机私有）；老数据里已有的令牌文件保持不变
            if (!f.exists()) f.writeText(java.util.UUID.randomUUID().toString().replace("-", ""))
            f.readText().trim()
        } catch (_: Exception) { "" }
    }

    private fun runEngine() {
        try {
            val rootfs = File(filesDir, "rootfs")
            // filesDir 里已有 rootfs（有完整数据）时：
            // 不再解包基础包/铺种子，直接复用，保住会话、记忆、人设和密钥。
            val oldData = File(rootfs, "root/.dsh/profiles/web").exists()
            val marker = File(rootfs, ".xi-rootfs-ok")
            if (!marker.exists() && !oldData) {
                setText("正在准备运行环境（第一次会久一点）…")
                rootfs.mkdirs()
                val cached = File(filesDir, "rootfs.tar.xz")
                val uriStr = getSharedPreferences("xi-engine", MODE_PRIVATE)
                    .getString("rootfs_uri", "") ?: ""
                if (!cached.exists() && uriStr.isNotEmpty()) {
                    setText("正在读取所选的环境包…")
                    try {
                        contentResolver.openInputStream(android.net.Uri.parse(uriStr))?.use { inp ->
                            FileOutputStream(cached).use { outp -> inp.copyTo(outp) }
                        }
                    } catch (e: Exception) {
                        log("copy uri failed: " + e.message)
                    }
                }
                // 不用 /sdcard 路径：Android 11+ 的存储沙箱下就算文件存在也读不了（Permission denied）。
                // 优先用 SAF 选过并复制到私有目录的包，没有再取 APK 内嵌的基础包。
                var tar: File? = if (cached.exists() && cached.length() > 0) cached else null
                if (tar == null) {
                    try {
                        setText("正在取包里带的运行环境…")
                        assets.open("runtime/xiaoxi-rootfs-arm64-v8a.tar.xz").use { inp ->
                            FileOutputStream(cached).use { outp -> inp.copyTo(outp) }
                        }
                        if (cached.length() > 0) tar = cached
                    } catch (e: Exception) {
                        log("bundled runtime missing: " + e.message)
                    }
                }
                if (tar == null) {
                    try { if (cached.exists() && cached.length() == 0L) cached.delete() } catch (_: Exception) {}
                    setText("启动失败：缺少运行环境包。请到 设置 → 引擎 → 选择运行环境包，或安装带完整运行环境的版本")
                    log("missing rootfs tar")
                    return
                }
                setText("正在解包运行环境（第一次会久一点）…")
                val busybox = busyboxPath()
                val extract = ProcessBuilder(
                    busybox.absolutePath, "tar", "-xJf", tar.absolutePath, "-C", rootfs.absolutePath
                ).redirectErrorStream(true)
                extract.environment()["LD_LIBRARY_PATH"] = applicationInfo.nativeLibraryDir
                val ep = extract.start()
                BufferedReader(InputStreamReader(ep.inputStream)).useLines { it.forEach { l -> log(l) } }
                val code = ep.waitFor()
                if (code != 0) {
                    // 坏包/半截包清掉并清掉所选包记录，避免反复解同一个坏包
                    try { tar.delete() } catch (_: Exception) {}
                    try {
                        getSharedPreferences("xi-engine", MODE_PRIVATE).edit()
                            .remove("rootfs_uri").apply()
                    } catch (_: Exception) {}
                    setText("解包失败（$code），坏包已清理：设置 → 引擎 → 重新选择运行环境包")
                    return
                }
                marker.createNewFile()
            }
            if (stopping) return
            // 基础环境包里没有 .dsh/workspace：第一次再铺一层小的种子环境（配置/插件/人设等）。
            val seedMarker = File(rootfs, ".xi-seed-ok")
            if (!seedMarker.exists() && !oldData) {
                setText("正在铺设运行环境（第一次会久一点）…")
                val busybox = busyboxPath()
                val seedFile = File(filesDir, "xi-seed.tar.xz")
                if (!seedFile.exists()) {
                    // 通用版默认只铺干净种子：任何人的个人数据/secrets 都不进包。
                    try {
                        assets.open("seed/xi-seed-clean.tar.xz").use { inp ->
                            FileOutputStream(seedFile).use { inp.copyTo(it) }
                        }
                    } catch (e: Exception) {
                        log("clean seed missing: " + e.message)
                        setText("启动失败：缺少干净的初始环境包，请安装完整版本或重新选择运行环境包")
                        return
                    }
                }
                val sp = ProcessBuilder(
                    busybox.absolutePath, "tar", "-xJf", seedFile.absolutePath, "-C", rootfs.absolutePath
                ).redirectErrorStream(true)
                sp.environment()["LD_LIBRARY_PATH"] = applicationInfo.nativeLibraryDir
                val sep = sp.start()
                BufferedReader(InputStreamReader(sep.inputStream)).useLines { it.forEach { l -> log(l) } }
                val scode = sep.waitFor()
                if (scode != 0) {
                    // 坏种子包清掉，避免每次启动都卡在同一个坏包上
                    try { seedFile.delete() } catch (_: Exception) {}
                    setText("环境铺设失败（$scode），坏包已清理，可重新打开应用再试")
                    return
                }
                seedMarker.createNewFile()
            }
            val pinDir = File(rootfs, "root/workspace/xiaoxi-gateway/data")
            val pinFile = File(pinDir, "pin.txt")
            if (!pinFile.exists()) {
                pinDir.mkdirs()
                pinFile.writeText((100000 + java.security.SecureRandom().nextInt(900000)).toString())
            }
            try {
                xiSecureConfigSet(this, "engine_pin", pinFile.readText().trim()); File(filesDir, "engine-pin.txt").delete()
            } catch (_: Exception) {}
            val patch = File(rootfs, "root/.xiaoxi-custom.patch.yml")
            if (!patch.exists()) patch.writeText("[]\n")
            // 自带运行环境里的网关插件可能是旧版：用 APK 里带的新版覆盖（带权限接口等）。
            val syncMarker = File(filesDir, "plugin-sync-v20")
            try {
                // 每次启动都把 APK 里最新的网关文件覆盖进 rootfs（文件很小），
                // 这样更新 App 后新接口立刻生效，不再依赖一次性标记。
                // 必须与 engine/xiaoxi-unify/lib 全部文件一致：漏一个被
                // routes.js/index.js 引用的文件（如 media-gen.js），整个
                // 网关插件加载失败，/api/login 不存在，界面会卡在
                // 「已就绪 · 连接确认」永远连不上。
                for (name in listOf("routes.js", "map.js", "approvals.js", "mood.js", "plugin-recovery.js", "media-gen.js", "auth.js", "config.js", "http.js", "store.js")) {
                    val dest = File(rootfs, "root/workspace/xiaoxi-unify/lib/$name")
                    dest.parentFile?.mkdirs()
                    assets.open("engine/xiaoxi-unify/lib/$name").use { inp ->
                        FileOutputStream(dest).use { outp -> inp.copyTo(outp) }
                    }
                }
                assets.open("engine/xiaoxi-unify/index.js").use { inp ->
                    FileOutputStream(File(rootfs, "root/workspace/xiaoxi-unify/index.js")).use { outp -> inp.copyTo(outp) }
                }
                if (!syncMarker.exists()) {
                    // 只在第一次同步时清掉旧的绑定，让网关自动绑到最近活跃的会话
                    try {
                        File(rootfs, "root/.dsh/xiaoxi-unify/state.json").delete()
                    } catch (_: Exception) {}
                    syncMarker.createNewFile()
                }
            } catch (e: Exception) {
                log("plugin sync failed: " + e.message)
            }
            // 插件崩溃恢复：装新插件后第一次启动就失败，下次隔离启动并恢复装前配置
            try {
                val recoveryDir = File(rootfs, "root/.dsh/plugin-recovery")
                val pending = File(recoveryDir, "pending.json")
                if (pending.exists() && readFails() >= 1) {
                    val text = pending.readText()
                    val id = Regex("\"id\"\\s*:\\s*\"(snap-[^\"]+)\"").find(text)?.groupValues?.get(1)
                    if (id != null) {
                        val snap = File(recoveryDir, id)
                        val profile = File(rootfs, "root/.dsh/profiles/web")
                        profile.mkdirs()
                        for (rel in listOf("package.json", "pnpm-lock.yaml", "pnpm-workspace.yaml", "cordis.yml", "cordis.patch.yml", ".npmrc")) {
                            val src = File(snap, rel)
                            val dest = File(profile, rel)
                            val existedBefore = !Regex("\"" + Regex.escape(rel) + "\"\\s*:\\s*false").containsMatchIn(text)
                            if (src.exists()) src.copyTo(dest, overwrite = true)
                            else if (!existedBefore && dest.exists()) dest.delete()
                        }
                        pending.renameTo(File(recoveryDir, "pending.rolled-back.json"))
                        safeMode = true
                        writeFails(0)
                        setText("安全模式：新插件导致崩溃，已禁用并回滚到装前状态")
                        log("plugin recovery rollback: $id")
                    }
                }
            } catch (e: Exception) {
                log("plugin recovery failed: " + e.message)
            }
            setText("正在启动本机引擎…")
            val proot = File(applicationInfo.nativeLibraryDir, "libtawcroot.so")
            val tmp = File(filesDir, "proot-tmp")
            tmp.mkdirs()
            val shm = File(rootfs, "var/lib/dsh-app/shm")
            shm.mkdirs()
            val empty = File(rootfs, "var/lib/dsh-app/empty")
            empty.mkdirs()
            val cmd = "cd /root && /bin/mkdir -p /run/sshd /var/empty /tmp && ([ -f /root/workspace/apk-share/serve.py ] && python3 /root/workspace/apk-share/serve.py >>/tmp/apk-share.log 2>&1 &) ; (/usr/bin/env LD_LIBRARY_PATH=/usr/lib/aarch64-linux-gnu:/usr/lib:/lib /usr/sbin/sshd -D -p 2222 -E /tmp/xi-sshd.log >/tmp/xi-sshd.out 2>&1 &) && (python3 /root/workspace/breeze-voice/server.py >/sdcard/Download/DSH-Go/xi-breeze.log 2>&1 &) && exec /usr/local/bin/dsh web " +
                "--patch /etc/dsh-app/dsh-web.patch.yml " +
                "--patch /opt/dsh-app/speech.patch.yml " +
                "--patch /opt/dsh-app/auth/auth.patch.yml " +
                "--patch /opt/dsh-app/search.patch.yml " +
                "--patch /opt/dsh-app/phone/phone.patch.yml " +
                (if (safeMode) "" else "--patch /root/.xiaoxi-custom.patch.yml ") +
                "--host 127.0.0.1 --port $port --no-open"
            val pb = ProcessBuilder(
                proot.absolutePath, "-s", "-r", rootfs.absolutePath,
                "-b", "/proc:/proc", "-b", "/dev:/dev", "-b", "/sys:/sys",
                "-b", "/system:/system", "-b", "/apex:/apex",
                "-b", "/storage/emulated/0:/sdcard", "-b", "/storage:/storage",
                "-b", shm.absolutePath + ":/dev/shm",
                "-b", empty.absolutePath + ":/sys/fs/selinux",
                "--", "/usr/bin/env", "-i",
                "HOME=/root", "USER=root", "LOGNAME=root", "SHELL=/bin/bash",
                "PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin",
                "LANG=C.UTF-8", "TERM=xterm", "TMPDIR=/tmp", "DSH_HOME=/root/.dsh",
                // 通用版不内置任何模型密钥：用户在应用内配置自己的账号/密钥
                "XIAOXI_WEB_TOKEN=" + webToken(),
                "/bin/sh", "-c", cmd
            ).redirectErrorStream(true)
            pb.environment()["LD_LIBRARY_PATH"] = applicationInfo.nativeLibraryDir
            pb.environment()["PROOT_TMP_DIR"] = tmp.absolutePath
            pb.environment()["PROOT_NO_SECCOMP"] = "1"
            val p = pb.start()
            engine = p
            setText("正在启动引擎，等待就绪…")
            Thread {
                var healthy = false
                val deadline = System.currentTimeMillis() + 120000
                while (System.currentTimeMillis() < deadline && !stopping) {
                    if (!p.isAlive) break
                    try {
                        // HTTP 探活：能回 HTTP（任何状态码）才算就绪，只探 TCP 不算
                        val conn = java.net.URL("http://127.0.0.1:$port/")
                            .openConnection() as java.net.HttpURLConnection
                        conn.connectTimeout = 2000
                        conn.readTimeout = 2000
                        conn.requestMethod = "GET"
                        conn.responseCode
                        conn.disconnect()
                        healthy = true
                    } catch (_: Exception) {}
                    if (healthy) break
                    try { Thread.sleep(2000) } catch (_: InterruptedException) { break }
                }
                if (healthy) {
                    writeFails(0)
                    try {
                        val pending = File(filesDir, "rootfs/root/.dsh/plugin-recovery/pending.json")
                        if (pending.exists() && !safeMode) pending.delete()
                    } catch (_: Exception) {}
                    engineRestarts = 0
                    setText(if (safeMode) "已就绪（安全模式）" else "已就绪")
                } else if (!stopping && p.isAlive) {
                    writeFails(readFails() + 1)
                    setText("引擎启动超时：两分钟还没响应，可在 设置 → 引擎 里重启")
                }
            }.start()
            BufferedReader(InputStreamReader(p.inputStream)).useLines { it.forEach { l -> log(l) } }
            val code = p.waitFor()
            if (!stopping) {
                val f = readFails() + 1
                writeFails(f)
                if (f >= 3) safeMode = true
            }
            if (!stopping && engineRestarts < 5) {
                engineRestarts++
                setText("引擎退出了（$code），马上重来（第 $engineRestarts 次）…")
                try { Thread.sleep(3000) } catch (_: InterruptedException) {}
                runEngine()
                return
            }
            if (!stopping) setText(if (readFails() >= 3) "引擎退出了（$code），连续失败，下次会用安全模式启动" else "引擎退出了（$code）")
        } catch (e: Exception) {
            log(e.stackTraceToString())
            setText("启动失败：" + e.message)
        } finally {
            running = false
        }
    }
}

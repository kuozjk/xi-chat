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
 * 之后用 proot 在应用里跑 DSH web。和旧汐 App 的 3082 共存。
 */
class EngineService : Service() {
    private var engine: Process? = null
    private var stopping = false
    private var running = false
    private var engineRestarts = 0
    private var safeMode = false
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
            val ch = NotificationChannel("xi-engine", "汐的运行环境", NotificationManager.IMPORTANCE_LOW)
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
        return b.setContentTitle("汐")
            .setContentText(text)
            .setSmallIcon(R.drawable.ic_launcher)
            .setContentIntent(pi)
            .setOngoing(true)
            .build()
    }

    private fun writeStatus(text: String) {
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

    private fun log(line: String) {
        try { File(filesDir, "engine.log").appendText(line + "\n") } catch (_: Exception) {}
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
            // 覆盖安装旧汐 App 时，filesDir 里已是旧引擎的 rootfs（有完整数据）：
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
                    setText("还没选运行环境包：设置 → 引擎 → 选择运行环境包")
                    log("missing rootfs tar")
                    return
                }
                val busybox = busyboxPath()
                val extract = ProcessBuilder(
                    busybox.absolutePath, "tar", "-xJf", tar.absolutePath, "-C", rootfs.absolutePath
                ).redirectErrorStream(true)
                extract.environment()["LD_LIBRARY_PATH"] = applicationInfo.nativeLibraryDir
                val ep = extract.start()
                BufferedReader(InputStreamReader(ep.inputStream)).useLines { it.forEach { l -> log(l) } }
                val code = ep.waitFor()
                if (code != 0) {
                    setText("解包失败（$code）")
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
                    val seedAsset = if (BuildConfig.DEBUG) "seed/xi-seed.tar.xz" else "seed/xi-seed-clean.tar.xz"
                    assets.open(seedAsset).use { inp ->
                        FileOutputStream(seedFile).use { inp.copyTo(it) }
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
                    setText("环境铺设失败（$scode）")
                    return
                }
                seedMarker.createNewFile()
            }
            val pinDir = File(rootfs, "root/workspace/xiaoxi-gateway/data")
            val pinFile = File(pinDir, "pin.txt")
            if (!pinFile.exists()) {
                pinDir.mkdirs()
                pinFile.writeText((100000 + java.util.Random().nextInt(900000)).toString())
            }
            try {
                File(filesDir, "engine-pin.txt").writeText(pinFile.readText().trim())
            } catch (_: Exception) {}
            val patch = File(rootfs, "root/.xiaoxi-custom.patch.yml")
            if (!patch.exists()) patch.writeText("[]\n")
            // 自带运行环境里的网关插件可能是旧版：用 APK 里带的新版覆盖（带权限接口等）。
            val syncMarker = File(filesDir, "plugin-sync-v20")
            try {
                // 每次启动都把 APK 里最新的网关文件覆盖进 rootfs（文件很小），
                // 这样更新 App 后新接口立刻生效，不再依赖一次性标记。
                for (name in listOf("routes.js", "map.js", "approvals.js", "mood.js")) {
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
            setText("正在启动汐…")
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
                "DEEPSEEK_API_KEY=", "XIAOXI_LLM_API_KEY=",
                "XIAOXI_WEB_TOKEN=" + webToken(),
                "/bin/sh", "-c", cmd
            ).redirectErrorStream(true)
            pb.environment()["LD_LIBRARY_PATH"] = applicationInfo.nativeLibraryDir
            pb.environment()["PROOT_TMP_DIR"] = tmp.absolutePath
            pb.environment()["PROOT_NO_SECCOMP"] = "1"
            val p = pb.start()
            engine = p
            Thread {
                var healthy = false
                val deadline = System.currentTimeMillis() + 120000
                while (System.currentTimeMillis() < deadline) {
                    if (p.isAlive) {
                        try {
                            java.net.Socket("127.0.0.1", port).use { healthy = true }
                        } catch (_: Exception) {}
                    }
                    if (healthy) break
                    try { Thread.sleep(2000) } catch (_: InterruptedException) { break }
                }
                if (healthy) writeFails(0)
            }.start()
            setText(if (safeMode) "汐已启动（安全模式，端口 $port）" else "汐已启动（端口 $port）")
            BufferedReader(InputStreamReader(p.inputStream)).useLines { it.forEach { l -> log(l) } }
            val code = p.waitFor()
            if (!stopping) {
                val f = readFails() + 1
                writeFails(f)
                if (f >= 3) safeMode = true
            }
            if (!stopping && engineRestarts < 5) {
                engineRestarts++
                setText("汐退出了（$code），马上重来（第 $engineRestarts 次）…")
                try { Thread.sleep(3000) } catch (_: InterruptedException) {}
                runEngine()
                return
            }
            if (!stopping) setText(if (readFails() >= 3) "汐退出了（$code），连续失败，下次会用安全模式启动" else "汐退出了（$code）")
        } catch (e: Exception) {
            log(e.stackTraceToString())
            setText("启动失败：" + e.message)
        } finally {
            running = false
        }
    }
}

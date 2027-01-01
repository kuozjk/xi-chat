package cn.xiaoxi.chat

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Intent
import android.os.Build
import android.os.IBinder
import java.io.BufferedReader
import java.io.File
import java.io.FileOutputStream
import java.io.InputStreamReader

/**
 * 自带引擎（端口 3083）：首次把运行环境包（用户选的或应用自带的）
 * 解包到应用私有目录，之后用 proot 在应用里只跑引擎本体。
 */
class EngineService : Service() {
    companion object {
        /**
         * 运行环境包版本：CI 换新 rootfs tar 时必须同步 +1，
         * 老用户下次启动才会走升级重解包（保数据），否则修复到不了老用户。
         * v1 = 旧版无版本标记（空标记文件/只有旧数据）。
         */
        const val ROOTFS_VERSION = 2

        /** 种子包版本：种子含用户配置（profiles 等），升级不整包覆盖，
         *  只记版本；应用代码更新靠每次启动的网关插件同步。 */
        const val SEED_VERSION = 2
    }

    private var engine: Process? = null
    @Volatile private var stopping = false
    @Volatile private var running = false

    /** 每次停止/启动 +1：旧线程醒来发现代次变了就不许再写状态/重启，
     *  避免停完立刻启动时旧线程把新状态覆盖掉。 */
    @Volatile private var generation = 0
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

    /** 停引擎进程：先礼后兵。挂死的进程不理 destroy()（SIGTERM），
     *  3 秒还没退就强杀，不然停止/重启在失败态是假的。 */
    private fun killEngine() {
        val p = engine ?: return
        engine = null
        try { p.destroy() } catch (_: Exception) {}
        Thread {
            try {
                if (Build.VERSION.SDK_INT >= 26) {
                    if (!p.waitFor(3, java.util.concurrent.TimeUnit.SECONDS)) {
                        try { p.destroyForcibly() } catch (_: Exception) {}
                    }
                } else {
                    Thread.sleep(3000)
                    try { p.destroy() } catch (_: Exception) {}
                }
            } catch (_: Exception) {}
        }.start()
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == "stop") {
            generation++
            stopping = true
            running = false
            killEngine()
            writeStatus("已停止")
            stopForeground(STOP_FOREGROUND_REMOVE)
            stopSelf()
            return START_NOT_STICKY
        }
        if (!running) {
            running = true
            stopping = false
            val gen = ++generation
            safeMode = readFails() >= 3
            if (safeMode) writeStatus("安全模式启动（连续失败后，不加载自定义补丁）…")
            else writeStatus("正在准备运行环境（第一次会久一点）…")
            Thread {
                try {
                    runEngine(gen)
                } catch (e: Throwable) {
                    log(e.stackTraceToString())
                    if (gen == generation) {
                        setText("启动失败：" + (e.message ?: e.javaClass.simpleName))
                    }
                } finally {
                    if (gen == generation) running = false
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
        generation++
        stopping = true
        running = false
        killEngine()
        super.onDestroy()
    }

    private fun makeChannel() {
        if (Build.VERSION.SDK_INT >= 26) {
            val nm = getSystemService(NotificationManager::class.java)
            // 旧渠道清掉，旧图标通知不残留（见 MainActivity 通知处说明）
            for (old in listOf("xi-engine", "xi-engine-v2")) {
                try { nm.deleteNotificationChannel(old) } catch (_: Exception) {}
            }
            val ch = NotificationChannel("xi-engine-v3", "XiCore 运行环境", NotificationManager.IMPORTANCE_LOW)
            nm.createNotificationChannel(ch)
        }
    }

    private fun buildNotification(text: String): Notification {
        val pi = PendingIntent.getActivity(
            this, 0, Intent(this, MainActivity::class.java),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
        val b = if (Build.VERSION.SDK_INT >= 26) Notification.Builder(this, "xi-engine-v3")
        else Notification.Builder(this)
        return b.setContentTitle("XiCore")
            .setContentText(text)
            .setSmallIcon(R.drawable.ic_stat_tide_x)
            .setLargeIcon(android.graphics.drawable.Icon.createWithResource(this, R.drawable.ic_tide_x_foreground))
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

    /** 标记文件里的版本号：文件在但内容空/读不出 = 旧版 v1；文件不在 = 0。 */
    private fun markerVersion(f: File): Int {
        if (!f.exists()) return 0
        return try {
            f.readText().trim().toIntOrNull() ?: 1
        } catch (_: Exception) {
            1
        }
    }

    /** 取运行环境包：bundledFirst 时先取 APK 内嵌包（升级要用新包，
     *  缓存里是旧包）；否则先用已选/已缓存的包（首次安装尊重用户选的）。
     *  forcePickUri 时只认用户刚选的包并覆盖缓存。取不到回 null。 */
    private fun obtainRootfsTar(bundledFirst: Boolean, forcePickUri: Boolean): File? {
        val cached = File(filesDir, "rootfs.tar.xz")
        val prefs = getSharedPreferences("xi-engine", MODE_PRIVATE)
        val uriStr = prefs.getString("rootfs_uri", "") ?: ""
        fun fromUri(): File? {
            if (uriStr.isEmpty()) return null
            return try {
                setText("正在读取所选的环境包…")
                val tmp = File(filesDir, "rootfs.tar.xz.tmp")
                contentResolver.openInputStream(android.net.Uri.parse(uriStr))?.use { inp ->
                    FileOutputStream(tmp).use { outp -> inp.copyTo(outp) }
                } ?: return null
                if (tmp.length() == 0L) {
                    tmp.delete()
                    return null
                }
                if (!tmp.renameTo(cached)) {
                    tmp.copyTo(cached, overwrite = true)
                    tmp.delete()
                }
                cached
            } catch (e: Exception) {
                log("copy uri failed: " + e.message)
                null
            }
        }
        fun fromBundled(): File? {
            return try {
                setText("正在取包里带的运行环境…")
                val tmp = File(filesDir, "rootfs.tar.xz.tmp")
                assets.open("runtime/xiaoxi-rootfs-arm64-v8a.tar.xz").use { inp ->
                    FileOutputStream(tmp).use { outp -> inp.copyTo(outp) }
                }
                if (tmp.length() == 0L) {
                    tmp.delete()
                    return null
                }
                if (!tmp.renameTo(cached)) {
                    tmp.copyTo(cached, overwrite = true)
                    tmp.delete()
                }
                cached
            } catch (e: Exception) {
                log("bundled runtime missing: " + e.message)
                null
            }
        }
        fun fromCache(): File? =
            if (cached.exists() && cached.length() > 0) cached else null
        lastTarFromBundled = false
        if (forcePickUri) return fromUri() ?: fromCache()
        if (bundledFirst) {
            val b = fromBundled()
            if (b != null) {
                lastTarFromBundled = true
                return b
            }
            return fromCache() ?: fromUri()
        }
        // 首次安装：用户明确选过的包优先，其次内嵌新包，最后旧缓存
        val u = fromUri()
        if (u != null) return u
        val b = fromBundled()
        if (b != null) {
            lastTarFromBundled = true
            return b
        }
        return fromCache()
    }

    /** 最近一次 obtainRootfsTar 的包是否来自 APK 内嵌（新版）：
     *  只有内嵌包/用户选包才有资格盖新版本戳，旧缓存重解包不能假升级。 */
    private var lastTarFromBundled = false

    private fun extractTar(tar: File, dest: File): Int {
        val busybox = busyboxPath()
        val extract = ProcessBuilder(
            busybox.absolutePath, "tar", "-xJf", tar.absolutePath, "-C", dest.absolutePath
        ).redirectErrorStream(true)
        extract.environment()["LD_LIBRARY_PATH"] = applicationInfo.nativeLibraryDir
        val ep = extract.start()
        BufferedReader(InputStreamReader(ep.inputStream)).useLines { it.forEach { l -> log(l) } }
        return ep.waitFor()
    }

    /** 重解包前保住用户配置：tar 覆盖解包不删额外文件，会话/记忆/工作区
     *  文件天然保留；但包里若带同名默认配置会盖掉用户的，这几份先备份、
     *  解完恢复。 */
    private val preservePaths = listOf(
        "root/.dsh/profiles/web/package.json",
        "root/.dsh/profiles/web/cordis.yml",
        "root/.dsh/profiles/web/cordis.patch.yml",
        "root/.dsh/profiles/web/pnpm-lock.yaml",
        "root/.dsh/profiles/web/pnpm-workspace.yaml",
        "root/.dsh/profiles/web/.npmrc",
        "root/.xiaoxi-custom.patch.yml",
        "root/workspace/xiaoxi-gateway/data/pin.txt"
    )

    private fun preserveUserConfig(rootfs: File): File {
        val dir = File(filesDir, "rootfs-preserve")
        try { dir.deleteRecursively() } catch (_: Exception) {}
        for (rel in preservePaths) {
            try {
                val src = File(rootfs, rel)
                if (src.exists()) {
                    val dst = File(dir, rel)
                    dst.parentFile?.mkdirs()
                    src.copyTo(dst, overwrite = true)
                }
            } catch (e: Exception) {
                log("preserve $rel failed: " + e.message)
            }
        }
        return dir
    }

    private fun restoreUserConfig(rootfs: File, dir: File) {
        for (rel in preservePaths) {
            try {
                val src = File(dir, rel)
                if (src.exists()) {
                    val dst = File(rootfs, rel)
                    dst.parentFile?.mkdirs()
                    src.copyTo(dst, overwrite = true)
                }
            } catch (e: Exception) {
                log("restore $rel failed: " + e.message)
            }
        }
    }

    /**
     * 运行环境就绪检查：首次解包 / 版本升级重解包 / 损坏自救重解包 /
     * 用户选包强制重装，四条路都保数据。回 false = 实在起不来，
     * 状态文案已写明原因和下一步。
     */
    private fun ensureRootfs(rootfs: File, oldData: Boolean): Boolean {
        val marker = File(rootfs, ".xi-rootfs-ok")
        val prefs = getSharedPreferences("xi-engine", MODE_PRIVATE)
        val pickPending = prefs.getBoolean("rootfs_pick_pending", false)
        val installed = when {
            marker.exists() -> markerVersion(marker)
            oldData -> 1
            else -> 0
        }
        // 关键文件不在 = 环境损坏（解包半截/被清过），要自救重解包
        val criticalOk = File(rootfs, "usr/local/bin/dsh").exists() &&
            File(rootfs, "bin/sh").exists()
        val fresh = installed == 0 && !oldData
        if (fresh && !pickPending) {
            setText("正在准备运行环境（第一次会久一点）…")
            rootfs.mkdirs()
            val tar = obtainRootfsTar(bundledFirst = false, forcePickUri = false)
            if (tar == null) {
                setText("启动失败：缺少运行环境包。请到 设置 → 引擎 → 选择运行环境包，或安装带完整运行环境的版本")
                log("missing rootfs tar")
                return false
            }
            setText("正在解包运行环境（第一次会久一点）…")
            val code = extractTar(tar, rootfs)
            if (code != 0) {
                // 坏包/半截包清掉并清掉所选包记录，避免反复解同一个坏包
                try { tar.delete() } catch (_: Exception) {}
                try { prefs.edit().remove("rootfs_uri").apply() } catch (_: Exception) {}
                setText("解包失败（$code），坏包已清理：设置 → 引擎 → 重新选择运行环境包")
                return false
            }
            // 版本戳同升级路径：内嵌包才盖新版，选包/旧缓存记 v1 并
            // deferred，本版本内不反复重解，下个版本再真升级。
            val stamp = if (lastTarFromBundled) ROOTFS_VERSION else 1
            try { marker.writeText(stamp.toString()) } catch (_: Exception) {}
            if (stamp < ROOTFS_VERSION) {
                try {
                    prefs.edit()
                        .putInt("rootfs_upgrade_deferred_version", ROOTFS_VERSION)
                        .apply()
                } catch (_: Exception) {}
            }
            return true
        }
        val corrupt = !criticalOk
        // 上次升级只能拿到旧缓存包时记了 deferred：本版本内不再反复
        // 重解旧包，下个 ROOTFS_VERSION 再试真升级。
        val needUpgrade = installed < ROOTFS_VERSION &&
            prefs.getInt("rootfs_upgrade_deferred_version", 0) != ROOTFS_VERSION
        if (!pickPending && !corrupt && !needUpgrade) return true
        // 纯升级失败过两次就先别反复折腾：旧环境还能跑，下个版本再试。
        // 损坏/用户选包不走这个跳过，必须修。
        val failsVersion = prefs.getInt("rootfs_upgrade_fails_version", 0)
        val upgradeFails =
            if (failsVersion == ROOTFS_VERSION) prefs.getInt("rootfs_upgrade_fails", 0) else 0
        if (needUpgrade && !corrupt && !pickPending && upgradeFails >= 2) {
            log("rootfs upgrade to v$ROOTFS_VERSION skipped after $upgradeFails fails, running v$installed")
            return true
        }
        setText(
            when {
                pickPending -> "正在装所选的运行环境（数据都保留）…"
                corrupt -> "运行环境损坏，正在修复（数据都保留）…"
                else -> "正在升级运行环境（数据都保留）…"
            }
        )
        rootfs.mkdirs()
        val tar = obtainRootfsTar(bundledFirst = true, forcePickUri = pickPending)
        if (tar == null) {
            if (corrupt || pickPending) {
                try { prefs.edit().putBoolean("rootfs_pick_pending", false).apply() } catch (_: Exception) {}
                setText("启动失败：缺少运行环境包。请到 设置 → 引擎 → 选择运行环境包，或安装带完整运行环境的版本")
                return false
            }
            // 只是升级没包：先用旧环境跑起来，不卡死在升级上
            log("rootfs upgrade deferred: no tar")
            return true
        }
        val preserved = preserveUserConfig(rootfs)
        val code = extractTar(tar, rootfs)
        restoreUserConfig(rootfs, preserved)
        if (code != 0) {
            if (corrupt || pickPending) {
                try { tar.delete() } catch (_: Exception) {}
                try {
                    prefs.edit().remove("rootfs_uri")
                        .putBoolean("rootfs_pick_pending", false).apply()
                } catch (_: Exception) {}
                setText("解包失败（$code），坏包已清理、数据已保留：设置 → 引擎 → 重新选择运行环境包")
                return false
            }
            try {
                prefs.edit()
                    .putInt("rootfs_upgrade_fails_version", ROOTFS_VERSION)
                    .putInt("rootfs_upgrade_fails", upgradeFails + 1)
                    .apply()
            } catch (_: Exception) {}
            log("rootfs upgrade extract failed ($code), running old rootfs")
            return true
        }
        // 版本戳只认内嵌新包/用户选包（选包版本无从核实，按当前版记；
        // ROOTFS_VERSION 再 +1 仍会触发升级）。旧缓存重解包只算修复，
        // 版本保持原样并记 deferred，不假装已升级。
        val stamp = if (pickPending || lastTarFromBundled) ROOTFS_VERSION
        else installed.coerceAtLeast(1)
        try { marker.writeText(stamp.toString()) } catch (_: Exception) {}
        try {
            val edit = prefs.edit().putBoolean("rootfs_pick_pending", false)
                .putInt("rootfs_upgrade_fails", 0)
            if (stamp < ROOTFS_VERSION) {
                edit.putInt("rootfs_upgrade_deferred_version", ROOTFS_VERSION)
            }
            edit.apply()
        } catch (_: Exception) {}
        log("rootfs ready: v$installed -> v$stamp (pick=$pickPending corrupt=$corrupt bundled=$lastTarFromBundled)")
        return true
    }

    private fun runEngine(gen: Int) {
        try {
            val rootfs = File(filesDir, "rootfs")
            // filesDir 里已有 rootfs（有完整数据）时复用数据，
            // 只在版本升级/损坏/用户选包时重解包且保数据（见 ensureRootfs）。
            val oldData = File(rootfs, "root/.dsh/profiles/web").exists()
            if (!ensureRootfs(rootfs, oldData)) return
            if (stopping || gen != generation) return
            // 基础环境包里没有 .dsh/workspace：第一次再铺一层小的种子环境（配置/插件/人设等）。
            val seedMarker = File(rootfs, ".xi-seed-ok")
            if (!seedMarker.exists() && !oldData) {
                setText("正在铺设运行环境（第一次会久一点）…")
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
                val scode = extractTar(seedFile, rootfs)
                if (scode != 0) {
                    // 坏种子包清掉，避免每次启动都卡在同一个坏包上
                    try { seedFile.delete() } catch (_: Exception) {}
                    setText("环境铺设失败（$scode），坏包已清理，可重新打开应用再试")
                    return
                }
                try { seedMarker.writeText(SEED_VERSION.toString()) } catch (_: Exception) {}
            } else if (!seedMarker.exists() && oldData) {
                // 老数据本来就有种子内容，只补版本标记，绝不整包覆盖用户配置
                try { seedMarker.writeText("1") } catch (_: Exception) {}
            }
            val pinDir = File(rootfs, "root/workspace/xiaoxi-gateway/data")
            val pinFile = File(pinDir, "pin.txt")
            if (!pinFile.exists()) {
                pinDir.mkdirs()
                pinFile.writeText((100000 + java.security.SecureRandom().nextInt(900000)).toString())
            }
            try {
                // 自动写入不许推倒重来：加密配置损坏时这里报错留日志，
                // PIN 还在 rootfs 的 pin.txt 里，不静默清钥匙。
                xiSecureConfigSet(this, "engine_pin", pinFile.readText().trim()); File(filesDir, "engine-pin.txt").delete()
            } catch (e: Exception) {
                log("secure config pin save failed: " + e.message)
            }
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
            // 只启动引擎本体：不带 SSH、文件分享、个人语音服务等个人残留
            val cmd = "cd /root && /bin/mkdir -p /tmp && exec /usr/local/bin/dsh web " +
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
                fun probe(timeoutMs: Int): Boolean = try {
                    // HTTP 探活：能回 HTTP（任何状态码）才算就绪，只探 TCP 不算
                    val conn = java.net.URL("http://127.0.0.1:$port/")
                        .openConnection() as java.net.HttpURLConnection
                    conn.connectTimeout = timeoutMs
                    conn.readTimeout = timeoutMs
                    conn.requestMethod = "GET"
                    conn.responseCode
                    conn.disconnect()
                    true
                } catch (_: Exception) {
                    false
                }
                var healthy = false
                val deadline = System.currentTimeMillis() + 120000
                while (System.currentTimeMillis() < deadline && !stopping && gen == generation) {
                    if (!p.isAlive) break
                    healthy = probe(2000)
                    if (healthy) break
                    try { Thread.sleep(2000) } catch (_: InterruptedException) { break }
                }
                if (healthy && gen == generation) {
                    writeFails(0)
                    try {
                        val pending = File(filesDir, "rootfs/root/.dsh/plugin-recovery/pending.json")
                        if (pending.exists() && !safeMode) pending.delete()
                    } catch (_: Exception) {}
                    engineRestarts = 0
                    setText(if (safeMode) "已就绪（安全模式）" else "已就绪")
                    // 就绪后持续看门狗：引擎挂死（进程活着但不回 HTTP）
                    // 以前没人管，界面一直显示已就绪、消息发不出去。
                    // 每 30 秒探一次，连续 3 次不回（约 90 秒）判定挂死，
                    // 强杀后由下面的退出重拉逻辑重启。探活是本机回环，
                    // 开销可忽略；忙请求偶尔慢一次不会误杀（要连错 3 次）。
                    var misses = 0
                    while (!stopping && gen == generation && p.isAlive) {
                        try { Thread.sleep(30000) } catch (_: InterruptedException) { break }
                        if (stopping || gen != generation || !p.isAlive) break
                        if (probe(5000)) {
                            misses = 0
                        } else {
                            misses++
                            log("engine watchdog miss $misses/3")
                            if (misses >= 3) {
                                log("engine hung, killing for restart")
                                setText("引擎没响应，正在重启…")
                                if (Build.VERSION.SDK_INT >= 26) {
                                    try { p.destroyForcibly() } catch (_: Exception) {}
                                } else {
                                    try { p.destroy() } catch (_: Exception) {}
                                }
                                break
                            }
                        }
                    }
                } else if (!stopping && gen == generation && p.isAlive) {
                    // 启动超时 = 挂死：强杀进程，退出重拉逻辑会重新拉起
                    // （含安全模式计数），不再只写一句文案把死进程留着。
                    log("engine start timeout, killing for restart")
                    setText("引擎启动超时，正在重启…")
                    if (Build.VERSION.SDK_INT >= 26) {
                        try { p.destroyForcibly() } catch (_: Exception) {}
                    } else {
                        try { p.destroy() } catch (_: Exception) {}
                    }
                }
            }.start()
            BufferedReader(InputStreamReader(p.inputStream)).useLines { it.forEach { l -> log(l) } }
            val code = p.waitFor()
            if (engine === p) engine = null
            if (!stopping && gen == generation) {
                val f = readFails() + 1
                writeFails(f)
                if (f >= 3) safeMode = true
            }
            if (!stopping && gen == generation && engineRestarts < 5) {
                engineRestarts++
                setText("引擎退出了（$code），马上重来（第 $engineRestarts 次）…")
                try { Thread.sleep(3000) } catch (_: InterruptedException) {}
                if (!stopping && gen == generation) runEngine(gen)
                return
            }
            if (!stopping && gen == generation) {
                setText(
                    if (readFails() >= 3) "启动失败：引擎连续退出（$code），下次会用安全模式启动，也可在 设置 → 引擎 里重启"
                    else "启动失败：引擎退出了（$code），可在 设置 → 引擎 里重启"
                )
            }
        } catch (e: Exception) {
            log(e.stackTraceToString())
            if (gen == generation) setText("启动失败：" + e.message)
        } finally {
            if (gen == generation) running = false
        }
    }
}

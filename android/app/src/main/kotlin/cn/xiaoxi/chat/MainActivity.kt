package cn.xiaoxi.chat

import android.Manifest
import android.content.pm.PackageManager
import android.os.Build
import android.media.AudioFormat
import android.media.AudioRecord
import android.media.MediaPlayer
import android.media.MediaRecorder
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.io.File

/** 文件选择器上限 30MB：文件要 base64 过 MethodChannel 进 Dart 内存，
 *  这是内存安全上限。Dart 侧发送前提示（chat_extras AttachmentSize）
 *  与这里统一 30MB 口径；App 内下载上限 8MB 是另一个环节。 */
internal const val XI_PICK_MAX_BYTES = 30L * 1024 * 1024

class MainActivity : FlutterActivity() {
    private var player: MediaPlayer? = null
    private var recorder: AudioRecord? = null
    private var recThread: Thread? = null
    private var recOut: ByteArrayOutputStream? = null
    private var recRunning = false
    private var pendingPermResult: MethodChannel.Result? = null
    // 手机自带语音识别兜底（引擎识别插件不在/没配自定义识别时用）
    private var speechRec: android.speech.SpeechRecognizer? = null
    private var pendingSpeechResult: MethodChannel.Result? = null
    private var speechPartial: String = ""
    private var speechDone = false
    private var pendingNotifyPermResult: MethodChannel.Result? = null
    private var tts: android.speech.tts.TextToSpeech? = null
    private var ttsReady = false
    // 播放/TTS 的完成回调：Future 在播完/出错/被停时才完成，不再一调就报成功
    private var pendingPlayResult: MethodChannel.Result? = null
    private var pendingTtsResult: MethodChannel.Result? = null
    private var pendingTtsText: String? = null
    private var pendingTtsRate: Float = 1.0f
    private var ttsSeq = 0
    // 没稳定身份的通知 id 每条递增（固定 id 会互相覆盖只剩最后一条）；
    // 带 dedupKey 的走稳定派生 id，同一条重复送达只原地更新。
    private var notifySeq = (System.currentTimeMillis() % 100000).toInt()

    // TTS 回调可能不在主线程，Result 必须回主线程完成
    private fun finishPlay(ok: Boolean) {
        val r = pendingPlayResult ?: return
        pendingPlayResult = null
        runOnUiThread { r.success(ok) }
    }

    private fun finishTts(ok: Boolean) {
        val r = pendingTtsResult ?: return
        pendingTtsResult = null
        pendingTtsText = null
        runOnUiThread { r.success(ok) }
    }

    /** 停掉一切朗读：音频播放 + 系统 TTS，未完成的回调按「主动停」收尾。 */
    private fun stopAllAudio() {
        try { player?.stop() } catch (_: Exception) {}
        try { player?.release() } catch (_: Exception) {}
        player = null
        finishPlay(true)
        try { tts?.stop() } catch (_: Exception) {}
        finishTts(true)
    }

    /** 真朗读：初始化失败/语言不支持/语速设置失败/speak 被拒都回 false。 */
    private fun speakNow(text: String, rate: Float): Boolean {
        val engine = tts ?: return false
        val lang = engine.setLanguage(java.util.Locale.SIMPLIFIED_CHINESE)
        if (lang == android.speech.tts.TextToSpeech.LANG_MISSING_DATA ||
            lang == android.speech.tts.TextToSpeech.LANG_NOT_SUPPORTED) return false
        if (engine.setSpeechRate(rate.coerceIn(0.5f, 2.0f)) ==
            android.speech.tts.TextToSpeech.ERROR) return false
        val id = "xi-${++ttsSeq}"
        val rc = engine.speak(text, android.speech.tts.TextToSpeech.QUEUE_FLUSH, null, id)
        return rc == android.speech.tts.TextToSpeech.SUCCESS
    }
    /** 应用图标转 96px PNG 字节给 Dart 显示；画不出来回 null，界面用占位图标。 */
    private fun xiDrawablePng(d: android.graphics.drawable.Drawable): ByteArray? {
        return try {
            val size = 96
            val bmp = android.graphics.Bitmap.createBitmap(
                size, size, android.graphics.Bitmap.Config.ARGB_8888)
            val canvas = android.graphics.Canvas(bmp)
            d.setBounds(0, 0, size, size)
            d.draw(canvas)
            val out = ByteArrayOutputStream()
            bmp.compress(android.graphics.Bitmap.CompressFormat.PNG, 100, out)
            bmp.recycle()
            out.toByteArray().takeIf { it.isNotEmpty() }
        } catch (_: Exception) {
            null
        }
    }

    private var pendingPickResult: MethodChannel.Result? = null
    // 拍照（系统相机委托）：等结果的回调 + 相机要写的临时文件
    private var pendingPhotoResult: MethodChannel.Result? = null
    private var pendingPhotoFile: File? = null
    private var pendingVerifyResult: MethodChannel.Result? = null
    private var pendingSaveResult: MethodChannel.Result? = null
    private var pendingSaveContent: String? = null
    private var pendingBytesResult: MethodChannel.Result? = null
    private var pendingBytesData: ByteArray? = null
    private val recLock = Object()
    private var pendingOpenChat = false

    override fun onCreate(savedInstanceState: android.os.Bundle?) {
        super.onCreate(savedInstanceState)
        if (intent?.action == "cn.xiaoxi.chat.OPEN_CHAT") pendingOpenChat = true
    }

    override fun onNewIntent(intent: android.content.Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        if (intent.action == "cn.xiaoxi.chat.OPEN_CHAT") pendingOpenChat = true
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: android.content.Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode == 7011) {
            // 拍照回来：照片在临时文件里（EXTRA_OUTPUT），不在 data 里。
            val r = pendingPhotoResult
            pendingPhotoResult = null
            val file = pendingPhotoFile
            pendingPhotoFile = null
            // 有些相机拍完也回 RESULT_CANCELED，但文件已经写好——
            // 文件里真有内容就按拍成算，不误报取消。
            if (file == null || !file.exists() || file.length() == 0L) {
                try { file?.delete() } catch (_: Exception) {}
                if (resultCode == RESULT_CANCELED) {
                    r?.success(null) // 用户取消：同选图口径，不抛错
                } else {
                    r?.error("photo_failed", "没拍成，再试一次，或者去相册选一张", null)
                }
                return
            }
            // 读文件+转 base64 放后台，和选图同一口径（30MB 上限）
            Thread {
                try {
                    if (file.length() > XI_PICK_MAX_BYTES) {
                        runOnUiThread {
                            r?.error("too_large", "文件超过 30MB，选个小一点的", null)
                        }
                        return@Thread
                    }
                    val bytes = file.inputStream().use { inp ->
                        val out = ByteArrayOutputStream()
                        val buf = ByteArray(64 * 1024)
                        var total = 0L
                        while (true) {
                            val n = inp.read(buf)
                            if (n < 0) break
                            total += n
                            if (total > XI_PICK_MAX_BYTES) {
                                runOnUiThread {
                                    r?.error("too_large", "文件超过 30MB，选个小一点的", null)
                                }
                                return@Thread
                            }
                            out.write(buf, 0, n)
                        }
                        out.toByteArray()
                    }
                    // mime 按文件头认，不硬写 jpeg（有的相机给 png/webp）
                    val mime = when {
                        bytes.size >= 3 &&
                            bytes[0] == 0xFF.toByte() && bytes[1] == 0xD8.toByte() ->
                            "image/jpeg"
                        bytes.size >= 4 &&
                            bytes[0] == 0x89.toByte() && bytes[1] == 0x50.toByte() ->
                            "image/png"
                        bytes.size >= 12 &&
                            String(bytes, 0, 4, Charsets.US_ASCII) == "RIFF" &&
                            String(bytes, 8, 4, Charsets.US_ASCII) == "WEBP" ->
                            "image/webp"
                        else -> "image/jpeg"
                    }
                    val payload = mapOf(
                        "name" to file.name,
                        "mime" to mime,
                        "size" to bytes.size,
                        "base64" to android.util.Base64.encodeToString(
                            bytes, android.util.Base64.NO_WRAP)
                    )
                    runOnUiThread { r?.success(payload) }
                } catch (e: Exception) {
                    runOnUiThread {
                        r?.error("photo_failed", "照片读不出来，再拍一次，或者去相册选一张", null)
                    }
                } finally {
                    // base64 已回 Dart，临时文件删掉，不在缓存里堆照片
                    try { file.delete() } catch (_: Exception) {}
                }
            }.start()
            return
        }
        if (requestCode == 7008) {
            val r = pendingBytesResult
            pendingBytesResult = null
            val bytes = pendingBytesData
            pendingBytesData = null
            val uri = data?.data
            if (resultCode != RESULT_OK || uri == null || bytes == null) {
                r?.success(false)
                return
            }
            Thread {
                try {
                    contentResolver.openOutputStream(uri)?.use { it.write(bytes) }
                    runOnUiThread { r?.success(true) }
                } catch (e: Exception) {
                    runOnUiThread { r?.error("save_failed", e.message, null) }
                }
            }.start()
            return
        }
        if (requestCode == 7007) {
            val r = pendingSaveResult
            pendingSaveResult = null
            val content = pendingSaveContent ?: ""
            pendingSaveContent = null
            val uri = data?.data
            if (resultCode != RESULT_OK || uri == null) {
                r?.success(false)
                return
            }
            Thread {
                try {
                    contentResolver.openOutputStream(uri)?.use { it.write(content.toByteArray(Charsets.UTF_8)) }
                    runOnUiThread { r?.success(true) }
                } catch (e: Exception) {
                    runOnUiThread { r?.error("save_failed", e.message, null) }
                }
            }.start()
            return
        }
        if (requestCode == 7010) {
            val r = pendingVerifyResult
            pendingVerifyResult = null
            r?.success(resultCode == RESULT_OK)
            return
        }
        if (requestCode == 7006) {
            val r = pendingPickResult
            pendingPickResult = null
            val uri = data?.data
            if (resultCode != RESULT_OK || uri == null) {
                r?.success(false)
                return
            }
            try {
                contentResolver.takePersistableUriPermission(
                    uri, android.content.Intent.FLAG_GRANT_READ_URI_PERMISSION
                )
            } catch (_: Exception) {}
            // 标记「用户刚选了包、待装」：引擎服务据此强制重解包
            // （保数据），以前 rootfs 已存在时选包根本不生效。
            getSharedPreferences("xi-engine", MODE_PRIVATE).edit()
                .putString("rootfs_uri", uri.toString())
                .putBoolean("rootfs_pick_pending", true).apply()
            val i = android.content.Intent(this, EngineService::class.java)
            if (Build.VERSION.SDK_INT >= 26) startForegroundService(i) else startService(i)
            r?.success(true)
            return
        }
        if (requestCode != 7005) return
        val r = pendingPickResult
        pendingPickResult = null
        val uri = data?.data
        if (resultCode != RESULT_OK || uri == null) {
            r?.success(null)
            return
        }
        // 读文件+转 base64 放后台：大文件在主线程会把界面冻住好几秒
        Thread {
            try {
                val mime = contentResolver.getType(uri) ?: "application/octet-stream"
                var name = "file"
                var declaredSize = -1L
                contentResolver.query(uri, null, null, null, null)?.use { c ->
                    if (c.moveToFirst()) {
                        val i = c.getColumnIndex(android.provider.OpenableColumns.DISPLAY_NAME)
                        if (i >= 0) c.getString(i)?.let { name = it }
                        val si = c.getColumnIndex(android.provider.OpenableColumns.SIZE)
                        if (si >= 0 && !c.isNull(si)) declaredSize = c.getLong(si)
                    }
                }
                // 先查大小再读：以前先把整个文件读进内存才判超限，
                // 选个几百 MB 的文件直接 OOM 且界面静默没反应。
                // 口径统一：选择器 30MB = 文件要 base64 过通道进 Dart
                // 内存的上限，Dart 侧发送前提示（chat_extras
                // AttachmentSize.pickerLimitBytes）也是 30MB，不再写 64MB；
                // App 内下载 8MB（xi_api）是下载到手机的另一个环节。
                if (declaredSize > XI_PICK_MAX_BYTES) {
                    runOnUiThread {
                        r?.error("too_large", "文件超过 30MB，选个小一点的", null)
                    }
                    return@Thread
                }
                // 有些来源不报大小或报假大小：流式读并在超限时立刻停，
                // 内存里最多留 30MB，不整文件吞进来。
                val bytes = contentResolver.openInputStream(uri)?.use { inp ->
                    val out = ByteArrayOutputStream()
                    val buf = ByteArray(64 * 1024)
                    var total = 0L
                    while (true) {
                        val n = inp.read(buf)
                        if (n < 0) break
                        total += n
                        if (total > XI_PICK_MAX_BYTES) {
                            runOnUiThread {
                                r?.error("too_large", "文件超过 30MB，选个小一点的", null)
                            }
                            return@Thread
                        }
                        out.write(buf, 0, n)
                    }
                    out.toByteArray()
                } ?: throw Exception("读不到这个文件")
                val payload = mapOf(
                    "name" to name,
                    "mime" to mime,
                    "size" to bytes.size,
                    "base64" to android.util.Base64.encodeToString(bytes, android.util.Base64.NO_WRAP)
                )
                runOnUiThread { r?.success(payload) }
            } catch (e: Exception) {
                runOnUiThread { r?.error("pick_failed", e.message, null) }
            }
        }.start()
    }

    private fun hasMic(): Boolean =
        checkSelfPermission(Manifest.permission.RECORD_AUDIO) == PackageManager.PERMISSION_GRANTED

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == 7009) {
            val ok = grantResults.isNotEmpty() &&
                grantResults[0] == PackageManager.PERMISSION_GRANTED
            val pending = pendingNotifyPermResult
            pendingNotifyPermResult = null
            pending?.success(ok)
        }
        if (requestCode == 7004) {
            val ok = grantResults.isNotEmpty() &&
                grantResults[0] == PackageManager.PERMISSION_GRANTED
            val pending = pendingPermResult
            pendingPermResult = null
            if (!ok) {
                pending?.success(false)
            } else {
                // 开录要等旧录音线程收尾，别堵主线程
                Thread {
                    val started = startRecording()
                    runOnUiThread { pending?.success(started) }
                }.start()
            }
        }
    }


    private fun finishSpeech(text: String?) {
        if (speechDone) return
        speechDone = true
        val r = pendingSpeechResult
        pendingSpeechResult = null
        try { speechRec?.destroy() } catch (_: Exception) {}
        speechRec = null
        runOnUiThread { r?.success(text) }
    }

    private fun startSpeech(lang: String): Boolean {
        if (!hasMic()) return false
        if (!android.speech.SpeechRecognizer.isRecognitionAvailable(this)) return false
        try { speechRec?.destroy() } catch (_: Exception) {}
        speechPartial = ""
        speechDone = false
        val rec = if (android.os.Build.VERSION.SDK_INT >= 31 &&
            android.speech.SpeechRecognizer.isOnDeviceRecognitionAvailable(this))
            android.speech.SpeechRecognizer.createOnDeviceSpeechRecognizer(this)
        else android.speech.SpeechRecognizer.createSpeechRecognizer(this)
        speechRec = rec
        rec.setRecognitionListener(object : android.speech.RecognitionListener {
            override fun onReadyForSpeech(params: android.os.Bundle?) {}
            override fun onBeginningOfSpeech() {}
            override fun onRmsChanged(rmsdB: Float) {}
            override fun onBufferReceived(buffer: ByteArray?) {}
            override fun onEndOfSpeech() {}
            override fun onError(error: Int) {
                // 停录后常见的 NO_MATCH/SPEECH_TIMEOUT：有部分结果就用它
                finishSpeech(speechPartial.ifBlank { null })
            }
            override fun onResults(results: android.os.Bundle?) {
                val list = results?.getStringArrayList(
                    android.speech.SpeechRecognizer.RESULTS_RECOGNITION)
                finishSpeech(list?.firstOrNull()?.ifBlank { null } ?: speechPartial.ifBlank { null })
            }
            override fun onPartialResults(partialResults: android.os.Bundle?) {
                val list = partialResults?.getStringArrayList(
                    android.speech.SpeechRecognizer.RESULTS_RECOGNITION)
                val t = list?.firstOrNull()
                if (!t.isNullOrBlank()) speechPartial = t
            }
            override fun onEvent(eventType: Int, params: android.os.Bundle?) {}
        })
        val intent = android.content.Intent(android.speech.RecognizerIntent.ACTION_RECOGNIZE_SPEECH).apply {
            putExtra(android.speech.RecognizerIntent.EXTRA_LANGUAGE_MODEL,
                android.speech.RecognizerIntent.LANGUAGE_MODEL_FREE_FORM)
            putExtra(android.speech.RecognizerIntent.EXTRA_LANGUAGE, lang.ifBlank { "zh-CN" })
            putExtra(android.speech.RecognizerIntent.EXTRA_PARTIAL_RESULTS, true)
            putExtra(android.speech.RecognizerIntent.EXTRA_MAX_RESULTS, 1)
        }
        return try {
            rec.startListening(intent)
            true
        } catch (_: Exception) {
            try { rec.destroy() } catch (_: Exception) {}
            speechRec = null
            false
        }
    }

    private fun wavHeader(dataLen: Int): ByteArray {
        val h = ByteArray(44)
        fun str(off: Int, s: String) { for (i in s.indices) h[off + i] = s[i].code.toByte() }
        fun i32(off: Int, v: Int) {
            h[off] = v.toByte(); h[off + 1] = (v shr 8).toByte()
            h[off + 2] = (v shr 16).toByte(); h[off + 3] = (v shr 24).toByte()
        }
        fun i16(off: Int, v: Int) { h[off] = v.toByte(); h[off + 1] = (v shr 8).toByte() }
        str(0, "RIFF"); i32(4, 36 + dataLen); str(8, "WAVE"); str(12, "fmt ")
        i32(16, 16); i16(20, 1); i16(22, 1); i32(24, 16000); i32(28, 32000)
        i16(32, 2); i16(34, 16); str(36, "data"); i32(40, dataLen)
        return h
    }

    private fun startRecording(): Boolean {
        stopRecording()
        val minBuf = AudioRecord.getMinBufferSize(
            16000, AudioFormat.CHANNEL_IN_MONO, AudioFormat.ENCODING_PCM_16BIT
        )
        val bufSize = maxOf(minBuf * 2, 8192)
        val rec = AudioRecord(
            MediaRecorder.AudioSource.MIC, 16000,
            AudioFormat.CHANNEL_IN_MONO, AudioFormat.ENCODING_PCM_16BIT, bufSize
        )
        if (rec.state != AudioRecord.STATE_INITIALIZED) {
            rec.release()
            return false
        }
        val out = ByteArrayOutputStream()
        rec.startRecording()
        recorder = rec
        recOut = out
        recRunning = true
        recThread = Thread {
            val buf = ShortArray(bufSize / 2)
            while (recRunning) {
                val n = rec.read(buf, 0, buf.size)
                if (n > 0) {
                    val b = java.nio.ByteBuffer.allocate(n * 2)
                        .order(java.nio.ByteOrder.LITTLE_ENDIAN)
                    for (i in 0 until n) b.putShort(buf[i])
                    synchronized(recLock) { out.write(b.array()) }
                }
            }
        }.also { it.start() }
        return true
    }

    private fun stopRecording(): String? {
        val out: ByteArrayOutputStream
        synchronized(recLock) {
            recRunning = false
            val rec = recorder ?: return null
            recorder = null
            try { rec.stop() } catch (_: Exception) {}
            rec.release()
            out = recOut ?: return null
            recOut = null
        }
        try { recThread?.join(500) } catch (_: Exception) {}
        recThread = null
        val pcm = out.toByteArray()
        if (pcm.isEmpty()) return null
        val file = File(cacheDir, "xi_rec.wav")
        file.outputStream().use { fos ->
            fos.write(wavHeader(pcm.size))
            fos.write(pcm)
        }
        return file.absolutePath
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        XiWebViewPlugin.register(flutterEngine)
        XiVideoViewPlugin.register(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "xi/audio")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "play" -> {
                        val url = call.argument<String>("url")
                        val cookie = call.argument<String>("cookie")
                        val rate = (call.argument<Double>("rate") ?: 1.0).toFloat().coerceIn(0.5f, 2.0f)
                        if (url.isNullOrEmpty()) {
                            result.success(false)
                            return@setMethodCallHandler
                        }
                        // 新播放顶掉旧的：旧回调先收尾，旧播放器真停
                        stopAllAudio()
                        try {
                            val mp = MediaPlayer()
                            if (!cookie.isNullOrEmpty()) {
                                mp.setDataSource(
                                    applicationContext,
                                    android.net.Uri.parse(url),
                                    mapOf("Cookie" to cookie)
                                )
                            } else {
                                mp.setDataSource(url)
                            }
                            mp.setOnPreparedListener {
                                try {
                                    if (rate != 1.0f) {
                                        it.playbackParams = it.playbackParams.setSpeed(rate)
                                    }
                                } catch (_: Exception) {}
                                it.start()
                            }
                            mp.setOnCompletionListener {
                                it.release()
                                if (player === it) player = null
                                finishPlay(true)
                            }
                            mp.setOnErrorListener { it2, _, _ ->
                                it2.release()
                                if (player === it2) player = null
                                finishPlay(false)
                                true
                            }
                            player = mp
                            pendingPlayResult = result
                            mp.prepareAsync()
                        } catch (e: Exception) {
                            player = null
                            result.success(false)
                        }
                    }
                    "stop" -> {
                        stopAllAudio()
                        result.success(true)
                    }
                    "deviceTimeZone" -> {
                        result.success(java.util.TimeZone.getDefault().id)
                    }
                    "startRecord" -> {
                        if (hasMic()) {
                            Thread {
                                val started = startRecording()
                                runOnUiThread { result.success(started) }
                            }.start()
                        } else {
                            pendingPermResult = result
                            requestPermissions(arrayOf(Manifest.permission.RECORD_AUDIO), 7004)
                        }
                    }
                    // 停录要等录音线程+写 wav 文件，放后台，松手不冻界面
                    "stopRecord" -> Thread {
                        val path = stopRecording()
                        runOnUiThread { result.success(path) }
                    }.start()
                    "speechAvailable" -> {
                        result.success(hasMic() &&
                            android.speech.SpeechRecognizer.isRecognitionAvailable(this))
                    }
                    "startSpeech" -> {
                        val lang = call.argument<String>("lang") ?: "zh-CN"
                        runOnUiThread { result.success(startSpeech(lang)) }
                    }
                    "stopSpeech" -> {
                        // 松手：停听，等最终结果回；8 秒没回就用部分结果收尾
                        val rec = speechRec
                        if (rec == null || speechDone) {
                            result.success(speechPartial.ifBlank { null })
                        } else {
                            pendingSpeechResult = result
                            try { rec.stopListening() } catch (_: Exception) {
                                finishSpeech(speechPartial.ifBlank { null })
                            }
                            android.os.Handler(android.os.Looper.getMainLooper()).postDelayed({
                                finishSpeech(speechPartial.ifBlank { null })
                            }, 8000)
                        }
                    }
                    "speechPartial" -> result.success(speechPartial)
                    "downloadSpeechModel" -> {
                        var ok = false
                        if (android.os.Build.VERSION.SDK_INT >= 31) {
                            try {
                                val rec = android.speech.SpeechRecognizer.createOnDeviceSpeechRecognizer(this)
                                val intent = android.content.Intent(android.speech.RecognizerIntent.ACTION_RECOGNIZE_SPEECH).apply {
                                    putExtra(android.speech.RecognizerIntent.EXTRA_LANGUAGE, "zh-CN")
                                }
                                rec.triggerModelDownload(intent)
                                ok = true
                            } catch (_: Exception) {}
                        }
                        result.success(ok)
                    }
                    "overlayAllowed" -> result.success(
                        android.os.Build.VERSION.SDK_INT < 23 || android.provider.Settings.canDrawOverlays(this))
                    "requestOverlay" -> {
                        if (android.os.Build.VERSION.SDK_INT >= 23 && !android.provider.Settings.canDrawOverlays(this)) {
                            startActivity(android.content.Intent(
                                android.provider.Settings.ACTION_MANAGE_OVERLAY_PERMISSION,
                                android.net.Uri.parse("package:$packageName")))
                        }
                        result.success(true)
                    }
                    "cancelSpeech" -> {
                        try { speechRec?.cancel() } catch (_: Exception) {}
                        finishSpeech(null)
                        result.success(true)
                    }
                    "setSpeaker" -> {
                        val on = call.argument<Boolean>("on") ?: false
                        try {
                            val am = getSystemService(android.media.AudioManager::class.java)
                            if (on) {
                                am.mode = android.media.AudioManager.MODE_IN_COMMUNICATION
                                am.isSpeakerphoneOn = true
                            } else {
                                am.isSpeakerphoneOn = false
                                am.mode = android.media.AudioManager.MODE_NORMAL
                            }
                        } catch (_: Exception) {
                        }
                        result.success(true)
                    }
                    "ttsSpeak" -> {
                        val text = call.argument<String>("text") ?: ""
                        val rate = (call.argument<Double>("rate") ?: 1.0).toFloat()
                        if (text.isBlank()) {
                            result.success(false)
                            return@setMethodCallHandler
                        }
                        // 顶掉上一句：旧回调收尾，不悬空
                        finishTts(true)
                        pendingTtsResult = result
                        if (tts == null) {
                            ttsReady = false
                            pendingTtsText = text
                            pendingTtsRate = rate
                            tts = android.speech.tts.TextToSpeech(this) { status ->
                                ttsReady = status == android.speech.tts.TextToSpeech.SUCCESS
                                if (!ttsReady) {
                                    // 初始化失败如实报失败，并清掉以便下次重试
                                    tts?.shutdown()
                                    tts = null
                                    finishTts(false)
                                } else {
                                    tts?.setOnUtteranceProgressListener(
                                        object : android.speech.tts.UtteranceProgressListener() {
                                            override fun onStart(id: String?) {}
                                            override fun onDone(id: String?) = finishTts(true)
                                            @Deprecated("deprecated")
                                            override fun onError(id: String?) = finishTts(false)
                                            override fun onError(id: String?, code: Int) = finishTts(false)
                                            override fun onStop(id: String?, interrupted: Boolean) = finishTts(true)
                                        })
                                    val t = pendingTtsText
                                    pendingTtsText = null
                                    if (t != null && !speakNow(t, pendingTtsRate)) finishTts(false)
                                }
                            }
                        } else if (ttsReady) {
                            if (!speakNow(text, rate)) finishTts(false)
                        } else {
                            // 还在初始化：排队等回调，初始化失败会回 false
                            pendingTtsText = text
                            pendingTtsRate = rate
                        }
                    }
                    "ttsStop" -> {
                        try { tts?.stop() } catch (_: Exception) {}
                        finishTts(true)
                        result.success(true)
                    }
                    "takePhoto" -> {
                        // 调系统相机拍一张（契约见 lib/chat/camera_capture.dart）。
                        // 委托系统相机不需要 CAMERA 权限，也不申请：
                        // 清单里一旦声明 CAMERA 又没授权，系统反而会拦
                        // 这个 intent。被系统/权限拦下时回 camera_denied，
                        // Dart 侧给「去相册选一张」的退路。
                        if (pendingPhotoResult != null) {
                            result.error("busy", "正在拍照，等一下", null)
                            return@setMethodCallHandler
                        }
                        val intent = android.content.Intent(
                            android.provider.MediaStore.ACTION_IMAGE_CAPTURE)
                        // 清单 queries 已声明 IMAGE_CAPTURE，Android 11+
                        // 才看得见相机应用；看不见就如实报没相机，
                        // 不硬发 intent 让系统弹个空选择框。
                        if (intent.resolveActivity(packageManager) == null) {
                            result.error(
                                "no_camera", "这台手机没找到相机应用。可以去相册选一张", null)
                            return@setMethodCallHandler
                        }
                        try {
                            val dir = File(cacheDir, "camera")
                            if (!dir.exists()) dir.mkdirs()
                            val file = File(
                                dir, "photo_${System.currentTimeMillis()}.jpg")
                            val uri = androidx.core.content.FileProvider.getUriForFile(
                                this, "$packageName.fileprovider", file)
                            intent.putExtra(
                                android.provider.MediaStore.EXTRA_OUTPUT, uri)
                            // 给相机应用临时写这个文件的权限；ClipData
                            // 是给部分机型选择器转发的授权兜底。
                            intent.addFlags(
                                android.content.Intent.FLAG_GRANT_WRITE_URI_PERMISSION or
                                    android.content.Intent.FLAG_GRANT_READ_URI_PERMISSION)
                            intent.clipData = android.content.ClipData.newUri(
                                contentResolver, "photo", uri)
                            pendingPhotoResult = result
                            pendingPhotoFile = file
                            startActivityForResult(intent, 7011)
                        } catch (e: android.content.ActivityNotFoundException) {
                            pendingPhotoResult = null
                            pendingPhotoFile = null
                            result.error(
                                "no_camera", "这台手机没找到相机应用。可以去相册选一张", null)
                        } catch (e: SecurityException) {
                            pendingPhotoResult = null
                            pendingPhotoFile = null
                            result.error(
                                "camera_denied",
                                "相机没打开，可能是被系统拦了。可以去相册选一张", null)
                        } catch (e: Exception) {
                            pendingPhotoResult = null
                            pendingPhotoFile = null
                            result.error(
                                "photo_failed", "没拍成，再试一次，或者去相册选一张", null)
                        }
                    }
                    "pickFile" -> {
                        if (pendingPickResult != null) {
                            result.error("busy", "正在选", null)
                            return@setMethodCallHandler
                        }
                        val kind = call.argument<String>("kind") ?: "file"
                        val intent = android.content.Intent(android.content.Intent.ACTION_GET_CONTENT).apply {
                            addCategory(android.content.Intent.CATEGORY_OPENABLE)
                            type = when (kind) { "image" -> "image/*"; "video" -> "video/*"; "audio" -> "audio/*"; else -> "*/*" }
                        }
                        pendingPickResult = result
                        try {
                            startActivityForResult(android.content.Intent.createChooser(intent, "选一个"), 7005)
                        } catch (e: Exception) {
                            pendingPickResult = null
                            result.error("pick_failed", e.message, null)
                        }
                    }
                    "stopEngine" -> {
                        try {
                            val i = android.content.Intent(this, EngineService::class.java).setAction("stop")
                            startService(i)
                            result.success(true)
                        } catch (e: Exception) {
                            result.error("stop_failed", e.message, null)
                        }
                    }
                    "restartEngine" -> {
                        try {
                            val i = android.content.Intent(this, EngineService::class.java).setAction("stop")
                            startService(i)
                            // 等旧进程真退（挂死时强杀要 3 秒）再拉新的，
                            // 不然新旧抢 3083 端口、新引擎误报退出计数
                            android.os.Handler(android.os.Looper.getMainLooper()).postDelayed({
                                try {
                                    val j = android.content.Intent(this, EngineService::class.java)
                                    if (Build.VERSION.SDK_INT >= 26) startForegroundService(j) else startService(j)
                                } catch (_: Exception) {}
                            }, 3400)
                            result.success(true)
                        } catch (e: Exception) {
                            result.error("restart_failed", e.message, null)
                        }
                    }
                    "startOwnEngine" -> {
                        val i = android.content.Intent(this, EngineService::class.java)
                        if (Build.VERSION.SDK_INT >= 26) startForegroundService(i) else startService(i)
                        result.success(true)
                    }
                    "saveBytes" -> {
                        if (pendingBytesResult != null) {
                            result.error("busy", "正在保存", null)
                            return@setMethodCallHandler
                        }
                        val name = call.argument<String>("name") ?: "file"
                        val mime = call.argument<String>("mime") ?: "application/octet-stream"
                        val b64 = call.argument<String>("base64") ?: ""
                        val bytes = try {
                            android.util.Base64.decode(b64, android.util.Base64.DEFAULT)
                        } catch (e: Exception) {
                            result.error("bad_data", "数据不对", null)
                            return@setMethodCallHandler
                        }
                        pendingBytesResult = result
                        pendingBytesData = bytes
                        val intent = android.content.Intent(android.content.Intent.ACTION_CREATE_DOCUMENT).apply {
                            addCategory(android.content.Intent.CATEGORY_OPENABLE)
                            type = mime
                            putExtra(android.content.Intent.EXTRA_TITLE, name)
                        }
                        try {
                            startActivityForResult(intent, 7008)
                        } catch (e: Exception) {
                            pendingBytesResult = null
                            pendingBytesData = null
                            result.error("save_failed", e.message, null)
                        }
                    }
                    "checkNotifyPermission" -> {
                        result.success(
                            Build.VERSION.SDK_INT < 33 ||
                                checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) == PackageManager.PERMISSION_GRANTED
                        )
                    }
                    "requestNotifyPermission" -> {
                        if (Build.VERSION.SDK_INT < 33 ||
                            checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) == PackageManager.PERMISSION_GRANTED
                        ) {
                            result.success(true)
                        } else {
                            pendingNotifyPermResult = result
                            requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), 7009)
                        }
                    }
                    "notify" -> {
                        val title = call.argument<String>("title") ?: "汐"
                        val text = call.argument<String>("text") ?: ""
                        if (text.isEmpty()) {
                            result.success(false)
                            return@setMethodCallHandler
                        }
                        if (Build.VERSION.SDK_INT >= 33 &&
                            checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED
                        ) {
                            result.success(false)
                            return@setMethodCallHandler
                        }
                        try {
                            val nm = getSystemService(android.app.NotificationManager::class.java)
                            val kind = call.argument<String>("channel") ?: "msg"
                            val isAlert = kind == "alert" || kind == "remind"
                            val chanId = when (kind) {
                                "alert" -> "xi-alert-v3"
                                "remind" -> "xi-remind-v3"
                                else -> "xi-msg-v3"
                            }
                            val chanName = when (kind) {
                                "alert" -> "需要你点头"
                                "remind" -> "生活提醒"
                                else -> "新消息"
                            }
                            val soundRes = when (kind) {
                                "alert" -> "xi_approval"
                                "remind" -> "xi_remind"
                                else -> "xi_msg"
                            }
                            if (Build.VERSION.SDK_INT >= 26) {
                                // 图标换潮汐X后升渠道版本并删旧渠道：
                                // 旧通知（水滴图标）随旧渠道一起清掉，不用重装刷新。
                                for (old in listOf("xi-msg", "xi-msg-v2", "xi-alert", "xi-alert-v2", "xi-remind", "xi-remind-v2")) {
                                    try { nm.deleteNotificationChannel(old) } catch (_: Exception) {}
                                }
                                val ch = android.app.NotificationChannel(
                                    chanId, chanName, android.app.NotificationManager.IMPORTANCE_HIGH)
                                val soundUri = android.net.Uri.parse("android.resource://$packageName/raw/$soundRes")
                                val attrs = android.media.AudioAttributes.Builder()
                                    .setUsage(android.media.AudioAttributes.USAGE_NOTIFICATION)
                                    .setContentType(android.media.AudioAttributes.CONTENT_TYPE_SONIFICATION)
                                    .build()
                                ch.setSound(soundUri, attrs)
                                ch.enableVibration(true)
                                nm.createNotificationChannel(ch)
                            }
                            val openIntent = android.content.Intent(this, MainActivity::class.java).apply {
                                action = "cn.xiaoxi.chat.OPEN_CHAT"
                                addFlags(android.content.Intent.FLAG_ACTIVITY_SINGLE_TOP)
                            }
                            // 有稳定身份（消息/审批 id）的通知 id 由它派生：
                            // 同一条重复送达只原地更新同一条，不再每条
                            // 换新 id 在通知栏叠好几条。没身份的才递增。
                            val dedupKey = call.argument<String>("dedupKey")?.takeIf { it.isNotEmpty() }
                            val notifyId = if (dedupKey != null)
                                200000 + (dedupKey.hashCode() and 0x3FFFF)
                            else 100000 + (++notifySeq)
                            val pi = android.app.PendingIntent.getActivity(
                                this, notifyId, openIntent,
                                android.app.PendingIntent.FLAG_UPDATE_CURRENT or android.app.PendingIntent.FLAG_IMMUTABLE
                            )
                            val b = if (Build.VERSION.SDK_INT >= 26)
                                android.app.Notification.Builder(this, chanId)
                            else android.app.Notification.Builder(this)
                            val n = b.setContentTitle(title).setContentText(text)
                                .setSmallIcon(R.drawable.ic_stat_tide_x)
                                .setLargeIcon(android.graphics.drawable.Icon.createWithResource(this, R.drawable.ic_tide_x_foreground))
                                .setColor(0xFF2F9BE8.toInt()).setContentIntent(pi)
                                // 同 id 原地更新时不再响第二遍
                                .setOnlyAlertOnce(dedupKey != null)
                                .setAutoCancel(true).build()
                            nm.notify(notifyId, n)
                            result.success(true)
                        } catch (e: Exception) {
                            result.error("notify_failed", e.message, null)
                        }
                    }
                    "openUrl" -> {
                        try {
                            val u = call.argument<String>("url") ?: ""
                            if (u.isEmpty()) {
                                result.success(false)
                            } else {
                                startActivity(android.content.Intent(
                                    android.content.Intent.ACTION_VIEW, android.net.Uri.parse(u)
                                ))
                                result.success(true)
                            }
                        } catch (e: Exception) {
                            result.error("open_failed", e.message, null)
                        }
                    }
                    "getDataDir" -> result.success(filesDir.absolutePath)
                    "installApk" -> {
                        val path = call.argument<String>("path") ?: ""
                        if (path.isEmpty()) {
                            result.success(false)
                            return@setMethodCallHandler
                        }
                        try {
                            val f = java.io.File(path)
                            if (!f.exists() || f.length() == 0L) {
                                result.error("install_failed", "安装包文件不在了，重新下载再点安装", null)
                                return@setMethodCallHandler
                            }
                            if (!f.name.endsWith(".apk", ignoreCase = true)) {
                                result.error("install_failed", "这不是安装包文件", null)
                                return@setMethodCallHandler
                            }
                            val uri = androidx.core.content.FileProvider.getUriForFile(
                                this, "$packageName.fileprovider", f
                            )
                            if (Build.VERSION.SDK_INT >= 26 && !packageManager.canRequestPackageInstalls()) {
                                startActivity(android.content.Intent(
                                    android.provider.Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                                    android.net.Uri.parse("package:$packageName")
                                ))
                                result.error("need_permission", "先在系统里允许汐“安装未知应用”，再回来点检查更新", null)
                                return@setMethodCallHandler
                            }
                            val i = android.content.Intent(android.content.Intent.ACTION_VIEW).apply {
                                setDataAndType(uri, "application/vnd.android.package-archive")
                                addFlags(android.content.Intent.FLAG_GRANT_READ_URI_PERMISSION)
                                addFlags(android.content.Intent.FLAG_ACTIVITY_NEW_TASK)
                            }
                            startActivity(i)
                            result.success(true)
                        } catch (e: Exception) {
                            result.error("install_failed", e.message, null)
                        }
                    }
                    "openFile" -> {
                        // PDF/Office 等用其他应用打开：FileProvider 给
                        // content:// uri + 临时读权限，别的 app 才能读到
                        // 应用私有目录里的文件。没应用能打开时回
                        // PlatformException 人话文案，Dart 侧弹给用户，
                        // 不假装打开了。
                        val path = call.argument<String>("path") ?: ""
                        val mime = call.argument<String>("mime")
                            ?.takeIf { it.isNotBlank() }
                            ?: "application/octet-stream"
                        if (path.isEmpty()) {
                            result.error("open_failed", "文件不在了，重新下载再打开", null)
                            return@setMethodCallHandler
                        }
                        try {
                            val f = java.io.File(path)
                            if (!f.exists() || f.length() == 0L) {
                                result.error("open_failed", "文件不在了，重新下载再打开", null)
                                return@setMethodCallHandler
                            }
                            val uri = androidx.core.content.FileProvider.getUriForFile(
                                this, "$packageName.fileprovider", f
                            )
                            val i = android.content.Intent(android.content.Intent.ACTION_VIEW).apply {
                                setDataAndType(uri, mime)
                                addFlags(android.content.Intent.FLAG_GRANT_READ_URI_PERMISSION)
                                addFlags(android.content.Intent.FLAG_ACTIVITY_NEW_TASK)
                            }
                            startActivity(i)
                            result.success(true)
                        } catch (e: android.content.ActivityNotFoundException) {
                            result.error("no_app", "没找到能打开它的应用，可以先下载到手机", null)
                        } catch (e: IllegalArgumentException) {
                            // 文件不在 FileProvider 覆盖的目录里
                            result.error("open_failed", "这个文件的位置打不开，可以先下载到手机再打开", null)
                        } catch (e: Exception) {
                            result.error("open_failed", e.message ?: "没打开成，可以先下载到手机再打开", null)
                        }
                    }
                    "notifAccessGranted" -> {
                        try {
                            val enabled = android.provider.Settings.Secure.getString(contentResolver, "enabled_notification_listeners") ?: ""
                            val granted = enabled.split(":").any { it.startsWith("$packageName/") }
                            result.success(granted)
                        } catch (_: Exception) { result.success(false) }
                    }
                    "openNotifAccess" -> {
                        try {
                            startActivity(android.content.Intent(android.provider.Settings.ACTION_NOTIFICATION_LISTENER_SETTINGS))
                            result.success(true)
                        } catch (e: Exception) {
                            result.error("notif_failed", e.message, null)
                        }
                    }
                    "setNotifyDigest" -> {
                        try {
                            val on = call.argument<Boolean>("on") == true
                            XiaoxiNotificationListener.setCollectEnabled(this, on)
                            result.success(true)
                        } catch (e: Exception) {
                            result.error("notif_digest_failed", e.message, null)
                        }
                    }
                    "notifRecent" -> {
                        try {
                            // 开关关着时不给已记内容（关时已清，这里再兜一层）
                            if (!XiaoxiNotificationListener.isCollectEnabled(this)) {
                                XiaoxiNotificationListener.clear()
                                result.success("[]")
                            } else {
                                result.success(XiaoxiNotificationListener.recent())
                            }
                        } catch (_: Exception) { result.success("[]") }
                    }
                    "notifClear" -> {
                        try {
                            XiaoxiNotificationListener.clear()
                            result.success(true)
                        } catch (_: Exception) { result.success(false) }
                    }
                    "usageGranted" -> {
                        result.success(xiUsageGranted(this))
                    }
                    "openUsageSettings" -> {
                        try {
                            startActivity(android.content.Intent(android.provider.Settings.ACTION_USAGE_ACCESS_SETTINGS))
                            result.success(true)
                        } catch (e: Exception) {
                            result.error("usage_failed", e.message, null)
                        }
                    }
                    "usageToday" -> {
                        try {
                            val usm = getSystemService(android.app.usage.UsageStatsManager::class.java)
                            val cal = java.util.Calendar.getInstance()
                            cal.set(java.util.Calendar.HOUR_OF_DAY, 0)
                            cal.set(java.util.Calendar.MINUTE, 0)
                            cal.set(java.util.Calendar.SECOND, 0)
                            cal.set(java.util.Calendar.MILLISECOND, 0)
                            val start = cal.timeInMillis
                            val end = System.currentTimeMillis()
                            val stats = usm.queryUsageStats(android.app.usage.UsageStatsManager.INTERVAL_DAILY, start, end) ?: emptyList()
                            val map = HashMap<String, Long>()
                            for (st in stats) {
                                if (st.totalTimeInForeground > 0) {
                                    val prev = map[st.packageName] ?: 0L
                                    if (st.totalTimeInForeground > prev) map[st.packageName] = st.totalTimeInForeground
                                }
                            }
                            val pm = packageManager
                            val rows = map.entries
                                .filter { it.key != packageName && pm.getLaunchIntentForPackage(it.key) != null }
                                .sortedByDescending { it.value }
                                .take(8)
                                .map { e ->
                                    val label = try {
                                        pm.getApplicationLabel(pm.getApplicationInfo(e.key, 0)).toString()
                                    } catch (_: Exception) { e.key }
                                    mapOf("app" to label, "minutes" to (e.value / 60000).toInt())
                                }
                            result.success(rows)
                        } catch (e: Exception) {
                            result.error("usage_failed", e.message, null)
                        }
                    }
                    "reminderList" -> {
                        val arr = xiRemRead(this)
                        val out = ArrayList<Map<String, Any>>()
                        for (i in 0 until arr.length()) {
                            val o = arr.optJSONObject(i) ?: continue
                            out.add(mapOf(
                                "id" to o.optString("id"),
                                "title" to o.optString("title"),
                                "hour" to o.optInt("hour", 8),
                                "minute" to o.optInt("minute", 0),
                                "repeat" to o.optBoolean("repeat", true)
                            ))
                        }
                        result.success(out)
                    }
                    "reminderGate" -> {
                        // 总开关/通知开关/免打扰同步到原生：关真取消闹钟，开按清单重排
                        try {
                            xiRemSetGate(this, XiRemGate(
                                masterOn = call.argument<Boolean>("masterOn") == true,
                                notifyRemind = call.argument<Boolean>("notifyRemind") != false,
                                dndOn = call.argument<Boolean>("dndOn") == true,
                                dndStart = call.argument<Int>("dndStart") ?: 23,
                                dndEnd = call.argument<Int>("dndEnd") ?: 7,
                            ))
                            result.success(true)
                        } catch (e: Exception) {
                            result.error("reminder_failed", e.message, null)
                        }
                    }
                    "reminderAdd" -> {
                        try {
                            val id = java.util.UUID.randomUUID().toString()
                            val title = (call.argument<String>("title") ?: "提醒").trim().ifEmpty { "提醒" }
                            val hour = call.argument<Int>("hour") ?: 8
                            val minute = call.argument<Int>("minute") ?: 0
                            val repeat = call.argument<Boolean>("repeat") ?: true
                            val arr = xiRemRead(this)
                            val o = org.json.JSONObject()
                            o.put("id", id)
                            o.put("title", title.take(60))
                            o.put("hour", hour)
                            o.put("minute", minute)
                            o.put("repeat", repeat)
                            // 一次性提醒记下目标日期，响过/错过就清，不次日复活
                            val (triggerAt, date) = xiRemNext(hour, minute)
                            if (!repeat) o.put("date", date)
                            arr.put(o)
                            xiRemWrite(this, arr)
                            if (xiRemGate(this).effectiveOn) {
                                xiRemScheduleAt(this, id, title.take(60), hour, minute, repeat, triggerAt)
                            }
                            result.success(id)
                        } catch (e: Exception) {
                            result.error("reminder_failed", e.message, null)
                        }
                    }
                    "reminderDelete" -> {
                        try {
                            val id = call.argument<String>("id") ?: ""
                            val arr = xiRemRead(this)
                            val out = org.json.JSONArray()
                            for (i in 0 until arr.length()) {
                                val o = arr.optJSONObject(i) ?: continue
                                if (o.optString("id") != id) out.put(o)
                            }
                            xiRemWrite(this, out)
                            xiRemCancel(this, id)
                            result.success(true)
                        } catch (e: Exception) {
                            result.error("reminder_failed", e.message, null)
                        }
                    }
                    "deviceSecure" -> {
                        val km = getSystemService(android.app.KeyguardManager::class.java)
                        result.success(km != null && km.isDeviceSecure)
                    }
                    "openSecuritySettings" -> {
                        try {
                            startActivity(android.content.Intent(
                                android.provider.Settings.ACTION_SECURITY_SETTINGS))
                            result.success(true)
                        } catch (e: Exception) {
                            result.error("open_failed", e.message, null)
                        }
                    }
                    "verifyDevice" -> {
                        try {
                            val km = getSystemService(android.app.KeyguardManager::class.java)
                            if (km == null || !km.isDeviceSecure) {
                                result.success(false)
                            } else {
                                val intent = km.createConfirmDeviceCredentialIntent("验证是你", "验证后才能打开密码本")
                                if (intent == null) {
                                    result.success(false)
                                } else if (pendingVerifyResult != null) {
                                    result.error("busy", "正在验证", null)
                                } else {
                                    pendingVerifyResult = result
                                    startActivityForResult(intent, 7010)
                                }
                            }
                        } catch (e: Exception) {
                            result.error("verify_failed", e.message, null)
                        }
                    }
                    "consumeOpenChat" -> {
                        result.success(pendingOpenChat)
                        pendingOpenChat = false
                    }
                    "setPhoneControl" -> {
                        try {
                            val on = call.argument<Boolean>("on") == true
                            getSharedPreferences("xi-phone", MODE_PRIVATE).edit()
                                .putBoolean("enabled", on).apply()
                            // 关了立刻清掉无障碍已采集的屏幕文字/节点，不留尾巴
                            if (!on) XiaoxiAccessibilityService.clearLatest()
                            result.success(true)
                        } catch (e: Exception) {
                            result.error("phone_ctl_failed", e.message, null)
                        }
                    }
                    "setPhoneBlocklist" -> {
                        try {
                            val list = call.argument<String>("list") ?: ""
                            getSharedPreferences("xi-phone", MODE_PRIVATE).edit()
                                .putString("blocklist", list).apply()
                            result.success(true)
                        } catch (e: Exception) {
                            result.error("blocklist_failed", e.message, null)
                        }
                    }
                    "installedApps" -> {
                        // 敏感名单点选：列桌面上能打开的应用（名+图标+包名）。
                        // Manifest 用 <queries> 声明可见范围，没申请
                        // QUERY_ALL_PACKAGES。查图标要画图，放后台线程，
                        // 结果回主线程交。
                        Thread {
                            try {
                                val pm = packageManager
                                val intent = android.content.Intent(android.content.Intent.ACTION_MAIN)
                                    .addCategory(android.content.Intent.CATEGORY_LAUNCHER)
                                val resolved = if (Build.VERSION.SDK_INT >= 33)
                                    pm.queryIntentActivities(intent, PackageManager.ResolveInfoFlags.of(0))
                                else
                                    // 旧系统走 int 版（已弃用只是警告，功能一样）
                                    pm.queryIntentActivities(intent, 0)
                                val byPkg = LinkedHashMap<String, Map<String, Any?>>()
                                for (ri in resolved) {
                                    val pkg = ri.activityInfo?.packageName ?: continue
                                    if (pkg == packageName || byPkg.containsKey(pkg)) continue
                                    val label = try {
                                        ri.loadLabel(pm).toString()
                                    } catch (_: Exception) { pkg }
                                    val icon = try {
                                        ri.loadIcon(pm)?.let { xiDrawablePng(it) }
                                    } catch (_: Exception) { null }
                                    byPkg[pkg] = mapOf(
                                        "name" to label.ifEmpty { pkg },
                                        "package" to pkg,
                                        "icon" to icon
                                    )
                                }
                                // 默认拦截那几个就算没桌面入口也要能显示真名/图标
                                for (pkg in listOf(
                                    "com.android.settings", "com.eg.android.AlipayGphone",
                                    "com.tencent.mm", "com.unionpay", "com.icbc",
                                    "com.chinamworld.main"
                                )) {
                                    if (byPkg.containsKey(pkg)) continue
                                    try {
                                        val info = pm.getApplicationInfo(pkg, 0)
                                        byPkg[pkg] = mapOf(
                                            "name" to pm.getApplicationLabel(info).toString(),
                                            "package" to pkg,
                                            "icon" to try {
                                                pm.getApplicationIcon(info)?.let { xiDrawablePng(it) }
                                            } catch (_: Exception) { null }
                                        )
                                    } catch (_: Exception) {
                                        // 没装就跳过，界面用兜底名字显示
                                    }
                                }
                                val rows = byPkg.values.sortedBy {
                                    (it["name"] as? String ?: "").lowercase()
                                }
                                runOnUiThread { result.success(rows) }
                            } catch (e: Exception) {
                                runOnUiThread {
                                    result.error("installed_apps_failed", e.message, null)
                                }
                            }
                        }.start()
                    }
                    "setSecureScreen" -> {
                        try {
                            val on = call.argument<Boolean>("on") == true
                            runOnUiThread {
                                if (on) window.addFlags(android.view.WindowManager.LayoutParams.FLAG_SECURE)
                                else window.clearFlags(android.view.WindowManager.LayoutParams.FLAG_SECURE)
                            }
                            result.success(true)
                        } catch (e: Exception) {
                            result.error("secure_failed", e.message, null)
                        }
                    }
                    "playEffect" -> {
                        try {
                            val name = call.argument<String>("name") ?: ""
                            // 直引 R.raw：getIdentifier 按 packageName 查，
                            // debug 包名带 .dev 后缀时查不到资源、音效静默丢失。
                            val id = when (name) {
                                "msg" -> R.raw.xi_msg
                                "sent" -> R.raw.xi_sent
                                "pat" -> R.raw.xi_pat
                                "approval" -> R.raw.xi_approval
                                "remind" -> R.raw.xi_remind
                                "error" -> R.raw.xi_error
                                "call" -> R.raw.xi_call
                                "start" -> R.raw.xi_start
                                else -> 0
                            }
                            if (id == 0) {
                                result.success(false)
                            } else {
                                val mp = android.media.MediaPlayer.create(this, id)
                                if (mp == null) {
                                    result.success(false)
                                } else {
                                    mp.setAudioAttributes(
                                        android.media.AudioAttributes.Builder()
                                            .setUsage(android.media.AudioAttributes.USAGE_MEDIA)
                                            .setContentType(android.media.AudioAttributes.CONTENT_TYPE_SONIFICATION)
                                            .build())
                                    mp.setVolume(1f, 1f)
                                    mp.setOnCompletionListener { it.release() }
                                    mp.setOnErrorListener { player, _, _ -> player.release(); true }
                                    mp.start()
                                    result.success(true)
                                }
                            }
                        } catch (e: Exception) {
                            result.error("play_failed", e.message, null)
                        }
                    }
                    "vaultExport" -> {
                        try {
                            val pass = call.argument<String>("pass") ?: ""
                            if (pass.length < 4) {
                                result.error("weak_pass", "口令太短", null)
                                return@setMethodCallHandler
                            }
                            val arr = xiVaultRead(this)
                            val plain = org.json.JSONObject().put("version", 1).put("items", arr).toString()
                            result.success(xiVaultSeal(pass, plain))
                        } catch (e: Exception) {
                            result.error("vault_export", e.message, null)
                        }
                    }
                    "vaultImport" -> {
                        try {
                            val pass = call.argument<String>("pass") ?: ""
                            val data = call.argument<String>("data") ?: ""
                            val plain = xiVaultOpen(pass, data)
                            val obj = org.json.JSONObject(plain)
                            val inc = obj.optJSONArray("items") ?: org.json.JSONArray()
                            val cur = xiVaultRead(this)
                            val seen = HashSet<String>()
                            for (i in 0 until cur.length()) cur.optJSONObject(i)?.optString("id")?.let { seen.add(it) }
                            var added = 0
                            for (i in 0 until inc.length()) {
                                val o = inc.optJSONObject(i) ?: continue
                                val id = o.optString("id")
                                if (id.isNotEmpty() && seen.contains(id)) continue
                                cur.put(o)
                                added++
                            }
                            xiVaultWrite(this, cur)
                            result.success(added)
                        } catch (e: Exception) {
                            result.error("vault_import", "口令不对或文件损坏", null)
                        }
                    }
                    "vaultList" -> {
                        val arr = xiVaultRead(this)
                        val out = ArrayList<Map<String, Any>>()
                        for (i in 0 until arr.length()) {
                            val o = arr.optJSONObject(i) ?: continue
                            out.add(mapOf(
                                "id" to o.optString("id"),
                                "site" to o.optString("site"),
                                "username" to o.optString("username"),
                                "note" to o.optString("note")
                            ))
                        }
                        result.success(out)
                    }
                    "vaultAdd" -> {
                        try {
                            val arr = xiVaultRead(this)
                            val o = org.json.JSONObject()
                            o.put("id", java.util.UUID.randomUUID().toString())
                            o.put("site", call.argument<String>("site") ?: "")
                            o.put("username", call.argument<String>("username") ?: "")
                            o.put("password", call.argument<String>("password") ?: "")
                            o.put("note", call.argument<String>("note") ?: "")
                            arr.put(o)
                            xiVaultWrite(this, arr)
                            result.success(true)
                        } catch (e: Exception) {
                            result.error("vault_failed", e.message, null)
                        }
                    }
                    "vaultUpdate" -> {
                        try {
                            val id = call.argument<String>("id") ?: ""
                            val arr = xiVaultRead(this)
                            var found = false
                            for (i in 0 until arr.length()) {
                                val o = arr.optJSONObject(i) ?: continue
                                if (o.optString("id") == id) {
                                    o.put("site", call.argument<String>("site") ?: "")
                                    o.put("username", call.argument<String>("username") ?: "")
                                    o.put("note", call.argument<String>("note") ?: "")
                                    val pw = call.argument<String>("password") ?: ""
                                    if (pw.isNotEmpty()) o.put("password", pw)
                                    found = true
                                    break
                                }
                            }
                            if (!found) {
                                result.error("vault_failed", "没找到这条", null)
                            } else {
                                xiVaultWrite(this, arr)
                                result.success(true)
                            }
                        } catch (e: Exception) {
                            result.error("vault_failed", e.message, null)
                        }
                    }
                    "vaultCopy" -> {
                        try {
                            val id = call.argument<String>("id") ?: ""
                            val arr = xiVaultRead(this)
                            var ok = false
                            for (i in 0 until arr.length()) {
                                val o = arr.optJSONObject(i) ?: continue
                                if (o.optString("id") == id) {
                                    val cm = getSystemService(android.content.ClipboardManager::class.java)
                                    cm.setPrimaryClip(android.content.ClipData.newPlainText("password", o.optString("password")))
                                    ok = true
                                    android.os.Handler(android.os.Looper.getMainLooper()).postDelayed({
                                        try {
                                            val cur = cm.primaryClip?.getItemAt(0)?.text?.toString()
                                            if (cur == o.optString("password")) cm.clearPrimaryClip()
                                        } catch (_: Exception) {}
                                    }, 30000)
                                    break
                                }
                            }
                            result.success(ok)
                        } catch (e: Exception) {
                            result.error("vault_failed", e.message, null)
                        }
                    }
                    "vaultReveal" -> {
                        // 点开一条才取明文；页面已过设备验证且开着防截屏
                        try {
                            val id = call.argument<String>("id") ?: ""
                            val arr = xiVaultRead(this)
                            var found: String? = null
                            for (i in 0 until arr.length()) {
                                val o = arr.optJSONObject(i) ?: continue
                                if (o.optString("id") == id) {
                                    found = o.optString("password")
                                    break
                                }
                            }
                            if (found == null) result.error("vault_failed", "没找到这条", null)
                            else result.success(found)
                        } catch (e: Exception) {
                            result.error("vault_failed", e.message, null)
                        }
                    }
                    "vaultDelete" -> {
                        try {
                            val id = call.argument<String>("id") ?: ""
                            val arr = xiVaultRead(this)
                            val out = org.json.JSONArray()
                            for (i in 0 until arr.length()) {
                                val o = arr.optJSONObject(i) ?: continue
                                if (o.optString("id") != id) out.put(o)
                            }
                            xiVaultWrite(this, out)
                            result.success(true)
                        } catch (e: Exception) {
                            result.error("vault_failed", e.message, null)
                        }
                    }
                    "getOwnToken" -> {
                        val f = java.io.File(filesDir, "web_token.txt")
                        result.success(if (f.exists()) f.readText().trim() else "")
                    }
                    "getEngineStatus" -> {
                        val f = java.io.File(filesDir, "engine-status.txt")
                        val txt = try {
                            if (f.exists()) f.readText().trim() else ""
                        } catch (_: Exception) { "" }
                        result.success(txt)
                    }
                    "getBatteryStatus" -> {
                        // 后台保活真状态：系统是否已把本应用放出省电限制
                        val pm = getSystemService(android.content.Context.POWER_SERVICE) as android.os.PowerManager
                        result.success(
                            android.os.Build.VERSION.SDK_INT < 23 ||
                                pm.isIgnoringBatteryOptimizations(packageName)
                        )
                    }
                    "requestIgnoreBattery" -> {
                        // 逐级兜底：免省电申请弹窗 -> 系统省电名单 -> 应用详情。
                        // 荣耀等机型第一种可能不弹，不能点了没反应。
                        val pm = getSystemService(android.content.Context.POWER_SERVICE) as android.os.PowerManager
                        val alreadyFree = android.os.Build.VERSION.SDK_INT < 23 ||
                            pm.isIgnoringBatteryOptimizations(packageName)
                        val intents = mutableListOf<android.content.Intent>()
                        if (!alreadyFree) {
                            intents += android.content.Intent(
                                android.provider.Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS,
                                android.net.Uri.parse("package:$packageName")
                            )
                            intents += android.content.Intent(
                                android.provider.Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS
                            )
                        }
                        intents += android.content.Intent(
                            android.provider.Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                            android.net.Uri.parse("package:$packageName")
                        )
                        var opened = ""
                        var lastError: Exception? = null
                        for ((i, intent) in intents.withIndex()) {
                            try {
                                startActivity(intent)
                                opened = when {
                                    alreadyFree -> "app-settings"
                                    i == 0 -> "request"
                                    i == 1 -> "battery-list"
                                    else -> "app-settings"
                                }
                                break
                            } catch (e: Exception) {
                                lastError = e
                            }
                        }
                        if (opened.isEmpty()) {
                            result.error("open_failed", lastError?.message, null)
                        } else {
                            result.success(opened)
                        }
                    }
                    "openAccessibilitySettings" -> {
                        try {
                            startActivity(android.content.Intent(android.provider.Settings.ACTION_ACCESSIBILITY_SETTINGS))
                            result.success(true)
                        } catch (e: Exception) {
                            result.error("open_failed", e.message, null)
                        }
                    }
                    "isAccessibilityEnabled" -> {
                        val ok = try {
                            val s = android.provider.Settings.Secure.getString(
                                contentResolver, android.provider.Settings.Secure.ENABLED_ACCESSIBILITY_SERVICES
                            ) ?: ""
                            s.split(':').any { it.startsWith("$packageName/") && it.contains("XiaoxiAccessibilityService") }
                        } catch (_: Exception) {
                            false
                        }
                        result.success(ok)
                    }
                    "openAppSettings" -> {
                        try {
                            val i = android.content.Intent(
                                android.provider.Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                                android.net.Uri.parse("package:$packageName")
                            )
                            startActivity(i)
                            result.success(true)
                        } catch (e: Exception) {
                            result.error("open_failed", e.message, null)
                        }
                    }
                    "saveText" -> {
                        if (pendingSaveResult != null) {
                            result.error("busy", "正在保存", null)
                            return@setMethodCallHandler
                        }
                        val name = call.argument<String>("name") ?: "xi-backup.json"
                        val content = call.argument<String>("content") ?: ""
                        val mime = call.argument<String>("mime") ?: "application/json"
                        pendingSaveResult = result
                        pendingSaveContent = content
                        val intent = android.content.Intent(android.content.Intent.ACTION_CREATE_DOCUMENT).apply {
                            addCategory(android.content.Intent.CATEGORY_OPENABLE)
                            type = mime
                            putExtra(android.content.Intent.EXTRA_TITLE, name)
                        }
                        try {
                            startActivityForResult(intent, 7007)
                        } catch (e: Exception) {
                            pendingSaveResult = null
                            pendingSaveContent = null
                            result.error("save_failed", e.message, null)
                        }
                    }
                    "pickRootfs" -> {
                        if (pendingPickResult != null) {
                            result.error("busy", "正在选", null)
                            return@setMethodCallHandler
                        }
                        val intent = android.content.Intent(android.content.Intent.ACTION_OPEN_DOCUMENT).apply {
                            addCategory(android.content.Intent.CATEGORY_OPENABLE)
                            type = "*/*"
                            addFlags(android.content.Intent.FLAG_GRANT_READ_URI_PERMISSION)
                            addFlags(android.content.Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION)
                        }
                        pendingPickResult = result
                        try {
                            startActivityForResult(intent, 7006)
                        } catch (e: Exception) {
                            pendingPickResult = null
                            result.error("pick_failed", e.message, null)
                        }
                    }
                    "stopOwnEngine" -> {
                        stopService(android.content.Intent(this, EngineService::class.java))
                        result.success(true)
                    }
                    "readEngineLog" -> {
                        val f = java.io.File(filesDir, "engine.log")
                        if (!f.exists()) {
                            result.success("")
                        } else {
                            val lines = f.readLines()
                            result.success(lines.takeLast(60).joinToString("\n"))
                        }
                    }
                    "secureConfigSet" -> {
                        try {
                            // Dart 侧保存都是用户亲手填的（钥匙/云同步）：
                            // 配置已损坏时允许把坏文件留存后重写，不成死局
                            xiSecureConfigSet(
                                this,
                                call.argument<String>("key") ?: "",
                                call.argument<String>("value") ?: "",
                                allowResetAfterCorrupt = true
                            )
                            result.success(true)
                        } catch (e: Exception) { result.error("secure_config", e.message, null) }
                    }
                    "secureConfigGet" -> {
                        try { result.success(xiSecureConfigGet(this, call.argument<String>("key") ?: "")) }
                        catch (e: Exception) { result.error("secure_config", e.message, null) }
                    }
                    "getOwnPin" -> {
                        try {
                            var pin = xiSecureConfigGet(this, "engine_pin")
                            if (pin.isEmpty()) {
                                val f = java.io.File(filesDir, "engine-pin.txt")
                                if (f.exists()) {
                                    pin = f.readText().trim()
                                    if (pin.isNotEmpty()) { xiSecureConfigSet(this, "engine_pin", pin); f.delete() }
                                }
                            }
                            result.success(pin)
                        } catch (e: Exception) {
                            // 加密配置损坏时明说，不回空 PIN 假装没设过
                            result.error("secure_config", e.message, null)
                        }
                    }
                    else -> result.notImplemented()
                }
            }
    }

    override fun onDestroy() {
        stopAllAudio()
        try {
            tts?.shutdown()
        } catch (_: Exception) {
        }
        tts = null
        super.onDestroy()
    }
}

/* ---------------- 密码本（Keystore AES-GCM 加密，独立于聊天/记忆/模型） ---------------- */
private fun xiVaultKey(): javax.crypto.SecretKey {
    val ks = java.security.KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
    val alias = "xi_vault_key"
    (ks.getKey(alias, null) as? javax.crypto.SecretKey)?.let { return it }
    val gen = javax.crypto.KeyGenerator.getInstance("AES", "AndroidKeyStore")
    gen.init(android.security.keystore.KeyGenParameterSpec.Builder(
        alias,
        android.security.keystore.KeyProperties.PURPOSE_ENCRYPT or android.security.keystore.KeyProperties.PURPOSE_DECRYPT
    ).setBlockModes(android.security.keystore.KeyProperties.BLOCK_MODE_GCM)
        .setEncryptionPaddings(android.security.keystore.KeyProperties.ENCRYPTION_PADDING_NONE)
        .build())
    return gen.generateKey()
}

private fun xiVaultFile(ctx: android.content.Context) = java.io.File(ctx.filesDir, "vault.dat")

private fun xiVaultRead(ctx: android.content.Context): org.json.JSONArray {
    val f = xiVaultFile(ctx)
    if (!f.exists()) return org.json.JSONArray()
    return try {
        val raw = android.util.Base64.decode(f.readText(), android.util.Base64.DEFAULT)
        val iv = raw.copyOfRange(0, 12)
        val data = raw.copyOfRange(12, raw.size)
        val c = javax.crypto.Cipher.getInstance("AES/GCM/NoPadding")
        c.init(javax.crypto.Cipher.DECRYPT_MODE, xiVaultKey(), javax.crypto.spec.GCMParameterSpec(128, iv))
        org.json.JSONArray(String(c.doFinal(data), Charsets.UTF_8))
    } catch (e: Exception) {
        try { f.copyTo(java.io.File(ctx.filesDir, "vault.dat.corrupt"), overwrite = false) } catch (_: Exception) {}
        throw IllegalStateException("密码本数据损坏，已保留原文件")
    }
}

private fun xiVaultWrite(ctx: android.content.Context, arr: org.json.JSONArray) {
    val c = javax.crypto.Cipher.getInstance("AES/GCM/NoPadding")
    c.init(javax.crypto.Cipher.ENCRYPT_MODE, xiVaultKey())
    val ct = c.doFinal(arr.toString().toByteArray(Charsets.UTF_8))
    val out = c.iv + ct
    val tmp = java.io.File(ctx.filesDir, "vault.dat.tmp")
    tmp.writeText(android.util.Base64.encodeToString(out, android.util.Base64.NO_WRAP))
    if (!tmp.renameTo(xiVaultFile(ctx))) throw IllegalStateException("密码本保存失败")
}


private fun xiVaultSeal(pass: String, plain: String): String {
    val salt = ByteArray(16).also { java.security.SecureRandom().nextBytes(it) }
    val key = xiVaultPassKey(pass, salt)
    val c = javax.crypto.Cipher.getInstance("AES/GCM/NoPadding")
    c.init(javax.crypto.Cipher.ENCRYPT_MODE, key)
    val ct = c.doFinal(plain.toByteArray(Charsets.UTF_8))
    val out = salt + c.iv + ct
    return "xi-vault:" + android.util.Base64.encodeToString(out, android.util.Base64.NO_WRAP)
}

private fun xiVaultOpen(pass: String, data: String): String {
    val s = data.removePrefix("xi-vault:").trim()
    val raw = android.util.Base64.decode(s, android.util.Base64.DEFAULT)
    if (raw.size < 32) throw Exception("bad")
    val salt = raw.copyOfRange(0, 16)
    val iv = raw.copyOfRange(16, 28)
    val ct = raw.copyOfRange(28, raw.size)
    val key = xiVaultPassKey(pass, salt)
    val c = javax.crypto.Cipher.getInstance("AES/GCM/NoPadding")
    c.init(javax.crypto.Cipher.DECRYPT_MODE, key, javax.crypto.spec.GCMParameterSpec(128, iv))
    return String(c.doFinal(ct), Charsets.UTF_8)
}

private fun xiVaultPassKey(pass: String, salt: ByteArray): javax.crypto.SecretKey {
    val spec = javax.crypto.spec.PBEKeySpec(pass.toCharArray(), salt, 100000, 256)
    val f = javax.crypto.SecretKeyFactory.getInstance("PBKDF2WithHmacSHA256")
    val bits = f.generateSecret(spec).encoded
    return javax.crypto.spec.SecretKeySpec(bits, "AES")
}

private fun xiUsageGranted(ctx: android.content.Context): Boolean {
    return try {
        val appOps = ctx.getSystemService(android.content.Context.APP_OPS_SERVICE) as android.app.AppOpsManager
        val mode = appOps.checkOpNoThrow(
            android.app.AppOpsManager.OPSTR_GET_USAGE_STATS,
            android.os.Process.myUid(),
            ctx.packageName
        )
        mode == android.app.AppOpsManager.MODE_ALLOWED
    } catch (_: Exception) {
        false
    }
}


private fun xiSecureConfigFile(ctx: android.content.Context) = java.io.File(ctx.filesDir, "secure-config.dat")

/**
 * 加密配置（模型钥匙、云同步、引擎 PIN 都在这里）。
 * 文件不存在 = 首次使用，回空对象。
 * 文件在但读不出来（损坏/截断/密钥失效）绝不静默回空对象——
 * 以前那样下一次 Set 会把空对象写回，钥匙和 PIN 被无声全清。
 * 现在：坏文件另存 secure-config.dat.corrupt-<时间戳> 留证，
 * 然后抛错让上层明说，用户重新填钥匙时 Set 也会先撞上这个错、
 * 不会覆盖坏文件（坏文件还在原地+备份，数据有机会找回）。
 */
private fun xiSecureConfigRead(ctx: android.content.Context): org.json.JSONObject {
    val f = xiSecureConfigFile(ctx)
    if (!f.exists()) return org.json.JSONObject()
    return try {
        val raw = android.util.Base64.decode(f.readText(), android.util.Base64.DEFAULT)
        if (raw.size <= 12) throw IllegalStateException("too short")
        val c = javax.crypto.Cipher.getInstance("AES/GCM/NoPadding")
        c.init(javax.crypto.Cipher.DECRYPT_MODE, xiVaultKey(), javax.crypto.spec.GCMParameterSpec(128, raw.copyOfRange(0, 12)))
        org.json.JSONObject(String(c.doFinal(raw.copyOfRange(12, raw.size)), Charsets.UTF_8))
    } catch (e: Exception) {
        try {
            // 备份名带长度+修改时间：同一个坏文件反复读只留一份，不刷屏
            f.copyTo(
                java.io.File(
                    ctx.filesDir,
                    "secure-config.dat.corrupt-" + f.length() + "-" + f.lastModified()
                ),
                overwrite = false
            )
        } catch (_: Exception) {}
        throw IllegalStateException("加密配置损坏，已保留原文件和备份，钥匙没有被清掉")
    }
}
/**
 * allowResetAfterCorrupt：只有用户亲手保存（填钥匙/云同步）时才 true——
 * 读坏了就把坏文件改名留存、从空配置重新写，用户能重新填，不成死局。
 * 自动写入（引擎 PIN）传 false：宁可报错，也不自动把配置推倒重来。
 */
internal fun xiSecureConfigSet(
    ctx: android.content.Context,
    key: String,
    value: String,
    allowResetAfterCorrupt: Boolean = false
) {
    require(key.isNotBlank()) { "missing key" }
    val obj = try {
        xiSecureConfigRead(ctx)
    } catch (e: IllegalStateException) {
        if (!allowResetAfterCorrupt) throw e
        val f = xiSecureConfigFile(ctx)
        try {
            f.renameTo(
                java.io.File(
                    ctx.filesDir,
                    "secure-config.dat.corrupt-" + f.length() + "-" + f.lastModified()
                )
            )
        } catch (_: Exception) {}
        org.json.JSONObject()
    }.put(key, value)
    val c = javax.crypto.Cipher.getInstance("AES/GCM/NoPadding")
    c.init(javax.crypto.Cipher.ENCRYPT_MODE, xiVaultKey())
    val out = c.iv + c.doFinal(obj.toString().toByteArray(Charsets.UTF_8))
    val tmp = java.io.File(ctx.filesDir, "secure-config.dat.tmp")
    tmp.writeText(android.util.Base64.encodeToString(out, android.util.Base64.NO_WRAP))
    if (!tmp.renameTo(xiSecureConfigFile(ctx))) {
        xiSecureConfigFile(ctx).writeText(tmp.readText()); tmp.delete()
    }
}
internal fun xiSecureConfigGet(ctx: android.content.Context, key: String): String =
    xiSecureConfigRead(ctx).optString(key, "")

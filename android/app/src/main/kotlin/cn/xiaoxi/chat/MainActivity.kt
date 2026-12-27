package cn.xiaoxi.chat

import android.media.MediaPlayer
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private var player: MediaPlayer? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "xi/audio")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "play" -> {
                        val url = call.argument<String>("url")
                        val cookie = call.argument<String>("cookie")
                        if (url == null) {
                            result.success(false)
                            return@setMethodCallHandler
                        }
                        try {
                            player?.release()
                            player = null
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
                            mp.setOnPreparedListener { it.start(); result.success(true) }
                            mp.setOnCompletionListener {
                                it.release()
                                if (player === it) player = null
                            }
                            mp.setOnErrorListener { it2, _, _ ->
                                it2.release()
                                if (player === it2) player = null
                                result.error("play_failed", "播放失败", null)
                                true
                            }
                            player = mp
                            mp.prepareAsync()
                        } catch (e: Exception) {
                            result.error("play_failed", e.message, null)
                        }
                    }
                    "stop" -> {
                        try {
                            player?.stop()
                            player?.release()
                        } catch (_: Exception) {
                        }
                        player = null
                        result.success(true)
                    }
                    else -> result.notImplemented()
                }
            }
    }

    override fun onDestroy() {
        try {
            player?.release()
        } catch (_: Exception) {
        }
        player = null
        super.onDestroy()
    }
}

package cn.xiaoxi.chat

import android.content.Context
import android.graphics.Bitmap
import android.graphics.Color
import android.media.MediaMetadataRetriever
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.view.View
import android.widget.FrameLayout
import android.widget.ImageView
import android.widget.VideoView
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMessageCodec
import io.flutter.plugin.platform.PlatformView
import io.flutter.plugin.platform.PlatformViewFactory
import kotlin.concurrent.thread

/**
 * 动态/聊天内嵌视频：直接在卡片里看画面、点播放，不再是 MP4 文件卡下载后看。
 * 原生 VideoView 流式播放（带 cookie 头），先抽一帧做封面；
 * 播放/暂停/进度条控件由 Flutter 画，状态经 channel 实时回报。
 */
object XiVideoViewPlugin {
    fun register(engine: FlutterEngine) {
        engine.platformViewsController.registry.registerViewFactory(
            "xi/video",
            XiVideoViewFactory(engine)
        )
    }
}

private class XiVideoViewFactory(private val engine: FlutterEngine) :
    PlatformViewFactory(StandardMessageCodec.INSTANCE) {
    override fun create(context: Context, viewId: Int, args: Any?): PlatformView {
        val params = args as? Map<*, *>
        return XiVideoView(
            context, engine, viewId,
            params?.get("url") as? String ?: "",
            params?.get("cookie") as? String ?: "",
            (params?.get("autoplay") as? Boolean) ?: false,
            (params?.get("startMs") as? Number)?.toInt() ?: 0
        )
    }
}

private class XiVideoView(
    context: Context,
    engine: FlutterEngine,
    viewId: Int,
    url: String,
    cookie: String,
    autoplay: Boolean,
    startMs: Int
) : PlatformView {
    private val root = FrameLayout(context).apply { setBackgroundColor(Color.BLACK) }
    private val video = VideoView(context)
    private val poster = ImageView(context).apply {
        scaleType = ImageView.ScaleType.CENTER_CROP
    }
    private val channel = MethodChannel(
        engine.dartExecutor.binaryMessenger, "xi/video_$viewId"
    )
    private val handler = Handler(Looper.getMainLooper())
    private var disposed = false
    private var prepared = false
    private var wantPlay = autoplay
    // 播放器延迟准备：列表里每个视频以前一进屏就 setVideoURI 拉流
    // 准备解码器，滑过几个视频就几个播放器一起忙。没点播放只抽
    // 封面帧，点开（或全屏自动播）才真正准备。
    private var prepareRequested = false
    private var pendingSeekMs = startMs
    private val headers =
        if (cookie.isEmpty()) emptyMap() else mapOf("cookie" to cookie)
    private val videoUrl = url

    // 进度回报只在播放时跑：以前每 500ms 无条件发，暂停/没播的
    // 视频也一直唤醒 Dart 侧重建。
    private val ticker = object : Runnable {
        override fun run() {
            if (disposed || !video.isPlaying) return
            notify(
                "onProgress", mapOf(
                    "positionMs" to video.currentPosition,
                    "durationMs" to video.duration,
                    "playing" to true
                )
            )
            handler.postDelayed(this, 500)
        }
    }

    private fun ensurePrepared() {
        if (prepareRequested || videoUrl.isEmpty()) return
        prepareRequested = true
        video.setVideoURI(Uri.parse(videoUrl), headers)
    }

    init {
        root.addView(
            video,
            FrameLayout.LayoutParams(
                FrameLayout.LayoutParams.MATCH_PARENT,
                FrameLayout.LayoutParams.MATCH_PARENT
            )
        )
        root.addView(
            poster,
            FrameLayout.LayoutParams(
                FrameLayout.LayoutParams.MATCH_PARENT,
                FrameLayout.LayoutParams.MATCH_PARENT
            )
        )
        if (url.isNotEmpty()) {
            // 封面帧：后台抽第 1 秒画面，直接能看到视频长什么样。
            // 缩到 720 宽再上屏：原图可能是 1080p/4K，列表里几个
            // 封面就占几十 MB 纹理，显示宽也就三百多逻辑像素。
            thread {
                try {
                    val r = MediaMetadataRetriever()
                    r.setDataSource(url, headers)
                    val raw = r.getFrameAtTime(1_000_000)
                    r.release()
                    if (raw != null) {
                        val w = raw.width
                        val h = raw.height
                        val bmp = if (w > 720) {
                            Bitmap.createScaledBitmap(
                                raw, 720, (h * 720 / w).coerceAtLeast(1), true
                            )
                        } else raw
                        handler.post {
                            if (!disposed) {
                                // 先把宽高比报给 Dart 定卡片高度，
                                // 播放器还没准备、点开时不跳版
                                notify(
                                    "onPoster", mapOf(
                                        "width" to w,
                                        "height" to h
                                    )
                                )
                                if (!video.isPlaying) poster.setImageBitmap(bmp)
                            }
                        }
                    }
                } catch (_: Exception) {
                }
            }
            if (autoplay) ensurePrepared()
        }
        video.setOnPreparedListener { mp ->
            prepared = true
            if (pendingSeekMs > 0) video.seekTo(pendingSeekMs)
            notify(
                "onPrepared", mapOf(
                    "durationMs" to mp.duration,
                    "width" to mp.videoWidth,
                    "height" to mp.videoHeight
                )
            )
            if (wantPlay) startPlayback()
        }
        video.setOnCompletionListener {
            handler.removeCallbacks(ticker)
            notify(
                "onComplete", mapOf(
                    "positionMs" to video.duration,
                    "durationMs" to video.duration,
                    "playing" to false
                )
            )
            poster.visibility = View.VISIBLE
        }
        video.setOnErrorListener { _, _, _ ->
            notify("onError", mapOf("message" to "这个视频播不了"))
            true
        }
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "play" -> {
                    wantPlay = true
                    ensurePrepared()
                    if (prepared) startPlayback()
                    result.success(true)
                }
                "pause" -> {
                    wantPlay = false
                    handler.removeCallbacks(ticker)
                    if (video.isPlaying) video.pause()
                    result.success(
                        if (prepared) video.currentPosition else pendingSeekMs
                    )
                }
                "seekTo" -> {
                    val ms = (call.argument<Number>("ms"))?.toInt() ?: 0
                    pendingSeekMs = ms
                    if (prepared) video.seekTo(ms)
                    result.success(true)
                }
                "position" -> result.success(
                    if (prepared) video.currentPosition else pendingSeekMs
                )
                else -> result.notImplemented()
            }
        }
    }

    private fun startPlayback() {
        poster.visibility = View.GONE
        video.start()
        handler.removeCallbacks(ticker)
        handler.postDelayed(ticker, 500)
    }

    private fun notify(method: String, args: Map<String, Any>) {
        if (disposed) return
        try {
            channel.invokeMethod(method, args)
        } catch (_: Exception) {
        }
    }

    override fun getView(): View = root

    override fun dispose() {
        disposed = true
        handler.removeCallbacks(ticker)
        channel.setMethodCallHandler(null)
        try {
            video.stopPlayback()
        } catch (_: Exception) {
        }
    }
}

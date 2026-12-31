package cn.xiaoxi.chat

import android.content.Context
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

    private val ticker = object : Runnable {
        override fun run() {
            if (disposed) return
            if (prepared) {
                notify(
                    "onProgress", mapOf(
                        "positionMs" to video.currentPosition,
                        "durationMs" to video.duration,
                        "playing" to video.isPlaying
                    )
                )
            }
            handler.postDelayed(this, 500)
        }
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
        val headers = if (cookie.isEmpty()) emptyMap() else mapOf("cookie" to cookie)
        if (url.isNotEmpty()) {
            video.setVideoURI(Uri.parse(url), headers)
            // 封面帧：后台抽第 1 秒画面，直接能看到视频长什么样
            thread {
                try {
                    val r = MediaMetadataRetriever()
                    r.setDataSource(url, headers)
                    val bmp = r.getFrameAtTime(1_000_000)
                    r.release()
                    if (bmp != null) handler.post {
                        if (!disposed && !video.isPlaying) poster.setImageBitmap(bmp)
                    }
                } catch (_: Exception) {
                }
            }
        }
        video.setOnPreparedListener { mp ->
            prepared = true
            if (startMs > 0) video.seekTo(startMs)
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
                "play" -> { wantPlay = true; if (prepared) startPlayback(); result.success(true) }
                "pause" -> {
                    wantPlay = false
                    if (video.isPlaying) video.pause()
                    result.success(video.currentPosition)
                }
                "seekTo" -> {
                    val ms = (call.argument<Number>("ms"))?.toInt() ?: 0
                    video.seekTo(ms)
                    result.success(true)
                }
                "position" -> result.success(video.currentPosition)
                else -> result.notImplemented()
            }
        }
        handler.post(ticker)
    }

    private fun startPlayback() {
        poster.visibility = View.GONE
        video.start()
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

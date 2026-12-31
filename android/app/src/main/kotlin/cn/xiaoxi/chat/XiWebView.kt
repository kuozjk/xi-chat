package cn.xiaoxi.chat

import android.content.Context
import android.graphics.Bitmap
import android.view.View
import android.webkit.CookieManager
import android.webkit.WebChromeClient
import android.webkit.WebResourceError
import android.webkit.WebResourceRequest
import android.webkit.WebSettings
import android.webkit.WebView
import android.webkit.WebViewClient
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMessageCodec
import io.flutter.plugin.platform.PlatformView
import io.flutter.plugin.platform.PlatformViewFactory

/**
 * 内置浏览器：安卓原生 WebView 真打开网页（不跳外部浏览器）。
 * 只放行 http/https；file/content/javascript/data 等一律拦下，
 * 不给网页读本机文件。提取正文走 evaluateJavascript 只读 DOM 文本。
 */
object XiWebViewPlugin {
    fun register(engine: FlutterEngine) {
        engine.platformViewsController.registry.registerViewFactory(
            "xi/webview",
            XiWebViewFactory(engine)
        )
    }
}

private class XiWebViewFactory(private val engine: FlutterEngine) :
    PlatformViewFactory(StandardMessageCodec.INSTANCE) {
    override fun create(context: Context, viewId: Int, args: Any?): PlatformView {
        val params = args as? Map<*, *>
        val initialUrl = params?.get("initialUrl") as? String
        return XiWebView(context, engine, viewId, initialUrl)
    }
}

private const val DESKTOP_UA =
    "Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36"

private fun isWebUrl(url: String?): Boolean {
    if (url.isNullOrBlank()) return false
    val u = url.trim().lowercase()
    return u.startsWith("https://") || u.startsWith("http://")
}

private class XiWebView(
    context: Context,
    engine: FlutterEngine,
    viewId: Int,
    initialUrl: String?
) : PlatformView {
    private val webView = WebView(context)
    private val channel = MethodChannel(
        engine.dartExecutor.binaryMessenger, "xi/webview_$viewId"
    )
    private var disposed = false
    private var mobileUa: String = ""
    private var desktop = false

    init {
        val s = webView.settings
        s.javaScriptEnabled = true
        s.domStorageEnabled = true
        s.allowFileAccess = false
        s.allowContentAccess = false
        s.allowFileAccessFromFileURLs = false
        s.allowUniversalAccessFromFileURLs = false
        s.mixedContentMode = WebSettings.MIXED_CONTENT_COMPATIBILITY_MODE
        s.mediaPlaybackRequiresUserGesture = true
        s.loadsImagesAutomatically = true
        s.useWideViewPort = true
        s.loadWithOverviewMode = true
        s.builtInZoomControls = true
        s.displayZoomControls = false
        s.setSupportZoom(true)
        s.setSupportMultipleWindows(true)
        s.javaScriptCanOpenWindowsAutomatically = true
        // 像电脑浏览器一样能点、能填、能滚、能缩放；默认手机版，可切电脑版
        mobileUa = s.userAgentString ?: ""
        webView.isFocusable = true
        webView.isFocusableInTouchMode = true
        webView.setDownloadListener { url, _, _, _, _ ->
            notify("onDownload", mapOf("url" to (url ?: "")))
        }
        CookieManager.getInstance().setAcceptThirdPartyCookies(webView, false)

        webView.webViewClient = object : WebViewClient() {
            override fun shouldOverrideUrlLoading(
                view: WebView?, request: WebResourceRequest?
            ): Boolean {
                val url = request?.url?.toString()
                // 只在应用里打开普通网页；拨号/商店/文件等外部协议不跟随
                return !isWebUrl(url)
            }

            override fun onPageStarted(view: WebView?, url: String?, favicon: Bitmap?) {
                notify("onPageStarted", mapOf("url" to (url ?: "")))
            }

            override fun onPageFinished(view: WebView?, url: String?) {
                notify(
                    "onPageFinished", mapOf(
                        "url" to (url ?: ""),
                        "title" to (view?.title ?: ""),
                        "canGoBack" to (view?.canGoBack() ?: false),
                        "canGoForward" to (view?.canGoForward() ?: false)
                    )
                )
            }

            override fun onReceivedError(
                view: WebView?, request: WebResourceRequest?, error: WebResourceError?
            ) {
                if (request?.isForMainFrame == true) {
                    notify(
                        "onError", mapOf(
                            "url" to (request.url?.toString() ?: ""),
                            "message" to (error?.description?.toString() ?: "网页打不开")
                        )
                    )
                }
            }
        }
        webView.webChromeClient = object : WebChromeClient() {
            override fun onProgressChanged(view: WebView?, newProgress: Int) {
                notify("onProgress", mapOf("progress" to newProgress))
            }

            override fun onReceivedTitle(view: WebView?, title: String?) {
                notify("onTitle", mapOf("title" to (title ?: "")))
            }

            override fun onCreateWindow(
                view: WebView?, isDialog: Boolean, isUserGesture: Boolean,
                resultMsg: android.os.Message?
            ): Boolean {
                // 网页要开新窗口：像电脑浏览器新标签那样在本标签打开，不丢页
                val transport = resultMsg?.obj as? WebView.WebViewTransport
                val popup = WebView(view?.context ?: webView.context)
                popup.webViewClient = object : WebViewClient() {
                    override fun shouldOverrideUrlLoading(
                        v: WebView?, request: WebResourceRequest?
                    ): Boolean {
                        val url = request?.url?.toString()
                        if (isWebUrl(url)) webView.loadUrl(url!!)
                        return true
                    }
                }
                transport?.webView = popup
                resultMsg?.sendToTarget()
                return true
            }
        }
        webView.setFindListener { active, count, done ->
            if (done) notify(
                "onFindResult",
                mapOf("active" to active, "count" to count)
            )
        }

        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "loadUrl" -> {
                    val url = call.argument<String>("url")
                    if (!isWebUrl(url)) {
                        result.error("bad_url", "只能打开 http/https 网页", null)
                    } else {
                        webView.loadUrl(url!!)
                        result.success(true)
                    }
                }
                "setDesktopMode" -> {
                    desktop = call.argument<Boolean>("enabled") == true
                    val st = webView.settings
                    st.userAgentString = if (desktop) DESKTOP_UA else mobileUa
                    st.useWideViewPort = true
                    st.loadWithOverviewMode = true
                    webView.reload()
                    result.success(desktop)
                }
                "setZoom" -> {
                    val pct = (call.argument<Number>("percent"))?.toInt() ?: 100
                    webView.settings.textZoom = pct.coerceIn(50, 200)
                    result.success(webView.settings.textZoom)
                }
                "find" -> {
                    val q = call.argument<String>("query") ?: ""
                    if (q.isEmpty()) webView.clearMatches()
                    else webView.findAllAsync(q)
                    result.success(true)
                }
                "findNext" -> { webView.findNext(true); result.success(true) }
                "findPrev" -> { webView.findNext(false); result.success(true) }
                "clearFind" -> { webView.clearMatches(); result.success(true) }
                "goBack" -> { if (webView.canGoBack()) webView.goBack(); result.success(webView.canGoBack()) }
                "goForward" -> { if (webView.canGoForward()) webView.goForward(); result.success(webView.canGoForward()) }
                "reload" -> { webView.reload(); result.success(true) }
                "stop" -> { webView.stopLoading(); result.success(true) }
                "extractText" -> {
                    // 只读当前页标题/地址/可见文本，给「发给角色看」用
                    val js = """(function(){try{
                        var root=document.querySelector('article')||document.querySelector('main')||document.body;
                        var text=root?root.innerText:'';
                        return JSON.stringify({title:document.title||'',url:location.href,text:(text||'').slice(0,20000)});
                    }catch(e){return JSON.stringify({title:document.title||'',url:location.href,text:''});}})()"""
                    webView.evaluateJavascript(js) { value ->
                        result.success(value)
                    }
                }
                else -> result.notImplemented()
            }
        }

        if (isWebUrl(initialUrl)) webView.loadUrl(initialUrl!!)
    }

    private fun notify(method: String, args: Map<String, Any>) {
        if (disposed) return
        try {
            channel.invokeMethod(method, args)
        } catch (_: Exception) {
        }
    }

    override fun getView(): View = webView

    override fun dispose() {
        disposed = true
        channel.setMethodCallHandler(null)
        try {
            webView.stopLoading()
            webView.webChromeClient = null
            webView.webViewClient = WebViewClient()
            webView.destroy()
        } catch (_: Exception) {
        }
    }
}

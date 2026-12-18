package app.starveil.starveil

import android.annotation.SuppressLint
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.util.Base64
import android.webkit.RenderProcessGoneDetail
import android.webkit.WebResourceRequest
import android.webkit.WebResourceResponse
import android.webkit.WebSettings
import android.webkit.WebView
import android.webkit.WebViewClient
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayInputStream

internal class VideoPage(private val context: Context) : MethodChannel.MethodCallHandler {
    private var id: Int? = null
    private var view: WebView? = null
    private var pending: MethodChannel.Result? = null

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        if (call.method == "openBrowser") {
            val url = call.argument<String>("url")
            if (url == null || !url.startsWith("https://") || url.length > 8192 ||
                url.any { it <= ' ' || it == '\\' } || Uri.parse(url).host.isNullOrEmpty() ||
                Uri.parse(url).userInfo != null) {
                return result.error("invalid", null, null)
            }
            try {
                val intent = Intent(Intent.ACTION_VIEW, Uri.parse(url))
                    .addCategory(Intent.CATEGORY_BROWSABLE)
                context.startActivity(intent)
                result.success(null)
            } catch (_: RuntimeException) {
                result.error("unavailable", null, null)
            }
            return
        }
        val key = call.argument<Int>("id") ?: return result.error("invalid", null, null)
        try {
            when (call.method) {
                "open" -> {
                    val html = call.argument<String>("html")?.toByteArray(Charsets.UTF_8)
                    if (html == null || html.isEmpty() || html.size > 1024 * 1024) {
                        return result.error("invalid", null, null)
                    }
                    close()
                    id = key
                    open(html)
                    result.success(null)
                }
                "read" -> {
                    val page = view
                    if (page == null || id != key || pending != null) {
                        return result.error("cancelled", null, null)
                    }
                    pending = result
                    page.evaluateJavascript(READ_VIDEO) { value ->
                        if (view === page && pending === result) {
                            pending = null
                            result.success(value)
                        }
                    }
                }
                "close" -> {
                    if (id == key) close()
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        } catch (_: RuntimeException) {
            pending = null
            close()
            result.error("unavailable", null, null)
        }
    }

    // Load only the supplied document with an opaque origin. Do not register a
    // JavaScript bridge or give the page a network, file or content provider.
    @SuppressLint("SetJavaScriptEnabled")
    private fun open(html: ByteArray) {
        val page = WebView(context)
        view = page
        page.settings.apply {
            blockNetworkLoads = true
            allowFileAccess = false
            allowContentAccess = false
            domStorageEnabled = false
            cacheMode = WebSettings.LOAD_NO_CACHE
            setGeolocationEnabled(false)
            javaScriptCanOpenWindowsAutomatically = false
            setSupportMultipleWindows(true)
            mediaPlaybackRequiresUserGesture = true
            javaScriptEnabled = true
        }
        page.webViewClient = object : WebViewClient() {
            override fun shouldOverrideUrlLoading(view: WebView, request: WebResourceRequest) = true

            override fun onRenderProcessGone(view: WebView, detail: RenderProcessGoneDetail): Boolean {
                if (this@VideoPage.view === view) close(rendererGone = true)
                return true
            }

            override fun shouldInterceptRequest(view: WebView, request: WebResourceRequest): WebResourceResponse? {
                if (request.isForMainFrame && request.url.scheme == "data") return null
                return WebResourceResponse("text/plain", "UTF-8", 403, "Blocked", emptyMap(),
                    ByteArrayInputStream(ByteArray(0)))
            }
        }
        page.setDownloadListener { _, _, _, _, _ -> }
        page.loadData(Base64.encodeToString(html, Base64.NO_WRAP), "text/html", "base64")
    }

    fun close(rendererGone: Boolean = false) {
        val page = view
        id = null
        view = null
        pending?.error("cancelled", null, null)
        pending = null
        if (!rendererGone) page?.stopLoading()
        page?.destroy()
    }

    private companion object {
        const val READ_VIDEO = """(()=>{const f=document.querySelector('meta[name="starveil-frame"]')?.content;if(f){const n=document.querySelector(f);if(n?.tagName!=='IFRAME')return null;const u=n.getAttribute('src');return (u&&u!=='about:blank'?u:n.getAttribute('data-src'))||null;}for(const n of document.querySelectorAll('video,video source')){const s=n.getAttribute('src')||n.getAttribute('data-src');if(s&&s.length<=8192)return s;}return null;})()"""
    }
}

package app.starveil.starveil

import android.annotation.SuppressLint
import android.app.Activity
import android.graphics.Bitmap
import android.net.Uri
import android.view.View
import android.view.ViewGroup
import android.webkit.PermissionRequest
import android.webkit.RenderProcessGoneDetail
import android.webkit.WebChromeClient
import android.webkit.WebResourceRequest
import android.webkit.WebResourceResponse
import android.webkit.WebSettings
import android.webkit.WebView
import android.webkit.WebViewClient
import android.widget.FrameLayout
import java.util.concurrent.atomic.AtomicReference
import androidx.webkit.ProfileStore
import androidx.webkit.WebStorageCompat
import androidx.webkit.WebViewCompat
import androidx.webkit.WebViewFeature
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

// Interactive site pages never share a WebView or a profile with the offline resolver.
internal class SitePlayer(private val activity: Activity) : MethodChannel.MethodCallHandler {
    private var id: Int? = null
    private var frame: FrameLayout? = null
    private var view: WebView? = null
    private var custom: View? = null
    private var hide: WebChromeClient.CustomViewCallback? = null
    private var clearing = false
    private var episode: String? = null
    private var resolving = false
    private var resolveOrigin: String? = null
    private val resolved = AtomicReference<Map<String, String>?>(null)
    private var reading: MethodChannel.Result? = null

    private companion object {
        const val RESOLVE_PROFILE = "sv_resolve"
        val AD_MARKERS = listOf("googleads", "googlesyndication", "adtrafficquality", "doubleclick")
        val STATIC_ASSET_EXTS = listOf(
            ".js", ".css", ".html", ".htm", ".json", ".png", ".jpg", ".jpeg",
            ".gif", ".svg", ".webp", ".ico", ".woff", ".woff2", ".wasm", ".ts"
        )
    }

    private fun validHttps(raw: String, limit: Int = 8192): Uri? {
        if (raw.isEmpty() || raw.length > limit || raw.any { it <= ' ' || it == '\\' }) return null
        val uri = Uri.parse(raw)
        return if (uri.scheme == "https" && !uri.host.isNullOrEmpty() && uri.userInfo == null) uri else null
    }

    private fun inspectMediaRequest(request: WebResourceRequest) {
        if (resolved.get() != null) return
        val uri = request.url ?: return
        val raw = uri.toString()
        if (raw.length > 4096 || raw.contains('#') || validHttps(raw, 4096) == null) return
        val lower = raw.lowercase()
        if (AD_MARKERS.any { lower.contains(it) }) return
        val path = (uri.path ?: "").lowercase()
        val format = when {
            path.endsWith(".m3u8") -> "hls"
            path.endsWith(".mp4") || path.endsWith(".webm") || path.endsWith(".m4v") -> "video"
            else -> {
                val range = request.requestHeaders.entries
                    .firstOrNull { it.key.equals("Range", ignoreCase = true) }?.value
                if (range != null && range.startsWith("bytes=", ignoreCase = true) &&
                    STATIC_ASSET_EXTS.none { path.endsWith(it) }) "video"
                else return
            }
        }
        val data = HashMap<String, String>(4)
        data["url"] = raw
        data["format"] = format
        val ref = request.requestHeaders.entries
            .firstOrNull { it.key.equals("Referer", ignoreCase = true) }?.value
        if (ref != null && validHttps(ref, 2048) != null) {
            data["referer"] = ref
        }
        val ua = request.requestHeaders.entries
            .firstOrNull { it.key.equals("User-Agent", ignoreCase = true) }?.value
        if (ua != null && ua.isNotEmpty() && ua.length <= 512 && ua.all { it.code in 32..126 }) {
            data["userAgent"] = ua
        }
        resolved.compareAndSet(null, data)
    }

    private fun profile(call: MethodCall) = call.argument<String>("profile")
        ?.takeIf { Regex("sv[0-9a-f]{64}").matches(it) }

    private fun bounds(call: MethodCall) = FrameLayout.LayoutParams(
        call.argument<Int>("width")!!, call.argument<Int>("height")!!
    ).apply {
        leftMargin = call.argument<Int>("x")!!
        topMargin = call.argument<Int>("y")!!
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        val key = call.argument<Int>("id")
        try {
            if (call.method == "close") {
                if (key != null && key == id) close()
                return result.success(null)
            }
            if (clearing || !WebViewFeature.isFeatureSupported(WebViewFeature.MULTI_PROFILE) ||
                !WebViewFeature.isFeatureSupported(WebViewFeature.DELETE_BROWSING_DATA)) {
                return result.error("unsupported", null, null)
            }
            if (call.method == "clear") {
                val name = profile(call) ?: return result.error("invalid", null, null)
                if (view != null) return result.error("busy", null, null)
                val target = ProfileStore.getInstance().getProfile(name) ?: return result.success(null)
                clearing = true
                WebStorageCompat.deleteBrowsingData(target.webStorage) {
                    clearing = false
                    result.success(null)
                }
                return
            }
            if (key == null) return result.error("invalid", null, null)
            if (call.method == "open" || call.method == "resolve") {
                val name = profile(call) ?: return result.error("invalid", null, null)
                val raw = call.argument<String>("url") ?: return result.error("invalid", null, null)
                val uri = validHttps(raw) ?: return result.error("invalid", null, null)
                val isResolve = call.method == "resolve"
                close()
                id = key
                resolving = isResolve
                if (isResolve) {
                    resolveOrigin = uri.encodedAuthority
                    open(RESOLVE_PROFILE, uri, FrameLayout.LayoutParams(1024, 576), isResolve = true)
                } else {
                    if (call.argument<Boolean>("playback") == true) episode = raw
                    open(name, uri, bounds(call), isResolve = false)
                }
                return result.success(null)
            }
            val page = view
            if (id != key || page == null) return result.error("cancelled", null, null)
            if (resolving) {
                if (call.method != "resource") return result.error("invalid", null, null)
                val current = page.url?.let { validHttps(it) }
                if (current == null || current.encodedAuthority != resolveOrigin) {
                    return result.success(null)
                }
                return result.success(resolved.get())
            }
            when (call.method) {
                "video" -> {
                    val script = call.argument<String>("script")
                    if (episode == null || page.url != episode || script == null || reading != null) {
                        return result.success(null)
                    }
                    reading = result
                    page.evaluateJavascript(script) { value ->
                        if (view === page && reading === result) {
                            reading = null
                            result.success(if (page.url == episode && value.length < 8192) value else null)
                        }
                    }
                }
                "bounds" -> {
                    frame?.layoutParams = bounds(call)
                    result.success(null)
                }
                "reload" -> {
                    exitCustom()
                    page.reload()
                    result.success(true)
                }
                "back" -> {
                    if (custom != null) exitCustom()
                    else if (page.canGoBack()) page.goBack()
                    else return result.success(false)
                    result.success(true)
                }
                else -> result.notImplemented()
            }
        } catch (_: RuntimeException) {
            if (reading === result) reading = null
            if (call.method == "clear") clearing = false
            else if (key != null && id == key) close()
            result.error("unavailable", null, null)
        }
    }

    @SuppressLint("SetJavaScriptEnabled")
    private fun open(
        name: String,
        start: Uri,
        rect: FrameLayout.LayoutParams,
        isResolve: Boolean,
    ) {
        val container = FrameLayout(activity)
        if (isResolve) {
            container.alpha = 0f
            container.isClickable = false
            container.isFocusable = false
        } else {
            container.keepScreenOn = true
        }
        frame = container
        val page = WebView(activity)
        if (!isResolve) page.keepScreenOn = true
        view = page
        WebViewCompat.setProfile(page, name)
        page.settings.apply {
            allowFileAccess = false
            allowContentAccess = false
            setGeolocationEnabled(false)
            mixedContentMode = WebSettings.MIXED_CONTENT_NEVER_ALLOW
            javaScriptCanOpenWindowsAutomatically = false
            setSupportMultipleWindows(true)
            domStorageEnabled = true
            javaScriptEnabled = true
            mediaPlaybackRequiresUserGesture = !isResolve
            if (isResolve) {
                blockNetworkImage = true
                cacheMode = WebSettings.LOAD_NO_CACHE
            }
        }
        fun allowed(uri: Uri) = uri.scheme == "https" &&
            uri.encodedAuthority == start.encodedAuthority && uri.userInfo == null

        page.webViewClient = object : WebViewClient() {
            override fun shouldOverrideUrlLoading(view: WebView, request: WebResourceRequest): Boolean =
                if (request.isForMainFrame) !allowed(request.url)
                else request.url.scheme !in setOf("https", "about", "blob", "data")

            override fun shouldInterceptRequest(
                view: WebView,
                request: WebResourceRequest,
            ): WebResourceResponse? {
                if (isResolve) inspectMediaRequest(request)
                return null
            }

            override fun onPageStarted(view: WebView, url: String, favicon: Bitmap?) {
                if (!allowed(Uri.parse(url))) view.stopLoading()
            }

            override fun onRenderProcessGone(view: WebView, detail: RenderProcessGoneDetail): Boolean {
                if (this@SitePlayer.view === view) close(rendererGone = true)
                return true
            }
        }
        page.webChromeClient = object : WebChromeClient() {
            override fun onPermissionRequest(request: PermissionRequest) = request.deny()

            override fun onShowCustomView(view: View, callback: CustomViewCallback) {
                if (custom != null || this@SitePlayer.view !== page) {
                    callback.onCustomViewHidden()
                    return
                }
                hide = callback
                custom = view
                view.keepScreenOn = true
                val decor = activity.window.decorView as? ViewGroup
                if (decor != null) {
                    decor.addView(view, FrameLayout.LayoutParams(-1, -1))
                } else {
                    container.addView(view, FrameLayout.LayoutParams(-1, -1))
                }
            }

            override fun onHideCustomView() = exitCustom()
        }
        page.setDownloadListener { _, _, _, _, _ -> }
        container.addView(page, FrameLayout.LayoutParams(-1, -1))
        activity.addContentView(container, rect)
        page.loadUrl(start.toString())
    }

    private fun exitCustom() {
        custom?.let { (it.parent as? ViewGroup)?.removeView(it) }
        custom = null
        val callback = hide
        hide = null
        callback?.onCustomViewHidden()
    }

    fun close(rendererGone: Boolean = false) {
        val wasResolving = resolving
        id = null
        episode = null
        resolving = false
        resolveOrigin = null
        resolved.set(null)
        reading?.success(null)
        reading = null
        exitCustom()
        val page = view
        view = null
        frame?.let {
            (it.parent as? ViewGroup)?.removeView(it)
            it.removeAllViews()
        }
        frame = null
        if (!rendererGone) page?.stopLoading()
        page?.destroy()
        if (wasResolving &&
            WebViewFeature.isFeatureSupported(WebViewFeature.MULTI_PROFILE) &&
            WebViewFeature.isFeatureSupported(WebViewFeature.DELETE_BROWSING_DATA)) {
            ProfileStore.getInstance().getProfile(RESOLVE_PROFILE)?.let {
                WebStorageCompat.deleteBrowsingData(it.webStorage) {}
            }
        }
    }
}

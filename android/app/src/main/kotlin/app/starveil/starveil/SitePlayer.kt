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
import android.webkit.WebSettings
import android.webkit.WebView
import android.webkit.WebViewClient
import android.widget.FrameLayout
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
    private var reading: MethodChannel.Result? = null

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
            if (call.method == "open") {
                val name = profile(call) ?: return result.error("invalid", null, null)
                val raw = call.argument<String>("url") ?: return result.error("invalid", null, null)
                val uri = Uri.parse(raw)
                if (raw.length > 8192 || raw.any { it <= ' ' || it == '\\' } ||
                    uri.scheme != "https" || uri.host.isNullOrEmpty() || uri.userInfo != null) {
                    return result.error("invalid", null, null)
                }
                close()
                id = key
                if (call.argument<Boolean>("playback") == true) episode = raw
                open(name, uri, bounds(call))
                return result.success(null)
            }
            val page = view
            if (id != key || page == null) return result.error("cancelled", null, null)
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
    private fun open(name: String, start: Uri, rect: FrameLayout.LayoutParams) {
        val container = FrameLayout(activity)
        frame = container
        val page = WebView(activity)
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
            mediaPlaybackRequiresUserGesture = true
        }
        fun allowed(uri: Uri) = uri.scheme == "https" &&
            uri.encodedAuthority == start.encodedAuthority && uri.userInfo == null

        page.webViewClient = object : WebViewClient() {
            override fun shouldOverrideUrlLoading(view: WebView, request: WebResourceRequest): Boolean =
                if (request.isForMainFrame) !allowed(request.url)
                else request.url.scheme !in setOf("https", "about", "blob", "data")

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
                container.addView(view, FrameLayout.LayoutParams(-1, -1))
            }

            override fun onHideCustomView() = exitCustom()
        }
        page.setDownloadListener { _, _, _, _, _ -> }
        container.addView(page, FrameLayout.LayoutParams(-1, -1))
        activity.addContentView(container, rect)
        page.loadUrl(start.toString())
    }

    private fun exitCustom() {
        custom?.let { frame?.removeView(it) }
        custom = null
        val callback = hide
        hide = null
        callback?.onCustomViewHidden()
    }

    fun close(rendererGone: Boolean = false) {
        id = null
        episode = null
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
    }
}

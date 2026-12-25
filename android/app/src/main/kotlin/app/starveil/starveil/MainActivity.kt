package app.starveil.starveil

import android.Manifest
import android.content.ActivityNotFoundException
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File

class MainActivity : FlutterActivity() {
    companion object {
        private const val REQ_POST_NOTIFICATIONS = 4096
    }

    private var videoPage: VideoPage? = null
    private var channel: MethodChannel? = null
    private var site: SitePlayer? = null
    private var siteChannel: MethodChannel? = null
    private var systemChannel: MethodChannel? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val page = VideoPage(this)
        videoPage = page
        channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "app.starveil/video_page")
        channel?.setMethodCallHandler(page)
        site = SitePlayer(this)
        siteChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "app.starveil/site_player")
        siteChannel?.setMethodCallHandler(site)
        systemChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "app.starveil/system")
        systemChannel?.setMethodCallHandler(::handleSystemCall)
    }

    private fun handleSystemCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "openExternalPlayer" -> {
                val rawUrl = call.argument<String>("url")?.trim().orEmpty()
                if (rawUrl.isEmpty()) {
                    result.success(false)
                    return
                }
                val isHttp = rawUrl.startsWith("http://", ignoreCase = true) ||
                    rawUrl.startsWith("https://", ignoreCase = true)
                val uri: Uri = if (isHttp) {
                    Uri.parse(rawUrl)
                } else {
                    val file = if (rawUrl.startsWith("file://", ignoreCase = true)) {
                        File(Uri.parse(rawUrl).path ?: "")
                    } else {
                        File(rawUrl)
                    }
                    if (!file.exists()) {
                        result.success(false)
                        return
                    }
                    try {
                        FileProvider.getUriForFile(this, "${packageName}.fileprovider", file)
                    } catch (_: Exception) {
                        result.success(false)
                        return
                    }
                }
                val intent = Intent(Intent.ACTION_VIEW).apply {
                    setDataAndType(uri, "video/*")
                    addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                    if (!isHttp) {
                        addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                    }
                    val referer = call.argument<String>("referer")
                    val ua = call.argument<String>("userAgent")
                    val headers = arrayListOf<String>()
                    if (!referer.isNullOrEmpty()) {
                        headers.add("Referer")
                        headers.add(referer)
                    }
                    if (!ua.isNullOrEmpty()) {
                        headers.add("User-Agent")
                        headers.add(ua)
                    }
                    if (headers.isNotEmpty()) {
                        putExtra("headers", headers.toTypedArray())
                    }
                }
                try {
                    val chooser = Intent.createChooser(intent, "选择外部播放器").apply {
                        addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                        if (!isHttp) {
                            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                        }
                    }
                    startActivity(chooser)
                    result.success(true)
                } catch (_: ActivityNotFoundException) {
                    result.success(false)
                } catch (_: Exception) {
                    result.success(false)
                }
            }
            "startDownloadService" -> {
                val title = call.argument<String>("title") ?: "正在下载离线视频"
                val progress = call.argument<Int>("progress") ?: -1
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU &&
                    ContextCompat.checkSelfPermission(this, Manifest.permission.POST_NOTIFICATIONS)
                    != PackageManager.PERMISSION_GRANTED
                ) {
                    ActivityCompat.requestPermissions(
                        this,
                        arrayOf(Manifest.permission.POST_NOTIFICATIONS),
                        REQ_POST_NOTIFICATIONS,
                    )
                }
                if (DownloadForegroundService.isRunning) {
                    DownloadForegroundService.updateNotification(this, title, progress)
                    result.success(true)
                    return
                }
                val intent = Intent(this, DownloadForegroundService::class.java).apply {
                    action = DownloadForegroundService.ACTION_START
                    putExtra(DownloadForegroundService.EXTRA_TITLE, title)
                    putExtra(DownloadForegroundService.EXTRA_PROGRESS, progress)
                }
                try {
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                        startForegroundService(intent)
                    } else {
                        startService(intent)
                    }
                    result.success(true)
                } catch (_: Exception) {
                    result.success(false)
                }
            }
            "stopDownloadService" -> {
                try {
                    stopService(Intent(this, DownloadForegroundService::class.java))
                    result.success(true)
                } catch (_: Exception) {
                    result.success(false)
                }
            }
            "setScreenBrightness" -> {
                val value = call.argument<Double>("value")
                runOnUiThread {
                    val params = window.attributes
                    params.screenBrightness = if (value == null || value < 0.0) {
                        android.view.WindowManager.LayoutParams.BRIGHTNESS_OVERRIDE_NONE
                    } else {
                        value.toFloat().coerceIn(0.01f, 1.0f)
                    }
                    window.attributes = params
                }
                result.success(true)
            }
            else -> result.notImplemented()
        }
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        systemChannel?.setMethodCallHandler(null)
        systemChannel = null
        siteChannel?.setMethodCallHandler(null)
        siteChannel = null
        site?.close()
        site = null
        channel?.setMethodCallHandler(null)
        channel = null
        videoPage?.close()
        videoPage = null
        super.cleanUpFlutterEngine(flutterEngine)
    }
}

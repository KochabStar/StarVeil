package app.starveil.starveil

import android.content.ActivityNotFoundException
import android.content.Intent
import android.net.Uri
import android.os.Build
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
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
                val uri = Uri.parse(rawUrl)
                val intent = Intent(Intent.ACTION_VIEW).apply {
                    setDataAndType(uri, "video/*")
                    addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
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
                    val intent = Intent(this, DownloadForegroundService::class.java).apply {
                        action = DownloadForegroundService.ACTION_STOP
                    }
                    startService(intent)
                    result.success(true)
                } catch (_: Exception) {
                    result.success(false)
                }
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

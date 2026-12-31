package app.starveil.starveil

import android.Manifest
import android.app.PictureInPictureParams
import android.content.ActivityNotFoundException
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.content.res.Configuration
import android.media.AudioAttributes
import android.media.AudioFocusRequest
import android.media.AudioManager
import android.net.Uri
import android.os.BatteryManager
import android.os.Build
import android.util.Rational
import android.view.WindowManager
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
    private val audioManager by lazy { getSystemService(Context.AUDIO_SERVICE) as AudioManager }
    private var focusRequest: AudioFocusRequest? = null
    private var focusRequested = false
    private var noisyRegistered = false
    private val noisyReceiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            if (intent.action == AudioManager.ACTION_AUDIO_BECOMING_NOISY) {
                sendEvent("onAudioInterruption", "noisy")
            }
        }
    }
    private val focusListener = AudioManager.OnAudioFocusChangeListener { change ->
        if (!focusRequested) return@OnAudioFocusChangeListener
        val event = when (change) {
            AudioManager.AUDIOFOCUS_LOSS -> "loss"
            AudioManager.AUDIOFOCUS_LOSS_TRANSIENT -> "lossTransient"
            AudioManager.AUDIOFOCUS_LOSS_TRANSIENT_CAN_DUCK -> "duck"
            AudioManager.AUDIOFOCUS_GAIN -> "gain"
            else -> return@OnAudioFocusChangeListener
        }
        sendEvent("onAudioInterruption", event)
    }

    private fun sendEvent(method: String, value: Any) {
        runOnUiThread { systemChannel?.invokeMethod(method, value) }
    }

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
        if (!noisyRegistered) {
            ContextCompat.registerReceiver(
                this, noisyReceiver, IntentFilter(AudioManager.ACTION_AUDIO_BECOMING_NOISY),
                ContextCompat.RECEIVER_NOT_EXPORTED,
            )
            noisyRegistered = true
        }
    }

    private fun enterPip(call: MethodCall): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O ||
            !packageManager.hasSystemFeature(PackageManager.FEATURE_PICTURE_IN_PICTURE)
        ) return false
        val width = call.argument<Int>("width") ?: 0
        val height = call.argument<Int>("height") ?: 0
        val ratio = when {
            width <= 0 || height <= 0 -> Rational(16, 9)
            width * 100L > height * 239L -> Rational(239, 100)
            height * 100L > width * 239L -> Rational(100, 239)
            else -> Rational(width, height)
        }
        return runCatching {
            enterPictureInPictureMode(PictureInPictureParams.Builder().setAspectRatio(ratio).build())
        }.getOrDefault(false)
    }

    override fun onPictureInPictureModeChanged(
        isInPictureInPictureMode: Boolean, newConfig: Configuration?,
    ) {
        super.onPictureInPictureModeChanged(isInPictureInPictureMode, newConfig)
        sendEvent("onPipChanged", isInPictureInPictureMode)
    }

    private fun batteryStatus(): Map<String, Any> {
        val intent = registerReceiver(null, IntentFilter(Intent.ACTION_BATTERY_CHANGED))
        val level = intent?.getIntExtra(BatteryManager.EXTRA_LEVEL, -1) ?: -1
        val scale = intent?.getIntExtra(BatteryManager.EXTRA_SCALE, 0) ?: 0
        val status = intent?.getIntExtra(BatteryManager.EXTRA_STATUS, -1)
        val present = intent?.getBooleanExtra(BatteryManager.EXTRA_PRESENT, true) == true &&
            scale > 0 && level in 0..scale
        return mapOf(
            "hasBattery" to present,
            "level" to if (present) (level * 100L / scale).toInt() else 0,
            "charging" to (present && (status == BatteryManager.BATTERY_STATUS_CHARGING ||
                status == BatteryManager.BATTERY_STATUS_FULL)),
        )
    }

    @Suppress("DEPRECATION")
    private fun requestFocus(): Boolean {
        if (focusRequested) return true
        val result = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val request = AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN)
                .setAudioAttributes(
                    AudioAttributes.Builder()
                        .setUsage(AudioAttributes.USAGE_MEDIA)
                        .setContentType(AudioAttributes.CONTENT_TYPE_MOVIE)
                        .build(),
                )
                // 让播放器接收降音事件，避免系统与播放器重复降音。
                .setWillPauseWhenDucked(true)
                .setOnAudioFocusChangeListener(focusListener)
                .build()
            focusRequest = request
            audioManager.requestAudioFocus(request)
        } else {
            audioManager.requestAudioFocus(
                focusListener, AudioManager.STREAM_MUSIC, AudioManager.AUDIOFOCUS_GAIN,
            )
        }
        focusRequested = result == AudioManager.AUDIOFOCUS_REQUEST_GRANTED
        if (!focusRequested) focusRequest = null
        return focusRequested
    }

    @Suppress("DEPRECATION")
    private fun abandonFocus() {
        if (!focusRequested) return
        focusRequested = false
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            focusRequest?.let { audioManager.abandonAudioFocusRequest(it) }
            focusRequest = null
        } else {
            audioManager.abandonAudioFocus(focusListener)
        }
    }

    private fun handleSystemCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "enterPictureInPicture" -> result.success(enterPip(call))
            "getBatteryStatus" -> result.success(batteryStatus())
            "setKeepScreenOn" -> runOnUiThread {
                val flag = WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON
                if (call.arguments == true) window.addFlags(flag) else window.clearFlags(flag)
                result.success(true)
            }
            "requestAudioFocus" -> result.success(requestFocus())
            "abandonAudioFocus" -> {
                abandonFocus()
                result.success(true)
            }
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

    private fun releaseSystem() {
        systemChannel?.setMethodCallHandler(null)
        systemChannel = null
        if (noisyRegistered) {
            unregisterReceiver(noisyReceiver)
            noisyRegistered = false
        }
        abandonFocus()
        window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
    }

    override fun onDestroy() {
        releaseSystem()
        super.onDestroy()
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        releaseSystem()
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

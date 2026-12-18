package app.starveil.starveil

import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private var videoPage: VideoPage? = null
    private var channel: MethodChannel? = null
    private var site: SitePlayer? = null
    private var siteChannel: MethodChannel? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val page = VideoPage(this)
        videoPage = page
        channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "app.starveil/video_page")
        channel?.setMethodCallHandler(page)
        site = SitePlayer(this)
        siteChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "app.starveil/site_player")
        siteChannel?.setMethodCallHandler(site)
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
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

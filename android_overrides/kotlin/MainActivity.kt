package app.baatly.baatly

import android.content.Intent
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

// Fingerprint prompt (local_auth) needs a FragmentActivity.
class MainActivity : FlutterFragmentActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "baatly/screen_service")
        ScreenShareService.stopped = { channel.invokeMethod("stopped", null) }
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "start" -> ScreenShareService.start(applicationContext) { problem ->
                    if (problem == null) result.success(true) else result.error("SERVICE", problem, null)
                }
                "stop" -> {
                    applicationContext.stopService(Intent(applicationContext, ScreenShareService::class.java))
                    result.success(true)
                }
                else -> result.notImplemented()
            }
        }
    }
}

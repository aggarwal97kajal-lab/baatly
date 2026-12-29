package app.baatly.baatly

import android.content.Intent
import android.os.Build
import android.view.WindowManager
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

// Fingerprint prompt (local_auth) needs a FragmentActivity.
class MainActivity : FlutterFragmentActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "baatly/privacy").setMethodCallHandler { call, result ->
            if (call.method == "awake") {
                if (call.arguments == true) window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON) else window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                return@setMethodCallHandler result.success(true)
            }
            if (call.method != "hideInRecents") return@setMethodCallHandler result.notImplemented()
            if (Build.VERSION.SDK_INT < 33) return@setMethodCallHandler result.success(false)
            setRecentsScreenshotEnabled(call.arguments != true)
            result.success(true)
        }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "baatly/call_service").setMethodCallHandler { call, result ->
            when (call.method) {
                "start" -> result.success(CallService.start(applicationContext, call.argument<String>("title") ?: "BAATLY", call.argument<String>("text") ?: "Ongoing call", call.argument<Boolean>("video") == true))
                "stop" -> {
                    CallService.stop(applicationContext)
                    result.success(true)
                }
                else -> result.notImplemented()
            }
        }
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

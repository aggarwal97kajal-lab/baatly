package app.baatly.baatly

import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.provider.OpenableColumns
import android.view.WindowManager
import android.webkit.MimeTypeMap
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import kotlin.concurrent.thread

// Fingerprint prompt (local_auth) needs a FragmentActivity.
class MainActivity : FlutterFragmentActivity() {
    companion object {
        const val SHARED = "app.baatly.SHARED"
        const val MAX = 30
        private const val BIGGEST = 2L * 1024 * 1024 * 1024
    }

    /** Shared from another app, until Dart asks for it. */
    private var shared: Intent? = null
    private var taken: Intent? = null
    private var share: MethodChannel? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // Opened again from recent apps, Android repeats the old intent.
        val again = savedInstanceState != null || (intent?.flags ?: 0) and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY != 0
        if (!again && intent?.action == SHARED) shared = intent
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        if (intent.action != SHARED) return
        shared = intent
        share?.invokeMethod("shared", null)
    }

    /** Copies what was shared into BAATLY: the other app lets us read it only for now. */
    private fun copyShared(from: Intent): Map<String, Any> {
        val root = File(cacheDir, "shared")
        root.listFiles()?.filter { System.currentTimeMillis() - it.lastModified() > 3_600_000 }?.forEach { it.deleteRecursively() }
        val dir = File(root, System.nanoTime().toString()).apply { mkdirs() }
        val files = mutableListOf<Map<String, String>>()
        var failed = 0
        val clip = from.clipData
        for (i in 0 until minOf(clip?.itemCount ?: 0, MAX)) {
            val to = File(dir, "$i")
            try {
                val uri: Uri = clip!!.getItemAt(i).uri
                // Never BAATLY's own files: another app could ask for the chats that way.
                require(uri.scheme == "content" && uri.authority?.substringAfterLast('@')?.startsWith(packageName) == false)
                val mime = contentResolver.getType(uri) ?: from.getStringExtra("mime") ?: ""
                contentResolver.openInputStream(uri)!!.use { input ->
                    to.outputStream().use { out ->
                        val part = ByteArray(1 shl 16)
                        var all = 0L
                        while (true) {
                            val n = input.read(part)
                            if (n < 0) break
                            all += n
                            require(all <= BIGGEST)
                            out.write(part, 0, n)
                        }
                    }
                }
                files += mapOf("path" to to.path, "name" to nameOf(uri, mime), "mime" to mime)
            } catch (_: Exception) {
                to.delete()
                failed++
            }
        }
        return mapOf("files" to files, "failed" to failed)
    }

    private fun nameOf(uri: Uri, mime: String): String {
        val given = try {
            contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use { if (it.moveToFirst()) it.getString(0) else null }
        } catch (_: Exception) {
            null
        }
        val name = (given ?: uri.lastPathSegment ?: "file").substringAfterLast('/').ifBlank { "file" }.takeLast(120)
        val end = MimeTypeMap.getSingleton().getExtensionFromMimeType(mime)
        return if (end == null || Regex("\\.[A-Za-z0-9]{1,10}$").containsMatchIn(name)) name else "$name.$end"
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        share = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "baatly/share").apply {
            setMethodCallHandler { call, result ->
                when (call.method) {
                    "take" -> {
                        val s = shared
                        shared = null
                        taken = s
                        result.success(s?.let { mapOf("text" to it.getStringExtra("text"), "count" to (it.clipData?.itemCount ?: 0), "more" to it.getBooleanExtra("more", false)) })
                    }
                    "files" -> {
                        val s = taken ?: return@setMethodCallHandler result.success(null)
                        taken = null
                        thread {
                            val r = try { copyShared(s) } catch (_: Exception) { null }
                            runOnUiThread { result.success(r) }
                        }
                    }
                    else -> result.notImplemented()
                }
            }
        }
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

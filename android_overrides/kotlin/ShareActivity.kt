package app.baatly.baatly

import android.app.Activity
import android.content.ClipData
import android.content.Intent
import android.net.Uri
import android.os.Bundle

/**
 * BAATLY in the share menu of other apps. It shows nothing itself: it hands what was shared to the
 * BAATLY that may already be open. Without it Android would start a second one inside the other app.
 */
class ShareActivity : Activity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        try {
            pass(intent)
        } catch (_: Exception) {
            // Another app made this intent: a broken one must not crash BAATLY.
        }
        finish()
    }

    @Suppress("DEPRECATION")
    private fun pass(from: Intent) {
        val uris: List<Uri> = when (from.action) {
            Intent.ACTION_SEND -> listOfNotNull(from.getParcelableExtra<Uri>(Intent.EXTRA_STREAM))
            Intent.ACTION_SEND_MULTIPLE -> from.getParcelableArrayListExtra<Uri>(Intent.EXTRA_STREAM)?.filterNotNull() ?: emptyList()
            else -> return
        }
        val to = Intent(MainActivity.SHARED).setClass(this, MainActivity::class.java)
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP)
            .putExtra("text", from.getCharSequenceExtra(Intent.EXTRA_TEXT)?.toString()?.take(20_000))
            .putExtra("mime", from.type)
            .putExtra("more", uris.size > MainActivity.MAX)
        val some = uris.take(MainActivity.MAX)
        if (some.isNotEmpty()) {
            to.clipData = ClipData.newRawUri("", some[0]).apply { some.drop(1).forEach { addItem(ClipData.Item(it)) } }
        }
        try {
            startActivity(Intent(to).addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION))
        } catch (_: SecurityException) {
            startActivity(to) // what can't be read is named in the app
        }
    }
}

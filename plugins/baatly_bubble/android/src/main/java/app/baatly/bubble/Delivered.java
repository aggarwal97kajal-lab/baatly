package app.baatly.bubble;

import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;
import java.io.OutputStream;
import java.net.HttpURLConnection;
import java.net.URL;
import java.nio.charset.StandardCharsets;
import org.json.JSONObject;

/**
 * A message has reached this phone: tells the server right here, so its sender has two ticks at once.
 * BAATLY itself takes a second or two to wake up when it is closed. What proves it came with the push.
 */
public class Delivered extends BroadcastReceiver {
    @Override public void onReceive(Context ctx, Intent i) {
        String proof = i.getStringExtra("dt"), url = i.getStringExtra("du");
        if (proof == null || url == null || !url.startsWith("https://")) return;
        PendingResult wait = goAsync();
        new Thread(() -> {
            try {
                JSONObject b = new JSONObject();
                b.put("dt", proof);
                b.put("to", i.getStringExtra("acct"));
                b.put("from", i.getStringExtra("fromId"));
                b.put("msgId", i.getStringExtra("msgId"));
                if (i.getStringExtra("group") != null) b.put("group", i.getStringExtra("group"));
                byte[] body = b.toString().getBytes(StandardCharsets.UTF_8);
                for (int n = 0; n < 2; n++) if (post(url, body)) break;
            } catch (Exception e) {
                // BAATLY says it again when it is awake.
            } finally {
                wait.finish();
            }
        }).start();
    }

    private static boolean post(String url, byte[] body) {
        HttpURLConnection c = null;
        try {
            c = (HttpURLConnection) new URL(url).openConnection();
            c.setConnectTimeout(3000);
            c.setReadTimeout(3000);
            c.setRequestMethod("POST");
            c.setDoOutput(true);
            c.setRequestProperty("content-type", "application/json");
            c.setFixedLengthStreamingMode(body.length);
            try (OutputStream o = c.getOutputStream()) {
                o.write(body);
            }
            return c.getResponseCode() < 500;
        } catch (Exception e) {
            return false;
        } finally {
            if (c != null) c.disconnect();
        }
    }
}

package app.baatly.bubble;

import android.app.Notification;
import android.app.NotificationChannel;
import android.app.NotificationManager;
import android.content.Context;
import android.graphics.Bitmap;
import android.graphics.BitmapFactory;
import android.graphics.BitmapShader;
import android.graphics.Canvas;
import android.graphics.LinearGradient;
import android.graphics.Matrix;
import android.graphics.Paint;
import android.graphics.Shader;
import android.graphics.Typeface;
import android.media.AudioAttributes;
import android.media.AudioManager;
import android.media.MediaPlayer;
import android.net.Uri;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import android.os.VibrationEffect;
import android.os.Vibrator;
import android.service.notification.StatusBarNotification;
import android.view.View;
import android.widget.RemoteViews;

import java.util.List;

import io.flutter.plugin.common.MethodCall;
import io.flutter.plugin.common.MethodChannel;

/**
 * Notification style of a chat: the notification that was just posted (with its buttons) gets
 * a coloured panel with the chat's face and Baatu or Lyra moving in it.
 */
final class Dress {
    private static final Handler H = new Handler(Looper.getMainLooper());
    private static MediaPlayer player;

    /** Posting is not instant: wait for it, at most a second. */
    static void later(Context ctx, MethodCall c, MethodChannel.Result r, int left) {
        NotificationManager nm = ctx.getSystemService(NotificationManager.class);
        int id = ((Number) c.argument("id")).intValue();
        try {
            for (StatusBarNotification s : nm.getActiveNotifications()) {
                if (s.getId() != id || s.getTag() != null || !isNew(s.getNotification(), c.argument("lines"))) continue;
                Notification n = dress(ctx, c, s.getNotification());
                if (c.argument("alert") != Boolean.TRUE) {
                    nm.notify(id, n);
                    r.success(true);
                    return;
                }
                // As a new one: some phones stay quiet when one that is there already changes.
                nm.cancel(id);
                H.postDelayed(() -> {
                    try {
                        nm.notify(id, n);
                        r.success(true);
                    } catch (Exception e) {
                        r.success(false);
                    }
                }, 60);
                return;
            }
        } catch (Exception e) {
            r.success(false); // the plain one stays
            return;
        }
        if (left <= 0) r.success(false);
        else H.postDelayed(() -> later(ctx, c, r, left - 1), 40);
    }

    /** The one just posted, not the one that was there before: that has its look already, or other lines. */
    private static boolean isNew(Notification n, List<String> lines) {
        CharSequence[] has = n.extras.getCharSequenceArray(Notification.EXTRA_TEXT_LINES);
        if (has == null || lines == null || has.length != lines.size()) return false;
        for (int i = 0; i < has.length; i++) if (!has[i].toString().equals(lines.get(i))) return false;
        return true;
    }

    private static Notification dress(Context ctx, MethodCall c, Notification n) {
        int color = ((Number) c.argument("color")).intValue();
        Bitmap face = face(ctx, c);
        List<String> lines = c.argument("lines");
        String title = c.argument("title");
        String last = lines == null || lines.isEmpty() ? "" : lines.get(lines.size() - 1);
        RemoteViews small = views(ctx, R.layout.bb_small, c, color, face, title, last);
        RemoteViews big = views(ctx, R.layout.bb_big, c, color, face, title, lines == null ? "" : String.join("\n", lines));
        Notification.Builder b = Notification.Builder.recoverBuilder(ctx, n);
        b.setStyle(new Notification.DecoratedCustomViewStyle());
        b.setCustomContentView(small);
        b.setCustomBigContentView(big);
        b.setCustomHeadsUpContentView(small); // Android gives it no more height than the small one
        b.setColor(color);
        if (c.argument("alert") == Boolean.TRUE) {
            // The plain one was posted without a sound: this is the one that pops up.
            b.setGroup(c.argument("group"));
            b.setGroupAlertBehavior(Notification.GROUP_ALERT_ALL);
            b.setOnlyAlertOnce(false);
        }
        Notification out = b.build();
        // Android 16 marks what was posted silently, and keeps it silent for good: the mark goes when it may be heard.
        if (c.argument("alert") == Boolean.TRUE) out.flags &= ~(1 << 17); // FLAG_SILENT
        // What the plugin keeps in there (the buttons' data).
        Bundle x = new Bundle(n.extras);
        for (String k : new String[] {Notification.EXTRA_TEMPLATE, Notification.EXTRA_TEXT_LINES, "android.support.v4.app.extra.COMPAT_TEMPLATE", "androidx.core.app.extra.COMPAT_TEMPLATE"}) x.remove(k);
        for (String k : x.keySet()) if (!out.extras.containsKey(k)) copy(x, out.extras, k);
        return out;
    }

    private static void copy(Bundle from, Bundle to, String key) {
        Object v = from.get(key);
        if (v instanceof String) to.putString(key, (String) v);
        else if (v instanceof CharSequence) to.putCharSequence(key, (CharSequence) v);
        else if (v instanceof Boolean) to.putBoolean(key, (Boolean) v);
        else if (v instanceof Integer) to.putInt(key, (Integer) v);
    }

    private static RemoteViews views(Context ctx, int layout, MethodCall c, int color, Bitmap face, String title, String text) {
        RemoteViews v = new RemoteViews(ctx.getPackageName(), layout);
        v.setInt(R.id.bb_back, "setColorFilter", color);
        v.setImageViewBitmap(R.id.bb_face, face);
        v.setTextViewText(R.id.bb_title, title);
        v.setTextViewText(R.id.bb_text, text);
        String who = c.argument("who");
        v.setViewVisibility(R.id.bb_b, "b".equals(who) ? View.VISIBLE : View.GONE);
        v.setViewVisibility(R.id.bb_l, "l".equals(who) ? View.VISIBLE : View.GONE);
        v.setViewVisibility(R.id.bb_d, "d".equals(who) ? View.VISIBLE : View.GONE);
        return v;
    }

    /** Round photo, initials on their colours, or (hidden sender) a plain figure. */
    private static Bitmap face(Context ctx, MethodCall c) {
        int s = 132;
        Bitmap out = Bitmap.createBitmap(s, s, Bitmap.Config.ARGB_8888);
        Canvas g = new Canvas(out);
        Paint p = new Paint(Paint.ANTI_ALIAS_FLAG | Paint.FILTER_BITMAP_FLAG);
        float r = s / 2f;
        String path = c.argument("photo");
        Bitmap b = null;
        if (path != null) {
            BitmapFactory.Options o = new BitmapFactory.Options();
            o.inJustDecodeBounds = true;
            BitmapFactory.decodeFile(path, o);
            o.inSampleSize = Math.max(1, Integer.highestOneBit(Math.max(1, Math.min(o.outWidth, o.outHeight) / s)));
            o.inJustDecodeBounds = false;
            b = BitmapFactory.decodeFile(path, o);
        }
        if (b != null) {
            BitmapShader sh = new BitmapShader(b, Shader.TileMode.CLAMP, Shader.TileMode.CLAMP);
            float k = (float) s / Math.min(b.getWidth(), b.getHeight());
            Matrix m = new Matrix();
            m.setScale(k, k);
            m.postTranslate(r - b.getWidth() * k / 2, r - b.getHeight() * k / 2);
            sh.setLocalMatrix(m);
            p.setShader(sh);
            g.drawCircle(r, r, r, p);
            return out;
        }
        String initials = c.argument("initials");
        if (initials == null) {
            p.setColor(0x33FFFFFF);
            g.drawCircle(r, r, r, p);
            p.setColor(0xFFFFFFFF);
            g.drawCircle(r, r * .78f, r * .27f, p);
            g.drawRoundRect(r * .5f, r * 1.14f, r * 1.5f, r * 1.56f, r * .22f, r * .22f, p);
            return out;
        }
        p.setShader(new LinearGradient(0, 0, s, s, ((Number) c.argument("shade1")).intValue(), ((Number) c.argument("shade2")).intValue(), Shader.TileMode.CLAMP));
        g.drawCircle(r, r, r, p);
        p.setShader(null);
        p.setColor(0xFFFFFFFF);
        p.setTextAlign(Paint.Align.CENTER);
        p.setTextSize(s * .38f);
        p.setTypeface(Typeface.create("sans-serif-medium", Typeface.NORMAL));
        g.drawText(initials, r, r - (p.ascent() + p.descent()) / 2, p);
        return out;
    }

    /** In the designer: hear the sound, feel the vibration. */
    static void tryOut(Context ctx, MethodCall c) {
        String sound = c.argument("sound");
        if (sound != null) play(ctx, sound);
        List<Number> vib = c.argument("vibration");
        if (vib != null) buzz(ctx, waves(vib));
    }

    /** Why a notification on this channel makes no sound. Null: it does. */
    static String quiet(Context ctx, String id) {
        NotificationManager nm = ctx.getSystemService(NotificationManager.class);
        AudioManager am = ctx.getSystemService(AudioManager.class);
        NotificationChannel ch = nm.getNotificationChannel(id);
        if (!nm.areNotificationsEnabled() || ch != null && ch.getImportance() < NotificationManager.IMPORTANCE_DEFAULT) return "off";
        if (am.getRingerMode() != AudioManager.RINGER_MODE_NORMAL) return "silent";
        if (nm.getCurrentInterruptionFilter() > NotificationManager.INTERRUPTION_FILTER_ALL) return "dnd";
        if (am.getStreamVolume(AudioManager.STREAM_NOTIFICATION) == 0) return "volume";
        return ch != null && ch.getSound() == null ? "muted" : null;
    }

    private static long last;

    /** A chat's own vibration, for a notification that was just posted. It keeps to what the phone is set to. */
    static void own(Context ctx, MethodCall c) {
        NotificationManager nm = ctx.getSystemService(NotificationManager.class);
        NotificationChannel ch = nm.getNotificationChannel(c.argument("channel"));
        if (!nm.areNotificationsEnabled() || nm.getCurrentInterruptionFilter() > NotificationManager.INTERRUPTION_FILTER_ALL) return;
        if (ch != null && ch.getImportance() < NotificationManager.IMPORTANCE_DEFAULT) return;
        if (ctx.getSystemService(AudioManager.class).getRingerMode() == AudioManager.RINGER_MODE_SILENT) return;
        long now = android.os.SystemClock.elapsedRealtime();
        if (now - last < 1200) return; // several at once: felt once
        last = now;
        buzz(ctx, waves(c.argument("vibration")));
    }

    private static long[] waves(List<Number> vib) {
        long[] w = new long[vib.size()];
        for (int i = 0; i < w.length; i++) w[i] = vib.get(i).longValue();
        return w;
    }

    private static void play(Context ctx, String sound) {
        MediaPlayer old = player;
        player = null;
        if (old != null) old.release();
        MediaPlayer m = new MediaPlayer();
        try {
            m.setAudioAttributes(new AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_NOTIFICATION).setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION).build());
            m.setDataSource(ctx, sound == null || sound.isEmpty() ? android.provider.Settings.System.DEFAULT_NOTIFICATION_URI : Uri.parse("android.resource://" + ctx.getPackageName() + "/raw/" + sound));
            m.setOnCompletionListener(x -> {
                if (player == x) player = null;
                x.release();
            });
            m.prepare();
            m.start();
            player = m;
        } catch (Exception e) {
            m.release();
        }
    }

    private static void buzz(Context ctx, long[] w) {
        Vibrator v = ctx.getSystemService(Vibrator.class);
        if (v == null || !v.hasVibrator()) return;
        VibrationEffect e = VibrationEffect.createWaveform(w, -1);
        // Said to be a notification: only then does Android allow it while BAATLY is closed.
        if (android.os.Build.VERSION.SDK_INT >= 33) v.vibrate(e, android.os.VibrationAttributes.createForUsage(android.os.VibrationAttributes.USAGE_NOTIFICATION));
        else v.vibrate(e, new AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_NOTIFICATION).build());
    }

    private Dress() {}
}

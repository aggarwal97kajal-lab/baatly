package app.baatly.bubble;

import android.graphics.Bitmap;
import android.graphics.BitmapFactory;
import java.util.ArrayList;
import java.util.List;
import java.util.Map;

import io.flutter.plugin.common.MethodCall;

/** One chat that has a bubble. */
class Chat {
    static class Line {
        final String id, text, who;
        final boolean mine;
        Line(String id, String text, String who, boolean mine) {
            this.id = id;
            this.text = text;
            this.who = who;
            this.mine = mine;
        }
        static Line of(Map<?, ?> m) {
            return new Line(str(m.get("id")), str(m.get("text")), str(m.get("who")), Boolean.TRUE.equals(m.get("me")));
        }
    }

    final String key, title, preview, payload, initials;
    final Bitmap photo;
    final int shade1, shade2;
    /** App lock is on: tapping opens BAATLY, which asks for the fingerprint. */
    final boolean inApp;
    final boolean secure, group;
    final Map<String, Number> colors;
    final List<Line> lines = new ArrayList<>();
    int unread = 1;

    Chat(MethodCall c) {
        key = str(c.argument("key"));
        title = str(c.argument("title"));
        preview = str(c.argument("preview"));
        payload = str(c.argument("payload"));
        initials = str(c.argument("initials"));
        photo = load(c.argument("photo"));
        shade1 = num(c.argument("shade1"));
        shade2 = num(c.argument("shade2"));
        inApp = Boolean.TRUE.equals(c.argument("inApp"));
        secure = Boolean.TRUE.equals(c.argument("secure"));
        group = Boolean.TRUE.equals(c.argument("group"));
        colors = c.argument("colors");
        Map<?, ?> line = c.argument("line");
        if (line != null) lines.add(Line.of(line));
    }

    int color(String name) {
        return num(colors.get(name));
    }

    static String str(Object o) {
        return o == null ? "" : o.toString();
    }

    private static int num(Object o) {
        return o instanceof Number ? ((Number) o).intValue() : 0xFF888888;
    }

    private static Bitmap load(Object path) {
        if (path == null) return null;
        try {
            BitmapFactory.Options o = new BitmapFactory.Options();
            o.inJustDecodeBounds = true;
            BitmapFactory.decodeFile(path.toString(), o);
            o.inSampleSize = Math.max(1, Integer.highestOneBit(Math.max(1, Math.min(o.outWidth, o.outHeight) / 220)));
            o.inJustDecodeBounds = false;
            return BitmapFactory.decodeFile(path.toString(), o);
        } catch (Exception e) {
            return null;
        }
    }
}

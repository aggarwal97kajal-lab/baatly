package app.baatly.bubble;

import android.graphics.Bitmap;
import android.graphics.BitmapFactory;
import java.util.ArrayList;
import java.util.List;
import java.util.Map;

import io.flutter.plugin.common.MethodCall;

/** One chat that has a bubble. */
class Chat {
    /** One message, as bubble_lines.dart describes it. */
    static class Line {
        final Map<Object, Object> m;
        final String id, who;
        String text;
        final boolean mine;
        /** The coloured part, once drawn. */
        android.widget.LinearLayout box;
        /** The tick it was drawn with. */
        int shownTick;
        Line(Map<?, ?> m) {
            this.m = new java.util.HashMap<>(m);
            id = str("id");
            text = str("text");
            who = str("who");
            mine = is("me");
        }
        /** Mine, just written here. */
        static Line sent(String id, String text, boolean waiting) {
            Map<String, Object> m = new java.util.HashMap<>();
            java.util.Calendar c = java.util.Calendar.getInstance();
            int h = c.get(java.util.Calendar.HOUR), min = c.get(java.util.Calendar.MINUTE);
            m.put("id", id);
            int nl = text.startsWith("\u21AA ") ? text.indexOf('\n') : -1;
            if (nl > 0) {
                Map<String, Object> q = new java.util.HashMap<>();
                q.put("text", text.substring(2, nl));
                m.put("quote", q);
            }
            m.put("text", text.substring(nl + 1));
            m.put("me", true);
            m.put("ts", System.currentTimeMillis());
            m.put("tick", waiting ? 0 : 1);
            m.put("time", (h == 0 ? 12 : h) + (min < 10 ? ":0" : ":") + min);
            return new Line(m);
        }
        /** Deleted for everyone. */
        void gone() {
            for (String k : new String[] {"photo", "voice", "card", "quote", "mention", "link", "sticker", "big", "react", "edited", "tag"}) m.remove(k);
            text = "This message was deleted";
            m.put("text", text);
            m.put("faint", true);
        }
        /** Delivered, or seen. True when that is news. */
        boolean ticked(int now) {
            if (!mine || now <= num("tick", 1)) return false;
            m.put("tick", now);
            return true;
        }
        /** In one line, for an answer to it. */
        String brief() {
            if (!text.isEmpty()) return text.split("\n")[0];
            if (is("sticker")) return "Sticker";
            Map<?, ?> p = map("photo"), c = map("card");
            if (p != null) return Boolean.TRUE.equals(p.get("video")) ? "Video" : "Photo";
            if (map("voice") != null) return "Voice message";
            return c != null ? Chat.str(c.get("title")) : "Message";
        }
        long at() { return m.get("ts") instanceof Number ? ((Number) m.get("ts")).longValue() : Long.MAX_VALUE; }
        String str(String k) { return Chat.str(m.get(k)); }
        boolean is(String k) { return Boolean.TRUE.equals(m.get(k)); }
        int num(String k, int or) { return m.get(k) instanceof Number ? ((Number) m.get(k)).intValue() : or; }
        Map<?, ?> map(String k) { return m.get(k) instanceof Map ? (Map<?, ?>) m.get(k) : null; }
    }

    final String key, title, preview, payload, initials;
    final Bitmap photo;
    final int shade1, shade2;
    /** App lock is on: tapping opens BAATLY, which asks for the fingerprint. */
    final boolean inApp;
    final boolean secure, group;
    final Map<String, Number> colors, icons;
    final List<Line> lines = new ArrayList<>();
    int unread = 1;
    /** Came with a message of its own (a reaction doesn't). */
    final boolean fresh;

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
        icons = c.argument("icons");
        Map<?, ?> line = c.argument("line");
        fresh = line != null;
        if (fresh) lines.add(new Line(line));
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

package app.baatly.bubble;

import android.content.Context;
import android.content.Intent;
import android.graphics.Bitmap;
import android.graphics.BitmapFactory;
import android.graphics.Canvas;
import android.graphics.Color;
import android.graphics.Matrix;
import android.graphics.Paint;
import android.graphics.Typeface;
import android.net.Uri;
import android.os.Handler;
import android.os.Looper;
import android.text.TextUtils;
import android.util.LruCache;
import android.view.Gravity;
import android.view.View;
import android.view.ViewGroup;
import android.widget.FrameLayout;
import android.widget.ImageView;
import android.widget.LinearLayout;
import android.widget.TextView;
import java.util.Map;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

/** Draws one message the way BAATLY's own chat does. */
class Look {
    private static final ExecutorService WORK = Executors.newFixedThreadPool(2);
    private static final Handler MAIN = new Handler(Looper.getMainLooper());
    private static final LruCache<String, Bitmap> PICS = new LruCache<String, Bitmap>(24 << 20) {
        @Override protected int sizeOf(String k, Bitmap b) { return b.getByteCount(); }
    };
    private static Typeface regular, medium, semi, icons;
    private static boolean fonts;

    private final Panel panel;
    private final Bubbles all;
    private final Chat chat;

    Look(Panel p, Chat c) {
        panel = p;
        all = p.all;
        chat = c;
        load(all.ctx);
    }

    private static Typeface font(Context c, String path) {
        try { return Typeface.createFromAsset(c.getAssets(), "flutter_assets/" + path); } catch (Exception e) { return null; }
    }

    static void load(Context c) {
        if (fonts) return;
        fonts = true;
        regular = font(c, "assets/fonts/Geist-Regular.ttf");
        medium = font(c, "assets/fonts/Geist-Medium.ttf");
        semi = font(c, "assets/fonts/Geist-SemiBold.ttf");
        icons = font(c, "fonts/MaterialIcons-Regular.otf");
    }

    /** 0 normal, 1 medium, 2 semi-bold. */
    static void type(TextView t, int weight) {
        Typeface f = weight == 0 ? regular : weight == 1 ? medium : semi;
        if (f != null) t.setTypeface(f);
        else if (weight > 0) t.setTypeface(Typeface.create("sans-serif-medium", Typeface.NORMAL));
    }

    private int px(float v) { return all.px(v); }

    static int fade(int color, float a) {
        return Color.argb(Math.round(Color.alpha(color) * a), Color.red(color), Color.green(color), Color.blue(color));
    }

    private TextView text(String s, float size, int color, int weight) {
        TextView t = all.text(s, size, color, false);
        type(t, weight);
        return t;
    }

    private TextView one(String s, float size, int color, int weight, int lines) {
        TextView t = text(s, size, color, weight);
        t.setMaxLines(lines);
        t.setEllipsize(TextUtils.TruncateAt.END);
        return t;
    }

    /** In the app's own icon font. */
    private int code(String name) { return num(chat.icons == null ? null : chat.icons.get(name)); }

    private static String glyph(int code) { return icons == null || code == 0 ? "" : new String(Character.toChars(code)); }

    private View icon(int code, float size, int color) {
        TextView t = all.text(glyph(code), size, color, false);
        if (icons != null) t.setTypeface(icons);
        t.setTextSize(android.util.TypedValue.COMPLEX_UNIT_DIP, size);
        t.setIncludeFontPadding(false);
        t.setGravity(Gravity.CENTER);
        t.setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_NO);
        return t;
    }

    private static LinearLayout.LayoutParams at(int w, int h, int l, int t, int r, int b) {
        LinearLayout.LayoutParams p = new LinearLayout.LayoutParams(w, h);
        p.setMargins(l, t, r, b);
        return p;
    }

    private static final int WRAP = ViewGroup.LayoutParams.WRAP_CONTENT, FILL = ViewGroup.LayoutParams.MATCH_PARENT;

    private LinearLayout stack(boolean across) {
        LinearLayout l = new LinearLayout(all.ctx);
        l.setOrientation(across ? LinearLayout.HORIZONTAL : LinearLayout.VERTICAL);
        return l;
    }

    // ------------------------------------------------------------ the whole message

    /** A row for the list. {@code l.box} is the coloured part. */
    View of(Chat.Line l) {
        String pill = l.str("pill");
        if (!pill.isEmpty()) {
            TextView t = one(pill, 12, chat.color("muted"), 1, 3);
            t.setGravity(Gravity.CENTER);
            t.setPadding(px(13), px(6), px(13), px(6));
            t.setBackground(Bubbles.shape(chat.color("raised"), px(14)));
            LinearLayout.LayoutParams p = at(WRAP, WRAP, px(20), px(8), px(20), px(4));
            p.gravity = Gravity.CENTER_HORIZONTAL;
            t.setLayoutParams(p);
            return t;
        }
        boolean me = l.mine;
        int fg = chat.color(me ? "onAccent" : "text"), strong = me ? fg : chat.color("accent");
        Map<?, ?> photo = l.map("photo");
        boolean sticker = l.is("sticker"), big = l.is("big"), bare = sticker || big;
        int max = Math.round((all.screen().x - px(20)) * .78f), inner = max - px(28);

        LinearLayout box = stack(false);
        l.box = box;
        if (bare) box.setPadding(px(4), px(2), px(4), px(2));
        else {
            box.setBackground(Bubbles.shape(chat.color(me ? "accent" : "inBubble"), px(21)));
            if (photo != null) box.setPadding(px(3), px(3), px(3), px(l.text.isEmpty() ? 3 : 7));
            else box.setPadding(px(15), px(9), px(13), px(8));
        }
        int side = photo != null && !bare ? px(10) : 0;

        String tag = l.str("tag");
        if (!tag.isEmpty()) {
            LinearLayout r = stack(true);
            r.setGravity(Gravity.CENTER_VERTICAL);
            r.addView(icon(tag.equals("Forwarded") ? code("forward") : code("reply"), 14, fade(fg, .6f)));
            TextView t = text(tag, 11.5f, fade(fg, .6f), 0);
            t.setTypeface(t.getTypeface(), Typeface.ITALIC);
            r.addView(t, at(WRAP, WRAP, px(4), 0, 0, 0));
            box.addView(r, at(WRAP, WRAP, side, 0, side, px(3)));
        }
        if (!l.who.isEmpty()) box.addView(one(l.who, 12.5f, l.num("whoColor", chat.color("muted")), 2, 1), at(WRAP, WRAP, side, side / 3, side, px(3)));
        String topic = l.str("topic");
        if (!topic.isEmpty()) box.addView(one(topic, 12.5f, me ? fade(fg, .88f) : l.num("topicColor", strong), 2, 1), at(WRAP, WRAP, side, side / 3, side, px(3)));

        Map<?, ?> quote = l.map("quote"), mention = l.map("mention"), link = l.map("link"), card = l.map("card"), voice = l.map("voice");
        if (quote != null) box.addView(quote(l, quote, fg, strong, inner));
        if (mention != null) mention(box, l, mention, fg);
        if (link != null) box.addView(link(l, link, fg, inner));
        if (card != null) box.addView(card(card, fg), at(WRAP, WRAP, 0, 0, 0, 0));
        if (voice != null) box.addView(voice(l, voice, me, fg, strong), at(WRAP, WRAP, 0, 0, 0, 0));

        View meta = meta(l, bare ? chat.color("muted") : fg);
        if (photo != null) {
            FrameLayout f = photo(l, photo, sticker, max - px(6));
            if (l.text.isEmpty() && !sticker) {
                LinearLayout on = (LinearLayout) meta(l, 0xFFFFFFFF);
                on.setBackground(Bubbles.shape(0x61000000, px(10)));
                on.setPadding(px(7), px(2), px(7), px(2));
                FrameLayout.LayoutParams p = new FrameLayout.LayoutParams(WRAP, WRAP, Gravity.BOTTOM | Gravity.END);
                p.setMargins(0, 0, px(8), px(7));
                f.addView(on, p);
                meta = null;
            }
            box.addView(f, at(WRAP, WRAP, 0, 0, 0, 0));
        }
        if (!l.text.isEmpty()) {
            TextView t = text(l.text, big ? 50 : 16, l.is("faint") ? fade(fg, .7f) : fg, 0);
            if (l.is("faint")) t.setTypeface(t.getTypeface(), Typeface.ITALIC);
            t.setLineSpacing(0, 1.08f);
            t.setMaxWidth(photo != null ? max - px(26) : inner);
            boolean alone = quote == null && mention == null && link == null && photo == null && !big && !l.text.contains("\n");
            if (alone) {
                // One line: the time sits beside it.
                int any = View.MeasureSpec.makeMeasureSpec(0, View.MeasureSpec.UNSPECIFIED);
                meta.measure(any, any);
                if (t.getPaint().measureText(l.text) + meta.getMeasuredWidth() + px(12) <= inner) {
                    LinearLayout r = stack(true);
                    r.setGravity(Gravity.BOTTOM);
                    r.addView(t);
                    r.addView(meta, at(WRAP, WRAP, px(9), 0, 0, px(1.5f)));
                    LinearLayout.LayoutParams p = at(WRAP, WRAP, 0, 0, 0, 0);
                    box.addView(r, p);
                    meta = null;
                }
            }
            if (meta != null) box.addView(t, at(WRAP, WRAP, side, photo != null ? px(6) : 0, side, 0));
        }
        if (meta != null) {
            LinearLayout.LayoutParams p = at(WRAP, WRAP, side, px(3), side, 0);
            p.gravity = Gravity.END;
            box.addView(meta, p);
        }

        LinearLayout row = new SwipeRow(all.ctx, all.dp);
        LinearLayout.LayoutParams b = at(WRAP, WRAP, 0, 0, 0, 0);
        b.gravity = me ? Gravity.END : Gravity.START;
        row.addView(box, b);
        String react = l.str("react");
        if (!react.isEmpty()) {
            TextView t = text(react, 13.5f, chat.color("text"), 1);
            t.setIncludeFontPadding(false);
            t.setPadding(px(8), px(4), px(8), px(4));
            android.graphics.drawable.GradientDrawable d = Bubbles.shape(chat.color("surface"), px(14));
            d.setStroke(px(2), chat.color("bg"));
            t.setBackground(d);
            t.setContentDescription("Reactions: " + react);
            LinearLayout.LayoutParams p = at(WRAP, WRAP, px(12), -px(9), px(12), 0);
            p.gravity = b.gravity;
            row.addView(t, p);
        }
        LinearLayout.LayoutParams p = at(FILL, WRAP, 0, px(4), 0, 0);
        row.setLayoutParams(p);
        return row;
    }

    /** "Edited 5:24 ✓✓" */
    private View meta(Chat.Line l, int color) {
        LinearLayout r = stack(true);
        r.setGravity(Gravity.CENTER_VERTICAL);
        int c = fade(color, .78f);
        r.addView(text((l.is("edited") ? "Edited " : "") + l.str("time"), 11, c, 0));
        if (l.mine && !l.is("faint")) {
            int s = l.num("tick", 1);
            // Just written, with internet: on its way. The clock is for when it has to wait.
            if (s == 0 && all.online() && System.currentTimeMillis() - l.at() < 8000) s = 1;
            int tint = s == 3 ? (color == chat.color("onAccent") ? chat.color("readTick") : 0xFF6FC3FF) : c;
            r.addView(icon(s == 0 ? code("clock") : s == 1 ? code("done") : code("doneAll"), s == 0 ? 13 : 15, tint), at(WRAP, WRAP, px(4), 0, 0, 0));
        }
        return r;
    }

    // ------------------------------------------------------------ what can be in it

    private void tap(View v, String key) {
        if (key.isEmpty()) return;
        v.setOnClickListener(x -> panel.leave(key));
    }

    /** The message or story that this one answers. */
    private View quote(Chat.Line l, Map<?, ?> q, int fg, int strong, int max) {
        LinearLayout r = stack(true);
        r.setBackground(Bubbles.shape(fade(fg, .10f), px(10)));
        r.setClipToOutline(true);
        View bar = new View(all.ctx);
        bar.setBackgroundColor(strong);
        r.addView(bar, new LinearLayout.LayoutParams(px(3), FILL));
        LinearLayout t = stack(false);
        t.setGravity(Gravity.CENTER_VERTICAL);
        t.setPadding(px(10), px(6), px(10), px(7));
        String title = Chat.str(q.get("title")), words = Chat.str(q.get("text"));
        boolean pic = q.get("path") != null || q.get("pic") != null || q.get("bg") != null;
        int room = max - px(23) - (pic ? px(48) : 0);
        if (!title.isEmpty()) {
            TextView a = one(title, 12.5f, strong, 2, 1);
            a.setMaxWidth(room);
            t.addView(a);
            t.setMinimumWidth(Math.min(room, px(150)));
        }
        if (!words.isEmpty()) {
            TextView b = one(words, 12.5f, fade(fg, .85f), 0, 2);
            b.setMaxWidth(room);
            t.addView(b);
        }
        r.addView(t, title.isEmpty() ? new LinearLayout.LayoutParams(WRAP, WRAP) : new LinearLayout.LayoutParams(0, WRAP, 1));
        if (pic) r.addView(picture(l.id + "q", q, px(48), px(54), false), new LinearLayout.LayoutParams(px(48), px(54)));
        tap(r, Chat.str(q.get("open")));
        r.setLayoutParams(at(title.isEmpty() ? WRAP : Math.min(max, px(222)), WRAP, 0, px(2), 0, px(6)));
        return r;
    }

    private void mention(LinearLayout box, Chat.Line l, Map<?, ?> m, int fg) {
        LinearLayout c = stack(false);
        boolean pic = m.get("path") != null || m.get("pic") != null;
        if (pic || m.get("bg") != null) {
            FrameLayout f = new FrameLayout(all.ctx);
            f.setBackground(Bubbles.shape(pic ? fade(fg, .1f) : num(m.get("bg")), px(12)));
            f.setClipToOutline(true);
            if (pic) f.addView(picture(l.id + "m", m, px(210), px(210), false));
            else {
                TextView t = one(Chat.str(m.get("text")), 17, 0xFFFFFFFF, 2, 5);
                t.setGravity(Gravity.CENTER);
                t.setPadding(px(14), px(14), px(14), px(14));
                f.addView(t, new FrameLayout.LayoutParams(FILL, FILL));
            }
            c.addView(f, at(px(210), px(210), 0, px(3), 0, px(7)));
        }
        LinearLayout r = stack(true);
        r.setGravity(Gravity.CENTER_VERTICAL);
        r.addView(icon(code("at"), 15, fade(fg, .8f)));
        TextView t = one(Chat.str(m.get("title")), 13, fade(fg, .85f), 0, 2);
        r.addView(t, at(WRAP, WRAP, px(5), 0, 0, 0));
        c.addView(r);
        String open = Chat.str(m.get("open"));
        if (!open.isEmpty()) c.addView(text("View story", 13.5f, fg, 2), at(WRAP, WRAP, 0, px(4), 0, 0));
        tap(c, open);
        box.addView(c, at(WRAP, WRAP, 0, 0, 0, l.text.isEmpty() ? 0 : px(6)));
    }

    private View link(Chat.Line l, Map<?, ?> m, int fg, int max) {
        boolean pic = m.get("pic") != null, wide = pic && Boolean.TRUE.equals(m.get("wide"));
        int w = Math.min(max, px(270));
        LinearLayout r = stack(!wide);
        r.setBackground(Bubbles.shape(fade(fg, .09f), px(10)));
        r.setClipToOutline(true);
        if (wide) r.addView(picture(l.id + "l", m, w, Math.round(w / 1.91f), false), new LinearLayout.LayoutParams(w, Math.round(w / 1.91f)));
        else if (pic) r.addView(picture(l.id + "l", m, px(78), px(78), false), new LinearLayout.LayoutParams(px(78), px(78)));
        LinearLayout t = stack(false);
        t.setPadding(px(10), px(8), px(10), px(8));
        t.addView(one(Chat.str(m.get("title")), 13.5f, fg, 2, 2));
        String d = Chat.str(m.get("text")), s = Chat.str(m.get("site"));
        if (!d.isEmpty()) t.addView(one(d, 12, fade(fg, .75f), 0, wide ? 2 : 1), at(WRAP, WRAP, 0, px(2), 0, 0));
        if (!s.isEmpty()) t.addView(one(s, 11, fade(fg, .6f), 0, 1), at(WRAP, WRAP, 0, px(3), 0, 0));
        r.addView(t, wide ? new LinearLayout.LayoutParams(w, WRAP) : new LinearLayout.LayoutParams(0, WRAP, 1));
        String url = Chat.str(m.get("url"));
        if (url.startsWith("https://") || url.startsWith("http://")) r.setOnClickListener(v -> {
            try {
                all.ctx.startActivity(new Intent(Intent.ACTION_VIEW, Uri.parse(url)).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK));
                all.collapse();
            } catch (Exception ignored) {}
        });
        r.setLayoutParams(at(w, WRAP, 0, px(3), 0, px(6)));
        return r;
    }

    /** A file, place, poll, call…: opens in BAATLY. */
    private View card(Map<?, ?> m, int fg) {
        LinearLayout r = stack(true);
        r.setGravity(Gravity.CENTER_VERTICAL);
        FrameLayout dot = new FrameLayout(all.ctx);
        dot.setBackground(Bubbles.shape(fade(fg, .12f), px(20)));
        dot.addView(icon(num(m.get("icon")), 20, m.get("warn") != null ? 0xFFE5484D : fg), new FrameLayout.LayoutParams(FILL, FILL));
        r.addView(dot, new LinearLayout.LayoutParams(px(40), px(40)));
        LinearLayout t = stack(false);
        t.addView(one(Chat.str(m.get("title")), 15, fg, 2, 2));
        String s = Chat.str(m.get("sub"));
        if (!s.isEmpty()) t.addView(one(s, 13, fade(fg, .75f), 0, 2));
        r.addView(t, at(WRAP, WRAP, px(11), 0, px(4), 0));
        r.setMinimumWidth(px(170));
        r.setOnClickListener(v -> panel.leave(false));
        return r;
    }

    private View voice(Chat.Line l, Map<?, ?> m, boolean me, int fg, int strong) {
        String path = Chat.str(m.get("path"));
        int secs = num(m.get("secs"));
        LinearLayout r = stack(true);
        r.setGravity(Gravity.CENTER_VERTICAL);
        TextView play = (TextView) icon(code("play"), 24, chat.color(me ? "accent" : "onAccent"));
        play.setBackground(Bubbles.shape(strong, px(19)));
        play.setContentDescription("Play voice message");
        play.setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_YES);
        r.addView(play, new LinearLayout.LayoutParams(px(38), px(38)));
        Wave w = new Wave(all.ctx, fg, all.dp);
        r.addView(w, at(px(142), px(28), px(10), 0, px(8), 0));
        r.addView(text(secs / 60 + ":" + (secs % 60 < 10 ? "0" : "") + secs % 60, 11.5f, fade(fg, .8f), 0));
        play.setOnClickListener(v -> {
            if (path.isEmpty()) panel.leave(false); // not downloaded yet
            else panel.voice.toggle(path, on -> play.setText(glyph(on ? code("pause") : code("play"))), w::at);
        });
        return r;
    }

    /** The same bars as in the app. */
    private static class Wave extends View {
        private final Paint p = new Paint(Paint.ANTI_ALIAS_FLAG);
        private final int color;
        private final float dp;
        private float done;
        Wave(Context c, int color, float dp) {
            super(c);
            this.color = color;
            this.dp = dp;
        }
        void at(float v) {
            done = v;
            invalidate();
        }
        @Override protected void onDraw(Canvas g) {
            float step = getWidth() / 26f, mid = getHeight() / 2f;
            for (int i = 0; i < 26; i++) {
                float h = (float) (6 + 18 * Math.abs(Math.sin(i * .9) * Math.cos(i * .37))) * dp / 2;
                p.setColor(fade(color, i / 26f < done ? 1 : .45f));
                g.drawRoundRect(i * step, mid - h, i * step + 3 * dp, mid + h, 1.5f * dp, 1.5f * dp, p);
            }
        }
    }

    private FrameLayout photo(Chat.Line l, Map<?, ?> m, boolean sticker, int max) {
        double ratio = m.get("ratio") instanceof Number ? ((Number) m.get("ratio")).doubleValue() : 1.33;
        int w = sticker ? px(150) : Math.min(max, px(270)), h = sticker ? w : (int) Math.round(w / ratio);
        FrameLayout f = new FrameLayout(all.ctx);
        if (!sticker) {
            f.setBackground(Bubbles.shape(0x33000000, px(18)));
            f.setClipToOutline(true);
        }
        f.addView(picture(l.id + "p", m, w, h, sticker), new FrameLayout.LayoutParams(w, h));
        if (Boolean.TRUE.equals(m.get("video"))) {
            View p = icon(code("play"), 32, 0xFFFFFFFF);
            p.setBackground(Bubbles.shape(0x80000000, px(26)));
            f.addView(p, new FrameLayout.LayoutParams(px(52), px(52), Gravity.CENTER));
        }
        f.setContentDescription(Boolean.TRUE.equals(m.get("video")) ? "Video" : sticker ? "Sticker" : "Photo");
        f.setOnClickListener(v -> panel.leave(false));
        return f;
    }

    // ------------------------------------------------------------ pictures

    static int num(Object o) { return o instanceof Number ? ((Number) o).intValue() : 0; }

    /** The picture in this phone's storage, else the small copy that came with the message. */
    private ImageView picture(String id, Map<?, ?> m, int w, int h, boolean whole) {
        ImageView v = new ImageView(all.ctx);
        v.setScaleType(whole ? ImageView.ScaleType.FIT_CENTER : ImageView.ScaleType.CENTER_CROP);
        String path = Chat.str(m.get("path"));
        byte[] copy = m.get("pic") instanceof byte[] ? (byte[]) m.get("pic") : null;
        if (path.isEmpty() && copy == null) {
            if (m.get("bg") != null) v.setBackgroundColor(num(m.get("bg")));
            return v;
        }
        // A sticker that moves goes on moving here.
        if (whole && !path.isEmpty() && android.os.Build.VERSION.SDK_INT >= 28) moving(v, path, w);
        String key = id + (path.isEmpty() ? "" : path);
        Bitmap b = PICS.get(key);
        if (b != null) {
            v.setImageBitmap(b);
            return v;
        }
        int turn = num(m.get("rot"));
        WORK.execute(() -> {
            Bitmap x = path.isEmpty() ? null : read(path, null, w, h);
            if (x == null && copy != null) x = read(null, copy, w, h);
            if (x != null && turn % 4 != 0) {
                Matrix t = new Matrix();
                t.postRotate(90 * turn);
                x = Bitmap.createBitmap(x, 0, 0, x.getWidth(), x.getHeight(), t, true);
            }
            if (x == null) return;
            Bitmap done = x;
            PICS.put(key, done);
            MAIN.post(() -> { if (v.getDrawable() == null) v.setImageBitmap(done); });
        });
        return v;
    }

    @android.annotation.TargetApi(28)
    private static void moving(ImageView v, String path, int w) {
        WORK.execute(() -> {
            try {
                android.graphics.drawable.Drawable d = android.graphics.ImageDecoder.decodeDrawable(android.graphics.ImageDecoder.createSource(new java.io.File(path)), (x, info, src) -> {
                    int n = Math.max(1, Math.min(w, info.getSize().getWidth()));
                    x.setTargetSize(n, Math.max(1, n * info.getSize().getHeight() / Math.max(1, info.getSize().getWidth())));
                });
                if (!(d instanceof android.graphics.drawable.AnimatedImageDrawable)) return;
                MAIN.post(() -> {
                    v.setImageDrawable(d);
                    ((android.graphics.drawable.AnimatedImageDrawable) d).start();
                });
            } catch (Exception | OutOfMemoryError e) {
                // The still picture is there.
            }
        });
    }

    private static Bitmap read(String path, byte[] data, int w, int h) {
        try {
            BitmapFactory.Options o = new BitmapFactory.Options();
            o.inJustDecodeBounds = true;
            if (path != null) BitmapFactory.decodeFile(path, o);
            else BitmapFactory.decodeByteArray(data, 0, data.length, o);
            if (o.outWidth <= 0 || o.outHeight <= 0) return null;
            o.inSampleSize = Math.max(1, Integer.highestOneBit(Math.max(1, Math.min(o.outWidth / w, o.outHeight / h))));
            while (o.outWidth / o.inSampleSize > 2400 || o.outHeight / o.inSampleSize > 2400) o.inSampleSize *= 2;
            o.inJustDecodeBounds = false;
            return path != null ? BitmapFactory.decodeFile(path, o) : BitmapFactory.decodeByteArray(data, 0, data.length, o);
        } catch (Exception | OutOfMemoryError e) {
            return null;
        }
    }
}

package app.baatly.bubble;

import android.content.Context;
import android.content.res.ColorStateList;
import android.graphics.Canvas;
import android.os.Build;
import android.text.InputType;
import android.util.TypedValue;
import android.view.Gravity;
import android.view.KeyEvent;
import android.view.View;
import android.view.ViewGroup;
import android.view.WindowManager.LayoutParams;
import android.view.inputmethod.InputMethodManager;
import android.widget.EditText;
import android.widget.ImageView;
import android.widget.LinearLayout;
import android.widget.ScrollView;
import android.widget.TextView;
import android.window.OnBackInvokedCallback;
import android.window.OnBackInvokedDispatcher;
import java.util.HashMap;
import java.util.HashSet;
import java.util.List;
import java.util.Map;
import java.util.Set;

import io.flutter.plugin.common.MethodChannel;

/** A bubble, opened: the heads in a row, and the chat under them. */
class Panel extends LinearLayout {
    final Bubbles all;
    Chat chat;
    private final LinearLayout row, card, list;
    private final ScrollView scroll;
    private final TextView name;
    private final EditText input;
    private final LinearLayout answer;
    /** What I am replying to. */
    private String about = "";
    private final ImageView call;
    private Object back;
    private String shown = "";
    final Voice voice = new Voice();

    Panel(Bubbles b, Chat first) {
        super(b.ctx);
        all = b;
        chat = first;
        Context ctx = b.ctx;
        setOrientation(VERTICAL);
        setFitsSystemWindows(true);
        setClipToPadding(false);
        setOnClickListener(v -> all.collapse());

        row = new LinearLayout(ctx);
        row.setPadding(px(6), px(8), px(6), 0);
        row.setClipChildren(false);
        addView(row, new LayoutParams(-1, px(82)));

        card = new LinearLayout(ctx);
        card.setOrientation(VERTICAL);
        card.setBackground(Bubbles.shape(first.color("bg"), px(24)));
        card.setClipToOutline(true);
        card.setElevation(px(8));
        card.setClickable(true);
        LayoutParams cl = new LayoutParams(-1, 0, 1);
        cl.setMargins(px(10), px(4), px(10), px(12));
        addView(card, cl);

        LinearLayout head = new LinearLayout(ctx);
        head.setGravity(Gravity.CENTER_VERTICAL);
        head.setPadding(px(18), px(10), px(12), px(10));
        Look.load(ctx);
        name = b.text("", 18, first.color("text"), true);
        Look.type(name, 2);
        name.setSingleLine();
        name.setEllipsize(android.text.TextUtils.TruncateAt.END);
        head.addView(name, new LayoutParams(0, -2, 1));
        call = button(R.drawable.bubble_call, "Call", first.color("raised"), first.color("text"), v -> leave(true));
        head.addView(call);
        head.addView(button(R.drawable.bubble_open, "Open in BAATLY", first.color("raised"), first.color("text"), v -> leave(false)));
        card.addView(head);
        View line = new View(ctx);
        line.setBackgroundColor(first.color("line"));
        card.addView(line, new LayoutParams(-1, Math.max(1, px(.8f))));

        scroll = new ScrollView(ctx);
        scroll.setFillViewport(true);
        scroll.setVerticalScrollBarEnabled(false);
        list = new LinearLayout(ctx);
        list.setOrientation(VERTICAL);
        list.setGravity(Gravity.BOTTOM);
        list.setPadding(px(12), px(10), px(12), px(8));
        scroll.addView(list, new ViewGroup.LayoutParams(-1, -2));
        card.addView(scroll, new LayoutParams(-1, 0, 1));
        // The keyboard came up: stay at the last message.
        scroll.addOnLayoutChangeListener((v, l, t, r, bt, ol, ot, or, ob) -> { if (bt - t != ob - ot) down(); });

        answer = new LinearLayout(ctx);
        answer.setGravity(Gravity.CENTER_VERTICAL);
        answer.setVisibility(GONE);
        LayoutParams al = new LayoutParams(-1, -2);
        al.setMargins(px(12), px(6), px(12), 0);
        card.addView(answer, al);

        LinearLayout foot = new LinearLayout(ctx);
        foot.setGravity(Gravity.BOTTOM);
        foot.setPadding(px(12), px(6), px(6), px(12));
        input = new EditText(ctx);
        input.setHint("Message");
        input.setTextSize(TypedValue.COMPLEX_UNIT_SP, 16);
        Look.type(input, 0);
        input.setTextColor(first.color("text"));
        input.setHintTextColor(first.color("muted"));
        input.setBackground(Bubbles.shape(first.color("raised"), px(24)));
        input.setPadding(px(18), px(12), px(18), px(12));
        input.setMinHeight(px(48));
        input.setMaxLines(4);
        input.setInputType(InputType.TYPE_CLASS_TEXT | InputType.TYPE_TEXT_FLAG_CAP_SENTENCES | InputType.TYPE_TEXT_FLAG_MULTI_LINE);
        foot.addView(input, new LayoutParams(0, -2, 1));
        foot.addView(button(R.drawable.bubble_send, "Send", first.color("accent"), first.color("onAccent"), v -> send()));
        card.addView(foot);

        select(first);
    }

    private int px(float v) { return all.px(v); }

    android.view.WindowManager.LayoutParams window() {
        android.view.WindowManager.LayoutParams l = Bubbles.window(-1, -1, android.view.WindowManager.LayoutParams.FLAG_DIM_BEHIND | (chat.secure ? android.view.WindowManager.LayoutParams.FLAG_SECURE : 0));
        l.dimAmount = .5f;
        l.softInputMode = android.view.WindowManager.LayoutParams.SOFT_INPUT_ADJUST_RESIZE | android.view.WindowManager.LayoutParams.SOFT_INPUT_STATE_HIDDEN;
        return l;
    }

    void appear(boolean right) {
        card.setAlpha(0);
        card.setScaleX(.86f);
        card.setScaleY(.86f);
        card.post(() -> {
            card.setPivotX(right ? card.getWidth() : 0);
            card.setPivotY(0);
            card.animate().alpha(1).scaleX(1).scaleY(1).setDuration(210).setInterpolator(new android.view.animation.DecelerateInterpolator(1.8f));
        });
    }

    private ImageView button(int icon, String label, int bg, int fg, OnClickListener tap) {
        ImageView v = new ImageView(all.ctx);
        v.setImageDrawable(all.ctx.getDrawable(icon));
        v.setImageTintList(ColorStateList.valueOf(fg));
        v.setScaleType(ImageView.ScaleType.CENTER);
        v.setBackground(Bubbles.shape(bg, px(24)));
        v.setContentDescription(label);
        v.setOnClickListener(tap);
        LayoutParams l = new LayoutParams(px(46), px(46));
        l.setMargins(px(8), 0, px(4), 0);
        v.setLayoutParams(l);
        return v;
    }

    // ------------------------------------------------------------ which chat

    private void select(Chat c) {
        chat = c;
        c.unread = 0;
        shown = c.key;
        voice.stop();
        reply(null);
        name.setText(c.title);
        call.setVisibility(c.group ? GONE : VISIBLE);
        heads();
        fill(c.lines);
        history(c);
        BaatlyBubblePlugin d = BaatlyBubblePlugin.ready;
        if (d != null) d.channel.invokeMethod("read", args(c));
    }

    /** Everything in the chat as it is now: messages, reactions, ticks. */
    private void history(Chat c) {
        BaatlyBubblePlugin d = BaatlyBubblePlugin.ready;
        if (d == null) return;
        d.channel.invokeMethod("history", args(c), new Reply() {
            @Override public void success(Object o) {
                if (!(o instanceof List) || ((List<?>) o).isEmpty() || !shown.equals(c.key)) return;
                Set<String> have = new HashSet<>();
                Map<String, Integer> ticks = new HashMap<>();
                for (Chat.Line l : chat.lines) if (l.mine) ticks.put(l.id, l.num("tick", 1));
                List<Chat.Line> lines = new java.util.ArrayList<>();
                for (Object x : (List<?>) o) {
                    Chat.Line l = new Chat.Line((Map<?, ?>) x);
                    if (ticks.containsKey(l.id)) l.ticked(ticks.get(l.id)); // never back to fewer
                    lines.add(l);
                    have.add(l.id);
                }
                // Older than all of these: it has scrolled out. Newer: it came meanwhile, and goes to its own place.
                long first = lines.get(0).at();
                for (Chat.Line l : chat.lines) {
                    if (have.contains(l.id) || l.at() < first) continue;
                    int i = lines.size();
                    while (i > 0 && lines.get(i - 1).at() > l.at()) i--;
                    lines.add(i, l);
                }
                chat.lines.clear();
                chat.lines.addAll(lines);
                if (sending > 0) return; // a message is on its way: leave it on screen
                fill(lines);
            }
        });
    }

    // While this is open: did my messages arrive, were they seen?
    private long since;
    private boolean asking;
    private final Runnable ask = this::ticks;

    private void look(long in) {
        removeCallbacks(ask);
        if (isAttachedToWindow()) postDelayed(ask, in);
    }

    /** Often just after opening or sending, then less and less. */
    private long pause() {
        long open = android.os.SystemClock.uptimeMillis() - since;
        return open < 10000 ? 1000 : open < 60000 ? 2000 : open < 600000 ? 5000 : 20000;
    }

    private void ticks() {
        BaatlyBubblePlugin d = BaatlyBubblePlugin.ready;
        boolean open = false;
        for (Chat.Line l : chat.lines) open |= l.mine && l.num("tick", 1) < 3;
        if (d == null || asking || !open || voice.busy()) {
            look(pause());
            return;
        }
        asking = true;
        String key = chat.key;
        d.channel.invokeMethod("ticks", args(chat), new Reply() {
            @Override public void success(Object o) {
                asking = false;
                if (o instanceof Map && chat.key.equals(key) && !voice.busy()) ticked((Map<?, ?>) o);
                look(pause());
            }
            @Override void fail() {
                asking = false;
                look(pause());
            }
        });
    }

    private void ticked(Map<?, ?> now) {
        for (Chat.Line l : chat.lines) if (now.get(l.id) instanceof Number) l.ticked(((Number) now.get(l.id)).intValue());
        for (int i = 0; i < list.getChildCount(); i++) {
            Object t = list.getChildAt(i).getTag();
            if (!(t instanceof Chat.Line)) continue;
            Chat.Line l = (Chat.Line) t;
            Object n = now.get(l.id);
            if (n instanceof Number) l.ticked(((Number) n).intValue());
            if (!l.mine || l.num("tick", 1) == l.shownTick) continue;
            list.removeViewAt(i);
            list.addView(drawn(chat, l), i);
        }
    }

    /** Deleted for everyone while this is open. */
    void gone(String id) {
        for (int i = 0; i < list.getChildCount(); i++) {
            Object t = list.getChildAt(i).getTag();
            if (!(t instanceof Chat.Line) || !((Chat.Line) t).id.equals(id) || ((Chat.Line) t).mine) continue;
            if (voice.busy()) voice.stop();
            Chat.Line l = (Chat.Line) t;
            l.gone();
            list.removeViewAt(i);
            list.addView(drawn(chat, l), i);
            return;
        }
    }

    private static Map<String, Object> args(Chat c) {
        Map<String, Object> a = new HashMap<>();
        a.put("payload", c.payload);
        return a;
    }

    /** A message came while this is open. */
    void arrived(Chat c, boolean here) {
        if (here) {
            chat = c;
            if (c.fresh) {
                add(c.lines.get(c.lines.size() - 1));
                down();
            }
            history(c); // it may be a reaction, or change something above
        }
        heads();
    }

    void heads() {
        row.removeAllViews();
        for (Chat c : all.chats) {
            boolean on = c.key.equals(chat.key);
            View v = new View(all.ctx) {
                @Override protected void onDraw(Canvas g) {
                    float d = all.dp, m = getWidth() / 2f;
                    Face.head(g, c, m, m, 26 * d, d);
                    if (on) Face.mark(g, m + 18 * d, m + 18 * d, d);
                    Face.badge(g, c.unread, m + 18 * d, m - 19 * d, d);
                }
            };
            v.setAlpha(on ? 1 : .72f);
            v.setContentDescription(c.title);
            v.setOnClickListener(x -> { if (on) all.collapse(); else select(c); });
            row.addView(v, new LayoutParams(px(68), px(70)));
        }
    }

    // ------------------------------------------------------------ messages

    private void fill(List<Chat.Line> lines) {
        if (voice.busy()) return;
        list.removeAllViews();
        for (Chat.Line l : lines) add(l);
        down();
    }

    /** Messages that are being sent right now. */
    private int sending;

    private View add(Chat.Line l) {
        View v = drawn(chat, l);
        list.addView(v);
        return v;
    }

    private View drawn(Chat c, Chat.Line l) {
        View v = new Look(this, c).of(l);
        v.setTag(l);
        if (v instanceof SwipeRow && !l.id.isEmpty() && !l.is("faint")) ((SwipeRow) v).then = () -> reply(l);
        l.shownTick = l.num("tick", 1);
        return v;
    }

    /** Swiped: the next message answers this one. Null: no longer. */
    private void reply(Chat.Line l) {
        answer.removeAllViews();
        about = l == null ? "" : l.brief();
        answer.setVisibility(about.isEmpty() ? GONE : VISIBLE);
        if (about.isEmpty()) return;
        answer.setBackground(Bubbles.shape(chat.color("raised"), px(18)));
        answer.setPadding(px(15), px(8), px(4), px(8));
        LinearLayout t = new LinearLayout(all.ctx);
        t.setOrientation(VERTICAL);
        t.addView(all.text(l.mine ? "You" : l.who.isEmpty() ? chat.title : l.who, 13, chat.color("accent"), true));
        TextView w = all.text(about, 14, chat.color("text"), false);
        w.setSingleLine();
        w.setEllipsize(android.text.TextUtils.TruncateAt.END);
        t.addView(w);
        answer.addView(t, new LayoutParams(0, -2, 1));
        TextView x = all.text("\u2715", 17, chat.color("muted"), false);
        x.setGravity(Gravity.CENTER);
        x.setContentDescription("No reply");
        x.setOnClickListener(v -> reply(null));
        answer.addView(x, new LayoutParams(px(44), px(40)));
        input.requestFocus();
        ((InputMethodManager) all.ctx.getSystemService(Context.INPUT_METHOD_SERVICE)).showSoftInput(input, 0);
    }

    private void down() {
        scroll.post(() -> scroll.scrollTo(0, list.getHeight()));
    }

    private void send() {
        String s = input.getText().toString().trim();
        if (s.isEmpty()) return;
        input.setText("");
        put(chat, about.isEmpty() ? s : "\u21AA " + about + "\n" + s);
        reply(null);
    }

    private void put(Chat to, String s) {
        View row = add(Chat.Line.sent("", s, true));
        sending++;
        down();
        BaatlyBubblePlugin d = BaatlyBubblePlugin.ready;
        Map<String, Object> a = args(to);
        a.put("text", s);
        Reply r = new Reply() {
            @Override public void success(Object o) {
                if (o != null) {
                    Chat now = all.find(to.key);
                    Chat.Line l = Chat.Line.sent(o.toString(), s, false);
                    (now == null ? to : now).lines.add(l);
                    sending--;
                    since = android.os.SystemClock.uptimeMillis();
                    look(700);
                    int i = list.indexOfChild(row);
                    if (i < 0) return;
                    list.removeViewAt(i);
                    list.addView(drawn(to, l), i);
                } else fail();
            }
            @Override void fail() {
                sending--;
                LinearLayout box = (LinearLayout) ((LinearLayout) row).getChildAt(0);
                TextView again = all.text("Not sent. Tap to try again", 12.5f, to.color("onAccent"), true);
                box.addView(again);
                box.setOnClickListener(v -> {
                    list.removeView(row);
                    put(to, s);
                });
                down();
            }
        };
        if (d == null) r.fail();
        else d.channel.invokeMethod("reply", a, r);
    }

    private static class Reply implements MethodChannel.Result {
        @Override public void success(Object o) {}
        @Override public void error(String c, String m, Object d) { fail(); }
        @Override public void notImplemented() { fail(); }
        void fail() {}
    }

    // ------------------------------------------------------------ out of here

    void leave(boolean calling) {
        BaatlyBubblePlugin.openApp(all.ctx, chat.key, calling);
        all.collapse(); // the app coming up clears the bubbles
    }

    /** To something else in the app: a story. */
    void leave(String key) {
        BaatlyBubblePlugin.openApp(all.ctx, key, false);
        all.collapse();
    }

    @Override public boolean dispatchKeyEvent(KeyEvent e) {
        if (e.getKeyCode() == KeyEvent.KEYCODE_BACK) {
            if (e.getAction() == KeyEvent.ACTION_UP && !e.isCanceled()) all.collapse();
            return true;
        }
        return super.dispatchKeyEvent(e);
    }

    @Override protected void onAttachedToWindow() {
        super.onAttachedToWindow();
        since = android.os.SystemClock.uptimeMillis();
        look(300);
        if (Build.VERSION.SDK_INT >= 33) {
            OnBackInvokedDispatcher d = findOnBackInvokedDispatcher();
            if (d == null) return;
            OnBackInvokedCallback c = all::collapse;
            back = c;
            d.registerOnBackInvokedCallback(OnBackInvokedDispatcher.PRIORITY_DEFAULT, c);
        }
    }

    @Override protected void onDetachedFromWindow() {
        removeCallbacks(ask);
        voice.stop();
        if (Build.VERSION.SDK_INT >= 33 && back != null) {
            OnBackInvokedDispatcher d = findOnBackInvokedDispatcher();
            if (d != null) d.unregisterOnBackInvokedCallback((OnBackInvokedCallback) back);
            back = null;
        }
        ((InputMethodManager) all.ctx.getSystemService(Context.INPUT_METHOD_SERVICE)).hideSoftInputFromWindow(getWindowToken(), 0);
        super.onDetachedFromWindow();
    }
}

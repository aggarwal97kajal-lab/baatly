package app.baatly.bubble;

import android.animation.ValueAnimator;
import android.content.BroadcastReceiver;
import android.content.ComponentCallbacks;
import android.content.Context;
import android.content.Intent;
import android.content.IntentFilter;
import android.content.res.Configuration;
import android.graphics.Canvas;
import android.graphics.PixelFormat;
import android.graphics.Point;
import android.graphics.Typeface;
import android.graphics.drawable.GradientDrawable;
import android.os.Build;
import android.os.Handler;
import android.os.Looper;
import android.text.TextUtils;
import android.util.TypedValue;
import android.view.Gravity;
import android.view.HapticFeedbackConstants;
import android.view.MotionEvent;
import android.view.VelocityTracker;
import android.view.View;
import android.view.ViewConfiguration;
import android.view.WindowManager;
import android.view.WindowManager.LayoutParams;
import android.view.animation.OvershootInterpolator;
import android.widget.FrameLayout;
import android.widget.ImageView;
import android.widget.LinearLayout;
import android.widget.TextView;
import java.util.ArrayList;
import java.util.List;

/** The heads that float over other apps. Tapped, they open into {@link Panel}. */
class Bubbles {
    private static Bubbles it;
    static boolean exists() { return it != null; }
    static Bubbles get(Context c) {
        if (it == null) it = new Bubbles(c.getApplicationContext());
        return it;
    }

    private static final int MOST = 5;

    final Context ctx;

    boolean online() {
        try {
            return ((android.net.ConnectivityManager) ctx.getSystemService(Context.CONNECTIVITY_SERVICE)).getActiveNetwork() != null;
        } catch (Exception e) {
            return true;
        }
    }

    final WindowManager wm;
    final float dp;
    final List<Chat> chats = new ArrayList<>(); // newest first
    private final Handler main = new Handler(Looper.getMainLooper());

    private Stack stack;
    private LayoutParams at;
    private boolean right = true;
    private float height = .28f; // how far down the screen, 0..1
    private ValueAnimator slide;

    private View note;
    private final Runnable hideNote = this::dropNote;
    private FrameLayout bin;
    private ImageView binDot;
    private Panel panel;

    private Bubbles(Context c) {
        ctx = c;
        wm = (WindowManager) c.getSystemService(Context.WINDOW_SERVICE);
        dp = c.getResources().getDisplayMetrics().density;
        c.registerComponentCallbacks(new ComponentCallbacks() {
            @Override public void onConfigurationChanged(Configuration n) {
                main.post(() -> {
                    if (panel != null) collapse();
                    else if (stack != null) snap(false);
                });
            }
            @Override public void onLowMemory() {}
        });
        // Home or recents: the open chat folds back into its bubble.
        BroadcastReceiver home = new BroadcastReceiver() {
            @Override public void onReceive(Context x, Intent i) { if (panel != null) collapse(); }
        };
        try {
            IntentFilter f = new IntentFilter(Intent.ACTION_CLOSE_SYSTEM_DIALOGS);
            f.addAction(Intent.ACTION_SCREEN_OFF);
            if (Build.VERSION.SDK_INT >= 33) c.registerReceiver(home, f, Context.RECEIVER_NOT_EXPORTED);
            else c.registerReceiver(home, f);
        } catch (Exception ignored) {}
    }

    int px(float v) { return Math.round(v * dp); }

    Point screen() {
        Point p = new Point();
        if (Build.VERSION.SDK_INT >= 30) {
            android.graphics.Rect b = wm.getMaximumWindowMetrics().getBounds();
            p.set(b.width(), b.height());
        } else wm.getDefaultDisplay().getRealSize(p);
        return p;
    }

    /** A see-through window over everything. */
    static LayoutParams window(int w, int h, int flags) {
        LayoutParams l = new LayoutParams(w, h, LayoutParams.TYPE_APPLICATION_OVERLAY, flags | LayoutParams.FLAG_HARDWARE_ACCELERATED, PixelFormat.TRANSLUCENT);
        l.gravity = Gravity.TOP | Gravity.LEFT;
        l.setTitle("BAATLY bubble");
        return l;
    }

    private static LayoutParams floating(int w, int h, int more) {
        LayoutParams l = window(w, h, LayoutParams.FLAG_NOT_FOCUSABLE | LayoutParams.FLAG_NOT_TOUCH_MODAL | LayoutParams.FLAG_LAYOUT_IN_SCREEN | LayoutParams.FLAG_LAYOUT_NO_LIMITS | more);
        if (Build.VERSION.SDK_INT >= 28) l.layoutInDisplayCutoutMode = LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_SHORT_EDGES;
        if (Build.VERSION.SDK_INT >= 30) l.setFitInsetsTypes(0);
        return l;
    }

    // ------------------------------------------------------------ messages

    String show(Chat c) {
        Chat old = find(c.key);
        if (old != null) {
            c.lines.addAll(0, old.lines);
            c.unread = old.unread + 1;
        }
        if (panel != null) {
            boolean here = panel.chat.key.equals(c.key);
            if (old != null) chats.set(chats.indexOf(old), c);
            else {
                if (chats.size() >= MOST) for (int i = chats.size() - 1; i >= 0; i--) if (chats.get(i) != panel.chat) { chats.remove(i); break; }
                chats.add(c);
            }
            if (here) c.unread = 0;
            panel.arrived(c, here);
            return here ? "open" : "shown";
        }
        if (old != null) chats.remove(old);
        chats.add(0, c);
        while (chats.size() > MOST) chats.remove(chats.size() - 1);
        if (stack == null) addStack(true);
        else {
            stack.invalidate();
            stack.animate().scaleX(1.12f).scaleY(1.12f).setDuration(120).withEndAction(() -> { if (stack != null) stack.animate().scaleX(1).scaleY(1).setDuration(180); });
        }
        note(c);
        return "shown";
    }

    Chat find(String key) {
        for (Chat c : chats) if (c.key.equals(key)) return c;
        return null;
    }

    /** Deleted for everyone. */
    void gone(String key, String id) {
        Chat c = find(key);
        if (c == null) return;
        for (Chat.Line l : c.lines) if (l.id.equals(id) && !l.mine) l.gone();
        dropNote();
        if (panel != null && panel.chat == c) panel.gone(id);
    }

    void remove(String key) {
        Chat c = find(key);
        if (c == null) return;
        if (panel != null && panel.chat == c) return; // being read right now
        chats.remove(c);
        dropNote();
        if (chats.isEmpty()) removeAll();
        else if (panel != null) panel.heads();
        else if (stack != null) stack.invalidate();
    }

    void removeAll() {
        chats.clear();
        dropNote();
        dropBin();
        if (slide != null) slide.cancel();
        drop(stack);
        stack = null;
        if (panel != null) drop(panel);
        panel = null;
    }

    void drop(View v) {
        if (v == null) return;
        try { wm.removeViewImmediate(v); } catch (Exception ignored) {}
    }

    // ------------------------------------------------------------ the heads

    private class Stack extends View {
        private float downX, downY;
        private int fromX, fromY;
        private boolean dragging, over;
        private VelocityTracker speed;

        Stack() {
            super(ctx);
            setContentDescription("BAATLY chat bubble");
        }

        /** Dragging it off the side of the screen is not the "back" swipe. */
        @Override protected void onLayout(boolean changed, int l, int t, int r, int b) {
            super.onLayout(changed, l, t, r, b);
            if (Build.VERSION.SDK_INT >= 29) setSystemGestureExclusionRects(java.util.Collections.singletonList(new android.graphics.Rect(0, 0, r - l, b - t)));
        }

        @Override protected void onDraw(Canvas g) {
            float c = getWidth() / 2f, r = 31 * dp;
            int n = Math.min(3, chats.size()), total = 0;
            for (Chat x : chats) total += x.unread;
            for (int i = n - 1; i >= 0; i--) Face.head(g, chats.get(i), c + (right ? -1 : 1) * i * 4.5f * dp, c + i * 2 * dp, r - i * 1.5f * dp, dp);
            Face.mark(g, c + 21 * dp, c + 22 * dp, dp);
            Face.badge(g, total, c + 21 * dp, c - 23 * dp, dp);
        }

        @Override public boolean onTouchEvent(MotionEvent e) {
            switch (e.getActionMasked()) {
                case MotionEvent.ACTION_DOWN:
                    if (slide != null) slide.cancel();
                    downX = e.getRawX();
                    downY = e.getRawY();
                    fromX = at.x;
                    fromY = at.y;
                    dragging = over = false;
                    speed = VelocityTracker.obtain();
                    animate().scaleX(.93f).scaleY(.93f).setDuration(90);
                    return true;
                case MotionEvent.ACTION_MOVE:
                    float dx = e.getRawX() - downX, dy = e.getRawY() - downY;
                    MotionEvent raw = MotionEvent.obtain(e);
                    raw.setLocation(e.getRawX(), e.getRawY());
                    if (speed != null) speed.addMovement(raw);
                    raw.recycle();
                    if (!dragging && Math.hypot(dx, dy) > ViewConfiguration.get(ctx).getScaledTouchSlop()) {
                        dragging = true;
                        dropNote();
                        addBin();
                    }
                    if (dragging) {
                        at.x = fromX + Math.round(dx);
                        at.y = fromY + Math.round(dy);
                        boolean was = over;
                        over = pull(e);
                        if (over != was) {
                            if (over) performHapticFeedback(HapticFeedbackConstants.LONG_PRESS);
                            if (binDot != null) binDot.animate().scaleX(over ? 1.25f : 1).scaleY(over ? 1.25f : 1).setDuration(140);
                        }
                        move();
                    }
                    return true;
                case MotionEvent.ACTION_UP:
                case MotionEvent.ACTION_CANCEL:
                    animate().scaleX(1).scaleY(1).setDuration(120);
                    float v = 0;
                    if (speed != null) {
                        speed.computeCurrentVelocity(1000);
                        v = speed.getXVelocity();
                        speed.recycle();
                        speed = null;
                    }
                    dropBin();
                    if (over) {
                        removeAll();
                        return true;
                    }
                    if (dragging) {
                        right = at.x + at.width / 2f + v * .12f > screen().x / 2f;
                        height = (float) at.y / screen().y;
                        invalidate();
                        snap(true);
                    } else if (e.getActionMasked() == MotionEvent.ACTION_UP) performClick();
                    return true;
            }
            return true;
        }

        @Override public boolean performClick() {
            super.performClick();
            if (!chats.isEmpty()) open(chats.get(0));
            return true;
        }

        /** Close to the ✕ the bubble jumps onto it. */
        private boolean pull(MotionEvent e) {
            if (binDot == null || binDot.getWidth() == 0) return false;
            int[] b = new int[2];
            binDot.getLocationOnScreen(b);
            float cx = b[0] + binDot.getWidth() / 2f, cy = b[1] + binDot.getHeight() / 2f;
            if (Math.hypot(e.getRawX() - cx, e.getRawY() - cy) > 78 * dp) return false;
            at.x = Math.round(cx - at.width / 2f);
            at.y = Math.round(cy - at.height / 2f);
            return true;
        }
    }

    private void addStack(boolean pop) {
        int s = px(84);
        at = floating(s, s, 0);
        Point p = screen();
        at.x = right ? p.x - s + px(5) : -px(5);
        at.y = top(height, p, s);
        Stack v = new Stack();
        wm.addView(v, at);
        stack = v;
        if (pop) {
            v.setScaleX(.2f);
            v.setScaleY(.2f);
            v.animate().scaleX(1).scaleY(1).setDuration(360).setInterpolator(new OvershootInterpolator(1.6f));
        }
    }

    private int top(float h, Point p, int s) {
        return Math.max(px(28), Math.min(p.y - s - px(70), Math.round(h * p.y)));
    }

    private void move() {
        if (stack != null) try { wm.updateViewLayout(stack, at); } catch (Exception ignored) {}
    }

    /** To the nearest side. */
    private void snap(boolean smooth) {
        Point p = screen();
        int x0 = at.x, y0 = at.y, x1 = right ? p.x - at.width + px(5) : -px(5), y1 = top(height, p, at.height);
        if (!smooth) {
            at.x = x1;
            at.y = y1;
            move();
            return;
        }
        slide = ValueAnimator.ofFloat(0, 1).setDuration(380);
        slide.setInterpolator(new OvershootInterpolator(.9f));
        slide.addUpdateListener(a -> {
            float k = (float) a.getAnimatedValue();
            at.x = Math.round(x0 + (x1 - x0) * k);
            at.y = Math.round(y0 + (y1 - y0) * k);
            move();
        });
        slide.start();
    }

    // ------------------------------------------------------------ the words next to it

    TextView text(String s, float size, int color, boolean strong) {
        TextView t = new TextView(ctx);
        t.setText(s);
        t.setTextSize(TypedValue.COMPLEX_UNIT_SP, size);
        t.setTextColor(color);
        if (strong) t.setTypeface(Typeface.create("sans-serif-medium", Typeface.NORMAL));
        return t;
    }

    static GradientDrawable shape(int color, float r) {
        GradientDrawable d = new GradientDrawable();
        d.setColor(color);
        d.setCornerRadius(r);
        return d;
    }

    private void note(Chat c) {
        dropNote();
        if (c.preview.isEmpty()) return;
        LinearLayout box = new LinearLayout(ctx);
        box.setOrientation(LinearLayout.VERTICAL);
        box.setPadding(px(14), px(9), px(14), px(10));
        box.setBackground(shape(c.color("surface"), px(18)));
        box.setElevation(px(6));
        TextView a = text(c.title, 13.5f, c.color("text"), true), b = text(c.preview, 14.5f, c.color("text"), false);
        a.setSingleLine();
        a.setEllipsize(TextUtils.TruncateAt.END);
        b.setMaxLines(2);
        b.setEllipsize(TextUtils.TruncateAt.END);
        int max = Math.min(px(236), screen().x - px(110));
        a.setMaxWidth(max);
        b.setMaxWidth(max);
        box.addView(a);
        box.addView(b);
        FrameLayout f = new FrameLayout(ctx); // room for the shadow
        f.setPadding(px(8), px(8), px(8), px(12));
        f.setClipToPadding(false);
        f.addView(box);
        LayoutParams l = floating(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT, c.secure ? LayoutParams.FLAG_SECURE : 0);
        l.gravity = Gravity.TOP | (right ? Gravity.RIGHT : Gravity.LEFT);
        l.x = px(74);
        l.y = at.y + px(4);
        f.setOnClickListener(v -> open(c));
        try { wm.addView(f, l); } catch (Exception e) { return; }
        note = f;
        f.setAlpha(0);
        f.setTranslationX((right ? 1 : -1) * px(14));
        f.animate().alpha(1).translationX(0).setDuration(200);
        main.postDelayed(hideNote, 4500);
    }

    private void dropNote() {
        main.removeCallbacks(hideNote);
        drop(note);
        note = null;
    }

    // ------------------------------------------------------------ throw it away

    private void addBin() {
        dropBin();
        bin = new FrameLayout(ctx);
        bin.setBackground(new GradientDrawable(GradientDrawable.Orientation.BOTTOM_TOP, new int[]{0xB3000000, 0x00000000}));
        binDot = new ImageView(ctx);
        binDot.setImageDrawable(ctx.getDrawable(R.drawable.bubble_close));
        binDot.setScaleType(ImageView.ScaleType.CENTER);
        GradientDrawable d = shape(0x99120E0C, px(40));
        d.setStroke(px(2), 0xE6FFFFFF);
        binDot.setBackground(d);
        FrameLayout.LayoutParams c = new FrameLayout.LayoutParams(px(60), px(60), Gravity.BOTTOM | Gravity.CENTER_HORIZONTAL);
        c.bottomMargin = px(72);
        bin.addView(binDot, c);
        LayoutParams l = floating(LayoutParams.MATCH_PARENT, px(220), LayoutParams.FLAG_NOT_TOUCHABLE);
        l.gravity = Gravity.BOTTOM | Gravity.LEFT;
        try { wm.addView(bin, l); } catch (Exception e) { bin = null; binDot = null; return; }
        bin.setAlpha(0);
        bin.animate().alpha(1).setDuration(160);
    }

    private void dropBin() {
        drop(bin);
        bin = null;
        binDot = null;
    }

    // ------------------------------------------------------------ open and closed

    void open(Chat c) {
        dropNote();
        if (c.inApp || BaatlyBubblePlugin.ready == null) {
            BaatlyBubblePlugin.openApp(ctx, c.key, false);
            return;
        }
        Panel p = new Panel(this, c);
        try { wm.addView(p, p.window()); } catch (Exception e) {
            BaatlyBubblePlugin.openApp(ctx, c.key, false);
            return;
        }
        panel = p;
        p.appear(right);
        drop(stack);
        stack = null;
    }

    void collapse() {
        Panel p = panel;
        if (p == null) return;
        panel = null;
        // The chat just read is on top.
        if (chats.remove(p.chat)) chats.add(0, p.chat);
        drop(p);
        if (!chats.isEmpty()) try { addStack(true); } catch (Exception ignored) {}
    }
}

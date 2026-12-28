package app.baatly.bubble;

import android.content.Context;
import android.view.HapticFeedbackConstants;
import android.view.MotionEvent;
import android.widget.LinearLayout;

/** A message that can be pulled to the right to answer it. Taps on what is in it, and scrolling, stay as they are. */
class SwipeRow extends LinearLayout {
    Runnable then;
    private final float dp;
    private float x, y;
    private boolean on, far;

    SwipeRow(Context c, float dp) {
        super(c);
        this.dp = dp;
        setOrientation(VERTICAL);
    }

    private boolean pulled(MotionEvent e) {
        if (then == null) return false;
        if (e.getActionMasked() == MotionEvent.ACTION_DOWN) {
            x = e.getRawX();
            y = e.getRawY();
            on = far = false;
        } else if (e.getActionMasked() == MotionEvent.ACTION_MOVE && !on) {
            float dx = e.getRawX() - x;
            if (dx > 12 * dp && dx > Math.abs(e.getRawY() - y) * 1.4f) {
                on = true;
                getParent().requestDisallowInterceptTouchEvent(true); // no longer scrolling
            }
        }
        return on;
    }

    @Override public boolean onInterceptTouchEvent(MotionEvent e) { return pulled(e); }

    @Override public boolean onTouchEvent(MotionEvent e) {
        if (then == null) return false;
        pulled(e);
        if (!on) return true;
        if (e.getActionMasked() == MotionEvent.ACTION_MOVE) {
            float dx = e.getRawX() - x;
            setTranslationX(Math.max(0, Math.min(76 * dp, (dx - 12 * dp) * .75f)));
            boolean now = dx > 70 * dp;
            if (now && !far) performHapticFeedback(HapticFeedbackConstants.LONG_PRESS, HapticFeedbackConstants.FLAG_IGNORE_VIEW_SETTING);
            far = now;
        } else if (e.getActionMasked() == MotionEvent.ACTION_UP || e.getActionMasked() == MotionEvent.ACTION_CANCEL) {
            animate().translationX(0).setDuration(160).start();
            if (far && e.getActionMasked() == MotionEvent.ACTION_UP) then.run();
            on = false;
        }
        return true;
    }
}

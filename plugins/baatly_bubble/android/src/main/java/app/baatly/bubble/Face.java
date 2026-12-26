package app.baatly.bubble;

import android.graphics.Bitmap;
import android.graphics.BitmapShader;
import android.graphics.Canvas;
import android.graphics.LinearGradient;
import android.graphics.Matrix;
import android.graphics.Paint;
import android.graphics.Path;
import android.graphics.RectF;
import android.graphics.Shader;
import android.graphics.Typeface;

/** Draws the round head of a chat: photo, white ring, count and BAATLY's mark. */
final class Face {
    private static final int TERRACOTTA = 0xFFC8553D;
    private static final Path MARK = new Path();
    static {
        MARK.moveTo(0, 30.5f);
        MARK.lineTo(0, 15.25f);
        MARK.arcTo(new RectF(0, 0, 30.5f, 30.5f), 180, 270);
        MARK.close();
        MARK.moveTo(0, 64);
        MARK.lineTo(0, 48.75f);
        MARK.arcTo(new RectF(0, 33.5f, 30.5f, 64), 180, 90);
        MARK.lineTo(20.75f, 33.5f);
        MARK.arcTo(new RectF(5.5f, 33.5f, 36, 64), 270, 180);
        MARK.close();
    }

    static void head(Canvas g, Chat c, float cx, float cy, float r, float dp) {
        Paint p = new Paint(Paint.ANTI_ALIAS_FLAG);
        p.setColor(0xFFFFFFFF);
        p.setShadowLayer(7 * dp, 0, 3 * dp, 0x59000000);
        g.drawCircle(cx, cy, r, p);
        p.clearShadowLayer();
        float in = r - 2.5f * dp;
        Bitmap b = c.photo;
        if (b != null) {
            BitmapShader s = new BitmapShader(b, Shader.TileMode.CLAMP, Shader.TileMode.CLAMP);
            float k = 2 * in / Math.min(b.getWidth(), b.getHeight());
            Matrix m = new Matrix();
            m.setScale(k, k);
            m.postTranslate(cx - b.getWidth() * k / 2, cy - b.getHeight() * k / 2);
            s.setLocalMatrix(m);
            p.setShader(s);
            p.setFilterBitmap(true);
            g.drawCircle(cx, cy, in, p);
        } else {
            p.setShader(new LinearGradient(cx - in, cy - in, cx + in, cy + in, c.shade1, c.shade2, Shader.TileMode.CLAMP));
            g.drawCircle(cx, cy, in, p);
            p.setShader(null);
            text(g, p, c.initials, cx, cy, in * .72f, 0xFFFFFFFF);
        }
        p.setShader(null);
    }

    static void mark(Canvas g, float cx, float cy, float dp) {
        Paint p = new Paint(Paint.ANTI_ALIAS_FLAG);
        p.setColor(0xFFFFFFFF);
        g.drawCircle(cx, cy, 11.5f * dp, p);
        p.setColor(TERRACOTTA);
        g.drawCircle(cx, cy, 9.5f * dp, p);
        p.setColor(0xFFFFFFFF);
        float k = 11.5f * dp / 64;
        g.save();
        g.translate(cx - 18 * k, cy - 32 * k);
        g.scale(k, k);
        g.drawPath(MARK, p);
        g.restore();
    }

    static void badge(Canvas g, int n, float cx, float cy, float dp) {
        if (n <= 0) return;
        String s = n > 99 ? "99+" : String.valueOf(n);
        Paint p = new Paint(Paint.ANTI_ALIAS_FLAG);
        float w = (s.length() < 2 ? 0 : s.length() * 3.2f) * dp, h = 10 * dp;
        p.setColor(0xFFFFFFFF);
        g.drawRoundRect(cx - h - w - dp, cy - h - dp, cx + h + dp, cy + h + dp, h + dp, h + dp, p);
        p.setColor(0xFFD8392B);
        g.drawRoundRect(cx - h - w, cy - h, cx + h, cy + h, h, h, p);
        text(g, p, s, cx - w / 2, cy, 12 * dp, 0xFFFFFFFF);
    }

    private static void text(Canvas g, Paint p, String s, float cx, float cy, float size, int color) {
        p.setColor(color);
        p.setTextSize(size);
        p.setTextAlign(Paint.Align.CENTER);
        p.setTypeface(Typeface.create("sans-serif-medium", Typeface.NORMAL));
        g.drawText(s, cx, cy - (p.ascent() + p.descent()) / 2, p);
    }

    private Face() {}
}

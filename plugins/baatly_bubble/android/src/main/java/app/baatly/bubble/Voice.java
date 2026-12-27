package app.baatly.bubble;

import android.media.AudioAttributes;
import android.media.MediaPlayer;
import android.os.Handler;
import android.os.Looper;

/** Plays voice messages inside an open bubble, one at a time. */
class Voice {
    interface On { void set(boolean on); }
    interface At { void set(float done); }

    private final Handler main = new Handler(Looper.getMainLooper());
    private MediaPlayer player;
    private String now = "";
    private On button;
    private At bar;
    private final Runnable tick = new Runnable() {
        @Override public void run() {
            if (player == null) return;
            try {
                if (player.getDuration() > 0) bar.set((float) player.getCurrentPosition() / player.getDuration());
                if (player.isPlaying()) main.postDelayed(this, 80);
            } catch (IllegalStateException ignored) {}
        }
    };

    void toggle(String path, On on, At at) {
        if (player != null && now.equals(path) && button != null) {
            boolean play = !player.isPlaying();
            if (play) player.start();
            else player.pause();
            button = on;
            bar = at;
            on.set(play);
            main.removeCallbacks(tick);
            main.post(tick);
            return;
        }
        stop();
        MediaPlayer p = new MediaPlayer();
        try {
            p.setAudioAttributes(new AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_MEDIA).setContentType(AudioAttributes.CONTENT_TYPE_SPEECH).build());
            p.setDataSource(path);
            p.prepare();
        } catch (Exception e) {
            p.release();
            return;
        }
        player = p;
        now = path;
        button = on;
        bar = at;
        p.setOnCompletionListener(x -> stop());
        p.start();
        on.set(true);
        main.post(tick);
    }

    boolean busy() { return player != null && player.isPlaying(); }

    void stop() {
        main.removeCallbacks(tick);
        if (player != null) player.release();
        player = null;
        now = "";
        if (button != null) button.set(false);
        if (bar != null) bar.set(0);
        button = null;
        bar = null;
    }
}

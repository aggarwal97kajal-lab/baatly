package app.baatly.bubble;

import android.app.Activity;
import android.app.Application;
import android.content.Context;
import android.content.Intent;
import android.net.Uri;
import android.os.Bundle;
import android.provider.Settings;
import androidx.annotation.NonNull;
import java.util.HashMap;
import java.util.Map;

import io.flutter.embedding.engine.plugins.FlutterPlugin;
import io.flutter.embedding.engine.plugins.activity.ActivityAware;
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding;
import io.flutter.plugin.common.MethodCall;
import io.flutter.plugin.common.MethodChannel;

/**
 * One of these per Flutter engine: the app's own, and the background one that
 * decrypts a pushed message while BAATLY is closed. The bubbles are shared.
 */
public class BaatlyBubblePlugin implements FlutterPlugin, ActivityAware, MethodChannel.MethodCallHandler {
    static Application app;
    /** The engine that answers for the bubbles: the last one that said it is ready. */
    static BaatlyBubblePlugin ready;
    /** BAATLY's screens in view right now. */
    static int onScreen = 0;
    static Map<String, Object> toOpen;

    MethodChannel channel;
    private MethodChannel files;
    private Folders folders;

    @Override
    public void onAttachedToEngine(@NonNull FlutterPluginBinding b) {
        if (app == null) {
            app = (Application) b.getApplicationContext();
            app.registerActivityLifecycleCallbacks(new Watch());
        }
        channel = new MethodChannel(b.getBinaryMessenger(), "baatly/bubble");
        channel.setMethodCallHandler(this);
        folders = new Folders(b.getApplicationContext());
        files = new MethodChannel(b.getBinaryMessenger(), "baatly/folders");
        files.setMethodCallHandler(folders);
    }

    @Override public void onAttachedToActivity(@NonNull ActivityPluginBinding b) { folders.attach(b); }
    @Override public void onReattachedToActivityForConfigChanges(@NonNull ActivityPluginBinding b) { folders.attach(b); }
    @Override public void onDetachedFromActivity() { folders.detach(); }
    @Override public void onDetachedFromActivityForConfigChanges() { folders.detach(); }

    @Override
    public void onDetachedFromEngine(@NonNull FlutterPluginBinding b) {
        channel.setMethodCallHandler(null);
        files.setMethodCallHandler(null);
        if (ready == this) ready = null;
    }

    static boolean allowed() {
        return app != null && Settings.canDrawOverlays(app);
    }

    @Override
    public void onMethodCall(@NonNull MethodCall c, @NonNull MethodChannel.Result r) {
        switch (c.method) {
            case "ready":
                ready = this;
                r.success(null);
                break;
            case "allowed":
                r.success(allowed());
                break;
            case "ask":
                r.success(settings(Settings.ACTION_MANAGE_OVERLAY_PERMISSION));
                break;
            case "appInfo":
                r.success(settings(Settings.ACTION_APPLICATION_DETAILS_SETTINGS));
                break;
            case "show":
                ready = this;
                // No bubbles on top of BAATLY itself.
                if (!allowed() || onScreen > 0) {
                    r.success("no");
                    break;
                }
                try {
                    r.success(Bubbles.get(app).show(new Chat(c)));
                } catch (Exception e) {
                    r.success("no");
                }
                break;
            case "clear":
                if (Bubbles.exists()) Bubbles.get(app).remove((String) c.arguments);
                r.success(null);
                break;
            case "clearAll":
                if (Bubbles.exists()) Bubbles.get(app).removeAll();
                r.success(null);
                break;
            case "dress":
                Dress.later(app, c, r, 25);
                break;
            case "buzz":
                Dress.own(app, c);
                r.success(null);
                break;
            case "sdk":
                r.success(android.os.Build.VERSION.SDK_INT);
                break;
            case "heard":
                r.success(Dress.quiet(app, (String) c.arguments));
                break;
            case "channel":
                try {
                    app.startActivity(new Intent(Settings.ACTION_CHANNEL_NOTIFICATION_SETTINGS).putExtra(Settings.EXTRA_APP_PACKAGE, app.getPackageName()).putExtra(Settings.EXTRA_CHANNEL_ID, (String) c.arguments).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK));
                } catch (Exception ignored) {}
                r.success(null);
                break;
            case "gone":
                if (Bubbles.exists()) Bubbles.get(app).gone(c.argument("key"), c.argument("id"));
                r.success(null);
                break;
            case "tryOut":
                Dress.tryOut(app, c);
                r.success(null);
                break;
            case "takeOpen":
                r.success(toOpen);
                toOpen = null;
                break;
            default:
                r.notImplemented();
        }
    }

    private boolean settings(String action) {
        try {
            app.startActivity(new Intent(action, Uri.parse("package:" + app.getPackageName())).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK));
            return true;
        } catch (Exception e) {
            return false;
        }
    }

    static void openApp(Context ctx, String chat, boolean call) {
        toOpen = new HashMap<>();
        toOpen.put("chat", chat);
        toOpen.put("call", call);
        Intent i = ctx.getPackageManager().getLaunchIntentForPackage(ctx.getPackageName());
        if (i != null) ctx.startActivity(i.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK));
    }

    /** Bubbles go away while BAATLY is open. */
    private static class Watch implements Application.ActivityLifecycleCallbacks {
        @Override public void onActivityStarted(@NonNull Activity a) {
            onScreen++;
            if (Bubbles.exists()) Bubbles.get(app).removeAll();
        }
        @Override public void onActivityStopped(@NonNull Activity a) {
            if (onScreen > 0) onScreen--;
        }
        @Override public void onActivityCreated(@NonNull Activity a, Bundle b) {}
        @Override public void onActivityResumed(@NonNull Activity a) {}
        @Override public void onActivityPaused(@NonNull Activity a) {}
        @Override public void onActivitySaveInstanceState(@NonNull Activity a, @NonNull Bundle b) {}
        @Override public void onActivityDestroyed(@NonNull Activity a) {}
    }
}

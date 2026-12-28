package app.baatly.bubble;

import android.app.Activity;
import android.content.ContentResolver;
import android.content.Context;
import android.content.Intent;
import android.content.UriPermission;
import android.database.Cursor;
import android.graphics.Bitmap;
import android.graphics.pdf.PdfRenderer;
import android.net.Uri;
import android.os.Handler;
import android.os.Looper;
import android.os.ParcelFileDescriptor;
import android.provider.DocumentsContract;
import android.provider.DocumentsContract.Document;
import androidx.annotation.NonNull;
import java.io.File;
import java.io.FileOutputStream;
import java.io.InputStream;
import java.io.OutputStream;
import java.util.ArrayDeque;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.HashMap;
import java.util.HashSet;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding;
import io.flutter.plugin.common.MethodCall;
import io.flutter.plugin.common.MethodChannel;
import io.flutter.plugin.common.PluginRegistry;

/** The folders someone let BAATLY look in for files to suggest. Android's own picker: BAATLY sees nothing else. */
class Folders implements MethodChannel.MethodCallHandler, PluginRegistry.ActivityResultListener {
    private static final int PICK = 47110, MOST = 5000, DEEP = 5;
    private static final Set<String> KINDS = new HashSet<>(Arrays.asList("pdf", "doc", "docx", "xls", "xlsx", "csv", "ppt", "pptx", "txt", "rtf", "odt", "ods", "odp", "zip", "rar", "7z", "epub", "json", "xml", "html", "jpg", "jpeg", "png"));
    private static final ExecutorService WORK = Executors.newSingleThreadExecutor();
    private static final Handler MAIN = new Handler(Looper.getMainLooper());

    private final Context ctx;
    private ActivityPluginBinding act;
    private MethodChannel.Result waiting;

    Folders(Context c) { ctx = c; }

    void attach(ActivityPluginBinding b) {
        act = b;
        b.addActivityResultListener(this);
    }

    void detach() {
        if (act != null) act.removeActivityResultListener(this);
        act = null;
    }

    private interface Job { Object run() throws Exception; }

    private static void later(MethodChannel.Result r, Job j) {
        WORK.execute(() -> {
            Object out = null;
            try {
                out = j.run();
            } catch (Exception | OutOfMemoryError ignored) {}
            Object o = out;
            MAIN.post(() -> r.success(o));
        });
    }

    @Override
    public void onMethodCall(@NonNull MethodCall c, @NonNull MethodChannel.Result r) {
        switch (c.method) {
            case "pick":
                if (act == null || waiting != null) {
                    r.success(null);
                    break;
                }
                waiting = r;
                try {
                    act.getActivity().startActivityForResult(new Intent(Intent.ACTION_OPEN_DOCUMENT_TREE).addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION | Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION), PICK);
                } catch (Exception e) {
                    waiting = null;
                    r.success(null);
                }
                break;
            case "list":
                later(r, () -> list(Uri.parse((String) c.arguments)));
                break;
            case "copy":
                later(r, () -> copy(Uri.parse(c.argument("uri")), new File((String) c.argument("to"))));
                break;
            case "page":
                later(r, () -> page(new File((String) c.argument("pdf")), new File((String) c.argument("to"))));
                break;
            case "forget":
                try {
                    ctx.getContentResolver().releasePersistableUriPermission(Uri.parse((String) c.arguments), Intent.FLAG_GRANT_READ_URI_PERMISSION);
                } catch (Exception ignored) {}
                r.success(null);
                break;
            default:
                r.notImplemented();
        }
    }

    @Override
    public boolean onActivityResult(int code, int result, Intent data) {
        if (code != PICK || waiting == null) return false;
        MethodChannel.Result r = waiting;
        waiting = null;
        Uri u = result == Activity.RESULT_OK && data != null ? data.getData() : null;
        if (u == null) {
            r.success(null);
            return true;
        }
        later(r, () -> {
            ctx.getContentResolver().takePersistableUriPermission(u, Intent.FLAG_GRANT_READ_URI_PERMISSION);
            Map<String, Object> m = new HashMap<>();
            m.put("uri", u.toString());
            m.put("name", name(u));
            return m;
        });
        return true;
    }

    private String name(Uri tree) {
        Uri d = DocumentsContract.buildDocumentUriUsingTree(tree, DocumentsContract.getTreeDocumentId(tree));
        try (Cursor q = ctx.getContentResolver().query(d, new String[] {Document.COLUMN_DISPLAY_NAME}, null, null, null)) {
            if (q != null && q.moveToFirst() && q.getString(0) != null) return q.getString(0);
        }
        return "Folder";
    }

    /** Null: BAATLY may no longer look there. */
    private List<Map<String, Object>> list(Uri tree) {
        ContentResolver cr = ctx.getContentResolver();
        boolean may = false;
        for (UriPermission p : cr.getPersistedUriPermissions()) may |= p.getUri().equals(tree) && p.isReadPermission();
        if (!may) return null;
        List<Map<String, Object>> out = new ArrayList<>();
        ArrayDeque<String[]> todo = new ArrayDeque<>();
        todo.add(new String[] {DocumentsContract.getTreeDocumentId(tree), "0"});
        int asked = 0;
        while (!todo.isEmpty() && out.size() < MOST && asked++ < 400) {
            String[] at = todo.poll();
            int deep = Integer.parseInt(at[1]);
            Uri kids = DocumentsContract.buildChildDocumentsUriUsingTree(tree, at[0]);
            try (Cursor q = cr.query(kids, new String[] {Document.COLUMN_DOCUMENT_ID, Document.COLUMN_DISPLAY_NAME, Document.COLUMN_MIME_TYPE, Document.COLUMN_SIZE, Document.COLUMN_LAST_MODIFIED}, null, null, null)) {
                while (q != null && q.moveToNext() && out.size() < MOST) {
                    String id = q.getString(0), name = q.getString(1);
                    if (id == null || name == null || name.startsWith(".")) continue;
                    if (Document.MIME_TYPE_DIR.equals(q.getString(2))) {
                        if (deep < DEEP) todo.add(new String[] {id, String.valueOf(deep + 1)});
                        continue;
                    }
                    int dot = name.lastIndexOf('.');
                    if (dot < 0 || !KINDS.contains(name.substring(dot + 1).toLowerCase(java.util.Locale.ROOT))) continue;
                    Map<String, Object> m = new HashMap<>();
                    m.put("uri", DocumentsContract.buildDocumentUriUsingTree(tree, id).toString());
                    m.put("name", name);
                    m.put("size", q.getLong(3));
                    m.put("at", q.getLong(4));
                    out.add(m);
                }
            } catch (Exception ignored) {}
        }
        return out;
    }

    private String copy(Uri from, File to) throws Exception {
        to.getParentFile().mkdirs();
        try (InputStream i = ctx.getContentResolver().openInputStream(from); OutputStream o = new FileOutputStream(to)) {
            byte[] b = new byte[1 << 16];
            for (int n; (n = i.read(b)) > 0; ) o.write(b, 0, n);
        } catch (Exception e) {
            to.delete();
            throw e;
        }
        return to.getPath();
    }

    /** The first page as a picture. */
    private String page(File pdf, File to) throws Exception {
        try (ParcelFileDescriptor f = ParcelFileDescriptor.open(pdf, ParcelFileDescriptor.MODE_READ_ONLY); PdfRenderer r = new PdfRenderer(f); PdfRenderer.Page p = r.openPage(0)) {
            int w = 1000, h = Math.min(3000, Math.max(1, Math.round(1000f * p.getHeight() / p.getWidth())));
            Bitmap b = Bitmap.createBitmap(w, h, Bitmap.Config.ARGB_8888);
            b.eraseColor(0xFFFFFFFF);
            p.render(b, null, null, PdfRenderer.Page.RENDER_MODE_FOR_DISPLAY);
            try (OutputStream o = new FileOutputStream(to)) {
                b.compress(Bitmap.CompressFormat.PNG, 100, o);
            }
            b.recycle();
        }
        return to.getPath();
    }
}

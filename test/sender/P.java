package t.sender;
import android.content.*; import android.database.*; import android.net.Uri; import android.os.*; import java.io.*;
public class P extends ContentProvider {
  public boolean onCreate() { return true; }
  public String getType(Uri u) { return u.getPath().endsWith("jpg") ? "image/jpeg" : "application/pdf"; }
  public Cursor query(Uri u, String[] p, String s, String[] a, String o) { MatrixCursor c = new MatrixCursor(new String[]{"_display_name"}); c.addRow(new Object[]{u.getLastPathSegment()}); return c; }
  public ParcelFileDescriptor openFile(Uri u, String m) throws FileNotFoundException {
    if (u.getPath().contains("missing")) throw new FileNotFoundException();
    File f = new File(getContext().getCacheDir(), "f");
    try (InputStream i = getContext().getAssets().open("a.jpg"); OutputStream o = new FileOutputStream(f)) { byte[] b = new byte[65536]; int n; while ((n = i.read(b)) > 0) o.write(b, 0, n); } catch (IOException e) { throw new FileNotFoundException(); }
    return ParcelFileDescriptor.open(f, ParcelFileDescriptor.MODE_READ_ONLY);
  }
  public Uri insert(Uri u, ContentValues v) { return null; } public int delete(Uri u, String s, String[] a) { return 0; } public int update(Uri u, ContentValues v, String s, String[] a) { return 0; }
}

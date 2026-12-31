package t.sender;
import android.app.Activity; import android.content.*; import android.net.Uri; import android.os.Bundle; import java.util.*;
public class S extends Activity {
  static Uri u(String n) { return Uri.parse("content://t.sender.p/" + n); }
  protected void onCreate(Bundle b) {
    super.onCreate(b);
    String m = getIntent().getStringExtra("m");
    Intent i = new Intent(m.equals("many") ? Intent.ACTION_SEND_MULTIPLE : Intent.ACTION_SEND);
    if (m.equals("many")) { i.setType("*/*").putParcelableArrayListExtra(Intent.EXTRA_STREAM, new ArrayList<Uri>(Arrays.asList(u("sunset.jpg"), u("April sheet.pdf"), u("missing.pdf")))); i.putExtra(Intent.EXTRA_TEXT, "See these"); }
    else i.setType(m.endsWith("jpg") ? "image/jpeg" : "application/pdf").putExtra(Intent.EXTRA_STREAM, u(m));
    i.addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION);
    i.setClassName("app.baatly.baatly", "app.baatly.baatly.ShareActivity");
    startActivity(i);
  }
}

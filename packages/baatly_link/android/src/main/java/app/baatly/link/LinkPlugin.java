package app.baatly.link;

import android.content.Context;
import android.net.ConnectivityManager;
import android.net.NetworkCapabilities;
import android.bluetooth.BluetoothManager;
import android.bluetooth.BluetoothDevice;
import io.flutter.embedding.engine.plugins.FlutterPlugin;
import io.flutter.plugin.common.MethodChannel;
import java.util.HashMap;

public final class LinkPlugin implements FlutterPlugin {
    private MethodChannel channel;

    @Override public void onAttachedToEngine(FlutterPluginBinding binding) {
        Context ctx = binding.getApplicationContext();
        channel = new MethodChannel(binding.getBinaryMessenger(), "app.baatly/link");
        channel.setMethodCallHandler((call, result) -> {
            try {
                switch (call.method) {
                    case "online":
                        ConnectivityManager cm = ctx.getSystemService(ConnectivityManager.class);
                        NetworkCapabilities caps = cm.getNetworkCapabilities(cm.getActiveNetwork());
                        result.success(caps != null &&
                            caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET) &&
                            caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_VALIDATED));
                        break;
                    case "paired":
                        HashMap<String,String> radios = new HashMap<>();
                        BluetoothManager manager = ctx.getSystemService(BluetoothManager.class);
                        if (manager != null && manager.getAdapter() != null) {
                            for (BluetoothDevice d : manager.getAdapter().getBondedDevices()) {
                                radios.put(d.getAddress(), d.getName());
                            }
                        }
                        result.success(radios);
                        break;
                    default: result.notImplemented();
                }
            } catch (RuntimeException e) {
                result.error("UNAVAILABLE", "Check Android permissions", null);
            }
        });
    }
    @Override public void onDetachedFromEngine(FlutterPluginBinding binding) {
        channel.setMethodCallHandler(null);
    }
}

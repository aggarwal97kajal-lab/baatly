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
    private Community relay;
    private void stopRelay() {
        if (relay != null) relay.stop();
        relay = null;
    }

    @Override public void onAttachedToEngine(FlutterPluginBinding binding) {
        Context ctx = binding.getApplicationContext();
        channel = new MethodChannel(binding.getBinaryMessenger(), "app.baatly/link");
        channel.setMethodCallHandler((call, result) -> {
            try {
                switch (call.method) {
                    case "relayMode":
                        stopRelay();
                        if ("help".equals(call.arguments) || "seek".equals(call.arguments)) {
                            relay = new Community(ctx,channel,"help".equals(call.arguments));
                            relay.start();
                        }
                        result.success(null);
                        break;
                    case "relaySend":
                        result.success(relay != null && relay.send(call.argument("binding"),call.argument("bytes")));
                        break;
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
        stopRelay();
        channel.setMethodCallHandler(null);
    }
}

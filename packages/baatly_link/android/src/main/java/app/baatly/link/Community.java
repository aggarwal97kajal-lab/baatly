package app.baatly.link;

import android.content.Context;
import android.os.Handler;
import android.os.Looper;
import android.util.Base64;
import com.google.android.gms.nearby.Nearby;
import com.google.android.gms.nearby.connection.*;
import io.flutter.plugin.common.MethodChannel;
import java.security.MessageDigest;
import java.util.HashMap;

// One transport at a time. Only bounded, application-authenticated bytes may
// cross it. No device names, filenames, streams, user ids or bearer tokens.
final class Community {
    private static final String SERVICE = "app.baatly.relay.v1";
    private final MethodChannel channel;
    private final ConnectionsClient client;
    private final Handler main = new Handler(Looper.getMainLooper());
    private final boolean host;
    private boolean running = true;
    private String peer, binding;

    Community(Context context, MethodChannel channel, boolean host) {
        this.channel = channel;
        this.host = host;
        client = Nearby.getConnectionsClient(context);
    }

    void start() {
        if (host) {
            client.startAdvertising("relay", SERVICE, lifecycle,
                new AdvertisingOptions.Builder().setStrategy(Strategy.P2P_CLUSTER).build())
                .addOnFailureListener(e -> fail());
        } else {
            client.startDiscovery(SERVICE, new EndpointDiscoveryCallback() {
                @Override public void onEndpointFound(String id, DiscoveredEndpointInfo info) {
                    if (!running || peer != null || !SERVICE.equals(info.getServiceId())) return;
                    peer = id;
                    client.requestConnection("client", id, lifecycle).addOnFailureListener(e -> fail());
                    timeout();
                }
                @Override public void onEndpointLost(String id) { }
            }, new DiscoveryOptions.Builder().setStrategy(Strategy.P2P_CLUSTER).build())
            .addOnFailureListener(e -> fail());
        }
    }

    private void timeout() {
        main.postDelayed(() -> { if (running && binding == null) fail(); }, 20000);
    }

    private final ConnectionLifecycleCallback lifecycle = new ConnectionLifecycleCallback() {
        private String pending;
        @Override public void onConnectionInitiated(String id, ConnectionInfo info) {
            if (!running) return;
            if (host != info.isIncomingConnection() || (host ? peer != null : !id.equals(peer))) {
                client.rejectConnection(id);
                return;
            }
            peer = id;
            timeout();
            try {
                byte[] bytes = info.getRawAuthenticationToken();
                if (bytes == null || bytes.length == 0) { fail(); return; }
                pending = Base64.encodeToString(MessageDigest.getInstance("SHA-256").digest(bytes),
                    Base64.URL_SAFE | Base64.NO_WRAP | Base64.NO_PADDING);
                // The Worker verifies this binding against the client's encrypted request.
                client.acceptConnection(id, payloads).addOnFailureListener(e -> fail());
            } catch (Exception e) { fail(); }
        }
        @Override public void onConnectionResult(String id, ConnectionResolution result) {
            if (!running || !id.equals(peer)) return;
            if (!result.getStatus().isSuccess() || pending == null) { fail(); return; }
            binding = pending;
            if (host) client.stopAdvertising(); else client.stopDiscovery();
            channel.invokeMethod("relayConnected", binding);
        }
        @Override public void onDisconnected(String id) {
            if (id.equals(peer)) fail();
        }
    };

    private final PayloadCallback payloads = new PayloadCallback() {
        @Override public void onPayloadReceived(String id, Payload payload) {
            if (!running || binding == null || !id.equals(peer)) return;
            if (payload.getType() != Payload.Type.BYTES) {
                client.cancelPayload(payload.getId());
                fail();
                return;
            }
            byte[] b = payload.asBytes();
            if (b == null || b.length > 16000) { fail(); return; }
            HashMap<String,Object> packet = new HashMap<>();
            packet.put("binding",binding);
            packet.put("bytes",b);
            channel.invokeMethod("relayBytes",packet);
        }
        @Override public void onPayloadTransferUpdate(String id, PayloadTransferUpdate update) { }
    };

    boolean send(String expected, byte[] data) {
        if (!running || binding == null || !binding.equals(expected) || data == null || data.length > 16000) return false;
        client.sendPayload(peer,Payload.fromBytes(data)).addOnFailureListener(e -> fail());
        return true;
    }

    private void fail() {
        if (!running) return;
        stop();
        channel.invokeMethod("relayStopped",null);
    }

    void stop() {
        running = false;
        main.removeCallbacksAndMessages(null);
        client.stopAdvertising();
        client.stopDiscovery();
        client.stopAllEndpoints();
    }
}

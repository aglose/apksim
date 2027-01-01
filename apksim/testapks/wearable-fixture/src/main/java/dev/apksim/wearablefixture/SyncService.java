package dev.apksim.wearablefixture;

import android.net.Uri;
import android.os.Handler;
import android.os.Looper;
import com.google.android.gms.tasks.Task;
import com.google.android.gms.tasks.Tasks;
import com.google.android.gms.wearable.CapabilityInfo;
import com.google.android.gms.wearable.ChannelClient;
import com.google.android.gms.wearable.DataEvent;
import com.google.android.gms.wearable.DataEventBuffer;
import com.google.android.gms.wearable.MessageEvent;
import com.google.android.gms.wearable.Node;
import com.google.android.gms.wearable.Wearable;
import com.google.android.gms.wearable.WearableListenerService;
import java.io.File;
import java.util.List;
import java.util.concurrent.CopyOnWriteArrayList;

/** Woken by the events its filters in the manifest name; notes a line for each. */
public class SyncService extends WearableListenerService {
    static final List<String> events = new CopyOnWriteArrayList<>();

    /** Bound for nodes that come and go, by the old filter. */
    public static final class Nodes extends SyncService {}

    /** Has SyncService's filters and is not exported, so it is never woken. */
    public static final class Hidden extends SyncService {}

    private void note(String event) {
        events.add(getClass().getSimpleName() + " " + event);
    }

    @Override
    public void onCreate() {
        super.onCreate();
        note("created");
    }

    @Override
    public void onDestroy() {
        note("destroyed");
        super.onDestroy();
    }

    @Override
    public void onDataChanged(DataEventBuffer buffer) {
        for (DataEvent event : buffer) {
            note((event.getType() == DataEvent.TYPE_DELETED ? "deleted " : "changed ") + event.getDataItem().getUri());
        }
    }

    @Override
    public void onMessageReceived(MessageEvent event) {
        note("message " + event.getPath() + "=" + Commands.text(event.getData()) + " from " + event.getSourceNodeId());
    }

    /** The path says how to answer. */
    @Override
    public Task<byte[]> onRequest(String nodeId, String path, byte[] request) {
        if (path.endsWith("/echo")) return Tasks.forResult(Commands.bytes(nodeId + " asked " + Commands.text(request)));
        if (path.endsWith("/empty")) return Tasks.forResult(null);
        return null;
    }

    /** The path says what to do with a peer's channel: /echo sends back what comes, /file keeps it in a file, /late-file later
     * on, /slow reads it late, and /drop closes it. */
    @Override
    public void onChannelOpened(ChannelClient.Channel channel) {
        note("opened " + channel.getPath() + " from " + channel.getNodeId());
        ChannelClient client = Wearable.getChannelClient(this);
        if (channel.getPath().endsWith("/echo")) Commands.echo(client, channel);
        if (channel.getPath().endsWith("file")) file().delete();  // the client writes over what is there and keeps the rest
        if (channel.getPath().endsWith("/file")) client.receiveFile(channel, Uri.fromFile(file()), false);
        if (channel.getPath().endsWith("/slow")) Commands.readLater(client, channel);
        if (channel.getPath().endsWith("/drop")) {
            new Handler(Looper.getMainLooper()).postDelayed(() -> client.close(channel, 4), 500);
        }
        // After the sender has closed the channel, and longer after it than apksim waits for a taker.
        if (channel.getPath().endsWith("/late-file")) {
            new Handler(Looper.getMainLooper())
                    .postDelayed(() -> client.receiveFile(channel, Uri.fromFile(file()), false), 2500);
        }
    }

    private File file() {
        return new File(getCacheDir(), "received");
    }

    @Override
    public void onInputClosed(ChannelClient.Channel channel, int reason, int code) {
        note("input " + reason + " " + code + (channel.getPath().endsWith("file") ? " file " + file().length() : ""));
    }

    @Override
    public void onOutputClosed(ChannelClient.Channel channel, int reason, int code) {
        note("output " + reason + " " + code);
    }

    @Override
    public void onChannelClosed(ChannelClient.Channel channel, int reason, int code) {
        note("closed " + channel.getPath() + " " + reason + " " + code);
    }

    @Override
    public void onCapabilityChanged(CapabilityInfo capability) {
        note("capability " + capability.getName() + " " + capability.getNodes().size());
    }

    @Override
    public void onPeerConnected(Node node) {
        note("connected " + node.getId());
    }

    @Override
    public void onPeerDisconnected(Node node) {
        note("disconnected " + node.getId());
    }
}

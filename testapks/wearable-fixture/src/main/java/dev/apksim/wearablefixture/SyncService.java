package dev.apksim.wearablefixture;

import com.google.android.gms.tasks.Task;
import com.google.android.gms.tasks.Tasks;
import com.google.android.gms.wearable.CapabilityInfo;
import com.google.android.gms.wearable.DataEvent;
import com.google.android.gms.wearable.DataEventBuffer;
import com.google.android.gms.wearable.MessageEvent;
import com.google.android.gms.wearable.Node;
import com.google.android.gms.wearable.WearableListenerService;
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

package dev.apksim.wearablefixture;

import static org.junit.Assert.assertEquals;

import com.google.android.gms.wearable.CapabilityClient;
import com.google.android.gms.wearable.CapabilityInfo;
import com.google.android.gms.wearable.DataClient;
import com.google.android.gms.wearable.DataEvent;
import com.google.android.gms.wearable.DataEventBuffer;
import com.google.android.gms.wearable.DataItem;
import com.google.android.gms.wearable.Node;
import java.util.Arrays;
import java.util.Collection;
import java.util.List;
import java.util.concurrent.CopyOnWriteArrayList;
import java.util.stream.Collectors;

/** What the clients' listeners were told, a line each. */
final class Events implements DataClient.OnDataChangedListener, CapabilityClient.OnCapabilityChangedListener {
    private final List<String> lines = new CopyOnWriteArrayList<>();

    /** An item's URI, the size of its data and its asset keys. */
    @Override
    public void onDataChanged(DataEventBuffer buffer) {
        for (DataEvent event : buffer) {
            DataItem item = event.getDataItem();
            lines.add((event.getType() == DataEvent.TYPE_DELETED ? "deleted " : "changed ") + item.getUri()
                    + " " + (item.getData() == null ? "null" : item.getData().length) + " " + item.getAssets().keySet());
        }
    }

    @Override
    public void onCapabilityChanged(CapabilityInfo capability) {
        lines.add("capability " + capability.getName() + " " + ids(capability.getNodes()));
    }

    static String ids(Collection<Node> nodes) {
        return nodes.stream().map(Node::getId).sorted().collect(Collectors.toList()).toString();
    }

    void await(String... expected) throws Exception {
        await(lines, expected);
    }

    static void await(List<String> lines, String... expected) throws Exception {
        long deadline = System.nanoTime() + 5_000_000_000L;
        while (lines.size() < expected.length && System.nanoTime() < deadline) Waits.pause();
        for (int i = 0; i < 5; i++) Waits.pause();  // one too many would show
        assertEquals(Arrays.asList(expected), lines);
        lines.clear();
    }
}

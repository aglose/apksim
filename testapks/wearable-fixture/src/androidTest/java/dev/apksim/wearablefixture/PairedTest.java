package dev.apksim.wearablefixture;

import static dev.apksim.wearablefixture.Waits.await;
import static dev.apksim.wearablefixture.Waits.until;
import static org.junit.Assert.assertEquals;
import static org.junit.Assert.assertTrue;
import static org.junit.Assume.assumeNotNull;

import android.content.Context;
import android.net.Uri;
import androidx.test.ext.junit.runners.AndroidJUnit4;
import androidx.test.platform.app.InstrumentationRegistry;
import com.google.android.gms.wearable.Asset;
import com.google.android.gms.wearable.CapabilityClient;
import com.google.android.gms.wearable.DataClient;
import com.google.android.gms.wearable.MessageClient;
import com.google.android.gms.wearable.PutDataRequest;
import com.google.android.gms.wearable.Wearable;
import java.util.Queue;
import java.util.concurrent.ConcurrentLinkedQueue;
import org.junit.After;
import org.junit.Before;
import org.junit.Test;
import org.junit.runner.RunWith;

/**
 * This app on two nodes: the test on watch-1, and MainActivity open on phone-1 ({@code -e peer phone-1}), told what to
 * do by {@link Commands}. {@link #again} is for a second run, in a new process, with the same phone still running.
 */
@RunWith(AndroidJUnit4.class)
public final class PairedTest {
    private final Context context = InstrumentationRegistry.getInstrumentation().getTargetContext();
    private final String peer = InstrumentationRegistry.getArguments().getString("peer");
    private final DataClient data = Wearable.getDataClient(context);
    private final MessageClient messages = Wearable.getMessageClient(context);
    private final Events events = new Events();
    private final Queue<String> answers = new ConcurrentLinkedQueue<>();
    private final MessageClient.OnMessageReceivedListener answerListener = event -> {
        if (event.getPath().equals("/done")) answers.add(Commands.text(event.getData()));
    };

    @Before
    public void connect() throws Exception {
        assumeNotNull(peer);
        until("connected to " + peer, () -> await(Wearable.getNodeClient(context).getConnectedNodes()).stream()
                .anyMatch(node -> node.getId().equals(peer)));
        await(messages.addListener(answerListener));
    }

    @After
    public void removeListeners() throws Exception {
        await(messages.removeListener(answerListener));
        await(data.removeListener(events));
    }

    private String onPeer(String command, String... args) throws Exception {
        await(messages.sendMessage(peer, "/do/" + command, Commands.bytes(String.join("\n", args))));
        until("an answer to " + command, () -> !answers.isEmpty());
        return answers.remove();
    }

    @Test
    public void dataItemsGoBothWays() throws Exception {
        await(data.addListener(events));
        assertEquals("wear://phone-1/from%20phone", onPeer("put", "/from phone", "hello"));
        events.await("changed wear://phone-1/from%20phone 5 []");
        Uri theirs = new Uri.Builder().scheme("wear").authority(peer).path("/from phone").build();
        assertEquals("hello", Commands.text(await(data.getDataItem(theirs)).getData()));

        PutDataRequest request = PutDataRequest.create("/art").setData(Commands.bytes("cover"));
        request.putAsset("picture", Asset.createFromBytes(new byte[300_000]));
        String mine = await(data.putDataItem(request)).getUri().toString();
        assertEquals("cover", onPeer("get", mine));
        assertEquals("300000", onPeer("asset-size", mine, "picture"));

        assertEquals(1, (int) await(data.deleteDataItems(theirs)));
        assertEquals("none", onPeer("get", theirs.toString()));
        events.await("changed " + mine + " 5 [picture]", "deleted " + theirs + " null []");

        onPeer("put", "/kept", "for the next run");
    }

    @Test
    public void capabilitiesOfThePeer() throws Exception {
        CapabilityClient capabilities = Wearable.getCapabilityClient(context);
        assertEquals("[phone-1, watch-1]", Events.ids(
                await(capabilities.getCapability("fixture_app", CapabilityClient.FILTER_REACHABLE)).getNodes()));
        await(capabilities.addListener(events, "play_music"));
        onPeer("add-capability", "play_music");
        events.await("capability play_music [phone-1]");
        assertTrue(await(capabilities.getAllCapabilities(CapabilityClient.FILTER_ALL)).containsKey("play_music"));
        onPeer("add-capability", "not_listened_for");
        onPeer("remove-capability", "play_music");
        events.await("capability play_music []");
        await(capabilities.removeListener(events, "play_music"));
        await(capabilities.addLocalCapability("watch_only"));
        assertEquals("[watch-1]", onPeer("get-capability", "watch_only"));
    }

    /** The events wake the services of both apps, and either can ask the other for an answer. */
    @Test
    public void servicesAreWoken() throws Exception {
        Events.await(SyncService.events, "Nodes created", "Nodes connected phone-1");
        await(messages.sendMessage(peer, "/service/hi", Commands.bytes("there")));
        await(data.putDataItem(PutDataRequest.create("/service/item")));
        await(Wearable.getCapabilityClient(context).addLocalCapability("service_capability"));
        assertEquals("Nodes created|Nodes connected watch-1|SyncService created|SyncService message /service/hi=there from watch-1"
                + "|SyncService changed wear://watch-1/service/item|SyncService capability service_capability 1",
                onPeer("events", "6"));
        assertEquals("watch-1 asked phone", Commands.text(await(messages.sendRequest(peer, "/rpc/echo", Commands.bytes("phone")))));
        assertEquals("phone-1 asked watch", onPeer("request", "/rpc/echo", "watch"));
    }

    /** A node that connects gets its peer's items, and the peer drops those the node no longer has. */
    @Test
    public void again() throws Exception {
        Uri kept = Uri.parse("wear://" + peer + "/kept");
        until("the item put before this node connected", () -> await(data.getDataItem(kept)) != null);
        assertEquals("for the next run", Commands.text(await(data.getDataItem(kept)).getData()));
        assertEquals("none", onPeer("get", "wear://watch-1/art"));
        String events = onPeer("events", "1");
        assertTrue(events, events.contains("Nodes disconnected watch-1"));  // the run before
    }
}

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
import java.util.concurrent.BlockingQueue;
import java.util.concurrent.LinkedBlockingQueue;
import java.util.concurrent.TimeUnit;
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
    private final DataClient data = Wearable.getDataClient(context, Waits.OPTIONS);
    private final MessageClient messages = Wearable.getMessageClient(context, Waits.OPTIONS);
    private final Events events = new Events();
    private final BlockingQueue<String> answers = new LinkedBlockingQueue<>();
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
        String answer = answers.poll(10, TimeUnit.SECONDS);
        return answer == null ? "no answer" : answer;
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
        CapabilityClient capabilities = Wearable.getCapabilityClient(context, Waits.OPTIONS);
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

    /** A node that connects gets its peer's items, and the peer drops those the node no longer has. */
    @Test
    public void again() throws Exception {
        Uri kept = Uri.parse("wear://" + peer + "/kept");
        until("the item put before this node connected", () -> await(data.getDataItem(kept)) != null);
        assertEquals("for the next run", Commands.text(await(data.getDataItem(kept)).getData()));
        assertEquals("none", onPeer("get", "wear://watch-1/art"));
    }
}

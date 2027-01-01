package dev.apksim.wearablefixture;

import static dev.apksim.wearablefixture.Waits.await;
import static dev.apksim.wearablefixture.Waits.until;
import static org.junit.Assert.assertArrayEquals;
import static org.junit.Assert.assertEquals;
import static org.junit.Assert.assertTrue;
import static org.junit.Assume.assumeNotNull;

import android.content.Context;
import android.content.Intent;
import android.net.Uri;
import android.os.Bundle;
import android.os.ResultReceiver;
import androidx.test.ext.junit.runners.AndroidJUnit4;
import androidx.test.platform.app.InstrumentationRegistry;
import androidx.wear.remote.interactions.RemoteActivityHelper;
import com.google.android.gms.wearable.Asset;
import com.google.android.gms.wearable.CapabilityClient;
import com.google.android.gms.wearable.ChannelClient;
import com.google.android.gms.wearable.DataClient;
import com.google.android.gms.wearable.MessageClient;
import com.google.android.gms.wearable.PutDataRequest;
import com.google.android.gms.wearable.Wearable;
import java.io.File;
import java.io.InputStream;
import java.io.OutputStream;
import java.nio.file.Files;
import java.util.Arrays;
import java.util.Queue;
import java.util.Random;
import java.util.concurrent.CompletableFuture;
import java.util.concurrent.ConcurrentLinkedQueue;
import java.util.concurrent.ExecutionException;
import java.util.concurrent.Future;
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
        onPeer("events", "0");
        await(Wearable.getChannelClient(context).openChannel(peer, "/service/left"));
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

    /** RemoteActivityHelper: to a node by its id, both ways, and from a watch to its phone without one. */
    @Test
    public void activitiesOnThePeer() throws Exception {
        onPeer("events", "0");
        SyncService.events.clear();
        for (String node : new String[] {peer, null}) {
            opened(LinkActivity.openOn(context, node, "wearable-fixture://show/7?a=b c"));
            assertEquals("LinkActivity wearable-fixture://show/7?a=b c null", onPeer("events", "1"));
        }
        // A scheme that an intent: URI cannot carry, and a link that an activity that is not exported matches better.
        for (String link : new String[] {"wearable_fixture://show/7?a=b c", "wearable-fixture://both"}) {
            opened(LinkActivity.openOn(context, peer, link));
            assertEquals("LinkActivity " + link + " null", onPeer("events", "1"));
        }
        assertEquals("opened", onPeer("open", "wearable-fixture://watch"));
        Events.await(SyncService.events, "LinkActivity wearable-fixture://watch null");

        // wearable-pilot-check.sh looks for this token in the phone's log.
        assertFails(LinkActivity.openOn(context, peer, "nobody-has-this:x?token=not-for-the-log#not-for-the-log"));
        assertFails(LinkActivity.openOn(context, peer, "wearable-fixture-hidden:x"));
        assertFails(LinkActivity.openOn(context, peer, "no-scheme"));
        assertFails(LinkActivity.openOn(context, "no-such-node", "wearable-fixture://show"));
        assertEquals("", onPeer("events", "0"));
    }

    /** The broadcast by itself, with an intent that the helper would refuse. */
    @Test
    public void activitiesTheHelperRefuses() throws Exception {
        onPeer("events", "0");
        Uri link = Uri.parse("wearable-fixture://show");
        assertEquals(RemoteActivityHelper.RESULT_OK, broadcast(new Intent(Intent.ACTION_VIEW, link)
                .addCategory(Intent.CATEGORY_BROWSABLE)));
        assertEquals("LinkActivity wearable-fixture://show null", onPeer("events", "1"));
        for (Intent refused : new Intent[] {
                new Intent(Intent.ACTION_VIEW, link),
                new Intent(Intent.ACTION_VIEW, link).addCategory(Intent.CATEGORY_DEFAULT),
                new Intent(Intent.ACTION_EDIT, link).addCategory(Intent.CATEGORY_BROWSABLE),
                new Intent((String) null, link).addCategory(Intent.CATEGORY_BROWSABLE),
                new Intent(Intent.ACTION_VIEW).addCategory(Intent.CATEGORY_BROWSABLE)}) {
            assertEquals(refused.toString(), RemoteActivityHelper.RESULT_FAILED, broadcast(refused));
        }
        assertEquals("", onPeer("events", "0"));
    }

    private int broadcast(Intent intent) throws Exception {
        CompletableFuture<Integer> code = new CompletableFuture<>();
        context.sendBroadcast(new Intent("com.google.android.wearable.intent.action.REMOTE_INTENT")
                .putExtra("com.google.android.wearable.intent.extra.INTENT", intent)
                .putExtra("com.google.android.wearable.intent.extra.NODE_ID", peer)
                .putExtra("com.google.android.wearable.intent.extra.RESULT_RECEIVER", new ResultReceiver(null) {
                    @Override
                    protected void onReceiveResult(int result, Bundle data) {
                        code.complete(result);
                    }
                }));
        until("the broadcast's answer", code::isDone);
        return code.get();
    }

    private static void opened(Future<Void> link) throws Exception {
        until("the link's answer", link::isDone);
        link.get();
    }

    private static void assertFails(Future<Void> link) throws Exception {
        try {
            opened(link);
        } catch (ExecutionException e) {
            return;
        }
        throw new AssertionError("opened");
    }

    @Test
    public void channelsToThePeer() throws Exception {
        ChannelClient channels = Wearable.getChannelClient(context);
        onPeer("events", "0");
        byte[] content = new byte[300_000];
        new Random(3).nextBytes(content);
        ChannelEvents told = new ChannelEvents();
        ChannelClient.Channel echo = await(channels.openChannel(peer, "/service/echo"));
        await(channels.registerChannelCallback(echo, told));
        InputStream in = await(channels.getInputStream(echo));
        OutputStream out = await(channels.getOutputStream(echo));
        out.write(content, 0, 5);
        assertEquals(content[0], (byte) in.read());  // back while both streams are open
        out.write(content, 5, content.length - 5);
        out.close();
        assertArrayEquals(Arrays.copyOfRange(content, 1, content.length), Commands.read(in));
        told.await("output 0 0", "input 0 0");
        await(channels.close(echo, 7));
        told.await("closed 3 7");
        assertEquals("SyncService opened /service/echo from watch-1|SyncService input 0 0|SyncService output 0 0"
                + "|SyncService closed /service/echo 2 7", withoutLifecycle(onPeer("events", "4")));

        File file = new File(context.getCacheDir(), "sent");
        Files.write(file.toPath(), content);
        ChannelClient.Channel files = await(channels.openChannel(peer, "/service/file"));
        await(channels.sendFile(files, Uri.fromFile(file), 100, 250_000));
        await(channels.close(files));
        assertEquals("SyncService opened /service/file from watch-1|SyncService input 0 0 file 250000|SyncService output 2 0"
                + "|SyncService closed /service/file 2 0", withoutLifecycle(onPeer("events", "4")));

        ChannelClient.Channel late = await(channels.openChannel(peer, "/service/late-file"));
        await(channels.sendFile(late, Uri.fromFile(file)));
        await(channels.close(late));
        assertEquals("SyncService opened /service/late-file from watch-1|SyncService output 2 0"
                + "|SyncService closed /service/late-file 2 0|SyncService input 0 0 file 300000",
                withoutLifecycle(onPeer("events", "4")));

        // The peer reads a stream slowly: it has not read it when it is told that the channel closed.
        ChannelClient.Channel slow = await(channels.openChannel(peer, "/service/slow"));
        await(channels.sendFile(slow, Uri.fromFile(file)));
        await(channels.close(slow));
        String events = withoutLifecycle(onPeer("events", "5"));
        assertTrue(events, events.startsWith("SyncService opened /service/slow from watch-1|SyncService output 2 0"
                + "|SyncService closed /service/slow 2 0|"));
        assertTrue(events, events.contains("SyncService input 0 0") && events.contains("read 300000"));

        // The peer closes a channel that this node has closed, without the input.
        ChannelClient.Channel dropped = await(channels.openChannel(peer, "/service/drop"));
        await(channels.sendFile(dropped, Uri.fromFile(file)));
        await(channels.close(dropped));
        assertEquals("SyncService opened /service/drop from watch-1|SyncService input 3 4|SyncService output 2 0"
                + "|SyncService closed /service/drop 2 0", withoutLifecycle(onPeer("events", "4")));

        SyncService.events.clear();
        assertEquals("hello", onPeer("ask-echo", "/service/echo", "hello"));  // the peer opens one to this app's service
        Events.await(SyncService.events, "SyncService opened /service/echo from phone-1",
                "SyncService input 0 0", "SyncService output 0 0", "SyncService closed /service/echo 2 5");
    }

    private static String withoutLifecycle(String events) {
        return events.replace("SyncService created|", "");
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
        assertTrue(events, events.contains("closed /service/left 1 0"));  // the channel ended with the node
    }
}

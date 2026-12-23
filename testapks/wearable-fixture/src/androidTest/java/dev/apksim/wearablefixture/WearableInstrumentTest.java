package dev.apksim.wearablefixture;

import static dev.apksim.wearablefixture.Waits.await;
import static dev.apksim.wearablefixture.Waits.failure;
import static dev.apksim.wearablefixture.Waits.until;
import static org.junit.Assert.assertArrayEquals;
import static org.junit.Assert.assertEquals;
import static org.junit.Assert.assertNull;
import static org.junit.Assert.assertThrows;
import static org.junit.Assert.assertTrue;

import android.content.Context;
import android.net.Uri;
import android.util.Base64;
import androidx.test.ext.junit.runners.AndroidJUnit4;
import androidx.test.platform.app.InstrumentationRegistry;
import com.google.android.gms.tasks.Task;
import com.google.android.gms.tasks.Tasks;
import com.google.android.gms.wearable.Asset;
import com.google.android.gms.wearable.CapabilityClient;
import com.google.android.gms.wearable.CapabilityInfo;
import com.google.android.gms.wearable.ChannelClient;
import com.google.android.gms.wearable.ChannelIOException;
import com.google.android.gms.wearable.DataClient;
import com.google.android.gms.wearable.DataItem;
import com.google.android.gms.wearable.DataItemBuffer;
import com.google.android.gms.wearable.DataMap;
import com.google.android.gms.wearable.DataMapItem;
import com.google.android.gms.wearable.MessageClient;
import com.google.android.gms.wearable.NodeClient;
import com.google.android.gms.wearable.PutDataMapRequest;
import com.google.android.gms.wearable.PutDataRequest;
import com.google.android.gms.wearable.Wearable;
import java.io.File;
import java.io.InputStream;
import java.io.OutputStream;
import java.nio.file.Files;
import java.security.MessageDigest;
import java.util.Arrays;
import java.util.HashSet;
import java.util.List;
import java.util.Random;
import java.util.concurrent.CopyOnWriteArrayList;
import java.util.concurrent.ExecutionException;
import java.util.concurrent.FutureTask;
import org.junit.AssumptionViolatedException;
import org.junit.Before;
import org.junit.Test;
import org.junit.runner.RunWith;

/**
 * The unmodified play-services-wearable client under {@code apksim --instrument} with
 * {@code --experimental-gms-wearable}, in one app with no peer.
 */
@RunWith(AndroidJUnit4.class)
public final class WearableInstrumentTest {
    private final Context context =
            InstrumentationRegistry.getInstrumentation().getTargetContext();

    @Test
    public void clientCreatedInApplicationOnCreateWorks() throws Exception {
        assertEquals("local-1", await(FixtureApp.localNodeAtStart).getId());
    }

    @Test
    public void nodesInEveryTest() throws Exception {
        assertEquals("local-1", await(Wearable.getNodeClient(context).getLocalNode()).getId());
        assertTrue(await(Wearable.getNodeClient(context).getConnectedNodes()).isEmpty());
    }

    // Data items. The sizes and status codes are Play services', measured on Wear OS 5.1 and 6.0 emulators.

    private static Uri uri(String text) {
        return Uri.parse(text);
    }

    /** Items outlive a test, as on a device. */
    @Before
    public void deleteItems() throws Exception {
        await(data.deleteDataItems(uri("wear://*/"), DataClient.FILTER_PREFIX));
        Waits.pause();
        SyncService.events.clear();
    }

    private final DataClient data = Wearable.getDataClient(context);
    private final Events events = new Events();
    private final DataClient.OnDataChangedListener listener = events;

    @Test
    public void dataItemIsStoredReportedAndDeleted() throws Exception {
        await(data.addListener(listener));
        PutDataMapRequest map = PutDataMapRequest.create("/settings/theme");
        map.getDataMap().putString("name", "dark");
        map.getDataMap().putInt("count", 3);
        DataItem put = await(data.putDataItem(map.asPutDataRequest()));
        assertEquals("wear://local-1/settings/theme", put.getUri().toString());
        int size = put.getData().length;
        events.await("changed wear://local-1/settings/theme " + size + " []");

        // The same contents again are not a change.
        await(data.putDataItem(map.asPutDataRequest()));
        events.await();

        DataItem got = await(data.getDataItem(put.getUri()));
        DataMap read = DataMapItem.fromDataItem(got).getDataMap();
        assertEquals("dark", read.getString("name"));
        assertEquals(3, read.getInt("count"));

        assertEquals(1, (int) await(data.deleteDataItems(put.getUri())));
        events.await("deleted wear://local-1/settings/theme null []");
        assertNull(await(data.getDataItem(put.getUri())));
        assertEquals(0, (int) await(data.deleteDataItems(put.getUri())));
        events.await();
        await(data.removeListener(listener));
        await(data.putDataItem(map.asPutDataRequest()));
        events.await();
    }

    @Test
    public void queriesAndListenersFilter() throws Exception {
        await(data.addListener(listener, uri("wear://*/a"), DataClient.FILTER_PREFIX));
        for (String path : new String[] {"/a/1", "/a/2", "/b/1"}) {
            await(data.putDataItem(PutDataRequest.create(path)));
        }
        events.await("changed wear://local-1/a/1 null []", "changed wear://local-1/a/2 null []");
        assertEquals("/a/1 /a/2 /b/1", paths(data.getDataItems()));
        assertEquals("/a/1 /a/2", paths(data.getDataItems(uri("wear://*/a/"), DataClient.FILTER_PREFIX)));
        assertEquals("/b/1", paths(data.getDataItems(uri("wear:/b/1"))));
        assertEquals("", paths(data.getDataItems(uri("wear://other/a/1"))));
        assertEquals("", paths(data.getDataItems(uri("wear://*/a"))));
        assertEquals(8, failure(data.getDataItems(uri("http://local-1/a/1"))));
        assertEquals(8, failure(data.deleteDataItems(uri("http://local-1/a/1"))));
        assertEquals(13, failure(data.getDataItem(uri("wear://*/a/1"))));
        assertEquals(13, failure(data.getDataItem(uri("wear:/a/1"))));
        assertEquals(2, (int) await(data.deleteDataItems(uri("wear://*/a"), DataClient.FILTER_PREFIX)));
        assertEquals("/b/1", paths(data.getDataItems()));
        await(data.removeListener(listener));
    }

    private static String paths(Task<DataItemBuffer> task) throws Exception {
        StringBuilder out = new StringBuilder();
        DataItemBuffer buffer = await(task);
        for (DataItem item : buffer) out.append(out.length() == 0 ? "" : " ").append(item.getUri().getPath());
        buffer.release();
        return out.toString();
    }

    @Test
    public void assetsAreReadBack() throws Exception {
        await(data.addListener(listener));
        byte[] picture = new byte[300_000];  // more than a pipe holds
        new Random(1).nextBytes(picture);
        PutDataRequest request = PutDataRequest.create("/art").setData(new byte[] {1, 2});
        request.putAsset("cover", Asset.createFromBytes(picture));
        request.putAsset("empty", Asset.createFromBytes(new byte[0]));
        DataItem put = await(data.putDataItem(request));
        events.await("changed wear://local-1/art 2 " + put.getAssets().keySet());
        assertEquals(new HashSet<>(Arrays.asList("cover", "empty")), put.getAssets().keySet());
        byte[] sha1 = MessageDigest.getInstance("SHA-1").digest(picture);
        String id = Base64.encodeToString(sha1, Base64.URL_SAFE | Base64.NO_PADDING | Base64.NO_WRAP);
        assertEquals(id, put.getAssets().get("cover").getId());

        DataItemBuffer buffer = await(data.getDataItems());
        assertEquals(1, buffer.getCount());
        DataItem got = buffer.get(0).freeze();
        buffer.release();
        assertArrayEquals(picture, read(data.getFdForAsset(got.getAssets().get("cover"))));
        assertArrayEquals(new byte[0], read(data.getFdForAsset(got.getAssets().get("empty"))));
        assertArrayEquals(picture, read(data.getFdForAsset(Asset.createFromRef(id))));
        assertEquals(4005, failure(data.getFdForAsset(Asset.createFromRef("unknown"))));

        // A copy of an item refers to its assets rather than carrying them.
        await(data.putDataItem(PutDataRequest.createFromDataItem(got).setData(new byte[] {3})));
        got = await(data.getDataItem(got.getUri()));
        assertArrayEquals(picture, read(data.getFdForAsset(got.getAssets().get("cover"))));
        await(data.removeListener(listener));
    }

    private static byte[] read(Task<DataClient.GetFdForAssetResponse> task) throws Exception {
        return Commands.read(await(task).getInputStream());
    }

    @Test
    public void largestDataItem() throws Exception {
        for (int i = 0; i < 25; i++) {  // more than one cursor window
            await(data.putDataItem(PutDataRequest.create("/large/" + i).setData(new byte[102_384])));
        }
        DataItemBuffer buffer = await(data.getDataItems());
        assertEquals(25, buffer.getCount());
        for (int i = 0; i < 25; i++) {
            assertEquals("/large/" + i, buffer.get(i).getUri().getPath());
            assertEquals(102_384, buffer.get(i).getData().length);
        }
        buffer.release();
        assertEquals(4003, failure(data.putDataItem(PutDataRequest.create("/larger").setData(new byte[102_385]))));
    }

    @Test
    public void localCapabilities() throws Exception {
        CapabilityClient capabilities = Wearable.getCapabilityClient(context);
        assertEquals("[local-1]", nodes(await(capabilities.getCapability("fixture_app", CapabilityClient.FILTER_ALL))));
        assertEquals("[]", nodes(await(capabilities.getCapability("unknown", CapabilityClient.FILTER_REACHABLE))));

        await(capabilities.addLocalCapability("play_music"));
        assertEquals(4006, failure(capabilities.addLocalCapability("play_music")));
        assertEquals(4006, failure(capabilities.addLocalCapability("")));
        assertEquals(new HashSet<>(Arrays.asList("fixture_app", "play_music")),
                await(capabilities.getAllCapabilities(CapabilityClient.FILTER_REACHABLE)).keySet());
        await(capabilities.removeLocalCapability("play_music"));
        assertEquals(4007, failure(capabilities.removeLocalCapability("play_music")));
        assertEquals("[]", nodes(await(capabilities.getCapability("play_music", CapabilityClient.FILTER_ALL))));
    }

    private static String nodes(CapabilityInfo capability) {
        return Events.ids(capability.getNodes());
    }

    @Test
    public void otherNodeCallsAnswer() throws Exception {
        NodeClient nodes = Wearable.getNodeClient(context);
        assertEquals(10, failure(nodes.getCompanionPackageForNode("unknown")));
        assertEquals(13, failure(nodes.getNodeId("unknown")));
    }

    @Test
    public void listenerServiceIsWoken() throws Exception {
        await(data.putDataItem(PutDataRequest.create("/elsewhere")));
        await(data.putDataItem(PutDataRequest.create("/service/1")));
        await(data.deleteDataItems(uri("wear://local-1/service/1")));
        Events.await(SyncService.events, "SyncService created", "SyncService changed wear://local-1/service/1",
                "SyncService deleted wear://local-1/service/1");
        MessageClient messages = Wearable.getMessageClient(context);
        await(messages.sendMessage("local-1", "/service/m", new byte[0]));
        Events.await(SyncService.events, "SyncService message /service/m= from local-1");
    }

    /** Ten seconds after its last event. */
    @Test
    public void idleServiceIsDestroyed() throws Exception {
        await(Wearable.getMessageClient(context).sendMessage("local-1", "/service/idle", new byte[0]));
        long deadline = System.nanoTime() + 20_000_000_000L;
        while (!SyncService.events.contains("SyncService destroyed") && System.nanoTime() < deadline) Waits.pause();
        Events.await(SyncService.events, "SyncService created", "SyncService message /service/idle= from local-1",
                "SyncService destroyed");
    }

    @Test
    public void messagesToThisNode() throws Exception {
        MessageClient messages = Wearable.getMessageClient(context);
        List<Integer> ids = new CopyOnWriteArrayList<>();
        MessageClient.OnMessageReceivedListener listener = event -> ids.add(event.getRequestId());
        await(messages.addListener(listener, uri("wear://*/self"), MessageClient.FILTER_LITERAL));
        int id = await(messages.sendMessage("local-1", "/self", new byte[100_000]));
        until("the message", () -> ids.equals(Arrays.asList(id)));
        assertEquals(8, failure(messages.sendMessage("local-1", "/self", new byte[1_040_161])));
        assertEquals(4000, failure(messages.sendMessage("unknown", "/self", new byte[0])));
        await(messages.removeListener(listener));
    }

    /** By reflection: 20.x has no MessageOptions, and the fixture is built with it too. Skipped there. */
    @Test
    public void messageWithPriority() throws Exception {
        Class<?> options;
        try {
            options = Class.forName("com.google.android.gms.wearable.MessageOptions");
        } catch (ClassNotFoundException e) {
            throw new AssumptionViolatedException("this client has no MessageOptions");
        }
        Object high = options.getConstructor(int.class).newInstance(options.getField("MESSAGE_PRIORITY_HIGH").getInt(null));
        MessageClient messages = Wearable.getMessageClient(context);
        List<Integer> ids = new CopyOnWriteArrayList<>();
        MessageClient.OnMessageReceivedListener listener = event -> ids.add(event.getRequestId());
        await(messages.addListener(listener, uri("wear://*/urgent"), MessageClient.FILTER_LITERAL));
        Object sent = MessageClient.class.getMethod("sendMessage", String.class, String.class, byte[].class, options)
                .invoke(messages, "local-1", "/urgent", new byte[3], high);
        Object id = await((Task<?>) sent);
        until("the message", () -> ids.equals(Arrays.asList(id)));
        await(messages.removeListener(listener));
    }

    @Test
    public void requestsAreAnswered() throws Exception {
        MessageClient messages = Wearable.getMessageClient(context);
        assertEquals("local-1 asked x", ask(messages, "/rpc/echo"));
        assertEquals("", ask(messages, "/rpc/empty"));
        // A service with a filter for messages alone is asked too.
        assertEquals("local-1 asked x", ask(messages, "/service/echo"));

        // One added at run time comes first; the service is asked when it has no answer.
        MessageClient.RpcService rpc = (node, path, request) ->
                path.equals("/rpc/echo") ? null : Tasks.forResult(Commands.bytes("live"));
        await(messages.addRpcService(rpc, "/rpc"));
        assertEquals("live", ask(messages, "/rpc/empty"));
        assertEquals("local-1 asked x", ask(messages, "/rpc/echo"));
        await(messages.removeRpcService(rpc));
        assertEquals("", ask(messages, "/rpc/empty"));
    }

    private static String ask(MessageClient messages, String path) throws Exception {
        return Commands.text(await(messages.sendRequest("local-1", path, Commands.bytes("x"))));
    }

    // Channels, to this node itself: what is written to one comes back from it.

    private final ChannelClient channels = Wearable.getChannelClient(context);

    private static byte[] content(int size) {
        byte[] content = new byte[size];
        new Random(7).nextBytes(content);
        return content;
    }

    private File file(String name, byte[] content) throws Exception {
        File file = new File(context.getCacheDir(), name);
        Files.write(file.toPath(), content);
        return file;
    }

    @Test
    public void channelStreams() throws Exception {
        ChannelEvents all = new ChannelEvents();
        ChannelEvents own = new ChannelEvents();
        ChannelEvents other = new ChannelEvents();
        await(channels.registerChannelCallback(all));
        ChannelClient.Channel channel = await(channels.openChannel("local-1", "/stream one"));
        ChannelClient.Channel second = await(channels.openChannel("local-1", "/two"));
        assertEquals("/stream one local-1", channel.getPath() + " " + channel.getNodeId());
        all.await("opened /stream one local-1", "opened /two local-1");
        await(channels.registerChannelCallback(channel, own));
        await(channels.registerChannelCallback(second, other));

        byte[] content = content(300_000);
        InputStream in = await(channels.getInputStream(channel));
        OutputStream out = await(channels.getOutputStream(channel));
        out.write(content, 0, 10);
        assertEquals(content[0], (byte) in.read());  // comes before the stream is closed
        out.write(content, 10, content.length - 10);
        out.close();
        assertArrayEquals(Arrays.copyOfRange(content, 1, content.length), Commands.read(in));
        own.await("output 0 0", "input 0 0");

        assertEquals(13, failure(channels.getInputStream(channel)));  // a channel gives each stream once
        await(channels.close(channel));
        own.await("closed 3 0");
        all.await("output 0 0", "input 0 0", "closed 3 0");
        assertEquals(8, failure(channels.getOutputStream(channel)));
        await(channels.close(channel));
        await(channels.close(second, 9));
        other.await("input 3 9", "output 3 9", "closed 3 9");
        own.await();
        assertTrue(await(channels.unregisterChannelCallback(all)));
        assertEquals(13, failure(channels.openChannel("unknown", "/stream")));
    }

    @Test
    public void aCloseEndsOpenStreams() throws Exception {
        ChannelClient.Channel channel = await(channels.openChannel("local-1", "/cut"));
        InputStream in = await(channels.getInputStream(channel));
        OutputStream out = await(channels.getOutputStream(channel));
        out.write(1);
        assertEquals(1, in.read());
        FutureTask<Integer> read = new FutureTask<>(in::read);
        new Thread(read).start();
        await(channels.close(channel, 6));
        until("the read to end", read::isDone);
        Throwable ended = assertThrows(ExecutionException.class, read::get).getCause();
        assertEquals("3 6", reason((ChannelIOException) ended));
        assertEquals("3 6", reason(assertThrows(ChannelIOException.class, () -> out.write(2))));
    }

    private static String reason(ChannelIOException e) {
        return e.getCloseReason() + " " + e.getAppSpecificErrorCode();
    }

    @Test
    public void channelFiles() throws Exception {
        byte[] content = content(200_000);
        Uri from = Uri.fromFile(file("sent", content));
        File to = file("received", new byte[] {42});
        ChannelEvents events = new ChannelEvents();
        ChannelClient.Channel channel = await(channels.openChannel("local-1", "/file"));
        await(channels.registerChannelCallback(channel, events));
        await(channels.receiveFile(channel, Uri.fromFile(to), true));  // added to what the file has
        await(channels.sendFile(channel, from, 1000, 150_000));
        events.await("output 0 0", "input 0 0");
        byte[] received = Files.readAllBytes(to.toPath());
        assertEquals(42, received[0]);
        assertArrayEquals(Arrays.copyOfRange(content, 1000, 151_000), Arrays.copyOfRange(received, 1, received.length));

        // The end of the input waits for an app that takes it late.
        ChannelClient.Channel late = await(channels.openChannel("local-1", "/file"));
        ChannelEvents lates = new ChannelEvents();
        await(channels.registerChannelCallback(late, lates));
        await(channels.sendFile(late, from));
        lates.await("output 0 0");
        for (long end = System.nanoTime() + 1_500_000_000L; System.nanoTime() < end; ) Waits.pause();
        lates.await();
        await(channels.receiveFile(late, Uri.fromFile(to), false));
        lates.await("input 0 0");
        assertArrayEquals(content, Files.readAllBytes(to.toPath()));

        // A file that cannot be written is not a normal end, though all of it came.
        File noRoom = new File("/dev/full");
        if (noRoom.exists()) {  // a Mac has none
            ChannelClient.Channel full = await(channels.openChannel("local-1", "/file"));
            ChannelEvents fulls = new ChannelEvents();
            await(channels.registerChannelCallback(full, fulls));
            await(channels.sendFile(full, from));
            fulls.await("output 0 0");
            await(channels.receiveFile(full, Uri.fromFile(noRoom), false));
            fulls.await("input 3 8", "closed 3 8");
        }

        // Closed as soon as it is sent: the file is there when the input is said to have ended normally.
        ChannelClient.Channel whole = await(channels.openChannel("local-1", "/file"));
        ChannelEvents wholes = new ChannelEvents();
        await(channels.registerChannelCallback(whole, wholes));
        await(channels.receiveFile(whole, Uri.fromFile(to), false));
        await(channels.sendFile(whole, from));
        await(channels.close(whole));
        wholes.await("output 0 0", "input 0 0", "closed 3 0");
        assertArrayEquals(content, Files.readAllBytes(to.toPath()));
    }
}

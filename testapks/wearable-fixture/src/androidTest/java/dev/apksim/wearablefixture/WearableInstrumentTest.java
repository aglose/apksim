package dev.apksim.wearablefixture;

import static dev.apksim.wearablefixture.Waits.await;
import static dev.apksim.wearablefixture.Waits.failure;
import static org.junit.Assert.assertArrayEquals;
import static org.junit.Assert.assertEquals;
import static org.junit.Assert.assertNull;
import static org.junit.Assert.assertTrue;

import android.content.Context;
import android.net.Uri;
import android.util.Base64;
import androidx.test.ext.junit.runners.AndroidJUnit4;
import androidx.test.platform.app.InstrumentationRegistry;
import com.google.android.gms.tasks.Task;
import com.google.android.gms.wearable.Asset;
import com.google.android.gms.wearable.CapabilityClient;
import com.google.android.gms.wearable.CapabilityInfo;
import com.google.android.gms.wearable.DataClient;
import com.google.android.gms.wearable.DataItem;
import com.google.android.gms.wearable.DataItemBuffer;
import com.google.android.gms.wearable.DataMap;
import com.google.android.gms.wearable.DataMapItem;
import com.google.android.gms.wearable.NodeClient;
import com.google.android.gms.wearable.PutDataMapRequest;
import com.google.android.gms.wearable.PutDataRequest;
import com.google.android.gms.wearable.Wearable;
import java.security.MessageDigest;
import java.util.Arrays;
import java.util.HashSet;
import java.util.Random;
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
    }

    private final DataClient data = Wearable.getDataClient(context, Waits.OPTIONS);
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
}

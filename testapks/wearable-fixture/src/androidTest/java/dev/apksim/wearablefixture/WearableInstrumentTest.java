package dev.apksim.wearablefixture;

import static org.junit.Assert.assertEquals;
import static org.junit.Assert.assertTrue;

import android.content.Context;
import androidx.test.ext.junit.runners.AndroidJUnit4;
import androidx.test.platform.app.InstrumentationRegistry;
import com.google.android.gms.common.api.ApiException;
import com.google.android.gms.tasks.Task;
import com.google.android.gms.wearable.Wearable;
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

    /** Not Tasks.await: apksim runs a test's body on the main thread, where that throws. */
    private static <T> T await(Task<T> task) throws Exception {
        long deadline = System.nanoTime() + 5_000_000_000L;
        while (!task.isComplete() && System.nanoTime() < deadline) Thread.sleep(20);
        assertTrue("no answer within 5 s", task.isComplete());
        return task.getResult(ApiException.class);
    }

    @Test
    public void clientCreatedInApplicationOnCreateWorks() throws Exception {
        assertEquals("local-1", await(FixtureApp.localNodeAtStart).getId());
    }

    @Test
    public void nodesInEveryTest() throws Exception {
        assertEquals("local-1", await(Wearable.getNodeClient(context).getLocalNode()).getId());
        assertTrue(await(Wearable.getNodeClient(context).getConnectedNodes()).isEmpty());
    }
}

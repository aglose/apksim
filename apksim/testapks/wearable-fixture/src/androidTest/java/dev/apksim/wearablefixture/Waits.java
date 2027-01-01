package dev.apksim.wearablefixture;

import static org.junit.Assert.assertTrue;

import androidx.test.platform.app.InstrumentationRegistry;
import com.google.android.gms.common.api.ApiException;
import com.google.android.gms.tasks.Task;

/**
 * Waiting for the clients from a test's body. apksim runs that on the main thread, where Tasks.await throws and which the
 * clients' listeners and the app's services need meanwhile: waitForIdleSync runs what they have posted.
 */
final class Waits {
    private Waits() {}

    interface Condition {
        boolean holds() throws Exception;
    }

    static void until(String what, Condition condition) throws Exception {
        long deadline = System.nanoTime() + 10_000_000_000L;
        while (!condition.holds()) {
            assertTrue("not within 10 s: " + what, System.nanoTime() < deadline);
            pause();
        }
    }

    static void pause() throws InterruptedException {
        InstrumentationRegistry.getInstrumentation().waitForIdleSync();
        Thread.sleep(20);
    }

    static <T> T await(Task<T> task) throws Exception {
        until("an answer", task::isComplete);
        return task.getResult(ApiException.class);
    }

    static int failure(Task<?> task) throws Exception {
        try {
            await(task);
        } catch (ApiException e) {
            return e.getStatusCode();
        }
        throw new AssertionError("did not fail");
    }
}

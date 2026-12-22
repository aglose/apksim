package dev.apksim.wearablefixture;

import static org.junit.Assert.assertTrue;

import android.os.HandlerThread;
import com.google.android.gms.common.api.ApiException;
import com.google.android.gms.tasks.Task;
import com.google.android.gms.wearable.Wearable;

/** Waiting for the clients from a test's body, which apksim runs on the main thread: Tasks.await throws there. */
final class Waits {
    private static final HandlerThread callbacks = new HandlerThread("callbacks");

    static {
        callbacks.start();
    }

    /** Clients whose listeners are called on a thread of their own, as the main one waits. */
    static final Wearable.WearableOptions OPTIONS =
            new Wearable.WearableOptions.Builder().setLooper(callbacks.getLooper()).build();

    private Waits() {}

    interface Condition {
        boolean holds() throws Exception;
    }

    static void until(String what, Condition condition) throws Exception {
        long deadline = System.nanoTime() + 10_000_000_000L;
        while (!condition.holds()) {
            assertTrue("not within 10 s: " + what, System.nanoTime() < deadline);
            Thread.sleep(20);
        }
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

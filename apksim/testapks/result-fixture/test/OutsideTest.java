package dev.apksim.resultfixture;

import static org.junit.Assert.assertEquals;
import static org.junit.Assert.assertFalse;
import static org.junit.Assert.assertTrue;

import android.app.Activity;
import android.app.Instrumentation;
import android.content.Intent;
import android.content.IntentFilter;
import androidx.test.platform.app.InstrumentationRegistry;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.Collections;
import java.util.List;
import java.util.concurrent.atomic.AtomicBoolean;
import org.junit.Test;

/** Results from a plugin's stand-in for another app's activity (scripts/service-plugin-check.sh), twice: a test must see nothing of the one before. */
public class OutsideTest {
  private static final List<String> EXPECTED = Arrays.asList("activity 14 -1 answer there and back", "activity 19 0 null", "activity 3 -1 answer", "activity 4 -1 answer", "activity 5 0 null",
      "activity 7 -1 answer", "activity 8 -1 answer 8", "fragment 6 -1 answer");

  @Test public void first() { run(); }

  @Test public void second() { run(); }

  @Test public void recreatedBeforeTheAnswer() {
    Client.Outside.RESULTS.clear();
    Instrumentation instrumentation = InstrumentationRegistry.getInstrumentation();
    Activity first = instrumentation.startActivitySync(new Intent(instrumentation.getTargetContext(), Client.Waiting.class)
        .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK).putExtra("recreate", true));
    await(instrumentation, 1);
    assertEquals(Arrays.asList("activity 12 -1 answer"), Client.Outside.RESULTS);
    assertTrue(first.isDestroyed());
  }

  @Test public void noAnswerInsideOnCreate() {
    Client.Outside.RESULTS.clear();
    Instrumentation instrumentation = InstrumentationRegistry.getInstrumentation();
    instrumentation.startActivitySync(new Intent(instrumentation.getTargetContext(), Client.Waiting.class)
        .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK).putExtra("sleep", true));
    await(instrumentation, 2);
    assertEquals(Arrays.asList("created", "activity 15 -1 answer"), Client.Outside.RESULTS);
  }

  /** The starts of check.SCREEN, which the test blocks, aren't the plugin's, whether a result is wanted or not (the script counts what the plugin was asked). */
  @Test public void aMonitorComesFirst() {
    Instrumentation instrumentation = InstrumentationRegistry.getInstrumentation();
    Instrumentation.ActivityMonitor monitor = instrumentation.addMonitor(new IntentFilter("check.SCREEN"),
        new Instrumentation.ActivityResult(Activity.RESULT_FIRST_USER, new Intent("monitor")), true);
    try {
      Client.Outside.RESULTS.clear();
      start(instrumentation);
      await(instrumentation, Integer.MAX_VALUE);
      assertTrue(Client.Outside.RESULTS.toString(), Client.Outside.RESULTS.contains("activity 3 1 monitor"));
      for (String result : Client.Outside.RESULTS) assertFalse(result, result.contains("answer"));
    } finally {
      instrumentation.removeMonitor(monitor);
    }
  }

  /** A start that the test blocks on one thread isn't taken for the one another thread makes meanwhile. */
  @Test public void blockedOnAnotherThread() throws Exception {
    Client.Outside.RESULTS.clear();
    Instrumentation instrumentation = InstrumentationRegistry.getInstrumentation();
    Activity activity = instrumentation.startActivitySync(new Intent(instrumentation.getTargetContext(), Client.Waiting.class)
        .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK).putExtra("sleep", true));
    Instrumentation.ActivityMonitor monitor = instrumentation.addMonitor(new IntentFilter("check.BLOCKED"), null, true);
    AtomicBoolean done = new AtomicBoolean();
    Thread other = new Thread(() -> {
      while (!done.get()) instrumentation.getTargetContext().startActivity(new Intent("check.BLOCKED").addFlags(Intent.FLAG_ACTIVITY_NEW_TASK));
    });
    other.start();
    try {
      while (monitor.getHits() == 0) Thread.sleep(1);
      instrumentation.runOnMainSync(() -> {
        for (int i = 0; i < 200; i++) activity.startActivityForResult(new Intent("check.SCREEN"), 20);
      });
    } finally {
      done.set(true);
      other.join();
      instrumentation.removeMonitor(monitor);
    }
    await(instrumentation, 202);
    assertEquals(200, Collections.frequency(Client.Outside.RESULTS, "activity 20 -1 answer"));
  }

  private static void start(Instrumentation instrumentation) {
    instrumentation.startActivitySync(new Intent(instrumentation.getTargetContext(), Client.Outside.class).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK));
  }

  /** Some answers come from a thread of the plugin's, so in real time: two seconds without another is the end. */
  private static void await(Instrumentation instrumentation, int count) {
    int had = -1;
    for (int still = 0; still < 100 && Client.Outside.RESULTS.size() < count; still++) {
      try {
        Thread.sleep(20);
      } catch (InterruptedException e) {
        throw new AssertionError(e);
      }
      instrumentation.waitForIdleSync();
      if (Client.Outside.RESULTS.size() != had) still = 0;
      had = Client.Outside.RESULTS.size();
    }
  }

  private static void run() {
    Client.Outside.RESULTS.clear();
    Instrumentation instrumentation = InstrumentationRegistry.getInstrumentation();
    start(instrumentation);
    await(instrumentation, EXPECTED.size());
    await(instrumentation, EXPECTED.size() + 1);  // one too many would come now
    List<String> results = new ArrayList<>(Client.Outside.RESULTS);
    Collections.sort(results);
    assertEquals(EXPECTED, results);
  }
}

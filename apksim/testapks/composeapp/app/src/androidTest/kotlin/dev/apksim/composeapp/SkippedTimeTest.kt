package dev.apksim.composeapp

import android.os.Build
import android.os.Handler
import android.os.HandlerThread
import android.os.Looper
import android.os.SystemClock
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Test
import org.junit.runner.RunWith
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit

/**
 * A test run's clock skips time in which the app has nothing to do, on both engines: SystemClock.sleep takes none of the
 * test's time, and what was due meanwhile has run. System.nanoTime stays real. Not with `--realtime-clock`, nor on a device.
 */
@RunWith(AndroidJUnit4::class)
class SkippedTimeTest {
  private val art = Build.FINGERPRINT.startsWith("apksim/standalone/")

  private fun skipping() = assumeTrue((art || Build.FINGERPRINT == "robolectric") &&
      InstrumentationRegistry.getArguments().getString("realtimeClock") != "true")

  @Test
  fun aLongSleepIsOverAtOnceAndTheUptimeHasMoved() {
    skipping()
    val real = System.nanoTime()
    val up = SystemClock.uptimeMillis()
    SystemClock.sleep(30_000)
    val slept = SystemClock.uptimeMillis() - up
    val took = (System.nanoTime() - real) / 1_000_000
    assertTrue("slept $slept ms", slept >= 30_000)
    assertTrue("took $took ms", took < 15_000)
  }

  @Test
  fun whatIsDueDuringASleepHasRunInOrder() {
    skipping()
    val main = Handler(Looper.getMainLooper())
    val ran = java.util.Collections.synchronizedList(ArrayList<String>())
    val at = ConcurrentHashMap<String, Long>()
    val start = SystemClock.uptimeMillis()
    fun task(name: String) = Runnable { at[name] = SystemClock.uptimeMillis() - start; ran.add(name) }
    main.postDelayed(task("second"), 9_000)
    main.postDelayed(task("first"), 4_000)
    main.postDelayed(task("later"), 60_000)
    SystemClock.sleep(20_000)
    InstrumentationRegistry.getInstrumentation().waitForIdleSync()
    assertEquals(listOf("first", "second"), ran.toList())
    // The default engine's test is on the main thread, where nothing runs during its sleep.
    if (art) {
      assertTrue("first at ${at["first"]}", at["first"]!! in 4_000L..5_500L)
      assertTrue("second at ${at["second"]}", at["second"]!! in 9_000L..10_500L)
    }
  }

  @Test
  fun anotherLoopersTimerIsDueWithTheSleep() {
    skipping()
    val thread = HandlerThread("timer").apply { start() }
    try {
      val done = CountDownLatch(1)
      Handler(thread.looper).postDelayed({ done.countDown() }, 10_000)
      SystemClock.sleep(12_000)
      assertTrue(done.await(5, TimeUnit.SECONDS))
    } finally {
      thread.quit()
    }
  }
}

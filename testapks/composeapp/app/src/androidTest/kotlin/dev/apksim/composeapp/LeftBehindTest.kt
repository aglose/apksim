package dev.apksim.composeapp

import android.os.Build
import android.os.SystemClock
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Assume.assumeTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import java.util.concurrent.atomic.AtomicBoolean
import kotlin.concurrent.thread

private var ran = 0

/**
 * What the ART engine does for a test that fails because of the tests before it or of skipped time: it runs once more in
 * an app of its own, in real time, and only that counts. Not on the default engine or a device.
 */
@RunWith(AndroidJUnit4::class)
class LeftBehindTest {
  @Before
  fun onArt() = assumeTrue(Build.FINGERPRINT.startsWith("apksim/standalone/"))

  @Test
  fun eitherFindsAnAppThatHasRunNoOther() = assertEquals(0, ran++)

  @Test
  fun orTheOtherOne() = assertEquals(0, ran++)

  @Test
  fun aPollGetsTheTimeThatItsWorkerNeeds() {
    val done = AtomicBoolean()
    thread { Thread.sleep(600); done.set(true) }
    for (i in 0 until 40) if (!done.get()) SystemClock.sleep(100)
    assertTrue(done.get())
  }

  /** The main thread waits for the test's, which sleeps. Without a timeout of its own, for which JUnit would use another thread. */
  @Test
  fun aSleepEndsWhileTheMainThreadWaitsForIt() {
    val slept = java.util.concurrent.CountDownLatch(1)
    val main = android.os.Handler(android.os.Looper.getMainLooper())
    main.post { slept.await() }
    SystemClock.sleep(300)
    slept.countDown()
    InstrumentationRegistry.getInstrumentation().waitForIdleSync()
  }

  @Test
  fun anInterruptedThreadSleepsAllTheSame() {
    Thread.currentThread().interrupt()
    val before = SystemClock.uptimeMillis()
    SystemClock.sleep(200)
    assertTrue(Thread.interrupted())
    assertTrue(SystemClock.uptimeMillis() - before >= 200)
  }

  /** With -e failsOnPurpose true: the app crashes on its main thread, in what was still running when the sleep was over. */
  @Test
  fun aCrashDuringASleepFailsTheTest() {
    assumeTrue(InstrumentationRegistry.getArguments().getString("failsOnPurpose") == "true")
    android.os.Handler(android.os.Looper.getMainLooper()).post { Thread.sleep(300); error("late crash") }
    SystemClock.sleep(50)
  }

  /** With -e failsOnPurpose true: tried twice, told once. */
  @Test
  fun failsOnPurpose() {
    assumeTrue(InstrumentationRegistry.getArguments().getString("failsOnPurpose") == "true")
    fail("on purpose")
  }
}

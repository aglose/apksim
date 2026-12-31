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
import org.junit.BeforeClass
import org.junit.FixMethodOrder
import org.junit.Ignore
import org.junit.Test
import org.junit.runner.RunWith
import org.junit.runners.MethodSorters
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

  /** With -e failsOnPurpose true: the test catches what it sleeps through, which is still the app's crash. */
  @Test
  fun aCrashDuringASleepIsNotTheTestsToCatch() {
    assumeTrue(InstrumentationRegistry.getArguments().getString("failsOnPurpose") == "true")
    android.os.Handler(android.os.Looper.getMainLooper()).postDelayed({ error("caught crash") }, 10)
    runCatching { SystemClock.sleep(50) }
  }

  /** With -e failsOnPurpose true: tried twice, told once. */
  @Test
  fun failsOnPurpose() {
    assumeTrue(InstrumentationRegistry.getArguments().getString("failsOnPurpose") == "true")
    fail("on purpose")
  }
}

/** The tests of a class with fixtures belong together and none runs again, so no time is skipped for them. */
@RunWith(AndroidJUnit4::class)
class LeftBehindFixtureTest {
  // Not in the fixture: an assumption there would leave the default engine's run without a result for the test.
  @Before
  fun onArt() = assumeTrue(Build.FINGERPRINT.startsWith("apksim/standalone/"))

  @Test
  fun aPollGetsTheTimeThatItsWorkerNeeds() {
    val done = AtomicBoolean()
    thread { Thread.sleep(600); done.set(true) }
    for (i in 0 until 40) if (!done.get()) SystemClock.sleep(100)
    assertTrue(done.get())
  }

  companion object {
    @BeforeClass @JvmStatic fun once() = Unit
  }
}

/** With -e failsOnPurpose true: what the first leaves behind crashes the app at the second, and the third still runs. */
@RunWith(AndroidJUnit4::class)
@FixMethodOrder(MethodSorters.NAME_ASCENDING)
class LeftBehindIgnoredTest {
  @Test
  fun aLeavesACrash() {
    assumeTrue(InstrumentationRegistry.getArguments().getString("failsOnPurpose") == "true")
    // As soon as the test is over: the app is gone, or the next to use it finds the crash.
    val test = Thread.currentThread()
    val main = android.os.Handler(android.os.Looper.getMainLooper())
    main.postDelayed(object : Runnable {
      override fun run() {
        if (test.stackTrace.any { it.methodName == "aLeavesACrash" }) main.postDelayed(this, 1) else main.postDelayed({ error("left behind") }, 3)
      }
    }, 1)
  }

  @Ignore("hears of the crash")
  @Test
  fun bIsIgnored() = fail("ignored")

  @Test
  fun cRunsAllTheSame() = Unit
}

/** What a test was granted is gone at the next, in either order. A phone keeps it for the run: the second skips itself there. */
@RunWith(AndroidJUnit4::class)
class LeftBehindGrantTest {
  private fun grant() {
    val instrumentation = InstrumentationRegistry.getInstrumentation()
    val permission = android.Manifest.permission.RECORD_AUDIO
    val app = instrumentation.targetContext
    assumeTrue(app.checkSelfPermission(permission) == android.content.pm.PackageManager.PERMISSION_DENIED)
    instrumentation.uiAutomation.grantRuntimePermission(app.packageName, permission)
    assertEquals(android.content.pm.PackageManager.PERMISSION_GRANTED, app.checkSelfPermission(permission))
  }

  @Test
  fun one() = grant()

  @Test
  fun theOther() = grant()
}

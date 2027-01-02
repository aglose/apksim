package dev.apksim.composeapp

import android.content.Intent
import androidx.test.core.app.ActivityScenario
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicReference
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Assume.assumeTrue
import org.junit.Test
import org.junit.rules.Timeout
import org.junit.runner.Description
import org.junit.runner.RunWith
import org.junit.runners.model.Statement
import org.junit.runners.model.TestTimedOutException

/**
 * Instrumentation.waitForMonitor from a test body: on a device the body waits on the instrumentation thread while the
 * main thread starts the activity. An activity the app starts comes up with `--start-activities -e startActivities
 * true` (apksim's option; the argument tells the test), and it comes up in a message of its own, as on a device.
 */
@RunWith(AndroidJUnit4::class)
class ActivityMonitorWaitTest {
  private val instrumentation = InstrumentationRegistry.getInstrumentation()

  /** An activity the test launches itself is already there: the wait returns it at once. */
  @Test
  fun aMonitorSeesAnActivityTheTestLaunches() {
    val monitor = instrumentation.addMonitor(SecondActivity::class.java.name, null, false)
    ActivityScenario.launch(SecondActivity::class.java).use {
      assertTrue(instrumentation.waitForMonitorWithTimeout(monitor, 5_000) is SecondActivity)
    }
  }

  @Test
  fun waitForMonitorSeesAnActivityTheAppStarts() {
    assumeTrue(InstrumentationRegistry.getArguments().getString("startActivities") == "true")
    val monitor = instrumentation.addMonitor(SecondActivity::class.java.name, null, false)
    ActivityScenario.launch(MainActivity::class.java).use { scenario ->
      scenario.onActivity { it.startActivity(Intent(it, SecondActivity::class.java)) }
      val second = instrumentation.waitForMonitorWithTimeout(monitor, 5_000)
      assertTrue("$second", second is SecondActivity)
      instrumentation.runOnMainSync { second.finish() }
    }
  }

  @Test
  fun waitForMonitorWithoutTimeoutToo() {
    assumeTrue(InstrumentationRegistry.getArguments().getString("startActivities") == "true")
    val monitor = instrumentation.addMonitor(SecondActivity::class.java.name, null, false)
    ActivityScenario.launch(MainActivity::class.java).use { scenario ->
      scenario.onActivity { it.startActivity(Intent(it, SecondActivity::class.java)) }
      val second = instrumentation.waitForMonitor(monitor)
      assertTrue("$second", second is SecondActivity)
      instrumentation.runOnMainSync { second.finish() }
    }
  }

  /** An untimed waitForMonitor under JUnit Timeout fails cleanly with TestTimedOutException instead of hanging. */
  @Test
  fun untimedWaitForMonitorFailsCleanlyUnderTimeout() {
    val monitor = instrumentation.addMonitor(SecondActivity::class.java.name, null, false)
    val result = AtomicReference<Any?>(monitor)
    val interruptedAfter = AtomicBoolean(false)
    val returned = AtomicBoolean(false)
    val stuck = object : Statement() {
      override fun evaluate() {
        result.set(instrumentation.waitForMonitor(monitor))
        interruptedAfter.set(Thread.currentThread().isInterrupted)
        returned.set(true)
      }
    }
    val startNanos = System.nanoTime()
    try {
      Timeout.millis(300).apply(stuck, Description.EMPTY).evaluate()
      fail("an untimed waitForMonitor under a 300 ms timeout finished")
    } catch (e: TestTimedOutException) {
      assertEquals(300L, e.timeout)
    } finally {
      instrumentation.removeMonitor(monitor)
    }
    val tookMs = (System.nanoTime() - startNanos) / 1_000_000
    assertTrue("the timeout took $tookMs ms to fire", tookMs < 5_000)
    if (returned.get()) {
      assertNull(result.get())
      assertTrue("interrupt status preserved", interruptedAfter.get())
    }
  }

  /** An interrupted thread breaks out of waitForMonitorWithTimeout immediately instead of waiting out the timeout. */
  @Test
  fun interruptedWaitForMonitorWithTimeoutReturnsNullImmediately() {
    val monitor = instrumentation.addMonitor(SecondActivity::class.java.name, null, false)
    val startNanos = System.nanoTime()
    Thread.currentThread().interrupt()
    try {
      assertNull(instrumentation.waitForMonitorWithTimeout(monitor, 10_000))
    } finally {
      Thread.interrupted()
      instrumentation.removeMonitor(monitor)
    }
    val tookMs = (System.nanoTime() - startNanos) / 1_000_000
    assertTrue("interrupted wait took $tookMs ms", tookMs < 2_000)
  }
}

package dev.apksim.wearapp

import android.os.ParcelFileDescriptor
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith

/** The watch's weather in a test run: each test starts with a launch's, and hears nothing of the one before it. */
@RunWith(AndroidJUnit4::class)
class WeatherTest {
  private val instrumentation = InstrumentationRegistry.getInstrumentation()
  private val client = WeatherClient(instrumentation.targetContext)
  private var updates = 0

  @Test
  fun changes() = change()

  @Test
  fun changesAgain() = change()

  /** Neither unregisters nor puts the weather back: that is the reset's between two tests. */
  private fun change() {
    assertEquals("1 Clear 21C precip 10 uv 3", now())
    WeatherReceiver.listener = { updates++ }
    apksim("watch weather snow temp -2")
    assertEquals(0, updates())
    waitFor { done -> client.register { done(Unit) } }
    apksim("watch weather rain temp 8 precip 90")
    assertEquals(1, updates())
    assertTrue(apksim("watch"), apksim("watch").contains("steps 0 of 10000"))
    apksim("watch step-goal 500")
    assertEquals("6 Rain 8C precip 90 uv 3", now())
  }

  private fun now(): String = waitFor { done -> client.get { weather, error -> done(weather?.hour(0) ?: "$error") } }

  private fun updates(): Int {
    instrumentation.waitForIdleSync()
    return updates
  }

  private fun <T : Any> waitFor(call: ((T) -> Unit) -> Unit): T {
    var answer: T? = null
    instrumentation.runOnMainSync { call { answer = it } }
    val deadline = System.nanoTime() + 5_000_000_000  // real time: a test run's clock stands still here
    while (answer == null) {
      assertTrue("no answer", System.nanoTime() < deadline)
      instrumentation.waitForIdleSync()
      Thread.sleep(10)
    }
    return answer!!
  }

  private fun apksim(command: String): String {
    val out = instrumentation.uiAutomation.executeShellCommand("apksim $command")
    val answer = ParcelFileDescriptor.AutoCloseInputStream(out).use { it.readBytes().decodeToString() }
    assertTrue(answer, !answer.startsWith("error"))
    return answer
  }
}

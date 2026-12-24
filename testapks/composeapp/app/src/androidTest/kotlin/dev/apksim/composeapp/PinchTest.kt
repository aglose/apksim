package dev.apksim.composeapp

import androidx.test.core.app.ActivityScenario
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import androidx.test.uiautomator.By
import androidx.test.uiautomator.UiDevice
import androidx.test.uiautomator.UiObject2
import androidx.test.uiautomator.Until
import org.junit.Assert.assertEquals
import org.junit.Test
import org.junit.runner.RunWith

/** UiAutomator's own pinches, whose two fingers lift at the same time, the first one first. */
@RunWith(AndroidJUnit4::class)
class PinchTest {
  private val device = UiDevice.getInstance(InstrumentationRegistry.getInstrumentation())

  @Test fun pinchOpenEndsWithBothFingersLifted() = pinch { it.pinchOpen(0.5f) }

  @Test fun pinchCloseEndsWithBothFingersLifted() = pinch { it.pinchClose(0.5f) }

  private fun pinch(gesture: (UiObject2) -> Unit) {
    ActivityScenario.launch(TouchesActivity::class.java).use { scenario ->
      gesture(device.wait(Until.findObject(By.desc("touch pad")), 5_000))
      device.waitForIdle()
      var received = emptyList<String>()
      scenario.onActivity { received = it.received.toList() }
      // Which finger of the two lifts first is the system's choice: apksim lifts UiAutomator's first one last.
      val actions = received.map { it.substringBefore(' ') }
      assertEquals("$received", listOf("DOWN", "POINTER_DOWN", "MOVE", "POINTER_UP", "UP"), actions)
    }
  }
}

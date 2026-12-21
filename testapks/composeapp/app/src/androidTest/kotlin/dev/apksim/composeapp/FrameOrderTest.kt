package dev.apksim.composeapp

import android.os.SystemClock
import android.view.View
import android.view.ViewGroup
import android.widget.Button
import androidx.test.core.app.ActivityScenario
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.Assert.assertEquals
import org.junit.Test
import org.junit.runner.RunWith

/**
 * A window is drawn inside the frame, before any message the frame posted, as on a device (issue 1079). In a running
 * instance scripts/frame-order-check.sh checks the same screen (`apksim://frame-order`).
 */
@RunWith(AndroidJUnit4::class)
class FrameOrderTest {
  /** Compose lays the new text out before the effect the text change started. */
  @Test
  fun aTextSetInOneStepIsLaidOutBeforeItsEffectRuns() =
    assertEquals("layout 30, effect 30/30, effect 30/30", orderAfter("Set text", events = 3))

  /** A view a frame callback invalidated is drawn before the message the callback posted, and once. */
  @Test
  fun aViewIsDrawnBeforeAMessageItsFramePosted() =
    assertEquals("frame, draw, message", orderAfter("Draw", events = 3))

  /** A view that invalidates itself in its onDraw is drawn once in each frame: an animation keeps its speed. */
  @Test
  fun aViewThatInvalidatesItselfIsDrawnOncePerFrame() =
    assertEquals("frame, draw, frame, draw, frame, draw, frame", orderAfter("Animate", events = 7))

  /**
   * So is one that a message posted by its onDraw invalidates. Where the message falls is not asked here: a test run's
   * clock may have reached the next vsync, whose message is then due first (frame-order-check.sh asks it).
   */
  @Test
  fun aViewItsMessageInvalidatesIsDrawnOncePerFrame() {
    val ran = orderAfter("Step", events = 9).split(", ")
    assertEquals("$ran", 3, ran.count { it == "draw" })
    assertEquals("$ran", 2, ran.count { it == "message" })
    val drawsPerFrame = ran.joinToString("") { it.take(1) }.split("f").drop(1).map { frame -> frame.count { it == 'd' } }
    assertEquals("$ran", 1, drawsPerFrame.max())
  }

  /** What ran after a click on [button], once there are [events] of them and some time for more. */
  private fun orderAfter(button: String, events: Int): String =
    ActivityScenario.launch(FrameOrderActivity::class.java).use { scenario ->
      val instrumentation = InstrumentationRegistry.getInstrumentation()
      instrumentation.waitForIdleSync()
      var order = ""
      scenario.onActivity { it.window.decorView.button(button)!!.performClick() }
      val deadline = SystemClock.uptimeMillis() + 5_000
      while (order.split(", ").size < events && SystemClock.uptimeMillis() < deadline) {
        SystemClock.sleep(50)
        instrumentation.waitForIdleSync()
        scenario.onActivity { order = it.order }
      }
      SystemClock.sleep(200)
      instrumentation.waitForIdleSync()
      scenario.onActivity { order = it.order }
      order
    }

  private fun View.button(text: String): View? = when (this) {
    is Button -> takeIf { it.text.toString() == text }
    is ViewGroup -> (0 until childCount).firstNotNullOfOrNull { getChildAt(it).button(text) }
    else -> null
  }
}

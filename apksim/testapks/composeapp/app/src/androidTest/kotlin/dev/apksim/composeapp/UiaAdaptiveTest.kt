package dev.apksim.composeapp

import android.animation.ValueAnimator
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.view.Choreographer
import android.view.KeyEvent
import android.view.accessibility.AccessibilityEvent
import android.widget.TextView
import androidx.fragment.app.testing.launchFragmentInContainer
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import androidx.test.uiautomator.By
import androidx.test.uiautomator.Condition
import androidx.test.uiautomator.UiDevice
import androidx.test.uiautomator.Until
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith

/** Opt-in checks for apksim's scheduler, including the simulated time spent on redundant queries. */
@RunWith(AndroidJUnit4::class)
class UiaAdaptiveTest {
  private val args = InstrumentationRegistry.getArguments()
  private val realTime = args.getString("realtimeClock") == "true"

  // Check which path ran without putting a wall-clock speed requirement on a busy CI worker.
  private fun counter(name: String) = Class.forName("dev.apksim.UiaAdaptive", false, TextView::class.java.classLoader)
    .getDeclaredField(name).apply { isAccessible = true }.getInt(null)

  @Before
  fun adaptiveRun() {
    assumeTrue(args.getString("uiaAdaptive") == "true")
  }

  @Test
  fun repeatedQueriesStillRunDelayedWork() {
    val device = UiDevice.getInstance(InstrumentationRegistry.getInstrumentation())
    val scenario = launchFragmentInContainer<UiaEngineTest.Screen>(themeResId = android.R.style.Theme_Material_Light_NoActionBar)
    val frames = Choreographer.getInstance()
    val ticker = object : Choreographer.FrameCallback {
      override fun doFrame(time: Long) = frames.postFrameCallback(this)
    }
    try {
      lateinit var status: TextView
      scenario.onFragment { status = (it.requireView() as android.view.ViewGroup).getChildAt(0) as TextView }
      frames.postFrameCallback(ticker)
      val before = SystemClock.uptimeMillis()
      repeat(12) { assertTrue(device.hasObject(By.text("nothing yet"))) }
      if (!realTime) {
        // With the ordinary engine the recurring frame costs at least 250 ms of app time on every query.
        assertTrue("queries kept waiting for the ticker", SystemClock.uptimeMillis() - before < 2_500)
      }
      if (args.getString("uiaExpectProfile") == "true") assertTrue(counter("loaded") > 0)
      val action = counter("action")
      InstrumentationRegistry.getInstrumentation().sendKeyDownUpSync(KeyEvent.KEYCODE_SHIFT_LEFT)
      assertEquals(action + 1, counter("action"))
      repeat(3) { assertTrue(device.hasObject(By.text("nothing yet"))) }
      status.postOnAnimationDelayed({ status.text = "frame" }, 180)
      assertTrue("delayed frame callback", device.hasObject(By.text("frame")))
      repeat(3) { assertTrue(device.hasObject(By.text("frame"))) }
      val animator = ValueAnimator.ofFloat(0f, 1f).apply {
        startDelay = 180
        duration = 32
        addUpdateListener { status.text = "animated" }
        start()
      }
      try {
        assertTrue("delayed animator", device.hasObject(By.text("animated")))
      } finally {
        animator.cancel()
      }
      repeat(3) { assertTrue(device.hasObject(By.text("animated"))) }
      Handler(Looper.getMainLooper()).postDelayed({ status.text = "changed" }, 180)
      assertTrue("the pending change must hold the query", device.hasObject(By.text("changed")))
    } finally {
      frames.removeFrameCallback(ticker)
      scenario.close()
    }
  }

  private fun retry() = Thread.sleep(10)

  @Test
  fun onlyTheNamedHelperCanShortenSleeps() {
    val before = counter("polls")
    Thread.sleep(10)
    assertEquals(before, counter("polls"))
    retry()
    assertEquals(before + if (args.getString("uiaPollMethod") == "true") 1 else 0, counter("polls"))
  }

  @Test
  fun unrelatedEventsCannotSatisfyACondition() {
    val device = UiDevice.getInstance(InstrumentationRegistry.getInstrumentation())
    val scenario = launchFragmentInContainer<UiaEngineTest.Screen>(themeResId = android.R.style.Theme_Material_Light_NoActionBar)
    try {
      lateinit var status: TextView
      scenario.onFragment {
        status = (it.requireView() as android.view.ViewGroup).getChildAt(0) as TextView
        status.postDelayed({ status.text = "unrelated" }, 120)
        status.postDelayed({ status.text = "ready" }, 250)
      }
      assertTrue(device.wait(Until.hasObject(By.text("ready")), 2_000))
      assertTrue(!device.wait(Until.hasObject(By.text("missing")), 200))
      if (realTime) {
        val frames = Choreographer.getInstance()
        val ticker = object : Choreographer.FrameCallback {
          override fun doFrame(time: Long) {
            status.sendAccessibilityEvent(AccessibilityEvent.TYPE_VIEW_SELECTED)
            frames.postFrameCallback(this)
          }
        }
        val before = counter("wakes")
        frames.postFrameCallback(ticker)
        try {
          assertTrue(!device.wait(Until.hasObject(By.text("missing")), 1_000))
          assertEquals("no extra fast-forwarded checks during animation", before, counter("wakes"))
        } finally {
          frames.removeFrameCallback(ticker)
        }
        assertTrue(device.hasObject(By.text("ready")))
        var sent = false
        val condition = Condition<UiDevice, Boolean> {
          if (!sent) status.post {
            sent = true
            status.sendAccessibilityEvent(AccessibilityEvent.TYPE_VIEW_SELECTED)
          }
          sent
        }
        assertTrue(device.wait(condition, 2_000))
        assertTrue("quiet screen did not wake", counter("wakes") > before)
      }
    } finally {
      scenario.close()
    }
  }
}

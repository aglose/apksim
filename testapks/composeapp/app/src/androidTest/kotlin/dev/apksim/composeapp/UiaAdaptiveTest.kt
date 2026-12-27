package dev.apksim.composeapp

import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.view.Choreographer
import android.widget.TextView
import androidx.fragment.app.testing.launchFragmentInContainer
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import androidx.test.uiautomator.By
import androidx.test.uiautomator.UiDevice
import androidx.test.uiautomator.Until
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith

/** Opt-in checks for apksim's scheduler, including the simulated time spent on redundant queries. */
@RunWith(AndroidJUnit4::class)
class UiaAdaptiveTest {
  @Before
  fun adaptiveRun() {
    assumeTrue(InstrumentationRegistry.getArguments().getString("uiaAdaptive") == "true")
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
      if (InstrumentationRegistry.getArguments().getString("realtimeClock") != "true") {
        // With the ordinary engine the recurring frame costs at least 250 ms of app time on every query.
        assertTrue("queries kept waiting for the ticker", SystemClock.uptimeMillis() - before < 2_500)
      }
      Handler(Looper.getMainLooper()).postDelayed({ status.text = "changed" }, 180)
      assertTrue("the pending change must hold the query", device.hasObject(By.text("changed")))
    } finally {
      frames.removeFrameCallback(ticker)
      scenario.close()
    }
  }

  @Test
  fun unrelatedEventsCannotSatisfyACondition() {
    val device = UiDevice.getInstance(InstrumentationRegistry.getInstrumentation())
    val scenario = launchFragmentInContainer<UiaEngineTest.Screen>(themeResId = android.R.style.Theme_Material_Light_NoActionBar)
    try {
      scenario.onFragment {
        val status = (it.requireView() as android.view.ViewGroup).getChildAt(0) as TextView
        status.postDelayed({ status.text = "unrelated" }, 120)
        status.postDelayed({ status.text = "ready" }, 250)
      }
      assertTrue(device.wait(Until.hasObject(By.text("ready")), 2_000))
      assertTrue(!device.wait(Until.hasObject(By.text("missing")), 200))
    } finally {
      scenario.close()
    }
  }
}

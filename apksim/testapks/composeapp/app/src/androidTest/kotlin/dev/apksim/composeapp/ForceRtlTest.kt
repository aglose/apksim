package dev.apksim.composeapp

import android.os.ParcelFileDescriptor
import android.view.View
import androidx.test.core.app.ActivityScenario
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.Assert.assertEquals
import org.junit.Assume.assumeTrue
import org.junit.Test
import org.junit.runner.RunWith

/** apksim's `debug rtl`, in a test's shell: an activity that starts then is laid out right to left, in English. */
@RunWith(AndroidJUnit4::class)
class ForceRtlTest {
  private fun shell(command: String): String {
    val pfd = InstrumentationRegistry.getInstrumentation().uiAutomation.executeShellCommand(command)
    return ParcelFileDescriptor.AutoCloseInputStream(pfd).use { it.readBytes().decodeToString().trim() }
  }

  private fun direction(): Int {
    var direction = -1
    ActivityScenario.launch(SecondActivity::class.java).use { s ->
      s.onActivity { direction = it.window.decorView.layoutDirection.also { _ -> assertEquals(it.resources.configuration.layoutDirection, it.window.decorView.layoutDirection) } }
    }
    return direction
  }

  @Test
  fun aForcedDirectionReachesTheNextActivity() {
    assumeTrue("`apksim` is apksim's", shell("apksim battery").startsWith("battery: "))
    assertEquals(View.LAYOUT_DIRECTION_LTR, direction())
    shell("apksim debug rtl on")
    try {
      assertEquals(View.LAYOUT_DIRECTION_RTL, direction())
    } finally {
      shell("apksim debug rtl off")
    }
    assertEquals(View.LAYOUT_DIRECTION_LTR, direction())
  }
}

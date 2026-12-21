package dev.apksim.composeapp

import android.os.SystemClock
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.facebook.react.modules.core.JavaTimerManager
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class ReactTimerTest {
  @Test
  fun timerDeadlinesUseTheSameUptimeAsFrameCallbacks() {
    for (inlined in listOf(false, true)) {
      val before = SystemClock.uptimeMillis()
      val deadline = JavaTimerManager.createTimer(inlined, 500)
      val after = SystemClock.uptimeMillis()
      assertTrue("inlined=$inlined: $deadline outside [$before, $after] + 500", deadline in (before + 500)..(after + 500))
    }
  }
}

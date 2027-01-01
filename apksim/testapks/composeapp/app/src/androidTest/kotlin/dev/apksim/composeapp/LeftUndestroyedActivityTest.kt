package dev.apksim.composeapp

import android.app.Activity
import android.app.Application
import android.os.Bundle
import androidx.test.core.app.ActivityScenario
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.runner.lifecycle.ActivityLifecycleMonitorRegistry
import androidx.test.runner.lifecycle.Stage
import org.junit.Assert.assertEquals
import org.junit.Assume.assumeTrue
import org.junit.FixMethodOrder
import org.junit.Test
import org.junit.runner.RunWith
import org.junit.runners.MethodSorters

/**
 * A left-open activity whose teardown throws before it is destroyed: the lifecycle monitor, one for the process
 * (issue 758), must not hand it to the next test. The two tests run in this order, in one process; the second is skipped
 * when the first did not run before it in the same process.
 */
@RunWith(AndroidJUnit4::class)
@FixMethodOrder(MethodSorters.NAME_ASCENDING)
class LeftUndestroyedActivityTest {
  companion object {
    private var left: Activity? = null
  }

  @Test
  fun a_leavesAnActivityThatCannotBeDestroyed() {
    val app = ApplicationProvider.getApplicationContext<Application>()
    app.registerActivityLifecycleCallbacks(object : Application.ActivityLifecycleCallbacks {
      override fun onActivityPreDestroyed(a: Activity) {
        app.unregisterActivityLifecycleCallbacks(this)
        throw IllegalStateException("thrown on purpose by LeftUndestroyedActivityTest")
      }
      override fun onActivityCreated(a: Activity, b: Bundle?) {}
      override fun onActivityStarted(a: Activity) {}
      override fun onActivityResumed(a: Activity) {}
      override fun onActivityPaused(a: Activity) {}
      override fun onActivityStopped(a: Activity) {}
      override fun onActivitySaveInstanceState(a: Activity, b: Bundle) {}
      override fun onActivityDestroyed(a: Activity) {}
    })
    ActivityScenario.launch(MainActivity::class.java).onActivity { left = it }
  }

  @Test
  fun b_doesNotSeeIt() {
    assumeTrue(left != null)
    ActivityScenario.launch(MainActivity::class.java).use { scenario ->
      scenario.onActivity { now ->
        val monitor = ActivityLifecycleMonitorRegistry.getInstance()
        val live = Stage.values().filter { it != Stage.DESTROYED }.flatMap { monitor.getActivitiesInStage(it) }
        assertEquals(listOf<Activity>(now), live)
        assertEquals(Stage.DESTROYED, monitor.getLifecycleStageOf(left!!))
      }
    }
  }
}

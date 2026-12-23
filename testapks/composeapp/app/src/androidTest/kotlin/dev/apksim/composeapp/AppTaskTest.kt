package dev.apksim.composeapp

import android.app.Activity
import android.app.ActivityManager
import android.app.Application
import android.content.Context
import android.content.Intent
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.lifecycle.Lifecycle
import androidx.test.core.app.ActivityScenario
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith

/** The app's own task: Activity.getTaskId and ActivityManager.getAppTasks, and what an AppTask's calls do. */
@RunWith(AndroidJUnit4::class)
class AppTaskTest {
  private val instrumentation = InstrumentationRegistry.getInstrumentation()
  private val context = instrumentation.targetContext
  private val manager = context.getSystemService(ActivityManager::class.java)

  /** The task of [activity]: a device may still list ones of earlier tests. */
  private fun taskOf(activity: Activity) = manager.appTasks.single { it.taskInfo!!.taskId == activity.taskId }

  private fun taskIds() = manager.appTasks.map { it.taskInfo!!.taskId }

  private fun waitUntilDestroyed(scenario: ActivityScenario<*>) {
    instrumentation.waitForIdleSync()
    for (i in 1..50) if (scenario.state != Lifecycle.State.DESTROYED) Thread.sleep(100)
    assertEquals(Lifecycle.State.DESTROYED, scenario.state)
  }

  @Test
  fun theTaskIsTheActivitys() {
    ActivityScenario.launch(MainActivity::class.java).use { scenario ->
      scenario.onActivity {
        assertTrue("task id ${it.taskId}", it.taskId > 0)
        val info = taskOf(it).taskInfo!!
        assertEquals(it.componentName, info.topActivity)
        assertEquals(1, info.numActivities)
        assertTrue(info.isRunning)
        assertNotNull(info.baseIntent.component)
        assertTrue(manager.appTaskThumbnailSize.width > 0)
      }
    }
  }

  /** Where apps call it: `appTasks[0].setExcludeFromRecents(true)` in the first activity's onCreate. */
  @Test
  fun theTaskIsThereInOnCreate() {
    val app = context.applicationContext as Application
    var seen: List<Int>? = null
    var id = 0
    val callbacks = object : Application.ActivityLifecycleCallbacks {
      override fun onActivityCreated(activity: Activity, savedInstanceState: Bundle?) {
        id = activity.taskId
        seen = manager.appTasks.map { it.taskInfo!!.taskId }
      }
      override fun onActivityStarted(activity: Activity) {}
      override fun onActivityResumed(activity: Activity) {}
      override fun onActivityPaused(activity: Activity) {}
      override fun onActivityStopped(activity: Activity) {}
      override fun onActivitySaveInstanceState(activity: Activity, outState: Bundle) {}
      override fun onActivityDestroyed(activity: Activity) {}
    }
    app.registerActivityLifecycleCallbacks(callbacks)
    try {
      ActivityScenario.launch(MainActivity::class.java).close()
    } finally {
      app.unregisterActivityLifecycleCallbacks(callbacks)
    }
    assertTrue("$id in $seen", id in seen!!)
  }

  @Test
  fun excludeFromRecentsIsInTheTasksIntent() {
    ActivityScenario.launch(MainActivity::class.java).use { scenario ->
      scenario.onActivity {
        fun excluded() = taskOf(it).taskInfo!!.baseIntent.flags and Intent.FLAG_ACTIVITY_EXCLUDE_FROM_RECENTS != 0
        assertFalse(excluded())
        taskOf(it).setExcludeFromRecents(true)
        assertTrue(excluded())
        taskOf(it).setExcludeFromRecents(false)
        assertFalse(excluded())
      }
    }
  }

  /** The log-out and "exit app" idiom: every activity of the task goes. */
  @Test
  fun finishAndRemoveTaskDestroysTheActivities() {
    val scenario = ActivityScenario.launch(MainActivity::class.java)
    lateinit var activity: Activity
    scenario.onActivity {
      activity = it
      for (t in manager.appTasks) t.finishAndRemoveTask()
    }
    instrumentation.waitForIdleSync()
    for (i in 1..50) if (scenario.state != Lifecycle.State.DESTROYED) Thread.sleep(100)
    assertEquals(Lifecycle.State.DESTROYED, scenario.state)
    assertTrue(activity.isDestroyed)
    assertTrue("no task left", manager.appTasks.isEmpty())
  }

  /**
   * A removed task's id is never given again: the next launch is a new task with a new id, which an app that warns
   * once per task relies on. While it finishes, the activity keeps the id; the task is no longer listed at once.
   */
  @Test
  fun taskRemovalGivesNewTaskId() {
    val intent = Intent(context, ComponentActivity::class.java)
      .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_MULTIPLE_TASK)
    var first = -1
    ActivityScenario.launch<ComponentActivity>(intent).use { scenario ->
      scenario.onActivity {
        first = it.taskId
        assertTrue("$first in ${taskIds()}", first in taskIds())
        it.finishAndRemoveTask()
        assertEquals(first, it.taskId)
        assertFalse("$first in ${taskIds()}", first in taskIds())
      }
    }
    ActivityScenario.launch<ComponentActivity>(intent).use { scenario ->
      scenario.onActivity {
        assertNotEquals(first, it.taskId)
        assertTrue("${it.taskId} in ${taskIds()}", it.taskId in taskIds())
        assertFalse("$first in ${taskIds()}", first in taskIds())
      }
    }
  }

  /** The same through ActivityManager.AppTask, whose handle stays the old task's. */
  @Test
  fun appTaskRemovalGivesNewTaskId() {
    val scenario = ActivityScenario.launch(MainActivity::class.java)
    var first = -1
    lateinit var removed: ActivityManager.AppTask
    scenario.onActivity {
      first = it.taskId
      removed = taskOf(it)
      removed.finishAndRemoveTask()
      assertEquals(first, it.taskId)
      assertFalse("$first in ${taskIds()}", first in taskIds())
    }
    waitUntilDestroyed(scenario)
    ActivityScenario.launch(MainActivity::class.java).use { next ->
      next.onActivity {
        assertNotEquals(first, it.taskId)
        assertEquals(it.componentName, taskOf(it).taskInfo!!.topActivity)
        assertFalse("$first in ${taskIds()}", first in taskIds())
        assertTrue("the old handle is gone", runCatching { removed.taskInfo }.isFailure)
      }
    }
  }

  /** A device starts a new task too once the old one has no activity left, after a plain finish() or close(). */
  @Test
  fun aLaunchAfterTheLastActivityFinishedIsANewTask() {
    var first = -1
    ActivityScenario.launch(MainActivity::class.java).use { scenario -> scenario.onActivity { first = it.taskId } }
    var second = -1
    ActivityScenario.launch(MainActivity::class.java).use { scenario -> scenario.onActivity { second = it.taskId } }
    assertNotEquals(first, second)
    val scenario = ActivityScenario.launch(MainActivity::class.java)
    var third = -1
    scenario.onActivity {
      third = it.taskId
      it.finish()
      assertEquals(third, it.taskId)
    }
    waitUntilDestroyed(scenario)
    ActivityScenario.launch(MainActivity::class.java).use { next ->
      next.onActivity { assertTrue("${it.taskId} after $first, $second, $third", it.taskId !in listOf(first, second, third)) }
    }
  }

  /** The test does not wait for the finished activity's destroy (ActivityScenario.launch idles the main thread itself). */
  @Test
  fun aLaunchRightAfterTheLastActivityFinishedIsANewTask() {
    val finishing = ActivityScenario.launch(MainActivity::class.java)
    var first = -1
    finishing.onActivity {
      first = it.taskId
      it.finish()
    }
    ActivityScenario.launch(MainActivity::class.java).use { next -> next.onActivity { assertNotEquals(first, it.taskId) } }
    finishing.close()
  }

  /** A recreated activity is the same record in the same task. */
  @Test
  fun recreateKeepsTheTask() {
    ActivityScenario.launch(MainActivity::class.java).use { scenario ->
      var before = -1
      scenario.onActivity { before = it.taskId }
      scenario.recreate()
      scenario.onActivity {
        assertEquals(before, it.taskId)
        assertEquals(before, taskOf(it).taskInfo!!.taskId)
      }
    }
  }

  @Test
  fun tasksATestSetWin() {
    val shadows = try {
      Class.forName("org.robolectric.shadows.ShadowAppTask", true, Context::class.java.classLoader)
    } catch (e: ClassNotFoundException) {
      org.junit.Assume.assumeNoException("a device has no shadows", e)
      throw e
    }
    val task = shadows.getMethod("newInstance").invoke(null) as ActivityManager.AppTask
    val shadow = Class.forName("org.robolectric.shadow.api.Shadow", true, Context::class.java.classLoader)
      .getMethod("extract", Any::class.java).invoke(null, manager)!!
    shadow.javaClass.getMethod("setAppTasks", List::class.java).invoke(shadow, listOf(task))
    assertEquals(listOf(task), manager.appTasks)
    task.finishAndRemoveTask()  // recorded, as Robolectric's; nothing is finished
  }
}

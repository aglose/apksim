package dev.apksim.composeapp

import android.app.Activity
import android.app.ActivityManager
import android.app.Application
import android.app.PendingIntent
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.content.IntentSender
import android.os.Build
import android.os.Bundle
import androidx.lifecycle.Lifecycle
import androidx.test.core.app.ActivityScenario
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import androidx.test.runner.lifecycle.ActivityLifecycleMonitorRegistry
import androidx.test.runner.lifecycle.Stage
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Test
import org.junit.runner.RunWith

/**
 * With `-e startActivities true` (apksim's --start-activities): an activity the app starts comes up, as on a device,
 * and the one that started it is stopped behind it.
 */
@RunWith(AndroidJUnit4::class)
class StartActivityTest {
  @Test
  fun anActivityTheAppStartsComesUp() {
    assumeTrue(InstrumentationRegistry.getArguments().getString("startActivities") == "true")
    SecondActivity.createdWith = null
    SecondActivity.resumed = false
    ActivityScenario.launch(MainActivity::class.java).use { scenario ->
      scenario.onActivity { it.startActivity(Intent(it, SecondActivity::class.java).putExtra("from", "main")) }
      InstrumentationRegistry.getInstrumentation().waitForIdleSync()
      assertEquals("main", SecondActivity.createdWith)
      assertTrue(SecondActivity.resumed)
      assertEquals(Lifecycle.State.CREATED, scenario.state)
    }
  }

  /** Activity.startActivityIfNeeded starts another activity; an intent the caller itself would get stays with it. */
  @Test
  fun anActivityIsStartedOnlyIfNeeded() {
    assumeTrue(InstrumentationRegistry.getArguments().getString("startActivities") == "true")
    SecondActivity.createdWith = null
    SecondActivity.resumed = false
    ActivityScenario.launch(MainActivity::class.java).use { scenario ->
      scenario.onActivity {
        // The caller's own, whatever its launch mode and the flags, as long as no task is made for it.
        for (flags in listOf(0, Intent.FLAG_ACTIVITY_SINGLE_TOP, Intent.FLAG_ACTIVITY_NEW_TASK, Intent.FLAG_ACTIVITY_MULTIPLE_TASK)) {
          assertFalse(it.startActivityIfNeeded(Intent(it, MainActivity::class.java).addFlags(flags), -1))
        }
        assertFalse(it.startActivityIfNeeded(Intent(it, MainActivity::class.java), 5))
        assertTrue(it.startActivityIfNeeded(second(it).putExtra("from", "if needed"), -1))
      }
      InstrumentationRegistry.getInstrumentation().waitForIdleSync()
      assertEquals("if needed", SecondActivity.createdWith)
      assertTrue(SecondActivity.resumed)
    }
  }

  /** Activity.startNextMatchingActivity: the one after the caller of those that take the caller's data, and none after the last. */
  @Test
  fun theNextMatchingActivityIsStarted() {
    assumeTrue(InstrumentationRegistry.getArguments().getString("startActivities") == "true")
    val context = InstrumentationRegistry.getInstrumentation().targetContext
    val view = Intent(Intent.ACTION_VIEW, Uri.parse("apksim-next://any")).setPackage(context.packageName)
    val all = context.packageManager.queryIntentActivities(view, PackageManager.MATCH_DEFAULT_ONLY).map { it.activityInfo.name.substringAfterLast('.') }
    assertEquals(listOf("NextFirst", "NextSecond"), all.sorted())
    SecondActivity.createdWith = null
    ActivityScenario.launch<SecondActivity>(Intent(view).setClassName(context, "dev.apksim.composeapp." + all[0])).use { scenario ->
      scenario.onActivity { assertTrue(it.startNextMatchingActivity(Intent(Intent.ACTION_VIEW).setPackage(it.packageName).putExtra("from", "next"))) }
      InstrumentationRegistry.getInstrumentation().waitForIdleSync()
      assertEquals("next", SecondActivity.createdWith)
    }
    ActivityScenario.launch<SecondActivity>(Intent(view).setClassName(context, "dev.apksim.composeapp." + all[1])).use { scenario ->
      scenario.onActivity { assertFalse(it.startNextMatchingActivity(Intent(Intent.ACTION_VIEW).setPackage(it.packageName))) }
    }
  }

  /** And whoever waits for the caller's result gets that one's. ART only: ActivityScenario's result on the default engine is its caller's own. */
  @Test
  fun theNextMatchingActivityAnswersForItsCaller() {
    assumeTrue(Build.FINGERPRINT.startsWith("apksim/standalone/"))
    assumeTrue(InstrumentationRegistry.getArguments().getString("startActivities") == "true")
    val context = InstrumentationRegistry.getInstrumentation().targetContext
    val view = Intent(Intent.ACTION_VIEW, Uri.parse("apksim-next://any")).setPackage(context.packageName)
    val first = context.packageManager.queryIntentActivities(view, PackageManager.MATCH_DEFAULT_ONLY)[0].activityInfo.name
    ActivityScenario.launchActivityForResult<SecondActivity>(Intent(view).setClassName(context, first)).use { scenario ->
      scenario.onActivity { it.startNextMatchingActivity(Intent(Intent.ACTION_VIEW).setPackage(it.packageName)) }
      InstrumentationRegistry.getInstrumentation().waitForIdleSync()
      InstrumentationRegistry.getInstrumentation().runOnMainSync {
        ActivityLifecycleMonitorRegistry.getInstance().getActivitiesInStage(Stage.RESUMED).single().apply { setResult(7) }.finish()
      }
      InstrumentationRegistry.getInstrumentation().waitForIdleSync()
      scenario.onActivity { it.finish() }
      assertEquals(7, scenario.result.resultCode)
    }
  }

  /** An activity that finishes in onCreate gets onDestroy next, and the one that started it comes back. */
  @Test
  fun anActivityThatFinishesInOnCreateIsNotStarted() {
    assumeTrue(InstrumentationRegistry.getArguments().getString("startActivities") == "true")
    SecondActivity.callbacks.clear()
    ActivityScenario.launch(MainActivity::class.java).use { scenario ->
      scenario.onActivity { it.startActivity(second(it).putExtra("redirect", true)) }
      InstrumentationRegistry.getInstrumentation().waitForIdleSync()
      for (i in 1..50) if ("destroy" !in SecondActivity.callbacks) Thread.sleep(100)
      assertEquals(listOf("create", "destroy"), SecondActivity.callbacks.toList())
      for (i in 1..50) if (scenario.state != Lifecycle.State.RESUMED) Thread.sleep(100)
      assertEquals(Lifecycle.State.RESUMED, scenario.state)
    }
  }

  private fun callbacksOf(intent: Intent, act: (ActivityScenario<SecondActivity>) -> Unit = {}): List<String> {
    SecondActivity.callbacks.clear()
    ActivityScenario.launch<SecondActivity>(intent).use { scenario ->
      act(scenario)
      InstrumentationRegistry.getInstrumentation().waitForIdleSync()
      for (i in 1..50) if (scenario.state != Lifecycle.State.DESTROYED) Thread.sleep(100)
      assertEquals(Lifecycle.State.DESTROYED, scenario.state)
    }
    return SecondActivity.callbacks.toList()
  }

  private fun second() = Intent(InstrumentationRegistry.getInstrumentation().targetContext, SecondActivity::class.java)

  /** One that finishes in onStart is not resumed. */
  @Test
  fun anActivityThatFinishesInOnStartIsNotResumed() {
    assertEquals(listOf("create", "start", "postCreate", "stop", "destroy"), callbacksOf(second().putExtra("finishInStart", true)))
  }

  /** Nor is one started that finishes as it is made again. */
  @Test
  fun anActivityThatFinishesAsItIsRecreatedIsNotStarted() {
    val all = callbacksOf(second().putExtra("once", true)) { s -> s.onActivity { it.recreate() } }
    assertEquals(listOf("create", "destroy"), all.takeLast(2))
    assertEquals(listOf("create", "start", "postCreate", "resume", "pause", "stop", "destroy", "create", "destroy"), all)
  }

  /** NEW_TASK | CLEAR_TASK (an app restarting itself): a new instance comes up and the old one is destroyed. */
  @Test
  fun aClearTaskStartRecreatesTheActivity() {
    assumeTrue(InstrumentationRegistry.getArguments().getString("startActivities") == "true")
    ActivityScenario.launch(MainActivity::class.java).use { scenario ->
      lateinit var first: MainActivity
      scenario.onActivity {
        first = it
        it.startActivity(Intent(it, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TASK))
      }
      InstrumentationRegistry.getInstrumentation().waitForIdleSync()
      assertTrue("the first instance is destroyed", first.isDestroyed)
      // The lifecycle monitor answers on the main thread only; a device runs this body on the instrumentation's.
      var resumed: Collection<android.app.Activity> = emptyList()
      InstrumentationRegistry.getInstrumentation().runOnMainSync {
        resumed = androidx.test.runner.lifecycle.ActivityLifecycleMonitorRegistry.getInstance()
          .getActivitiesInStage(androidx.test.runner.lifecycle.Stage.RESUMED).toList()
      }
      assertTrue("a new MainActivity is resumed: $resumed", resumed.any { it is MainActivity && it !== first })
    }
  }

  /** The task ids of the SecondActivity that comes up next and of the activity [start] is run on (the one launched). */
  private fun taskIdsAcross(start: (Activity) -> Unit): Pair<Int, Int> {
    assumeTrue(InstrumentationRegistry.getArguments().getString("startActivities") == "true")
    val instrumentation = InstrumentationRegistry.getInstrumentation()
    var before = -1
    SecondActivity.resumed = false
    ActivityScenario.launch(MainActivity::class.java).use { scenario ->
      scenario.onActivity {
        before = it.taskId
        start(it)
      }
      instrumentation.waitForIdleSync()
      for (i in 1..50) if (!SecondActivity.resumed || scenario.state != Lifecycle.State.DESTROYED) Thread.sleep(100)
      assertTrue(SecondActivity.resumed)
      assertEquals("the first activity is gone", Lifecycle.State.DESTROYED, scenario.state)
    }
    var after = -1
    instrumentation.runOnMainSync {
      val second = ActivityLifecycleMonitorRegistry.getInstance().getActivitiesInStage(Stage.RESUMED).single()
      after = second.taskId
      val tasks = second.getSystemService(ActivityManager::class.java).appTasks.map { it.taskInfo!! }
      assertTrue("$after in ${tasks.map { it.taskId }}", after in tasks.map { it.taskId })
      baseIntent = tasks.single { it.taskId == after }.baseIntent
      second.finish()
    }
    instrumentation.waitForIdleSync()
    return before to after
  }

  /** The task's intent when the last [taskIdsAcross] was over. */
  private var baseIntent: Intent? = null

  private fun second(from: Activity) = Intent(from, SecondActivity::class.java)

  private open class Callbacks : Application.ActivityLifecycleCallbacks {
    override fun onActivityCreated(activity: Activity, savedInstanceState: Bundle?) {}
    override fun onActivityStarted(activity: Activity) {}
    override fun onActivityResumed(activity: Activity) {}
    override fun onActivityPaused(activity: Activity) {}
    override fun onActivityStopped(activity: Activity) {}
    override fun onActivitySaveInstanceState(activity: Activity, outState: Bundle) {}
    override fun onActivityDestroyed(activity: Activity) {}
  }

  /** A splash screen's hand-off: the next activity starts in the task of the one that finishes behind it. */
  @Test
  fun aHandOffStaysInTheTask() {
    val (before, after) = taskIdsAcross {
      it.startActivity(second(it))
      it.finish()
    }
    assertEquals(before, after)
  }

  /** From no activity: a task that had one left when this was asked for is reused, as the launcher's would be. */
  @Test
  fun aHandOffFromTheApplicationStaysInTheTask() {
    val (before, after) = taskIdsAcross {
      it.applicationContext.startActivity(second(it).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
      it.finish()
    }
    assertEquals(before, after)
  }

  /** The same while the one on top finishes: the task has another activity below it, which goes only after the start. */
  @Test
  fun aHandOffFromTheApplicationBelowAFinishingActivityStaysInTheTask() {
    val (before, after) = taskIdsAcross { first ->
      val app = first.application
      app.registerActivityLifecycleCallbacks(object : Callbacks() {
        override fun onActivityResumed(activity: Activity) {
          if (activity !is SecondActivity) return
          app.unregisterActivityLifecycleCallbacks(this)
          activity.finish()
          app.startActivity(second(activity).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
          first.finish()
        }
      })
      first.startActivity(second(first))
    }
    assertEquals(before, after)
  }

  /** The task keeps the intent that started it, and what was said about it, when that one's activity has gone. */
  @Test
  fun aHandOffKeepsTheTasksIntent() {
    taskIdsAcross {
      it.getSystemService(ActivityManager::class.java).appTasks.single { task -> task.taskInfo!!.taskId == it.taskId }.setExcludeFromRecents(true)
      it.startActivity(second(it))
      it.finish()
    }
    assertEquals(MainActivity::class.java.name, baseIntent!!.component!!.className)
    assertTrue("excluded", baseIntent!!.flags and Intent.FLAG_ACTIVITY_EXCLUDE_FROM_RECENTS != 0)
  }

  /** Finished by the app and cleared with the task: the activity goes once. */
  @Test
  fun aFinishingActivityThatAClearTaskStartEndsIsDestroyedOnce() {
    val destroyed = mutableListOf<Activity>()
    val app = InstrumentationRegistry.getInstrumentation().targetContext.applicationContext as Application
    val callbacks = object : Callbacks() {
      override fun onActivityDestroyed(activity: Activity) { destroyed += activity }
    }
    app.registerActivityLifecycleCallbacks(callbacks)
    try {
      taskIdsAcross {
        it.finish()
        it.startActivity(second(it).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TASK))
      }
    } finally {
      app.unregisterActivityLifecycleCallbacks(callbacks)
    }
    assertEquals(destroyed.toString(), 1, destroyed.count { it is MainActivity })
  }

  /** The other order: the finishing activity is still there, and starts the next one in its own task. */
  @Test
  fun aFinishingActivityStartsTheNextInItsTask() {
    val (before, after) = taskIdsAcross {
      it.finish()
      it.startActivity(second(it))
    }
    assertEquals(before, after)
  }

  /** With NEW_TASK a task whose every activity is finishing is not one to reuse. */
  @Test
  fun aNewTaskStartFromTheLastFinishingActivityIsANewTask() {
    val (before, after) = taskIdsAcross {
      it.finish()
      it.startActivity(second(it).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
    }
    assertNotEquals(before, after)
  }

  /** The same without NEW_TASK, from an activity whose task was removed (apksim's answer; not compared with a device). */
  @Test
  fun aRemovedActivityDoesNotPassItsTaskOn() {
    val (before, after) = taskIdsAcross {
      it.finishAndRemoveTask()
      it.startActivity(second(it))
    }
    assertNotEquals(before, after)
  }

  /** A removed task is not reused either. */
  @Test
  fun aStartAfterTheTaskWasRemovedIsANewTask() {
    val (before, after) = taskIdsAcross {
      it.finishAndRemoveTask()
      it.startActivity(second(it).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
    }
    assertNotEquals(before, after)
  }

  /** What the one who sends a PendingIntent fills in reaches the activity, as a tap on a widget's list row does. */
  @Test
  fun anIntentSendersFillInIntentReachesTheActivity() {
    assumeTrue(InstrumentationRegistry.getArguments().getString("startActivities") == "true")
    for (from in listOf("the activity", "the application", "send")) {
      SecondActivity.createdWith = null
      ActivityScenario.launch(MainActivity::class.java).use { scenario ->
        scenario.onActivity {
          val pending = PendingIntent.getActivity(it, 7, Intent(it, SecondActivity::class.java), PendingIntent.FLAG_MUTABLE)
          val fillIn = Intent().putExtra("from", from)
          val context = if (from == "the activity") it else it.applicationContext
          if (from == "send") pending.send(context, 0, fillIn) else context.startIntentSender(pending.intentSender, fillIn, 0, 0, 0)
        }
        for (i in 1..100) if (SecondActivity.createdWith == null) Thread.sleep(50)
        assertEquals(from, SecondActivity.createdWith)
      }
    }
  }

  /** A cancelled one is refused, a FLAG_ONE_SHOT one makes one start, and an immutable one takes nothing that is filled in. */
  @Test
  fun anIntentSenderKeepsToItsFlags() {
    assumeTrue(InstrumentationRegistry.getArguments().getString("startActivities") == "true")
    SecondActivity.createdWith = null
    ActivityScenario.launch(MainActivity::class.java).use { scenario ->
      scenario.onActivity {
        fun pending(code: Int, flags: Int) =
          PendingIntent.getActivity(it, code, Intent(it, SecondActivity::class.java).putExtra("from", "the app"), PendingIntent.FLAG_IMMUTABLE or flags)
        val cancelled = pending(8, 0).apply { cancel() }.intentSender
        assertThrows(IntentSender.SendIntentException::class.java) { it.startIntentSender(cancelled, null, 0, 0, 0) }
        assertThrows(IntentSender.SendIntentException::class.java) { it.startIntentSenderForResult(cancelled, 3, null, 0, 0, 0) }
        val once = pending(9, PendingIntent.FLAG_ONE_SHOT).intentSender
        it.startIntentSender(once, Intent().putExtra("from", "the row"), 0, 0, 0)
        assertThrows(IntentSender.SendIntentException::class.java) { it.startIntentSender(once, null, 0, 0, 0) }
      }
      for (i in 1..100) if (SecondActivity.createdWith == null) Thread.sleep(50)
      assertEquals("the app", SecondActivity.createdWith)
    }
  }
}

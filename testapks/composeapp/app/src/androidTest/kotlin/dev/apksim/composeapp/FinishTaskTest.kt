package dev.apksim.composeapp

import android.app.Activity
import android.app.Application
import android.app.PendingIntent
import android.content.Intent
import android.os.Bundle
import androidx.test.core.app.ActivityScenario
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import java.util.concurrent.CopyOnWriteArrayList
import kotlin.concurrent.thread
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith

/**
 * Which activities of a task end with finishAffinity() and finishAndRemoveTask(), with `-e startActivities true`
 * (apksim's --start-activities). The same on an API 37 emulator.
 */
@RunWith(AndroidJUnit4::class)
class FinishTaskTest {
  private val instrumentation = InstrumentationRegistry.getInstrumentation()
  private val app = instrumentation.targetContext.applicationContext as Application
  /** In the order they came: 0 is the task's root. */
  private val made = CopyOnWriteArrayList<Activity>()
  private val events = CopyOnWriteArrayList<String>()
  /** What finishes as it is destroyed. */
  private var atEnd: Activity? = null
  private val callbacks = object : Application.ActivityLifecycleCallbacks {
    override fun onActivityCreated(activity: Activity, savedInstanceState: Bundle?) { made += activity }
    override fun onActivityStarted(activity: Activity) {}
    override fun onActivityResumed(activity: Activity) { events += "resumed ${made.indexOf(activity)}" }
    override fun onActivityPaused(activity: Activity) {}
    override fun onActivityStopped(activity: Activity) {}
    override fun onActivitySaveInstanceState(activity: Activity, outState: Bundle) {}
    override fun onActivityDestroyed(activity: Activity) {
      events += "destroyed ${made.indexOf(activity)}"
      if (activity == atEnd) activity.finish()
    }
  }

  @Before fun watch() {
    assumeTrue(InstrumentationRegistry.getArguments().getString("startActivities") == "true")
    app.registerActivityLifecycleCallbacks(callbacks)
  }

  @After fun leave() {
    app.unregisterActivityLifecycleCallbacks(callbacks)
    instrumentation.runOnMainSync { made.filter { !it.isFinishing && !it.isDestroyed }.forEach { it.finish() } }
    instrumentation.waitForIdleSync()
  }

  private fun waitFor(what: String, condition: () -> Boolean) {
    for (i in 1..100) {
      instrumentation.waitForIdleSync()
      if (condition()) return
      Thread.sleep(50)
    }
    throw AssertionError("timed out waiting for $what: $events")
  }

  /** A task of these, the first at its root. With [apart], that one is the root of another task. */
  private fun task(vararg classes: Class<out Activity>, apart: Int = -1) {
    ActivityScenario.launch<Activity>(Intent(app, classes[0]))
    waitFor("the root") { "resumed 0" in events }
    for (i in 1 until classes.size) {
      val flags = if (i == apart) Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_MULTIPLE_TASK else 0
      instrumentation.runOnMainSync { made[i - 1].startActivity(Intent(made[i - 1], classes[i]).addFlags(flags)) }
      waitFor("activity $i") { "resumed $i" in events }
    }
    events.clear()
  }

  private fun on(i: Int, what: Activity.() -> Unit) = instrumentation.runOnMainSync { made[i].what() }

  private fun destroyed() = events.filter { it.startsWith("destroyed") }.sorted()

  /** What is left settles: nothing more goes in this time. */
  private fun settled(): List<String> {
    Thread.sleep(500)
    instrumentation.waitForIdleSync()
    return destroyed()
  }

  @Test fun finishAffinityEndsThoseBelow() {
    task(SecondActivity::class.java, SecondActivity::class.java, SecondActivity::class.java)
    on(2) { finishAffinity() }
    waitFor("the end of the task") { destroyed().size == 3 }
    assertEquals(listOf("destroyed 0", "destroyed 1", "destroyed 2"), settled())
    assertTrue("none came up in between: $events", events.none { it.startsWith("resumed") })
  }

  @Test fun finishAffinityLeavesThoseAbove() {
    task(SecondActivity::class.java, SecondActivity::class.java, SecondActivity::class.java)
    on(1) { finishAffinity() }
    waitFor("the end of two") { destroyed().size == 2 }
    assertEquals(listOf("destroyed 0", "destroyed 1"), settled())
    assertEquals(false, made[2].isFinishing)
  }

  @Test fun finishAffinityStopsAtAnotherAffinity() {
    task(SecondActivity::class.java, OtherAffinityActivity::class.java, SecondActivity::class.java, SecondActivity::class.java)
    assertEquals(1, made.map { it.taskId }.toSet().size)
    on(3) { finishAffinity() }
    waitFor("the end of two") { destroyed().size == 2 }
    assertEquals(listOf("destroyed 2", "destroyed 3"), settled())
    assertTrue("$events", "resumed 1" in events)
  }

  @Test fun finishAffinityLeavesAnotherTask() {
    task(SecondActivity::class.java, SecondActivity::class.java, SecondActivity::class.java, apart = 1)
    // What getIntent() says by then is the app's, and says nothing of the task.
    on(1) { intent = Intent(this, SecondActivity::class.java) }
    on(2) { finishAffinity() }
    waitFor("the end of two") { destroyed().size == 2 }
    assertEquals(listOf("destroyed 1", "destroyed 2"), settled())
    assertTrue("$events", "resumed 0" in events)
  }

  /** The activity asks for what it starts with an IntentSender, and has it in its own task. */
  @Test fun anIntentSendersActivityIsInTheTaskOfItsCaller() {
    task(SecondActivity::class.java, OtherAffinityActivity::class.java, apart = 1)
    on(1) {
      val made = PendingIntent.getActivity(this, 0, Intent(this, SecondActivity::class.java), PendingIntent.FLAG_IMMUTABLE)
      startIntentSender(made.intentSender, null, 0, 0, 0)
    }
    waitFor("activity 2") { "resumed 2" in events }
    events.clear()
    on(1) { finishAndRemoveTask() }
    waitFor("the end of two") { destroyed().size == 2 }
    assertEquals(listOf("destroyed 1", "destroyed 2"), settled())
    assertEquals(false, made[0].isFinishing)
  }

  @Test fun anotherThreadMayCallFinishAffinity() {
    task(SecondActivity::class.java, SecondActivity::class.java, SecondActivity::class.java)
    made[1].finishAffinity()
    waitFor("the end of two") { destroyed().size == 2 }
    assertEquals(listOf("destroyed 0", "destroyed 1"), settled())
    assertEquals(false, made[2].isFinishing)
    made[2].setResult(Activity.RESULT_OK)
    assertThrows(IllegalStateException::class.java) { made[2].finishAffinity() }
  }

  @Test fun anotherThreadMayCallFinishAndRemoveTask() {
    task(SecondActivity::class.java, SecondActivity::class.java)
    made[0].finishAndRemoveTask()
    waitFor("the end of the task") { destroyed().size == 2 }
    assertEquals(listOf("destroyed 0", "destroyed 1"), settled())
  }

  /** From another thread, which the main one waits for, so that nothing is destroyed before. */
  private fun onAnother(what: () -> Unit) = instrumentation.runOnMainSync { thread { what() }.join() }

  /** The call has reached the system when it returns (android-17's Activity sets mFinished then), so a start right after joins no activity that goes. */
  @Test fun whatAnotherThreadEndsIsFinishingAtOnce() {
    for ((i, call) in listOf<Pair<Int, Activity.() -> Unit>>(1 to { finishAffinity() }, 0 to { finishAndRemoveTask() })) {
      task(SecondActivity::class.java, SecondActivity::class.java)
      val task = made[0].taskId
      var finishing = false
      onAnother {
        made[i].call()
        finishing = made[i].isFinishing
        app.startActivity(Intent(app, SecondActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP))
      }
      assertTrue("activity $i is finishing", finishing)
      waitFor("the next one") { "resumed 2" in events && destroyed().size == 2 }
      assertEquals(listOf("destroyed 0", "destroyed 1"), settled())
      assertEquals(false, made[2].isFinishing)
      assertNotEquals(task, made[2].taskId)
      on(2) { finish() }
      waitFor("its end") { destroyed().size == 3 }
      made.clear()
      events.clear()
    }
  }

  /** The start is asked for by the activity that goes, without a task of its own. */
  @Test fun whatTheCallerStartsNextOnAnotherThreadStays() {
    task(SecondActivity::class.java, SecondActivity::class.java)
    onAnother {
      made[0].finishAndRemoveTask()
      made[0].startActivity(Intent(made[0], SecondActivity::class.java))
    }
    waitFor("the next one") { "resumed 2" in events && destroyed().size == 2 }
    assertEquals(listOf("destroyed 0", "destroyed 1"), settled())
    assertEquals(false, made[2].isFinishing)
  }

  /** What calls these may have kept the instance from before a rotation: its place in the task is the new one's. */
  @Test fun oneThatWasMadeAgainStillEndsItsTask() {
    for (call in listOf<Activity.() -> Unit>({ finishAffinity() }, { finishAndRemoveTask() }, { finish() })) {
      task(SecondActivity::class.java)
      on(0) { recreate() }
      waitFor("the new one") { "resumed 1" in events && "destroyed 0" in events }
      events.clear()
      on(0, call)
      waitFor("its end") { destroyed().isNotEmpty() }
      assertEquals(listOf("destroyed 1"), settled())
      made.clear()
      events.clear()
    }
  }

  @Test fun theResultIsTheOneThatTheCallerHasSet() {
    for (call in listOf<Activity.() -> Unit>({ finish() }, { finishAndRemoveTask() })) {
      ActivityScenario.launchActivityForResult<Activity>(Intent(app, SecondActivity::class.java)).use { scenario ->
        var old: Activity? = null
        scenario.onActivity { old = it }
        scenario.recreate()
        scenario.onActivity { it.setResult(7) }
        instrumentation.runOnMainSync {
          old!!.setResult(Activity.RESULT_OK, Intent().putExtra("is", "sent"))
          old!!.call()
        }
        assertEquals(Activity.RESULT_OK, scenario.result.resultCode)
        assertEquals("sent", scenario.result.resultData.getStringExtra("is"))
      }
    }
  }

  /** Its onDestroy is a part of being made again, and the call ends the new one. */
  @Test fun finishAsItIsMadeAgainEndsTheNewOne() {
    task(SecondActivity::class.java)
    atEnd = made[0]
    on(0) { recreate() }
    waitFor("both ends") { destroyed().size == 2 }
    assertEquals(listOf("destroyed 0", "destroyed 1"), settled())
  }

  /** It cannot give a result, and says so. */
  @Test fun finishAffinityWithAResultIsRefused() {
    task(SecondActivity::class.java)
    on(0) {
      setResult(Activity.RESULT_OK)
      assertThrows(IllegalStateException::class.java) { finishAffinity() }
      assertEquals(false, isFinishing)
    }
  }

  @Test fun finishAndRemoveTaskOfTheRootEndsTheTask() {
    task(SecondActivity::class.java, SecondActivity::class.java, SecondActivity::class.java)
    on(0) { finishAndRemoveTask() }
    waitFor("the end of the task") { destroyed().size == 3 }
    assertEquals(listOf("destroyed 0", "destroyed 1", "destroyed 2"), settled())
  }

  /** Unlike finishAffinity(), it sends the result. */
  @Test fun finishAndRemoveTaskSendsItsResult() {
    ActivityScenario.launchActivityForResult<Activity>(Intent(app, SecondActivity::class.java)).use { scenario ->
      scenario.onActivity {
        it.setResult(Activity.RESULT_OK, Intent().putExtra("is", "sent"))
        it.finishAndRemoveTask()
      }
      assertEquals(Activity.RESULT_OK, scenario.result.resultCode)
      assertEquals("sent", scenario.result.resultData.getStringExtra("is"))
    }
  }

  @Test fun finishAndRemoveTaskOfTheRootLeavesAnotherTask() {
    task(SecondActivity::class.java, SecondActivity::class.java, SecondActivity::class.java, apart = 2)
    on(0) { finishAndRemoveTask() }
    waitFor("the end of its task") { destroyed().size == 2 }
    assertEquals(listOf("destroyed 0", "destroyed 1"), settled())
    assertEquals(false, made[2].isFinishing)
  }

  /** It is no root any more. */
  @Test fun finishAndRemoveTaskOfARootThatHasFinishedLeavesTheOthers() {
    task(SecondActivity::class.java, SecondActivity::class.java)
    on(0) {
      finish()
      finishAndRemoveTask()
    }
    waitFor("its end") { destroyed().isNotEmpty() }
    assertEquals(listOf("destroyed 0"), settled())
    assertEquals(false, made[1].isFinishing)
  }

  @Test fun aRootThatHasFinishedOnAnotherThreadLeavesTheOthersToo() {
    task(SecondActivity::class.java, SecondActivity::class.java)
    onAnother {
      made[0].finish()
      made[0].finishAndRemoveTask()
    }
    waitFor("its end") { destroyed().isNotEmpty() }
    assertEquals(listOf("destroyed 0"), settled())
    assertEquals(false, made[1].isFinishing)
  }

  @Test fun finishAndRemoveTaskOfAnotherEndsThatOne() {
    task(SecondActivity::class.java, SecondActivity::class.java, SecondActivity::class.java)
    on(2) { finishAndRemoveTask() }
    waitFor("its end") { destroyed().isNotEmpty() }
    assertEquals(listOf("destroyed 2"), settled())
    assertTrue("$events", "resumed 1" in events)
  }
}

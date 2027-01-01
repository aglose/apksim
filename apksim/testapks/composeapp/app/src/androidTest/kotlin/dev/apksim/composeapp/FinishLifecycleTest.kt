package dev.apksim.composeapp

import android.app.Activity
import android.app.Application
import android.content.Intent
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.lifecycle.Lifecycle
import androidx.test.core.app.ActivityScenario
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import java.util.Collections
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Test
import org.junit.runner.RunWith

/**
 * An activity that finishes goes through pause, stop and destroy once each, in that order, however its finish and a
 * test's controller (ActivityScenario's close or moveToState) meet. Each test parks the main thread for a moment inside
 * a lifecycle callback (a logger's blocking send, runBlocking): on a device that only blocks the main thread; on
 * apksim a park in a test run runs the main queue, where the destroy posted by close()'s own finish() ran inside
 * onStop, and the scenario then destroyed the activity again (NullPointerException in FragmentManager, "this.mHost" is
 * null). Checked on an API 36 emulator.
 */
@RunWith(AndroidJUnit4::class)
class FinishLifecycleTest {
  private val app = ApplicationProvider.getApplicationContext<Application>()
  private var callbacks: Application.ActivityLifecycleCallbacks? = null

  @After
  fun unregister() {
    callbacks?.let { app.unregisterActivityLifecycleCallbacks(it) }
  }

  /**
   * The lifecycle events of activities created from now on, in order; [during] runs inside each callback, after the
   * event is recorded.
   */
  private fun record(during: (Activity, String) -> Unit = { _, _ -> }): MutableList<String> {
    val events = Collections.synchronizedList(mutableListOf<String>())
    val ours = Collections.newSetFromMap(java.util.WeakHashMap<Activity, Boolean>())
    fun on(a: Activity, e: String) {
      if (a !in ours) return
      events += e
      during(a, e)
    }
    callbacks = object : Application.ActivityLifecycleCallbacks {
      override fun onActivityPreCreated(a: Activity, b: Bundle?) { ours += a }
      override fun onActivityCreated(a: Activity, b: Bundle?) = on(a, "created")
      override fun onActivityStarted(a: Activity) = on(a, "started")
      override fun onActivityResumed(a: Activity) = on(a, "resumed")
      override fun onActivityPostResumed(a: Activity) = on(a, "postResumed")
      override fun onActivityPaused(a: Activity) = on(a, "paused")
      override fun onActivityPostPaused(a: Activity) = on(a, "postPaused")
      override fun onActivityStopped(a: Activity) = on(a, "stopped")
      override fun onActivitySaveInstanceState(a: Activity, b: Bundle) {}
      override fun onActivityDestroyed(a: Activity) = on(a, "destroyed")
    }.also { app.registerActivityLifecycleCallbacks(it) }
    return events
  }

  /** A short main-thread park, as a logger's trySendBlocking or a runBlocking makes in onPause or onStop. */
  private fun park() = Thread.sleep(5)

  private fun waitUntilDestroyed(events: List<String>) {
    InstrumentationRegistry.getInstrumentation().waitForIdleSync()
    for (i in 1..50) if ("destroyed" !in events) Thread.sleep(100)
  }

  private val launchedAndFinished =
    listOf("created", "started", "resumed", "postResumed", "paused", "postPaused", "stopped", "destroyed")

  @Test
  fun closeWithAParkInOnStopDestroysOnceAfterTheStop() {
    val events = record { _, e -> if (e == "paused" || e == "stopped") park() }
    ActivityScenario.launch(ComponentActivity::class.java).close()
    assertEquals(launchedAndFinished, events)
  }

  @Test
  fun moveToDestroyedWithAParkInOnStopDestroysOnceAfterTheStop() {
    val events = record { _, e -> if (e == "paused" || e == "stopped") park() }
    val scenario = ActivityScenario.launch(ComponentActivity::class.java)
    scenario.moveToState(Lifecycle.State.DESTROYED)
    assertEquals(Lifecycle.State.DESTROYED, scenario.state)
    assertEquals(launchedAndFinished, events)
    scenario.close()
  }

  /** finish() inside onResume: the activity is paused once its resume has ended, not inside it. */
  @Test
  fun finishInOnResumeWaitsForTheResumeToEnd() {
    val events = record { a, e ->
      if (e == "resumed") {
        a.finish()
        park()
      }
    }
    val scenario = ActivityScenario.launch(ComponentActivity::class.java)
    waitUntilDestroyed(events)
    assertEquals(launchedAndFinished, events)
    scenario.close()
  }

  /** A finish the test asked for earlier, then close(): one pause, stop and destroy between them. */
  @Test
  fun closeAfterFinishDestroysOnce() {
    val events = record { _, e -> if (e == "paused" || e == "stopped") park() }
    val scenario = ActivityScenario.launch(ComponentActivity::class.java)
    scenario.onActivity { it.finish() }
    scenario.close()
    waitUntilDestroyed(events)
    assertEquals(launchedAndFinished, events)
  }

  /** finishAndRemoveTask destroys the activity as finish() does. */
  @Test
  fun finishAndRemoveTaskDestroysOnce() {
    val events = record { _, e -> if (e == "paused" || e == "stopped") park() }
    val scenario = ActivityScenario.launch(ComponentActivity::class.java)
    scenario.onActivity { it.finishAndRemoveTask() }
    waitUntilDestroyed(events)
    assertEquals(launchedAndFinished, events)
    scenario.close()
  }

  private val launched = listOf("created", "started", "resumed", "postResumed")

  /** Runs [ask] with a park inside the first onResume of a launch, waits for [until], and gives the events up to then. */
  private fun askedInOnResume(until: List<String>, ask: (ComponentActivity, MutableList<String>) -> Unit): List<String> {
    lateinit var events: MutableList<String>
    var asked = false
    events = record { a, e ->
      if (e == "resumed" && !asked) {
        asked = true
        ask(a as ComponentActivity, events)
        park()
      }
    }
    ActivityScenario.launch(ComponentActivity::class.java).use {
      InstrumentationRegistry.getInstrumentation().waitForIdleSync()
      for (i in 1..50) if (events.size < until.size) Thread.sleep(100)
      return events.toList()
    }
  }

  /** recreate() inside onResume: the relaunch comes once the resume has ended. */
  @Test
  fun recreateInOnResumeWaitsForTheResumeToEnd() {
    val expected = launched + listOf("paused", "postPaused", "stopped", "destroyed") + launched
    assertEquals(expected, askedInOnResume(expected) { a, _ -> a.recreate() })
  }

  /** A singleTop start of the activity itself inside onResume: paused, onNewIntent and resumed again after it. */
  @Test
  fun aStartForTheActivityInOnResumeWaitsForTheResumeToEnd() {
    val expected = launched + listOf("paused", "postPaused", "newIntent", "resumed", "postResumed")
    assertEquals(expected, askedInOnResume(expected) { a, events ->
      a.addOnNewIntentListener { events += "newIntent" }
      a.startActivity(Intent(a, ComponentActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP))
    })
  }

  /** Back on a launcher task's root inside onPause: the task goes to the background once the pause has ended. */
  @Test
  fun backOnALauncherRootInOnPauseWaitsForThePauseToEnd() {
    var ask = true
    val events = record { a, e ->
      if (e == "paused" && ask) {
        ask = false
        @Suppress("DEPRECATION")
        a.onBackPressed()
        park()
      }
    }
    ActivityScenario.launch(ComponentActivity::class.java).use { scenario ->
      scenario.moveToState(Lifecycle.State.CREATED)
      InstrumentationRegistry.getInstrumentation().waitForIdleSync()
      assertEquals(launched + listOf("paused", "postPaused", "stopped"), events)
    }
  }
}

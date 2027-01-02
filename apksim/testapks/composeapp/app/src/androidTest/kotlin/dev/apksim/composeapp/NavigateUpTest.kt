package dev.apksim.composeapp

import android.app.Activity
import android.app.Application
import android.content.Intent
import android.os.Build
import android.os.Bundle
import android.widget.TextView
import androidx.lifecycle.Lifecycle
import androidx.test.core.app.ActivityScenario
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import java.util.concurrent.CopyOnWriteArrayList
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith

/**
 * Where navigateUpTo() and the Up arrow lead, with `-e startActivities true` (apksim's --start-activities). The same on an
 * API 37 emulator. In a running app: `Client$Ups` of testapks/result-fixture.
 */
@RunWith(AndroidJUnit4::class)
class NavigateUpTest {
  private val instrumentation = InstrumentationRegistry.getInstrumentation()
  private val app = instrumentation.targetContext.applicationContext as Application
  /** In the order they came: 0 is the task's root. */
  private val made = CopyOnWriteArrayList<Activity>()
  private val events = CopyOnWriteArrayList<String>()
  /** What activity 2 goes up with as it is destroyed, and what the call says. */
  private var atEnd: Intent? = null
  private var found: Boolean? = null
  private val callbacks = object : Application.ActivityLifecycleCallbacks {
    override fun onActivityCreated(activity: Activity, savedInstanceState: Bundle?) {
      made += activity
      events += "created ${made.size - 1}" + if (activity.isTaskRoot) ", the root" else ""
    }
    override fun onActivityStarted(activity: Activity) {}
    override fun onActivityResumed(activity: Activity) { events += "resumed ${made.indexOf(activity)}" }
    override fun onActivityPaused(activity: Activity) {}
    override fun onActivityStopped(activity: Activity) {}
    override fun onActivitySaveInstanceState(activity: Activity, outState: Bundle) {}
    override fun onActivityDestroyed(activity: Activity) {
      atEnd?.takeIf { activity == made[2] }?.let { atEnd = null; found = activity.navigateUpTo(it) }
      events += "destroyed ${made.indexOf(activity)}"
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

  /** A task of these, the first at its root. */
  private fun task(vararg classes: Class<out Activity>) {
    ActivityScenario.launch<Activity>(Intent(app, classes[0]))
    waitFor("the root") { "resumed 0" in events }
    for (i in 1 until classes.size) {
      instrumentation.runOnMainSync { made[i - 1].startActivity(Intent(made[i - 1], classes[i])) }
      waitFor("activity $i") { "resumed $i" in events }
    }
    events.clear()
  }

  private fun destroyed() = events.filter { it.startsWith("destroyed") }.sorted()

  /** Activity [i] goes up to [to], and [found] is what the call says. Those in [gone] end, and nothing more after a while. */
  private fun up(i: Int, to: Class<out Activity>, flags: Int, found: Boolean, vararg gone: Int) {
    instrumentation.runOnMainSync {
      assertEquals(found, made[i].navigateUpTo(Intent(made[i], to).addFlags(flags).putExtra("from", "widget")))
    }
    ended(*gone)
  }

  private fun ended(vararg gone: Int) {
    val all = gone.map { "destroyed $it" }
    waitFor("the end of $all") { destroyed() == all }
    Thread.sleep(500)
    instrumentation.waitForIdleSync()
    assertEquals(all, destroyed())
  }

  private fun label(i: Int): String {
    var text = ""
    instrumentation.runOnMainSync { text = made[i].findViewById<TextView>(R.id.stack_label).text.toString() }
    return text
  }

  @Test fun aStandardParentIsMadeAgain() {
    task(SecondActivity::class.java, OtherAffinityActivity::class.java, OtherAffinityActivity::class.java)
    up(2, SecondActivity::class.java, 0, true, 0, 1, 2)
    assertEquals(listOf("resumed 3"), events.filter { it.startsWith("resumed") })
    assertEquals("widget", made[3].intent.getStringExtra("from"))
    assertTrue("$events", "created 3, the root" in events)
  }

  /** The label is of onNewIntent. */
  @Test fun withSingleTopTheParentGetsTheIntent() {
    task(SecondActivity::class.java, OtherAffinityActivity::class.java, OtherAffinityActivity::class.java)
    up(2, SecondActivity::class.java, Intent.FLAG_ACTIVITY_SINGLE_TOP, true, 1, 2)
    assertEquals(listOf("resumed 0"), events.filter { it.startsWith("resumed") })
    assertEquals("From a widget 1", label(0))
    assertEquals(3, made.size)
  }

  /** The intent is a start like any other: without CLEAR_TOP it leaves what is over the one that asks, and the new parent is over that. */
  @Test fun whatIsOverTheCallerStays() {
    task(SecondActivity::class.java, OtherAffinityActivity::class.java, OtherAffinityActivity::class.java)
    up(1, SecondActivity::class.java, Intent.FLAG_ACTIVITY_SINGLE_TOP, true, 0, 1)
    assertEquals(listOf("resumed 3"), events.filter { it.startsWith("resumed") })
    instrumentation.runOnMainSync { made[3].finish() }
    waitFor("the one under it") { "resumed 2" in events }
  }

  @Test fun withClearTopWhatIsOverTheCallerGoes() {
    task(SecondActivity::class.java, OtherAffinityActivity::class.java, OtherAffinityActivity::class.java)
    up(1, SecondActivity::class.java, Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP, true, 1, 2)
    assertEquals(listOf("resumed 0"), events.filter { it.startsWith("resumed") })
    assertEquals("From a widget 1", label(0))
  }

  @Test fun theNearestOneIsTheParent() {
    task(SecondActivity::class.java, SecondActivity::class.java, OtherAffinityActivity::class.java)
    up(2, SecondActivity::class.java, Intent.FLAG_ACTIVITY_SINGLE_TOP, true, 2)
    assertEquals("From a widget 1", label(1))
  }

  @Test fun withoutTheParentOnlyTheCallerEnds() {
    task(SecondActivity::class.java, SecondActivity::class.java, SecondActivity::class.java)
    up(2, OtherAffinityActivity::class.java, 0, false, 2)
    assertEquals(listOf("resumed 1"), events.filter { it.startsWith("resumed") })
    assertEquals("Stack 1: 0 taps", label(1))
  }

  @Test fun theUpArrowGoesToTheParentInTheManifest() {
    task(SecondActivity::class.java, OtherAffinityActivity::class.java)
    instrumentation.runOnMainSync { assertTrue(made[1].onNavigateUp()) }
    ended(0, 1)
    assertEquals(listOf("resumed 2"), events.filter { it.startsWith("resumed") })
    assertEquals(SecondActivity::class.java, made[2].javaClass)
  }

  @Suppress("DEPRECATION")
  @Test fun theUpArrowOfAnEmbeddedOneIsItsParents() {
    task(SecondActivity::class.java, OtherAffinityActivity::class.java)
    instrumentation.runOnMainSync { assertTrue(made[1].onNavigateUpFromChild(made[1])) }
    ended(0, 1)
    assertEquals(SecondActivity::class.java, made[2].javaClass)
  }

  @Test fun oneThatHasFinishedStillGoesUpInItsOnDestroy() {
    task(SecondActivity::class.java, OtherAffinityActivity::class.java, OtherAffinityActivity::class.java)
    atEnd = Intent(app, SecondActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP)
    instrumentation.runOnMainSync { made[2].finish() }
    ended(1, 2)
    assertEquals(true, found)
  }

  /** This test's thread is another than the activities'. */
  @Test fun anotherThreadGetsTheAnswerToo() {
    task(SecondActivity::class.java, OtherAffinityActivity::class.java, SecondActivity::class.java)
    val intent = Intent(app, SecondActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP)
    assertTrue(made[2].navigateUpTo(intent))
    ended(1, 2)
    assertFalse(made[0].navigateUpTo(Intent(app, OtherAffinityActivity::class.java)))
    waitFor("the end of the root") { "destroyed 0" in events }
  }

  /** What calls it may have kept the instance from before a rotation: its place in the task is the new one's. */
  @Test fun oneThatWasMadeAgainStillGoesUp() {
    task(SecondActivity::class.java, OtherAffinityActivity::class.java)
    instrumentation.runOnMainSync { made[1].recreate() }
    waitFor("the new one") { "resumed 2" in events && "destroyed 1" in events }
    events.clear()
    up(1, SecondActivity::class.java, Intent.FLAG_ACTIVITY_SINGLE_TOP, true, 2)
    assertEquals(listOf("resumed 0"), events.filter { it.startsWith("resumed") })
    assertEquals("From a widget 1", label(0))
  }

  @Test fun withoutAParentInTheManifestTheUpArrowDoesNothing() {
    task(SecondActivity::class.java, SecondActivity::class.java)
    instrumentation.runOnMainSync { assertFalse(made[1].onNavigateUp()) }
    ended()
  }
}

/** Without --start-activities a test run makes no activity, so nothing takes the place of a parent, which stays. */
@RunWith(AndroidJUnit4::class)
class NavigateUpUnstartedTest {
  @Test fun theParentStays() {
    assumeTrue(Build.FINGERPRINT == "robolectric" && InstrumentationRegistry.getArguments().getString("startActivities") != "true")
    val instrumentation = InstrumentationRegistry.getInstrumentation()
    for (flags in listOf(0, Intent.FLAG_ACTIVITY_CLEAR_TOP, Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TASK)) {
      ActivityScenario.launch(SecondActivity::class.java).use { parent ->
        val up = Intent(instrumentation.targetContext, SecondActivity::class.java)
        val child = instrumentation.startActivitySync(Intent(up).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
        instrumentation.runOnMainSync { assertTrue(child.navigateUpTo(Intent(up).addFlags(flags))) }
        instrumentation.waitForIdleSync()
        assertTrue("the child with $flags", child.isDestroyed)
        assertEquals("the parent with $flags", Lifecycle.State.RESUMED, parent.state)
      }
    }
  }
}

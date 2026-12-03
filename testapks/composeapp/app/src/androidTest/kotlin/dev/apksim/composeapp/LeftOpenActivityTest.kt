package dev.apksim.composeapp

import android.app.Activity
import android.app.AlertDialog
import android.app.Application
import android.app.Dialog
import android.content.Intent
import android.os.Bundle
import androidx.test.core.app.ActivityScenario
import androidx.test.core.app.ApplicationProvider
import androidx.test.espresso.Espresso.onView
import androidx.test.espresso.assertion.ViewAssertions.matches
import androidx.test.espresso.matcher.ViewMatchers.isDisplayed
import androidx.test.espresso.matcher.ViewMatchers.withText
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.FixMethodOrder
import org.junit.Test
import org.junit.runner.RunWith
import org.junit.runners.MethodSorters

/**
 * A test that leaves activities open (a scenario it does not close, a dialog and, with `-e startActivities true`, an
 * activity the app started): the runner finishes and destroys them after it, so the next test of the same process
 * starts without them (issue 735). The two tests run in this order, in one process; the second is skipped when the
 * first did not run before it in the same process (run alone, or sharded apart).
 */
@RunWith(AndroidJUnit4::class)
@FixMethodOrder(MethodSorters.NAME_ASCENDING)
class LeftOpenActivityTest {
  companion object {
    private val left = mutableListOf<Activity>()
    private var dialog: Dialog? = null
    private val destroyed = mutableListOf<String>()
    private var started = false
  }

  @Test
  fun a_leavesAScenarioAndADialogOpen() {
    left.clear()
    destroyed.clear()
    started = InstrumentationRegistry.getArguments().getString("startActivities") == "true"
    ApplicationProvider.getApplicationContext<Application>().registerActivityLifecycleCallbacks(object : Application.ActivityLifecycleCallbacks {
      override fun onActivityCreated(a: Activity, b: Bundle?) { left += a }
      override fun onActivityDestroyed(a: Activity) { destroyed += a.javaClass.simpleName }
      override fun onActivityStarted(a: Activity) {}
      override fun onActivityResumed(a: Activity) {}
      override fun onActivityPaused(a: Activity) {}
      override fun onActivityStopped(a: Activity) {}
      override fun onActivitySaveInstanceState(a: Activity, b: Bundle) {}
    })
    val scenario = ActivityScenario.launch(MainActivity::class.java)
    scenario.onActivity { dialog = AlertDialog.Builder(it).setMessage("Left open").show() }
    onView(withText("Left open")).check(matches(isDisplayed()))
    if (started) {
      scenario.onActivity { it.startActivity(Intent(it, SecondActivity::class.java)) }
      onView(withText("Stack 1: 0 taps")).check(matches(isDisplayed()))
    }
  }

  @Test
  fun b_findsThemDestroyed() {
    assumeTrue(left.isNotEmpty())
    assertEquals(if (started) listOf("MainActivity", "SecondActivity") else listOf("MainActivity"), left.map { it.javaClass.simpleName })
    assertTrue("destroyed: $destroyed", left.all { it.isDestroyed })
    // Top first, as a device's runner finishes them.
    assertEquals(if (started) listOf("SecondActivity", "MainActivity") else listOf("MainActivity"), destroyed)
    assertFalse("the leaked dialog's window is gone", dialog!!.window!!.decorView.isAttachedToWindow)
    ActivityScenario.launch(MainActivity::class.java).use { scenario ->
      scenario.onActivity { assertTrue("the new activity has the focus", it.window.decorView.hasWindowFocus()) }
    }
  }
}

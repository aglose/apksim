package dev.apksim.composeapp

import android.app.Activity
import android.app.AlertDialog
import android.app.Dialog
import android.content.Intent
import androidx.lifecycle.DefaultLifecycleObserver
import androidx.lifecycle.LifecycleOwner
import androidx.test.core.app.ActivityScenario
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
 * A test that leaves activities open (a scenario it does not close, a dialog, an activity the app started): the runner
 * finishes and destroys them after it, so the next test of the same process starts without them (issue 735). The two
 * tests run in this order, in one process; the second is skipped when run alone.
 */
@RunWith(AndroidJUnit4::class)
@FixMethodOrder(MethodSorters.NAME_ASCENDING)
class LeftOpenActivityTest {
  companion object {
    private val left = mutableListOf<Activity>()
    private var dialog: Dialog? = null
    private val destroyed = mutableListOf<String>()
  }

  private fun watch(activity: androidx.activity.ComponentActivity) {
    left += activity
    activity.lifecycle.addObserver(object : DefaultLifecycleObserver {
      override fun onDestroy(owner: LifecycleOwner) {
        destroyed += activity.javaClass.simpleName
      }
    })
  }

  @Test
  fun a_leavesAScenarioAndADialogOpen() {
    left.clear()
    destroyed.clear()
    val scenario = ActivityScenario.launch(MainActivity::class.java)
    scenario.onActivity {
      watch(it)
      dialog = AlertDialog.Builder(it).setMessage("Left open").show()
    }
    onView(withText("Left open")).check(matches(isDisplayed()))
    if (InstrumentationRegistry.getArguments().getString("startActivities") == "true") {
      scenario.onActivity { it.startActivity(Intent(it, SecondActivity::class.java)) }
      onView(withText("Stack 1: 0 taps")).check(matches(isDisplayed()))
    }
  }

  @Test
  fun b_findsThemDestroyed() {
    assumeTrue(left.isNotEmpty())
    assertTrue("destroyed: $destroyed", left.all { it.isDestroyed })
    assertEquals(listOf("MainActivity"), destroyed)
    assertFalse("the leaked dialog's window is gone", dialog!!.window!!.decorView.isAttachedToWindow)
    ActivityScenario.launch(MainActivity::class.java).use { scenario ->
      scenario.onActivity { assertTrue("the new activity has the focus", it.window.decorView.hasWindowFocus()) }
    }
  }
}

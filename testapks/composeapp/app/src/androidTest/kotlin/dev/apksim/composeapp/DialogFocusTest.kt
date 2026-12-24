package dev.apksim.composeapp

import android.app.Activity
import android.app.AlertDialog
import android.app.Application
import android.app.Dialog
import android.graphics.PixelFormat
import android.os.Bundle
import android.view.View
import android.view.ViewTreeObserver
import android.view.WindowManager
import androidx.test.core.app.ActivityScenario
import androidx.test.espresso.Espresso.onView
import androidx.test.espresso.assertion.ViewAssertions.matches
import androidx.test.espresso.matcher.ViewMatchers.isDisplayed
import androidx.test.espresso.matcher.ViewMatchers.withText
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith

/**
 * A dialog takes the window focus from its activity, as on a device, so Espresso finds the dialog's views without
 * being told which window to look in; when it goes, the activity has the focus again.
 */
@RunWith(AndroidJUnit4::class)
class DialogFocusTest {
  @Test
  fun aDialogTakesTheFocusAndGivesItBack() {
    ActivityScenario.launch(MainActivity::class.java).use { scenario ->
      lateinit var dialog: Dialog
      scenario.onActivity { dialog = AlertDialog.Builder(it).setMessage("In a dialog").show() }
      onView(withText("In a dialog")).check(matches(isDisplayed()))
      scenario.onActivity { assertFalse("the activity lost the focus", it.window.decorView.hasWindowFocus()) }
      scenario.onActivity { dialog.dismiss() }
      idle()
      scenario.onActivity { assertTrue("the activity has the focus back", it.window.decorView.hasWindowFocus()) }
    }
  }

  /**
   * A focusable popup under a dialog removes itself in its own traversal, so its window lingers until its die message
   * runs, and the dialog goes meanwhile: the focus goes to the activity, not to the dying popup (issue 1090).
   */
  @Test
  fun aWindowDyingInItsTraversalIsNotGivenTheFocus() {
    ActivityScenario.launch(MainActivity::class.java).use { scenario ->
      lateinit var popup: View
      lateinit var dialog: Dialog
      scenario.onActivity {
        popup = View(it)
        val lp = WindowManager.LayoutParams(200, 200, WindowManager.LayoutParams.TYPE_APPLICATION_PANEL, 0, PixelFormat.TRANSLUCENT)
        lp.token = it.window.decorView.windowToken
        it.windowManager.addView(popup, lp)
        dialog = AlertDialog.Builder(it).setMessage("In a dialog").show()
      }
      idle()
      scenario.onActivity {
        val wm = it.windowManager
        popup.viewTreeObserver.addOnPreDrawListener(object : ViewTreeObserver.OnPreDrawListener {
          override fun onPreDraw(): Boolean {
            popup.viewTreeObserver.removeOnPreDrawListener(this)
            wm.removeViewImmediate(popup)
            dialog.dismiss()
            return true
          }
        })
        popup.invalidate()
      }
      idle()
      scenario.onActivity { assertTrue("the activity has the focus back", it.window.decorView.hasWindowFocus()) }
    }
  }

  /**
   * A dialog under a second one closes it from inside its own removal (a detach callback, as a DialogFragment that
   * dismisses its child does): the focus goes to the activity, not to the window being removed (issue 1090).
   */
  @Test
  fun aWindowBeingRemovedIsNotGivenTheFocus() {
    ActivityScenario.launch(MainActivity::class.java).use { scenario ->
      scenario.onActivity {
        lateinit var top: Dialog
        val under = Dialog(it)
        under.setContentView(object : View(it) {
          override fun onDetachedFromWindow() {
            super.onDetachedFromWindow()
            top.dismiss()
          }
        })
        under.show()
        top = AlertDialog.Builder(it).setMessage("In a dialog").show()
        under.window!!.decorView.post { under.dismiss() }
      }
      idle()
      scenario.onActivity { assertTrue("the activity has the focus back", it.window.decorView.hasWindowFocus()) }
    }
  }

  /** A dialog shown in onResume is added before the activity's window is, and is above it all the same. */
  @Test
  fun aDialogShownBeforeTheActivitysWindowIsAboveIt() {
    val app = InstrumentationRegistry.getInstrumentation().targetContext.applicationContext as Application
    val callbacks = object : Application.ActivityLifecycleCallbacks {
      override fun onActivityResumed(a: Activity) { AlertDialog.Builder(a).setMessage("From onResume").show() }
      override fun onActivityCreated(a: Activity, state: Bundle?) {}
      override fun onActivityStarted(a: Activity) {}
      override fun onActivityPaused(a: Activity) {}
      override fun onActivityStopped(a: Activity) {}
      override fun onActivitySaveInstanceState(a: Activity, state: Bundle) {}
      override fun onActivityDestroyed(a: Activity) {}
    }
    app.registerActivityLifecycleCallbacks(callbacks)
    try {
      ActivityScenario.launch(MainActivity::class.java).use { scenario ->
        onView(withText("From onResume")).check(matches(isDisplayed()))
        scenario.onActivity { assertFalse("the activity lost the focus", it.window.decorView.hasWindowFocus()) }
        // One more on top, closed again: the focus goes back to the first dialog, not to the window under it.
        lateinit var second: AlertDialog
        scenario.onActivity { second = AlertDialog.Builder(it).setMessage("Second").show() }
        onView(withText("Second")).check(matches(isDisplayed()))
        scenario.onActivity { second.dismiss() }
        onView(withText("From onResume")).check(matches(isDisplayed()))
        scenario.onActivity { assertFalse("the activity got the focus", it.window.decorView.hasWindowFocus()) }
      }
    } finally {
      app.unregisterActivityLifecycleCallbacks(callbacks)
    }
  }

  private fun idle() = InstrumentationRegistry.getInstrumentation().waitForIdleSync()
}

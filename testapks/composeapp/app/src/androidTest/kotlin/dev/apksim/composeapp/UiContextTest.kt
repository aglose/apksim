package dev.apksim.composeapp

import android.os.StrictMode
import android.view.ContextThemeWrapper
import android.view.View
import android.view.ViewConfiguration
import androidx.test.core.app.ActivityScenario
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith

/**
 * Views made with an Activity (or a wrapper over it) do not trip StrictMode's incorrect-context check, as on a device
 * where its base is an activity-type ContextImpl, while the Application stays non-UI (issue 341). Only the StrictMode
 * check is covered: Context.isUiContext() on the activity itself still answers false here.
 * An activity's getDisplay() answers its display, the one its WindowManager gives (issue 810).
 */
@RunWith(AndroidJUnit4::class)
class UiContextTest {
  @Test
  fun theApplicationContextStaysNonUi() {
    ActivityScenario.launch(MainActivity::class.java).use { scenario ->
      scenario.onActivity { activity ->
        assertFalse("a4", activity.applicationContext.isUiContext)
        assertFalse("a5", InstrumentationRegistry.getInstrumentation().targetContext.applicationContext.isUiContext)
      }
    }
  }

  @Test
  fun aViewMadeWithTheApplicationStillIsReported() {
    val seen = java.util.concurrent.atomic.AtomicInteger()
    val old = StrictMode.getVmPolicy()
    try {
      StrictMode.setVmPolicy(
        StrictMode.VmPolicy.Builder().detectIncorrectContextUse().penaltyListener({ it.run() }) { seen.incrementAndGet() }.build())
      InstrumentationRegistry.getInstrumentation().targetContext.applicationContext.getSystemService(android.view.WindowManager::class.java)
    } finally {
      StrictMode.setVmPolicy(old)
    }
    assertTrue("violations: ${seen.get()}", seen.get() > 0)
  }

  @Test
  fun viewsMadeWithAnActivityPassStrictModeWithPenaltyDeath() {
    ActivityScenario.launch(MainActivity::class.java).use { scenario ->
      scenario.onActivity { activity ->
        val old = StrictMode.getVmPolicy()
        try {
          StrictMode.setVmPolicy(StrictMode.VmPolicy.Builder().detectIncorrectContextUse().penaltyDeath().build())
          View(activity)
          ViewConfiguration.get(ContextThemeWrapper(activity, 0))
        } finally {
          StrictMode.setVmPolicy(old)
        }
      }
    }
  }

  @Test
  fun anActivityHasTheDisplayItsWindowManagerGives() {
    ActivityScenario.launch(MainActivity::class.java).use { scenario ->
      scenario.onActivity { activity ->
        val display = activity.display!!
        @Suppress("DEPRECATION") val wmDisplay = activity.windowManager.defaultDisplay
        assertEquals("id", android.view.Display.DEFAULT_DISPLAY, display.displayId)
        assertEquals("same id", wmDisplay.displayId, display.displayId)
        assertEquals("rotation", wmDisplay.rotation, display.rotation)
        val a = android.graphics.Point().also { @Suppress("DEPRECATION") display.getRealSize(it) }
        val b = android.graphics.Point().also { @Suppress("DEPRECATION") wmDisplay.getRealSize(it) }
        assertEquals("size", b, a)
        assertTrue("size $a", a.x > 0 && a.y > 0)
        assertEquals("a ContextThemeWrapper over it", display.displayId, ContextThemeWrapper(activity, 0).display!!.displayId)
      }
    }
  }

  /** Only the application's shared base answers a display: a non-UI context made from it keeps a device's check. */
  @Test
  fun aContextMadeFromTheApplicationKeepsTheDisplayCheck() {
    ActivityScenario.launch(MainActivity::class.java).use { scenario ->
      scenario.onActivity { activity ->
        val app = activity.applicationContext
        for ((name, context) in listOf(
          "configuration" to app.createConfigurationContext(android.content.res.Configuration(app.resources.configuration)),
          "package" to app.createPackageContext(app.packageName, 0),
          "attribution" to app.createAttributionContext("apksim"))) {
          try {
            context.display
            org.junit.Assert.fail("$name context answered a display")
          } catch (expected: UnsupportedOperationException) {
          }
        }
        @Suppress("DEPRECATION") val display = activity.windowManager.defaultDisplay
        assertEquals("display context", display.displayId, app.createDisplayContext(display).display!!.displayId)
      }
    }
  }
}

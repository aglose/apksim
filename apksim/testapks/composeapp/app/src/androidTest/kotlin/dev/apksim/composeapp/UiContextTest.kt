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
 * where its base is an activity-type ContextImpl, while the Application stays non-UI (issue 341).
 * An Activity's isUiContext() answers true and its getDisplay() answers its display (issues 810, 954), while the
 * Application context stays non-UI and throws UnsupportedOperationException on getDisplay().
 */
@RunWith(AndroidJUnit4::class)
class UiContextTest {
  @Test
  fun activityIsUiContextAndApplicationContextStaysNonUi() {
    ActivityScenario.launch(MainActivity::class.java).use { scenario ->
      scenario.onActivity { activity ->
        assertTrue("activity.isUiContext", activity.isUiContext)
        assertTrue("wrapper over activity", ContextThemeWrapper(activity, 0).isUiContext)
        assertFalse("a4", activity.applicationContext.isUiContext)
        assertFalse("a5", InstrumentationRegistry.getInstrumentation().targetContext.applicationContext.isUiContext)
        try {
          activity.applicationContext.display
          org.junit.Assert.fail("applicationContext.display answered a display")
        } catch (expected: UnsupportedOperationException) {
        }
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

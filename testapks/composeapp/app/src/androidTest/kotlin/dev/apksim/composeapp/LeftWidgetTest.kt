package dev.apksim.composeapp

import android.appwidget.AppWidgetHost
import android.appwidget.AppWidgetManager
import android.content.ComponentName
import android.content.Context
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith

/**
 * A widget that a test leaves bound is gone in the next one. Both do the same, so whichever runs second shows it. A
 * device keeps the widget unless the app's data is cleared in between.
 */
@RunWith(AndroidJUnit4::class)
class LeftWidgetTest {
  private val context: Context = InstrumentationRegistry.getInstrumentation().targetContext

  @Test fun oneTestLeavesAWidget() = leaveOne()

  @Test fun anotherTestLeavesAWidget() = leaveOne()

  private fun leaveOne() {
    val manager = AppWidgetManager.getInstance(context)
    val provider = ComponentName(context, CounterWidget::class.java)
    val host = AppWidgetHost(context, 78)
    assertEquals(emptyList<Int>(), manager.getAppWidgetIds(provider).toList())
    assertEquals(emptyList<Int>(), host.appWidgetIds.toList())
    assertTrue(manager.bindAppWidgetIdIfAllowed(host.allocateAppWidgetId(), provider))
    assertEquals(1, manager.getAppWidgetIds(provider).size)
  }
}

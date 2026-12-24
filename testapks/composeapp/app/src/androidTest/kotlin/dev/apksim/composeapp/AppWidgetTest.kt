package dev.apksim.composeapp

import android.appwidget.AppWidgetHost
import android.appwidget.AppWidgetHostView
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProviderInfo
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.os.Bundle
import android.view.View
import android.view.ViewGroup
import android.widget.ListView
import android.widget.RemoteViews
import android.widget.TextView
import androidx.activity.ComponentActivity
import androidx.test.core.app.ActivityScenario
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith

/** The app's widgets in a host of its own, as a launcher is one. On a device the shell lets the app bind. */
@RunWith(AndroidJUnit4::class)
class AppWidgetTest {
  private val instrumentation = InstrumentationRegistry.getInstrumentation()
  private val context: Context = instrumentation.targetContext
  private val manager = AppWidgetManager.getInstance(context)
  private val removed = java.util.Collections.synchronizedList(ArrayList<Int>())
  private val host = object : AppWidgetHost(context, 77) {
    override fun onAppWidgetRemoved(id: Int) { removed += id }
  }
  private val counter = ComponentName(context, CounterWidget::class.java)
  private val list = ComponentName(context, ListWidget::class.java)

  @Before fun mayBind() {
    // Told apart from no answer by reading to the end: the command runs in another process.
    instrumentation.uiAutomation.executeShellCommand("appwidget grantbind --package ${context.packageName} --user 0").use {
      android.os.ParcelFileDescriptor.AutoCloseInputStream(it).readBytes()
    }
    Widgets.EVENTS.clear()
  }

  @After fun removeAll() {
    host.stopListening()
    host.deleteHost()
  }

  private fun until(what: String, condition: () -> Boolean) {
    val deadline = System.currentTimeMillis() + 10_000
    while (!condition()) {
      assertTrue("$what; events ${Widgets.EVENTS}", System.currentTimeMillis() < deadline)
      instrumentation.waitForIdleSync()
      Thread.sleep(20)
    }
  }

  private fun bind(provider: ComponentName, options: Bundle? = null): Int {
    val id = host.allocateAppWidgetId()
    assertTrue(manager.bindAppWidgetIdIfAllowed(id, provider, options))
    return id
  }

  private fun ActivityScenario<ComponentActivity>.show(id: Int): AppWidgetHostView {
    lateinit var view: AppWidgetHostView
    onActivity {
      view = host.createView(it, id, manager.getAppWidgetInfo(id))
      it.setContentView(view, ViewGroup.LayoutParams(800, 600))
      host.startListening()
    }
    return view
  }

  private fun AppWidgetHostView.text(id: Int): String? {
    var text: String? = null
    instrumentation.runOnMainSync { text = findViewById<TextView>(id)?.text?.toString() }
    return text
  }

  @Test fun theManifestsWidgetsAreInstalled() {
    val info = manager.installedProviders.first { it.provider == counter }
    val density = context.resources.displayMetrics.density
    assertEquals("Trip counter", info.loadLabel(context.packageManager))
    assertEquals((140 * density).toInt(), info.minWidth)
    assertEquals(AppWidgetProviderInfo.RESIZE_HORIZONTAL, info.resizeMode)
    assertEquals(R.layout.widget_counter, info.initialLayout)
    assertEquals(CounterWidgetSettings::class.java.name, info.configure.className)
    assertEquals(3, manager.installedProviders.first { it.provider == list }.targetCellWidth)
  }

  @Test fun aBoundWidgetIsUpdatedDrawnClickedAndDeleted() {
    ActivityScenario.launch(ComponentActivity::class.java).use { screen ->
      val id = bind(counter, Bundle().apply { putInt(AppWidgetManager.OPTION_APPWIDGET_MIN_WIDTH, 150) })
      assertEquals(listOf(id), manager.getAppWidgetIds(counter).toList())
      val view = screen.show(id)
      until("no count") { view.text(R.id.widget_count) == "Count 0" }
      assertEquals("150 dp wide", view.text(R.id.widget_width))
      instrumentation.runOnMainSync { view.findViewById<View>(R.id.widget_add).performClick() }
      until("the button added nothing") { view.text(R.id.widget_count) == "Count 1" }

      manager.updateAppWidgetOptions(id, Bundle().apply { putInt(AppWidgetManager.OPTION_APPWIDGET_MIN_WIDTH, 230) })
      until("no new width") { view.text(R.id.widget_width) == "230 dp wide" }

      host.deleteAppWidgetId(id)
      until("not disabled") { "counter disabled" in Widgets.EVENTS }
      assertNull(manager.getAppWidgetInfo(id))
      until("the host was not told") { removed.toList() == listOf(id) }
      // A widget with a configure activity gets its first update too; the settings send another.
      assertEquals(listOf("counter enabled", "counter update $id", "counter options $id", "counter deleted $id", "counter disabled"),
        Widgets.EVENTS.toList())
    }
    context.getSharedPreferences("widgets", Context.MODE_PRIVATE).edit().clear().commit()
  }

  @Test fun aHostHearsWhatItMissedWhileItDidNotListen() {
    ActivityScenario.launch(ComponentActivity::class.java).use { screen ->
      val id = bind(counter)
      val view = screen.show(id)
      until("no count") { view.text(R.id.widget_count) == "Count 0" }
      host.stopListening()
      manager.updateAppWidget(id, RemoteViews(context.packageName, R.layout.widget_counter).apply { setTextViewText(R.id.widget_count, "Missed") })
      host.stopListening()  // onStop and onDestroy may both
      assertEquals("Count 0", view.text(R.id.widget_count))
      instrumentation.runOnMainSync { host.startListening() }
      until("the update was lost") { view.text(R.id.widget_count) == "Missed" }
      // Only what is given changes.
      manager.partiallyUpdateAppWidget(id, RemoteViews(context.packageName, R.layout.widget_counter).apply { setTextViewText(R.id.widget_width, "Partly") })
      until("no partial update") { view.text(R.id.widget_width) == "Partly" }
      assertEquals("Missed", view.text(R.id.widget_count))
    }
  }

  @Test fun allHostsAreDeletedAtOnce() {
    val id = bind(list)
    AppWidgetHost.deleteAllHosts()
    until("the widget stayed") { manager.getAppWidgetInfo(id) == null }
  }

  /**
   * What is pending while the settings are open holds back a list's rows; the widget is updated again after them. The
   * settings are opened here as the host's sender would: a test run does not start an activity for a result.
   */
  @Test fun aWidgetIsUpdatedOnceItsSettingsAreDone() {
    val id = bind(counter)
    until("no first update") { "counter update $id" in Widgets.EVENTS }
    val intent = Intent(AppWidgetManager.ACTION_APPWIDGET_CONFIGURE).setClass(context, CounterWidgetSettings::class.java)
      .putExtra(AppWidgetManager.EXTRA_APPWIDGET_ID, id)
    fun settings(leave: (CounterWidgetSettings) -> Unit) =
      ActivityScenario.launch<CounterWidgetSettings>(intent).use { it.onActivity(leave) }
    settings { it.finish() }
    instrumentation.waitForIdleSync()
    assertEquals(listOf("counter enabled", "counter update $id"), Widgets.EVENTS.toList())
    settings {
      val button = ArrayList<View>()
      it.window.decorView.findViewsWithText(button, "Count trips", View.FIND_VIEWS_WITH_TEXT)
      button.single().performClick()
    }
    until("no second update") { Widgets.EVENTS.count { it == "counter update $id" } == 2 }
    context.getSharedPreferences("widgets", Context.MODE_PRIVATE).edit().clear().commit()
  }

  @Test fun aListsRowsComeFromItsServiceAndChange() {
    val before = ListWidgetRows.ROWS
    try {
      ActivityScenario.launch(ComponentActivity::class.java).use { screen ->
        val id = bind(list)
        val view = screen.show(id)
        fun rows(): List<String> {
          val rows = ArrayList<String>()
          instrumentation.runOnMainSync {
            val l = view.findViewById<ListView>(R.id.widget_rows) ?: return@runOnMainSync
            for (i in 0 until l.childCount) l.getChildAt(i).findViewById<TextView>(R.id.widget_row)?.let { rows += it.text.toString() }
          }
          return rows
        }
        until("no rows") { rows() == before }
        ListWidgetRows.ROWS = listOf("Lima")
        manager.notifyAppWidgetViewDataChanged(id, R.id.widget_rows)
        until("the rows stayed") { rows() == listOf("Lima") }
        assertNotNull(manager.getAppWidgetInfo(id))
        assertEquals(listOf("list update $id"), Widgets.EVENTS.toList())
      }
    } finally {
      ListWidgetRows.ROWS = before
    }
  }
}

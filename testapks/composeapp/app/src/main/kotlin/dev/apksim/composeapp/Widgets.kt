package dev.apksim.composeapp

import android.app.Activity
import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.Context
import android.content.Intent
import android.os.Bundle
import android.widget.Button
import android.widget.LinearLayout
import android.widget.RemoteViews
import android.widget.RemoteViewsService
import android.widget.TextView

/** The app's home screen widgets (AppWidgetTest). What each was told, in order, is in [EVENTS]. */
object Widgets {
  val EVENTS: MutableList<String> = java.util.Collections.synchronizedList(ArrayList())
  const val ADD = "dev.apksim.composeapp.ADD"
}

private fun prefs(context: Context) = context.getSharedPreferences("widgets", Context.MODE_PRIVATE)

/** A count with a button that adds one, and settings that say what is counted. */
class CounterWidget : AppWidgetProvider() {
  override fun onEnabled(context: Context) { Widgets.EVENTS += "counter enabled" }

  override fun onUpdate(context: Context, manager: AppWidgetManager, ids: IntArray) {
    Widgets.EVENTS += "counter update ${ids.joinToString(",")}"
    ids.forEach { show(context, manager, it) }
  }

  override fun onAppWidgetOptionsChanged(context: Context, manager: AppWidgetManager, id: Int, options: Bundle) {
    Widgets.EVENTS += "counter options $id"
    show(context, manager, id)
  }

  override fun onDeleted(context: Context, ids: IntArray) { Widgets.EVENTS += "counter deleted ${ids.joinToString(",")}" }

  override fun onDisabled(context: Context) { Widgets.EVENTS += "counter disabled" }

  override fun onReceive(context: Context, intent: Intent) {
    if (intent.action != Widgets.ADD) return super.onReceive(context, intent)
    val id = intent.getIntExtra(AppWidgetManager.EXTRA_APPWIDGET_ID, 0)
    prefs(context).edit().putInt("count$id", prefs(context).getInt("count$id", 0) + 1).apply()
    show(context, AppWidgetManager.getInstance(context), id)
  }

  companion object {
    fun show(context: Context, manager: AppWidgetManager, id: Int) {
      val add = Intent(context, CounterWidget::class.java).setAction(Widgets.ADD).putExtra(AppWidgetManager.EXTRA_APPWIDGET_ID, id)
      val width = manager.getAppWidgetOptions(id).getInt(AppWidgetManager.OPTION_APPWIDGET_MIN_WIDTH)
      manager.updateAppWidget(id, RemoteViews(context.packageName, R.layout.widget_counter).apply {
        setTextViewText(R.id.widget_count, "${prefs(context).getString("name$id", "Count")} ${prefs(context).getInt("count$id", 0)}")
        setTextViewText(R.id.widget_width, "$width dp wide")
        setOnClickPendingIntent(R.id.widget_add,
          PendingIntent.getBroadcast(context, id, add, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE))
        setOnClickPendingIntent(R.id.widget_count, PendingIntent.getActivity(context, 0,
          context.packageManager.getLaunchIntentForPackage(context.packageName)!!, PendingIntent.FLAG_IMMUTABLE))
      })
    }
  }
}

/** The settings of a [CounterWidget]: a launcher opens them before it places one, and again when the user asks. */
class CounterWidgetSettings : Activity() {
  override fun onCreate(state: Bundle?) {
    super.onCreate(state)
    val id = intent.getIntExtra(AppWidgetManager.EXTRA_APPWIDGET_ID, AppWidgetManager.INVALID_APPWIDGET_ID)
    setResult(RESULT_CANCELED)
    setContentView(LinearLayout(this).apply {
      orientation = LinearLayout.VERTICAL
      fitsSystemWindows = true
      addView(TextView(context).apply { text = "Widget settings" })
      addView(Button(context).apply {
        text = "Count trips"
        isAllCaps = false
        setOnClickListener {
          prefs(context).edit().putString("name$id", "Trips").apply()
          CounterWidget.show(context, AppWidgetManager.getInstance(context), id)
          setResult(RESULT_OK, Intent().putExtra(AppWidgetManager.EXTRA_APPWIDGET_ID, id))
          finish()
        }
      })
    })
  }
}

/** A list whose rows a RemoteViewsService makes. */
class ListWidget : AppWidgetProvider() {
  override fun onUpdate(context: Context, manager: AppWidgetManager, ids: IntArray) {
    Widgets.EVENTS += "list update ${ids.joinToString(",")}"
    val views = RemoteViews(context.packageName, R.layout.widget_list).apply {
      setRemoteAdapter(R.id.widget_rows, Intent(context, ListWidgetRows::class.java))
      setEmptyView(R.id.widget_rows, R.id.widget_empty)
    }
    ids.forEach { manager.updateAppWidget(it, views) }
  }
}

class ListWidgetRows : RemoteViewsService() {
  override fun onGetViewFactory(intent: Intent) = object : RemoteViewsFactory {
    override fun onCreate() {}
    override fun onDataSetChanged() {}
    override fun onDestroy() {}
    override fun getCount() = ROWS.size
    override fun getViewAt(i: Int) = RemoteViews(packageName, R.layout.widget_row).apply {
      setTextViewText(R.id.widget_row, ROWS[i])
    }
    override fun getLoadingView(): RemoteViews? = null
    override fun getViewTypeCount() = 1
    override fun getItemId(i: Int) = i.toLong()
    override fun hasStableIds() = true
  }

  companion object {
    @Volatile var ROWS = listOf("Lisbon", "Oslo", "Kyoto")
  }
}

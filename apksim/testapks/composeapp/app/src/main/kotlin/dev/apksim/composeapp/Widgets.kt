package dev.apksim.composeapp

import android.app.Activity
import android.app.KeyguardManager
import android.app.PendingIntent
import android.appwidget.AppWidgetHost
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.BroadcastReceiver
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.os.Bundle
import android.widget.Button
import android.widget.LinearLayout
import android.widget.RemoteViews
import android.widget.RemoteViewsService
import android.widget.TextView

/** The app's home screen widgets (AppWidgetTest, scripts/widget-check.sh). What each was told, in order, is in [EVENTS]. */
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
        // A wide one opens it in a task of its own, or with 232 dp the help, which has none.
        val task = if (width > 200) Intent.FLAG_ACTIVITY_MULTIPLE_TASK else 0
        setOnClickPendingIntent(R.id.widget_width, PendingIntent.getActivity(context, 2 + task + width,
          Intent(context, if (width == 232) WidgetHelpActivity::class.java else SecondActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP or task).putExtra("from", "widget"),
          PendingIntent.FLAG_IMMUTABLE))
        setOnClickPendingIntent(R.id.widget_count, PendingIntent.getActivity(context, 0,
          context.packageManager.getLaunchIntentForPackage(context.packageName)!!, PendingIntent.FLAG_IMMUTABLE))
      })
    }
  }
}

/** The settings of a [CounterWidget]: a launcher opens them before it places one, and again when the user asks. */
class CounterWidgetSettings : Activity() {
  private var signInLate = false

  override fun onUserLeaveHint() {
    super.onUserLeaveHint()
    if (signInLate) startActivity(Intent(this, ShortcutsActivity::class.java))
  }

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
      addView(Button(context).apply {
        text = "Sign in first"
        isAllCaps = false
        setOnClickListener { startActivity(Intent(context, ShortcutsActivity::class.java)) }
      })
      addView(Button(context).apply {
        text = "Open a document"
        isAllCaps = false
        setOnClickListener { startActivity(Intent(context, ShortcutsActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_DOCUMENT)) }
      })
      addView(Button(context).apply {
        text = "Read the help"
        isAllCaps = false
        setOnClickListener { startActivity(Intent(context, WidgetHelpActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_DOCUMENT)) }
      })
      addView(Button(context).apply {
        text = "Save and sign in"
        isAllCaps = false
        setOnClickListener {
          setResult(RESULT_OK, Intent().putExtra(AppWidgetManager.EXTRA_APPWIDGET_ID, id))
          startActivity(Intent(context, ShortcutsActivity::class.java))
          finish()
        }
      })
      addView(Button(context).apply {
        text = "Save and close the app's"
        isAllCaps = false
        setOnClickListener {
          setResult(RESULT_OK, Intent().putExtra(AppWidgetManager.EXTRA_APPWIDGET_ID, id))
          (PinWidgetActivity.pinned?.context as? Activity)?.finish()
          finish()
        }
      })
      addView(Button(context).apply {
        text = "Leave them all"
        isAllCaps = false
        setOnClickListener {  // one in the home screen's task, which ends it down to that
          startActivity(Intent(Intent.ACTION_VIEW, android.net.Uri.parse("apksim://exit?kind=affinity"), context, ExitActivity::class.java))
        }
      })
      addView(Button(context).apply {
        text = "Save under the help"
        isAllCaps = false
        setOnClickListener {
          setResult(RESULT_OK, Intent().putExtra(AppWidgetManager.EXTRA_APPWIDGET_ID, id))
          startActivity(Intent(context, WidgetHelpActivity::class.java))
          postDelayed({
            WidgetHelpActivity.shown?.finish()
            finish()
          }, 2000)
        }
      })
      addView(Button(context).apply {
        text = "Delete the widget"
        isAllCaps = false
        setOnClickListener {
          android.os.Handler(mainLooper).postDelayed({ AppWidgetHost(applicationContext, 1).deleteAppWidgetId(id) }, 3000)
        }
      })
      addView(Button(context).apply {
        text = "Sign in on Home"
        isAllCaps = false
        setOnClickListener { signInLate = true }
      })
      addView(Button(context).apply {
        text = "Start the app anew"
        isAllCaps = false
        setOnClickListener {
          startActivity(Intent(context, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TASK))
        }
      })
    })
  }
}

/** What a [CounterWidget] of 232 dp opens: it says how many intents it got. */
class WidgetHelpActivity : Activity() {
  private var intents = 0
  private lateinit var said: TextView

  override fun onCreate(state: Bundle?) {
    super.onCreate(state)
    said = TextView(this).apply { fitsSystemWindows = true }
    shown = this
    setContentView(said)
    onNewIntent(intent)
  }

  override fun onNewIntent(intent: Intent) {
    super.onNewIntent(intent)
    said.text = "Help ${++intents}"
  }

  companion object {
    @android.annotation.SuppressLint("StaticFieldLeak") var shown: Activity? = null
  }
}

/** A list whose rows a RemoteViewsService makes, and which open the row's trip. */
class ListWidget : AppWidgetProvider() {
  override fun onUpdate(context: Context, manager: AppWidgetManager, ids: IntArray) {
    Widgets.EVENTS += "list update ${ids.joinToString(",")}"
    val open = Intent(context, PinWidgetActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
    val views = RemoteViews(context.packageName, R.layout.widget_list).apply {
      setRemoteAdapter(R.id.widget_rows, Intent(context, ListWidgetRows::class.java))
      setEmptyView(R.id.widget_rows, R.id.widget_empty)
      setPendingIntentTemplate(R.id.widget_rows, PendingIntent.getActivity(context, 1, open, PendingIntent.FLAG_MUTABLE))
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
      setOnClickFillInIntent(R.id.widget_row, Intent().putExtra("row", ROWS[i]))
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

/** apksim://pin-widget (?when=pause, ?when=resume, ?when=lock: by itself, as it is paused, comes back or is over the lock screen): asks the launcher to pin a [ListWidget], or a [CounterWidget] with its settings, and says what came of it. A list row opens it too. */
class PinWidgetActivity : Activity() {
  private var resumed = 0

  private fun ask(widget: Class<*>) {
    val done = PendingIntent.getBroadcast(this, 0, Intent(this, PinnedReceiver::class.java), PendingIntent.FLAG_MUTABLE)
    AppWidgetManager.getInstance(this).requestPinAppWidget(ComponentName(this, widget), null, done)
  }

  override fun onResume() {
    super.onResume()
    if (++resumed == 2 && intent.data?.getQueryParameter("when") == "resume") ask(ListWidget::class.java)
  }

  override fun onPause() {
    val asks = intent.data?.getQueryParameter("when")
    if (asks == "pause" || asks == "lock" && getSystemService(KeyguardManager::class.java).isKeyguardLocked) ask(ListWidget::class.java)
    super.onPause()
  }

  override fun onCreate(state: Bundle?) {
    super.onCreate(state)
    setShowWhenLocked(intent.data?.getQueryParameter("when") == "lock")
    val manager = AppWidgetManager.getInstance(this)
    setContentView(LinearLayout(this).apply {
      orientation = LinearLayout.VERTICAL
      fitsSystemWindows = true
      addView(TextView(context).apply { text = intent.getStringExtra("row")?.let { "Row $it" } ?: "Pinning supported: ${manager.isRequestPinAppWidgetSupported}" })
      addView(TextView(context).apply { text = "Pinned: nothing"; pinned = this })
      addView(Button(context).apply { text = "Pin the list"; isAllCaps = false; setOnClickListener { ask(ListWidget::class.java) } })
      addView(Button(context).apply {
        text = "Pin two lists"
        isAllCaps = false
        setOnClickListener {
          ask(ListWidget::class.java)
          val main = android.os.Handler(mainLooper)
          main.postDelayed(object : Runnable {  // as soon as the first is answered
            override fun run() {
              if (!manager.requestPinAppWidget(ComponentName(context, ListWidget::class.java), null, null)) main.postDelayed(this, 100)
            }
          }, 100)
        }
      })
      addView(Button(context).apply {
        text = "List as wide as the counter"
        isAllCaps = false
        setOnClickListener { manager.updateAppWidgetProviderInfo(ComponentName(context, ListWidget::class.java), "dev.apksim.composeapp.WIDER") }
      })
      addView(Button(context).apply { text = "Pin the counter"; isAllCaps = false; setOnClickListener { ask(CounterWidget::class.java) } })
      addView(Button(context).apply {
        text = "Delete all hosts"
        isAllCaps = false
        setOnClickListener {
          android.os.Handler(mainLooper).postDelayed({  // when the home screen is in front
            AppWidgetHost(applicationContext, 1024).deleteHost()  // the number launchers use
            AppWidgetHost.deleteAllHosts()
            val lists = ComponentName(context, ListWidget::class.java)  // the update says that all this is done
            sendBroadcast(Intent(AppWidgetManager.ACTION_APPWIDGET_UPDATE).setComponent(lists)
              .putExtra(AppWidgetManager.EXTRA_APPWIDGET_IDS, manager.getAppWidgetIds(lists)))
          }, 3000)
        }
      })
      addView(Button(context).apply {
        text = "Delete the lists"
        isAllCaps = false
        setOnClickListener {
          val host = AppWidgetHost(applicationContext, 1)
          android.os.Handler(mainLooper).postDelayed({
            for (id in manager.getAppWidgetIds(ComponentName(context, ListWidget::class.java))) host.deleteAppWidgetId(id)
          }, 3000)
        }
      })
      addView(Button(context).apply {
        text = "Open the app twice"
        isAllCaps = false
        setOnClickListener {
          android.os.Handler(mainLooper).postDelayed({  // when the home screen is in front
            repeat(2) { applicationContext.startActivity(packageManager.getLaunchIntentForPackage(packageName)!!) }
          }, 3000)
        }
      })
      addView(Button(context).apply {
        text = "Start without history"
        isAllCaps = false
        setOnClickListener {
          startActivity(packageManager.getLaunchIntentForPackage(packageName)!!
            .addFlags(Intent.FLAG_ACTIVITY_CLEAR_TASK or Intent.FLAG_ACTIVITY_NO_HISTORY))
        }
      })
    })
  }

  companion object {
    @android.annotation.SuppressLint("StaticFieldLeak") var pinned: TextView? = null
  }
}

class PinnedReceiver : BroadcastReceiver() {
  override fun onReceive(context: Context, intent: Intent) {
    val id = intent.getIntExtra(AppWidgetManager.EXTRA_APPWIDGET_ID, 0)
    PinWidgetActivity.pinned?.text = "Pinned: ${AppWidgetManager.getInstance(context).getAppWidgetInfo(id)?.provider?.shortClassName}"
  }
}

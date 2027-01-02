package dev.apksim.composeapp.upgrade

import android.R as AndroidR
import android.app.Activity
import android.app.Application
import android.app.Instrumentation
import android.content.Intent
import android.content.res.Configuration
import android.net.Uri
import android.os.Bundle
import android.os.SystemClock
import android.provider.MediaStore
import android.view.ActionMode
import android.view.LayoutInflater
import android.view.Menu
import android.view.MenuInflater
import android.view.MenuItem
import android.view.View
import android.view.ViewGroup
import android.widget.EditText
import android.widget.FrameLayout
import android.widget.LinearLayout
import android.widget.ScrollView
import android.widget.TextView
import androidx.activity.BackEventCompat
import androidx.activity.ComponentActivity
import androidx.activity.compose.PredictiveBackHandler
import androidx.activity.compose.setContent
import androidx.activity.result.PickVisualMediaRequest
import androidx.activity.result.contract.ActivityResultContracts
import androidx.appcompat.app.AppCompatDelegate
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.core.view.MenuProvider
import androidx.fragment.app.Fragment
import androidx.fragment.app.FragmentActivity
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.lifecycle.SavedStateHandle
import androidx.lifecycle.ViewModel
import androidx.lifecycle.ViewModelProvider
import androidx.lifecycle.createSavedStateHandle
import androidx.lifecycle.viewmodel.CreationExtras
import androidx.test.core.app.ActivityScenario
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import androidx.test.uiautomator.By
import androidx.test.uiautomator.UiDevice
import androidx.test.uiautomator.Until
import dev.apksim.composeapp.AppCompatCheckActivity
import dev.apksim.composeapp.CrashActivity
import dev.apksim.composeapp.SecondActivity
import dev.apksim.composeapp.SignInActivity
import dev.apksim.composeapp.TripChooserActivity
import dev.apksim.composeapp.ViewAnimationsActivity
import java.util.Collections
import java.util.regex.Pattern
import kotlinx.coroutines.CancellationException
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNotSame
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Test
import org.junit.runner.RunWith

/**
 * An activity's life as the framework runs it: the order of its callbacks, the state it keeps, the configuration it
 * gets, and what its screen shows after each. The activities are the app's own; a test reaches into their creation
 * through ActivityLifecycleCallbacks, whose Pre and Post calls bracket each Activity callback.
 */
@RunWith(AndroidJUnit4::class)
class LifecycleUpgradeTest {
  private val instrumentation = InstrumentationRegistry.getInstrumentation()
  private val device = UiDevice.getInstance(instrumentation)
  private val app = instrumentation.targetContext.applicationContext as Application
  private val cleanup = ArrayDeque<() -> Unit>()

  @After
  fun restore() {
    while (cleanup.isNotEmpty()) cleanup.removeLast()()
  }

  private fun <T> onMain(block: () -> T): T {
    var result: Result<T>? = null
    instrumentation.runOnMainSync { result = runCatching(block) }
    return result!!.getOrThrow()
  }

  private fun poll(what: String, timeoutMs: Long = 8_000, condition: () -> Boolean) {
    val end = SystemClock.uptimeMillis() + timeoutMs
    while (!onMain(condition)) {
      assertTrue("timed out waiting for $what", SystemClock.uptimeMillis() < end)
      SystemClock.sleep(20)
    }
  }

  private fun awaitText(text: String) =
    device.wait(Until.findObject(By.text(Pattern.compile(Pattern.quote(text), Pattern.CASE_INSENSITIVE))), 8_000)
      .also { assertNotNull("\"$text\" is not on the screen", it) }

  private fun shell(command: String): String =
    android.os.ParcelFileDescriptor.AutoCloseInputStream(instrumentation.uiAutomation.executeShellCommand(command))
      .use { it.readBytes().decodeToString().trim() }

  private fun register(callbacks: Application.ActivityLifecycleCallbacks) {
    app.registerActivityLifecycleCallbacks(callbacks)
    cleanup += { app.unregisterActivityLifecycleCallbacks(callbacks) }
  }

  /** Runs [block] at the end of every [T]'s onCreate: before onStart and the view state's restore. */
  private inline fun <reified T : Activity> inOnCreate(crossinline block: (T, Bundle?) -> Unit) =
    register(object : Callbacks() {
      override fun onActivityPostCreated(activity: Activity, state: Bundle?) {
        if (activity is T) block(activity, state)
      }
    })

  private open class Callbacks : Application.ActivityLifecycleCallbacks {
    override fun onActivityCreated(activity: Activity, state: Bundle?) {}
    override fun onActivityStarted(activity: Activity) {}
    override fun onActivityResumed(activity: Activity) {}
    override fun onActivityPaused(activity: Activity) {}
    override fun onActivityStopped(activity: Activity) {}
    override fun onActivitySaveInstanceState(activity: Activity, state: Bundle) {}
    override fun onActivityDestroyed(activity: Activity) {}
  }

  /** Every callback of the activities [name] names, as "name event"; null leaves an activity out. */
  private class Recorder(val name: (Activity) -> String?) : Application.ActivityLifecycleCallbacks {
    val events: MutableList<String> = Collections.synchronizedList(mutableListOf())

    fun take(): List<String> = synchronized(events) { events.toList().also { events.clear() } }

    private fun add(a: Activity, event: String) { name(a)?.let { events += "$it $event".trim() } }

    override fun onActivityPreCreated(a: Activity, s: Bundle?) = add(a, "preCreated")
    override fun onActivityCreated(a: Activity, s: Bundle?) = add(a, if (s == null) "created" else "created(state)")
    override fun onActivityPostCreated(a: Activity, s: Bundle?) = add(a, "postCreated")
    override fun onActivityPreStarted(a: Activity) = add(a, "preStarted")
    override fun onActivityStarted(a: Activity) = add(a, "started")
    override fun onActivityPostStarted(a: Activity) = add(a, "postStarted")
    override fun onActivityPreResumed(a: Activity) = add(a, "preResumed")
    override fun onActivityResumed(a: Activity) = add(a, "resumed")
    override fun onActivityPostResumed(a: Activity) = add(a, "postResumed")
    override fun onActivityPrePaused(a: Activity) = add(a, "prePaused")
    override fun onActivityPaused(a: Activity) = add(a, "paused")
    override fun onActivityPostPaused(a: Activity) = add(a, "postPaused")
    override fun onActivityPreStopped(a: Activity) = add(a, "preStopped")
    override fun onActivityStopped(a: Activity) = add(a, "stopped")
    override fun onActivityPostStopped(a: Activity) = add(a, "postStopped")
    override fun onActivityPreSaveInstanceState(a: Activity, s: Bundle) = add(a, "preSave")
    override fun onActivitySaveInstanceState(a: Activity, s: Bundle) = add(a, "save")
    override fun onActivityPostSaveInstanceState(a: Activity, s: Bundle) = add(a, "postSave")
    override fun onActivityPreDestroyed(a: Activity) = add(a, "preDestroyed")
    override fun onActivityDestroyed(a: Activity) = add(a, "destroyed")
    override fun onActivityPostDestroyed(a: Activity) = add(a, "postDestroyed")
  }

  private fun bracketed(vararg events: String) = events.flatMap {
    val capital = it.replaceFirstChar(Char::uppercase)
    listOf("pre$capital", it, "post$capital")
  }

  // ---- Callback order

  /** Each Activity callback is bracketed by its Pre and Post calls (the state saved at a stop is recreate's test, below). */
  @Test
  fun everyCallbackIsBracketedAndInOrder() {
    val recorder = Recorder { if (it is SecondActivity) "" else null }
    register(recorder)
    fun take(): List<String> { instrumentation.waitForIdleSync(); return recorder.take() }
    val scenario = ActivityScenario.launch(SecondActivity::class.java)
    assertEquals(bracketed("created", "started", "resumed"), take())
    scenario.moveToState(Lifecycle.State.STARTED)
    assertEquals(bracketed("paused"), take())
    scenario.moveToState(Lifecycle.State.RESUMED)
    assertEquals(bracketed("resumed"), take())
    scenario.moveToState(Lifecycle.State.CREATED)
    assertEquals(bracketed("paused", "stopped"), take().filterNot { "save" in it.lowercase() })
    scenario.moveToState(Lifecycle.State.RESUMED)
    assertEquals(bracketed("started", "resumed"), take())
    scenario.close()
    assertEquals(bracketed("paused", "stopped", "destroyed"), take())
  }

  /**
   * An activity's own callbacks (registerActivityLifecycleCallbacks on the activity) nest inside the application's:
   * after them on the way up, before them on the way down.
   */
  @Test
  fun theActivitysOwnCallbacksNestInsideTheApplications() {
    val events = Collections.synchronizedList(mutableListOf<String>())
    class Level(val level: String) : Callbacks() {
      override fun onActivityPreCreated(a: Activity, s: Bundle?) {
        if (a !is SecondActivity) return
        events += "$level preCreated"
        if (level == "app") a.registerActivityLifecycleCallbacks(Level("own"))
      }
      override fun onActivityCreated(activity: Activity, state: Bundle?) { if (activity is SecondActivity) events += "$level created" }
      override fun onActivityResumed(activity: Activity) { if (activity is SecondActivity) events += "$level resumed" }
      override fun onActivityPaused(activity: Activity) { if (activity is SecondActivity) events += "$level paused" }
      override fun onActivityDestroyed(activity: Activity) { if (activity is SecondActivity) events += "$level destroyed" }
    }
    register(Level("app"))
    ActivityScenario.launch(SecondActivity::class.java).close()
    assertEquals(
      listOf(
        "app preCreated", "own preCreated", "app created", "own created", "app resumed", "own resumed",
        "own paused", "app paused", "own destroyed", "app destroyed",
      ),
      events,
    )
  }

  /**
   * recreate(): the old instance goes all the way down, changing configurations but not finishing, before the new one
   * comes up with the state it saved; the counter on screen is the same.
   */
  @Test
  fun recreateFinishesTheOldInstanceBeforeTheNewOneStarts() {
    val instances = Collections.synchronizedList(mutableListOf<Activity>())
    val recorder = Recorder {
      if (it !is SecondActivity) null
      else { if (instances.none { i -> i === it }) instances += it; "#${instances.indexOfFirst { i -> i === it } + 1}" }
    }
    register(recorder)
    val endings = mutableListOf<String>()
    register(object : Callbacks() {
      override fun onActivityDestroyed(activity: Activity) {
        endings += "changing=${activity.isChangingConfigurations} finishing=${activity.isFinishing}"
      }
    })
    ActivityScenario.launch(SecondActivity::class.java).use { scenario ->
      awaitText("Tap 1").click()
      awaitText("Tap 1").click()
      awaitText("Stack 1: 2 taps")
      instrumentation.waitForIdleSync()
      recorder.take()
      scenario.recreate()
      instrumentation.waitForIdleSync()  // the last Post call may come after the resumed stage recreate() waits for
      assertEquals(
        bracketed("paused", "stopped", "save", "destroyed").map { "#1 $it" } +
          listOf("preCreated", "created(state)", "postCreated").map { "#2 $it" } +
          bracketed("started", "resumed").map { "#2 $it" },
        recorder.take(),
      )
      assertEquals(listOf("changing=true finishing=false"), endings)
      awaitText("Stack 1: 2 taps")
    }
    assertEquals(listOf("changing=true finishing=false", "changing=false finishing=true"), endings)
  }

  /** The window is added once the activity has resumed, then gets the focus; it goes only after onDestroy. */
  @Test
  fun theWindowComesAfterResumeAndGoesAfterDestroy() {
    val events = Collections.synchronizedList(mutableListOf<String>())
    register(object : Callbacks() {
      override fun onActivityPostCreated(a: Activity, s: Bundle?) {
        if (a !is SecondActivity) return
        val content = a.findViewById<View>(AndroidR.id.content)
        content.addOnAttachStateChangeListener(object : View.OnAttachStateChangeListener {
          override fun onViewAttachedToWindow(v: View) {
            events += "attached"
            v.viewTreeObserver.addOnWindowFocusChangeListener { events += if (it) "focused" else "unfocused" }
          }
          override fun onViewDetachedFromWindow(v: View) { events += "detached" }
        })
      }
      override fun onActivityPostResumed(a: Activity) { if (a is SecondActivity) events += "resumed" }
      override fun onActivityPostDestroyed(a: Activity) { if (a is SecondActivity) events += "destroyed" }
    })
    val scenario = ActivityScenario.launch(SecondActivity::class.java)
    poll("the window focus") { "focused" in events }
    assertEquals(listOf("resumed", "attached", "focused"), events.take(3))
    scenario.close()
    poll("the window to go") { "detached" in events }
    assertEquals(listOf("destroyed", "detached"), events.filter { it == "destroyed" || it == "detached" })
  }

  /**
   * Activity B over A ("Coordinate activities" in the guide): A pauses, B comes all the way up, then A stops; on the
   * way back B pauses first, then A starts and resumes, and B stops and is destroyed.
   */
  @Test
  fun oneActivityOverAnotherInterleavesAsDocumented() {
    assumeTrue(InstrumentationRegistry.getArguments().getString("startActivities") == "true")
    val recorder = Recorder { if (it is SecondActivity) "AB"[it.intent.getIntExtra("depth", 1) - 1].toString() else null }
    ActivityScenario.launch(SecondActivity::class.java).use { scenario ->
      awaitText("Stack 1: 0 taps")
      register(recorder)
      fun main() = recorder.events.toList().filterNot { " pre" in it || " post" in it }
      awaitText("Deeper").click()
      awaitText("Stack 2: 0 taps")
      poll("A to stop") { "A stopped" in recorder.events }
      assertEquals(listOf("A paused", "B created", "B started", "B resumed", "A stopped"), main().filterNot { "save" in it })
      assertEquals(Lifecycle.State.CREATED, scenario.state)
      recorder.events.clear()
      awaitText("Finish").click()
      awaitText("Stack 1: 0 taps")
      poll("B to be destroyed") { "B destroyed" in recorder.events }
      assertEquals("B paused", main().first())
      assertEquals(listOf("A started", "A resumed"), main().filter { it.startsWith("A") })
      assertEquals(listOf("B paused", "B stopped", "B destroyed"), main().filter { it.startsWith("B") })
      assertEquals(Lifecycle.State.RESUMED, scenario.state)
    }
  }

  // ---- Intents

  /**
   * SINGLE_TOP at the activity on top: no new instance; it is paused, gets onNewIntent, and resumes. getIntent() is
   * still the first intent until the activity calls setIntent.
   */
  @Test
  fun aSingleTopStartArrivesInOnNewIntentWhilePaused() {
    ActivityScenario.launch(ComponentActivity::class.java).use { scenario ->
      val events = Collections.synchronizedList(mutableListOf<String>())
      lateinit var first: Activity
      scenario.onActivity { a ->
        first = a
        a.lifecycle.addObserver(LifecycleEventObserver { _, e -> events += e.name })
        a.addOnNewIntentListener { events += "new ${it.getStringExtra("n")}, has ${a.intent.getStringExtra("n")}, ${a.lifecycle.currentState}" }
        events.clear()
        a.startActivity(Intent(a, ComponentActivity::class.java).putExtra("n", "two").addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP))
      }
      poll("the activity to resume again") { events.lastOrNull() == "ON_RESUME" }
      assertEquals(listOf("ON_PAUSE", "new two, has null, STARTED", "ON_RESUME"), events.toList())
      scenario.onActivity { assertSame(first, it) }
    }
  }

  /** A singleTask activity started again from the one above it comes back as the same instance, with the new intent. */
  @Test
  fun aSingleTaskActivityIsReusedFromAbove() {
    assumeTrue(InstrumentationRegistry.getArguments().getString("startActivities") == "true")
    val count = SignInActivity.instances
    val resumed = Collections.synchronizedList(mutableListOf<Activity>())
    register(object : Callbacks() {
      override fun onActivityResumed(activity: Activity) { resumed += activity }
    })
    cleanup += { onMain { resumed.distinct().forEach { it.finish() } } }
    // Not an ActivityScenario: it knows its activity by the intent, which onNewIntent replaces here.
    app.startActivity(Intent(app, SignInActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
    awaitText("signin: not started (instances ${count + 1}, new intents 0)")
    onMain { resumed.last().let { it.startActivity(Intent(it, SecondActivity::class.java)) } }
    awaitText("Stack 1: 0 taps")
    val uri = Uri.parse("apksim://signin?again=1")
    onMain { resumed.last().let { it.startActivity(Intent(it, SignInActivity::class.java).setData(uri)) } }
    poll("the first to resume again") { resumed.size == 3 }
    onMain {
      assertTrue(resumed[1] is SecondActivity)
      assertSame(resumed[0], resumed[2])
      assertEquals(uri, resumed[2].intent.data)
    }
    assertEquals("no second instance", count + 1, SignInActivity.instances)
  }

  // ---- State

  class SavedCount(val handle: SavedStateHandle) : ViewModel() {
    companion object {
      val factory = object : ViewModelProvider.Factory {
        @Suppress("UNCHECKED_CAST")
        override fun <T : ViewModel> create(modelClass: Class<T>, extras: CreationExtras): T = SavedCount(extras.createSavedStateHandle()) as T
      }
    }
  }

  /** remember starts over in the new instance; rememberSaveable and a ViewModel's SavedStateHandle continue. */
  @Test
  fun composeKeepsWhatIsSaveableAcrossARecreation() {
    val models = mutableListOf<SavedCount>()
    inOnCreate<ComponentActivity> { a, _ ->
      val model = ViewModelProvider(a.viewModelStore, SavedCount.factory, a.defaultViewModelCreationExtras)[SavedCount::class.java]
      models += model
      a.setContent {
        var kept by rememberSaveable { mutableIntStateOf(0) }
        var lost by remember { mutableIntStateOf(0) }
        val handle by model.handle.getStateFlow("count", 0).let { flow -> androidx.compose.runtime.produceState(flow.value) { flow.collect { value = it } } }
        Column(Modifier.padding(top = 100.dp)) {
          Text("saveable $kept, remembered $lost, handle $handle")
          TextButton({ kept += 2; lost += 3; model.handle["count"] = handle + 5 }) { Text("Add") }
        }
      }
    }
    ActivityScenario.launch(ComponentActivity::class.java).use { scenario ->
      awaitText("saveable 0, remembered 0, handle 0")
      awaitText("Add").click()
      awaitText("saveable 2, remembered 3, handle 5")
      scenario.recreate()
      awaitText("saveable 2, remembered 0, handle 5")
      awaitText("Add").click()
      awaitText("saveable 4, remembered 3, handle 10")
      assertEquals(2, models.size)
      assertSame("the ViewModel outlives the instance", models[0], models[1])
    }
  }

  /**
   * The view hierarchy saves itself: an EditText with an id keeps its text and selection, a ScrollView its offset and
   * the window its focused view; the same field without an id loses its text.
   */
  @Test
  fun viewsWithIdsKeepTheirStateAcrossARecreation() {
    val scrollId = View.generateViewId(); val fieldId = View.generateViewId()
    lateinit var field: EditText; lateinit var nameless: EditText; lateinit var scroll: ScrollView
    inOnCreate<SecondActivity> { a, _ ->
      field = EditText(a).apply { id = fieldId }
      nameless = EditText(a)
      scroll = ScrollView(a).apply {
        id = scrollId
        addView(LinearLayout(a).apply {
          orientation = LinearLayout.VERTICAL
          addView(View(a), LinearLayout.LayoutParams(10, 900))
          addView(nameless, LinearLayout.LayoutParams(400, 120))
          addView(field, LinearLayout.LayoutParams(400, 120))
          addView(View(a), LinearLayout.LayoutParams(10, 4000))
        })
      }
      a.setContentView(scroll)
    }
    ActivityScenario.launch(SecondActivity::class.java).use { scenario ->
      scenario.onActivity {
        field.requestFocus()
        field.setText("kept text"); field.setSelection(2, 6)
        nameless.setText("lost text")
        scroll.scrollTo(0, 700)
      }
      val before = field
      scenario.recreate()
      poll("the new views to be laid out") { field !== before && scroll.height > 0 && scroll.scrollY != 0 }
      onMain {
        assertEquals("kept text", field.text.toString())
        assertEquals(2 to 6, field.selectionStart to field.selectionEnd)
        assertTrue("the field has the focus again", field.isFocused)
        assertEquals(700, scroll.scrollY)
        assertEquals("", nameless.text.toString())
      }
    }
  }

  // ---- Configuration changes

  /** An app's own dark theme (AppCompat's default night mode): the activity is recreated with the night resources, then back. */
  @Test
  fun nightModeRecreatesADayNightActivityWithNightResources() {
    fun night(mode: Int) = onMain { AppCompatDelegate.setDefaultNightMode(mode) }
    cleanup += { night(AppCompatDelegate.MODE_NIGHT_FOLLOW_SYSTEM) }
    night(AppCompatDelegate.MODE_NIGHT_NO)
    fun awaitColours(argb: String) =
      assertNotNull(argb, device.wait(Until.findObject(By.textStartsWith("appcompat: activity color=#$argb vector=#$argb")), 8_000))
    ActivityScenario.launch(AppCompatCheckActivity::class.java).use { scenario ->
      lateinit var first: Activity
      scenario.onActivity { first = it }
      awaitColours("ff0000ff")
      night(AppCompatDelegate.MODE_NIGHT_YES)
      awaitColours("ffffff00")
      scenario.onActivity {
        assertNotSame(first, it)
        assertEquals(Configuration.UI_MODE_NIGHT_YES, it.resources.configuration.uiMode and Configuration.UI_MODE_NIGHT_MASK)
      }
      assertTrue(first.isDestroyed)
      night(AppCompatDelegate.MODE_NIGHT_NO)
      awaitColours("ff0000ff")
    }
  }

  /**
   * An activity that declares fontScale in configChanges keeps its instance: onConfigurationChanged has the new value,
   * its resources have it already, and Compose draws its text larger.
   */
  @Test
  fun aDeclaredChangeReachesTheSameInstance() {
    cleanup += { shell("settings put system font_scale 1.0") }
    val recorder = Recorder { if (it is CrashActivity) "" else null }
    val quiet = Intent(app, CrashActivity::class.java).setData(Uri.parse("apksim://crash?kind=config-quiet"))
    val seen = Collections.synchronizedList(mutableListOf<String>())
    ActivityScenario.launch<CrashActivity>(quiet).use { scenario ->
      lateinit var first: CrashActivity
      scenario.onActivity { a ->
        first = a
        a.addOnConfigurationChangedListener { seen += "${it.fontScale}, resources ${a.resources.configuration.fontScale}" }
        a.setContent { Text("font ${LocalConfiguration.current.fontScale}", Modifier.padding(top = 100.dp), fontSize = 12.sp) }
      }
      val before = awaitText("font 1.0").visibleBounds.height()
      register(recorder)
      shell("settings put system font_scale 1.5")
      val after = awaitText("font 1.5").visibleBounds.height()
      assertEquals("12sp text scales by 1.5", 1.5f, after / before.toFloat(), 0.12f)
      assertEquals(listOf("1.5, resources 1.5"), seen.distinct())
      scenario.onActivity { assertSame(first, it) }
      assertEquals("no lifecycle callback", emptyList<String>(), recorder.take())
    }
  }

  /** The font scale is not declared by SecondActivity: it is recreated, and the same 24sp label is drawn larger. */
  @Test
  fun aLargerFontScaleRecreatesTheActivityWithLargerText() {
    cleanup += { shell("settings put system font_scale 1.0") }
    val instances = mutableListOf<Activity>()
    inOnCreate<SecondActivity> { a, _ -> instances += a }
    ActivityScenario.launch(SecondActivity::class.java).use { scenario ->
      awaitText("Tap 1").click()
      awaitText("Stack 1: 1 taps")
      fun label(read: (TextView) -> Float): Float {
        var v = 0f
        scenario.onActivity { v = read(it.findViewById(dev.apksim.composeapp.R.id.stack_label)) }
        return v
      }
      val size = label { it.textSize }; val width = label { it.layout.getLineWidth(0) }
      shell("settings put system font_scale 1.5")
      poll("a new instance") { instances.size == 2 && instances[1].findViewById<View>(dev.apksim.composeapp.R.id.stack_label).width > 0 }
      scenario.onActivity { assertEquals(1.5f, it.resources.configuration.fontScale, 0f) }
      awaitText("Stack 1: 1 taps")
      // Android 14's non-linear scaling holds large text back: its table for 1.5 makes 24sp 28dp, not 36dp.
      val grown = label { it.textSize } / size
      assertEquals("how much 24sp grew", 28f / 24f, grown, 0.01f)
      assertEquals("the label is as much wider", grown, label { it.layout.getLineWidth(0) } / width, 0.05f)
    }
  }

  /**
   * The device turned on its side: an activity that does not handle it is recreated in landscape, one that declares it
   * keeps its instance and gets onConfigurationChanged. Both are laid out wider than tall.
   */
  @Test
  fun aRotationRecreatesOnlyAnActivityThatDoesNotHandleIt() {
    cleanup += { device.setOrientationNatural(); device.unfreezeRotation() }
    val instances = mutableListOf<Activity>()
    inOnCreate<Activity> { a, _ -> if (a is SecondActivity || a is TripChooserActivity) instances += a }
    fun Activity.landscape() = resources.configuration.orientation == Configuration.ORIENTATION_LANDSCAPE &&
      findViewById<View>(AndroidR.id.content).let { it.width > it.height }

    ActivityScenario.launch(SecondActivity::class.java).use {
      awaitText("Tap 1").click()
      awaitText("Stack 1: 1 taps")
      device.setOrientationLeft()
      poll("the recreated landscape layout") { instances.size == 2 && instances[1].landscape() }
      assertTrue(instances[0].isDestroyed)
      assertTrue(instances[0].isChangingConfigurations)
      awaitText("Stack 1: 1 taps")
      device.setOrientationNatural()
      poll("portrait again") { instances.size == 3 && !instances[2].landscape() }
    }
    instances.clear()
    ActivityScenario.launch(TripChooserActivity::class.java).use { scenario ->
      val orientations = mutableListOf<Int>()
      scenario.onActivity { it.addOnConfigurationChangedListener { c -> orientations += c.orientation } }
      device.setOrientationLeft()
      poll("the same instance in landscape") { instances.single().landscape() }
      assertEquals(listOf(Configuration.ORIENTATION_LANDSCAPE), orientations.distinct())
      awaitText("Choose a trip")
    }
  }

  // ---- Results

  /** finish() after setResult: the caller of launchActivityForResult gets the code and the data; back gives CANCELED. */
  @Test
  fun aFinishedActivityGivesItsResult() {
    lateinit var finishing: Activity
    inOnCreate<TripChooserActivity> { a, _ -> finishing = a }
    ActivityScenario.launchActivityForResult(TripChooserActivity::class.java).use { scenario ->
      awaitText("Tokyo weekend").click()
      poll("the activity to finish") { finishing.isFinishing }
      assertEquals(Activity.RESULT_OK, scenario.result.resultCode)
      assertEquals("Tokyo weekend", scenario.result.resultData.getStringExtra("trip"))
      poll("the activity to be destroyed") { finishing.isDestroyed }
    }
    ActivityScenario.launchActivityForResult<TripChooserActivity>(Intent(app, TripChooserActivity::class.java)).use { scenario ->
      awaitText("Choose a trip")
      device.pressBack()
      poll("back to finish the activity") { finishing.isFinishing }
      assertEquals(Activity.RESULT_CANCELED, scenario.result.resultCode)
      assertNull(scenario.result.resultData)
    }
  }

  /**
   * The document and photo contracts, with the system picker's answer given by an ActivityMonitor: the intent they
   * send, and the parsed result, delivered once. A device pauses the activity for it and resumes it after; apksim does not.
   */
  @Test
  fun pickerContractsSendTheirIntentAndParseTheAnswer() {
    val events = Collections.synchronizedList(mutableListOf<String>())
    lateinit var open: androidx.activity.result.ActivityResultLauncher<Array<String>>
    lateinit var photos: androidx.activity.result.ActivityResultLauncher<PickVisualMediaRequest>
    register(object : Callbacks() {
      override fun onActivityPreCreated(a: Activity, s: Bundle?) {
        if (a !is ComponentActivity) return
        open = a.registerForActivityResult(ActivityResultContracts.OpenDocument()) { events += "document $it" }
        photos = a.registerForActivityResult(ActivityResultContracts.PickMultipleVisualMedia(3)) { events += "photos $it" }
      }
      override fun onActivityResumed(activity: Activity) { events += "resumed" }
    })
    val intents = Collections.synchronizedList(mutableListOf<Intent>())
    val answers = ArrayDeque<Instrumentation.ActivityResult>()
    val monitor = object : Instrumentation.ActivityMonitor() {
      override fun onStartActivity(intent: Intent): Instrumentation.ActivityResult? =
        if (intent.action == Intent.ACTION_OPEN_DOCUMENT || intent.action == MediaStore.ACTION_PICK_IMAGES) {
          intents += intent
          answers.removeFirst()
        } else null
    }
    instrumentation.addMonitor(monitor)
    cleanup += { instrumentation.removeMonitor(monitor) }
    val document = Uri.parse("content://docs/document/7")
    val two = listOf(Uri.parse("content://media/picker/1"), Uri.parse("content://media/picker/2"))
    answers += Instrumentation.ActivityResult(Activity.RESULT_OK, Intent().setData(document))
    answers += Instrumentation.ActivityResult(Activity.RESULT_OK, Intent().apply {
      clipData = android.content.ClipData.newRawUri(null, two[0]).apply { addItem(android.content.ClipData.Item(two[1])) }
    })
    answers += Instrumentation.ActivityResult(Activity.RESULT_CANCELED, null)
    ActivityScenario.launch(ComponentActivity::class.java).use { scenario ->
      fun launchAndWait(launch: () -> Unit): List<String> {
        instrumentation.waitForIdleSync()
        events.clear()
        scenario.onActivity { launch() }
        poll("the result") { events.any { it != "resumed" } }
        instrumentation.waitForIdleSync()
        return events.filter { it != "resumed" }
      }
      assertEquals(listOf("document $document"), launchAndWait { open.launch(arrayOf("text/plain", "image/png")) })
      assertEquals(listOf("photos $two"), launchAndWait {
        photos.launch(PickVisualMediaRequest(ActivityResultContracts.PickVisualMedia.ImageOnly))
      })
      assertEquals(listOf("document null"), launchAndWait { open.launch(arrayOf("*/*")) })
    }
    assertEquals(listOf(Intent.ACTION_OPEN_DOCUMENT, MediaStore.ACTION_PICK_IMAGES, Intent.ACTION_OPEN_DOCUMENT), intents.map { it.action })
    assertEquals(listOf("text/plain", "image/png"), intents[0].getStringArrayExtra(Intent.EXTRA_MIME_TYPES)!!.toList())
    assertEquals("image/*", intents[1].type)
    assertEquals(3, intents[1].getIntExtra(MediaStore.EXTRA_PICK_IMAGES_MAX, 0))
  }

  // ---- Fragments

  class Parent : Fragment() {
    override fun onCreateView(inflater: LayoutInflater, container: ViewGroup?, state: Bundle?): View =
      LinearLayout(inflater.context).apply {
        orientation = LinearLayout.VERTICAL
        addView(TextView(context).apply { text = "parent" })
        addView(FrameLayout(context).apply { id = CHILD_HOST })
      }

    override fun onViewCreated(view: View, state: Bundle?) {
      log += "parent view(${if (state == null) "new" else "restored"})"
      if (state == null) childFragmentManager.beginTransaction().replace(CHILD_HOST, Child.of("one")).commitNow()
    }
    override fun onStart() { super.onStart(); log += "parent start" }
    override fun onStop() { super.onStop(); log += "parent stop" }
    override fun onDestroyView() { super.onDestroyView(); log += "parent destroyView" }
  }

  class Child : Fragment() {
    override fun onCreateView(inflater: LayoutInflater, container: ViewGroup?, state: Bundle?): View =
      EditText(inflater.context).apply { id = FIELD; hint = "child ${requireArguments().getString("name")}" }
    override fun onStart() { super.onStart(); log += "child start" }
    override fun onStop() { super.onStop(); log += "child stop" }
    override fun onDestroyView() { super.onDestroyView(); log += "child destroyView" }

    companion object {
      fun of(name: String) = Child().apply { arguments = Bundle().apply { putString("name", name) } }
    }
  }

  companion object {
    private const val CHILD_HOST = 0x00F10001
    private const val FIELD = 0x00F10002
    private val log: MutableList<String> = Collections.synchronizedList(mutableListOf())
  }

  /**
   * A fragment inside a fragment, both with back stack entries: a recreation brings back the whole tree, the child's
   * typed text too, and back then pops the child's stack before the activity finishes.
   */
  @Test
  fun nestedFragmentsComeBackAndPopInOrder() {
    ActivityScenario.launch(ViewAnimationsActivity::class.java).use { scenario ->
      log.clear()
      scenario.onActivity { a ->
        val parent = Parent()
        a.supportFragmentManager.beginTransaction().replace(AndroidR.id.custom, parent).setPrimaryNavigationFragment(parent).commitNow()
        parent.childFragmentManager.beginTransaction().replace(CHILD_HOST, Child.of("two")).addToBackStack("two").commit()
      }
      assertNotNull(device.wait(Until.findObject(By.hint("child two")), 8_000))
      scenario.onActivity { it.findViewById<EditText>(FIELD).setText("typed") }
      log.clear()
      scenario.recreate()
      assertEquals(
        listOf("child stop", "parent stop", "child destroyView", "parent destroyView", "parent view(restored)", "parent start", "child start"),
        log.toList(),
      )
      fun child(a: FragmentActivity) =
        a.supportFragmentManager.findFragmentById(AndroidR.id.custom)!!.childFragmentManager
      scenario.onActivity { a ->
        assertEquals("typed", a.findViewById<EditText>(FIELD).text.toString())
        assertEquals("child two", a.findViewById<EditText>(FIELD).hint)
        assertEquals(1, child(a).backStackEntryCount)
      }
      device.pressBack()
      assertNotNull(device.wait(Until.findObject(By.hint("child one")), 8_000))
      scenario.onActivity { a -> assertEquals(0, child(a).backStackEntryCount); assertFalse(a.isFinishing) }
    }
  }

  // ---- Focus, menus, action modes

  /** A dialog takes the window focus from its activity, which stays resumed, and gives it back with the focused view. */
  @Test
  fun aDialogTakesTheWindowFocusAndGivesItBack() {
    val events = Collections.synchronizedList(mutableListOf<String>())
    lateinit var field: EditText
    inOnCreate<SecondActivity> { a, _ ->
      field = EditText(a).apply { id = FIELD }
      a.setContentView(field)
    }
    ActivityScenario.launch(SecondActivity::class.java).use { scenario ->
      poll("the first focus") { field.hasWindowFocus() }
      lateinit var dialog: android.app.Dialog
      scenario.onActivity { a ->
        field.requestFocus()
        field.viewTreeObserver.addOnWindowFocusChangeListener { events += "activity $it" }
        dialog = android.app.AlertDialog.Builder(a).setMessage("Over the activity").setPositiveButton("OK", null).create()
        dialog.show()
        dialog.window!!.decorView.viewTreeObserver.addOnWindowFocusChangeListener { events += "dialog $it" }
      }
      awaitText("Over the activity")
      poll("the dialog's focus") { "dialog true" in events }
      onMain { assertFalse(field.hasWindowFocus()); assertTrue("its focused view stays", field.isFocused) }
      assertEquals(Lifecycle.State.RESUMED, scenario.state)
      awaitText("OK").click()
      poll("the activity's focus") { field.hasWindowFocus() }
      assertEquals(listOf("activity false", "activity true"), events.filter { it.startsWith("activity") })
      onMain { assertFalse(dialog.isShowing); assertSame(field, (field.context as Activity).window.decorView.findFocus()) }
    }
  }

  /**
   * An AppCompat action bar: an ifRoom item is a button on the bar, a never item is in the overflow, a click reaches
   * the provider, and invalidateMenu prepares the menu again.
   */
  @Test
  fun actionBarItemsShowClickAndPrepare() {
    val clicks = Collections.synchronizedList(mutableListOf<String>())
    var archived = false
    val provider = object : MenuProvider {
      override fun onCreateMenu(menu: Menu, inflater: MenuInflater) {
        menu.add(0, 1, 0, "Save").setShowAsAction(MenuItem.SHOW_AS_ACTION_ALWAYS)
        menu.add(0, 2, 1, "Archive").setShowAsAction(MenuItem.SHOW_AS_ACTION_NEVER)
        menu.addSubMenu(0, 3, 2, "Share").apply { item.setShowAsAction(MenuItem.SHOW_AS_ACTION_NEVER); add(0, 4, 0, "By mail") }
      }
      override fun onPrepareMenu(menu: Menu) {
        menu.findItem(2).title = if (archived) "Restore" else "Archive"
        menu.findItem(1).isVisible = !archived
      }
      override fun onMenuItemSelected(item: MenuItem): Boolean {
        clicks += item.title.toString()
        if (item.itemId == 2) archived = !archived
        return item.itemId != 3
      }
    }
    ActivityScenario.launch(AppCompatCheckActivity::class.java).use { scenario ->
      scenario.onActivity { it.supportActionBar!!.title = "Inbox"; it.addMenuProvider(provider) }
      val bar = awaitText("Inbox").visibleBounds
      val save = awaitText("Save")
      assertTrue("Save is on the bar, after the title", save.visibleCenter.x > bar.right && save.visibleCenter.y in bar.top..bar.bottom)
      save.click()
      assertFalse(device.hasObject(By.text("Archive")))
      device.findObject(By.desc("More options")).click()
      awaitText("Archive").click()
      poll("the click") { archived }
      scenario.onActivity { it.invalidateMenu() }
      assertTrue(device.wait(Until.gone(By.text(Pattern.compile("save", Pattern.CASE_INSENSITIVE))), 8_000))
      device.findObject(By.desc("More options")).click()
      awaitText("Restore")
      awaitText("Share").click()
      awaitText("By mail").click()
      poll("the submenu click") { clicks.size == 4 }
      assertEquals(listOf("Save", "Archive", "Share", "By mail"), clicks.toList())
    }
  }

  /** A framework ActionMode: its bar shows title and items over the content, and back ends it, not the activity. */
  @Test
  fun anActionModeShowsItsBarUntilBackEndsIt() {
    val events = Collections.synchronizedList(mutableListOf<String>())
    ActivityScenario.launch(AppCompatCheckActivity::class.java).use { scenario ->
      scenario.onActivity { a ->
        val mode = a.window.decorView.startActionMode(object : ActionMode.Callback {
          override fun onCreateActionMode(mode: ActionMode, menu: Menu): Boolean {
            events += "create"
            menu.add(0, 7, 0, "Mark").setShowAsAction(MenuItem.SHOW_AS_ACTION_ALWAYS)
            return true
          }
          override fun onPrepareActionMode(mode: ActionMode, menu: Menu): Boolean { events += "prepare"; return true }
          override fun onActionItemClicked(mode: ActionMode, item: MenuItem): Boolean {
            events += "click ${item.itemId}"
            mode.title = "2 selected"
            return true
          }
          override fun onDestroyActionMode(mode: ActionMode) { events += "destroy" }
        }, ActionMode.TYPE_PRIMARY)
        mode.title = "1 selected"
      }
      awaitText("1 selected")
      awaitText("Mark").click()
      awaitText("2 selected")
      device.pressBack()
      assertTrue(device.wait(Until.gone(By.text("2 selected")), 8_000))
      assertEquals(listOf("create", "prepare", "click 7", "destroy"), events.toList())
      assertEquals(Lifecycle.State.RESUMED, scenario.state)
    }
  }

  // ---- Back

  /**
   * Compose's PredictiveBackHandler follows the progress, the cancel and the commit of AndroidX's dispatcher. The test
   * sends the progress to that dispatcher itself: the platform's back gesture is not covered.
   */
  @Test
  fun aPredictiveBackHandlerFollowsTheAndroidXDispatchersProgress() {
    inOnCreate<ComponentActivity> { a, _ ->
      a.setContent {
        var state by remember { mutableStateOf("idle") }
        PredictiveBackHandler { progress ->
          try {
            progress.collect { state = "progress ${it.progress} edge ${it.swipeEdge}" }
            state = "committed"
          } catch (e: CancellationException) {
            state = "cancelled"
            throw e
          }
        }
        Column(Modifier.fillMaxSize().padding(top = 100.dp)) { Text(state) }
      }
    }
    ActivityScenario.launch(ComponentActivity::class.java).use { scenario ->
      awaitText("idle")
      fun event(progress: Float) = BackEventCompat(10f, 500f, progress, BackEventCompat.EDGE_LEFT)
      scenario.onActivity { it.onBackPressedDispatcher.dispatchOnBackStarted(event(0f)) }
      scenario.onActivity { it.onBackPressedDispatcher.dispatchOnBackProgressed(event(0.5f)) }
      awaitText("progress 0.5 edge 0")
      scenario.onActivity { it.onBackPressedDispatcher.dispatchOnBackCancelled() }
      awaitText("cancelled")
      device.pressBack()
      awaitText("committed")
      assertEquals(Lifecycle.State.RESUMED, scenario.state)
    }
  }
}

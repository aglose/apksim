package dev.apksim.composeapp

import android.app.Activity
import android.app.Application
import android.content.Context
import android.content.Intent
import android.os.Bundle
import androidx.test.runner.AndroidJUnitRunner

/** A runner between the suite's and AndroidJUnitRunner, as a company's common one: it has neither onCreate nor onStart. */
open class HarnessBaseRunner : AndroidJUnitRunner() {
  override fun newApplication(cl: ClassLoader, className: String, context: Context): Application =
    super.newApplication(
      cl, if (className == ComposeApp::class.java.name) HarnessTestApplication::class.java.name else className, context)
}

/**
 * The suite's instrumentation: an AndroidJUnitRunner that swaps in a test Application, as large suites do for a test
 * dependency graph, and only for the app's own Application class (the class name a device passes is the manifest's).
 * On a device the runner makes the Application; apksim asks this one's newApplication which class it wants
 * (RunnerApplication) and gives every test that. Its onCreate also adds a JUnit listener to the run's arguments before
 * AndroidJUnitRunner's, as report libraries' runners do (RunnerListenersTest). The tests get this very instance from
 * InstrumentationRegistry, with what it has kept and the methods it adds, as Patrol's do (RunnerInstanceTest).
 */
class HarnessRunner : HarnessBaseRunner() {
  /** Which of its methods were called on this instance. */
  val asked: MutableSet<String> = java.util.Collections.synchronizedSet(LinkedHashSet())

  /** The activities this instance made. */
  val made: MutableList<String> = java.util.concurrent.CopyOnWriteArrayList()

  /** The activities whose onCreate went through this instance. */
  val created: MutableList<Class<*>> = java.util.concurrent.CopyOnWriteArrayList()

  /** exit-check.py: the method that throws, as a runner may (the constructor has no arguments yet, so a property). */
  private var failIn = System.getProperty("harness.failRunner")

  init {
    runnersMade++
    failOnPurpose("constructor")
  }

  private fun failOnPurpose(method: String) = check(method != failIn) { "on purpose, in the runner's $method" }

  /** As a runner that knows the tests itself: a @Parameters method asks for them, after a cast. */
  fun listTests(): Array<Any> {
    asked += "listTests"
    return arrayOf("first", "second")
  }

  private lateinit var given: Bundle

  /** As a runner that prepares its own Application with its arguments: both are there on a device. */
  override fun callApplicationOnCreate(app: Application) {
    asked += "callApplicationOnCreate"
    (app as HarnessTestApplication).runnerArguments = given
    super.callApplicationOnCreate(app)
  }

  override fun onStart() {
    asked += "onStart"
    failOnPurpose("onStart")
    super.onStart()  // on a device the tests run in here, and it does not return
    asked += "after onStart"
  }

  /** As a runner that writes a report at the end: from the instrumentation's thread, with the app still there. */
  override fun finish(resultCode: Int, results: Bundle) {
    asked += "finish"
    failOnPurpose("finish")
    runOnMainSync { check((targetContext.applicationContext as HarnessTestApplication).runnerArguments === given) }
    waitForIdleSync()
    super.finish(resultCode, results)
  }

  /** A runner may make another activity than the one that was started, or hand it what it needs. */
  override fun newActivity(cl: ClassLoader, className: String, intent: Intent?): Activity {
    made += className
    return super.newActivity(cl, className, intent)
  }

  override fun callActivityOnCreate(activity: Activity, bundle: Bundle?) {
    created += activity.javaClass
    super.callActivityOnCreate(activity, bundle)
  }

  override fun onCreate(arguments: Bundle) {
    asked += "onCreate"
    given = arguments
    arguments.getString("failRunner")?.let { failIn = it }
    failOnPurpose("onCreate")
    arguments.getString("lateFilter")?.let { arguments.putString("filter", it) }  // exit-check.py
    onCreateTargetPackage = targetContext?.packageName  // set up before onCreate, as on a device
    onCreateRuns++
    if (arguments.getString("runnerState") != null) {
      onCreateApplication = targetContext.applicationContext
      targetContext.getSharedPreferences("harness_runner", Context.MODE_PRIVATE).edit().putString("set", "in onCreate").commit()
      targetContext.openFileOutput("harness_runner.txt", Context.MODE_PRIVATE).use { it.write("in onCreate".toByteArray()) }
    }
    val listeners = arguments.getString("listener")
    arguments.putString(
      "listener", listOfNotNull(listeners, RecordingListener::class.java.name).joinToString(","))
    super.onCreate(arguments)
  }

  override fun newApplication(cl: ClassLoader, className: String, context: Context): Application {
    asked += "newApplication"
    return super.newApplication(cl, className, context)
  }
}

/** How many HarnessRunners this process made: a device makes one (RunnerInstanceTest). */
@Volatile var runnersMade = 0

/** What HarnessRunner.onCreate saw (RunnerListenersTest). */
@Volatile var onCreateTargetPackage: String? = null

/** How often it ran, and with -e runnerState the application it kept (ClassFixtureArgumentsTest). */
@Volatile var onCreateRuns = 0
@Volatile var onCreateApplication: Context? = null

/** The test Application HarnessRunner asks for: the app's own, with a test's additions. */
class HarnessTestApplication : ComposeApp() {
  /** What HarnessRunner.callApplicationOnCreate gives each one. */
  var runnerArguments: Bundle? = null

  // Shapes AppCallbacksConformanceTest checks: a register method that forwards to super, a listener registered in
  // attachBaseContext, and one object every onCreate registers (on a device each runs once, on one Application).
  override fun registerActivityLifecycleCallbacks(callback: ActivityLifecycleCallbacks) =
    super.registerActivityLifecycleCallbacks(callback)

  override fun attachBaseContext(base: android.content.Context) {
    super.attachBaseContext(base)
    early += EarlyListener().also { registerActivityLifecycleCallbacks(it) }
  }

  /** Counts resumes. */
  open class EarlyListener : ActivityLifecycleCallbacks {
    val resumes = java.util.concurrent.atomic.AtomicInteger()
    override fun onActivityResumed(activity: android.app.Activity) { resumes.incrementAndGet() }
    override fun onActivityCreated(activity: android.app.Activity, state: Bundle?) {}
    override fun onActivityStarted(activity: android.app.Activity) {}
    override fun onActivityPaused(activity: android.app.Activity) {}
    override fun onActivityStopped(activity: android.app.Activity) {}
    override fun onActivitySaveInstanceState(activity: android.app.Activity, state: Bundle) {}
    override fun onActivityDestroyed(activity: android.app.Activity) {}
  }

  object EveryCreate : EarlyListener()

  override fun onCreate() {
    super.onCreate()
    created = true
    check(!java.lang.Boolean.getBoolean("harness.failOnCreate")) { "the harness's onCreate fails" }  // exit-check.py
    check(perApplication.isEmpty() || !java.lang.Boolean.getBoolean("harness.startsOnce")) { "the app has started before" }  // exit-check.py
    registerActivityLifecycleCallbacks(EveryCreate)
    // A per-Application ComponentCallbacks, new with each Application (AppCallbacksConformanceTest).
    perApplication += PerApplicationMemory().also { registerComponentCallbacks(it) }
    onNextCreate?.also { onNextCreate = null }?.invoke(this)
  }

  /** Counts trim-memory and configuration calls. */
  class PerApplicationMemory : android.content.ComponentCallbacks2 {
    @Volatile var trims = 0
    override fun onTrimMemory(level: Int) { trims++ }
    override fun onConfigurationChanged(newConfig: android.content.res.Configuration) {}
    @Deprecated("ComponentCallbacks") override fun onLowMemory() {}
  }

  companion object {
    @Volatile var created = false

    /** Run once at the next test's Application.onCreate (a test run's new Application per test; AppCallbacksConformanceTest). */
    @Volatile var onNextCreate: ((HarnessTestApplication) -> Unit)? = null

    /** Every EarlyListener attachBaseContext registered, oldest first. */
    val early = java.util.concurrent.CopyOnWriteArrayList<EarlyListener>()

    /** Every PerApplicationMemory, oldest first: one per Application this process made. */
    val perApplication = java.util.concurrent.CopyOnWriteArrayList<PerApplicationMemory>()
  }
}

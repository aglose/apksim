package dev.apksim.composeapp

import android.app.Application
import android.content.Intent
import android.net.Uri
import android.os.Build
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import androidx.test.uiautomator.UiDevice
import java.lang.ref.WeakReference
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assume.assumeTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith

/**
 * Whatever an activity does in a lifecycle callback, it gets each one once and in order, and is destroyed once (issue
 * 1845). What each case expects is from Android 16's source (android-16.0.0_r1): ActivityThread and TransactionExecutor
 * keep one record for each activity, which a relaunch goes on with, and start or resume nothing that has finished. The
 * order of one activity's callbacks is compared, and not that of two activities' stops, which is the system's.
 * On the default engine it needs --start-activities and `-e startActivities true`.
 */
@RunWith(AndroidJUnit4::class)
class LifecycleOrderTest {
  private val instrumentation = InstrumentationRegistry.getInstrumentation()
  private val shown = "create start postCreate resume postResume"
  private val gone = "pause stop destroy"
  private val back = "restart start resume postResume"

  @Before
  fun clean() {
    assumeTrue(InstrumentationRegistry.getArguments().getString("startActivities") == "true")
    OrderActivity.made.clear()
    OrderActivity.events.clear()
  }

  @After
  fun finishAll() {
    instrumentation.runOnMainSync { OrderActivity.made.values.forEach { if (!it.isDestroyed) it.finish() } }
    instrumentation.waitForIdleSync()
  }

  private fun notOnTheDefaultEngine() = assumeTrue(Build.FINGERPRINT != "robolectric")

  private fun start(steps: String) {
    val app = ApplicationProvider.getApplicationContext<Application>()
    app.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse("apksim://order?$steps"), app, OrderActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
  }

  private fun act(who: String, actions: String) = instrumentation.runOnMainSync { OrderActivity.made.getValue(who).act(actions) }

  /** Waits until the activities had these callbacks, and a moment for one too many. */
  private fun expect(vararg callbacks: Pair<String, String>) {
    val expected = callbacks.joinToString("\n") { (who, had) -> "$who: $had" }
    fun had(): String {
      var all = ""
      instrumentation.runOnMainSync { all = OrderActivity.events.groupBy({ it.first }, { it.second }).entries.joinToString("\n") { (who, had) -> "$who: ${had.joinToString(" ")}" } }
      return all
    }
    instrumentation.waitForIdleSync()
    for (i in 1..30) if (had() != expected) Thread.sleep(100)
    Thread.sleep(200)
    instrumentation.waitForIdleSync()
    assertEquals(expected, had())
  }

  /** What a splash screen does: the task starts again with the next activity, and the splash finishes. */
  @Test
  fun aSplashThatClearsItsTaskAndFinishesInOnResume() {
    start("order1.resume=clear,finish")
    expect("order1" to "$shown $gone", "next1" to shown)
  }

  @Test
  fun aSplashThatFinishesFirstAndThenClearsItsTask() {
    start("order1.resume=finish,clear")
    expect("order1" to "$shown $gone", "next1" to shown)
  }

  @Test
  fun aSplashThatClearsItsTaskInOnCreate() {
    start("order1.create=clear,affinity")
    expect("order1" to "create destroy", "next1" to shown)
  }

  @Test
  fun aSplashThatClearsItsTaskInOnStart() {
    start("order1.start=clear,finish")
    expect("order1" to "create start postCreate stop destroy", "next1" to shown)
  }

  /** A clear-top start to the activity below, and a finish. */
  @Test
  fun aFinishedActivityAboveTheOneThatComesBack() {
    start("order1.resume=next")
    expect("order1" to "$shown pause stop", "next1" to shown)
    act("next1", "up,finish")
    expect("order1" to "$shown pause stop restart start newIntent resume postResume", "next1" to "$shown $gone")
  }

  /** To the system the one that is made again is the same activity, so the finish of the old one is its finish. */
  @Test
  fun finishInOnPauseWhileItIsMadeAgain() = finishWhileMadeAgain("pause")

  @Test
  fun finishInOnStopWhileItIsMadeAgain() = finishWhileMadeAgain("stop")

  @Test
  fun finishInOnDestroyWhileItIsMadeAgain() = finishWhileMadeAgain("destroy")

  private fun finishWhileMadeAgain(at: String) {
    start("order1.resume=recreate&order1.$at=finish")
    expect("order1" to "$shown $gone*", "order2" to "$shown $gone")
  }

  /** As a callback that still has the old one does. */
  @Test
  fun finishOfTheOldOneAfterItWasMadeAgain() = finishOfTheOldOne("finish")

  @Test
  fun finishAffinityOfTheOldOneAfterItWasMadeAgain() = finishOfTheOldOne("affinity")

  @Test
  fun finishAndRemoveTaskOfTheOldOneAfterItWasMadeAgain() = finishOfTheOldOne("task")

  private fun finishOfTheOldOne(how: String) {
    start("order1.resume=recreate")
    expect("order1" to "$shown $gone*", "order2" to shown)
    act("order1", how)
    expect("order1" to "$shown $gone*", "order2" to "$shown $gone")
  }

  /** It ends those below the new one too, and leaves nothing to come back. */
  @Test
  fun finishAffinityOfTheOldOneEndsThoseBelow() {
    start("order1.resume=next&next1.resume=recreate")
    expect("order1" to "$shown pause stop", "next1" to "$shown $gone*", "next2" to shown)
    act("next1", "affinity")
    expect("order1" to "$shown pause stop destroy", "next1" to "$shown $gone*", "next2" to "$shown $gone")
  }

  @Test
  fun finishAffinityInOnStopWhileItIsMadeAgainEndsThoseBelow() = finishAffinityWhileMadeAgain("stop")

  @Test
  fun finishAffinityInOnDestroyWhileItIsMadeAgainEndsThoseBelow() = finishAffinityWhileMadeAgain("destroy")

  private fun finishAffinityWhileMadeAgain(at: String) {
    start("order1.resume=next&next1.resume=recreate&next1.$at=affinity")
    expect("order1" to "$shown pause stop destroy", "next1" to "$shown $gone*", "next2" to "$shown $gone")
  }

  /**
   * The new one goes up, and the parent below it gets the intent. Without CLEAR_TOP it also hears of a cancelled result for the
   * request 0, as [NavigateUpTest]'s calls do on a device; a test run on the default engine has none.
   */
  private val wentUp = "$shown pause stop restart start ${if (Build.FINGERPRINT == "robolectric") "" else "result "}newIntent resume postResume"

  @Test
  fun navigateUpToOfTheOldOneAfterItWasMadeAgain() {
    start("order1.resume=next&next1.resume=recreate")
    expect("order1" to "$shown pause stop", "next1" to "$shown $gone*", "next2" to shown)
    act("next1", "parent")
    expect("order1" to wentUp, "next1" to "$shown $gone*", "next2" to "$shown $gone")
  }

  @Test
  fun navigateUpToInOnStopWhileItIsMadeAgain() = navigateUpWhileMadeAgain("stop")

  @Test
  fun navigateUpToInOnDestroyWhileItIsMadeAgain() = navigateUpWhileMadeAgain("destroy")

  private fun navigateUpWhileMadeAgain(at: String) {
    start("order1.resume=next&next1.resume=recreate&next1.$at=parent")
    expect("order1" to wentUp, "next1" to "$shown $gone*", "next2" to "$shown $gone")
  }

  /** The new one is the root of the task, so those above it end with it. */
  @Test
  fun finishAndRemoveTaskOfTheOldRootEndsThoseAbove() {
    start("order1.resume=recreate&order2.resume=next")
    expect("order1" to "$shown $gone*", "order2" to "$shown pause stop", "next1" to shown)
    act("order1", "task")
    expect("order1" to "$shown $gone*", "order2" to "$shown pause stop destroy", "next1" to "$shown $gone")
  }

  /** The new one asked for the result. In a running app scripts/ci-smoke.sh checks it on the default engine. */
  @Test
  fun finishActivityOfTheOldOne() {
    notOnTheDefaultEngine()
    start("order1.resume=recreate&order2.resume=result")
    expect("order1" to "$shown $gone*", "order2" to "$shown pause stop", "next1" to shown)
    act("next1", "child")
    expect("order1" to "$shown $gone*", "order2" to "$shown pause stop restart start result resume postResume", "next1" to "$shown $gone")
  }

  /** What the old one starts is the new one's too: its finishActivity ends it, and the new one hears of the result. */
  @Test
  fun finishActivityOfWhatTheOldOneStarted() {
    notOnTheDefaultEngine()
    start("order1.resume=recreate")
    expect("order1" to "$shown $gone*", "order2" to shown)
    act("order1", "result")
    expect("order1" to "$shown $gone*", "order2" to "$shown pause stop", "next1" to shown)
    act("next1", "child")
    expect("order1" to "$shown $gone*", "order2" to "$shown pause stop restart start result resume postResume", "next1" to "$shown $gone")
  }

  /** An app that leaks the first one does not keep those made after it. */
  @Test
  fun anOldOneKeepsNoneMadeAfterIt() {
    start("order1.resume=recreate&order2.resume=recreate")
    expect("order1" to "$shown $gone*", "order2" to "$shown $gone*", "order3" to shown)
    val second = WeakReference(OrderActivity.made.remove("order2"))
    for (i in 1..50) {
      if (second.get() == null) break
      Runtime.getRuntime().gc()
      Thread.sleep(100)
    }
    assertNull(second.get())
  }

  /** The one below was to be made again when it comes back, and it does not. (The default engine makes it again at the rotation.) */
  @Test
  fun finishOfTheWholeTaskAfterARotation() {
    notOnTheDefaultEngine()
    start("order1.resume=next")
    expect("order1" to "$shown pause stop", "next1" to shown)
    val device = UiDevice.getInstance(instrumentation)
    try {
      device.setOrientationLeft()
      expect("order1" to "$shown pause stop", "next1" to "$shown $gone*", "next2" to shown)
      act("next2", "affinity")
      expect("order1" to "$shown pause stop destroy", "next1" to "$shown $gone*", "next2" to "$shown $gone")
    } finally {
      device.setOrientationNatural()
      device.unfreezeRotation()
    }
  }

  /**
   * The app is behind the home screen: an intent comes before onResume, and one that is covered at once is not resumed.
   * (moveTaskToBack does nothing on the default engine.)
   */
  @Test
  fun aNewIntentForAnAppBehindTheHomeScreen() {
    notOnTheDefaultEngine()
    start("order1.resume=home")
    expect("order1" to "$shown pause stop")
    act("order1", "again")
    expect("order1" to "$shown pause stop restart start newIntent resume postResume")
  }

  @Test
  fun aStartOverAnAppBehindTheHomeScreen() {
    notOnTheDefaultEngine()
    start("order1.resume=home")
    expect("order1" to "$shown pause stop")
    act("order1", "next")
    expect("order1" to "$shown pause stop", "next1" to shown)
  }

  @Test
  fun recreateAndThenFinish() {
    start("order1.resume=recreate,finish")
    expect("order1" to "$shown $gone*", "order2" to "$shown $gone")
  }

  /** One that was never started is not made again. */
  @Test
  fun recreateAndThenFinishInOnCreate() {
    start("order1.create=recreate,finish")
    expect("order1" to "create destroy")
  }

  @Test
  fun finishAndThenRecreate() {
    start("order1.resume=finish,recreate")
    expect("order1" to "$shown $gone")
  }

  /** A test run on the default engine only records a start for a result. In a running app scripts/ci-smoke.sh checks it there. */
  @Test
  fun finishInOnActivityResult() {
    notOnTheDefaultEngine()
    start("order1.resume=result&order1.result=finish")
    expect("order1" to "$shown pause stop", "next1" to shown)
    act("next1", "finish")
    expect("order1" to "$shown pause stop restart start result stop destroy", "next1" to "$shown $gone")
  }

  @Test
  fun finishInOnRestart() {
    start("order1.resume=next&order1.restart=finish")
    expect("order1" to "$shown pause stop", "next1" to shown)
    act("next1", "finish")
    expect("order1" to "$shown pause stop restart destroy", "next1" to "$shown $gone")
  }

  @Test
  fun finishInOnNewIntent() {
    start("order1.newIntent=finish")
    expect("order1" to shown)
    act("order1", "again")
    expect("order1" to "$shown pause newIntent stop destroy")
  }

  /** Every callback of its end asks for it again. */
  @Test
  fun finishInEachCallbackOfItsEnd() {
    start("order1.resume=next,finish&order1.pause=affinity&order1.stop=finish,clear&order1.destroy=affinity")
    expect("order1" to "$shown $gone", "next1" to "$shown $gone", "next2" to shown)
  }

  /** What ends several activities ([FinishTaskTest] has which): one that ends is not started again, and one that is left comes back once. */
  @Test
  fun finishAffinityEndsThoseBelow() {
    start("order1.resume=next&next1.resume=next")
    expect("order1" to "$shown pause stop", "next1" to "$shown pause stop", "next2" to shown)
    act("next2", "affinity")
    expect("order1" to "$shown pause stop destroy", "next1" to "$shown pause stop destroy", "next2" to "$shown $gone")
  }

  @Test
  fun finishAffinityStopsAtAnotherAffinity() {
    start("order1.resume=other&other1.resume=next")
    expect("order1" to "$shown pause stop", "other1" to "$shown pause stop", "next1" to shown)
    act("next1", "affinity")
    expect("order1" to "$shown pause stop", "other1" to "$shown pause stop $back", "next1" to "$shown $gone")
    act("other1", "affinity")
    expect("order1" to "$shown pause stop $back", "other1" to "$shown pause stop $back $gone", "next1" to "$shown $gone")
  }

  /** The system still has one that finishes in its task. */
  @Test
  fun finishAffinityAfterFinish() {
    start("order1.resume=next")
    expect("order1" to "$shown pause stop", "next1" to shown)
    act("next1", "finish,affinity")
    expect("order1" to "$shown pause stop destroy", "next1" to "$shown $gone")
  }

  /** What an app does when its user signs out. */
  @Test
  fun finishAffinityAfterAStart() {
    start("order1.resume=next")
    expect("order1" to "$shown pause stop", "next1" to shown)
    act("next1", "next,affinity")
    expect("order1" to "$shown pause stop destroy", "next1" to "$shown $gone", "next2" to shown)
  }

  /** Nobody hears of the result that one of those below has set. (A start for a result: see [finishInOnActivityResult].) */
  @Test
  fun finishAffinityCancelsTheResultOfOneBelow() {
    notOnTheDefaultEngine()
    start("order1.resume=otherResult&other1.resume=ok,other")
    expect("order1" to "$shown pause stop", "other1" to "$shown pause stop", "other2" to shown)
    act("other2", "affinity")
    expect("order1" to "$shown pause stop restart start result resume postResume", "other1" to "$shown pause stop destroy", "other2" to "$shown $gone")
  }

  /** One that ends too hears nothing of the result it asked for. */
  @Test
  fun finishAffinityTellsNoneThatEndsOfItsResult() {
    notOnTheDefaultEngine()
    start("order1.resume=other&other1.resume=otherResult")
    expect("order1" to "$shown pause stop", "other1" to "$shown pause stop", "other2" to shown)
    act("other2", "affinity")
    expect("order1" to "$shown pause stop $back", "other1" to "$shown pause stop destroy", "other2" to "$shown $gone")
  }

  @Test
  fun finishAndRemoveTaskOfTheRoot() {
    start("order1.resume=next")
    expect("order1" to "$shown pause stop", "next1" to shown)
    act("order1", "task")
    expect("order1" to "$shown pause stop destroy", "next1" to "$shown $gone")
  }

  @Test
  fun finishAndRemoveTaskOfAnother() {
    start("order1.resume=next")
    expect("order1" to "$shown pause stop", "next1" to shown)
    act("next1", "task")
    expect("order1" to "$shown pause stop $back", "next1" to "$shown $gone")
  }
}

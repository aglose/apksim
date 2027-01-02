package dev.apksim.composeapp

import android.animation.ValueAnimator
import android.content.Context
import android.graphics.Canvas
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.view.View
import android.view.ViewGroup
import android.widget.FrameLayout
import android.widget.TextView
import androidx.activity.ComponentActivity
import androidx.test.core.app.ActivityScenario
import androidx.test.espresso.Espresso.onView
import androidx.test.espresso.assertion.ViewAssertions.matches
import androidx.test.espresso.matcher.ViewMatchers.isDisplayed
import androidx.test.espresso.matcher.ViewMatchers.withText
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import org.hamcrest.Matchers.not
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Test
import org.junit.runner.RunWith
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicInteger
import kotlin.concurrent.thread

/**
 * Timed UI as on a device: a banner that closes itself after 5 s, shown while an animation runs, is still there when
 * the test checks it right away, and gone once 5 s have passed. On a device that is the clock; on apksim it needs
 * `--realtime-clock` (by default a test run skips idle time, and one Espresso check ran the whole animation's frames,
 * closing the banner first). So on apksim it runs only with `-e realtimeClock true`.
 */
@RunWith(AndroidJUnit4::class)
class RealTimeClockTest {
  private val onApksim = Build.FINGERPRINT == "robolectric"

  @Test
  fun aBannerThatClosesItselfAfter5sIsShownUntilThen() {
    assumeTrue(!onApksim || InstrumentationRegistry.getArguments().getString("realtimeClock") == "true")
    ActivityScenario.launch(MainActivity::class.java).use { scenario ->
      var shownAt = 0L
      scenario.onActivity { activity ->
        val banner = TextView(activity).apply { text = BANNER }
        (activity.window.decorView as ViewGroup).addView(banner)
        banner.postDelayed({ banner.visibility = View.GONE }, 5_000)
        ValueAnimator.ofFloat(0f, 1f).apply {
          duration = 6_000
          addUpdateListener { banner.alpha = 0.5f + 0.5f * it.animatedFraction }
          start()
        }
        shownAt = System.nanoTime()
      }
      onView(withText(BANNER)).check(matches(isDisplayed()))
      val checkedMs = (System.nanoTime() - shownAt) / 1_000_000
      assertTrue("the first check took $checkedMs ms", checkedMs < 4_000)
      val deadline = shownAt + 9_000_000_000L
      while (System.nanoTime() < deadline && bannerShown()) Thread.sleep(100)
      onView(withText(BANNER)).check(matches(not(isDisplayed())))
      val goneMs = (System.nanoTime() - shownAt) / 1_000_000
      assertTrue("the banner closed after $goneMs ms, not 5 s", goneMs >= 4_900)
    }
  }

  /** A timeout loop on the main thread that reads only elapsedRealtime: no animation, no looper, the clock still moves. */
  @Test
  fun elapsedRealtimeMovesWhileTheMainThreadPollsIt() {
    assumeTrue(!onApksim || InstrumentationRegistry.getArguments().getString("realtimeClock") == "true")
    val start = SystemClock.elapsedRealtime()
    val giveUp = System.nanoTime() + 5_000_000_000L  // real time: so a frozen clock fails the test instead of hanging it
    while (SystemClock.elapsedRealtime() - start < 300 && System.nanoTime() < giveUp) {
      // spin, as a polling loop that never sleeps or idles does
    }
    assertTrue("elapsedRealtime stood still for 5 s", SystemClock.elapsedRealtime() - start >= 300)
  }

  /** Two threads sleeping a second each take about a second, and each sees its own second pass. */
  @Test
  fun concurrentSleepsOverlap() {
    assumeTrue(!onApksim || InstrumentationRegistry.getArguments().getString("realtimeClock") == "true")
    val seen = LongArray(2)
    val startNanos = System.nanoTime()
    val sleepers = (0..1).map { i ->
      thread {
        val before = SystemClock.uptimeMillis()
        SystemClock.sleep(1_000)
        seen[i] = SystemClock.uptimeMillis() - before
      }
    }
    sleepers.forEach { it.join() }
    val tookMs = (System.nanoTime() - startNanos) / 1_000_000
    assertTrue("two 1 s sleeps took $tookMs ms", tookMs < 1_700)
    seen.forEachIndexed { i, ms -> assertTrue("sleeper $i saw $ms ms pass", ms >= 990) }
  }

  /** A time a worker reads and hands to the main thread is never ahead of what the main thread reads next. */
  @Test
  fun aWorkersTimeIsNeverAheadOfTheMainThreads() {
    assumeTrue(!onApksim || InstrumentationRegistry.getArguments().getString("realtimeClock") == "true")
    repeat(200) { i ->
      var worker = 0L
      var workerUptime = 0L
      thread {
        worker = SystemClock.elapsedRealtimeNanos()
        workerUptime = SystemClock.uptimeMillis()
      }.join()
      val main = SystemClock.elapsedRealtimeNanos()
      val mainUptime = SystemClock.uptimeMillis()
      assertTrue("round $i: the main thread read $main ns after a worker read $worker", main >= worker)
      assertTrue("round $i: the main thread read $mainUptime ms after a worker read $workerUptime", mainUptime >= workerUptime)
      Thread.sleep(1)
    }
  }

  /**
   * waitForIdleSync waits for slow layouts that ask for the next one as they end, as a launch's do on a busy machine: a
   * few slow frames in a row are no endless animation, whose frames an idle does not wait for.
   */
  @Test
  fun anIdleWaitsForAFewSlowFrames() {
    assumeTrue(!onApksim || InstrumentationRegistry.getArguments().getString("realtimeClock") == "true")
    ActivityScenario.launch(ComponentActivity::class.java).use { scenario ->
      lateinit var slow: SlowLayout
      scenario.onActivity { slow = SlowLayout(it, 60).also(it::setContentView) }
      InstrumentationRegistry.getInstrumentation().waitForIdleSync()
      scenario.onActivity {
        slow.layouts = 0
        slow.more = 6
        slow.requestLayout()
      }
      InstrumentationRegistry.getInstrumentation().waitForIdleSync()
      assertEquals("layouts when the idle ended", 7, slow.layouts)
    }
  }

  /** Nor are layouts with an idle after each: every one of those idles waits for its own. */
  @Test
  fun eachIdleWaitsForItsOwnLayout() {
    assumeTrue(!onApksim || InstrumentationRegistry.getArguments().getString("realtimeClock") == "true")
    ActivityScenario.launch(ComponentActivity::class.java).use { scenario ->
      lateinit var slow: SlowLayout
      scenario.onActivity { slow = SlowLayout(it, 25).also(it::setContentView) }
      repeat(30) { i ->
        var before = 0
        scenario.onActivity {
          before = slow.layouts
          slow.requestLayout()
        }
        InstrumentationRegistry.getInstrumentation().waitForIdleSync()
        assertTrue("round $i: the idle ended before the layout", slow.layouts > before)
      }
    }
  }

  /**
   * An animation that never ends does not hold an idle, with a long frame every so often too. On apksim only: a device's
   * waitForIdleSync goes on for as long as a view asks for its next frame while it draws.
   */
  @Test
  fun anIdleEndsDuringAnAnimationWithLongFrames() {
    assumeTrue(onApksim && InstrumentationRegistry.getArguments().getString("realtimeClock") == "true")
    ActivityScenario.launch(ComponentActivity::class.java).use { scenario ->
      lateinit var view: UnevenAnimation
      scenario.onActivity { view = UnevenAnimation(it).also(it::setContentView) }
      InstrumentationRegistry.getInstrumentation().waitForIdleSync()
      val frames = view.frames
      view.running = false
      assertTrue("the idle waited for all $frames frames", frames < UnevenAnimation.FRAMES)
    }
  }

  private class SlowLayout(context: Context, private val ms: Long) : View(context) {
    var layouts = 0
    /** How many more layouts to ask for, one as each ends. */
    var more = 0

    override fun onLayout(changed: Boolean, left: Int, top: Int, right: Int, bottom: Int) {
      spin(ms)
      layouts++
      if (more > 0) {
        more--
        post { requestLayout() }
      }
    }
  }

  private class UnevenAnimation(context: Context) : View(context) {
    var frames = 0
    var running = true

    override fun onDraw(canvas: Canvas) {
      if (!running || frames >= FRAMES) return
      spin(if (++frames % 3 == 0) 120 else 5)
      invalidate()
    }

    companion object {
      const val FRAMES = 80
    }
  }

  /**
   * An animation that has stopped no longer counts: after a wait on a latch, an idle waits for the layout the main
   * thread asked for just before the latch opened. On apksim only, as the first idle here ends during the animation.
   */
  @Test
  fun anIdleWaitsForALayoutAfterAnAnimationHasStopped() {
    assumeTrue(onApksim && InstrumentationRegistry.getArguments().getString("realtimeClock") == "true")
    ActivityScenario.launch(ComponentActivity::class.java).use { scenario ->
      lateinit var spinner: View
      lateinit var content: SlowLayout
      var spinning = false
      scenario.onActivity {
        spinner = object : View(it) {
          override fun onDraw(canvas: Canvas) {
            if (spinning) invalidate()
          }
        }
        content = SlowLayout(it, 0)
        it.setContentView(FrameLayout(it).apply { addView(spinner); addView(content) })
      }
      val main = Handler(Looper.getMainLooper())
      repeat(3) { i ->
        val loaded = CountDownLatch(1)
        var before = -1
        scenario.onActivity {
          spinning = true
          spinner.invalidate()
          main.postDelayed({ spinning = false }, 1_500)
          main.postDelayed({
            before = content.layouts
            content.requestLayout()
            loaded.countDown()
          }, 1_800)
        }
        InstrumentationRegistry.getInstrumentation().waitForIdleSync()
        assertTrue("round $i: loaded", loaded.await(10, TimeUnit.SECONDS))
        InstrumentationRegistry.getInstrumentation().waitForIdleSync()
        assertTrue("round $i: the idle ended before the layout", content.layouts > before)
      }
    }
  }

  /**
   * Launches while the main thread and a worker answer each other's messages, as a screen that loads in steps does: each
   * launch still waits for its first frame. An answer that arrived just as the looper looked at its queue once ended the
   * launch's idle before that frame, and the activity had no view root (issue 944). The answers' delay is swept, as the
   * moment that failed is a few microseconds long.
   */
  @Test
  fun aLaunchWaitsForItsFirstFrameWhileAWorkerAnswers() {
    assumeTrue(!onApksim || InstrumentationRegistry.getArguments().getString("realtimeClock") == "true")
    val main = Handler.createAsync(Looper.getMainLooper())
    repeat(150) { i ->
      val asked = AtomicInteger(1)
      val done = AtomicBoolean()
      val worker = thread {
        var answered = 0
        while (!done.get() && answered < 500) {  // long past the first frame; never an endless idle
          if (asked.get() == answered) {
            Thread.onSpinWait()
            continue
          }
          answered = asked.get()
          val until = System.nanoTime() + i * 2_000L
          while (System.nanoTime() < until) Thread.onSpinWait()
          main.post { asked.incrementAndGet() }
        }
      }
      try {
        ActivityScenario.launch(ComponentActivity::class.java).use { scenario ->
          scenario.onActivity { assertTrue("launch $i was laid out", it.window.decorView.isLaidOut) }
        }
      } finally {
        done.set(true)
        worker.join()
      }
    }
  }

  /**
   * An async main-thread post from a worker (as Dispatchers.Main's Handler.createAsync does) arriving while a
   * traversal's sync barrier is up must not stop the looper from waiting out the barrier's vsync.
   */
  @Test
  fun asyncPostsFromAWorkerDoNotBreakActivityLaunch() {
    assumeTrue(!onApksim || InstrumentationRegistry.getArguments().getString("realtimeClock") == "true")
    val asyncMain = Handler.createAsync(Looper.getMainLooper())
    val running = AtomicBoolean(true)
    val poster = thread {
      while (running.get()) {
        asyncMain.post {}
        java.util.concurrent.locks.LockSupport.parkNanos(50_000L)
      }
    }
    try {
      repeat(20) {
        ActivityScenario.launch(ComponentActivity::class.java).use { scenario ->
          scenario.onActivity { assertTrue(it.window.decorView.isAttachedToWindow) }
        }
      }
    } finally {
      running.set(false)
      poster.join()
    }
  }

  private fun bannerShown(): Boolean = try {
    onView(withText(BANNER)).check(matches(isDisplayed()))
    true
  } catch (e: AssertionError) {
    false
  }

  private companion object {
    const val BANNER = "Banner closes itself in 5 s"
  }
}

/** Keeps the thread busy, as slow app code does. */
private fun spin(ms: Long) {
  val until = System.nanoTime() + ms * 1_000_000
  while (System.nanoTime() < until) Thread.onSpinWait()
}

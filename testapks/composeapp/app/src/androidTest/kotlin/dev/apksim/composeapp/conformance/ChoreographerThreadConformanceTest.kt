package dev.apksim.composeapp.conformance

import android.os.Handler
import android.os.HandlerThread
import android.os.Looper
import android.view.Choreographer
import androidx.test.ext.junit.runners.AndroidJUnit4
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith

/**
 * Every thread with a Looper has a Choreographer of its own (`Choreographer.getInstance`), which runs its frame
 * callbacks there, one vsync after the other: games, maps and Google's Watch Face Format runtime animate from one. On
 * apksim the one next vsync of the process went to the main thread's, and any other thread's never had a frame where
 * frames come at vsyncs (running instances, `--realtime-clock`).
 */
@RunWith(AndroidJUnit4::class)
class ChoreographerThreadConformanceTest {
  /** Counts frames down on its thread, each asked for in the one before. */
  private class Frames(count: Int) : Choreographer.FrameCallback {
    val done = CountDownLatch(count)
    val times = CopyOnWriteArrayList<Long>()
    val threads = CopyOnWriteArrayList<Thread>()

    override fun doFrame(frameTimeNanos: Long) {
      times += frameTimeNanos
      threads.addIfAbsent(Thread.currentThread())
      done.countDown()
      if (done.count > 0) Choreographer.getInstance().postFrameCallback(this)
    }

    fun start(on: Looper) {
      Handler(on).post { Choreographer.getInstance().postFrameCallback(this) }
    }

    /** No time goes back. One may come twice, as on Android, when the thread was late: often if it is LATE on purpose. */
    fun check(on: Looper, late: Boolean = false) {
      assertTrue("${times.size} frames on ${on.thread.name}, ${done.count} to come", done.await(10, TimeUnit.SECONDS))
      assertEquals(listOf(on.thread), threads)
      assertTrue("frame times $times", times.zipWithNext().all { (a, b) -> a <= b } && (late || times.distinct().size > times.size / 2))
    }
  }

  private fun withThreads(count: Int, body: (List<Looper>) -> Unit) {
    val threads = List(count) { HandlerThread("frames-$it").apply { start() } }
    try {
      body(threads.map { it.looper })
    } finally {
      threads.forEach { it.quit() }
    }
  }

  /** With nothing on the main thread asking for a frame. */
  @Test
  fun aThreadsChoreographerHasFrameAfterFrame() = withThreads(1) { (looper) ->
    Frames(20).run {
      start(looper)
      check(looper)
    }
  }

  /** One thread's frames do not take another's, nor the main thread's. */
  @Test
  fun threadsAndTheMainThreadHaveTheirFramesSideBySide() = withThreads(2) { loopers ->
    val all = (loopers + Looper.getMainLooper()).associateWith { Frames(40) }
    all.forEach { (looper, frames) -> frames.start(looper) }
    all.forEach { (looper, frames) -> frames.check(looper) }
  }

  /** A thread that is busy over some vsyncs goes on having frames, also when it asks while a vsync is on its way to others. */
  @Test
  fun aThreadThatRunsLateKeepsHavingFrames() = withThreads(1) { (looper) ->
    val main = Frames(1000)
    main.start(Looper.getMainLooper())
    val late = Frames(60)
    val handler = Handler(looper)
    // Busy over the vsync the next frame is for, and for some time around the one after it.
    val busy = object : Runnable {
      override fun run() {
        Thread.sleep(late.done.count % 20)
        if (late.done.count > 0) handler.post(this)
      }
    }
    handler.post(busy)
    late.start(looper)
    try {
      late.check(looper, late = true)
    } finally {
      Handler(Looper.getMainLooper()).post { Choreographer.getInstance().removeFrameCallback(main) }
    }
  }

  /** A Choreographer whose thread is gone takes no vsync from the others. */
  @Test
  fun aThreadThatEndsWithAFrameAskedForLeavesTheOthersTheirs() {
    withThreads(1) { (looper) -> Frames(1000).start(looper) }
    withThreads(1) { (looper) ->
      Frames(20).run {
        start(looper)
        check(looper)
      }
    }
  }
}

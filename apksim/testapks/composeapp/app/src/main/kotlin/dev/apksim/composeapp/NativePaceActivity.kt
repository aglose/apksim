package dev.apksim.composeapp

import android.animation.ValueAnimator
import android.app.Activity
import android.graphics.Color
import android.hardware.display.DisplayManager
import android.os.Bundle
import android.os.Handler
import android.os.HandlerThread
import android.os.Looper
import android.view.Choreographer
import android.view.Display
import android.view.MotionEvent
import android.view.View
import android.widget.LinearLayout
import android.widget.TextView

/**
 * `apksim://nativepace`: how native code on the main thread is paced while the screen animates, as a Flutter engine is.
 * First 20 frame callbacks of an AChoreographer on a thread native code made (the main thread waits for them); then 100 writes to a pipe on the main thread's ALooper from another thread, and how long until each callback ran;
 * then 20 of the main thread's AChoreographer; then the animation stops. The label has the numbers, and
 * the display's refresh rate. scripts/native-pace-check.py reads it.
 *
 * `?crash`: 20 frames of the main thread's AChoreographer while every other frame of Java's throws, for a launch that
 * goes on after a crash (-Dapksim.crashes=log).
 *
 * `?touch`: the upper half asks for its touches unbuffered with each MOVE, as a FlutterView does; the lower half says
 * whether a request was left from an earlier gesture when its own DOWN came. A device forgets it before each event.
 */
class NativePaceActivity : Activity() {
  private val handler = Handler(Looper.getMainLooper())
  private lateinit var label: TextView
  private var said = ""

  override fun onCreate(savedInstanceState: Bundle?) {
    super.onCreate(savedInstanceState)
    label = TextView(this).apply { textSize = 16f; setPadding(40, 200, 40, 40) }
    if (intent.data?.query == "touch") return setContentView(touched())
    setContentView(label)
    if (intent.data?.query == "crash") return throwing()
    val animator = ValueAnimator.ofInt(0, 255).apply {
      duration = 500
      repeatCount = ValueAnimator.INFINITE
      repeatMode = ValueAnimator.REVERSE
      addUpdateListener { label.setBackgroundColor(Color.rgb(255, 255, it.animatedValue as Int)) }
      start()
    }
    handler.postDelayed({  // when the launch is over
      run("choreographerThread", "choreographerReport", "native thread") {
        run("looperLatencyStart", "looperLatency", "fd callback") {
          run("choreographerStart", "choreographerReport", "choreographer") {
            javaThread {
              said += "\nchecked ${LoaderFixture.check("choreographerResult")}"
              animator.cancel()
              val display = getSystemService(DisplayManager::class.java).getDisplay(Display.DEFAULT_DISPLAY)
              label.text = "$said\ndisplay ${display.refreshRate.toInt()} Hz"
            }
          }
        }
      }
    }, 1500)
  }

  /** How far apart the frames of Java's Choreographer on a thread of its own come. */
  private fun javaThread(next: () -> Unit) {
    val thread = HandlerThread("frames").apply { start() }
    val times = ArrayList<Long>()
    val frames = object : Choreographer.FrameCallback {
      override fun doFrame(time: Long) {
        times += System.nanoTime()
        if (times.size < 60) return Choreographer.getInstance().postFrameCallback(this)
        thread.quit()
        handler.post {
          said += "\njava thread median interval ${times.zipWithNext { a, b -> b - a }.sorted()[times.size / 2] / 1000} us"
          next()
        }
      }
    }
    Handler(thread.looper).post { Choreographer.getInstance().postFrameCallback(frames) }
  }

  private fun throwing() {
    val frames = object : Choreographer.FrameCallback {
      var n = 0
      override fun doFrame(time: Long) {
        Choreographer.getInstance().postFrameCallback(this)
        if (n++ % 2 == 0) throw IllegalStateException("nativepace: a frame that throws")
      }
    }
    handler.postDelayed({
      // Asked for first, so that both are for the same vsync.
      run("choreographerStart", "choreographerReport", "choreographer") {
        Choreographer.getInstance().removeFrameCallback(frames)
        label.text = "$said\nchecked ${LoaderFixture.check("choreographerResult")}"
      }
      Choreographer.getInstance().postFrameCallback(frames)
    }, 1500)
  }

  private fun touched() = LinearLayout(this).apply {
    orientation = LinearLayout.VERTICAL
    val half = LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT, 0, 1f)
    addView(View(context).apply {
      setOnTouchListener { v, e ->
        if (e.actionMasked == MotionEvent.ACTION_MOVE) v.requestUnbufferedDispatch(e)
        true
      }
    }, half)
    label.text = "not touched"
    label.setOnTouchListener { v, e ->
      if (e.actionMasked == MotionEvent.ACTION_DOWN) label.text = "asked before: ${unbufferedAsked(v)}"
      true
    }
    addView(label, half)
  }

  /** What ViewRootImpl reads after it has dispatched a touch; not for an app to see on a device. */
  private fun unbufferedAsked(view: View): Any? = runCatching {
    val attach = View::class.java.getDeclaredField("mAttachInfo").apply { isAccessible = true }.get(view)!!
    attach.javaClass.getDeclaredField("mUnbufferedDispatchRequested").apply { isAccessible = true }.get(attach)
  }.getOrElse { it }

  /** Starts a check on this thread, asks for its result until it has one, and goes on to [next]. */
  private fun run(start: String, result: String, name: String, next: () -> Unit) {
    val started = LoaderFixture.check(start)
    val poll = object : Runnable {
      override fun run() {
        val r = if (started == "ok") LoaderFixture.check(result) else started
        if (r.startsWith("waiting")) return Unit.also { handler.postDelayed(this, 100) }
        said += "\n$name $r"
        next()
      }
    }
    handler.post(poll)
  }

  override fun onDestroy() {
    handler.removeCallbacksAndMessages(null)
    LoaderFixture.check("choreographerStop")
    super.onDestroy()
  }
}

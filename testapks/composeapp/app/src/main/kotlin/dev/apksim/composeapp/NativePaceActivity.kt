package dev.apksim.composeapp

import android.animation.ValueAnimator
import android.app.Activity
import android.graphics.Color
import android.hardware.display.DisplayManager
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.view.Display
import android.widget.TextView

/**
 * `apksim://nativepace`: how native code on the main thread is paced while the screen animates, as a Flutter engine is.
 * First 20 frame callbacks of an AChoreographer on a thread native code made (the main thread waits for them); then 100 writes to a pipe on the main thread's ALooper from another thread, and how long until each callback ran;
 * then 20 of the main thread's AChoreographer; then the animation stops. The label has the numbers, and
 * the display's refresh rate. scripts/native-pace-check.py reads it.
 */
class NativePaceActivity : Activity() {
  private val handler = Handler(Looper.getMainLooper())
  private lateinit var label: TextView
  private var said = ""

  override fun onCreate(savedInstanceState: Bundle?) {
    super.onCreate(savedInstanceState)
    label = TextView(this).apply { textSize = 16f; setPadding(40, 200, 40, 40) }
    setContentView(label)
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
            said += "\nchecked ${LoaderFixture.check("choreographerResult")}"
            animator.cancel()
            val display = getSystemService(DisplayManager::class.java).getDisplay(Display.DEFAULT_DISPLAY)
            label.text = "$said\ndisplay ${display.refreshRate.toInt()} Hz"
          }
        }
      }
    }, 1500)
  }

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

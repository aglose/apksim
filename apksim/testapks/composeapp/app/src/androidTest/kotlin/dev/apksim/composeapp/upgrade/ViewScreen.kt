package dev.apksim.composeapp.upgrade

import android.app.Activity
import android.content.Context
import android.graphics.PointF
import android.os.SystemClock
import android.view.InputDevice
import android.view.KeyCharacterMap
import android.view.KeyEvent
import android.view.MotionEvent
import android.view.View
import android.view.ViewGroup
import android.widget.FrameLayout
import androidx.activity.ComponentActivity
import androidx.test.core.app.ActivityScenario
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.Assert.assertTrue

/** An activity showing one view made in code, below the system bars, and input sent to its window. */
internal class ViewScreen(touchMode: Boolean = true) : AutoCloseable {
  val instrumentation = InstrumentationRegistry.getInstrumentation().also { it.setInTouchMode(touchMode) }
  private val scenario = ActivityScenario.launch(ComponentActivity::class.java)

  private lateinit var root: View

  /** Runs on the main thread; a failure there is thrown here instead of ending the process. */
  fun <T> onMain(block: () -> T): T {
    var result: Result<T>? = null
    instrumentation.runOnMainSync { result = runCatching(block) }
    return result!!.getOrThrow()
  }

  /** Shows the built view and returns once it is laid out in a focused window. */
  fun <V : View> show(width: Int = MATCH, height: Int = MATCH, build: (Context) -> V): V {
    var made: Result<V>? = null
    scenario.onActivity { activity: Activity ->
      made = runCatching {
        build(activity).also { view ->
          activity.setContentView(FrameLayout(activity).apply {
            fitsSystemWindows = true
            addView(view, FrameLayout.LayoutParams(width, height))
          })
          // Each event as it was sent: a device otherwise moves a finger to where it expects it at the next frame.
          view.requestUnbufferedDispatch(InputDevice.SOURCE_CLASS_POINTER)
        }
      }
    }
    val view = made!!.getOrThrow()
    root = onMain { view.rootView }
    until("the view is laid out in a focused window") { settled(view) && view.hasWindowFocus() }
    return view
  }

  /** Changes views and returns once the new layout is in place. */
  fun change(view: View, block: () -> Unit) {
    onMain(block)
    until("the change is laid out") { settled(view) }
  }

  private fun settled(view: View) = view.isLaidOut && !view.rootView.isLayoutRequested

  /** Waits at most [seconds] for a condition read on the main thread. */
  fun until(what: String, seconds: Long = 10, condition: () -> Boolean) {
    val end = SystemClock.uptimeMillis() + seconds * 1_000
    while (!onMain(condition)) {
      if (SystemClock.uptimeMillis() > end) throw AssertionError("not within $seconds s: $what")
      SystemClock.sleep(10)
      instrumentation.waitForIdleSync()
    }
  }

  /** Lets [ms] go by, for what must not have happened by then. */
  fun pass(ms: Int) {
    val end = SystemClock.uptimeMillis() + ms
    until("$ms ms pass", 30) { SystemClock.uptimeMillis() >= end }
    instrumentation.waitForIdleSync()
  }

  /** A point inside [view] in screen coordinates. */
  fun at(view: View, x: Float, y: Float): PointF = onMain {
    val origin = IntArray(2).also { view.getLocationOnScreen(it) }
    PointF(origin[0] + x, origin[1] + y)
  }

  fun center(view: View): PointF = at(view, view.width / 2f, view.height / 2f)

  fun tap(point: PointF) = Touch(this).run { down(point); up(20) }

  /**
   * Keys go to the window's views and not through the input method, which on a device may type them itself.
   * Presses a key, with Shift or Ctrl held down around it when [holding] names one.
   */
  fun key(code: Int, holding: Int = 0) {
    val now = SystemClock.uptimeMillis()
    val meta = when (holding) {
      KeyEvent.KEYCODE_SHIFT_LEFT -> KeyEvent.META_SHIFT_ON or KeyEvent.META_SHIFT_LEFT_ON
      KeyEvent.KEYCODE_CTRL_LEFT -> KeyEvent.META_CTRL_ON or KeyEvent.META_CTRL_LEFT_ON
      else -> 0
    }
    val down = KeyEvent.ACTION_DOWN
    val up = KeyEvent.ACTION_UP
    val presses = if (holding == 0) listOf(down to code, up to code)
      else listOf(down to holding, down to code, up to code, up to holding)
    for ((action, key) in presses) {
      send(KeyEvent(now, now, action, key, 0, if (action == up && key == holding) 0 else meta, KeyCharacterMap.VIRTUAL_KEYBOARD, 0, 0, InputDevice.SOURCE_KEYBOARD))
    }
    instrumentation.waitForIdleSync()
  }

  /** Types on a hardware keyboard. */
  fun type(text: String) {
    val events = KeyCharacterMap.load(KeyCharacterMap.VIRTUAL_KEYBOARD).getEvents(text.toCharArray())
    for (e in events) send(KeyEvent.changeTimeRepeat(e, SystemClock.uptimeMillis(), 0))
    instrumentation.waitForIdleSync()
  }

  private fun send(event: KeyEvent) = onMain { root.dispatchKeyEvent(event) }

  fun inject(event: MotionEvent) =
    assertTrue("injected: $event", instrumentation.uiAutomation.injectInputEvent(event, true))

  /** A mouse event at the window's root, as the window itself hands it on. */
  fun mouse(action: Int, point: PointF, vscroll: Float = 0f, hscroll: Float = 0f) {
    val now = SystemClock.uptimeMillis()
    val coords = MotionEvent.PointerCoords().apply {
      x = point.x
      y = point.y
      setAxisValue(MotionEvent.AXIS_VSCROLL, vscroll)
      setAxisValue(MotionEvent.AXIS_HSCROLL, hscroll)
    }
    val properties = MotionEvent.PointerProperties().apply { id = 0; toolType = MotionEvent.TOOL_TYPE_MOUSE }
    val event = MotionEvent.obtain(now, now, action, 1, arrayOf(properties), arrayOf(coords), 0, 0, 1f, 1f, 0, 0,
        InputDevice.SOURCE_MOUSE, 0)
    onMain {
      val origin = IntArray(2).also { root.getLocationOnScreen(it) }
      event.offsetLocation(-origin[0].toFloat(), -origin[1].toFloat())
      root.dispatchGenericMotionEvent(event)
    }
    event.recycle()
    instrumentation.waitForIdleSync()
  }

  override fun close() {
    // Touch mode is the whole device's.
    instrumentation.setInTouchMode(true)
    scenario.close()
  }

  companion object {
    const val MATCH = ViewGroup.LayoutParams.MATCH_PARENT
    const val WRAP = ViewGroup.LayoutParams.WRAP_CONTENT
  }
}

/** One gesture. Each event's time is [ms] after the one before it, whatever the injection takes. */
internal class Touch(private val screen: ViewScreen) {
  val downTime = SystemClock.uptimeMillis()
  private var time = downTime
  private val fingers = sortedMapOf<Int, PointF>()

  fun down(point: PointF, finger: Int = 0, ms: Int = 0) {
    fingers[finger] = PointF(point.x, point.y)
    send(if (fingers.size == 1) MotionEvent.ACTION_DOWN else indexed(MotionEvent.ACTION_POINTER_DOWN, finger), ms)
  }

  fun move(vararg points: PointF, ms: Int = 10) {
    points.forEachIndexed { i, p -> fingers[i] = PointF(p.x, p.y) }
    send(MotionEvent.ACTION_MOVE, ms)
  }

  fun moveBy(dx: Float, dy: Float, ms: Int = 10) = fingers.getValue(0).let { move(PointF(it.x + dx, it.y + dy), ms = ms) }

  fun up(ms: Int = 10, finger: Int = fingers.firstKey()) {
    send(if (fingers.size == 1) MotionEvent.ACTION_UP else indexed(MotionEvent.ACTION_POINTER_UP, finger), ms)
    fingers.remove(finger)
  }

  private fun indexed(action: Int, finger: Int) =
    action or (fingers.keys.indexOf(finger) shl MotionEvent.ACTION_POINTER_INDEX_SHIFT)

  private fun send(action: Int, ms: Int) {
    time += ms
    val properties = fingers.keys.map {
      MotionEvent.PointerProperties().apply { id = it; toolType = MotionEvent.TOOL_TYPE_FINGER }
    }
    val coords = fingers.values.map {
      MotionEvent.PointerCoords().apply { x = it.x; y = it.y; pressure = 1f; size = 1f }
    }
    val event = MotionEvent.obtain(downTime, time, action, fingers.size, properties.toTypedArray(), coords.toTypedArray(),
        0, 0, 1f, 1f, 0, 0, InputDevice.SOURCE_TOUCHSCREEN, 0)
    screen.inject(event)
    event.recycle()
  }
}

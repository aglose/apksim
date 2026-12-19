package dev.apksim.composeapp.upgrade

import android.content.Context
import android.graphics.Color
import android.graphics.Point
import android.graphics.Rect
import android.os.SystemClock
import android.view.InputDevice
import android.view.MotionEvent
import android.view.View
import android.view.ViewGroup
import android.view.WindowInsets
import android.widget.FrameLayout
import android.widget.TextView
import androidx.activity.ComponentActivity
import androidx.test.core.app.ActivityScenario
import androidx.test.platform.app.InstrumentationRegistry
import androidx.test.uiautomator.By
import androidx.test.uiautomator.UiDevice
import androidx.test.uiautomator.Until
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue

/** What the window tests share: an activity whose content fills its window, screen geometry, and taps by position. */
internal object WindowsTestSupport {
  val instrumentation = InstrumentationRegistry.getInstrumentation()!!
  val device: UiDevice = UiDevice.getInstance(instrumentation)

  /** The activity's window: [content] fills it, edge to edge, and [focus] is each window focus change it was told. */
  class Screen(val scenario: ActivityScenario<ComponentActivity>, val activity: ComponentActivity, val content: FrameLayout) {
    val focus = mutableListOf<Boolean>()

    /** Where a window that keeps clear of the system bars may go, on the screen. */
    val safe: Rect
      get() = main {
        val bars = content.rootWindowInsets.getInsets(WindowInsets.Type.systemBars())
        onScreen(activity.window.decorView).apply { left += bars.left; top += bars.top; right -= bars.right; bottom -= bars.bottom }
      }

    /** Puts [view] at [x], [y] of the safe area (from its right or bottom edge when negative) and waits for its layout. */
    fun <T : View> place(view: T, x: Int, y: Int, width: Int, height: Int): T {
      val safe = safe
      main {
        val origin = onScreen(content)
        content.addView(view, FrameLayout.LayoutParams(width, height).apply {
          leftMargin = (if (x < 0) safe.right + x - width + 1 else safe.left + x) - origin.left
          topMargin = (if (y < 0) safe.bottom + y - height + 1 else safe.top + y) - origin.top
        })
      }
      eventually("laid out", true) { view.isLaidOut && !view.isLayoutRequested }
      return view
    }
  }

  fun withScreen(test: Screen.() -> Unit) {
    ActivityScenario.launch(ComponentActivity::class.java).use { scenario ->
      lateinit var screen: Screen
      scenario.onActivity {
        val content = FrameLayout(it).apply { setBackgroundColor(Color.WHITE) }
        it.setContentView(content)
        screen = Screen(scenario, it, content)
      }
      eventually("the activity has the focus", true) { screen.content.hasWindowFocus() && screen.content.isLaidOut }
      main { screen.content.viewTreeObserver.addOnWindowFocusChangeListener { f -> screen.focus += f } }
      screen.test()
    }
  }

  fun <T> main(block: () -> T): T {
    var result: Result<T>? = null
    instrumentation.runOnMainSync { result = runCatching(block) }
    return result!!.getOrThrow()
  }

  /** Waits up to 5 s for [read], on the main thread, to give [expected], then asserts it. */
  fun <T> eventually(message: String, expected: T, read: () -> T) {
    val end = System.nanoTime() + 5_000_000_000
    var actual = main(read)
    while (actual != expected && System.nanoTime() < end) {
      Thread.sleep(20)
      actual = main(read)
    }
    assertEquals(message, expected, actual)
  }

  /** Waits until [view]'s window is up where the window manager (and so input) has it, found by [text] in it. */
  fun awaitText(text: String) = assertTrue("\"$text\" is shown", device.wait(Until.hasObject(By.text(text)), 5_000))

  /** Waits up to 5 s for a screenshot to have [expected]'s colour at each of its points, then asserts it. */
  fun awaitPixels(message: String, expected: Map<Point, Int>) {
    fun read() = instrumentation.uiAutomation.takeScreenshot().let { shot ->
      expected.mapValues { (p, _) -> shot.getPixel(p.x, p.y) }.also { shot.recycle() }
    }
    fun named(pixels: Map<Point, Int>) = pixels.map { (p, color) -> "${p.x},${p.y} ${Integer.toHexString(color)}" }
    val end = System.nanoTime() + 5_000_000_000
    var got = read()
    while (got != expected && System.nanoTime() < end) {
      Thread.sleep(50)
      got = read()
    }
    assertEquals(message, named(expected), named(got))
  }

  /** [view]'s bounds on the screen, not clipped. */
  fun onScreen(view: View): Rect {
    val at = IntArray(2)
    view.getLocationOnScreen(at)
    return Rect(at[0], at[1], at[0] + view.width, at[1] + view.height)
  }

  fun centre(view: View): Point = main { onScreen(view).let { Point(it.centerX(), it.centerY()) } }

  fun tap(view: View) = centre(view).let { tap(it.x, it.y) }

  /** A finger tap at a screen position, through the input dispatcher, which picks the window. */
  fun tap(x: Int, y: Int) {
    val down = SystemClock.uptimeMillis()
    for (action in intArrayOf(MotionEvent.ACTION_DOWN, MotionEvent.ACTION_UP)) {
      val e = MotionEvent.obtain(down, SystemClock.uptimeMillis(), action, x.toFloat(), y.toFloat(), 0)
      e.source = InputDevice.SOURCE_TOUCHSCREEN
      assertTrue("injected", instrumentation.uiAutomation.injectInputEvent(e, true))
      e.recycle()
      SystemClock.sleep(30)
    }
    instrumentation.waitForIdleSync()
  }

  /** A solid label that counts its clicks, adding [name] to [log]. */
  fun button(context: Context, name: String, log: MutableList<String>, color: Int = Color.CYAN) = label(context, name, color).apply {
    setOnClickListener { log += name }
  }

  fun label(context: Context, text: String, color: Int = Color.YELLOW) = TextView(context).apply {
    this.text = text
    setBackgroundColor(color)
    setTextColor(Color.BLACK)
    layoutParams = ViewGroup.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT)
  }
}

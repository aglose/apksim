package dev.apksim.composeapp.upgrade

import android.graphics.PointF
import android.graphics.Rect
import android.os.SystemClock
import android.text.Editable
import android.text.InputFilter
import android.text.InputType
import android.text.TextWatcher
import android.view.GestureDetector
import android.view.HapticFeedbackConstants
import android.view.InputDevice
import android.view.KeyCharacterMap
import android.view.KeyEvent
import android.view.MotionEvent
import android.view.ScaleGestureDetector
import android.view.TouchDelegate
import android.view.View
import android.view.ViewConfiguration
import android.view.inputmethod.BaseInputConnection
import android.view.inputmethod.EditorInfo
import android.widget.Button
import android.widget.EditText
import android.widget.FrameLayout
import android.widget.HorizontalScrollView
import android.widget.LinearLayout
import android.widget.ScrollView
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.uiautomator.UiDevice
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith

/** Touch, mouse, keyboard and IME input to classic Views: what each view is told, and what it does with it. */
@RunWith(AndroidJUnit4::class)
class InputUpgradeTest {
  private lateinit var screen: ViewScreen
  private val log = mutableListOf<String>()

  @Before
  fun open() {
    screen = ViewScreen()
  }

  @After
  fun close() {
    screen.close()
  }

  private fun taken(): List<String> = screen.onMain { log.toList().also { log.clear() } }

  /** DOWN, POINTER_UP...: the action without its pointer's index. */
  private fun name(e: MotionEvent) = MotionEvent.actionToString(e.actionMasked).removePrefix("ACTION_").substringBefore('(')

  private fun configuration(view: View) = ViewConfiguration.get(view.context)

  /** A view that hands its touches to a GestureDetector, which logs all but onShowPress. */
  private fun gestures(): View = screen.show { c ->
    val detector = GestureDetector(c, object : GestureDetector.SimpleOnGestureListener() {
      override fun onDown(e: MotionEvent) = true.also { log += "down" }
      override fun onSingleTapUp(e: MotionEvent) = true.also { log += "tap up" }
      override fun onSingleTapConfirmed(e: MotionEvent) = true.also { log += "single tap" }
      override fun onDoubleTap(e: MotionEvent) = true.also { log += "double tap" }
      override fun onLongPress(e: MotionEvent) { log += "long press" }
      override fun onScroll(e1: MotionEvent?, e2: MotionEvent, dx: Float, dy: Float) =
        true.also { log += "scroll ${dx.toInt()},${dy.toInt()}" }
    })
    View(c).apply { setOnTouchListener { _, e -> detector.onTouchEvent(e); true } }
  }

  /** A finger may wander as far as the touch slop and still tap; a pixel more and it scrolls by the whole distance. */
  @Test
  fun aMoveWithinTheSlopIsATapAndOneBeyondItAScroll() {
    val view = gestures()
    val slop = configuration(view).scaledTouchSlop
    val start = screen.center(view)
    Touch(screen).run { down(start); moveBy(slop.toFloat(), 0f); up() }
    assertEquals(listOf("down", "tap up"), taken())
    screen.until("the tap is confirmed as a single one") { log.isNotEmpty() }
    assertEquals(listOf("single tap"), taken())

    // Held still before the lift, so that it is no fling.
    Touch(screen).run { down(start); moveBy(slop + 1f, 0f); moveBy(0f, 0f, 100); up(100) }
    screen.pass(ViewConfiguration.getDoubleTapTimeout() + 100)
    assertEquals(listOf("down", "scroll ${-(slop + 1)},0"), taken())
  }

  /** Two quick taps are a double tap only within the double tap slop; further apart they are two taps. */
  @Test
  fun twoTapsAreADoubleTapOnlyWhenNearEachOther() {
    val view = gestures()
    val start = screen.center(view)
    val near = PointF(start.x + configuration(view).scaledDoubleTapSlop - 1, start.y)
    val far = PointF(start.x, start.y + configuration(view).scaledDoubleTapSlop + 1)
    fun twice(second: PointF): List<String> {
      val first = Touch(screen).apply { down(start); up(20) }
      Touch(screen).run { down(second, ms = (first.downTime + 120 - downTime).toInt()); up(20) }
      screen.pass(ViewConfiguration.getDoubleTapTimeout() + 100)
      return taken()
    }
    assertEquals(listOf("down", "tap up", "double tap", "down"), twice(near))
    assertEquals(listOf("down", "tap up", "down", "tap up", "single tap"), twice(far))
  }

  /**
   * A long click that is handled gives the long press haptic once and takes the click with it; one left unhandled gives
   * neither, and the lift still clicks. A lift before the long press timeout is a click alone.
   */
  @Test
  fun aHandledLongPressBuzzesAndIsNoClick() {
    var handle = true
    var pressedAt = 0L
    val view = screen.show { c ->
      object : View(c) {
        override fun performHapticFeedback(constant: Int): Boolean {
          log += if (constant == HapticFeedbackConstants.LONG_PRESS) "buzz" else "haptic $constant"
          return super.performHapticFeedback(constant)
        }
      }.apply {
        setOnLongClickListener { pressedAt = SystemClock.uptimeMillis(); log += "long click"; handle }
        setOnClickListener { log += "click" }
      }
    }
    for (expected in listOf(listOf("long click", "buzz"), listOf("long click", "click"))) {
      val touch = Touch(screen).apply { down(screen.center(view)) }
      screen.until("the long press") { log.isNotEmpty() }
      val held = screen.onMain { pressedAt } - touch.downTime
      val timeout = ViewConfiguration.getLongPressTimeout()
      assertTrue("long press after $held ms, not $timeout", held in timeout until timeout + 1_000)
      touch.up(held.toInt() + 10)
      screen.pass(50)
      assertEquals("handled: $handle", expected, taken())
      handle = false
    }
    for (ms in listOf(20, ViewConfiguration.getLongPressTimeout() / 2)) {
      val touch = Touch(screen).apply { down(screen.center(view)) }
      screen.until("$ms ms pass") { SystemClock.uptimeMillis() >= touch.downTime + ms }
      touch.up(ms)
      screen.pass(ViewConfiguration.getLongPressTimeout() + 100)
      assertEquals("a tap of $ms ms", listOf("click"), taken())
    }
  }

  /**
   * A detector shows a press after the tap timeout and a long press after the long press timeout; a button that could
   * still be scrolled away looks pressed after the tap timeout too.
   */
  @Test
  fun pressesShowAfterTheTimeoutsTheApiTells() {
    val times = mutableMapOf<String, Long>()
    fun mark(what: String) { times.getOrPut(what) { SystemClock.uptimeMillis() } }
    fun assertAfter(what: String, timeout: Int, touch: Touch) {
      val after = screen.onMain { times.getValue(what) } - touch.downTime
      assertTrue("$what after $after ms, not $timeout", after in timeout until timeout + 1_000)
    }
    val view = screen.show { c ->
      val detector = GestureDetector(c, object : GestureDetector.SimpleOnGestureListener() {
        override fun onDown(e: MotionEvent) = true
        override fun onShowPress(e: MotionEvent) = mark("show press")
        override fun onLongPress(e: MotionEvent) = mark("long press")
      })
      View(c).apply { setOnTouchListener { _, e -> detector.onTouchEvent(e); true } }
    }
    var touch = Touch(screen).apply { down(screen.center(view)) }
    screen.until("the long press") { "long press" in times }
    touch.up(ViewConfiguration.getLongPressTimeout() + 100)
    assertAfter("show press", ViewConfiguration.getTapTimeout(), touch)
    assertAfter("long press", ViewConfiguration.getLongPressTimeout(), touch)

    lateinit var button: View
    screen.show { c ->
      button = object : View(c) {
        override fun drawableStateChanged() {
          super.drawableStateChanged()
          if (isPressed) mark("pressed state")
        }
      }.apply { minimumHeight = 5_000; isClickable = true }
      ScrollView(c).apply { addView(button) }
    }
    touch = Touch(screen).apply { down(screen.at(button, 100f, 100f)) }
    screen.until("the button looks pressed") { button.isPressed }
    touch.up(ViewConfiguration.getTapTimeout() + 50)
    assertAfter("pressed state", ViewConfiguration.getTapTimeout(), touch)
    screen.until("the button is let go") { !button.isPressed }
  }

  /** A finger moving 10 px right and 20 px up every 10 ms flings at 1,000 and -2,000 px/s. */
  @Test
  fun aFlingHasTheFingersSpeed() {
    val flings = mutableListOf<PointF>()
    val view = screen.show { c ->
      val detector = GestureDetector(c, object : GestureDetector.SimpleOnGestureListener() {
        override fun onFling(e1: MotionEvent?, e2: MotionEvent, vx: Float, vy: Float) = true.also { flings += PointF(vx, vy) }
      })
      View(c).apply { setOnTouchListener { _, e -> detector.onTouchEvent(e); true } }
    }
    Touch(screen).run { down(screen.center(view)); repeat(15) { moveBy(10f, -20f) }; up(1) }
    Touch(screen).run { down(screen.center(view)); repeat(15) { moveBy(10f, -20f) }; moveBy(0f, 0f, 200); up(200) }
    // A finger that is still sends no move, so only the time of its lift tells.
    Touch(screen).run { down(screen.center(view)); repeat(15) { moveBy(10f, -20f) }; up(150) }
    screen.onMain {
      assertEquals("flings, the other drags held still before their lift: $flings", 1, flings.size)
      assertEquals(1_000f, flings[0].x, 100f)
      assertEquals(-2_000f, flings[0].y, 200f)
    }
  }

  /** A pinch's scale factors multiply up to the span's growth since it began, about a point that stays in the middle. */
  @Test
  fun aPinchScalesByTheGrowthOfItsSpan() {
    var beginSpan = 0f
    var product = 1f
    val focus = mutableListOf<PointF>()
    val view = screen.show { c ->
      val detector = ScaleGestureDetector(c, object : ScaleGestureDetector.SimpleOnScaleGestureListener() {
        override fun onScaleBegin(d: ScaleGestureDetector) = true.also { beginSpan = d.currentSpan; log += "begin" }
        override fun onScale(d: ScaleGestureDetector) = true.also { product *= d.scaleFactor; focus += PointF(d.focusX, d.focusY) }
        override fun onScaleEnd(d: ScaleGestureDetector) { log += "end" }
      })
      View(c).apply { setOnTouchListener { _, e -> detector.onTouchEvent(e); true } }
    }
    val middle = screen.center(view)
    val first = configuration(view).scaledMinimumScalingSpan + 20f
    val last = first + 600f
    fun ends(span: Float) = arrayOf(PointF(middle.x, middle.y - span / 2), PointF(middle.x, middle.y + span / 2))
    Touch(screen).run {
      down(ends(first)[0])
      down(ends(first)[1], finger = 1, ms = 10)
      for (span in 1..20) move(*ends(first + span * 30f))
      move(*ends(last), ms = 50)
      up(finger = 1)
      up()
    }
    screen.onMain {
      assertEquals(listOf("begin", "end"), log)
      val slop = 2 * configuration(view).scaledTouchSlop
      assertTrue("began at $beginSpan from $first", beginSpan > first + slop && beginSpan <= first + slop + 60)
      assertEquals(last / beginSpan, product, 0.01f)
      for (p in focus) {
        assertEquals(view.width / 2f, p.x, 1f)
        assertEquals(view.height / 2f, p.y, 1f)
      }
    }
  }

  /** Two fingers on two siblings are two gestures of one finger each, unless their parent does not split touches. */
  @Test
  fun twoFingersOnTwoViewsAreTwoGestures() {
    lateinit var left: View
    lateinit var right: View
    val row = screen.show { c ->
      fun pad(name: String) = View(c).apply {
        setOnTouchListener { _, e ->
          val i = e.actionIndex
          if (e.actionMasked != MotionEvent.ACTION_MOVE) {
            log += "$name ${name(e)} ${e.pointerCount} at ${e.getX(i).toInt()},${e.getY(i).toInt()}"
          }
          true
        }
      }
      left = pad("left")
      right = pad("right")
      LinearLayout(c).apply { for (v in listOf(left, right)) addView(v, LinearLayout.LayoutParams(0, ViewScreen.MATCH, 1f)) }
    }
    fun bothFingers(): List<String> {
      Touch(screen).run {
        down(screen.at(left, 50f, 60f))
        down(screen.at(right, 70f, 80f), finger = 1, ms = 10)
        up(finger = 0)
        up(finger = 1)
      }
      return taken()
    }
    assertEquals(listOf("left DOWN 1 at 50,60", "right DOWN 1 at 70,80", "left UP 1 at 50,60",
        "right UP 1 at 70,80"), bothFingers())
    screen.onMain { row.isMotionEventSplittingEnabled = false }
    val across = left.width + 70
    assertEquals(listOf("left DOWN 1 at 50,60", "left POINTER_DOWN 2 at $across,80",
        "left POINTER_UP 2 at 50,60", "left UP 1 at $across,80"), bothFingers())
  }

  /**
   * Each of two fingers on two siblings has the event's times, its place in the view and its history, in a parent that is
   * not at the window's corner too.
   */
  @Test
  fun aFingerOnEachOfTwoViewsKeepsItsTimesPlaceAndHistory() {
    lateinit var left: View
    lateinit var right: View
    lateinit var row: LinearLayout
    screen.show { c ->
      fun pad(name: String) = View(c).apply {
        setOnTouchListener { _, e ->
          if (e.actionMasked == MotionEvent.ACTION_MOVE) {
            val before = (0 until e.historySize).map { "${e.getHistoricalEventTime(it) - e.downTime}:${e.getHistoricalY(it).toInt()}" }
            log += "$name $before ${e.eventTime - e.downTime}:${e.y.toInt()}"
          }
          true
        }
      }
      left = pad("left")
      right = pad("right")
      row = LinearLayout(c).apply { for (v in listOf(left, right)) addView(v, LinearLayout.LayoutParams(0, ViewScreen.MATCH, 1f)) }
      FrameLayout(c).apply {
        addView(row, FrameLayout.LayoutParams(ViewScreen.MATCH, ViewScreen.MATCH).apply { setMargins(30, 40, 0, 0) })
      }
    }
    screen.onMain {
      val parent = row.parent as View
      val start = SystemClock.uptimeMillis()
      fun fingers(y1: Float, y2: Float, count: Int) = Array(count) { i ->
        MotionEvent.PointerCoords().apply { x = 30f + if (i == 0) 50f else left.width + 70f; y = 40f + if (i == 0) y1 else y2 }
      }
      fun event(action: Int, ms: Int, y1: Float, y2: Float, count: Int = 2) = MotionEvent.obtain(start, start + ms, action, count,
          Array(count) { MotionEvent.PointerProperties().apply { id = it; toolType = MotionEvent.TOOL_TYPE_FINGER } },
          fingers(y1, y2, count), 0, 0, 1f, 1f, 0, 0, InputDevice.SOURCE_TOUCHSCREEN, 0)
      parent.dispatchTouchEvent(event(MotionEvent.ACTION_DOWN, 0, 60f, 0f, count = 1))
      parent.dispatchTouchEvent(event(MotionEvent.ACTION_POINTER_DOWN or (1 shl MotionEvent.ACTION_POINTER_INDEX_SHIFT), 10, 60f, 80f))
      log.clear()  // the first finger's part of the second's down is a move
      parent.dispatchTouchEvent(event(MotionEvent.ACTION_MOVE, 20, 61f, 82f).apply {
        addBatch(start + 28, fingers(63f, 86f, 2), 0)
        addBatch(start + 36, fingers(65f, 90f, 2), 0)
      })
      parent.dispatchTouchEvent(event(MotionEvent.ACTION_CANCEL, 40, 65f, 90f))
    }
    assertEquals(listOf("left [20:61, 28:63] 36:65", "right [20:82, 28:86] 36:90"), taken().sorted())
  }

  /**
   * A ScrollView takes a drag from its child once it passes the slop: the child is cancelled and the content follows the
   * finger from there. A child that asks it not to keeps every event, and nothing scrolls.
   */
  @Test
  fun aChildCanKeepItsDragFromTheScrollView() {
    var keep = false
    lateinit var child: View
    val scroll = screen.show { c ->
      child = View(c).apply {
        minimumHeight = 8_000
        setOnTouchListener { v, e ->
          log += name(e)
          if (e.actionMasked == MotionEvent.ACTION_DOWN && keep) v.parent.requestDisallowInterceptTouchEvent(true)
          true
        }
      }
      ScrollView(c).apply { addView(child) }
    }
    val start = screen.center(scroll)
    fun dragUp(): List<String> {
      Touch(screen).run { down(start); repeat(5) { moveBy(0f, -40f) }; moveBy(0f, 0f, 200); up(200) }
      screen.pass(100)
      return taken()
    }
    assertEquals(listOf("DOWN", "CANCEL"), dragUp())
    assertEquals("the first 40 px move starts the drag, four more scroll", 160, screen.onMain { scroll.scrollY })
    keep = true
    val kept = dragUp()
    assertEquals(listOf("DOWN", "MOVE", "UP"), kept.distinct())
    assertEquals(160, screen.onMain { scroll.scrollY })
  }

  /** A TouchDelegate gives a small button the taps around it, and leaves those further out to the parent. */
  @Test
  fun aTouchDelegateWidensAButton() {
    lateinit var button: View
    screen.show { c ->
      button = View(c).apply { setOnClickListener { log += "button" } }
      FrameLayout(c).apply {
        setOnClickListener { log += "parent" }
        addView(button, FrameLayout.LayoutParams(40, 40).apply { leftMargin = 300; topMargin = 300 })
        touchDelegate = TouchDelegate(Rect(200, 200, 440, 440), button)
      }
    }
    for (x in listOf(20f, -90f, -120f)) {
      screen.tap(screen.at(button, x, 20f))
      screen.pass(50)
    }
    assertEquals(listOf("button", "button", "parent"), taken())
  }

  /**
   * A mouse hovers a button from where it comes in to where it leaves, which is no touch and no click. The events are
   * given to the window's root view, and the button fills the window: apksim on Android 16 gives a mouse event to the
   * view at the window's origin, wherever the pointer is.
   */
  @Test
  fun aMouseHoversAButtonWhileItIsInside() {
    val button = screen.show { c ->
      Button(c).apply {
        setOnHoverListener { _, e -> log += "${name(e)} at ${e.x.toInt()},${e.y.toInt()}"; false }
        setOnTouchListener { _, e -> log += "touch ${name(e)}"; false }
        setOnClickListener { log += "click" }
      }
    }
    val hovered = listOf(MotionEvent.ACTION_HOVER_ENTER, MotionEvent.ACTION_HOVER_MOVE, MotionEvent.ACTION_HOVER_EXIT).mapIndexed { i, action ->
      screen.mouse(action, screen.at(button, 100f + 50 * i, 200f))
      screen.onMain { button.isHovered }
    }
    assertEquals(listOf(true, true, false), hovered)
    assertEquals(listOf("HOVER_ENTER at 100,200", "HOVER_MOVE at 150,200", "HOVER_EXIT at 200,200"), taken())
  }

  /**
   * Each notch of the wheel scrolls by the configured factor, and no further than the content goes. As with the hover,
   * the events start at the root view and the scrolling view fills the window.
   */
  @Test
  fun theMouseWheelScrollsByItsFactor() {
    val down = screen.show { c -> ScrollView(c).apply { addView(View(c).apply { minimumHeight = 5_000 }) } }
    fun wheel(v: View, vscroll: Float, hscroll: Float): Int {
      screen.mouse(MotionEvent.ACTION_SCROLL, screen.center(v), vscroll, hscroll)
      return screen.onMain { v.scrollX + v.scrollY }
    }
    val vertical = configuration(down).scaledVerticalScrollFactor
    assertEquals(2 * vertical, wheel(down, -2f, 0f).toFloat(), 1f)
    assertEquals(vertical, wheel(down, 1f, 0f).toFloat(), 1f)
    assertEquals("the top", 0, wheel(down, 50f, 0f))
    assertEquals("the bottom", 5_000 - down.height, wheel(down, -100f, 0f))
    val across = screen.show { c -> HorizontalScrollView(c).apply { addView(View(c).apply { minimumWidth = 5_000 }) } }
    assertEquals(2 * configuration(across).scaledHorizontalScrollFactor, wheel(across, 0f, 2f).toFloat(), 1f)
    assertEquals("no up or down", 2 * configuration(across).scaledHorizontalScrollFactor, wheel(across, -2f, 0f).toFloat(), 1f)
  }

  /**
   * Without touch mode the focus goes on in reading order, or to the nearest view one way, or to the one named. The views
   * are asked; Tab and arrow keys do not move the focus in apksim's test runs on Android 16.
   */
  @Test
  fun theFocusMovesInOrderAndByDirection() {
    screen.close()
    screen = ViewScreen(touchMode = false)
    val buttons = mutableListOf<Button>()
    screen.show { c ->
      LinearLayout(c).apply {
        orientation = LinearLayout.VERTICAL
        for (pair in listOf("A", "B", "C", "D").chunked(2)) addView(LinearLayout(c).apply {
          for (name in pair) addView(Button(c).apply {
            text = name
            id = View.generateViewId()
            setOnFocusChangeListener { _, gained -> log += if (gained) "+$name" else "-$name" }
            setOnClickListener { log += "clicked $name" }
            buttons += this
          }, LinearLayout.LayoutParams(0, ViewScreen.WRAP, 1f))
        })
      }
    }
    val (a, b, c, d) = buttons
    screen.onMain {
      assertFalse("touch mode", a.isInTouchMode)
      assertTrue(a.requestFocus())
      log.clear()
      assertEquals(listOf(b, c, d), listOf(a, b, c).map { it.focusSearch(View.FOCUS_FORWARD) })
      assertEquals(listOf(a, b, c), listOf(b, c, d).map { it.focusSearch(View.FOCUS_BACKWARD) })
      assertEquals(listOf(b, c), listOf(View.FOCUS_RIGHT, View.FOCUS_DOWN).map { a.focusSearch(it) })
      assertEquals(listOf(c, b), listOf(View.FOCUS_LEFT, View.FOCUS_UP).map { d.focusSearch(it) })
      b.visibility = View.INVISIBLE
      assertEquals("past a hidden view", c, a.focusSearch(View.FOCUS_FORWARD))
      b.visibility = View.VISIBLE
      a.nextFocusDownId = d.id
      assertEquals("down, with a next focus named", d, a.focusSearch(View.FOCUS_DOWN))
      assertTrue(d.requestFocus(View.FOCUS_DOWN))
    }
    assertEquals(listOf("-A", "+D"), taken())
    for (key in listOf(KeyEvent.KEYCODE_ENTER, KeyEvent.KEYCODE_DPAD_CENTER, KeyEvent.KEYCODE_SPACE)) {
      screen.key(key)
      screen.until("the click of key $key") { log.isNotEmpty() }
      assertEquals(listOf("clicked D"), taken())
    }
    screen.onMain { d.isEnabled = false }
    assertEquals("a disabled view gives its focus up", "-D", taken().first())
  }

  private fun field(configure: EditText.() -> Unit = {}): EditText = screen.show(height = ViewScreen.WRAP) { c ->
    EditText(c).apply { showSoftInputOnFocus = false; configure() }
  }.also { f -> screen.onMain { assertTrue("focused", f.requestFocus()) } }

  private fun EditText.state() = screen.onMain { "$text [$selectionStart,$selectionEnd]" }

  /**
   * A field's own key handling: letters go in at the caret, and Home, End, both deletes and arrows with Ctrl or Shift
   * work. The keys are given to the window's root view, past the window's shortcuts and focus keys.
   */
  @Test
  fun aKeyboardEditsAField() {
    val field = field { isSingleLine = true }
    val ctrl = KeyEvent.KEYCODE_CTRL_LEFT
    val shift = KeyEvent.KEYCODE_SHIFT_LEFT
    screen.type("hello World 42")
    assertEquals("hello World 42 [14,14]", field.state())
    screen.key(KeyEvent.KEYCODE_MOVE_HOME)
    screen.key(KeyEvent.KEYCODE_FORWARD_DEL)
    screen.type("J")
    assertEquals("Jello World 42 [1,1]", field.state())
    screen.key(KeyEvent.KEYCODE_DPAD_RIGHT, ctrl)
    assertEquals("Jello World 42 [5,5]", field.state())
    screen.key(KeyEvent.KEYCODE_MOVE_END)
    screen.key(KeyEvent.KEYCODE_DPAD_LEFT, shift)
    screen.key(KeyEvent.KEYCODE_DPAD_LEFT, shift)
    assertEquals("Jello World 42 [14,12]", field.state())
    screen.type("7")
    assertEquals("Jello World 7 [13,13]", field.state())
    screen.key(KeyEvent.KEYCODE_MOVE_HOME, shift)
    assertEquals("Jello World 7 [13,0]", field.state())
    screen.key(KeyEvent.KEYCODE_DEL)
    assertEquals(" [0,0]", field.state())
  }

  /** A key pressed on the device comes in through the window and reaches the focused view, down and up. */
  @Test
  fun aPressedKeyReachesTheFocusedView() {
    screen.close()
    screen = ViewScreen(touchMode = false)
    lateinit var second: View
    screen.show { c ->
      fun target(name: String) = View(c).apply {
        isFocusable = true
        setOnKeyListener { _, code, e -> log += "$name ${KeyEvent.keyCodeToString(code)} ${e.action}"; true }
      }
      second = target("second")
      LinearLayout(c).apply { for (v in listOf(target("first"), second)) addView(v, LinearLayout.LayoutParams(0, ViewScreen.MATCH, 1f)) }
    }
    screen.onMain { assertTrue(second.requestFocus()) }
    val device = UiDevice.getInstance(screen.instrumentation)
    for (key in listOf(KeyEvent.KEYCODE_F, KeyEvent.KEYCODE_ENTER)) {
      assertTrue("pressed", device.pressKeyCode(key))
      screen.until("the key's down and up") { log.size >= 2 }
      val name = KeyEvent.keyCodeToString(key)
      assertEquals(listOf("second $name ${KeyEvent.ACTION_DOWN}", "second $name ${KeyEvent.ACTION_UP}"), taken())
    }
  }

  /** A key code's name both ways; a code without one answers its number. */
  @Test
  fun aKeyCodeHasItsName() {
    assertEquals(listOf("KEYCODE_0", "KEYCODE_B", "KEYCODE_ENTER", "KEYCODE_NUMPAD_ADD", "9999"),
        listOf(KeyEvent.KEYCODE_0, KeyEvent.KEYCODE_B, KeyEvent.KEYCODE_ENTER, KeyEvent.KEYCODE_NUMPAD_ADD, 9999).map(KeyEvent::keyCodeToString))
    assertEquals(KeyEvent.KEYCODE_B, KeyEvent.keyCodeFromString("KEYCODE_B"))
  }

  /** The number pad's symbols type themselves and its digits only with Num Lock; every question about a key agrees. */
  @Test
  fun theNumberPadTypes() {
    val keys = KeyCharacterMap.load(KeyCharacterMap.VIRTUAL_KEYBOARD)
    val symbols = listOf(KeyEvent.KEYCODE_NUMPAD_ADD, KeyEvent.KEYCODE_NUMPAD_SUBTRACT, KeyEvent.KEYCODE_NUMPAD_MULTIPLY,
        KeyEvent.KEYCODE_NUMPAD_DIVIDE, KeyEvent.KEYCODE_NUMPAD_COMMA, KeyEvent.KEYCODE_NUMPAD_LEFT_PAREN, KeyEvent.KEYCODE_NUMPAD_RIGHT_PAREN)
    val digits = (KeyEvent.KEYCODE_NUMPAD_0..KeyEvent.KEYCODE_NUMPAD_9) + KeyEvent.KEYCODE_NUMPAD_DOT
    fun of(codes: List<Int>, what: (Int) -> Char) = codes.joinToString("") { what(it).takeIf { c -> c.code != 0 }?.toString() ?: "none" }
    assertEquals("+-*/,()", of(symbols) { keys.get(it, 0).toChar() })
    assertEquals("0123456789.", of(digits) { keys.get(it, KeyEvent.META_NUM_LOCK_ON).toChar() })
    assertEquals(List(11) { 0 }, digits.map { keys.get(it, 0) })
    // Android's key map has nothing for these keys with Alt, and a modifier it has nothing for types nothing.
    assertEquals(List(18) { 0 }, (symbols + digits).map { keys.get(it, KeyEvent.META_ALT_ON or KeyEvent.META_NUM_LOCK_ON) })
    assertEquals("+-*/,()0123456789.", of(symbols + digits) { keys.getDisplayLabel(it) })
    assertEquals("+-*/,()0123456789.", of(symbols + digits) { keys.getNumber(it) })
    assertTrue((symbols + digits + KeyEvent.KEYCODE_NUMPAD_EQUALS).all { keys.isPrintingKey(it) })
    val equals = KeyEvent.KEYCODE_NUMPAD_EQUALS
    assertEquals(listOf('='.code, '='.code, 0), listOf(keys.get(equals, 0), keys.getDisplayLabel(equals).code, keys.getNumber(equals).code))
    val enter = KeyEvent.KEYCODE_NUMPAD_ENTER
    assertEquals(listOf('\n'.code, '\n'.code, 0), listOf(keys.get(enter, 0), keys.getDisplayLabel(enter).code, keys.getNumber(enter).code))
    assertFalse(keys.isPrintingKey(enter))
    // What a number or phone field asks: the key's digit, Num Lock or not.
    fun match(code: Int, chars: String) = keys.getMatch(code, chars.toCharArray()).code
    assertEquals(listOf('7'.code, 0, '+'.code), listOf(match(KeyEvent.KEYCODE_NUMPAD_7, "0123456789"),
        match(KeyEvent.KEYCODE_NUMPAD_ADD, "0123456789"), match(KeyEvent.KEYCODE_NUMPAD_ADD, "0123456789+")))
  }

  /** Caps Lock turns the case of letters around, with Shift too, and leaves the other keys alone. */
  @Test
  fun capsLockIsForLetters() {
    val keys = KeyCharacterMap.load(KeyCharacterMap.VIRTUAL_KEYBOARD)
    val of = listOf(KeyEvent.KEYCODE_A, KeyEvent.KEYCODE_Z, KeyEvent.KEYCODE_1, KeyEvent.KEYCODE_MINUS)
    fun typed(meta: Int) = of.map { keys.get(it, meta).toChar() }.joinToString("")
    assertEquals(listOf("az1-", "AZ!_", "AZ1-", "az!_"), listOf(0, KeyEvent.META_SHIFT_ON, KeyEvent.META_CAPS_LOCK_ON,
        KeyEvent.META_CAPS_LOCK_ON or KeyEvent.META_SHIFT_ON).map(::typed))
  }

  /** Backspace takes an emoji of several code points as the one character it looks like. */
  @Test
  fun backspaceTakesAWholeEmoji() {
    val family = "\uD83D\uDC68\u200D\uD83D\uDC69\u200D\uD83D\uDC67"
    val flag = "\uD83C\uDDEB\uD83C\uDDF7"
    val thumb = "\uD83D\uDC4D\uD83C\uDFFD"
    val field = field { setText("a${family}b$flag$thumb"); setSelection(length()) }
    val left = List(5) { screen.key(KeyEvent.KEYCODE_DEL); screen.onMain { field.text.toString() } }
    assertEquals(listOf("a${family}b$flag", "a${family}b", "a$family", "a", ""), left)
  }

  /** Filters see typed and set text alike, in their order, and a number field takes digits only. */
  @Test
  fun filtersAndInputTypesDecideWhatGoesIn() {
    val field = field {
      val noSpaces = InputFilter { source, start, end, _, _, _ -> source.subSequence(start, end).toString().replace(' ', '_') }
      filters = arrayOf(noSpaces, InputFilter.AllCaps(), InputFilter.LengthFilter(5))
    }
    screen.type("a bcdef")
    assertEquals("A_BCD [5,5]", field.state())
    screen.onMain { field.setText("x yzxyz") }
    assertEquals("X_YZX [0,0]", field.state())
    screen.onMain { field.filters = emptyArray(); field.inputType = InputType.TYPE_CLASS_NUMBER; field.setText("") }
    screen.type("1a2-.b3")
    assertEquals("123 [3,3]", field.state())
    screen.onMain {
      field.inputType = InputType.TYPE_CLASS_NUMBER or InputType.TYPE_NUMBER_FLAG_SIGNED or InputType.TYPE_NUMBER_FLAG_DECIMAL
      field.setText("")
    }
    screen.type("-1.5.2")
    assertEquals("-1.52 [5,5]", field.state())
  }

  /** The keyboard's Next goes to the next field and Done to the listener, which gets a hardware Enter's down and up too. */
  @Test
  fun imeActionsMoveOnOrReachTheListener() {
    lateinit var first: EditText
    lateinit var second: EditText
    screen.show { c ->
      fun line(action: Int, hinted: String) = EditText(c).apply {
        showSoftInputOnFocus = false
        isSingleLine = true
        imeOptions = action
        hint = hinted
      }
      first = line(EditorInfo.IME_ACTION_NEXT, "name")
      second = line(EditorInfo.IME_ACTION_DONE, "email").apply {
        inputType = InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_VARIATION_EMAIL_ADDRESS
        setText("me@example.com")
        setOnEditorActionListener { _, id, event -> log += "action $id" + if (event == null) "" else " key ${event.action}"; true }
      }
      LinearLayout(c).apply { orientation = LinearLayout.VERTICAL; addView(first); addView(second) }
    }
    screen.onMain {
      first.requestFocus()
      val info = EditorInfo()
      first.onCreateInputConnection(info)!!.performEditorAction(EditorInfo.IME_ACTION_NEXT)
      assertEquals(EditorInfo.IME_ACTION_NEXT, info.imeOptions and EditorInfo.IME_MASK_ACTION)
      assertEquals("name", info.hintText.toString())
    }
    screen.until("Next gives the second field the focus") { second.isFocused }
    screen.onMain {
      second.setSelection(0, 2)
      val info = EditorInfo()
      second.onCreateInputConnection(info)!!.performEditorAction(EditorInfo.IME_ACTION_DONE)
      assertEquals(EditorInfo.IME_ACTION_DONE, info.imeOptions and EditorInfo.IME_MASK_ACTION)
      assertEquals(InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_VARIATION_EMAIL_ADDRESS,
          info.inputType and (InputType.TYPE_MASK_CLASS or InputType.TYPE_MASK_VARIATION))
      assertEquals(0 to 2, info.initialSelStart to info.initialSelEnd)
      assertEquals("me", info.getInitialSelectedText(0).toString())
      assertEquals("@example.com", info.getInitialTextAfterCursor(50, 0).toString())
    }
    screen.until("the listener") { log.isNotEmpty() }
    screen.key(KeyEvent.KEYCODE_ENTER)
    val done = "action ${EditorInfo.IME_ACTION_DONE}"
    assertEquals(listOf(done, "$done key ${KeyEvent.ACTION_DOWN}", "$done key ${KeyEvent.ACTION_UP}"), taken())
    assertEquals("me@example.com", screen.onMain { second.text.toString() })
  }

  /** An input method composes, commits, deletes and reads around the caret, and the watcher is told each change. */
  @Test
  fun anInputConnectionComposesAndCommits() {
    val field = field { setText("ab"); setSelection(1) }
    screen.onMain {
      field.addTextChangedListener(object : TextWatcher {
        override fun beforeTextChanged(s: CharSequence, start: Int, count: Int, after: Int) = Unit
        override fun onTextChanged(s: CharSequence, start: Int, before: Int, count: Int) { log += "$s $start -$before +$count" }
        override fun afterTextChanged(s: Editable) = Unit
      })
      val ic = field.onCreateInputConnection(EditorInfo())!!
      fun composing() = BaseInputConnection.getComposingSpanStart(field.text) to BaseInputConnection.getComposingSpanEnd(field.text)
      ic.setComposingText("he", 1)
      assertEquals(1 to 3, composing())
      ic.setComposingText("hey", 1)
      assertEquals(1 to 4, composing())
      assertEquals(4, field.selectionStart)
      ic.commitText("hi ", 1)
      assertEquals(-1 to -1, composing())
      assertEquals("ahi b", field.text.toString())
      assertEquals("hi ", ic.getTextBeforeCursor(3, 0).toString())
      assertEquals("b", ic.getTextAfterCursor(3, 0).toString())
      assertEquals(listOf("aheb 1 -0 +2", "aheyb 1 -2 +3", "ahi b 1 -3 +3"), log.toList())
      ic.deleteSurroundingText(2, 1)
      assertEquals("ah [2]", "${field.text} [${field.selectionStart}]")
      ic.commitText("\uD83D\uDE00\uD83D\uDE00", 1)
      ic.deleteSurroundingTextInCodePoints(1, 0)
      assertEquals("ah\uD83D\uDE00", field.text.toString())
      ic.setSelection(0, 2)
      assertEquals("ah", ic.getSelectedText(0).toString())
      ic.commitText("xyz", -1)
      assertEquals("a caret one before the new text, at most the start", "xyz\uD83D\uDE00 [0]", "${field.text} [${field.selectionStart}]")
      ic.setComposingRegion(0, 3)
      assertEquals(0 to 3, composing())
      ic.finishComposingText()
      assertEquals(-1 to -1, composing())
    }
  }

  /** A double tap on a word selects it, and what is typed next takes its place. */
  @Test
  fun aDoubleTapSelectsAWord() {
    val field = field { setText("alpha beta gamma"); clearFocus() }
    val word = screen.onMain {
      val layout = field.layout
      PointF(field.totalPaddingLeft + (layout.getPrimaryHorizontal(6) + layout.getPrimaryHorizontal(10)) / 2,
          field.totalPaddingTop + (layout.getLineTop(0) + layout.getLineBottom(0)) / 2f)
    }.let { screen.at(field, it.x, it.y) }
    val first = Touch(screen).apply { down(word); up(20) }
    Touch(screen).run { down(word, ms = (first.downTime + 120 - downTime).toInt()); up(20) }
    screen.until("a selection") { field.hasSelection() }
    assertEquals("alpha beta gamma [6,10]", field.state())
    screen.type("x")
    assertEquals("alpha x gamma [7,7]", field.state())
  }
}

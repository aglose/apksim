package dev.apksim.composeapp.upgrade

import android.app.Dialog
import android.content.Context
import android.content.res.Configuration
import android.graphics.Color
import android.graphics.Insets
import android.graphics.PixelFormat
import android.graphics.Point
import android.graphics.Rect
import android.graphics.drawable.ColorDrawable
import android.os.Bundle
import android.view.Gravity
import android.view.KeyEvent
import android.view.MotionEvent
import android.view.View
import android.view.ViewGroup
import android.view.Window
import android.view.WindowInsets
import android.view.WindowManager
import android.view.WindowManager.LayoutParams
import android.widget.EditText
import android.widget.FrameLayout
import android.widget.ScrollView
import androidx.activity.ComponentDialog
import androidx.activity.OnBackPressedCallback
import androidx.fragment.app.DialogFragment
import androidx.fragment.app.testing.launchFragment
import androidx.test.ext.junit.runners.AndroidJUnit4
import dev.apksim.composeapp.upgrade.WindowsTestSupport.Screen
import dev.apksim.composeapp.upgrade.WindowsTestSupport.awaitPixels
import dev.apksim.composeapp.upgrade.WindowsTestSupport.awaitText
import dev.apksim.composeapp.upgrade.WindowsTestSupport.button
import dev.apksim.composeapp.upgrade.WindowsTestSupport.centre
import dev.apksim.composeapp.upgrade.WindowsTestSupport.device
import dev.apksim.composeapp.upgrade.WindowsTestSupport.eventually
import dev.apksim.composeapp.upgrade.WindowsTestSupport.instrumentation
import dev.apksim.composeapp.upgrade.WindowsTestSupport.label
import dev.apksim.composeapp.upgrade.WindowsTestSupport.main
import dev.apksim.composeapp.upgrade.WindowsTestSupport.onScreen
import dev.apksim.composeapp.upgrade.WindowsTestSupport.tap
import dev.apksim.composeapp.upgrade.WindowsTestSupport.withScreen
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith

/** Dialogs and windows added to the WindowManager: where they are, how big, what they dim, and who gets focus, touches and back. */
@RunWith(AndroidJUnit4::class)
class WindowsUpgradeTest {
  /** Shows a dialog of [width] x [height] px whose window is exactly its content, and waits until it is up with [text] in it. */
  private fun Screen.dialog(
    text: String,
    width: Int = 400,
    height: Int = 300,
    content: (Context) -> View = { label(it, text) },
    make: (Context) -> Dialog = { Dialog(it) },
    listed: Boolean = true,
    setUp: Dialog.() -> Unit = {},
  ): Dialog {
    val dialog = main {
      make(activity).apply {
        requestWindowFeature(Window.FEATURE_NO_TITLE)
        setContentView(content(context))
        window!!.setBackgroundDrawable(ColorDrawable(Color.YELLOW))
        window!!.setLayout(width, height)
        setUp()
        show()
      }
    }
    // Accessibility lists a window once the window manager, and so input, has it (but never one that takes no touches).
    if (listed) awaitText(text) else eventually("laid out", true) { dialog.decor.isLaidOut && !dialog.decor.isLayoutRequested }
    return dialog
  }

  private val Dialog.decor get() = window!!.decorView

  /** A window of [width] x [height] in the middle of [area], as Gravity.CENTER works it out. */
  private fun centred(area: Rect, width: Int, height: Int) =
    Rect().also { Gravity.apply(Gravity.CENTER, width, height, area, it) }

  @Test
  fun aDialogHasTheSizeAskedForInTheMiddleOfTheScreen() = withScreen {
    val dialog = dialog("middle")
    eventually("the dialog's bounds", centred(safe, 400, 300)) { onScreen(dialog.decor) }
    main { dialog.dismiss() }
  }

  /** A shown dialog's gravity, offset and size changed through its window attributes: it moves and is laid out again. */
  @Test
  fun changingAShownDialogsAttributesMovesAndResizesIt() = withScreen {
    val sizes = mutableListOf<Point>()
    val dialog = dialog("moving", content = { c ->
      label(c, "moving").apply { addOnLayoutChangeListener { _, l, t, r, b, _, _, _, _ -> sizes += Point(r - l, b - t) } }
    })
    val s = safe
    fun move(gravity: Int, x: Int, y: Int, width: Int, height: Int) = main {
      dialog.window!!.attributes = dialog.window!!.attributes.apply {
        this.gravity = gravity
        this.x = x
        this.y = y
        this.width = width
        this.height = height
      }
    }
    move(Gravity.BOTTOM or Gravity.END, 30, 50, 400, 300)
    eventually("offsets count from the bottom and the end", Rect(s.right - 430, s.bottom - 350, s.right - 30, s.bottom - 50)) { onScreen(dialog.decor) }
    move(Gravity.TOP or Gravity.START, 24, 36, 200, 120)
    eventually("offsets count from the top and the start", Rect(s.left + 24, s.top + 36, s.left + 224, s.top + 156)) { onScreen(dialog.decor) }
    assertEquals("the content was laid out at the first size, then the second", listOf(Point(400, 300), Point(200, 120)), main { sizes.distinct() })
    main { dialog.dismiss() }
  }

  /** On the screen: the dialog's pixels over the activity's where it is, the activity's again where it was. */
  @Test
  fun aDialogsPixelsAreOverTheActivitysWhereItIs() = withScreen {
    val dialog = dialog("pixels") { window!!.clearFlags(LayoutParams.FLAG_DIM_BEHIND) }
    val s = safe
    val middle = Point(s.centerX() + 100, s.centerY() + 100)
    val below = Point(middle.x, s.bottom - 100)
    awaitPixels("the dialog in the middle", mapOf(middle to Color.YELLOW, below to Color.WHITE))
    main { dialog.window!!.setGravity(Gravity.BOTTOM) }
    awaitPixels("the dialog at the bottom", mapOf(middle to Color.WHITE, below to Color.YELLOW))
    main { dialog.dismiss() }
    awaitPixels("no dialog", mapOf(middle to Color.WHITE, below to Color.WHITE))
  }

  /** A view's translation, alpha and visibility change with no invalidate call, in a dialog: the screen shows each. */
  @Test
  fun aPropertyChangeInADialogIsOnTheScreenWithoutAnInvalidate() = withScreen {
    lateinit var block: View
    val dialog = dialog("still", content = { c ->
      FrameLayout(c).apply {
        addView(label(c, "still"), FrameLayout.LayoutParams(400, 60, Gravity.BOTTOM))
        block = View(c).apply { setBackgroundColor(Color.BLUE) }
        addView(block, FrameLayout.LayoutParams(100, 100))
      }
    }) { window!!.clearFlags(LayoutParams.FLAG_DIM_BEHIND) }
    val at = main { onScreen(dialog.decor) }
    val start = Point(at.left + 50, at.top + 50)
    val moved = Point(at.left + 250, at.top + 150)
    awaitPixels("where it is laid out", mapOf(start to Color.BLUE, moved to Color.YELLOW))
    main { block.translationX = 200f; block.translationY = 100f }
    awaitPixels("translated", mapOf(start to Color.YELLOW, moved to Color.BLUE))
    main { block.alpha = 0f }
    awaitPixels("transparent", mapOf(start to Color.YELLOW, moved to Color.YELLOW))
    main { block.alpha = 1f }
    awaitPixels("opaque again", mapOf(start to Color.YELLOW, moved to Color.BLUE))
    main { block.visibility = View.INVISIBLE }
    awaitPixels("invisible", mapOf(start to Color.YELLOW, moved to Color.YELLOW))
    main { dialog.dismiss() }
  }

  /** The content of an activity and of a dialog over it replaced again and again: each screenshot has the new ones. */
  @Test
  fun eachNewContentOfAWindowIsWhatAScreenshotShows() = withScreen {
    val dialog = dialog("first") { window!!.clearFlags(LayoutParams.FLAG_DIM_BEHIND) }
    val s = safe
    val over = Point(s.centerX() + 100, s.centerY() + 100)
    val behind = Point(over.x, s.bottom - 100)
    val colors = listOf(Color.RED, Color.GREEN, Color.BLUE, Color.MAGENTA, Color.RED)
    colors.forEachIndexed { i, color ->
      main { activity.setContentView(View(activity).apply { setBackgroundColor(color) }) }
      awaitPixels("the activity's content $i", mapOf(over to if (i == 0) Color.YELLOW else colors[i - 1], behind to color))
      main { dialog.setContentView(View(activity).apply { setBackgroundColor(color) }) }
      awaitPixels("the dialog's content $i", mapOf(over to color, behind to color))
    }
    main { dialog.dismiss() }
  }

  /** A touch outside a modal dialog never reaches the activity; it cancels the dialog unless that is turned off. */
  @Test
  fun aTapOutsideAModalDialogCancelsItAndGoesNoFurther() = withScreen {
    val log = mutableListOf<String>()
    val behind = place(button(activity, "behind", log), 20, 20, 300, 100)
    val stays = dialog("stays") {
      setCanceledOnTouchOutside(false)
      setOnCancelListener { log += "stays cancelled" }
    }
    tap(behind)
    assertEquals(emptyList<String>(), main { log.toList() })
    assertTrue(main { stays.isShowing })
    main { stays.dismiss() }
    eventually("the activity has the focus back", true) { content.hasWindowFocus() }

    val goes = dialog("goes") {
      setCanceledOnTouchOutside(true)
      setOnCancelListener { log += "cancelled" }
      setOnDismissListener { log += "dismissed" }
    }
    tap(behind)
    eventually("cancelled, then dismissed", listOf("cancelled", "dismissed")) { log.toList() }
    assertFalse(main { goes.isShowing })
    eventually("the activity has the focus back", true) { content.hasWindowFocus() }
    tap(behind)
    eventually("with no dialog the tap lands", listOf("cancelled", "dismissed", "behind")) { log.toList() }
  }

  /** FLAG_NOT_TOUCH_MODAL with FLAG_WATCH_OUTSIDE_TOUCH: the window behind gets the touch, the dialog one ACTION_OUTSIDE. */
  @Test
  fun aNonModalDialogIsToldOfATouchOutsideThatLandsBehindIt() = withScreen {
    val log = mutableListOf<String>()
    val behind = place(button(activity, "behind", log), 20, 20, 300, 100)
    val dialog = dialog("non-modal", content = { c -> button(c, "non-modal", log) }, make = { c ->
      object : Dialog(c) {
        override fun onTouchEvent(event: MotionEvent): Boolean {
          log += MotionEvent.actionToString(event.action)
          return false
        }
      }
    }) {
      window!!.addFlags(LayoutParams.FLAG_NOT_TOUCH_MODAL or LayoutParams.FLAG_WATCH_OUTSIDE_TOUCH)
      window!!.clearFlags(LayoutParams.FLAG_DIM_BEHIND)  // input drops a touch that would go through the system's dim layer
    }
    tap(behind)
    eventually("outside and behind", listOf("ACTION_OUTSIDE", "behind")) { log.sorted() }
    tap(dialog.decor)
    eventually("a tap on the dialog is the dialog's alone", listOf("ACTION_OUTSIDE", "behind", "non-modal")) { log.sorted() }
    main { dialog.dismiss() }
  }

  /** Focus goes to each window opened on top, and back, one at a time; a key goes to the window that has it. */
  @Test
  fun focusAndKeysFollowTheTopWindow() = withScreen {
    val log = mutableListOf<String>()
    fun keys(name: String) = object : Dialog(activity) {
      override fun onWindowFocusChanged(hasFocus: Boolean) { log += "$name $hasFocus" }
      override fun onKeyDown(code: Int, event: KeyEvent): Boolean {
        if (code == KeyEvent.KEYCODE_A) log += "$name key"
        return super.onKeyDown(code, event)
      }
    }
    main {
      content.isFocusableInTouchMode = true
      content.requestFocus()
      content.setOnKeyListener { _, code, e -> if (code == KeyEvent.KEYCODE_A && e.action == KeyEvent.ACTION_DOWN) log += "activity key"; false }
    }
    val first = dialog("first", 600, 500, make = { keys("first") })
    eventually("the first took the focus", listOf(false)) { focus.toList() }
    val second = dialog("second", make = { keys("second") })
    eventually("the second took it from the first", setOf("first true", "first false", "second true")) { log.toSet() }
    device.pressKeyCode(KeyEvent.KEYCODE_A)
    eventually("the key is the top window's", listOf("second key")) { log.filter { "key" in it } }

    device.pressBack()
    eventually("back closed the second", false) { second.isShowing }
    eventually("the first has the focus again", listOf("first true", "first false", "first true")) { log.filter { it.startsWith("first") } }
    assertTrue("back closed only the top one", main { first.isShowing })
    device.pressKeyCode(KeyEvent.KEYCODE_A)
    eventually("the key is the first's", listOf("second key", "first key")) { log.filter { "key" in it } }

    device.pressBack()
    eventually("back closed the first", false) { first.isShowing }
    eventually("the activity has the focus again", listOf(false, true)) { focus.toList() }
    device.pressKeyCode(KeyEvent.KEYCODE_A)
    eventually("the key is the activity's", listOf("second key", "first key", "activity key")) { log.filter { "key" in it } }
    assertFalse("the activity is still there", activity.isFinishing)
  }

  /** A ComponentDialog has an OnBackPressedDispatcher of its own, apart from its activity's. */
  @Test
  fun aComponentDialogsBackCallbacksAreItsOwn() = withScreen {
    val log = mutableListOf<String>()
    main {
      activity.onBackPressedDispatcher.addCallback(object : OnBackPressedCallback(true) {
        override fun handleOnBackPressed() { log += "activity" }
      })
    }
    val callback = object : OnBackPressedCallback(true) {
      override fun handleOnBackPressed() { log += "dialog" }
    }
    val dialog = dialog("component", make = { ComponentDialog(it) }) { (this as ComponentDialog).onBackPressedDispatcher.addCallback(callback) }
    device.pressBack()
    eventually("the dialog's callback", listOf("dialog")) { log.toList() }
    assertTrue(main { dialog.isShowing })
    main { callback.isEnabled = false }
    device.pressBack()
    eventually("disabled, back closes the dialog", false) { dialog.isShowing }
    eventually("the activity has the focus", true) { content.hasWindowFocus() }
    device.pressBack()
    eventually("then the activity's callback", listOf("dialog", "activity")) { log.toList() }
  }

  /** A view's place on the screen is its window's plus its place in the window, in a window that is not at the origin too. */
  @Test
  fun screenAndWindowPositionsDifferByTheWindowsPlace() = withScreen {
    lateinit var child: View
    val dialog = dialog("placed", content = { c ->
      FrameLayout(c).apply {
        child = label(c, "placed")
        addView(child, FrameLayout.LayoutParams(100, 60).apply { leftMargin = 40; topMargin = 70 })
      }
    }) {
      window!!.attributes = window!!.attributes.apply { gravity = Gravity.TOP or Gravity.START; x = 100; y = 200 }
    }
    val s = safe
    eventually("on the screen", Rect(s.left + 140, s.top + 270, s.left + 240, s.top + 330)) { onScreen(child) }
    main {
      val at = IntArray(2)
      child.getLocationInWindow(at)
      assertEquals("in the window", listOf(40, 70), at.toList())
      val visible = Rect()
      assertTrue(child.getGlobalVisibleRect(visible))
      assertEquals("global coordinates are the window's", Rect(40, 70, 140, 130), visible)
      child.translationX = 25f
      child.getLocationInWindow(at)
      assertEquals("a translation counts", listOf(65, 70), at.toList())
      child.getLocationOnScreen(at)
      assertEquals(listOf(s.left + 165, s.top + 270), at.toList())
      dialog.dismiss()
    }
  }

  /** getGlobalVisibleRect and getLocalVisibleRect follow a scroll and say when nothing is left to see. */
  @Test
  fun visibleRectsAreClippedByAScrolledParent() = withScreen {
    lateinit var row: View
    val scroll = ScrollView(activity)
    main {
      scroll.addView(FrameLayout(activity).apply {
        row = label(activity, "row")
        addView(row, FrameLayout.LayoutParams(200, 100).apply { topMargin = 150 })
        addView(View(activity), FrameLayout.LayoutParams(200, 2000))
      })
    }
    place(scroll, 50, 60, 200, 300)
    main {
      val top = onScreen(scroll).top
      val rect = Rect()
      assertTrue(row.getGlobalVisibleRect(rect))
      assertEquals("whole", listOf(top + 150, top + 250), listOf(rect.top, rect.bottom))
      scroll.scrollTo(0, 180)
      assertEquals("its place on the screen is not clipped", top - 30, onScreen(row).top)
      assertTrue(row.getGlobalVisibleRect(rect))
      assertEquals("cut at the top", listOf(top, top + 70), listOf(rect.top, rect.bottom))
      assertTrue(row.getLocalVisibleRect(rect))
      assertEquals(Rect(0, 30, 200, 100), rect)
      scroll.scrollTo(0, 260)
      assertFalse("scrolled away", row.getGlobalVisibleRect(rect))
    }
  }

  /** The activity's window metrics are its decor view's bounds, with the insets its views got. */
  @Test
  fun windowMetricsMatchTheWindow() = withScreen {
    main {
      val metrics = activity.windowManager.currentWindowMetrics
      assertEquals(onScreen(activity.window.decorView), metrics.bounds)
      assertEquals("edge to edge, the content is as big as the window", onScreen(content), metrics.bounds)
      assertEquals(Rect(0, 0, device.displayWidth, device.displayHeight), activity.windowManager.maximumWindowMetrics.bounds)
      val bars = WindowInsets.Type.systemBars()
      assertEquals(content.rootWindowInsets.getInsets(bars), metrics.windowInsets.getInsets(bars))
      assertEquals(activity.resources.displayMetrics.density, metrics.density)
    }
  }

  /** Insets go down the tree: a listener's result is what the children get, a sibling gets its own, requestApplyInsets asks again. */
  @Test
  fun insetsAreDispatchedDownTheTreeAndAgainWhenAsked() = withScreen {
    val type = WindowInsets.Type.systemBars()
    val window = main { content.rootWindowInsets.getInsets(type) }
    val seen = mutableListOf<Pair<String, Insets>>()
    main {
      fun watch(name: String, view: View, result: (WindowInsets) -> WindowInsets) = view.setOnApplyWindowInsetsListener { _, i ->
        seen += name to i.getInsets(type)
        result(i)
      }
      val padded = FrameLayout(activity)
      val child = View(activity)
      val sibling = View(activity)
      watch("padded", padded) { WindowInsets.Builder(it).setInsets(type, Insets.of(0, 7, 0, 0)).build() }
      watch("child", child) { it }
      watch("sibling", sibling) { WindowInsets.CONSUMED }
      padded.addView(child)
      content.addView(padded)
      content.addView(sibling)
      content.requestApplyInsets()
    }
    val expected = listOf("padded" to window, "child" to Insets.of(0, 7, 0, 0), "sibling" to window)
    eventually("dispatched", expected) { seen.takeLast(3) }
    instrumentation.waitForIdleSync()
    main { seen.clear(); content.requestApplyInsets() }
    eventually("dispatched again", expected) { seen.toList() }
  }

  /** A full-screen dialog that does not fit the system windows covers the activity and gets the same insets. */
  @Test
  fun anEdgeToEdgeDialogCoversTheWindowAndGetsItsInsets() = withScreen {
    val type = WindowInsets.Type.systemBars()
    lateinit var root: View
    val match = ViewGroup.LayoutParams.MATCH_PARENT
    val dialog = dialog("full", match, match, content = { c -> label(c, "full").also { root = it } },
      make = { Dialog(it, android.R.style.Theme_Material_Light_NoActionBar) }) { window!!.setDecorFitsSystemWindows(false) }
    eventually("its bounds", main { onScreen(activity.window.decorView) }) { onScreen(root) }
    assertEquals(main { content.rootWindowInsets.getInsets(type) }, main { root.rootWindowInsets.getInsets(type) })
    main { dialog.dismiss() }
  }

  /** A panel added to the activity's window is placed in it by its params, moves with updateViewLayout, and goes. */
  @Test
  fun aPanelIsAddedMovedAndRemoved() = withScreen {
    val log = mutableListOf<String>()
    val behind = place(button(activity, "behind", log), 100, 300, 200, 200)
    val wm = activity.windowManager
    val origin = main { onScreen(content) }
    val at = main { onScreen(behind) }
    val panel = main { button(activity, "panel", log) }
    main {
      panel.addOnAttachStateChangeListener(object : View.OnAttachStateChangeListener {
        override fun onViewAttachedToWindow(v: View) { log += "attached" }
        override fun onViewDetachedFromWindow(v: View) { log += "detached" }
      })
    }
    val params = LayoutParams(120, 80, LayoutParams.TYPE_APPLICATION_PANEL,
      LayoutParams.FLAG_NOT_FOCUSABLE or LayoutParams.FLAG_LAYOUT_IN_SCREEN or LayoutParams.FLAG_LAYOUT_NO_LIMITS, PixelFormat.OPAQUE).apply {
      token = content.windowToken
      gravity = Gravity.TOP or Gravity.LEFT
      x = at.left - origin.left
      y = at.top - origin.top
    }
    main { wm.addView(panel, params) }
    awaitText("panel")
    eventually("over the button", Rect(at.left, at.top, at.left + 120, at.top + 80)) { onScreen(panel) }
    assertEquals("not focusable: the activity keeps the focus", emptyList<Boolean>(), main { focus.toList() })
    tap(panel)
    eventually("the panel took the tap", listOf("attached", "panel")) { log.toList() }

    params.x += 60
    params.y += 100
    params.width = 90
    main { wm.updateViewLayout(panel, params) }
    eventually("moved and narrower", Rect(at.left + 60, at.top + 100, at.left + 150, at.top + 180)) { onScreen(panel) }
    main {
      assertThrows(IllegalStateException::class.java) { wm.addView(panel, params) }
      wm.removeViewImmediate(panel)
      assertEquals("gone at once", listOf("attached", "panel", "detached"), log.toList())
      assertFalse(panel.isAttachedToWindow)
      assertThrows(IllegalArgumentException::class.java) { wm.removeView(panel) }
    }
    instrumentation.waitForIdleSync()
    tap(behind)
    eventually("the tap lands behind", listOf("attached", "panel", "detached", "behind")) { log.toList() }
  }

  /** FLAG_NOT_TOUCHABLE: a window that is seen but lets every touch through to the one below. */
  @Test
  fun touchesGoThroughAWindowThatIsNotTouchable() = withScreen {
    val log = mutableListOf<String>()
    val behind = place(button(activity, "behind", log), 100, 300, 200, 200)
    val dialog = dialog("glass", 500, 1400, content = { c -> button(c, "glass", log) }, listed = false) {
      window!!.addFlags(LayoutParams.FLAG_NOT_TOUCHABLE or LayoutParams.FLAG_NOT_FOCUSABLE)
      window!!.clearFlags(LayoutParams.FLAG_DIM_BEHIND)
    }
    val p = centre(behind)
    assertTrue("the dialog is over the button", main { onScreen(dialog.decor).contains(p.x, p.y) })
    tap(p.x, p.y)
    eventually("the tap went through", listOf("behind")) { log.toList() }
    main { dialog.window!!.clearFlags(LayoutParams.FLAG_NOT_TOUCHABLE) }
    awaitText("glass")
    instrumentation.waitForIdleSync()
    tap(p.x, p.y)
    eventually("touchable, it takes the tap", listOf("behind", "glass")) { log.toList() }
    main { dialog.dismiss() }
  }

  /** The activity's own window given a size: its views are laid out in it, centred, and full size again afterwards. */
  @Test
  fun resizingTheActivitysWindowLaysItsContentOutAgain() = withScreen {
    val corner = place(label(activity, "corner"), 0, 0, 100, 100)
    main { corner.layoutParams = FrameLayout.LayoutParams(100, 100, Gravity.BOTTOM or Gravity.END) }
    val full = main { onScreen(activity.window.decorView) }
    val area = safe
    main { activity.window.setLayout(600, 800) }
    eventually("the content's size", Point(600, 800)) { Point(content.width, content.height) }
    eventually("in the middle", centred(area, 600, 800)) { onScreen(activity.window.decorView) }
    eventually("a view at the end moved with the edge", Rect(500, 700, 600, 800)) { Rect(corner.left, corner.top, corner.right, corner.bottom) }
    main { activity.window.setLayout(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT) }
    eventually("full size again", full) { onScreen(content) }
    eventually("the corner", Point(full.right, full.bottom)) { onScreen(corner).let { Point(it.right, it.bottom) } }
  }

  class FieldDialog : DialogFragment() {
    override fun onCreateDialog(state: Bundle?): Dialog = Dialog(requireContext()).apply {
      requestWindowFeature(Window.FEATURE_NO_TITLE)
      window!!.setBackgroundDrawable(ColorDrawable(Color.YELLOW))
      setContentView(EditText(context).apply { id = FIELD; hint = "field" })
      window!!.setLayout(400, 300)
    }
  }

  /**
   * A dialog shown when its activity is recreated is made again: the old window goes, the new one has its size and its field's text.
   * That the new one is over the activity and has the focus is not checked: a known gap of apksim's test runs.
   */
  @Test
  fun aDialogFragmentGetsANewWindowWhenItsActivityIsRecreated() {
    launchFragment<FieldDialog>(themeResId = android.R.style.Theme_Material_Light_NoActionBar).use { scenario ->
      lateinit var old: Dialog
      scenario.onFragment {
        old = it.requireDialog()
        old.findViewById<EditText>(FIELD).setText("typed")
      }
      awaitText("typed")
      scenario.recreate()
      lateinit var new: Dialog
      scenario.onFragment { new = it.requireDialog() }
      assertTrue("a new dialog", new !== old)
      eventually("the old window is gone", false) { old.decor.isAttachedToWindow }
      eventually("the new one is shown", true) { new.isShowing && new.decor.isAttachedToWindow && new.decor.isShown }
      eventually("at the size asked for", Point(400, 300)) { Point(new.decor.width, new.decor.height) }
      assertEquals("typed", main { new.findViewById<EditText>(FIELD).text.toString() })
    }
  }

  /** Turned on its side, a dialog is centred in the new screen. */
  @Test
  fun aRotationCentresTheDialogInTheNewScreen() {
    launchFragment<FieldDialog>(themeResId = android.R.style.Theme_Material_Light_NoActionBar).use { scenario ->
      var portrait = Rect()
      scenario.onFragment { portrait = it.requireActivity().windowManager.currentWindowMetrics.bounds }
      try {
        device.setOrientationLeft()
        var dialog: Dialog? = null
        eventually("landscape", Configuration.ORIENTATION_LANDSCAPE) { instrumentation.targetContext.resources.configuration.orientation }
        scenario.onFragment { dialog = it.requireDialog() }
        var area = Rect()
        scenario.onFragment {
          val m = it.requireActivity().windowManager.currentWindowMetrics
          assertEquals("the window is turned", Rect(0, 0, portrait.height(), portrait.width()), m.bounds)
          val bars = m.windowInsets.getInsets(WindowInsets.Type.systemBars())
          area = Rect(bars.left, bars.top, m.bounds.right - bars.right, m.bounds.bottom - bars.bottom)
        }
        eventually("centred", centred(area, 400, 300)) { onScreen(dialog!!.decor) }
      } finally {
        device.setOrientationNatural()
        device.unfreezeRotation()
      }
    }
  }

  private companion object {
    const val FIELD = 0x7e0001
  }
}

package dev.apksim.composeapp.upgrade

import android.app.Activity
import android.app.Instrumentation
import android.app.UiAutomation
import android.content.Intent
import android.content.res.ColorStateList
import android.graphics.Bitmap
import android.graphics.Color
import android.graphics.Rect
import android.net.Uri
import android.os.Bundle
import android.os.SystemClock
import android.view.Gravity
import android.view.InputDevice
import android.view.InputEvent
import android.view.KeyCharacterMap
import android.view.KeyEvent
import android.view.View
import android.view.ViewGroup
import android.view.accessibility.AccessibilityNodeInfo
import android.widget.EditText
import android.widget.FrameLayout
import android.widget.ProgressBar
import androidx.activity.ComponentActivity
import androidx.lifecycle.Lifecycle
import androidx.test.core.app.ActivityScenario
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import androidx.test.uiautomator.By
import androidx.test.uiautomator.BySelector
import androidx.test.uiautomator.Direction
import androidx.test.uiautomator.UiDevice
import androidx.test.uiautomator.UiObject2
import androidx.test.uiautomator.Until
import dev.apksim.composeapp.DrawerActivity
import dev.apksim.composeapp.EditTextActivity
import dev.apksim.composeapp.LoginActivity
import dev.apksim.composeapp.MainActivity
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith

/** Types [text] as a keyboard's key events into the focused window. */
internal fun UiDevice.typeKeys(text: String) {
  val automation = InstrumentationRegistry.getInstrumentation().uiAutomation
  for (e in KeyCharacterMap.load(KeyCharacterMap.VIRTUAL_KEYBOARD).getEvents(text.toCharArray())) {
    // Stamped now: an event from before the window got focus is dropped.
    assertTrue("$e", automation.injectInputEvent(KeyEvent.changeTimeRepeat(e, SystemClock.uptimeMillis(), 0), true))
  }
  waitForIdle()
}

/** The app driven from outside, by what its accessibility tree says: Compose and View screens, and between activities. */
@RunWith(AndroidJUnit4::class)
class AppUiAutomatorUpgradeTest {
  private val instrumentation: Instrumentation = InstrumentationRegistry.getInstrumentation()
  private val context = instrumentation.targetContext
  private val device = UiDevice.getInstance(instrumentation)

  @Before
  @After
  fun signedOut() {
    LoginActivity.prefs(context).edit().clear().commit()
  }

  private fun find(selector: BySelector): UiObject2 =
    device.wait(Until.findObject(selector), TIMEOUT) ?: throw AssertionError("not on screen: $selector; ${seen()}")

  /** What UiAutomator sees, for a failure's message. */
  private fun seen(): String = java.io.ByteArrayOutputStream().also { device.dumpWindowHierarchy(it) }.toString("UTF-8")
    .lines().mapNotNull { Regex("(text|content-desc)=\"([^\"]+)\"").findAll(it).map { m -> m.value }.joinToString(" ").ifEmpty { null } }
    .joinToString("; ")

  private fun assertShown(text: String) { find(By.text(text)) }
  private fun assertGone(text: String) = assertTrue("gone: $text", device.wait(Until.gone(By.text(text)), TIMEOUT))

  private fun await(what: String, condition: () -> Boolean) {
    val end = System.nanoTime() + TIMEOUT * 1_000_000
    while (!condition()) {
      if (System.nanoTime() > end) throw AssertionError("not in time: $what")
      device.waitForIdle(50)
      Thread.sleep(20)
    }
  }

  /** The object once it has stopped moving: a touch on a list still flinging only stops it. */
  private fun settled(selector: BySelector): UiObject2 {
    var last = Rect()
    var still = 0
    await("$selector at rest") {
      val now = find(selector).visibleBounds
      still = if (now == last) still + 1 else 0
      last = now
      still >= 5
    }
    return find(selector)
  }

  private fun main(tab: String = "home"): ActivityScenario<MainActivity> = ActivityScenario.launch(
    Intent(Intent.ACTION_VIEW, Uri.parse("apksim://composeapp/$tab")).setClass(context, MainActivity::class.java))

  /** A page's checkbox is checkable with its label inside, and the dialog covers the page until back is pressed. */
  @Test
  fun aBookingIsMadeThroughTheAccessibilityTree() {
    main().use { scenario ->
      find(By.desc("Open Item 2")).click()
      assertShown("Kyoto")
      val camera = By.checkable(true).hasDescendant(By.text("Camera"))
      // To the page's end, clear of the floating toolbar, which also covers where UiObject2.scroll would start.
      repeat(2) { device.swipe(60, device.displayHeight * 7 / 10, 60, device.displayHeight / 4, 20) }
      assertFalse(settled(camera).isChecked)
      find(camera).click()
      await("Camera checked") { find(camera).isChecked }
      find(By.desc("Book")).click()
      assertShown("2 by train to Kyoto, 1 of 3 things packed.")
      assertFalse("the page is behind the dialog's window", device.hasObject(By.desc("Pick a date")))
      device.pressBack()
      assertGone("Book Item 2?")
      find(By.desc("Book")).click()
      find(By.text("Book")).click()
      assertShown("Booked Item 2 for 2")
      device.pressBack()
      assertShown("FAB clicks: 0")
      scenario.onActivity { assertFalse(it.isFinishing) }
    }
  }

  /** The deep link's last segment picks the tab: that one is selected and its screen shows. */
  @Test
  fun aDeepLinkOpensItsTab() {
    for ((link, tab, content) in listOf(Triple("trips", "Trips", "Trip note"), Triple("settings", "Settings", "Preferences"),
        Triple("elsewhere", "Home", "Where to next?"))) {
      main(link).use {
        assertShown(content)
        val selected = device.findObjects(By.selected(true)).filter { it.hasObject(By.text(tab)) || it.text == tab }
        assertEquals("$tab selected by $link", 1, selected.size)
        assertEquals("one tab selected", 1, device.findObjects(By.selected(true)).size)
      }
    }
  }

  /** Wrong, then right: the error, then the signed-in screen, which the next activity starts with until signing out. */
  @Test
  fun signingInIsRememberedUntilSigningOut() {
    ActivityScenario.launch(LoginActivity::class.java).use {
      assertShown("Sign in to continue")
      type("Username", LoginActivity.TEST_USER)
      type("Password", "nope")
      find(By.text(SIGN_IN)).click()
      assertShown("Wrong username or password")
      type("Password", LoginActivity.TEST_PASSWORD)
      find(By.text(SIGN_IN)).click()
      assertShown("Signed in as tester")
      assertFalse(device.hasObject(By.clazz(EditText::class.java)))
    }
    ActivityScenario.launch(LoginActivity::class.java).use {
      assertShown("Signed in as tester")
      find(By.text(SIGN_OUT)).click()
      assertShown("Sign in to continue")
    }
  }

  /** The account's screen comes over the one that opened it, hides it, and back uncovers it again. */
  @Test
  fun theAccountScreenCoversTheSignedInOneUntilBack() {
    // As StackWindowsTest: apksim brings up activities the app starts only in a run that asks for them.
    assumeTrue(InstrumentationRegistry.getArguments().getString("startActivities") == "true")
    LoginActivity.prefs(context).edit().putString("user", "someone").commit()
    ActivityScenario.launch(LoginActivity::class.java).use { scenario ->
      assertShown("Signed in as someone")
      find(By.text(ACCOUNT)).click()
      assertShown("Account: someone")
      assertShown("Plan: free")
      assertFalse("covered", device.hasObject(By.text("Signed in as someone")))
      assertEquals(Lifecycle.State.CREATED, scenario.state)
      device.pressBack()
      assertShown("Signed in as someone")
      assertGone("Plan: free")
      assertEquals(Lifecycle.State.RESUMED, scenario.state)
    }
  }

  private fun field(hint: String) = find(By.clazz(EditText::class.java).hint(hint))
  private fun type(hint: String, text: String) { field(hint).text = text }

  /** A password reaches the app as typed, and a service as dots. */
  @Test
  fun aPasswordIsDotsToAccessibility() {
    ActivityScenario.launch(LoginActivity::class.java).use { scenario ->
      type("Password", "abc12")
      type("Username", "abc12")
      await("typed") { field("Username").text == "abc12" }
      assertEquals("\u2022\u2022\u2022\u2022\u2022", field("Password").text)
      val page = node { it.className == "android.widget.EditText" && it.isPassword }
      assertEquals("Password", page.hintText?.toString())
      assertFalse(page.isShowingHintText)
      scenario.onActivity { a -> assertEquals(listOf("abc12", "abc12"), fields(a).map { it.text.toString() }) }
    }
  }

  private fun node(match: (AccessibilityNodeInfo) -> Boolean): AccessibilityNodeInfo {
    fun search(n: AccessibilityNodeInfo?): AccessibilityNodeInfo? {
      if (n == null || match(n)) return n
      for (i in 0 until n.childCount) search(n.getChild(i))?.let { return it }
      return null
    }
    return search(instrumentation.uiAutomation.rootInActiveWindow) ?: throw AssertionError("no such node")
  }

  private fun fields(activity: Activity): List<EditText> {
    fun all(v: android.view.View): List<EditText> = when (v) {
      is EditText -> listOf(v)
      is ViewGroup -> (0 until v.childCount).flatMap { all(v.getChildAt(it)) }
      else -> emptyList()
    }
    return all(activity.window.decorView)
  }

  /** A View field focused in onCreate takes a keyboard's typing at once: caret, selection by shift, cut and paste. */
  @Test
  fun aFocusedEditTextTakesAKeyboardsEditing() {
    ActivityScenario.launch(EditTextActivity::class.java).use { scenario ->
      assertTrue(device.wait(Until.hasObject(By.clazz(EditText::class.java).focused(true)), TIMEOUT))
      assertTrue("the hint shows", node { it.className == "android.widget.EditText" }.isShowingHintText)
      device.typeKeys("one two")
      assertField(scenario, "one two", 7, 7)
      device.pressKeyCode(KeyEvent.KEYCODE_DPAD_LEFT, KeyEvent.META_CTRL_ON or KeyEvent.META_CTRL_LEFT_ON)  // to the word's start
      assertField(scenario, "one two", 4, 4)
      key(KeyEvent.ACTION_DOWN, KeyEvent.KEYCODE_SHIFT_LEFT, SHIFT)
      device.pressKeyCode(KeyEvent.KEYCODE_MOVE_HOME, SHIFT)
      key(KeyEvent.ACTION_UP, KeyEvent.KEYCODE_SHIFT_LEFT, 0)
      assertField(scenario, "one two", 4, 0)
      device.pressKeyCode(KeyEvent.KEYCODE_CUT)
      assertField(scenario, "two", 0, 0)
      device.pressKeyCode(KeyEvent.KEYCODE_MOVE_END)
      device.pressKeyCode(KeyEvent.KEYCODE_PASTE)
      assertField(scenario, "twoone ", 7, 7)
      device.pressKeyCode(KeyEvent.KEYCODE_DEL)
      assertField(scenario, "twoone", 6, 6)
    }
  }

  /** Keys through injectInputEvent's hidden overload, which Maestro 2.13 types by, arrive as the public one's do (issue 1129). */
  @Test
  fun keysInjectedWithoutWaitingForAnimationsAreTyped() {
    val inject = runCatching {
      UiAutomation::class.java.getMethod("injectInputEvent", InputEvent::class.java, Boolean::class.java, Boolean::class.java)
    }.getOrNull()
    assumeTrue("the overload is reachable (API 31, hidden)", inject != null)
    ActivityScenario.launch(EditTextActivity::class.java).use { scenario ->
      assertTrue(device.wait(Until.hasObject(By.clazz(EditText::class.java).focused(true)), TIMEOUT))
      // "!" as Maestro sends it: the left shift key's bit alone.
      for ((code, meta) in listOf(KeyEvent.KEYCODE_H to 1, KeyEvent.KEYCODE_I to 0, KeyEvent.KEYCODE_1 to KeyEvent.META_SHIFT_LEFT_ON)) {
        for (action in listOf(KeyEvent.ACTION_DOWN, KeyEvent.ACTION_UP)) {
          val now = SystemClock.uptimeMillis()
          val event = KeyEvent(now, now, action, code, 0, meta, KeyCharacterMap.VIRTUAL_KEYBOARD, 0, 0, InputDevice.SOURCE_KEYBOARD)
          assertEquals(true, inject!!.invoke(instrumentation.uiAutomation, event, true, false))
        }
      }
      assertField(scenario, "Hi!", 3, 3)
    }
  }

  /** The shift key itself: a View's text field selects while it is held, whatever the arrow's own meta state says. */
  private fun key(action: Int, code: Int, meta: Int) {
    val now = SystemClock.uptimeMillis()
    assertTrue(instrumentation.uiAutomation.injectInputEvent(KeyEvent(now, now, action, code, 0, meta, KeyCharacterMap.VIRTUAL_KEYBOARD, 0, 0,
        InputDevice.SOURCE_KEYBOARD), true))
  }

  private fun assertField(scenario: ActivityScenario<EditTextActivity>, text: String, start: Int, end: Int) {
    val want = Triple(text, start, end)
    var got: Triple<String, Int, Int>? = null
    val until = System.nanoTime() + TIMEOUT * 1_000_000
    while (got != want && System.nanoTime() < until) {
      device.waitForIdle(50)
      scenario.onActivity { a -> fields(a).single().let { got = Triple(it.text.toString(), it.selectionStart, it.selectionEnd) } }
    }
    assertEquals(want, got)
  }

  /** An open drawer hides the content from a service; its item, the scrim and a swipe each do their own thing. */
  @Test
  fun aDrawerTakesItsItemsTheScrimAndASwipe() {
    ActivityScenario.launch(DrawerActivity::class.java).use { scenario ->
      assertShown("clicks: 0")
      assertFalse(device.hasObject(By.text("Item 1")))
      open(scenario)
      fun content() = node { it.text?.startsWith("clicks") == true }
      assertFalse("the content is behind the drawer", content().isImportantForAccessibility)
      find(By.text("Item 1")).click()
      val item = find(By.text("Item 1")).visibleBounds
      assertTrue(find(By.text("Item 0")).visibleBounds.bottom <= item.top)
      scenario.onActivity { assertEquals(1, it.clicks) }
      device.click(device.displayWidth - 40, device.displayHeight / 2)
      assertShown("clicks: 1")
      assertGone("Item 1")
      assertTrue("the content is back", content().isImportantForAccessibility)
      open(scenario)
      device.swipe(500, device.displayHeight / 2, 60, device.displayHeight / 2, 10)
      assertGone("Item 1")
      scenario.onActivity { assertFalse("swiped shut", it.drawer.isDrawerOpen(START)) }
      assertShown("clicks: 1")
    }
  }

  private fun open(scenario: ActivityScenario<DrawerActivity>) {
    scenario.onActivity { it.drawer.openDrawer(START) }
    assertShown("Item 1")
    await("the drawer open") { var open = false; scenario.onActivity { open = it.drawer.isDrawerOpen(START) }; open }
  }

  /** A service scrolls the long list by the node's own action, a page at a time, and is told when it is at the start. */
  @Test
  fun theLongListScrollsByAccessibilityActions() {
    main().use {
      assertShown("Item 1")
      val down = AccessibilityNodeInfo.AccessibilityAction.ACTION_SCROLL_FORWARD
      val up = AccessibilityNodeInfo.AccessibilityAction.ACTION_SCROLL_BACKWARD
      fun list() = node { it.isScrollable }
      assertFalse("at the start there is nothing above", up in list().actionList)
      assertTrue(list().performAction(down.id, Bundle.EMPTY))
      assertGone("Where to next?")
      await("a way back up") { up in list().actionList }
      assertTrue(list().performAction(up.id, Bundle.EMPTY))
      assertShown("Where to next?")
      // The arrow is reported while the FAB still covers part of it, its centre included, and a tap there
      // presses the FAB. Where a fling stops depends on the machine, so scroll until it is wholly above the FAB.
      val arrow = By.desc("Open Item 40")
      val fab = find(By.clickable(true).hasDescendant(By.desc("Add"))).visibleBounds
      var pages = 0
      while ((device.findObject(arrow)?.visibleBounds?.let { it.bottom > fab.top } != false) && pages++ < 60)
        find(By.scrollable(true)).scroll(Direction.DOWN, 0.2f)
      settled(arrow).click()
      assertShown("Cape Town")
    }
  }

  /** [view]'s place on the screen, from a screenshot of the device. */
  private fun screenPixels(view: View): Bitmap {
    val at = IntArray(2)
    instrumentation.runOnMainSync { view.getLocationOnScreen(at) }
    val screen = checkNotNull(instrumentation.uiAutomation.takeScreenshot()) { "no screenshot" }
    return Bitmap.createBitmap(screen, at[0], at[1], view.width, view.height).copy(Bitmap.Config.ARGB_8888, false)
  }

  /** A 300 x 300 px view in the middle of a plain white activity, laid out and on the screen. */
  private fun <V : View> withView(build: (Activity) -> V, test: (ActivityScenario<ComponentActivity>, V) -> Unit) =
    ActivityScenario.launch(ComponentActivity::class.java).use { scenario ->
      lateinit var view: V
      scenario.onActivity { a ->
        view = build(a)
        a.setContentView(FrameLayout(a).apply {
          setBackgroundColor(Color.WHITE)
          addView(view, FrameLayout.LayoutParams(300, 300, Gravity.CENTER))
        })
      }
      await("the window's focus") { view.isLaidOut && view.hasWindowFocus() }
      test(scenario, view)
    }

  /** A View's property set on its own, with nothing invalidated by the app, is on the screen a frame later. */
  @Test
  fun aPropertyChangeAloneReachesTheScreen() = withView({ a ->
    FrameLayout(a).apply { addView(View(a).apply { setBackgroundColor(Color.BLUE) }, FrameLayout.LayoutParams(100, 100)) }
  }) { scenario, frame ->
    fun assertBlueAt(what: String, x: Int, y: Int) {
      var got = emptyList<Int>()
      val places = listOf(50 to 50, 250 to 50, 50 to 250)
      val want = places.map { if (it == x to y) Color.BLUE else Color.WHITE }
      try {
        await(what) { screenPixels(frame).let { shot -> got = places.map { shot.getPixel(it.first, it.second) } }; got == want }
      } catch (e: AssertionError) {
        throw AssertionError("$what: ${got.map { "%08X".format(it) }}, not ${want.map { "%08X".format(it) }}", e)
      }
    }
    assertBlueAt("first", 50, 50)
    scenario.onActivity { frame.getChildAt(0).translationX = 200f }
    assertBlueAt("moved right", 250, 50)
    scenario.onActivity { frame.getChildAt(0).run { translationX = 0f; translationY = 200f } }
    assertBlueAt("moved down", 50, 250)
    scenario.onActivity { frame.getChildAt(0).alpha = 0f }
    assertBlueAt("faded out", -1, -1)
  }

  /** The framework's own endless animation goes on between screenshots though the app does nothing. */
  @Test
  fun aProgressBarTurnsBetweenScreenshots() = withView({ a ->
    ProgressBar(a).apply { isIndeterminate = true; indeterminateTintList = ColorStateList.valueOf(Color.RED) }
  }) { _, bar ->
    val seen = mutableListOf<Bitmap>()
    await("four different frames") {
      val shot = screenPixels(bar)
      if (seen.none { it.sameAs(shot) }) seen += shot
      SystemClock.sleep(50)
      seen.size >= 4
    }
    // The arc shrinks to a sliver in part of each turn, so one frame with plenty of it is enough.
    val red = seen.maxOf { shot ->
      val pixels = IntArray(shot.width * shot.height).also { shot.getPixels(it, 0, shot.width, 0, 0, shot.width, shot.height) }
      pixels.count { Color.red(it) > 200 && Color.green(it) < 60 && Color.blue(it) < 60 }
    }
    assertTrue("an arc of the bar's colour: $red pixels", red > 50)
  }

  private companion object {
    const val TIMEOUT = 10_000L
    const val SHIFT = KeyEvent.META_SHIFT_ON or KeyEvent.META_SHIFT_LEFT_ON
    const val START = android.view.Gravity.START
    // The device's button style shows labels in capitals; the node's text is what is shown.
    val SIGN_IN = java.util.regex.Pattern.compile("sign in", java.util.regex.Pattern.CASE_INSENSITIVE)
    val ACCOUNT = java.util.regex.Pattern.compile("account", java.util.regex.Pattern.CASE_INSENSITIVE)
    val SIGN_OUT = java.util.regex.Pattern.compile("sign out", java.util.regex.Pattern.CASE_INSENSITIVE)
  }
}

package dev.apksim.composeapp

import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.os.SystemClock
import android.text.InputType
import android.view.InputDevice
import android.view.InputEvent
import android.view.KeyCharacterMap
import android.view.KeyEvent
import android.view.MotionEvent
import android.view.View
import android.view.ViewGroup
import android.view.ViewGroup.LayoutParams.MATCH_PARENT
import android.view.ViewGroup.LayoutParams.WRAP_CONTENT
import android.view.WindowInsets
import android.view.inputmethod.EditorInfo
import android.view.inputmethod.InputConnection
import android.view.inputmethod.InputMethodManager
import android.webkit.WebResourceRequest
import android.webkit.WebView
import android.webkit.WebViewClient
import android.widget.Button
import android.widget.EditText
import android.widget.FrameLayout
import android.widget.HorizontalScrollView
import android.widget.LinearLayout
import android.widget.ScrollView
import androidx.test.core.app.ActivityScenario
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.atomic.AtomicReference
import kotlin.math.abs
import org.json.JSONTokener
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.rules.Timeout
import org.junit.runner.RunWith

/**
 * What is sent to a WebView reaches its page (issue 916): touches, scrolling, the wheel, keys and an input method's edits,
 * each as the MotionEvent, KeyEvent or InputConnection call a test, a tool or the keyboard makes. As [WebViewPageTest], only
 * with `-e webview true`.
 */
@RunWith(AndroidJUnit4::class)
class WebViewInputTest {
  private val instrumentation = InstrumentationRegistry.getInstrumentation()
  private val context = instrumentation.targetContext
  private lateinit var activity: WebViewActivity
  private lateinit var web: WebView
  private val finished = CopyOnWriteArrayList<String>()
  private val asked = CopyOnWriteArrayList<String>()
  private val gestures = CopyOnWriteArrayList<Boolean>()
  private val unhandled = CopyOnWriteArrayList<Int>()

  @get:Rule val timeout: Timeout = Timeout.seconds(120)

  @Before fun needsAWebView() = assumeTrue("no -e webview true", InstrumentationRegistry.getArguments().getString("webview") == "true")

  private fun <T> onMain(block: () -> T): T {
    val result = AtomicReference<Result<T>>()
    instrumentation.runOnMainSync { result.set(runCatching(block)) }
    return result.get().getOrThrow()
  }

  private fun waitFor(what: String, condition: () -> Boolean) {
    val deadline = System.nanoTime() + 10_000_000_000
    while (!condition()) {
      if (System.nanoTime() >= deadline) throw AssertionError("timed out waiting for $what; the page's log: ${runCatching { log() }.getOrNull()}")
      pace(20)
    }
  }

  /** A page whose body is [body], with `say(text)` and a log of the events named in [events], in [WebViewActivity]. */
  private fun page(body: String, events: String = "", setUp: (WebViewActivity) -> Unit = {}, block: () -> Unit) {
    ActivityScenario.launch<WebViewActivity>(Intent(context, WebViewActivity::class.java).putExtra("blank", true)).use { scenario ->
      scenario.onActivity {
        activity = it
        web = it.web
        setUp(it)
        web.webViewClient = object : WebViewClient() {
          override fun onPageFinished(view: WebView, url: String) { finished += url }
          override fun onUnhandledKeyEvent(view: WebView, event: KeyEvent) { if (event.action == KeyEvent.ACTION_DOWN) unhandled += event.keyCode }
          override fun shouldOverrideUrlLoading(view: WebView, request: WebResourceRequest): Boolean {
            gestures += request.hasGesture()
            return asked.add(request.url.toString())
          }
        }
      }
      load(body, events)
      block()
    }
  }

  private fun load(body: String, events: String = "") {
    val before = finished.size
    onMain {
      web.loadDataWithBaseURL("https://webview.apksim.test/input.html", """
        <!doctype html><html><head><meta name=viewport content="width=device-width"><style>
          html, body { margin: 0; font: 16px sans-serif } .box { position: absolute; left: 20px; width: 200px; height: 60px; background: #ccc; box-sizing: border-box }
        </style></head><body><script>
          window.lines = []; function say(t) { lines.push(t) }
          for (const type of '$events'.split(' ')) if (type) addEventListener(type, e => say(type + (e.isTrusted || !/^(click|key.*|input|mouse.*)$/.test(type) ? '' : '!')), {capture: true, passive: true});
        </script>$body</body></html>""", "text/html", "utf-8", null)
    }
    waitFor("onPageFinished") { finished.size > before }
    settled()
  }

  /** What an instance's `settle` waits for in a page: apksim's own, so read from there. On a device: a moment. */
  private fun settled() {
    val host = runCatching { Class.forName("dev.apksim.Host", false, WebView::class.java.classLoader) }.getOrNull()
    if (host != null) {
      val waitsFor = host.getField("drawingElsewhere")
      waitFor("nothing on its way to the page") { onMain { waitsFor.get(null) == null } }
      return
    }
    if (onArt) {
      waitFor("nothing on its way to the page") {
        instrumentation.uiAutomation.executeShellCommand("apksim settle 0").use {
          android.os.ParcelFileDescriptor.AutoCloseInputStream(it).readBytes().decodeToString().trim().startsWith("settled")
        }
      }
      return
    }
    SystemClock.sleep(1000)
  }

  private fun js(script: String): Any? {
    val value = AtomicReference<String>()
    onMain { web.evaluateJavascript(script) { value.set(it ?: "null") } }
    waitFor("the result of $script") { value.get() != null }
    return JSONTokener(value.get()).nextValue().takeIf { it != org.json.JSONObject.NULL }
  }

  private fun log(): String = js("lines.join(' ')") as String
  private fun number(script: String): Double = (js(script) as Number).toDouble()

  private val onApksim = runCatching { Class.forName("dev.apksim.Host", false, WebView::class.java.classLoader) }.isSuccess
  private val onArt = android.os.Build.FINGERPRINT.startsWith("apksim/standalone/")
  private val density get() = web.resources.displayMetrics.density

  // ---------------------------------------------------------------- fingers, at CSS pixels of the view

  /** Keys go to the page itself: a phone gives them to its keyboard app first, which may put the text in instead of them. */
  private var keysToThePage = false

  /** The way of UiAutomator, `adb shell input` and Espresso's own injector: the window manager's, not a call of the view's. */
  private fun inject(e: InputEvent) {
    if (keysToThePage && e is KeyEvent) onMain { web.dispatchKeyEvent(e) }
    else assertTrue("injected $e", instrumentation.uiAutomation.injectInputEvent(e, true))
  }

  /** Real time for the page and as much of the app's, whose clock a test run moves by itself. */
  private fun pace(ms: Long) {
    if (onApksim) SystemClock.sleep(ms)
    Thread.sleep(ms)
  }

  private var downAt = 0L

  private fun send(action: Int, x: Float, y: Float, time: Long = SystemClock.uptimeMillis()) {
    val place = onMain { IntArray(2).also { web.getLocationOnScreen(it) } }
    if (action == MotionEvent.ACTION_DOWN) downAt = time
    val e = MotionEvent.obtain(downAt, time, action, place[0] + x * density, place[1] + y * density, 0)
    e.source = InputDevice.SOURCE_TOUCHSCREEN
    inject(e)
    e.recycle()
  }

  private fun tap(x: Float, y: Float) {
    send(MotionEvent.ACTION_DOWN, x, y)
    send(MotionEvent.ACTION_UP, x, y)
    settled()
  }

  /** In ten steps of 16 ms by the events' own times, [hold] ms still at the end: no fling. */
  private fun drag(x: Float, y: Float, toX: Float, toY: Float, hold: Long = 200) {
    send(MotionEvent.ACTION_DOWN, x, y)
    for (i in 1..10) {
      pace(16)
      send(MotionEvent.ACTION_MOVE, x + (toX - x) * i / 10, y + (toY - y) * i / 10, downAt + 16 * i)
    }
    if (hold > 0) {
      pace(hold)
      send(MotionEvent.ACTION_MOVE, toX, toY, downAt + 160 + hold)
    }
    send(MotionEvent.ACTION_UP, toX, toY, downAt + 160 + hold)
    settled()
  }

  private fun key(code: Int, meta: Int = 0) {
    val at = SystemClock.uptimeMillis()
    for (action in intArrayOf(KeyEvent.ACTION_DOWN, KeyEvent.ACTION_UP))
      inject(KeyEvent(at, at, action, code, 0, meta, KeyCharacterMap.VIRTUAL_KEYBOARD, 0, KeyEvent.FLAG_FROM_SYSTEM, InputDevice.SOURCE_KEYBOARD))
    settled()
  }

  private fun type(text: String) {
    for (e in KeyCharacterMap.load(KeyCharacterMap.VIRTUAL_KEYBOARD).getEvents(text.toCharArray())!!) inject(KeyEvent.changeTimeRepeat(e, SystemClock.uptimeMillis(), 0))
    settled()
  }

  private fun connection(info: EditorInfo = EditorInfo()): InputConnection? = onMain { web.onCreateInputConnection(info) }

  /** Whether the app asked for the keyboard: a test run draws none (webview-check.py looks at the one an instance shows). */
  private fun keyboard(): Boolean = onMain {
    if (!onApksim) return@onMain web.rootWindowInsets.isVisible(WindowInsets.Type.ime())
    val loader = WebView::class.java.classLoader
    val shadow = Class.forName("org.robolectric.shadow.api.Shadow", false, loader).getMethod("extract", Any::class.java)
      .invoke(null, context.getSystemService(InputMethodManager::class.java))!!
    Class.forName("org.robolectric.shadows.ShadowInputMethodManager", false, loader).getMethod("isSoftInputVisible").invoke(shadow) as Boolean
  }

  private fun scrollY() = onMain { web.scrollY }

  /** The View and the page are at the same place, to a CSS pixel. */
  private fun agree(what: String) {
    settled()
    assertEquals("$what: the page's place", scrollY() / density.toDouble(), number("scrollY"), 1.01)
  }

  // ---------------------------------------------------------------- touches

  @Test fun aTapIsATouchAndAClick() = page("<button id=b class=box style='top:40px' onclick='say(\"hit\")'>A</button>",
    "pointerdown touchstart touchmove pointerup touchend mousedown mouseup click") {
    js("""addEventListener('touchstart', e => { const t = e.changedTouches[0]; say([e.touches.length, t.clientX, t.clientY, t.target.id, e instanceof TouchEvent].join('/')) });
      addEventListener('click', e => say([e.clientX, e.clientY, e.pointerType, e.detail].join('/')))""")
    tap(60f, 70f)
    assertEquals("pointerdown touchstart 1/60/70/b/true pointerup touchend mousedown mouseup click hit 60/70/touch/1", log())
    assertEquals("a touch screen", "true 5", js("('ontouchstart' in window) + ' ' + navigator.maxTouchPoints"))
  }

  @Test fun onlyATouchIsAUserActivation() = page("<div class=box style='top:40px'></div>") {
    assertEquals("a script", false, js("navigator.userActivation.hasBeenActive"))
    tap(60f, 70f)
    assertEquals("a tap", true, js("navigator.userActivation.hasBeenActive"))
  }

  @Test fun aPageThatTakesTheTouchHasNoClick() = page("<button class=box style='top:40px'>A</button><div style='height:3000px'></div>", "touchend click") {
    js("document.querySelector('button').addEventListener('touchstart', e => e.preventDefault())")
    send(MotionEvent.ACTION_DOWN, 60f, 70f)
    settled()  // the page has taken it by the time the finger is up
    send(MotionEvent.ACTION_UP, 60f, 70f)
    settled()
    assertEquals("touchend", log())
    assertEquals("a touch all the same", true, js("navigator.userActivation.hasBeenActive"))
    drag(60f, 90f, 60f, 20f)
    assertEquals("nor a scroll", 0, scrollY())
    drag(60f, 300f, 60f, 200f)
    assertTrue("beside it the page scrolls", scrollY() > 0)
  }

  /** The page goes while a tap in it is still on its way: what is sent to the next one is not held up by it. */
  @Test fun aTapThatLeadsToAnotherPage() = page("<p>first</p>") {
    val taps = CopyOnWriteArrayList<String>()
    onMain {
      web.addJavascriptInterface(object {
        @android.webkit.JavascriptInterface fun next(n: Int) {
          taps += "$n"
          web.post { web.loadDataWithBaseURL("https://page${n + 1}.apksim.test/", "<button style='position:absolute;left:20px;top:40px;width:200px;height:60px' " +
            "onclick='app.next(${n + 1}); for (const t = Date.now(); Date.now() < t + 150;);'>${n + 1}</button>", "text/html", "utf-8", null) }
        }
      }, "app")
    }
    val before = finished.size
    load("<button class=box style='top:40px' onclick='app.next(0)'>0</button>")
    for (n in 1..5) {
      send(MotionEvent.ACTION_DOWN, 60f, 70f)
      send(MotionEvent.ACTION_UP, 60f, 70f)
      waitFor("page $n") { finished.lastOrNull() == "https://page$n.apksim.test/" }
      val at = System.nanoTime()
      settled()
      assertTrue("settled soon after page $n", System.nanoTime() - at < 3_000_000_000)
    }
    assertEquals(listOf("0", "1", "2", "3", "4"), taps)
    assertEquals(6, finished.size - before)
  }

  /** No menu, panel or picker of the Mac's comes up for one: WebKit's own field for a date is off, and it is one for text. */
  @Test fun aFieldWithoutItsPickerSaysSo() = page("<input id=d type=date class=box style='top:40px'><input type=file class=box style='top:110px' onclick='say(\"file\")'>") {
    tap(60f, 70f)
    type("2026")
    assertEquals("2026", js("d.value"))
    tap(60f, 140f)
    assertEquals("file", log())
    if (!onApksim) return@page
    val gaps = Class.forName("dev.apksim.KnownGaps", false, WebView::class.java.classLoader)
    val said = gaps.getDeclaredMethod("entries").apply { isAccessible = true }.invoke(null).toString()
    assertTrue(said, "no date, time, colour or file picker" in said)
  }

  @Test fun aLinkAsksTheApp() = page("<a class=box style='top:40px' href='https://webview.apksim.test/next'>next</a>") {
    tap(60f, 70f)
    waitFor("shouldOverrideUrlLoading") { asked.isNotEmpty() }
    assertEquals(listOf("https://webview.apksim.test/next"), asked)
    assertEquals(WebView.HitTestResult.SRC_ANCHOR_TYPE, onMain { web.hitTestResult.type })
    assertEquals("https://webview.apksim.test/next", onMain { web.hitTestResult.extra })
    js("document.querySelector('a').click(); 0")
    waitFor("the same by a script") { asked.size == 2 }
    assertEquals("hasGesture()", listOf(true, false), gestures)
  }

  @Test fun aTapInAFrame() = page("<iframe class=box style='top:40px;border:0' srcdoc=\"<body style='margin:0'><button style='position:absolute;left:0;top:0;width:200px;height:60px' " +
    "ontouchstart='parent.say(event.touches[0].clientX + `,` + event.touches[0].clientY)' onclick='parent.say(`frame`)'>A</button>\"></iframe>") {
    tap(60f, 70f)
    assertEquals("40,30 frame", log())
  }

  /** What an input method, and so the flight recorder, is told of the field that has the focus; 0: there is none. */
  private fun inputType(): Int = EditorInfo().let { if (connection(it) == null) 0 else it.inputType }

  /** Each frame of a page speaks for the fields it can see: what the app hears is always of the one that has the focus. */
  private fun fieldsInFrames(frame: String) = page("<input class=box style='top:40px'>" + frame) {
    val text = InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_VARIATION_WEB_EDIT_TEXT or InputType.TYPE_TEXT_FLAG_AUTO_CORRECT or
      InputType.TYPE_TEXT_FLAG_CAP_SENTENCES
    val password = InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_VARIATION_WEB_PASSWORD
    for (round in 1..3) {
      tap(60f, 70f)
      assertEquals("round $round: the page's field", text, inputType())
      type("a")
      tap(60f, 140f)
      assertEquals("round $round: the frame's password", password, inputType())
      type("b")
    }
    key(KeyEvent.KEYCODE_TAB, KeyEvent.META_SHIFT_ON)
    assertEquals("back by a key", text, inputType())
    for (round in 1..2) {
      key(KeyEvent.KEYCODE_TAB)
      assertEquals("round $round: the password by a key", password, inputType())
      key(KeyEvent.KEYCODE_TAB, KeyEvent.META_SHIFT_ON)
      assertEquals("round $round: back by a key", text, inputType())
    }
    tap(60f, 140f)
    tap(60f, 240f)
    assertEquals("the frame's text beside it", 0, inputType())
    tap(60f, 140f)
    assertEquals("the password again", password, inputType())
    tap(60f, 400f)
    assertEquals("the page beside the frame", 0, inputType())
    assertFalse(onMain { web.onCheckIsTextEditor() })
    assertFalse("and no keyboard", keyboard())
    assertEquals("aaa", js("document.querySelector('input').value"))
  }

  private val inFrame = "<body style='margin:0'><input type=password style='position:absolute;left:0;top:0;width:200px;height:60px;box-sizing:border-box'>"

  @Test fun fieldsInAFrame() = fieldsInFrames("<iframe style='position:absolute;left:20px;top:110px;width:200px;height:200px;border:0' srcdoc=\"$inFrame\"></iframe>")

  @Test fun fieldsInAFrameOfAnotherOrigin() = fieldsInFrames("<iframe sandbox='allow-scripts' style='position:absolute;left:20px;top:110px;width:200px;height:200px;border:0' srcdoc=\"$inFrame\"></iframe>")

  @Test fun fieldsInAFrameOfAnotherOriginsFrame() = fieldsInFrames("<iframe sandbox='allow-scripts' style='position:absolute;left:20px;top:110px;width:200px;height:200px;border:0' " +
    "srcdoc=\"<body style='margin:0'><iframe style='width:200px;height:200px;border:0' srcdoc=&quot;$inFrame&quot;></iframe>\"></iframe>")

  /** The keyboard of a field in a frame of another origin: by a key from another field too, and again by a tap. */
  @Test fun theKeyboardOfAFrameOfAnotherOrigin() = page("<input class=box style='top:40px'>" +
    "<iframe sandbox='allow-scripts' style='position:absolute;left:20px;top:110px;width:200px;height:60px;border:0' srcdoc=\"$inFrame\"></iframe>") {
    tap(60f, 70f)
    assertTrue("the page's field", keyboard())
    key(KeyEvent.KEYCODE_TAB)
    assertTrue("the frame's, by a key", keyboard())
    onMain { context.getSystemService(InputMethodManager::class.java).hideSoftInputFromWindow(web.windowToken, 0) }
    assertFalse(keyboard())
    tap(60f, 140f)
    assertTrue("again by a tap", keyboard())
  }

  @Test fun theFingerThatLiftsLast() = page("<div style='height:3000px'></div>") {
    drag(60f, 300f, 60f, 200f)
    val at = scrollY()
    val place = onMain { IntArray(2).also { web.getLocationOnScreen(it) } }
    val t0 = SystemClock.uptimeMillis()
    fun fingers(action: Int, after: Long, vararg to: Triple<Int, Float, Float>) {
      val e = MotionEvent.obtain(t0, t0 + after, action, to.size,
        Array(to.size) { MotionEvent.PointerProperties().apply { id = to[it].first; toolType = MotionEvent.TOOL_TYPE_FINGER } },
        Array(to.size) { MotionEvent.PointerCoords().apply { x = place[0] + to[it].second * density; y = place[1] + to[it].third * density; pressure = 1f; size = 1f } },
        0, 0, 1f, 1f, 0, 0, InputDevice.SOURCE_TOUCHSCREEN, 0)
      inject(e)
      e.recycle()
    }
    val second = 1 shl MotionEvent.ACTION_POINTER_INDEX_SHIFT
    fingers(MotionEvent.ACTION_DOWN, 0, Triple(0, 60f, 300f))
    for (i in 1..5) { pace(16); fingers(MotionEvent.ACTION_MOVE, 16L * i, Triple(0, 60f, 300f - 10 * i)) }
    settled()
    fingers(MotionEvent.ACTION_POINTER_DOWN or second, 300, Triple(0, 60f, 250f), Triple(1, 200f, 100f))
    fingers(MotionEvent.ACTION_POINTER_UP, 320, Triple(0, 60f, 250f), Triple(1, 200f, 100f))
    fingers(MotionEvent.ACTION_UP, 340, Triple(1, 200f, 100f))
    settled()
    val went = (scrollY() - at) / density
    assertTrue("the first finger went 50 px, not where the second was: $went", went in 30f..50.5f)
  }

  @Test fun aLongPressIsTheAppsOrThePages() = page("<div class=box style='top:40px'></div>", "contextmenu click") {
    send(MotionEvent.ACTION_DOWN, 60f, 70f)
    pace(700)
    send(MotionEvent.ACTION_UP, 60f, 70f)
    settled()
    assertEquals("contextmenu", log())
    var long = 0
    onMain { web.setOnLongClickListener { long++; true } }
    send(MotionEvent.ACTION_DOWN, 60f, 70f)
    pace(700)
    send(MotionEvent.ACTION_UP, 60f, 70f)
    settled()
    assertEquals("the app's listener", 1, long)
    assertEquals("the app took it", "contextmenu", log())
  }

  @Test fun twoFingers() = page("<div class=box style='top:40px'></div>") {
    js("for (const type of ['touchstart', 'touchmove', 'touchend']) addEventListener(type, e => say(type + e.touches.length + e.changedTouches[0].identifier), {passive: true})")
    val place = onMain { IntArray(2).also { web.getLocationOnScreen(it) } }
    fun two(action: Int, count: Int, y: Float) {
      val now = SystemClock.uptimeMillis()
      if (action == MotionEvent.ACTION_DOWN) downAt = now
      val e = MotionEvent.obtain(downAt, now, action, count, Array(count) { MotionEvent.PointerProperties().apply { id = it; toolType = MotionEvent.TOOL_TYPE_FINGER } },
        Array(count) { MotionEvent.PointerCoords().apply { x = place[0] + (60 + 60 * it) * density; this.y = place[1] + y * density; pressure = 1f; size = 1f } }, 0, 0, 1f, 1f, 0, 0,
        InputDevice.SOURCE_TOUCHSCREEN, 0)
      inject(e)
      settled()
    }
    two(MotionEvent.ACTION_DOWN, 1, 70f)
    two(MotionEvent.ACTION_POINTER_DOWN or (1 shl MotionEvent.ACTION_POINTER_INDEX_SHIFT), 2, 70f)
    two(MotionEvent.ACTION_MOVE, 2, 75f)
    two(MotionEvent.ACTION_POINTER_UP or (1 shl MotionEvent.ACTION_POINTER_INDEX_SHIFT), 2, 75f)
    two(MotionEvent.ACTION_UP, 1, 75f)
    assertEquals("touchstart10 touchstart21 touchmove20 touchend11 touchend00", log())
  }

  // ---------------------------------------------------------------- scrolling

  private val tall = "<div style='height:3000px;background:linear-gradient(red,blue)'></div>"

  @Test fun aDragScrollsThePage() = page(tall, "pointercancel touchcancel click") {
    val changes = ArrayList<Int>()
    onMain { web.setOnScrollChangeListener { _, _, y, _, _ -> changes += y } }
    assertFalse("up, at the top", onMain { web.canScrollVertically(-1) })
    assertTrue("down, at the top", onMain { web.canScrollVertically(1) })
    drag(100f, 400f, 100f, 200f)
    agree("after a drag")
    val slop = android.view.ViewConfiguration.get(context).scaledTouchSlop
    assertEquals("as far as the finger, less the slop", 200 * density - slop, scrollY().toFloat(), density + 1)
    assertEquals("onScrollChanged", scrollY(), changes.last())
    assertTrue("while it moved: $changes", changes.size > 3)
    assertTrue("up, further down", onMain { web.canScrollVertically(-1) })
    assertEquals("pointercancel", log())
    drag(100f, 200f, 100f, 500f)
    assertEquals("not past the top", 0, scrollY())
    agree("back at the top")
  }

  @Test fun aFlingGoesOnAndATouchStopsIt() = page("$tall<script>addEventListener('click', () => say('click'))</script>") {
    drag(100f, 400f, 100f, 200f, hold = 0)
    val ended = rest { scrollY().toDouble() }
    assertTrue("it went on: $ended", ended > 300 * density)
    agree("at rest")
    onMain { web.scrollTo(0, 0) }
    settled()
    // From the app's own thread as it flings: a test run's wait for an idle app is a wait for the fling's end.
    fun direct(action: Int) = web.dispatchTouchEvent(MotionEvent.obtain(SystemClock.uptimeMillis(), SystemClock.uptimeMillis(), action, 100 * density, 200 * density, 0))
    var stopped = -1
    onMain {
      web.setOnScrollChangeListener { _, _, y, _, _ ->
        if (stopped < 0 && y > 250 * density) {
          stopped = y
          web.post { direct(MotionEvent.ACTION_DOWN) }
        }
      }
    }
    drag(100f, 400f, 100f, 200f, hold = 0)
    waitFor("the second fling") { stopped > 0 }
    onMain { direct(MotionEvent.ACTION_UP) }
    assertTrue("held at $stopped: ${scrollY()} of $ended", scrollY() < ended - 20 * density)
    agree("stopped")
    assertTrue("not at the end yet", onMain { web.canScrollVertically(1) })
    assertEquals("no tap", "", log())
  }

  /** Continuous >60 Hz scrolling must not starve the 60 Hz snapshot timer and freeze the picture until scrolling stops. */
  @Test fun aPageStillDrawsDuringFastScrolling() = page(
      "<div style='height:400px;background:#ff0000'></div><div style='height:5000px;background:#0000ff'></div>") {
    val bitmap = Bitmap.createBitmap(1, 1, Bitmap.Config.ARGB_8888)
    fun sample(): Int = onMain {
      val sampleY = minOf((100 * density).toInt(), web.height / 2)
      val canvas = Canvas(bitmap)
      canvas.translate(-(web.scrollX + web.width / 2).toFloat(), -(web.scrollY + sampleY).toFloat())
      web.draw(canvas)
      bitmap.getPixel(0, 0)
    }
    try {
      waitFor("initial red frame") {
        val c = sample()
        Color.red(c) > 220 && Color.blue(c) < 30
      }
      var sawBlue = false
      var last = 0
      val deadline = System.nanoTime() + 2_000_000_000L
      var step = 0
      while (System.nanoTime() < deadline) {
        val y = ((500 + (step++ % 150) * 8) * density).toInt()
        last = onMain {
          web.scrollTo(0, y)
          val sampleY = minOf((100 * density).toInt(), web.height / 2)
          val canvas = Canvas(bitmap)
          canvas.translate(-(web.scrollX + web.width / 2).toFloat(), -(web.scrollY + sampleY).toFloat())
          web.draw(canvas)
          bitmap.getPixel(0, 0)
        }
        if (Color.blue(last) > 220 && Color.red(last) < 30) {
          sawBlue = true
          break
        }
        Thread.sleep(6)
      }
      assertTrue("picture stayed frozen while scrolling faster than 60 Hz (last rgb=${Color.red(last)},${Color.green(last)},${Color.blue(last)} after $step steps)", sawBlue)
    } finally {
      bitmap.recycle()
    }
  }

  private fun rest(read: () -> Double): Double {
    var last = -1.0
    waitFor("rest") { val now = read(); pace(150); (now == last).also { last = now } }
    return last
  }

  @Test fun anElementOfThePageScrolls() = page("<div id=in class=box style='top:40px;height:200px;overflow:auto'><div style='height:900px'></div></div>$tall") {
    drag(100f, 200f, 100f, 100f)
    val inside = number("document.getElementById('in').scrollTop")
    assertEquals("the element", 100.0 - android.view.ViewConfiguration.get(context).scaledTouchSlop / density, inside, 1.5)
    assertEquals("not the page", 0, scrollY())
    drag(100f, 200f, 100f, 60f, hold = 0)
    assertTrue("a fling in it", rest { number("document.getElementById('in').scrollTop") } > inside + 160)
    assertEquals("not the page", 0, scrollY())
    js("document.getElementById('in').scrollTop = 9999")
    drag(100f, 200f, 100f, 100f)
    assertTrue("at its end, the page", scrollY() > 0)
    agree("the page")
  }

  @Test fun touchActionAndPreventDefaultKeepTheFinger() = page("<div class=box style='top:40px;height:200px;touch-action:none'></div>" +
    "<div id=b class=box style='top:260px;height:200px'></div>$tall", "pointermove pointercancel") {
    js("document.getElementById('b').addEventListener('touchmove', e => e.preventDefault())")
    drag(100f, 230f, 100f, 60f)
    drag(100f, 450f, 100f, 280f)
    drag(100f, 450f, 100f, 280f, hold = 0)  // up before the page has said what it did with the last move
    assertEquals(0, scrollY())
    assertEquals("0", js("scrollY + ''"))
    assertTrue("the page has the moves: ${log()}", log().split(" ").count { it == "pointermove" } >= 8)
    assertFalse("and keeps the finger: ${log()}", "pointercancel" in log())
  }

  @Test fun theAppAndThePageScroll() = page("<div style='width:2000px;height:3000px'></div>") {
    onMain { web.scrollTo(30, 400) }
    agree("scrollTo")
    assertEquals(400, scrollY())
    assertEquals("across", 30 / density.toDouble(), number("scrollX"), 1.01)
    onMain { web.scrollBy(0, 101) }
    agree("scrollBy")
    assertEquals(501, scrollY())
    js("scrollTo(0, 700)")
    waitFor("the page's own scroll") { scrollY() == (700 * density).toInt() }
    onMain { web.scrollTo(0, 100) }
    assertEquals("at once", 100, scrollY())
    agree("the app, after the page")
    onMain { web.scrollTo(0, 1_000_000) }
    waitFor("no further than the end") { scrollY() == (3000 * density).toInt() - web.height }
    onMain { web.scrollTo(0, 100) }
    assertEquals("the range", (3000 * density).toInt(), onMain { (web.contentHeight * density).toInt() })
    assertTrue(onMain { web.pageDown(false) })
    waitFor("pageDown") { scrollY() == 100 + web.height - 24 }
    assertTrue(onMain { web.pageDown(true) })
    waitFor("the end") { !onMain { web.canScrollVertically(1) } }
    agree("the end")
    assertEquals("innerHeight", 3000.0, number("scrollY + innerHeight"), 1.01)
    load("<p>short</p>")
    assertEquals("another page begins at its top", 0, scrollY())
    assertFalse(onMain { web.canScrollVertically(1) })
  }

  private fun wheel(y: Float) {
    val place = onMain { IntArray(2).also { web.getLocationOnScreen(it) } }
    val now = SystemClock.uptimeMillis()
    val at = MotionEvent.PointerCoords().apply { x = place[0] + 100 * density; this.y = place[1] + y * density; setAxisValue(MotionEvent.AXIS_VSCROLL, -2f) }
    inject(MotionEvent.obtain(now, now, MotionEvent.ACTION_SCROLL, 1, arrayOf(MotionEvent.PointerProperties().apply { id = 0; toolType = MotionEvent.TOOL_TYPE_MOUSE }),
      arrayOf(at), 0, 0, 1f, 1f, 0, 0, InputDevice.SOURCE_MOUSE, 0))
    settled()
  }

  @Test fun theWheel() = page("<div id=no class=box style='top:300px'></div>$tall") {
    js("addEventListener('wheel', e => say([e.deltaY > 0, e.clientX, e.clientY].join('/'))); document.getElementById('no').addEventListener('wheel', e => e.preventDefault())")
    wheel(320f)
    assertEquals("the page prevented it", 0, scrollY())
    wheel(100f)
    assertTrue(scrollY() > 0)
    agree("the wheel")
    assertEquals("true/100/320 true/100/100", log())
  }

  /** A view that asks the page for its height is laid out for next to none: the scroll range is what the view does not show. */
  @Test fun aViewWithThePagesHeightStopsAtTheEnd() = page(tall, setUp = {
    (it.web.parent as ViewGroup).removeView(it.web)
    it.setContentView(FrameLayout(it).apply { addView(it.web, FrameLayout.LayoutParams(MATCH_PARENT, WRAP_CONTENT)) })
  }) {
    val end = (3000 * density).toInt() - onMain { web.height }
    assertTrue("bounded by the screen", onMain { web.height } < 3000 * density)
    waitFor("the end") { drag(100f, 500f, 100f, 50f, hold = 0); !onMain { web.canScrollVertically(1) } }
    assertEquals(end, scrollY())
    agree("the end")
    drag(100f, 100f, 100f, 200f)
    assertTrue("back at once: ${scrollY()} of $end", scrollY() < end - 50 * density)
    agree("back")
    load("<p>short</p>")
    drag(100f, 300f, 100f, 50f)
    assertEquals("nothing to scroll", 0, scrollY())
    assertFalse(onMain { web.canScrollVertically(1) })
  }

  /** A tap inside a wrap_content WebView still produces a real click even though the layout viewport is 1 CSS px tall. */
  @Test fun aViewWithThePagesHeightTakesTaps() = page(
      "<button id=b style='position:absolute;left:20px;top:120px;width:160px;height:60px'>go</button><div style='height:400px'></div>",
      setUp = {
        (it.web.parent as ViewGroup).removeView(it.web)
        it.setContentView(FrameLayout(it).apply { addView(it.web, FrameLayout.LayoutParams(MATCH_PARENT, WRAP_CONTENT)) })
      }) {
    js("document.getElementById('b').addEventListener('click', e => say('clicked:' + e.isTrusted))")
    tap(100f, 150f)
    assertEquals("clicked:true", log())
  }

  /** A page that shows a dialog of its own keeps what is behind it still; it may move that itself all the same. */
  @Test fun aPageThatLocksItsScrolling() = page("<div style='width:2000px;height:3000px'></div>") {
    // Else Chromium shows the whole width, smaller, and a finger moves over that whatever the page's overflow says.
    js("document.querySelector('meta[name=viewport]').content += ',minimum-scale=1'")
    settled()
    for (lock in listOf("body.style.overflow = 'hidden'", "document.documentElement.style.overflow = 'hidden'", "body.style.overflow = 'clip'")) {
      js("document.body.style.overflow = document.documentElement.style.overflow = ''; document.$lock".replace("document.document.", "document."))
      drag(200f, 400f, 200f, 200f)
      drag(300f, 400f, 100f, 400f, hold = 0)
      wheel(200f)
      settled()
      assertEquals("$lock: down", 0, scrollY())
      assertEquals("$lock: across", 0, onMain { web.scrollX })
    }
    js("document.body.style.overflow = 'hidden'")
    js("scrollTo(0, 120)")
    agree("the page")
    assertEquals(120.0, number("scrollY"), 1.01)
    if (onApksim) {  // on a phone the View says that it is there and the page does not move
      onMain { web.scrollTo(0, 300) }
      agree("the app")
      assertEquals(300, scrollY())
    }
    onMain { web.scrollTo(0, 0) }
    settled()
    js("document.body.style.overflow = ''; document.body.style.overflowX = 'hidden'")
    drag(300f, 400f, 100f, 400f)
    drag(300f, 400f, 180f, 280f)  // slanted: neither way is the finger's only one
    assertEquals("one way only: across", 0, onMain { web.scrollX })
    assertTrue("down", scrollY() > 50 * density)
    onMain { web.scrollTo(0, 0) }
    // The usual style sheet of an app's page: this body has no scroll position of its own.
    js("document.body.style.cssText = 'overflow:auto;height:100%'; document.documentElement.style.height = '100%'")
    settled()
    drag(200f, 400f, 200f, 200f)
    assertTrue("the body's overflow is the page's", scrollY() > 100 * density)
    agree("the body's overflow")
  }

  /** The page goes to the nearest of its places, not where the finger left it: the View says where that is. */
  @Test fun aPageWithPlacesOfItsOwnToStop() = page("<style>html { scroll-snap-type: y mandatory } .stop { height: 400px; scroll-snap-align: start }</style>" +
    "<div class=stop></div>".repeat(8)) {
    onMain { web.scrollTo(0, (500 * density).toInt()) }
    agree("scrollTo")
    assertEquals(400.0, number("scrollY"), 1.01)
    drag(100f, 500f, 100f, 160f)
    agree("a drag")
    assertEquals("a stop", 0.0, number("scrollY % 400"), 1.01)
    assertTrue("another one", scrollY() > 500 * density)
  }

  /** What a page answers after its parent took the finger, or after the finger is up, comes too late to be a scroll. */
  @Test fun aFingerTakenAwayScrollsNoMore() {
    var takes = false
    page("$tall<script>addEventListener('touchmove', () => { for (const t = Date.now(); Date.now() < t + 100;); }); addEventListener('touchcancel', () => say('cancel'))</script>", setUp = {
      val parent = object : FrameLayout(it) {
        override fun onInterceptTouchEvent(e: MotionEvent): Boolean = takes
        override fun onTouchEvent(e: MotionEvent) = true
      }
      (it.web.parent as ViewGroup).removeView(it.web)
      parent.addView(it.web, MATCH_PARENT, MATCH_PARENT)
      it.setContentView(parent)
    }) {
      var y = 500f
      swiftly { finger ->
        finger(MotionEvent.ACTION_DOWN, y)
        repeat(4) { y -= 40; finger(MotionEvent.ACTION_MOVE, y) }
        takes = true
        repeat(4) { y -= 40; finger(MotionEvent.ACTION_MOVE, y) }
        finger(MotionEvent.ACTION_UP, y)
      }
      settled()
      pace(500)
      assertEquals("cancel", log())
      assertEquals("the page stays", 0, scrollY())
      agree("after it")
    }
  }

  /** The next finger is down before a slow page has answered the last one, which may no longer fling. */
  @Test fun aFingerHoldsWhatTheOneBeforeWouldFling() = page("$tall<script>addEventListener('touchmove', () => { for (const t = Date.now(); Date.now() < t + 100;); })</script>") {
    swiftly { finger ->
      finger(MotionEvent.ACTION_DOWN, 500f)
      for (y in 460 downTo 300 step 40) finger(MotionEvent.ACTION_MOVE, y.toFloat())
      finger(MotionEvent.ACTION_UP, 300f)
      finger(MotionEvent.ACTION_DOWN, 300f)
    }
    settled()
    pace(500)
    assertTrue("as far as the finger went: ${scrollY()}", scrollY() in 1..(200 * density).toInt())
    agree("held")
    swiftly { finger -> finger(MotionEvent.ACTION_CANCEL, 300f) }
  }

  /** A whole gesture in one turn of the app's main thread, 16 ms by its events: nothing the page answers comes between. */
  private fun swiftly(gesture: (finger: (Int, Float) -> Unit) -> Unit) = onMain {
    val at = SystemClock.uptimeMillis()
    var time = at
    gesture { action, y ->
      val e = MotionEvent.obtain(at, time, action, 100 * density, y * density, 0)
      (web.parent as View).dispatchTouchEvent(e)
      e.recycle()
      time += 16
    }
  }

  @Test fun aSwipeIsNoUserActivation() = page("$tall<script>addEventListener('touchend', () => say('end ' + navigator.userActivation.hasBeenActive))</script>") {
    swiftly { finger ->
      finger(MotionEvent.ACTION_DOWN, 400f)
      for (y in 380 downTo 200 step 20) finger(MotionEvent.ACTION_MOVE, y.toFloat())
      finger(MotionEvent.ACTION_UP, 200f)
    }
    settled()
    assertTrue("it scrolled", scrollY() > 0)
    assertEquals("end false", log())
    js("lines = []; addEventListener('touchmove', e => e.preventDefault(), {passive: false})")
    drag(100f, 400f, 100f, 300f)
    assertEquals("a finger that is the page's own", "end true", log())
  }

  /** As in Chromium, a page's own use of a finger does not keep a parent from it: that is the app's to ask for. */
  @Test fun aParentMayTakeTheFinger() {
    var asked = 0
    var takes = true
    page("<div class=box style='top:40px;height:400px'></div>", "touchstart touchmove touchcancel touchend click", setUp = {
      val parent = object : FrameLayout(it) {
        var from = 0f
        override fun onInterceptTouchEvent(e: MotionEvent): Boolean {
          if (e.actionMasked == MotionEvent.ACTION_DOWN) from = e.y
          return takes && e.actionMasked == MotionEvent.ACTION_MOVE && abs(e.y - from) > 100
        }
        override fun onTouchEvent(e: MotionEvent) = true
        override fun requestDisallowInterceptTouchEvent(no: Boolean) {
          if (no) asked++
          super.requestDisallowInterceptTouchEvent(no)
        }
      }
      (it.web.parent as ViewGroup).removeView(it.web)
      parent.addView(it.web, MATCH_PARENT, MATCH_PARENT)
      it.setContentView(parent)
    }) {
      js("document.querySelector('div').addEventListener('touchmove', e => e.preventDefault())")
      drag(100f, 100f, 100f, 300f)
      val log = log()
      assertTrue(log, log.startsWith("touchstart touchmove") && log.endsWith("touchcancel") && "touchend" !in log && "click" !in log)
      assertEquals("requestDisallowInterceptTouchEvent", 0, asked)
      takes = false
      js("lines = []")
      drag(100f, 100f, 100f, 300f)
      assertTrue(log(), log().endsWith("touchend"))
    }
  }

  /** As a WebView is until the app turns scripts on. */
  @Test fun aPageWithoutScripts() = page("", setUp = { it.web.settings.javaScriptEnabled = false }) {
    load("<a class=box style='top:40px' href='https://webview.apksim.test/next'>next</a><input class=box style='top:110px'>" +
      "<div id=in class=box style='top:180px;height:200px;overflow:auto'><div style='height:900px'></div></div>$tall")
    tap(60f, 70f)
    waitFor("shouldOverrideUrlLoading") { asked.isNotEmpty() }
    tap(60f, 140f)
    waitFor("the field") { onMain { web.onCheckIsTextEditor() } }
    type("typed")
    waitFor("the text") { connection()?.getTextBeforeCursor(9, 0).toString() == "typed" }
    drag(100f, 340f, 100f, 200f)
    assertEquals("the element's", 0, scrollY())
    drag(300f, 400f, 300f, 200f)
    assertTrue("the page's", scrollY() > 300)
    waitFor("a fling") { drag(300f, 400f, 300f, 200f, hold = 0); !web.canScrollVertically(1) }
  }

  // ---------------------------------------------------------------- keys

  private val form = """<form onsubmit="say('submit'); return false"><input id=a class=box style='top:40px'><input id=p type=password class=box style='top:110px'>
    <textarea id=t class=box style='top:180px;height:100px'></textarea><button class=box style='top:290px'>go</button></form>"""

  @Test fun keysTypeInTheField() = page(form, "keydown keypress input keyup") {
    tap(60f, 70f)
    keysToThePage = true
    fun coded(s: String) = if (onApksim || onArt) s else s.replace(Regex("/[A-Za-z]+/"), "//")  // a device has `code` from the scan code, and these keys have none
    assertEquals("a", js("document.activeElement.id"))
    type("ab")
    assertEquals("ab", js("a.value"))
    assertEquals("trusted, and in the browser's order", "keydown keypress input keyup keydown keypress input keyup", log())
    js("lines = []; addEventListener('keydown', e => say([e.key, e.code, e.keyCode].join('/')))")
    key(KeyEvent.KEYCODE_DEL)
    assertEquals("a", js("a.value"))
    key(KeyEvent.KEYCODE_SHIFT_LEFT)
    assertTrue(log(), log().endsWith(coded("keydown Shift/ShiftLeft/16 keyup")))
    type("x @!%")
    assertEquals("ax @!%", js("a.value"))
    key(KeyEvent.KEYCODE_DPAD_LEFT)
    key(KeyEvent.KEYCODE_FORWARD_DEL)
    key(KeyEvent.KEYCODE_MOVE_HOME)
    type("<")
    assertEquals("<ax @!", js("a.value"))
    assertTrue(log(), log().startsWith(coded("keydown Backspace/Backspace/8 input keyup keydown Shift/ShiftLeft/16 keyup keydown x/KeyX/88 keypress input")))
    key(KeyEvent.KEYCODE_ENTER)
    assertTrue("Enter sends the form", log().endsWith(coded("keydown Enter/Enter/13 keypress submit keyup")))
    assertEquals("a password", "secret7", tap(60f, 140f).let { type("secret7"); js("p.value") })
    key(KeyEvent.KEYCODE_TAB)
    assertEquals("Tab", "t", js("document.activeElement.id"))
    type("one\ntwo")
    assertEquals("one\ntwo", js("t.value"))
    key(KeyEvent.KEYCODE_TAB, KeyEvent.META_SHIFT_ON)
    assertEquals("back", "p", js("document.activeElement.id"))
  }

  @Test fun aPageThatTakesAKeyHasNoText() = page(form) {
    js("addEventListener('keydown', e => { if (e.key === 'x') e.preventDefault() })")
    tap(60f, 70f)
    type("axb")
    assertEquals("ab", js("a.value"))
  }

  @Test fun whatThePageHasNoUseForComesBack() = page("<p>text</p>", setUp = {
    (it.web.parent as LinearLayout).addView(Button(it).apply { id = android.R.id.button1; text = "below"; isFocusableInTouchMode = true })
  }) {
    tap(60f, 200f)
    assertTrue(onMain { web.hasFocus() })
    key(KeyEvent.KEYCODE_F5)
    waitFor("onUnhandledKeyEvent") { KeyEvent.KEYCODE_F5 in unhandled }
    assertFalse("Back is not the page's", onMain { web.dispatchKeyEvent(KeyEvent(KeyEvent.ACTION_DOWN, KeyEvent.KEYCODE_BACK)) })
    key(KeyEvent.KEYCODE_DPAD_DOWN)
    waitFor("the focus moved on") { onMain { activity.findViewById<View>(android.R.id.button1).hasFocus() } }
  }

  @Test fun tabLeavesThePageAtItsEnd() = page("<button>one</button>", setUp = {
    (it.web.parent as LinearLayout).addView(Button(it).apply { id = android.R.id.button1; text = "below"; isFocusableInTouchMode = true })
  }) {
    onMain { web.requestFocus() }
    key(KeyEvent.KEYCODE_TAB)
    assertEquals("BUTTON", js("document.activeElement.tagName"))
    key(KeyEvent.KEYCODE_TAB)
    waitFor("the view below has the focus") { onMain { activity.findViewById<View>(android.R.id.button1).hasFocus() } }
  }

  // ---------------------------------------------------------------- an input method

  @Test fun theFieldSaysWhatItTakes() = page("""<input id=text><input id=email type=email><input id=number type=number><input id=tel type=tel><input id=url type=url>
    <input id=search type=search><input id=password type=password><input id=numeric inputmode=numeric><textarea id=area></textarea><div id=edit contenteditable>x</div>
    <input id=send enterkeyhint=send><input id=check type=checkbox><input id=ro readonly>""") {
    onMain { web.requestFocus() }
    assertNull("no field", connection())
    assertFalse(onMain { web.onCheckIsTextEditor() })
    fun of(id: String): EditorInfo? {
      js("document.getElementById('$id').focus()")
      settled()
      waitFor("the field") { js("document.activeElement.id") == id }
      pace(100)
      val info = EditorInfo()
      return if (connection(info) == null) null else info
    }
    val text = InputType.TYPE_CLASS_TEXT
    val web = text or InputType.TYPE_TEXT_VARIATION_WEB_EDIT_TEXT
    val caps = InputType.TYPE_TEXT_FLAG_CAP_SENTENCES
    val correct = InputType.TYPE_TEXT_FLAG_AUTO_CORRECT or caps
    val expected = mapOf("text" to (web or correct), "email" to (text or InputType.TYPE_TEXT_VARIATION_WEB_EMAIL_ADDRESS),
      "number" to (InputType.TYPE_CLASS_NUMBER or InputType.TYPE_NUMBER_FLAG_DECIMAL or caps), "tel" to (InputType.TYPE_CLASS_PHONE or caps),
      "url" to (text or InputType.TYPE_TEXT_VARIATION_URI), "search" to (web or caps), "password" to (text or InputType.TYPE_TEXT_VARIATION_WEB_PASSWORD),
      "numeric" to (InputType.TYPE_CLASS_NUMBER or caps), "area" to (web or correct or InputType.TYPE_TEXT_FLAG_MULTI_LINE),
      "edit" to (web or correct or InputType.TYPE_TEXT_FLAG_MULTI_LINE), "check" to null, "ro" to null)
    assertEquals(expected, expected.keys.associateWith { of(it)?.inputType })
    assertEquals(EditorInfo.IME_ACTION_SEARCH, of("search")!!.imeOptions and EditorInfo.IME_MASK_ACTION)
    assertEquals(EditorInfo.IME_ACTION_SEND, of("send")!!.imeOptions and EditorInfo.IME_MASK_ACTION)
    assertEquals(EditorInfo.IME_ACTION_NEXT, of("text")!!.imeOptions and EditorInfo.IME_MASK_ACTION)
  }

  /** As a phone's WebView 159 answers for each of these. */
  @Test fun aFieldOrItsFormSaysWhatIsCapital() {
    val none = 0
    val sentences = InputType.TYPE_TEXT_FLAG_CAP_SENTENCES
    val words = InputType.TYPE_TEXT_FLAG_CAP_WORDS
    val characters = InputType.TYPE_TEXT_FLAG_CAP_CHARACTERS
    val fields = listOf("<input>" to sentences, "<input autocapitalize=off>" to none, "<input autocapitalize=none>" to none, "<input autocapitalize=on>" to sentences,
      "<input autocapitalize=WORDS>" to words, "<input autocapitalize=characters>" to characters, "<input autocapitalize=nonsense>" to sentences,
      "<input inputmode=email>" to sentences, "<input type=tel autocapitalize=words>" to words,
      "<input type=email autocapitalize=words>" to none, "<input type=url autocapitalize=sentences>" to none, "<input type=password autocapitalize=words>" to none,
      "<form autocapitalize=words><input></form>" to words, "<form autocapitalize=off><textarea></textarea></form>" to none,
      "<form autocapitalize=off><input autocapitalize=words></form>" to words,
      "<form autocapitalize=off><div contenteditable>x</div></form>" to sentences, "<div autocapitalize=off><input></div>" to sentences)
    page(fields.withIndex().joinToString("") { (i, f) -> "<section id=s$i>${f.first}</section>" }) {
      onMain { web.requestFocus() }
      val capitals = sentences or words or characters
      assertEquals(fields, fields.mapIndexed { i, f ->
        js("document.activeElement.blur()")
        waitFor("no field") { connection() == null }
        js("document.querySelector('#s$i input, #s$i textarea, #s$i [contenteditable]').focus()")
        val info = EditorInfo()
        waitFor("the field of ${f.first}") { connection(info) != null }
        f.first to (info.inputType and capitals)
      })
    }
  }

  /** An inputmode counts for text and a password alone; an address or a number is what its type says. As a phone's WebView 159 answers for each. */
  @Test fun aFieldIsWhatItsTypeSays() {
    val modes = listOf("", "none", "text", "search", "email", "url", "numeric", "decimal", "tel")
    val byMode = mapOf("email" to 0x40d1, "url" to 0x4011, "numeric" to 0x4002, "decimal" to 0x6002, "tel" to 0x4003)
    val expected = LinkedHashMap<String, Int>()
    for (m in modes) {
      for ((type, is_) in mapOf("email" to 0xd1, "url" to 0x11, "tel" to 0x4003, "number" to 0x6002)) expected["<input type=$type inputmode='$m'>"] = is_
      expected["<input type=password inputmode='$m'>"] = mapOf("email" to 0xd1, "url" to 0x11, "numeric" to 0x12)[m] ?: 0xe1
      expected["<input inputmode='$m'>"] = byMode[m] ?: if (m.isEmpty()) 0xc0a1 else 0x2c0a1
      expected["<input type=search inputmode='$m'>"] = byMode[m] ?: if (m.isEmpty()) 0x40a1 else 0x2c0a1
      expected["<textarea inputmode='$m'></textarea>"] = byMode[m] ?: 0x2c0a1
      expected["<div contenteditable inputmode='$m'>x</div>"] = byMode[m] ?: 0x2c0a1
    }
    val fields = expected.keys.toList()
    page(fields.withIndex().joinToString("") { (i, f) -> "<section id=s$i>$f</section>" }) {
      onMain { web.requestFocus() }
      val got = fields.withIndex().associate { (i, f) ->
        js("document.activeElement.blur()")
        waitFor("no field") { connection() == null }
        js("document.querySelector('#s$i input, #s$i textarea, #s$i [contenteditable]').focus()")
        val info = EditorInfo()
        waitFor("the field of $f") { connection(info) != null }
        f to info.inputType
      }
      assertEquals(emptyMap<String, String>(), expected.filter { (f, type) -> got[f] != type }.mapValues { (f, type) -> "%x, not %x".format(got[f], type) })
    }
  }

  /** A page's "show password" makes a text field of it: an input method is still not to learn it, whether that was before the first focus or since. */
  @Test fun aPasswordThatIsShownIsOneStill() = page("<input id=p type=password class=box style='top:40px'><input id=q type=password class=box style='top:110px'><input id=n type=password inputmode=numeric>") {
    val hidden = InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_VARIATION_WEB_PASSWORD
    val shown = InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_VARIATION_VISIBLE_PASSWORD
    fun type() = EditorInfo().let { if (connection(it) == null) null else it.inputType }
    onMain { web.requestFocus() }
    js("p.type = 'text'; p.focus()")
    waitFor("before its first focus") { type() == shown }
    tap(60f, 140f)
    waitFor("the other one") { type() == hidden && js("document.activeElement.id") == "q" }
    waitFor("the keyboard") { keyboard() }
    onMain { web.context.getSystemService(android.view.inputmethod.InputMethodManager::class.java).hideSoftInputFromWindow(web.windowToken, 0) }
    waitFor("no keyboard") { !keyboard() }
    js("q.type = 'text'")
    waitFor("as it is shown") { type() == shown }
    js("q.type = 'password'")
    waitFor("as it is hidden") { type() == hidden }
    pace(100)
    assertFalse("which is no reason for the keyboard", keyboard())
    js("n.type = 'text'; n.focus()")
    waitFor("a number") { type() == (InputType.TYPE_CLASS_NUMBER or InputType.TYPE_NUMBER_VARIATION_PASSWORD or InputType.TYPE_TEXT_FLAG_CAP_SENTENCES) }
  }

  /** What a recording leaves out: of an address or a number an input method hears, not that it is a password. */
  @Test fun aPasswordThatIsShownIsNotRecorded() {
    assumeTrue("apksim's recorder", onApksim)
    val modes = listOf("", "text", "email", "url", "numeric", "decimal", "tel")
    page(modes.withIndex().joinToString("") { (i, m) -> "<input id=p$i type=password inputmode='$m'>" } + "<input id=t>") {
      onMain { web.requestFocus() }
      val focused = Class.forName("dev.apksim.webview.Mac", false, WebView::class.java.classLoader).declaredMethods.single { it.name == "passwordFocused" }.apply { isAccessible = true }
      fun password(id: String): Any? {
        js("$id.focus()")
        waitFor("$id") { js("document.activeElement.id") == id }
        settled()
        return onMain { focused.invoke(null, web, false) }
      }
      for (i in modes.indices) {
        assertEquals("hidden, ${modes[i]}", true, password("p$i"))
        js("p$i.type = 'text'")
        settled()
        assertEquals("shown, ${modes[i]}", true, password("p$i"))
      }
      assertEquals("text", false, password("t"))
    }
  }

  /** As on a phone: the focus asks for the keyboard, also where the field had it a moment ago, and a change of the field does not. */
  @Test fun theKeyboardComesWithTheFocusNotWithAChange() = page("<input id=q inputmode=none class=box style='top:40px'><input id=e type=email inputmode=none class=box style='top:110px'>") {
    tap(60f, 70f)
    pace(100)
    assertFalse("inputmode=none", keyboard())
    js("q.inputMode = 'text'")
    pace(100)
    assertFalse("another inputmode", keyboard())
    js("q.blur(); q.focus()")
    waitFor("the keyboard, for the focus") { keyboard() }
    tap(60f, 140f)
    pace(100)
    assertTrue("an address has a keyboard whatever its inputmode", keyboard())
  }

  @Test fun anInputMethodEditsTheField() = page(form, "compositionstart compositionend input keydown") {
    js("addEventListener('keydown', e => say(e.keyCode))")
    tap(60f, 70f)
    val c = connection()!!
    onMain { c.commitText("hello ", 1) }
    settled()
    assertEquals("hello ", js("a.value"))
    assertEquals("keydown 229 input", log().replace("keydown!", "keydown"))  // not a trusted one here, as it is a script's: WebKit has no other
    js("lines = []")
    onMain { c.setComposingText("wor", 1); c.setComposingText("worl", 1) }
    settled()
    assertEquals("hello worl", js("a.value"))
    onMain { c.commitText("world", 1) }
    settled()
    assertEquals("hello world", js("a.value"))
    assertTrue(log(), log().contains("compositionstart") && log().endsWith("compositionend"))
    assertEquals("world", onMain { c.getTextBeforeCursor(5, 0).toString() })
    onMain { c.deleteSurroundingText(3, 0) }
    settled()
    assertEquals("hello wo", js("a.value"))
    onMain { c.setSelection(0, 5); c.commitText("bye", 1) }
    settled()
    assertEquals("bye wo", js("a.value"))
    onMain { c.setComposingRegion(4, 6); c.setComposingText("you", 1); c.finishComposingText() }
    settled()
    assertEquals("bye you", js("a.value"))
    js("a.value = 'the page'")
    js("a.dispatchEvent(new Event('input')); a.setSelectionRange(3, 3)")
    waitFor("the page's own change") { onMain { c.getTextBeforeCursor(9, 0).toString() == "the" && c.getTextAfterCursor(9, 0).toString() == " page" } }
    onMain { c.performEditorAction(EditorInfo.IME_ACTION_NEXT) }
    settled()
    assertEquals("Next", "p", js("document.activeElement.id"))
    js("lines = []")
    onMain { connection()!!.performEditorAction(EditorInfo.IME_ACTION_GO) }
    settled()
    assertTrue("Go: ${log()}", log().contains("submit"))
  }

  /** As Chromium: the way of the Tab key, to a field or a list of the same form (or of none, too), and a button that submits ends it. */
  @Test fun nextIsTheFieldTheTabKeyGoesTo() = page("") {
    val next = listOf("<input><input id=n>", "<input><select id=n><option>1</select>", "<input><textarea id=n></textarea>", "<input><div contenteditable id=n>x</div>", "<input type=url><input id=n>",
      "<input><button type=button>b</button><input id=n>", "<input><input type=checkbox><a href=x>a</a><input id=n>", "<input><form><input></form><input id=n>", "<form><input><button type=reset>r</button><input id=n></form>",
      "<form id=f><input></form><input><input form=f id=n>", "<input disabled><input tabindex=1 class=first><input tabindex=3><input id=n tabindex=2>") +
      // Within an editable element: a field, a button and the like are still on the way, and so is what a tabindex or a part that is not editable has.
      listOf("<input id=n>", "<select id=n><option>1</select>", "<textarea id=n></textarea>", "<button type=button id=n>b</button>", "<details><summary id=n>s</summary>x</details>", "<input type=checkbox id=n>", "<span contenteditable tabindex=0 id=n>x</span>",
        "<div contenteditable=false><div contenteditable id=n>x</div></div>").map { "<input><div contenteditable tabindex=-1>$it</div><input>" } +
      // A link and what is only editable, too, are a part of it.
      listOf("<a href=x>a</a>", "<span contenteditable>x</span>", "<span contenteditable=plaintext-only>x</span>").map { "<input><div contenteditable tabindex=-1>$it</div><input id=n>" } +
      listOf("<input><div contenteditable=plaintext-only id=n>x</div><input>", "<div contenteditable><input><span contenteditable>x</span></div><input id=n>")
    val none = listOf("<input>", "<input><button>b</button><input>", "<form><input><button>b</button><input></form>", "<form><input><input type=image alt=i><input></form>", "<input><input disabled>", "<input><input readonly>",
      "<dialog><input><button type=button>b</button></dialog><input>", "<input><details><summary>s</summary><input></details><button>b</button>", "<input><input type=date>", "<input><input tabindex=-1>", "<input><input style='display:none'>", "<input><input style='visibility:hidden'>", "<form><input></form><input>", "<input><form><input></form>")
    for (html in next + none) {
      load(html)
      js("document.querySelector('dialog')?.showModal(); 0")
      js("(document.querySelector('.first') || document.querySelector('input:enabled')).focus()")
      waitFor("the field of $html") { connection() != null }
      val info = EditorInfo()
      val c = connection(info)!!
      assertEquals(html, if (html in next) EditorInfo.IME_ACTION_NEXT else EditorInfo.IME_ACTION_GO, info.imeOptions and EditorInfo.IME_MASK_ACTION)
      if (html !in next) continue
      onMain { c.performEditorAction(EditorInfo.IME_ACTION_NEXT) }
      waitFor("the next one of $html") { js("document.activeElement.id") == "n" }
    }
  }

  /** What an input method deletes around the selection, which stays: as much as there is, in every kind of field. */
  @Test fun anInputMethodDeletesAroundTheCursor() = page("<input id=a class=box style='top:40px'><input id=m type=email class=box style='top:110px'>" +
    "<input id=n type=number class=box style='top:180px'><div id=d contenteditable class=box style='top:250px'></div>", "input") {
    fun into(id: String, y: Float, text: String): InputConnection {
      tap(60f, y)
      js("lines = []")
      return connection()!!.also { c -> onMain { c.commitText(text, 1) }; settled() }
    }
    var c = into("a", 70f, "hello world")
    onMain { c.setSelection(6, 11); c.deleteSurroundingText(1, 0) }
    settled()
    assertEquals("not what is selected", "helloworld 5 10", js("[a.value, a.selectionStart, a.selectionEnd].join(' ')"))
    assertEquals("and in the copy", "hello/world", onMain { "${c.getTextBeforeCursor(99, 0)}/${c.getSelectedText(0)}" })
    onMain { c.setSelection(5, 5); c.deleteSurroundingText(2, 3) }
    settled()
    assertEquals("helld 3 3", js("[a.value, a.selectionStart, a.selectionEnd].join(' ')"))
    assertEquals("the page hears of each", "input input input input", log())
    onMain { c.commitText("\uD83D\uDE00", 1); c.deleteSurroundingText(2, 0) }
    settled()
    assertEquals("an emoji is two", "helld", js("a.value"))
    val at = System.nanoTime()
    onMain { c.deleteSurroundingText(Int.MAX_VALUE, Int.MAX_VALUE) }
    settled()
    assertEquals("all", "", js("a.value"))
    c = into("m", 140f, "somebody@apksim.test")
    onMain { c.deleteSurroundingText(5, 0) }
    settled()
    assertEquals("somebody@apksim", js("m.value"))
    onMain { c.deleteSurroundingText(Int.MAX_VALUE, Int.MAX_VALUE) }
    settled()
    assertEquals("all of an address", "", js("m.value"))
    c = into("n", 210f, "12345")
    onMain { c.deleteSurroundingText(100_000, 100_000) }
    settled()
    assertEquals("all of a number", "", js("n.value"))
    c = into("d", 280f, "ab\uD83D\uDE00")
    onMain { c.deleteSurroundingText(2, 0) }
    settled()
    assertEquals("an emoji in text with elements", "ab", js("d.textContent"))
    js("d.innerHTML = 'one <b>two</b> three'; getSelection().setBaseAndExtent(d.querySelector('b').firstChild, 0, d.querySelector('b').firstChild, 3)")
    waitFor("the page's own change") { onMain { c.getSelectedText(0)?.toString() == "two" } }
    onMain { c.deleteSurroundingText(2, 3) }
    settled()
    assertEquals("ontworee two", js("d.textContent + ' ' + getSelection()"))
    onMain { c.deleteSurroundingText(Int.MAX_VALUE, Int.MAX_VALUE) }
    settled()
    assertEquals("two", js("d.textContent"))
    js("d.textContent = 'x'.repeat(20000)")
    onMain { c.deleteSurroundingText(Int.MAX_VALUE, Int.MAX_VALUE) }
    settled()
    assertEquals("all of a long text", "", js("d.textContent"))
    assertTrue("soon: ${(System.nanoTime() - at) / 1_000_000} ms", System.nanoTime() - at < 5_000_000_000)
  }

  /** The page may leave an input method's edit out, wholly or in part: what it asks back is the page's text. */
  @Test fun thePageHasTheLastWord() = page("<input id=a class=box style='top:40px' maxlength=5><input id=b class=box style='top:110px' oninput='value = value.replace(/[^0-9]/g, ``)'>" +
    "<input id=c class=box style='top:180px'><script>c.addEventListener('beforeinput', e => e.preventDefault())</script>") {
    fun text(c: InputConnection) = onMain { c.getTextBeforeCursor(99, 0).toString() }
    tap(60f, 70f)
    var c = connection()!!
    onMain { c.commitText("hello", 1) }
    settled()
    onMain { c.commitText("x", 1) }
    settled()
    assertEquals("maxlength", "hello hello", "${js("a.value")} ${text(c)}")
    tap(60f, 140f)
    c = connection()!!
    onMain { c.commitText("12", 1) }
    settled()
    onMain { c.commitText("a", 1) }
    settled()
    assertEquals("digits only", "12 12", "${js("b.value")} ${text(c)}")
    tap(60f, 210f)
    c = connection()!!
    onMain { c.commitText("no", 1) }
    settled()
    assertEquals("none", " ", "${js("c.value")} ${text(c)}")
  }

  @Test fun theKeyboardComesAndGoesWithTheField() = page(form) {
    js("a.focus()")
    settled()
    assertFalse("a field the page focuses before any touch", keyboard())
    js("a.blur()")
    tap(60f, 70f)
    waitFor("the keyboard") { keyboard() }
    js("document.activeElement.blur()")
    waitFor("no keyboard") { !keyboard() }
    js("p.focus()")
    waitFor("the keyboard, for a script after a touch") { keyboard() }
  }

  /** A page that goes while a view beside it is typed into leaves that one its keyboard. */
  @Test fun theKeyboardOfAnotherViewStays() = page(form, setUp = {
    (it.web.parent as LinearLayout).addView(EditText(it).apply { id = android.R.id.edit }, 0)
  }) {
    tap(60f, 70f)
    waitFor("the page's keyboard") { keyboard() }
    onMain {
      val edit = activity.findViewById<View>(android.R.id.edit)
      edit.requestFocus()
      context.getSystemService(InputMethodManager::class.java).showSoftInput(edit, 0)
    }
    settled()
    waitFor("the other view's") { keyboard() }
    load("<p>another page</p>")
    assertTrue("another page", keyboard())
    onMain { web.destroy() }
    assertTrue("no page", keyboard())
  }

  @Test fun theViewsFocusIsThePages() = page("<input id=a class=box style='top:40px'>", "focus blur", setUp = {
    (it.web.parent as LinearLayout).addView(EditText(it).apply { id = android.R.id.edit }, 0)
  }) {
    onMain { activity.findViewById<View>(android.R.id.edit).requestFocus() }
    waitFor("the page is without it") { js("document.hasFocus()") == false }
    tap(60f, 70f)
    assertTrue(onMain { web.hasFocus() })
    type("in")
    onMain { activity.findViewById<View>(android.R.id.edit).requestFocus() }
    waitFor("the page to lose it") { js("document.hasFocus()") == false }  // WebKit tells the page a moment later
    type("out")
    assertEquals("in", js("a.value"))
    assertEquals("out", onMain { activity.findViewById<EditText>(android.R.id.edit).text.toString() })
  }

  // ---------------------------------------------------------------- what a touch lets a page do

  @Test fun theClipboardIsTheDevices() = page("$form<button class=box style='top:360px' onclick=\"navigator.clipboard.writeText('from the page').then(() => say('wrote'), e => say(e.name))\">copy</button>" +
    "<button class=box style='top:430px' onclick=\"navigator.clipboard.readText().then(t => say('read ' + t), e => say(e.name)); say(document.execCommand('paste'))\">paste</button>") {
    val clipboard = context.getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager
    onMain { clipboard.setPrimaryClip(ClipData.newPlainText("", "from the app")) }
    tap(60f, 70f)
    key(KeyEvent.KEYCODE_V, KeyEvent.META_CTRL_ON)
    assertEquals("from the app", js("a.value"))
    tap(60f, 390f)
    waitFor("the copy") { onMain { clipboard.primaryClip?.getItemAt(0)?.text.toString() } == "from the page" }
    assertEquals("wrote", log())
    js("lines = []")
    tap(60f, 460f)
    assertEquals("a page cannot read it by itself", listOf("NotAllowedError", "false"), log().split(" ").sorted())
    tap(60f, 70f)
    key(KeyEvent.KEYCODE_A, KeyEvent.META_CTRL_ON)
    key(KeyEvent.KEYCODE_X, KeyEvent.META_CTRL_ON)
    assertEquals("", js("a.value"))
    waitFor("the cut") { onMain { clipboard.primaryClip?.getItemAt(0)?.text.toString() } == "from the app" }
    type("quick")
    onMain {
      clipboard.setPrimaryClip(ClipData.newPlainText("", "old"))
      // At once: the cut is on its way when the paste is pressed.
      for (code in intArrayOf(KeyEvent.KEYCODE_A, KeyEvent.KEYCODE_X, KeyEvent.KEYCODE_V))
        for (action in intArrayOf(KeyEvent.ACTION_DOWN, KeyEvent.ACTION_UP)) web.dispatchKeyEvent(KeyEvent(0, 0, action, code, 0, KeyEvent.META_CTRL_ON))
    }
    settled()
    assertEquals("quick", js("a.value"))
  }

  @Test fun aSelectIsADialog() = page("<select id=s class=box style='top:40px' onchange='say(value)'><option>one<option disabled>two<option>three</select>") {
    tap(60f, 70f)
    val choose = androidx.test.uiautomator.UiDevice.getInstance(instrumentation)
    val third = choose.wait(androidx.test.uiautomator.Until.findObject(androidx.test.uiautomator.By.text("three")), 5000)
    assertTrue("the list", third != null)
    third.click()
    waitFor("the choice") { log() == "three" }
    assertEquals("three", js("s.value"))
  }

  /** `settle` ends with the picture that has what the touch did in it. */
  @Test fun aTapIsDrawnOnceItIsSettled() = page("<div style='height:100vh' onclick='this.style.background = `#00f`'></div>") {
    tap(100f, 100f)
    assertEquals(Integer.toHexString(0xff0000ff.toInt()), Integer.toHexString(middle()))
  }

  /** A page that takes the place of one that ended counts its input from the start again (`settle` waits by that count). */
  @Test fun aTapIsDrawnInThePageAfterOneThatEnded() = page("<p>first</p>") {
    if (!onApksim) return@page
    repeat(8) { tap(100f, 100f + it) }
    onMain {
      // As when WebKit's process for the page ends (EV_CRASHED).
      val views = Class.forName("dev.apksim.webview.Mac", false, WebView::class.java.classLoader).getDeclaredField("views").apply { isAccessible = true }.get(null) as Map<*, *>
      for (v in views.values.toList()) (v as java.lang.ref.WeakReference<*>).get()?.let { it.javaClass.getDeclaredMethod("end").apply { isAccessible = true }.invoke(it) }
    }
    load("<div style='height:100vh' onclick='this.style.background = `#00f`'></div>")
    tap(100f, 100f)
    assertEquals(Integer.toHexString(0xff0000ff.toInt()), Integer.toHexString(middle()))
  }

  private fun middle() = onMain {
    val b = Bitmap.createBitmap(web.width, web.height, Bitmap.Config.ARGB_8888)
    web.draw(Canvas(b))
    b.getPixel(web.width / 2, web.height / 2)
  }

  /** The app goes on while its page is busy with a touch, and `settle` does not wait for good. */
  @Test fun aPageThatNeverAnswersHoldsNobodyUp() = page("<div class=box style='top:40px' onclick='const t = Date.now(); while (Date.now() < t + 9000);'></div>") {
    send(MotionEvent.ACTION_DOWN, 60f, 70f)
    send(MotionEvent.ACTION_UP, 60f, 70f)
    val at = System.nanoTime()
    onMain { }
    send(MotionEvent.ACTION_DOWN, 60f, 200f)
    send(MotionEvent.ACTION_UP, 60f, 200f)
    assertTrue("the app's main thread waited", System.nanoTime() - at < 2_000_000_000)
    settled()
    assertTrue("settle gave up first: ${(System.nanoTime() - at) / 1_000_000} ms", System.nanoTime() - at < 8_500_000_000)
    assertEquals("and the page still answers after it", 2.0, number("1 + 1"), 0.0)
  }

  /** As high as its page, as far as there is room, or always as high as the room: what is drawn is where the page has scrolled to. */
  @Test fun aViewWithThePagesSizeShowsWhereItIs() {
    for (weight in listOf(0f, 1f)) page("", setUp = {
      (it.web.parent as ViewGroup).removeView(it.web)
      it.setContentView(LinearLayout(it).apply {
        orientation = LinearLayout.VERTICAL
        addView(it.web, LinearLayout.LayoutParams(MATCH_PARENT, WRAP_CONTENT, weight))
      })
    }) {
      load("<body style='margin:0'><div style='width:200px;height:1000px;background:#f00'></div><div style='width:200px;height:2000px;background:#00f'></div>")
      fun colour() = onMain {
        val bitmap = Bitmap.createBitmap(1, 1, Bitmap.Config.ARGB_8888)
        web.draw(Canvas(bitmap).apply { translate(-web.scrollX - 20f, -web.scrollY - 200f) })
        bitmap.getPixel(0, 0).also { bitmap.recycle() }
      }
      waitFor("the top, weight $weight") { colour() == Color.RED }
      val room = onMain { web.height }
      onMain { web.scrollTo(0, (1500 * density).toInt()) }
      waitFor("further down, weight $weight") { colour() == Color.BLUE }
      load("<p>short</p>")
      if (weight == 0f) waitFor("as high as a short page after a long one") { onMain { web.height } < room / 2 }
    }
  }

  /** A page is as high as it would be as the first one, whatever was there before: 100vh is next to nothing in both. */
  @Test fun aPageAfterALongOneIsAsHighAsAFirstOne() {
    val page = "<div style='height:100vh'></div><div style='height:50px'></div>"
    page(page, setUp = {
      (it.web.parent as ViewGroup).removeView(it.web)
      it.setContentView(FrameLayout(it).apply { addView(it.web, FrameLayout.LayoutParams(MATCH_PARENT, WRAP_CONTENT)) })
    }) {
      waitFor("a small view") { onMain { web.height } in 1..(100 * density).toInt() }
      val first = onMain { web.height }
      repeat(10) {
        load("<div style='height:3000px'></div>")
        waitFor("a view as high as there is room, round $it") { onMain { web.height } > 300 * density }
        load(page)
        waitFor("as high as at first ($first), round $it") { onMain { web.height } == first }
      }
    }
  }

  /** In a HorizontalScrollView, longer than there is room and wider than the display: its right side is there to scroll to. */
  @Test fun aWideAndLongPageKeepsItsRightSide() {
    page("", setUp = {
      (it.web.parent as ViewGroup).removeView(it.web)
      it.setContentView(HorizontalScrollView(it).apply { addView(it.web, FrameLayout.LayoutParams(WRAP_CONTENT, WRAP_CONTENT)) })
    }) {
      load("<div style='width:1000px;height:3000px;background:#00f'></div>")
      waitFor("a view as wide as its page") { onMain { web.width } == (1000 * density).toInt() }
      assertTrue("no longer than there is room", onMain { web.height } < 3000 * density)
      val right = 900f * density  // (a Canvas has a density of its own)
      waitFor("its right side") {
        onMain {
          val bitmap = Bitmap.createBitmap(1, 1, Bitmap.Config.ARGB_8888)
          web.draw(Canvas(bitmap).apply { translate(-right, -20f) })
          bitmap.getPixel(0, 0).also { bitmap.recycle() } == Color.BLUE
        }
      }
    }
  }

  /** Longer than the view at one height of the layout and not at another: it settles on one, also while something on it moves. */
  @Test fun aPageThatFitsAtOneHeightOnlyKeepsItsLayout() {
    for ((weight, inset) in listOf(1f to 0, 0f to 0, 0f to 1)) page("", setUp = {
      (it.web.parent as ViewGroup).removeView(it.web)
      it.setContentView(LinearLayout(it).apply {
        orientation = LinearLayout.VERTICAL
        setPadding(0, inset, 0, 0)  // a room of odd height too
        addView(it.web, LinearLayout.LayoutParams(MATCH_PARENT, WRAP_CONTENT, weight))
      })
    }) {
      load("""<style>
          #tall { height: 3000px; animation: colours 1s infinite } @media (min-height: 300px) { #tall { height: 100px } }
          @keyframes colours { from { background: #f00 } to { background: #00f } }
        </style><div id=tall></div>""", "resize")
      Thread.sleep(1500)
      val before = number("lines.length")
      Thread.sleep(1500)
      assertEquals("resized again and again, weight $weight, inset $inset", before, number("lines.length"), 0.0)
    }
  }

  /** The same where the page decides the view's width as well, and has another one at each height. */
  @Test fun aPageOfTwoWidthsKeepsItsLayout() {
    page("", setUp = {
      (it.web.parent as ViewGroup).removeView(it.web)
      it.setContentView(HorizontalScrollView(it).apply { addView(it.web, FrameLayout.LayoutParams(WRAP_CONTENT, WRAP_CONTENT)) })
    }) {
      load("""<style>
          #tall { width: 200px; height: 3000px; animation: colours 1s infinite } @media (min-height: 300px) { #tall { width: 1000px; height: 100px } }
          @keyframes colours { from { background: #f00 } to { background: #00f } }
        </style><div id=tall></div>""", "resize")
      for (again in listOf(false, true)) {
        if (again) {  // and once more from the start for the page that takes its place
          val pages = finished.size
          onMain { web.reload() }
          waitFor("the page again") { finished.size > pages }
        }
        Thread.sleep(1500)
        val before = number("lines.length")
        Thread.sleep(1500)
        assertEquals("resized again and again", before, number("lines.length"), 0.0)
        val right = (number("document.getElementById('tall').offsetWidth") - 10).toFloat() * density
        val down = 50f * density  // (a Canvas has a density of its own)
        val colour = onMain {
          val bitmap = Bitmap.createBitmap(1, 1, Bitmap.Config.ARGB_8888)
          web.draw(Canvas(bitmap).apply { translate(-right, -down) })
          bitmap.getPixel(0, 0).also { bitmap.recycle() }
        }
        assertTrue("its right side at $right is drawn, again $again: ${Integer.toHexString(colour)}",
          Color.green(colour) == 0 && Color.red(colour) + Color.blue(colour) > 200)
      }
    }
  }

  /** A view that is wider or higher than the window its page is in (4096 pixels on Linux), and its page longer than it. */
  @Test fun aVeryLargeViewIsDrawnToItsEnd() {
    for ((width, height) in listOf(5000 to 1000, 600 to 5000)) {
      page("", setUp = {
        (it.web.parent as ViewGroup).removeView(it.web)
        val holder = FrameLayout(it).apply { addView(it.web, FrameLayout.LayoutParams(width, WRAP_CONTENT)) }
        it.setContentView(FrameLayout(it).apply { addView(holder, FrameLayout.LayoutParams(width, height)) })
      }) {
        load("""<style>body { margin: 0 } div { background: #f00; width: ${width / density}px; height: ${(height + 1000) / density}px }</style><div></div>""")
        waitFor("a view of $width x $height") { onMain { web.width == width && web.height == height } }
        val x = width - 10f
        val y = height - 10f
        var colour = 0
        val drawn = runCatching {
          waitFor("its end to be drawn") {
            colour = onMain {
              val bitmap = Bitmap.createBitmap(1, 1, Bitmap.Config.ARGB_8888)
              web.draw(Canvas(bitmap).apply { translate(-x, -y) })
              bitmap.getPixel(0, 0).also { bitmap.recycle() }
            }
            colour == Color.RED
          }
        }
        assertTrue("$width x $height at $x, $y: ${Integer.toHexString(colour)}", drawn.isSuccess)
      }
    }
  }

  /** A page whose height is partly the view's (100vh): with more room, higher or wider, the view is as high as it would have been at first. */
  @Test fun aViewThatGetsMoreRoomIsMeasuredAgain() {
    for ((width, height) in listOf(400 to 1700, 800 to 1000)) {
      lateinit var holder: FrameLayout
      page("", setUp = {
        (it.web.parent as ViewGroup).removeView(it.web)
        holder = FrameLayout(it).apply { addView(it.web, FrameLayout.LayoutParams(MATCH_PARENT, WRAP_CONTENT)) }
        it.setContentView(FrameLayout(it).apply { addView(holder, FrameLayout.LayoutParams(400, 1000)) })
      }) {
        load("""<style>body { margin: 0 } #a { height: 100vh } #b { height: ${1600 / density}px } @media (min-width: ${600 / density}px) { #b { height: ${600 / density}px } }</style>
          <div id=a></div><div id=b></div>""")
        waitFor("as high as there is room") { onMain { web.height } == 1000 }
        Thread.sleep(500)
        onMain { holder.layoutParams = FrameLayout.LayoutParams(width, height) }
        val page = if (width == 400) 1600 else 600
        waitFor("as high as its page, $width x $height") { onMain { web.height } in page..page + 10 }
      }
    }
  }

  /** The same where only the layout for the other width has such a part. */
  @Test fun aViewOfAnotherWidthIsMeasuredAgain() = inRoomOf(1000) { holder ->
    onMain { holder.layoutParams = FrameLayout.LayoutParams(400, 1000) }
    waitFor("the smaller width") { onMain { web.width } == 400 }
    load("""<style>#a { height: 3000px } #b { height: 50px } @media (min-width: ${600 / density}px) { #a { height: 100vh } }</style><div style='overflow:hidden'><div id=a></div><div id=b></div></div>""")
    waitFor("as high as there is room") { onMain { web.height } == 1000 }
    Thread.sleep(500)
    onMain { holder.layoutParams = FrameLayout.LayoutParams(800, 1000) }
    waitFor("as high as its page") { onMain { web.height } in 50..(60 * density).toInt() }
  }

  private fun inRoomOf(height: Int, block: (FrameLayout) -> Unit) {
    lateinit var holder: FrameLayout
    page("", setUp = {
      (it.web.parent as ViewGroup).removeView(it.web)
      holder = FrameLayout(it).apply { addView(it.web, FrameLayout.LayoutParams(MATCH_PARENT, WRAP_CONTENT)) }
      it.setContentView(FrameLayout(it).apply { addView(holder, FrameLayout.LayoutParams(600, height)) })
    }) { block(holder) }
  }

  /** The same where nothing at the top of the page tells that it has another height at the view's. */
  @Test fun aViewThatGetsMoreRoomForAllOfItsPage() = inRoomOf(1000) { holder ->
    load("<div style='height:${1600 / density}px;background:#f00'></div><div style='height:100vh'></div>")
    waitFor("as high as there is room") { onMain { web.height } == 1000 }
    Thread.sleep(500)
    onMain { holder.layoutParams = FrameLayout.LayoutParams(600, 1700) }
    waitFor("as high as its page") { onMain { web.height } in 1600..1610 }
    Thread.sleep(1000)
    assertTrue("and stays so: ${onMain { web.height }}", onMain { web.height } in 1600..1610)
  }

  /** A longer page after a short one, with room for it: no other height on the way. */
  @Test fun aPageThatGrowsWhereThereIsRoomKeepsItsLayout() = inRoomOf(1700) {
    repeat(6) { round ->
      load("<div style='height:${200 / density}px'></div>")
      waitFor("a small view, round $round") { onMain { web.height } in 200..204 }
      val heights = CopyOnWriteArrayList<Int>()
      val listener = View.OnLayoutChangeListener { _, _, top, _, bottom, _, _, _, _ -> heights += bottom - top }
      onMain { web.addOnLayoutChangeListener(listener) }
      load("<div style='height:100vh'></div><div style='height:${600 / density}px'></div>", "resize")
      Thread.sleep(700)
      onMain { web.removeOnLayoutChangeListener(listener) }
      assertTrue("round $round: $heights, ${log()}", onMain { web.height } in 600..606 && heights.all { it <= 606 })
    }
  }

  /** On a Mac, and maybe on a device, a page's window grows with a view as high as the page. apksim on Linux keeps it at one pixel. */
  private val windowStays by lazy {
    runCatching { Class.forName("dev.apksim.HostOs", false, WebView::class.java.classLoader).getField("MAC").getBoolean(null) }.getOrDefault(true).not()
  }

  /** What a page adds to itself where there is room, without an end in a ScrollView: the view follows, and on Linux its window stays as it is. */
  @Test fun aPageThatAddsToItselfIsNotResized() {
    for ((scrolls, fills) in listOf(true to false, true to true, false to false)) page("", setUp = {
      (it.web.parent as ViewGroup).removeView(it.web)
      it.setContentView((if (scrolls) ScrollView(it).apply { isFillViewport = fills } else FrameLayout(it)).apply { addView(it.web, FrameLayout.LayoutParams(MATCH_PARENT, WRAP_CONTENT)) })
    }) {
      load("<style>div { height: 60px; background: #f00 }</style><div></div>", "resize")
      if (!fills) waitFor("the first height, scrolls $scrolls") { onMain { web.height } in 1..(100 * density).toInt() }
      Thread.sleep(500)
      val before = js("lines.length + ' ' + innerHeight")  // (at the top, as a page is measured where its picture changes)
      val rounds = if (scrolls) 20 else 8  // 1260 and 540 of the page's pixels: longer than the display, and not
      for (i in 1..rounds) {
        js("document.body.prepend(document.createElement('div')); document.body.firstChild.style.background = 'hsl(${i * 40} 100% 50%)'; ''")
        waitFor("higher, scrolls $scrolls, round $i") { onMain { web.height } >= (60 * (i + 1) * density).toInt() }
      }
      Thread.sleep(500)
      if (windowStays) assertEquals("resizes and height, scrolls $scrolls, fills $fills", before, js("lines.length + ' ' + innerHeight"))
    }
  }

  /** As [aPageThatFitsAtOneHeightOnlyKeepsItsLayout], where the page changes a while after its window does. */
  @Test fun aPageThatChangesLateKeepsItsLayout() = inRoomOf(1700) {
    load("""<style>#tall { animation: colours 1s infinite } @keyframes colours { from { background: #f00 } to { background: #00f } }</style><div id=tall style='height:3000px'></div><script>
      let timer; addEventListener('resize', () => { say('resize'); clearTimeout(timer); timer = setTimeout(() => { tall.style.height = innerHeight > 300 ? '100px' : '3000px' }, 60) })
      dispatchEvent(new Event('resize'))</script>""")
    Thread.sleep(3000)
    val before = number("lines.length")
    Thread.sleep(1500)
    assertEquals("resized again and again", before, number("lines.length"), 0.0)
    drag(100f, 300f, 100f, 200f)
    Thread.sleep(1500)
    val height = onMain { web.height }
    val colour = onMain {
      val bitmap = Bitmap.createBitmap(1, 1, Bitmap.Config.ARGB_8888)
      web.draw(Canvas(bitmap).apply { translate(-100f, -web.scrollY - (height / 2f).coerceAtMost(150f)) })
      bitmap.getPixel(0, 0).also { bitmap.recycle() }
    }
    assertTrue("drawn after a touch, $height high: ${Integer.toHexString(colour)}", Color.green(colour) == 0 && Color.red(colour) + Color.blue(colour) > 200)
  }

  /** The same of a page without a doctype, whose height is not at least its window's. */
  @Test fun aPageWithoutADoctypeKeepsItsLayout() = inRoomOf(1700) {
    onMain {
      web.loadDataWithBaseURL("https://webview.apksim.test/quirks.html", """<body style='margin:0'><style>#tall { height: 3000px; background: #f00 } @media (min-height: 300px) { #tall { height: 100px } }</style>
        <div id=tall></div><script>window.lines = []; addEventListener('resize', () => lines.push(innerHeight))</script>""", "text/html", "utf-8", null)
    }
    Thread.sleep(3000)
    val before = number("lines.length")
    Thread.sleep(1500)
    assertEquals("resized again and again", before, number("lines.length"), 0.0)
  }

  /** A tap below the first pixel makes the page's window higher for a moment (Linux): that is not the page's height. */
  @Test fun aTapDoesNotChangeTheLayout() = page("", setUp = {
    (it.web.parent as ViewGroup).removeView(it.web)
    it.setContentView(LinearLayout(it).apply {
      orientation = LinearLayout.VERTICAL
      addView(it.web, LinearLayout.LayoutParams(MATCH_PARENT, WRAP_CONTENT, 1f))
    })
  }) {
    load("<style>body { margin: 0 }</style><div style='height:100vh'></div><div id=foot style='height:50px;background:#f00'></div>")
    Thread.sleep(500)
    val before = number("window.innerHeight")
    repeat(5) {
      tap(100f, 400f + it)
      Thread.sleep(300)
      assertEquals("the height it is laid out for, tap $it", before, number("window.innerHeight"), 0.0)
    }
  }

  /** Made as high as its page once that is there: as high as if it had been so from the start. */
  @Test fun aViewThatTakesThePagesHeightLater() = page("<div style='height:100vh'></div><div style='height:50px'></div>", setUp = {
    (it.web.parent as ViewGroup).removeView(it.web)
    it.setContentView(FrameLayout(it).apply { addView(it.web, FrameLayout.LayoutParams(MATCH_PARENT, MATCH_PARENT)) })
  }) {
    settled()
    onMain { web.layoutParams = web.layoutParams.apply { height = WRAP_CONTENT } }
    waitFor("a small view") { onMain { web.height } in 1..(100 * density).toInt() }
  }
}

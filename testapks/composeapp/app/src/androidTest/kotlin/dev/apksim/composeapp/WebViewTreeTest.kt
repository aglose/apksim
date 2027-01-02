package dev.apksim.composeapp

import android.content.Context
import android.content.Intent
import android.graphics.Rect
import android.os.Build
import android.os.Bundle
import android.os.SystemClock
import android.text.InputType
import android.view.accessibility.AccessibilityNodeInfo
import android.view.accessibility.AccessibilityNodeInfo.AccessibilityAction
import android.webkit.WebView
import android.webkit.WebViewClient
import androidx.test.core.app.ActivityScenario
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import androidx.test.uiautomator.By
import androidx.test.uiautomator.BySelector
import androidx.test.uiautomator.UiDevice
import androidx.test.uiautomator.UiSelector
import androidx.test.uiautomator.Until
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
 * A page's elements are nodes of its WebView, as UiAutomation, UiAutomator and a screen reader read them. The rules are Chromium's
 * for Android. As [WebViewPageTest], only with `-e webview true`.
 */
@RunWith(AndroidJUnit4::class)
class WebViewTreeTest {
  private val instrumentation = InstrumentationRegistry.getInstrumentation()
  private val context: Context = instrumentation.targetContext
  private val onApksim = Build.FINGERPRINT == "robolectric"
  private lateinit var web: WebView

  @get:Rule val timeout: Timeout = Timeout.seconds(60)

  @Before fun needsAWebView() = assumeTrue("no -e webview true", InstrumentationRegistry.getArguments().getString("webview") == "true")

  /** A page whose body is [body]; its last element says `done`, so that a tree with that has the whole page. */
  private fun page(body: String, block: () -> Unit) {
    ActivityScenario.launch<WebViewActivity>(Intent(context, WebViewActivity::class.java).putExtra("blank", true)).use { scenario ->
      scenario.onActivity {
        web = it.web
        web.webViewClient = WebViewClient()
      }
      load(body)
      block()
    }
  }

  private fun load(body: String) {
    val html = "<!doctype html><meta name=viewport content='width=device-width'><title>Tree</title><style>body { margin: 0; font: 16px sans-serif }</style>$body<p id=done>done</p>"
    instrumentation.runOnMainSync { web.loadDataWithBaseURL("https://tree.apksim.test/", html, "text/html", "utf-8", null) }
    node("done")
  }

  private fun all(from: AccessibilityNodeInfo? = instrumentation.uiAutomation.rootInActiveWindow): List<AccessibilityNodeInfo> =
    if (from == null) emptyList() else listOf(from) + (0 until from.childCount).mapNotNull { from.getChild(it) }.flatMap { all(it) }

  private fun <T : Any> until(what: String, get: () -> T?): T {
    val end = System.nanoTime() + 10_000_000_000
    while (true) {
      get()?.let { return it }
      if (System.nanoTime() >= end) throw AssertionError("timed out waiting for $what in:\n" + all().joinToString("\n") { said(it) })
      pace(20)
    }
  }

  /** Real time for the page and as much of the app's, whose clock a test run moves by itself. */
  private fun pace(ms: Long) {
    if (onApksim) SystemClock.sleep(ms)
    Thread.sleep(ms)
  }

  private fun node(id: String, ok: (AccessibilityNodeInfo) -> Boolean = { true }) =
    until("$id") { all().firstOrNull { it.viewIdResourceName == id && ok(it) } }

  private fun gone(id: String) = until("no $id") { if (all().none { it.viewIdResourceName == id }) Unit else null }

  private fun said(n: AccessibilityNodeInfo) = listOf(n.className.toString().substringAfterLast('.'), n.viewIdResourceName ?: "-", n.text ?: "-", n.contentDescription ?: "-", n.hintText ?: "-").joinToString("|")

  /** The page's nodes, without those of the view, the page itself and `done`. */
  private fun page() = all().filter { it.extras.containsKey("AccessibilityNodeInfo.chromeRole") }.drop(1).filter { it.viewIdResourceName != "done" }.map { said(it) }

  private fun bounds(n: AccessibilityNodeInfo) = Rect().also { n.getBoundsInScreen(it) }

  private fun AccessibilityNodeInfo.act(action: AccessibilityAction, args: Bundle? = null) = assertTrue("$action", performAction(action.id, args))

  @Test fun aPageIsToldAsOnADevice() = page(
    """
    <h1 id=heading>Pay with a code</h1><div id=amount aria-label=Amount>R$ 123,45</div>
    <p id=countdown>Expires in <span id=value>05:00</span></p><button id=copy aria-label='Copy code'><b>Co</b>py</button>
    <p id=status role=status>Not copied</p><a id=terms href='/terms'>Terms</a>
    <label for=name>Payer</label><input id=name placeholder='As on the card' value=Ada><input id=secret type=password value=abcd aria-label=PIN>
    <input id=agree type=checkbox checked aria-label=Agree><select id=card aria-label=Card><option>Visa<option selected>Elo</select>
    <img id=logo src='data:,' alt=Logo><img src='data:,' alt=''><div><div>In two boxes</div></div>
    """,
  ) {
    assertEquals(
      """
      TextView|heading|Pay with a code|-|-
      TextView|amount|R$ 123,45|-|-
      View|countdown|-|-|-
      TextView|-|Expires in |-|-
      TextView|value|05:00|-|-
      Button|copy|Copy code|-|-
      View|status|Not copied|-|-
      View|terms|-|Terms|-
      TextView|-|Terms|-|-
      View|-|Payer|-|-
      EditText|name|Ada|-|Payer As on the card
      EditText|secret|••••|-|PIN
      CheckBox|agree|Agree|-|-
      Spinner|card|Elo|-|Card
      Image|logo|Logo|-|-
      TextView|-|In two boxes|-|-
      """.trimIndent(),
      page().joinToString("\n"),
    )
    val all = all().associateBy { it.viewIdResourceName }
    fun of(id: String) = all.getValue(id)
    assertTrue(of("heading").isHeading)
    assertTrue(of("copy").isClickable && !of("heading").isClickable)
    assertTrue(of("name").isEditable && !of("name").isPassword && of("secret").isPassword)
    assertTrue(of("agree").isCheckable && of("agree").isChecked)
    assertEquals("https://tree.apksim.test/terms", of("terms").extras.getCharSequence("AccessibilityNodeInfo.targetUrl"))
  }

  @Test fun aPasswordStaysMaskedWhateverItsRole() = page(
    """
    <input id=combo type=password role=combobox value=1234>
    <input id=slider type=password role=slider value=1234>
    <input id=spin type=password role=spinbutton value=1234>
    <input id=editable type=password contenteditable=true value=1234>
    """,
  ) {
    for (id in listOf("combo", "slider", "spin", "editable")) {
      val field = node(id)
      assertEquals(id, "••••", field.text)
      assertTrue(id, field.isEditable && field.isPassword)
      assertNull(id, field.rangeInfo)
    }
  }

  @Test fun whatIsHiddenIsNotTold() = page(
    """
    <div style='display:none'>none</div><div style='visibility:hidden'>hidden <b style='visibility:visible'>but this</b></div><div aria-hidden=true>aria</div>
    <div inert>inert</div><details><summary>More</summary>closed</details><details open><summary>Less</summary>open</details><script>1</script><template>t</template><input type=hidden value=h>
    <span style='position:absolute;width:1px;height:1px;overflow:hidden'>for readers</span>
    """,
  ) {
    val texts = all().mapNotNull { it.text?.toString() }
    for (t in listOf("but this", "More", "Less", "open", "for readers")) assertTrue("$t in $texts", t in texts)
    for (t in listOf("none", "hidden ", "aria", "inert", "closed", "1", "t", "h")) assertFalse("$t in $texts", t in texts)
  }

  @Test fun framesAndShadowRootsAreInIt() = page(
    """
    <iframe style='position:absolute;left:50px;top:100px;width:200px;height:100px;border:0' srcdoc="<body style='margin:0'><button id=framed style='position:absolute;left:10px;top:20px;width:80px;height:40px'>Framed</button>"></iframe>
    <div id=host></div><script>host.attachShadow({mode: 'open'}).innerHTML = '<button id=shadow>Shadow</button><slot></slot>'; host.append('slotted')</script>
    """,
  ) {
    val framed = node("framed")
    val density = context.resources.displayMetrics.density
    val at = IntArray(2).also { web.getLocationOnScreen(it) }
    val want = Rect(60, 120, 140, 160)
    assertEquals(Rect((want.left * density).toInt() + at[0], (want.top * density).toInt() + at[1], (want.right * density).toInt() + at[0], (want.bottom * density).toInt() + at[1]), bounds(framed))
    assertEquals("Shadow", node("shadow").text)
    assertTrue(all().any { it.text == "slotted" })
  }

  /** `form.title` is the field of that name: it threw, and the page had no tree at all (a search form of a large site). */
  @Test fun aFormsFieldsMayHaveTheNamesOfItsProperties() = page(
    "<form id=search aria-label=Search>" + listOf("title", "id", "tabIndex", "labels", "disabled", "value", "childNodes", "shadowRoot").joinToString("") { "<input name=$it id=f-$it>" } + "</form><svg width=20 height=20><a href='/x' id=drawn><title>Drawn</title><rect width=20 height=20 /></a></svg>",
  ) {
    assertEquals(8, all().count { it.isEditable })
    assertEquals("Search", node("search").text)
  }

  @Test fun aLargePageHasABoundedTree() = page(
    """<input id=long><script>document.getElementById('long').value = 'x'.repeat(65535) + '😀end'</script>""",
  ) {
    assertEquals(65535, node("long").text.length)  // the cut would split the emoji
    instrumentation.runOnMainSync {
      web.evaluateJavascript("""
        for (let i = 0; i < 20; i++) document.body.appendChild(document.getElementById('long').cloneNode(true));
        document.body.insertAdjacentHTML('beforeend', '<input type=password value=1234>');
      """, null)
    }
    val fields = until("the copies and password") { all().filter { it.isEditable }.takeIf { it.size == 22 } }
    assertTrue(fields.sumOf { it.text?.length ?: 0 } in 1_000_000..1_048_576)
    assertTrue(fields.last().isPassword)
    assertEquals(InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_VARIATION_WEB_PASSWORD, fields.last().inputType)
  }

  @Test fun theTreeFollowsThePage() = page("<p id=a>one</p><p id=b>stays</p><div id=c></div>") {
    fun js(script: String) = instrumentation.runOnMainSync { web.evaluateJavascript(script, null) }
    js("a.textContent = 'two'")
    node("a") { it.text == "two" }
    js("b.remove()")
    gone("b")
    js("c.attachShadow({mode: 'open'}).innerHTML = '<p id=in>in</p>'; c.setAttribute('x', 1)")
    node("in")
    js("c.shadowRoot.getElementById('in').textContent = 'changed'")
    node("in") { it.text == "changed" }
  }

  /** A script that sets a property says nothing: no mutation and no event. */
  @Test fun whatAScriptSetsIsRead() = page("<input id=field value=old><input id=box type=checkbox>") {
    node("field") { it.text == "old" }
    pace(300)
    instrumentation.runOnMainSync { web.evaluateJavascript("field.value = 'new'; box.checked = true", null) }
    node("field") { it.text == "new" }
    node("box") { it.isChecked }
  }

  @Test fun theSpaceBetweenInlineElementsIsRead() = page(
    "<button id=a><span>Sign</span> <span>in</span></button><button id=b><b>Sign </b> <i>out</i></button><button id=c><b>on</b><i>line</i></button><button id=d><span>a<span> <b>b</b> </span>c</span></button><button id=e><span>Sign</span> <span> up</span></button>",
  ) {
    assertEquals(listOf("Sign in", "Sign out", "online", "a b c", "Sign up"), listOf("a", "b", "c", "d", "e").map { node(it).text.toString() })
  }

  @Test fun theFirstLegendOfADisabledFieldsetIsEnabled() = page(
    "<fieldset disabled><legend><input id=on type=checkbox></legend><input id=off><legend><input id=second type=checkbox></legend></fieldset>",
  ) {
    assertEquals(listOf(true, false, false), listOf("on", "off", "second").map { node(it).isEnabled })
    node("on").act(AccessibilityAction.ACTION_CLICK)
    node("on") { it.isChecked }
  }

  /** The view goes on below what it is in. */
  @Test fun whatTheViewsParentCutsOffIsOffTheScreen() = page("<button id=top style='display:block;height:40px'>top</button><div style='height:200px'></div><button id=low style='display:block;height:40px'>low</button>") {
    instrumentation.runOnMainSync {
      val parent = web.parent as android.view.ViewGroup
      val density = web.resources.displayMetrics.density
      val at = web.layoutParams
      parent.removeView(web)
      parent.addView(android.widget.FrameLayout(web.context).apply { addView(web, android.widget.FrameLayout.LayoutParams(-1, (400 * density).toInt())) }, 0, at.apply { height = (100 * density).toInt() })
    }
    node("low") { bounds(it).isEmpty && it.extras.getBoolean("AccessibilityNodeInfo.offscreen") }
    node("top") { !bounds(it).isEmpty }
  }

  @Test fun whatIsScrolledAwayHasNoArea() = page(
    "<div id=list style='height:100px;overflow:auto'><p id=top style='margin:0;height:40px'>top</p><div style='height:600px'></div><p id=end>end</p></div><div style='height:3000px'></div><button id=below onclick=\"this.textContent = 'clicked'\">below</button>",
  ) {
    // A replay may expect only the labels in view, even though UiAutomation can find both.
    fun journeySees(shown: String, hidden: String) {
      if (!onApksim) return
      val texts = Class.forName("dev.apksim.Journey", false, WebView::class.java.classLoader).getDeclaredMethod("texts").apply { isAccessible = true }
      lateinit var labels: List<*>
      instrumentation.runOnMainSync { labels = texts.invoke(null) as List<*> }
      assertTrue("$shown in $labels", shown in labels)
      assertFalse("$hidden in $labels", hidden in labels)
    }
    assertTrue(node("end").let { bounds(it).isEmpty && it.extras.getBoolean("AccessibilityNodeInfo.offscreen") })
    assertFalse(bounds(node("top")).isEmpty)
    journeySees("top", "end")
    node("list").act(AccessibilityAction.ACTION_SCROLL_FORWARD)
    node("top") { bounds(it).isEmpty }
    assertTrue(node("list").actionList.contains(AccessibilityAction.ACTION_SCROLL_BACKWARD))
    assertTrue(bounds(node("below")).isEmpty)
    node("below").act(AccessibilityAction.ACTION_CLICK)
    node("below") { it.text == "clicked" }
    node("below").act(AccessibilityAction.ACTION_SHOW_ON_SCREEN)
    node("below") { !bounds(it).isEmpty }
    journeySees("clicked", "top")
    until<Unit>("the view's own scroll") { if (web.scrollY > 0) Unit else null }
  }

  @Test fun anAccessibilityClickActivatesThePage() = page(
    """<button id=go onfocus="this.textContent = 'focus ' + navigator.userActivation.isActive"
       onclick="this.textContent = 'click ' + navigator.userActivation.isActive">Go</button>""",
  ) {
    node("go").act(AccessibilityAction.ACTION_FOCUS)
    assertEquals("focus false", node("go") { it.text.startsWith("focus") }.text)
    node("go").act(AccessibilityAction.ACTION_CLICK)
    assertEquals("click true", node("go") { it.text.startsWith("click") }.text)
  }

  @Test fun actionsReachThePage() = page(
    "<input id=field value=old><input id=box type=checkbox><button id=off disabled>off</button><p id=log></p><script>for (const t of ['input', 'change', 'focusin']) addEventListener(t, e => log.textContent += t + ':' + e.target.id + ' ')</script>",
  ) {
    node("field").act(AccessibilityAction.ACTION_SET_TEXT, Bundle().apply { putCharSequence(AccessibilityNodeInfo.ACTION_ARGUMENT_SET_TEXT_CHARSEQUENCE, "José's \"ção\" \\ 😀") })
    node("field") { it.text == "José's \"ção\" \\ 😀" && it.isFocused }
    node("log") { it.text.contains("focusin:field input:field") }
    node("box").act(AccessibilityAction.ACTION_CLICK)
    node("box") { it.isChecked }
    assertFalse(node("off").performAction(AccessibilityNodeInfo.ACTION_CLICK))
    node("field").act(AccessibilityAction.ACTION_SET_TEXT)
    node("field") { it.text.isNullOrEmpty() }
  }

  /** As a test of an app does it: UiAutomator's own waits, its clicks at the element's place, and its search. */
  @Test fun uiAutomatorFindsAndTaps() {
    val device = UiDevice.getInstance(instrumentation)
    ActivityScenario.launch<WebViewActivity>(Intent(context, WebViewActivity::class.java).putExtra("blank", true)).use { scenario ->
      scenario.onActivity {
        web = it.web
        web.loadDataWithBaseURL("https://tree.apksim.test/", "<button id=pay onclick=\"this.textContent = 'Paid'\">Pay</button><input id=who aria-label=Who>", "text/html", "utf-8", null)
      }
      fun has(what: BySelector) = assertTrue("$what in:\n" + all().joinToString("\n") { said(it) }, device.wait(Until.hasObject(what), 10_000))
      has(By.text("Pay").clazz("android.widget.Button"))
      device.findObject(By.res("pay")).click()
      has(By.res("pay").text("Paid"))
      device.findObject(UiSelector().resourceId("who")).setText("Ada")
      has(By.res("who").text("Ada"))
    }
  }

  @Test fun aNodeOfThePageBeforeIsNoneOfThisOne() = page("<button id=old>old</button>") {
    val old = node("old")
    load("<button id=new onclick=\"this.textContent = 'clicked'\">new</button>")
    node("new")
    assertNull(all().firstOrNull { it.viewIdResourceName == "old" })
    assertFalse(old.performAction(AccessibilityNodeInfo.ACTION_CLICK))
    pace(200)
    assertEquals("new", node("new").text)
  }
}

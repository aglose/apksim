package dev.apksim.composeapp

import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.view.View
import android.view.ViewGroup.LayoutParams.MATCH_PARENT
import android.view.ViewGroup.LayoutParams.WRAP_CONTENT
import android.webkit.CookieManager
import android.webkit.JavascriptInterface
import android.webkit.JsResult
import android.webkit.WebChromeClient
import android.webkit.WebResourceError
import android.webkit.WebResourceRequest
import android.webkit.WebResourceResponse
import android.webkit.WebView
import android.webkit.WebViewClient
import android.widget.FrameLayout
import android.widget.HorizontalScrollView
import android.widget.ScrollView
import android.widget.Toast
import androidx.test.core.app.ActivityScenario
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import java.io.File
import java.net.DatagramPacket
import java.net.DatagramSocket
import java.net.InetAddress
import java.net.ServerSocket
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicReference
import kotlin.concurrent.thread
import kotlin.math.abs
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.rules.Timeout
import org.junit.runner.RunWith

/**
 * On a Mac WebKit's page process hands a script's cookie on by itself, and on a busy one 1 or 2 of 2000 have come late (issue 1797).
 * The ART engine has a WebView only on a Mac, and tells an app that its system is Linux.
 */
internal val cookiesMayBeLate =
  System.getProperty("os.name").orEmpty().startsWith("Mac") || android.os.Build.FINGERPRINT.startsWith("apksim/standalone/")

/**
 * Pages from memory in a WebView (issue 903): loads and their callbacks, the page's script, evaluateJavascript, a
 * @JavascriptInterface, the view's bounds and pixels, and loads that fail. Only with `-e webview true`
 * (scripts/webview-check.py): the Linux image has no WebView provider. The cases named noNetwork hold for apksim as it
 * is now, not for a device, which has a network.
 */
@RunWith(AndroidJUnit4::class)
class WebViewPageTest {
  private val instrumentation = InstrumentationRegistry.getInstrumentation()
  private val context = instrumentation.targetContext
  private val views = ArrayList<WebView>()

  /** What the clients heard, in order. */
  private val heard = CopyOnWriteArrayList<String>()
  private val offMain = CopyOnWriteArrayList<String>()
  @Volatile private var override: (String) -> Boolean = { false }
  @Volatile private var progressed: (WebView, Int) -> Unit = { _, _ -> }

  @get:Rule val timeout: Timeout = Timeout.seconds(120)

  @Before fun needsAWebView() = assumeTrue("no -e webview true", InstrumentationRegistry.getArguments().getString("webview") == "true")

  @After fun destroy() = onMain { for (v in views) v.destroy() }

  private fun <T> onMain(block: () -> T): T {
    val result = AtomicReference<Result<T>>()
    instrumentation.runOnMainSync { result.set(runCatching(block)) }
    return result.get().getOrThrow()
  }

  private fun waitFor(what: String, condition: () -> Boolean) {
    val deadline = System.nanoTime() + 15_000_000_000
    while (!condition()) {
      if (System.nanoTime() >= deadline) throw AssertionError("timed out waiting for $what; heard $heard")
      Thread.sleep(20)
    }
  }

  private fun hear(event: String) {
    heard += event
    if (Looper.myLooper() != Looper.getMainLooper()) offMain += event
  }

  private fun web(into: WebView? = null): WebView = onMain {
    val web = into ?: WebView(context).also { views += it }
    web.settings.javaScriptEnabled = true
    web.webViewClient = object : WebViewClient() {
      override fun onPageStarted(view: WebView, url: String, favicon: Bitmap?) = hear("started $url")
      override fun onPageFinished(view: WebView, url: String) = hear("finished $url")
      override fun onReceivedError(view: WebView, request: WebResourceRequest, error: WebResourceError) {
        if (request.url.path != "/favicon.ico") hear("error ${request.url} ${error.errorCode} ${error.description} ${if (request.isForMainFrame) "main" else "part"}")  // the icon's: WebViewNavigationTest
      }
      override fun shouldOverrideUrlLoading(view: WebView, request: WebResourceRequest): Boolean {
        hear("override ${request.url}")
        return override(request.url.toString())
      }
    }
    web.webChromeClient = object : WebChromeClient() {
      override fun onReceivedTitle(view: WebView, title: String?) = hear("title $title")
      override fun onProgressChanged(view: WebView, progress: Int) {
        hear("progress $progress")
        progressed(view, progress)
      }
    }
    web
  }

  private fun load(web: WebView, html: String, base: String = BASE) {
    val before = heard.count { it == "finished $base" }
    onMain { web.loadDataWithBaseURL(base, html, "text/html", "utf-8", null) }
    waitFor("onPageFinished") { heard.count { it == "finished $base" } > before }
  }

  private fun evaluate(web: WebView, script: String): String {
    val value = AtomicReference<String>()
    onMain {
      web.evaluateJavascript(script) {
        if (Looper.myLooper() != Looper.getMainLooper()) offMain += script
        value.set(it ?: "null")
      }
    }
    waitFor("the result of $script") { value.get() != null }
    return value.get()
  }

  private fun launch(block: (WebViewActivity) -> Unit) {
    ActivityScenario.launch<WebViewActivity>(Intent(context, WebViewActivity::class.java).putExtra("blank", true)).use { scenario ->
      val activity = AtomicReference<WebViewActivity>()
      scenario.onActivity { activity.set(it) }
      block(activity.get())
    }
  }

  /** What the control command `settle`, which a test run has not, waits for in a page: apksim's own, so read from there. */
  private fun settled(after: String) {
    val host = runCatching { Class.forName("dev.apksim.Host", false, WebView::class.java.classLoader) }.getOrNull() ?: return
    val waitsFor = host.getField("drawingElsewhere")
    waitFor("nothing to be drawn after $after") { waitsFor.get(null) == null }
  }

  // ---------------------------------------------------------------- loads

  @Test fun callbacksComeInOrder() {
    val web = web()
    assertEquals("before any load", 100, onMain { web.progress })
    val fromPage = CopyOnWriteArrayList<String>()
    onMain {
      web.addJavascriptInterface(object {
        @JavascriptInterface fun fromPage(message: String) { fromPage += message }
      }, "Repro")
    }
    load(web, "<html><head><title>Repro page</title></head><body><script>document.body.setAttribute('data-ran', 'yes');" +
      "Repro.fromPage('the script ran');</script></body></html>")
    assertEquals(listOf("the script ran"), fromPage)
    val order = heard.filter { !it.startsWith("progress") }
    assertEquals(listOf("started $BASE", "title Repro page", "finished $BASE"), order)
    assertTrue("progress ends at 100: $heard", heard.last { it.startsWith("progress") } == "progress 100")
    assertEquals(100, onMain { web.progress })
    assertEquals("Repro page", onMain { web.title })
    assertEquals("the history address", "about:blank", onMain { web.url })
    assertEquals("\"yes\"", evaluate(web, "document.body.getAttribute('data-ran')"))
    assertEquals("\"$BASE\"", evaluate(web, "location.href"))
    assertEquals("on the main thread", emptyList<String>(), offMain)
  }

  @Test fun loadDataTakesTextAsItIs() {
    val web = web()
    onMain { web.loadData("<title>Data</title><p id=p style='width:50%'>100% \u00e9%20x</p>", "text/html; charset=utf-8", null) }
    waitFor("onPageFinished") { heard.any { it.startsWith("finished data:text/html") } }
    assertTrue(heard.contains("title Data"))
    assertEquals("\"100% \u00e9 x\"", evaluate(web, "document.getElementById('p').textContent"))
    assertEquals("\"50%\"", evaluate(web, "document.getElementById('p').style.width"))
    onMain { web.loadData("PHA+YmFzZTY0PC9wPg==", "text/html", "base64") }
    waitFor("the second page") { heard.count { it.startsWith("finished data:") } == 2 }
    assertEquals("\"base64\"", evaluate(web, "document.body.textContent"))
  }

  @Test fun aPageMovesInItself() {
    val web = web()
    load(web, "<body><p id=x>x</p></body>")
    heard.clear()
    evaluate(web, "location.hash = '#x'; 0")
    waitFor("the place in the page") { evaluate(web, "location.hash") == "\"#x\"" }
    assertEquals("true", evaluate(web, "history.pushState(1, '', '/other'); location.pathname === '/other'"))
    evaluate(web, "var f = document.createElement('iframe'); f.srcdoc = '<p>in</p>'; document.body.appendChild(f); 0")
    waitFor("the frame") { evaluate(web, "document.querySelector('iframe').contentDocument.body.textContent") == "\"in\"" }
    assertEquals("nothing failed", emptyList<String>(), heard.filter { it.startsWith("error") || it.startsWith("override") })
  }

  @Test fun reloadAndStop() {
    val web = web()
    load(web, "<title>Again</title>")
    evaluate(web, "document.title = 'changed'")
    waitFor("the title a script set") { heard.contains("title changed") }
    onMain { web.reload() }
    waitFor("the page again") { heard.count { it == "finished $BASE" } == 2 }
    assertEquals("\"Again\"", evaluate(web, "document.title"))
    onMain { web.stopLoading() }
    assertEquals("a stop with nothing loading is silent", 2, heard.count { it.startsWith("finished") })
  }

  /** A page given as text has the cookies of the address it is said to be from, without the permission for the network too. */
  @Test fun aTextSharesItsCookiesWithTheApp() {
    val cookies = CookieManager.getInstance()
    cookies.setCookie("https://local.invalid/", "app=1")
    val web = web()
    load(web, "<script>document.cookie = 'page=2; path=/'</script>", "https://local.invalid/")
    assertEquals("\"app=1; page=2\"", evaluate(web, "document.cookie.split('; ').sort().join('; ')"))
    waitFor("the page's cookie") { cookies.getCookie("https://local.invalid/") == "app=1; page=2" }
  }

  /** Twice, as whichever runs second would find what the other left. */
  @Test fun aTextLeavesNoCookies() = leavesNoCookies()

  @Test fun aTextLeavesNoCookiesEither() = leavesNoCookies()

  private fun leavesNoCookies() {
    val web = web()
    load(web, "<script>var had = document.cookie; document.cookie = 'left=1; path=/'</script>", "https://local.invalid/")
    assertEquals("\"\"", evaluate(web, "had"))
    waitFor("the page's cookie") { CookieManager.getInstance().getCookie("https://local.invalid/") == "left=1" }
  }

  /** Issue 1677: whatever a page tells the app right after its script has set a cookie, the app finds that cookie. */
  @Test fun aScriptsCookieIsThereForWhatThePageSaysNext() {
    val cookies = CookieManager.getInstance()
    val late = CopyOnWriteArrayList<String>()
    fun look(by: String, want: String) {
      val got = cookies.getCookie("https://local.invalid/")
      if (got != "n=$want") late += "$by $want: $got"
    }
    val web = web()
    onMain {
      web.webChromeClient = object : WebChromeClient() {
        override fun onJsAlert(view: WebView, url: String, message: String, result: JsResult): Boolean {
          look("alert", message)
          result.confirm()
          return true
        }
      }
      web.addJavascriptInterface(object {
        @JavascriptInterface fun look(n: String) = look("call", n)
      }, "app")
    }
    load(web, "<iframe></iframe><script>function put(d, n) { d.cookie = 'n=' + n + '; path=/' }</script>", "https://local.invalid/")
    evaluate(web, "for (let n = 0; n < 2000; n++) { put(document, n); app.look('' + n) }")
    evaluate(web, "let d = frames[0].document; for (let n = 0; n < 500; n++) { Object.getOwnPropertyDescriptor(frames[0].Document.prototype, 'cookie').set.call(d, 'n=f' + n + '; path=/'); app.look('f' + n) }")
    evaluate(web, "for (let n = 0; n < 500; n++) { put(document, 'a' + n); alert('a' + n) }")
    for (n in 0 until 500) {
      val looked = CountDownLatch(1)
      onMain { web.evaluateJavascript("put(document, 'e$n')") { look("evaluation", "e$n"); looked.countDown() } }
      assertTrue(looked.await(15, TimeUnit.SECONDS))
    }
    val allowed = if (cookiesMayBeLate) 10 else 0
    assertTrue("${late.size} came late: ${late.groupingBy { it.substringBefore(' ') }.eachCount()} ${late.take(5)}", late.size <= allowed)
  }

  /** What is done for that on Linux leaves the page the property it knows. */
  @Test fun aPageFindsTheCookiePropertyAsItIs() {
    val web = web()
    load(web, "<p>cookie</p>", "https://local.invalid/")
    assertEquals("\"true true function,function false\"", evaluate(web,
      "(d => [d.enumerable, d.configurable, [typeof d.get, typeof d.set], Object.hasOwn(document, 'cookie')].join(' '))(Object.getOwnPropertyDescriptor(Document.prototype, 'cookie'))"))
    assertEquals("true", evaluate(web, "['get', 'set'].every(k => /\\{\\s*\\[native code\\]\\s*\\}/.test(Object.getOwnPropertyDescriptor(Document.prototype, 'cookie')[k].toString()))"))
    assertEquals("\"TypeError\"", evaluate(web, "(() => { try { Document.prototype.cookie = 'a=1'; return 'none' } catch (e) { return e.name } })()"))
    assertEquals("\"one=1\"", evaluate(web, "document.cookie = 'one=1'; document.cookie"))
    // A page that has changed what the setter could use.
    assertEquals("\"one=2\"", evaluate(web, "Blob = Reflect = Proxy = undefined; document.cookie = 'one=2'; document.cookie"))
  }

  /** What an AndroidView's update does when it runs twice in a row: the last page is the one there. */
  @Test fun aLoadRightAfterAnotherTakesItsPlace() {
    // On a view's first page too, where both wait for WebKit to start.
    for (web in listOf(web(), web().also { load(it, "<p>there</p>") })) for (base in listOf(BASE, "file:///android_asset/")) {
      val firsts = listOf<(String) -> Unit>(
        { web.loadDataWithBaseURL(it, "<p>first</p>", "text/html", "utf-8", null) },
        { web.loadUrl("about:blank") },
        { web.loadData("<p>first</p>", "text/html", null) })
      for ((i, first) in firsts.withIndex()) {
        heard.clear()
        onMain {
          first(base)
          web.loadDataWithBaseURL(base, "<p id=n>second $i</p>", "text/html", "utf-8", null)
        }
        waitFor("page $i at $base") { heard.contains("finished $base") }
        waitFor("text $i at $base") { evaluate(web, "document.body.textContent") == "\"second $i\"" }
        assertEquals("nothing refused", emptyList<String>(), heard.filter { it.startsWith("error") || it.startsWith("override") })
      }
    }
  }

  /** However a load ends, `settle` must not wait for it for good, and the next one must come. */
  @Test fun aLoadThatIsStoppedOrReplacedSettles() = launch { activity ->
    val web = web(activity.web)
    val placeholder = { web.loadDataWithBaseURL("https://placeholder.invalid/", "<p>Loading</p>", "text/html", "utf-8", null) }
    val endings = listOf<Pair<String, () -> Unit>>(
      "an address without a network" to { placeholder(); web.loadUrl("https://other.invalid/") },
      "a post" to { placeholder(); web.postUrl("https://other.invalid/", ByteArray(1)) },
      "stopLoading()" to { placeholder(); web.stopLoading() },
      "window.stop()" to { web.loadDataWithBaseURL("https://placeholder.invalid/", "<script>window.stop()</script><p>x</p>", "text/html", "utf-8", null) })
    for ((what, ending) in endings) for (first in listOf(true, false)) {
      if (!first) load(web, "<p>there</p>")
      heard.clear()
      onMain(ending)
      waitFor("the end by $what") { heard.any { it.startsWith("finished") } }
      settled("the end by $what")
      Thread.sleep(300)
      assertEquals("$what: $heard", 1, heard.count { it.startsWith("finished") })
      load(web, "<p>next</p>")
      assertEquals("\"next\"", evaluate(web, "document.body.textContent"))
      settled("the page after $what")
    }
  }

  /** As an app does that takes a full progress bar for the end: the page is just telling of its own. */
  @Test fun aPageStoppedAsItEndsFinishesOnce() {
    val web = web()
    for (at in listOf(10, 50, 100)) repeat(5) { i ->
      progressed = { view, progress -> if (progress >= at) view.stopLoading() }
      heard.clear()
      onMain { web.loadDataWithBaseURL(BASE, "<title>$i</title><p>x</p>", "text/html", "utf-8", null) }
      waitFor("the end at $at %") { heard.any { it.startsWith("finished") } }
      Thread.sleep(100)
      assertEquals("stopped at $at %: $heard", 1, heard.count { it.startsWith("finished") })
    }
  }

  @Test fun theAddressAndTitleAreTheLastPages() {
    val web = web()
    onMain { web.loadDataWithBaseURL(BASE, "<title>First</title>", "text/html", "utf-8", "https://example.invalid/history") }
    waitFor("onPageFinished") { heard.contains("finished $BASE") }
    assertEquals("https://example.invalid/history First", onMain { "${web.url} ${web.title}" })
    evaluate(web, "location.href = 'about:blank'; 0")
    waitFor("the page's own move") { heard.contains("finished about:blank") }
    assertEquals("about:blank", onMain { web.url })
    load(web, "<title>Second</title>")
    onMain { web.loadUrl("https://other.invalid/") }
    waitFor("the error") { heard.contains("finished https://other.invalid/") }
    evaluate(web, "document.title = 'Third'")  // the page is still there, where a device shows its own error page
    Thread.sleep(300)
    assertEquals("https://other.invalid/", onMain { web.url })
    val title = onMain { web.title }
    assertTrue("the error page's, in the device's language, not the address nor of the page before: $title", title !in listOf(null, "", "Second", "Third", "other.invalid/"))
    assertEquals("what the app was told", "title $title", heard.last { it.startsWith("title") })
  }

  /** A script is enough for a page to be there, with no load of the app's before it. */
  @Test fun aScriptNamesAPageNothingWasLoadedInto() {
    val web = web()
    evaluate(web, "document.title = 'by a script'")
    waitFor("the title") { heard.contains("title by a script") }
    assertEquals("by a script", onMain { web.title })
  }

  /** A file a page makes is for the app's DownloadListener, which hears nothing yet: the page did not fail. */
  @Test fun aDownloadIsNoFailedPage() {
    val web = web()
    load(web, "<p>stays</p>")
    heard.clear()
    evaluate(web, "var a = document.createElement('a'); a.href = URL.createObjectURL(new Blob(['1,2'])); a.download = 'x.csv'; document.body.append(a); a.click(); 0")
    Thread.sleep(700)
    onMain {}
    assertEquals(emptyList<String>(), heard)
  }

  @Test fun aboutBlankIsAPage() {
    val web = web()
    onMain { web.loadUrl("about:blank") }
    waitFor("onPageFinished") { heard.contains("finished about:blank") }
    assertEquals(listOf("started about:blank", "finished about:blank"), heard.filter { it.startsWith("started") || it.startsWith("finished") })
    assertEquals("about:blank", onMain { web.url })
    onMain { web.settings.userAgentString = "an agent" }
    onMain { web.reload() }
    waitFor("it again") { heard.count { it == "finished about:blank" } == 2 }
    assertEquals("[\"about:blank\",\"an agent\"]", evaluate(web, "[location.href, navigator.userAgent]"))
    val bridged = web()
    onMain {
      bridged.addJavascriptInterface(Calculator(), "calc")
      bridged.loadUrl("about:blank")
    }
    waitFor("the third") { heard.count { it == "finished about:blank" } == 3 }
    assertEquals("5", evaluate(bridged, "calc.add(2, 3)"))
    // Destroyed at once, as a teardown does: nothing is heard of it.
    val gone = web()
    onMain {
      gone.loadUrl("about:blank")
      gone.destroy()
    }
    Thread.sleep(300)
    onMain {}
    assertEquals(3, heard.count { it == "finished about:blank" })
  }

  @Test fun withoutJavaScriptNoneRuns() {
    val web = web()
    onMain { web.settings.javaScriptEnabled = false }
    load(web, "<title>Still</title><script>document.title = 'ran'</script><noscript>none</noscript>")
    assertEquals("Still", onMain { web.title })
    assertEquals("null", evaluate(web, "1 + 1"))
  }

  // ---------------------------------------------------------------- scripts

  @Test fun evaluateJavascriptAnswersJson() {
    val web = web()
    assertEquals("before any load", "3", evaluate(web, "1 + 2"))
    load(web, "<p id='p'>text</p>")
    assertEquals("42", evaluate(web, "6 * 7"))
    assertEquals("0.1", evaluate(web, "0.1"))
    assertEquals("\"text and \\\"quotes\\\"/\"", evaluate(web, "document.getElementById('p').textContent + ' and \"quotes\"/'"))
    assertEquals("{\"a\":[true,null,\"x\"]}", evaluate(web, "({a: [true, null, 'x']})"))
    assertEquals("true", evaluate(web, "document.body !== null"))
    for (none in listOf("undefined", "null", "throw new Error('no')", "not a script")) assertEquals(none, "null", evaluate(web, none))
    onMain { web.loadUrl("javascript:document.title = 'by%20address'") }
    waitFor("the title set by a javascript: address") { onMain { web.title } == "by address" }
    // A dialog nobody answers must not stop the page's script.
    assertEquals("[null,false,null]", evaluate(web, "[alert('a') || null, confirm('b'), prompt('c')]"))
    assertEquals("on the main thread", emptyList<String>(), offMain)
  }

  /** With a touch's rights a page could write the Mac's clipboard and open menus on its screen. */
  @Test fun aScriptIsNotATouch() {
    val web = web()
    load(web, "<textarea id=t>from a page</textarea><script>var said = 'nothing'</script>")
    val touched = "[navigator.userActivation.hasBeenActive, navigator.userActivation.isActive]"
    assertEquals("[false,false]", evaluate(web, touched))
    onMain { web.loadUrl("javascript:said = JSON.stringify($touched)") }
    waitFor("the javascript: address") { evaluate(web, "said") == "\"[false,false]\"" }
    // Only now: a page that could do these would do them to whoever runs this test.
    evaluate(web, "navigator.clipboard.writeText('from a page').then(() => said = 'written', e => said = e.name); 0")
    waitFor("the clipboard's answer") { evaluate(web, "said") == "\"NotAllowedError\"" }
    assertEquals("false", evaluate(web, "document.getElementById('t').select(); document.execCommand('copy')"))
    assertEquals("\"undefined\"", evaluate(web, "typeof navigator.share"))
  }

  private inner class Calculator {
    val onMainThread = CopyOnWriteArrayList<Boolean>()

    @JavascriptInterface fun add(a: Int, b: Int): Int {
      onMainThread += Looper.myLooper() == Looper.getMainLooper()
      return a + b
    }
    @JavascriptInterface fun echo(text: String?): String? = text
    @JavascriptInterface fun half(value: Double): Double = value / 2
    @JavascriptInterface fun nothing() {}
    @JavascriptInterface fun fails(): Unit = throw IllegalStateException("on purpose")
    @JavascriptInterface fun waitsForTheMainThread(): String {
      val ran = CountDownLatch(1)
      Handler(Looper.getMainLooper()).post { ran.countDown() }
      return if (ran.await(10, TimeUnit.SECONDS)) "waited" else "timed out"
    }
    @JavascriptInterface fun toast(text: String): Boolean {
      Toast.makeText(context, text, Toast.LENGTH_SHORT).show()
      val ran = CountDownLatch(1)
      Handler(Looper.myLooper()!!).post { ran.countDown() }
      return ran.count == 1L  // its own turn comes after this one
    }
    fun hidden() = "not annotated"
  }

  @Test fun aJavascriptInterfaceAnswersTheScriptThatWaits() {
    val web = web()
    val calculator = Calculator()
    onMain { web.addJavascriptInterface(calculator, "calc") }
    load(web, "<body><iframe srcdoc=\"<script>parent.inFrame = calc.add(20, 1)</script>\"></iframe></body>")
    assertEquals("5", evaluate(web, "calc.add(2, 3)"))
    assertEquals("\"a \\\"b\\\" \u00e9\"", evaluate(web, "calc.echo('a \"b\" \u00e9')"))
    assertEquals("true", evaluate(web, "calc.echo(null) === null"))
    assertEquals("1.25", evaluate(web, "calc.half(2.5)"))
    assertEquals("\"undefined\"", evaluate(web, "typeof calc.nothing()"))
    assertEquals("\"undefined\"", evaluate(web, "typeof calc.hidden"))
    assertEquals("\"caught\"", evaluate(web, "(function() { try { calc.fails(); return 'returned' } catch (e) { return 'caught' } })()"))
    assertEquals("\"waited\"", evaluate(web, "calc.waitsForTheMainThread()"))
    assertEquals("a thread with a Looper", "true", evaluate(web, "calc.toast('hi')"))
    assertEquals("21", evaluate(web, "inFrame"))
    assertFalse("never on the main thread", calculator.onMainThread.contains(true))
    onMain { web.removeJavascriptInterface("calc") }
    assertEquals("still in this page", "7", evaluate(web, "calc.add(3, 4)"))
    load(web, "<p>next</p>")
    assertEquals("gone from the next page", "\"undefined\"", evaluate(web, "typeof calc"))
  }

  // ---------------------------------------------------------------- the view

  private fun near(colour: Int, want: Int) = listOf<(Int) -> Int>(Color::red, Color::green, Color::blue).all { abs(it(colour) - it(want)) <= 24 }

  private fun pixel(web: WebView, x: (Int) -> Int, y: (Int) -> Int): Int = onMain {
    val bitmap = Bitmap.createBitmap(1, 1, Bitmap.Config.ARGB_8888)
    web.draw(Canvas(bitmap).apply { translate(-x(web.width).toFloat(), -y(web.height).toFloat()) })
    bitmap.getPixel(0, 0).also { bitmap.recycle() }
  }

  @Test fun thePageFillsTheViewAndIsDrawn() = launch { activity ->
    val web = web(activity.web)
    onMain { web.addJavascriptInterface(object { @JavascriptInterface fun ask(n: Int, s: String) = s + n }, "app") }
    load(web, WebViewActivity.PAGE, WebViewActivity.BASE)
    val parent = onMain { web.parent as View }
    assertTrue("bounds", onMain { web.width == parent.width && web.height > parent.height / 2 && web.bottom <= parent.height })
    val density = context.resources.displayMetrics.density
    waitFor("the page's green") { near(pixel(web, { it / 2 }, { it * 3 / 4 }), Color.rgb(0, 204, 0)) }
    val in20 = (20 * density).toInt()
    assertTrue("top left", near(pixel(web, { in20 }, { in20 }), Color.RED))
    assertTrue("top right", near(pixel(web, { it - in20 }, { in20 }), Color.BLUE))
    assertTrue("bottom left", near(pixel(web, { in20 }, { it - in20 }), Color.YELLOW))
    assertTrue("bottom right", near(pixel(web, { it - in20 }, { it - in20 }), Color.MAGENTA))
    assertEquals("$density", evaluate(web, "devicePixelRatio").toFloat().toString())
    assertEquals(onMain { web.width / density }, evaluate(web, "innerWidth").toFloat(), 1f)
    // What a script changes is drawn too.
    evaluate(web, "document.body.style.background = '#102030'; 0")
    waitFor("the new background") { near(pixel(web, { it / 2 }, { it * 3 / 4 }), Color.rgb(16, 32, 48)) }
    // A smaller view is a smaller page.
    onMain { web.layoutParams = web.layoutParams.apply { width = 400 } }
    waitFor("the new width") { evaluate(web, "innerWidth").toFloat() == 400 / density }
    waitFor("its corner") { near(pixel(web, { it - in20 }, { in20 }), Color.BLUE) }
  }

  @Test fun aViewAsHighAsItsPage() = launch { activity ->
    val web = web()
    onMain { activity.setContentView(FrameLayout(activity).apply { addView(web, FrameLayout.LayoutParams(MATCH_PARENT, WRAP_CONTENT)) }) }
    load(web, "<!doctype html><body style='margin:0'><div id=d style='height:150px'></div></body>")
    val density = context.resources.displayMetrics.density
    waitFor("the page's height") { onMain { web.height } == (150 * density).toInt() }
    evaluate(web, "document.getElementById('d').style.height = '260px'; document.getElementById('d').style.background = '#f00'; 0")
    waitFor("the height a script gave it") { onMain { web.height } == (260 * density).toInt() }
    assertEquals(260, onMain { web.contentHeight })
    waitFor("red to its last line") { near(pixel(web, { it - 9 }, { it - 9 }), Color.RED) && near(pixel(web, { 9 }, { 9 }), Color.RED) }
  }

  /** A page an app draws by itself: a receipt, an image to share. */
  @Test fun aViewInNoWindowIsDrawn() {
    val web = web()
    load(web, "<!doctype html><body style='background:#00f'></body>")
    onMain {
      web.measure(View.MeasureSpec.makeMeasureSpec(300, View.MeasureSpec.EXACTLY), View.MeasureSpec.makeMeasureSpec(200, View.MeasureSpec.EXACTLY))
      web.layout(0, 0, 300, 200)
    }
    waitFor("its picture") { near(pixel(web, { it / 2 }, { it / 2 }), Color.BLUE) }
    // What such a view is given to run later it keeps for the window it may never come to: nothing may pile up there.
    val waiting = runCatching { View::class.java.getDeclaredField("mRunQueue").apply { isAccessible = true } }.getOrNull() ?: return
    val queue = onMain { waiting.get(web) } ?: return
    assertEquals("left for a window", 0, queue.javaClass.getDeclaredField("mCount").apply { isAccessible = true }.getInt(queue))
  }

  /** The view asks the page for its height, and the page asks the view: neither may grow with the other. */
  @Test fun aViewAsHighAsItsPageStopsGrowing() = launch { activity ->
    val density = context.resources.displayMetrics.density
    val pages = listOf("<!doctype html><div style='height:100vh'></div><p style='height:20px'>footer</p>",
      "<!doctype html><style>html,body{height:100%}</style><p style='height:20px'>text</p>")
    for (height in listOf(MATCH_PARENT, WRAP_CONTENT)) for (page in pages) {
      val web = web()
      onMain { activity.setContentView(ScrollView(activity).apply { addView(web, FrameLayout.LayoutParams(MATCH_PARENT, height)) }) }
      load(web, "<p>before</p>", "https://other.invalid/")  // a page of another site has another process in WebKit
      load(web, page)
      waitFor("a height") { onMain { web.height } > 0 }
      Thread.sleep(500)
      val first = onMain { web.height }
      Thread.sleep(1000)
      assertEquals("$page keeps its height", first, onMain { web.height })
      assertTrue("$page: $first is about the text's height", first in (20 * density).toInt()..(120 * density).toInt())
    }
    val web = web()
    onMain { activity.setContentView(HorizontalScrollView(activity).apply { addView(web, FrameLayout.LayoutParams(WRAP_CONTENT, MATCH_PARENT)) }) }
    load(web, "<!doctype html><div style='width:100vw;height:9px'></div>")
    waitFor("a width") { onMain { web.width } > 0 }
    Thread.sleep(500)
    val first = onMain { web.width }
    Thread.sleep(1000)
    assertEquals("the width too", first, onMain { web.width })
  }

  @Test fun aVeryLongPageIsDrawnFromItsTop() = launch { activity ->
    val web = web()
    onMain { activity.setContentView(ScrollView(activity).apply { addView(web, FrameLayout.LayoutParams(MATCH_PARENT, WRAP_CONTENT)) }) }
    load(web, "<!doctype html><body style='margin:0;background:#0c0'><div style='height:30000px'></div></body>")
    val density = context.resources.displayMetrics.density
    waitFor("the page's height") { onMain { web.height } == (30000 * density).toInt() }
    waitFor("the page's green") { near(pixel(web, { it / 2 }, { 50 }), Color.rgb(0, 204, 0)) }
    assertEquals(30000, onMain { web.contentHeight })
    waitFor("it on the screen") {
      val screen = instrumentation.uiAutomation.takeScreenshot()
      near(screen.getPixel(screen.width / 2, screen.height / 2), Color.rgb(0, 204, 0)).also { screen.recycle() }
    }
  }

  /** The picture before is let go after a second; one that came meanwhile, and is not on screen yet, is not that one. */
  @Test fun aPageThatChangesEverySecondIsDrawn() = launch { activity ->
    val web = web(activity.web)
    load(web, "<!doctype html><body style='background:#f00'></body>")
    waitFor("red") { near(pixel(web, { it / 2 }, { it / 2 }), Color.RED) }
    for ((name, colour) in listOf("#00f" to Color.BLUE, "#f00" to Color.RED, "#00f" to Color.BLUE)) {
      Thread.sleep(150)
      onMain {
        web.evaluateJavascript("setTimeout(function() { document.body.style.background = '$name' }, 1100); 0", null)
        // Busy while the second passes and the next picture comes. No sleep: apksim runs what is due in one. The clock
        // moves as it is read (--realtime-clock, without which this shows nothing).
        val end = System.nanoTime() + 1_700_000_000
        while (System.nanoTime() < end) SystemClock.uptimeMillis()
      }
      waitFor(name) { near(pixel(web, { it / 2 }, { it / 2 }), colour) }
    }
  }

  // ---------------------------------------------------------------- no page at all

  /** Only with `-e webviewBroken true`, in a run of its own: WebKit's rules find no folder to be compiled into. */
  @Test fun aPageThatCannotBeMadeAnswersAll() {
    assumeTrue("no -e webviewBroken true", InstrumentationRegistry.getArguments().getString("webviewBroken") == "true")
    val rules = File(System.getenv("APKSIM_SCRATCH") ?: System.getProperty("java.io.tmpdir")!!, "webview-rules-${android.os.Process.myPid()}")  // Mac.java's
    assertTrue("$rules", rules.mkdirs() && rules.setWritable(false))
    val web = web()
    val drawn = CountDownLatch(1)
    val value = AtomicReference<String>()
    onMain {
      web.loadDataWithBaseURL(BASE, "<p>x</p>", "text/html", "utf-8", null)
      web.evaluateJavascript("1 + 1") { value.set(it ?: "null") }
      web.postVisualStateCallback(1, object : WebView.VisualStateCallback() {
        override fun onComplete(requestId: Long) = drawn.countDown()
      })
    }
    waitFor("the error") { heard.any { it.startsWith("error") && it.endsWith("net::ERR_FAILED main") } }
    waitFor("evaluateJavascript's answer") { value.get() == "null" }
    waitFor("the visual state callback") { drawn.count == 0L }
    rules.setWritable(true)
  }

  // ---------------------------------------------------------------- what fails

  @Test fun anUnknownSchemeIsAnErrorUnlessTheAppTakesIt() {
    val web = web()
    load(web, "<p>stays</p>")
    heard.clear()
    evaluate(web, "location.href = 'myapp://callback?code=1'; 0")
    waitFor("the error") { heard.any { it.startsWith("error") } }
    assertEquals("override myapp://callback?code=1", heard.first())
    assertTrue("$heard", heard.any { it.startsWith("error myapp://callback?code=1 -10 net::ERR_UNKNOWN_URL_SCHEME main") })
    heard.clear()
    override = { true }
    evaluate(web, "location.href = 'myapp://callback?code=2'; 0")
    waitFor("the app's turn") { heard.contains("override myapp://callback?code=2") }
    Thread.sleep(300)
    assertEquals(listOf("override myapp://callback?code=2"), heard)
    assertEquals("\"stays\"", evaluate(web, "document.body.textContent"))
  }

  /** This machine, by TCP and UDP: hears whatever gets out of a page. */
  private class Listener {
    val tcp = ServerSocket(0, 50, InetAddress.getByName("127.0.0.1"))
    val udp = DatagramSocket(0, InetAddress.getByName("127.0.0.1"))
    val connections = CopyOnWriteArrayList<String>()

    init {
      thread(isDaemon = true) { runCatching { while (true) tcp.accept().use { connections += "tcp" } } }
      thread(isDaemon = true) { runCatching { while (true) { udp.receive(DatagramPacket(ByteArray(2000), 2000)); connections += "udp" } } }
    }

    fun close() {
      tcp.close()
      udp.close()
    }
  }

  /** Of an app without the INTERNET permission, which this one is only in webview-check.py's part `closed`. */
  @Test fun noNetworkForAnyAddress() {
    assumeTrue("has the INTERNET permission", context.checkSelfPermission(android.Manifest.permission.INTERNET) != PackageManager.PERMISSION_GRANTED)
    val listener = Listener()
    try {
      val to = "http://127.0.0.1:${listener.tcp.localPort}"
      val web = web()
      onMain { web.loadUrl("$to/page") }
      waitFor("onPageFinished") { heard.contains("finished $to/page") }
      onMain {}  // the error page comes right after
      assertEquals(listOf("started $to/page", "error $to/page -2 net::ERR_INTERNET_DISCONNECTED main", "finished $to/page", "title ${onMain { web.title }}"), heard)
      heard.clear()
      onMain { web.postUrl("$to/post", ByteArray(1)); web.loadUrl("file:///android_asset/none.html") }
      waitFor("both errors") { heard.count { it.startsWith("error") } == 2 }
      // An http page: one of https may not ask for these at all (mixed content), whatever is allowed.
      load(web, base = "http://example.invalid/", html = """
        <link rel=stylesheet href="$to/css"><link rel=preconnect href="$to"><link rel=preload as=image href="$to/preload">
        <style>@font-face { font-family: f; src: url($to/font) } body { font-family: f; background: url($to/bg) }</style>
        <body>text<img src="$to/img"><video src="$to/video" preload=auto autoplay muted></video><iframe src="$to/frame"></iframe>
        <iframe src="file:///etc/hosts"></iframe><img src="file:///etc/hosts"><script src="$to/script"></script>
        <script>
          var said = {};
          fetch('$to/fetch').then(() => said.fetch = 'loaded', () => said.fetch = 'failed');
          fetch('file:///etc/hosts').then(() => said.file = 'loaded', () => said.file = 'failed');
          new WebSocket('ws://127.0.0.1:${listener.tcp.localPort}/ws').onerror = () => said.socket = 'failed';
          try { navigator.sendBeacon('$to/beacon', 'x') } catch (e) {}
          new Worker(URL.createObjectURL(new Blob(["fetch('$to/worker').then(() => postMessage('loaded'), () => postMessage('failed'))"])))
            .onmessage = e => said.worker = e.data;
          try {
            var p = new RTCPeerConnection({iceServers: [{urls: 'stun:127.0.0.1:${listener.udp.localPort}'}]});
            p.createDataChannel('x');
            p.createOffer().then(o => p.setLocalDescription(o));
            said.rtc = 'there';
          } catch (e) { said.rtc = 'none' }
        </script></body>""")
      // A playlist, from memory: the media system would ask for its parts, not the page.
      evaluate(web, "var v = document.createElement('video'); v.muted = v.autoplay = true; v.src = 'data:application/vnd.apple.mpegurl,' + " +
        "encodeURIComponent('#EXTM3U\\n#EXT-X-TARGETDURATION:1\\n#EXTINF:1,\\n$to/segment.ts\\n#EXT-X-ENDLIST\\n'); document.body.append(v); v.load(); 0")
      waitFor("the playlist's part") { heard.any { it.startsWith("error $to/segment.ts") } }
      assertEquals("\"undefined\"", evaluate(web, "typeof SharedWorker"))
      waitFor("the page's own requests") { evaluate(web, "Object.keys(said).length") == "5" }
      for (what in listOf("fetch", "file", "socket", "worker")) assertEquals(what, "\"failed\"", evaluate(web, "said.$what"))
      assertEquals("\"none\"", evaluate(web, "said.rtc"))
      for (part in listOf("css", "img", "frame", "script", "fetch", "worker", "font", "bg")) {
        assertTrue("$part in $heard", heard.any { it == "error $to/$part -2 net::ERR_INTERNET_DISCONNECTED part" })
      }
      heard.clear()
      // A link's download, a new window, a form and the page's own move elsewhere: each asks to go, none does.
      evaluate(web, "var a = document.createElement('a'); a.href = '$to/download'; a.download = 'x'; document.body.appendChild(a); a.click(); 0")
      evaluate(web, "window.open('$to/window'); 0")
      evaluate(web, "location.href = '$to/moved'; 0")
      waitFor("the page's move") { heard.contains("finished $to/moved") }
      assertTrue("$heard", heard.contains("override $to/moved") && heard.contains("error $to/moved -2 net::ERR_INTERNET_DISCONNECTED main"))
      heard.clear()
      // The app loads a page while the old one is on its way elsewhere: only the app's own load may go through.
      for (i in 1..5) {
        onMain {
          web.evaluateJavascript("location.href = '$to/left$i'; 0", null)
          web.loadDataWithBaseURL(BASE, "<p>after $i</p>", "text/html", "utf-8", null)
        }
        waitFor("the app's page $i") { evaluate(web, "document.body.textContent") == "\"after $i\"" }
      }
      assertEquals("\"undefined\"", evaluate(web, "typeof WebTransport"))
      load(web, "<a id=a href=/saved download>its own site's</a>", "$to/")
      evaluate(web, "document.getElementById('a').click(); 0")
      waitFor("the download") { heard.contains("error $to/saved -2 net::ERR_INTERNET_DISCONNECTED part") }
      load(web, "text", "http://example.invalid/")
      evaluate(web, "var f = document.createElement('form'); f.action = '$to/form'; f.method = 'post'; document.body.appendChild(f); f.submit(); 0")
      waitFor("the form") { heard.contains("finished $to/form") }
      Thread.sleep(1500)
      assertEquals("what reached this machine", emptyList<String>(), listener.connections)
      assertTrue("the page is still there", evaluate(web, "document.body.textContent").startsWith("\"text"))
    } finally {
      listener.close()
    }
  }

  /** The same app, which answers some requests itself: its pages go through all that a web page does, but to no server. */
  @Test fun noNetworkWhereTheAppMayAnswer() {
    assumeTrue("has the INTERNET permission", context.checkSelfPermission(android.Manifest.permission.INTERNET) != PackageManager.PERMISSION_GRANTED)
    val listener = Listener()
    val asked = CopyOnWriteArrayList<String>()
    try {
      val port = listener.tcp.localPort
      val web = web()
      onMain {
        web.webViewClient = object : WebViewClient() {
          override fun shouldInterceptRequest(view: WebView, request: WebResourceRequest): WebResourceResponse? {
            asked += "${request.url}"
            return if (request.url.path == "/mine") WebResourceResponse("text/html", "utf-8", "<title>mine</title><p>x".byteInputStream()) else null
          }
          override fun onPageFinished(view: WebView, url: String) { heard += "finished $url" }
        }
        web.loadUrl("http://app.invalid/mine")
      }
      waitFor("the app's page") { heard.contains("finished http://app.invalid/mine") }
      for (to in listOf("http://127.0.0.1:$port", "http://localhost:$port", "http://x.localhost:$port", "https://x.localhost:$port", "https://127.0.0.1:$port", "http://[::ffff:127.0.0.1]:$port")) {
        evaluate(web, "window.said = 0; for (const [tag, at] of [['img', 'src'], ['iframe', 'src'], ['script', 'src'], ['video', 'src']]) { const e = document.createElement(tag); e[at] = '$to/' + tag; document.body.append(e) } " +
          "for (const rel of ['stylesheet', 'preconnect', 'dns-prefetch']) { const l = document.createElement('link'); l.rel = rel; l.href = '$to/' + rel; document.head.append(l) } " +
          "navigator.sendBeacon('$to/beacon', 'x'); new WebSocket('$to/ws'.replace('http', 'ws')); fetch('$to/fetch').then(() => said = 'loaded', () => said = 'failed'); 0")
        waitFor("the answer of $to") { evaluate(web, "said") != "0" }
        assertEquals(to, "\"failed\"", evaluate(web, "said"))
      }
      assertTrue("$asked", asked.contains("http://x.localhost:$port/fetch"))
      for (to in listOf("http://127.0.0.1:$port/page", "http://x.localhost:$port/page")) {
        onMain { web.loadUrl(to) }
        waitFor("the end of $to") { heard.contains("finished $to") }
      }
      Thread.sleep(1000)
      assertEquals("what reached this machine", emptyList<String>(), listener.connections)
    } finally {
      listener.close()
    }
  }

  private companion object {
    const val BASE = "https://example.invalid/page.html"
  }
}

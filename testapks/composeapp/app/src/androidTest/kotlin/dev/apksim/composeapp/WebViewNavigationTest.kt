package dev.apksim.composeapp

import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.os.Looper
import android.view.View
import android.webkit.WebChromeClient
import android.webkit.WebResourceError
import android.webkit.WebResourceRequest
import android.webkit.WebView
import android.webkit.WebViewClient
import androidx.test.core.app.ActivityScenario
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import java.lang.ref.WeakReference
import java.util.Locale
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.atomic.AtomicReference
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.rules.Timeout
import org.junit.runner.RunWith

/**
 * Where a page goes, and what the app hears on the way (issue 916): shouldOverrideUrlLoading and what an app may do from
 * within it, the order of the callbacks, a load that is stopped or replaced before its page is there. Only with
 * `-e webview true`. The cases named slow need pages that take their time, which none from memory does: only with
 * `-e webviewSlow true` and apksim's -Dapksim.webview.testPages=true (webview-check.py part `slow`; webview.m, TestPages).
 */
@RunWith(AndroidJUnit4::class)
class WebViewNavigationTest {
  private val instrumentation = InstrumentationRegistry.getInstrumentation()
  private val context = instrumentation.targetContext
  private val views = ArrayList<WebView>()
  private val icons = CopyOnWriteArrayList<String>()
  private val heard = CopyOnWriteArrayList<String>()

  /** An address a page made is another each time. */
  private fun hear(event: String) { heard += event.replace(Regex("blob:\\S*"), TWO) }

  private val wrong = CopyOnWriteArrayList<String>()

  /** What comes of an address nobody serves: `-e webviewUnreached`, where the app has a network (webview-check.py). */
  private val unreached = InstrumentationRegistry.getArguments().getString("webviewUnreached") ?: "net::ERR_INTERNET_DISCONNECTED"

  private val network = context.checkSelfPermission(android.Manifest.permission.INTERNET) == PackageManager.PERMISSION_GRANTED

  /** What shouldOverrideUrlLoading does. */
  @Volatile private var override: (WebView, WebResourceRequest) -> Boolean = { _, _ -> false }

  /** What onPageFinished does. */
  @Volatile private var atEnd: (WebView, String) -> Unit = { _, _ -> }

  /** What the callbacks of a failed load do, by the first word of what is heard of them. */
  @Volatile private var within: (String, WebView) -> Unit = { _, _ -> }

  @get:Rule val timeout: Timeout = Timeout.seconds(120)

  private fun argument(name: String) = InstrumentationRegistry.getArguments().getString(name) == "true"

  @Before fun needsAWebView() = assumeTrue("no -e webview true", argument("webview"))

  private fun needsSlowPages() = assumeTrue("no -e webviewSlow true", argument("webviewSlow"))

  @After fun destroy() = onMain { for (v in views) v.destroy() }

  private fun <T> onMain(block: () -> T): T {
    val result = AtomicReference<Result<T>>()
    instrumentation.runOnMainSync { result.set(runCatching(block)) }
    return result.get().getOrThrow()
  }

  private fun waitFor(what: String, seconds: Int = 15, condition: () -> Boolean) {
    val deadline = System.nanoTime() + seconds * 1_000_000_000L
    while (!condition()) {
      if (System.nanoTime() >= deadline) throw AssertionError("timed out waiting for $what; heard $heard")
      Thread.sleep(5)
    }
  }

  private fun web(into: WebView? = null, keep: Boolean = true): WebView = onMain {
    val web = into ?: WebView(context).also { if (keep) views += it }
    web.settings.javaScriptEnabled = true
    web.webViewClient = object : WebViewClient() {
      override fun onPageStarted(view: WebView, url: String, favicon: Bitmap?) {
        hear("started $url")
        if (view.url != url && view.url != "about:blank") wrong += "getUrl() ${view.url} in onPageStarted $url"
      }
      override fun doUpdateVisitedHistory(view: WebView, url: String, isReload: Boolean) { hear("visited $url"); within("visited", view) }
      override fun onPageCommitVisible(view: WebView, url: String) { hear("visible $url"); within("visible", view) }
      override fun onPageFinished(view: WebView, url: String) {
        hear("finished $url")
        if (view.progress != 100) wrong += "progress ${view.progress} in onPageFinished $url"
        atEnd(view, url)
      }
      override fun onReceivedError(view: WebView, request: WebResourceRequest, error: WebResourceError) {
        if (request.url.path == "/favicon.ico") { icons += "${request.url} ${error.description}"; return }  // whenever it comes: [aSiteIsAskedForItsIcon]
        hear("error ${request.url} ${error.description} ${if (request.isForMainFrame) "main" else "part"}")
        within("error", view)
      }
      override fun shouldOverrideUrlLoading(view: WebView, request: WebResourceRequest): Boolean {
        hear("asked ${request.url}${if (request.isForMainFrame) "" else " part"}${if (request.isRedirect) " redirect" else ""}")
        if (request.hasGesture() || request.method != "GET" || Looper.myLooper() != Looper.getMainLooper()) wrong += "${request.method} ${request.hasGesture()}"
        return override(view, request)
      }
    }
    web.webChromeClient = object : WebChromeClient() {
      override fun onReceivedTitle(view: WebView, title: String?) { hear("title $title"); within("title", view) }
    }
    web
  }

  /** What an app hears of a load that fails: WebView's own page for the error comes after onPageFinished. */
  private fun failed(to: String, error: String) =
    listOf("started $to", "error $to $error main", "finished $to", "visited $to", "title $errorTitle", "visible $to")

  /** A device's is in the language it was started in: what it says is [theErrorPageIsNamedInTheAppsLanguage]'s to check. */
  private val errorTitle by lazy {
    val before = heard.toList()
    val web = web()
    onMain { web.loadUrl("myapp://none") }
    waitFor("the error page") { heard.contains("visible myapp://none") }
    heard.clear()
    heard.addAll(before)
    onMain { web.title!! }
  }

  private fun WebView.put(html: String, base: String = BASE) = loadDataWithBaseURL(base, html, "text/html", "utf-8", null)

  private fun load(web: WebView, html: String, base: String = BASE) {
    val before = heard.count { it == "finished $base" }
    onMain { web.put(html, base) }
    waitFor("onPageFinished") { heard.count { it == "finished $base" } > before }
  }

  private fun evaluate(web: WebView, script: String): String {
    val value = AtomicReference<String>()
    onMain { web.evaluateJavascript(script) { value.set(it ?: "null") } }
    waitFor("the result of $script") { value.get() != null }
    return value.get()
  }

  private fun text(web: WebView) = evaluate(web, "document.body.textContent").trim('"')

  /** The page there, with links, which goes nowhere until it is told. */
  private val start = "<title>There</title><p>there</p><script>var kept = 5</script>"

  /** [TWO]: a page this one makes. WebKit lets no page go to a data: address. */
  private fun go(to: String) = "location.href = ${if (to == TWO) MADE else "'$to'"}; 0"

  private fun quiet(ms: Long = 250) {
    Thread.sleep(ms)
    onMain {}
  }

  // ---------------------------------------------------------------- what is asked

  @Test fun callbacksComeInChromiumsOrder() {
    val web = web()
    onMain { web.put("<title>One</title><p>x</p>") }
    waitFor("the end") { heard.contains("finished $BASE") }
    assertEquals(listOf("started $BASE", "visited $BASE", "visible $BASE", "title One", "finished $BASE"), heard)
    heard.clear()
    evaluate(web, go(TWO))
    waitFor("the end") { heard.contains("finished $TWO") }
    assertEquals(listOf("asked $TWO", "started $TWO", "visited $TWO", "visible $TWO", "title Two", "finished $TWO"), heard)
    assertEquals(emptyList<String>(), wrong)
  }

  @Test fun theAppIsAskedAsAndroidAsks() {
    val web = web()
    val goes = mapOf(
      "location" to go(TWO),
      "a link" to "var a = document.createElement('a'); a.href = $MADE; document.body.append(a); a.click(); 0",
      "a refresh" to "var m = document.createElement('meta'); m.httpEquiv = 'refresh'; m.content = '0;url=' + $MADE; document.head.append(m); 0")
    for ((what, script) in goes) {
      load(web, start)
      heard.clear()
      evaluate(web, script)
      waitFor(what) { heard.contains("finished $TWO") }
      assertEquals("$what: $heard", listOf("asked $TWO"), heard.filter { it.startsWith("asked") })
      assertEquals("two", text(web))
    }
    load(web, start)
    heard.clear()
    evaluate(web, go("about:blank"))
    waitFor("about:blank") { heard.contains("finished about:blank") }
    assertEquals("asked about:blank", heard.first())
    // Not for a place in the page, the app's own load, a form that posts, or back and forward.
    load(web, start)
    heard.clear()
    evaluate(web, go("#place"))
    // WebKit before macOS 26 has the next pages take the place of a text's #place in its list, so its history.back() would
    // pass over them. After a page with an address it adds them.
    onMain { web.loadUrl("data:text/html,<title>Between</title>") }
    waitFor("a page with an address") { heard.any { it.startsWith("finished data:") } }
    onMain { web.loadUrl("about:blank") }
    waitFor("the app's page") { heard.contains("finished about:blank") }
    onMain { web.reload() }
    waitFor("it again") { heard.count { it == "finished about:blank" } == 2 }
    assertEquals(emptyList<String>(), heard.filter { it.startsWith("asked") })
    evaluate(web, go(TWO))
    waitFor("the second") { heard.contains("finished $TWO") }
    heard.clear()
    evaluate(web, "history.back(); 0")
    waitFor("the first again") { heard.contains("finished about:blank") }
    evaluate(web, "var f = document.createElement('form'); f.method = 'post'; f.action = 'myapp://post'; document.body.append(f); f.submit(); 0")
    waitFor("the form") { heard.contains("finished myapp://post") }
    assertEquals("$heard", emptyList<String>(), heard.filter { it.startsWith("asked") })
    assertTrue("$heard", heard.contains("error myapp://post net::ERR_UNKNOWN_URL_SCHEME main"))
    assertEquals(emptyList<String>(), wrong)
  }

  /** A `#place` is one in the page on about:blank and data: too, whose addresses have no fragment to NSURL. */
  @Test fun aPlaceInAPageFromMemoryIsNotAsked() {
    val web = web()
    val page = "<title>There</title><a id='a' href='#x'>x</a><a id='b' href='#'>b</a>"
    val frame = "<iframe src=\"data:text/html,<a id=a href=%23x>x</a><script>onload = () => { a.click(); parent.postMessage(location.hash, '*') }</script>\"></iframe>"
    val pages = listOf<Pair<String, (WebView) -> Unit>>(
      Pair("no base", { it.loadDataWithBaseURL(null, page, "text/html", "utf-8", null) }),
      Pair("loadData", { it.loadData(page.replace("#", "%23"), "text/html", null) }),
      Pair("a web address", { it.put(page) }))
    for ((what, load) in pages) {
      override = { _, _ -> true }
      heard.clear()
      onMain { load(web) }
      waitFor(what) { heard.any { it.startsWith("finished") } }
      heard.clear()
      assertEquals(what, "[\"#x\",\"\",\"#y\"]", evaluate(web,
        "[(a.click(), location.hash), (b.click(), location.hash), (location.hash = 'y', location.hash)]"))
      quiet(700)  // `expect:` in webview.m gives a page up after 0.5 s
      assertEquals(what, emptyList<String>(), heard)
    }
    override = { _, _ -> false }
    load(web, "$start<script>onmessage = e => document.title = 'frame ' + e.data</script>$frame")
    waitFor("the frame") { heard.contains("title frame #x") }
    assertEquals(1, heard.count { it.startsWith("asked") })
  }

  @Test fun aFrameIsAskedForOnlyWhereItIsNoWebAddress() {
    val web = web()
    load(web, "$start<iframe srcdoc='in'></iframe><iframe src='about:blank'></iframe><iframe src='https://other.invalid/'></iframe>" +
      "<iframe src='data:text/html,<body>from data'></iframe><iframe src='myapp://frame'></iframe>")
    waitFor("the frames") { heard.count { it.startsWith("error") } == 2 }
    assertEquals(setOf("asked myapp://frame part", "asked data:text/html,<body>from data part"), heard.filter { it.startsWith("asked") }.toSet())
    assertEquals(setOf("error myapp://frame net::ERR_UNKNOWN_URL_SCHEME part", "error https://other.invalid/ $unreached part"),
      heard.filter { it.startsWith("error") }.toSet())
    assertEquals("the page itself is one page", 1, heard.count { it.startsWith("started") })
  }

  /** Taken by the app: no error, and the page and what the app reads of it stay as they were. */
  @Test fun aNavigationTheAppTakesLeavesThePageAsItWas() {
    val web = web()
    load(web, start)
    override = { _, _ -> true }
    val before = onMain { listOf(web.url, web.title, web.progress, web.originalUrl) }
    for (to in listOf(TWO, "myapp://callback?code=1", "https://other.invalid/", "about:blank")) {
      heard.clear()
      evaluate(web, go(to))
      waitFor("the question") { heard.isNotEmpty() }
      quiet()
      assertEquals(listOf("asked $to"), heard)
      assertEquals(before, onMain { listOf(web.url, web.title, web.progress, web.originalUrl) })
      assertEquals("[\"There\",5]", evaluate(web, "[document.title, kept]"))
    }
    override = { _, _ -> false }
    evaluate(web, go(TWO))
    waitFor("the next") { heard.contains("finished $TWO") }
  }

  // ---------------------------------------------------------------- back and forward (more in WebViewNetworkTest)

  @Test fun backWithoutANetwork() {
    val web = web()
    fun titles() = onMain { web.copyBackForwardList().let { l -> (0 until l.size).joinToString { l.getItemAtIndex(it).title } + " ${l.currentIndex}" } }
    fun end(of: String, move: () -> Unit) {
      heard.clear()
      onMain(move)
      waitFor("the end of $of") { heard.contains("finished $of") }
      quiet(100)
    }
    end("about:blank") { web.loadUrl("about:blank") }  // before there is a page
    load(web, "<title>a</title>1")
    load(web, "<title>b</title>2")
    val data = "data:text/html,<title>c</title>3".let { it to it.replace("<", "%3C").replace(">", "%3E") }
    end(data.second) { web.loadUrl(data.first) }
    end("myapp://no") { web.loadUrl("myapp://no") }
    assertEquals("about:blank, a, b, c, $errorTitle 4", titles())
    end(data.second) { web.goBack() }
    assertEquals("3", text(web))
    end(BASE) { web.goBack(); web.goBack() }
    assertEquals("1", text(web))
    assertEquals("about:blank, a, b, c, $errorTitle 1", titles())
    end("about:blank") { web.goBack() }
    assertEquals(false, onMain { web.canGoBack() })
    end(data.second) { web.goBackOrForward(3) }
    end("myapp://no") { web.goForward() }
    assertTrue("$heard", heard.contains("error myapp://no net::ERR_UNKNOWN_URL_SCHEME main"))
    assertEquals("about:blank, a, b, c, $errorTitle 4", titles())
    for (i in 1..60) load(web, "<title>$i</title>")
    assertEquals("as many as a device keeps", 50, onMain { web.copyBackForwardList().size })
    onMain { web.clearHistory() }
    assertEquals("60 0", titles())
    assertEquals(emptyList<String>(), wrong)
  }

  // ---------------------------------------------------------------- from within the question

  /** Whatever the app answers after it: the navigation ends, and what the app loads comes. */
  @Test fun theAppLoadsFromWithinTheQuestion() {
    val web = web()
    val loads = listOf<Triple<String, (WebView) -> Unit, List<String>>>(
      Triple("loadDataWithBaseURL", { it.put("<p>other</p>", OTHER) }, listOf("started $OTHER", "visited $OTHER", "visible $OTHER", "title about:blank", "finished $OTHER")),
      Triple("loadUrl", { it.loadUrl(ONE) }, listOf("started $ONE", "visited $ONE", "visible $ONE", "title One", "finished $ONE")),
      Triple("about:blank", { it.loadUrl("about:blank") }, listOf("started about:blank", "visited about:blank", "visible about:blank", "title about:blank", "finished about:blank")),
      Triple("two loads", { it.loadUrl(ONE); it.put("<p>other</p>", OTHER) }, listOf("started $OTHER", "visited $OTHER", "visible $OTHER", "title about:blank", "finished $OTHER")),
      Triple("reload", { it.reload() }, listOf("started $BASE", "visited $BASE", "visible $BASE", "finished $BASE")),  // the title it has is not said again
      Triple("an address that cannot be", { it.loadUrl("myapp://no") }, failed("myapp://no", "net::ERR_UNKNOWN_URL_SCHEME")),
      Triple("stopLoading", { it.stopLoading() }, emptyList()),
      Triple("stopLoading and a script", { it.stopLoading(); it.loadUrl("javascript:kept = 6") }, emptyList()),
      Triple("goBack", { it.goBack() }, listOf("started $BASE", "visited $BASE", "visible $BASE", "title Before", "finished $BASE")))
    for (to in listOf(TWO, "myapp://callback")) for (answer in listOf(true, false)) for ((what, load, hears) in loads) {
      load(web, "<title>Before</title>")
      load(web, start)
      heard.clear()
      override = { view, _ -> load(view); answer }
      evaluate(web, go(to))
      waitFor("$what from within $to") { heard.size > hears.size }
      quiet(100)
      assertEquals("$what from within $to, then $answer", listOf("asked $to") + hears, heard)
      override = { _, _ -> false }
    }
    assertEquals(emptyList<String>(), wrong)
  }

  /** WebKit ends the process if it is not told, once, what becomes of a navigation it holds: no such end here. */
  @Test fun aViewThatGoesAnswersWhatIsOpen() {
    for (i in 1..10) {
      val web = web(keep = false)
      load(web, start)
      override = { view, _ -> view.destroy(); i % 2 == 0 }
      onMain { web.evaluateJavascript(go(if (i % 3 == 0) TWO else "myapp://$i"), null) }
      waitFor("the question") { heard.any { it.startsWith("asked") } }
      heard.clear()
    }
    // Held, with a frame's beside it, and the app's main thread not free to be asked.
    for (i in 1..10) {
      val web = web(keep = false)
      load(web, start)
      heard.clear()
      onMain {
        web.evaluateJavascript("var f = document.createElement('iframe'); f.src = 'myapp://frame'; document.body.append(f); ${go("myapp://main")}", null)
        busy(60)
        web.destroy()
      }
    }
    quiet()
    assertEquals("nothing of a view that is gone", emptyList<String>(), heard)
    override = { _, _ -> false }
    load(web(), start)
  }

  private fun busy(ms: Long) {
    val end = System.nanoTime() + ms * 1_000_000
    while (System.nanoTime() < end) Thread.onSpinWait()
  }

  /** One the app forgets, without destroy(), and one this test leaves to the next. */
  @Test fun aViewThatIsForgottenAnswersWhatIsOpen() {
    val restless = "<script>setInterval(() => location.href = 'myapp://' + Math.random(), 3)</script>"
    override = { _, _ -> true }
    // Keep the views reachable until they have started asking, or an early GC collects them before WebKit sends anything.
    val kept = ArrayList<WebView>()
    val gone = (1..5).map {
      val web = web(keep = false)
      onMain { web.put(restless) }
      kept += web
      WeakReference(web)
    }
    waitFor("questions") { heard.count { it.startsWith("asked") } > 20 }
    kept.clear()
    waitFor("the views to be collected", 30) {
      System.gc()
      Thread.sleep(50)
      gone.count { it.get() == null } >= 4  // the last may still be in a register or a message
    }
    quiet(500)
    heard.clear()
    val left = web(keep = false)
    onMain { left.put("<script>setInterval(() => location.href = 'myapp://left/' + Math.random(), 3)</script>") }
    waitFor("more questions") { heard.count { it.startsWith("asked myapp://left/") } > 20 }
    onMain { assertTrue(left.settings.javaScriptEnabled) }
  }

  /** WebKit says nothing of a page that was let go and then stopped: `settle` must not wait for it for good, and the app hears an end. */
  @Test fun aPageThatChangesItsMindSettles() = onScreen { web ->
    val first = AtomicReference<String?>()
    val two = listOf("started $TWO", "visited $TWO", "visible $TWO", "title Two", "finished $TWO")
    val blank = listOf("started", "visited", "visible", "title", "finished").map { "$it about:blank" }
    val changes = listOf(
      "stops at once" to ("${go(TWO)}; window.stop(); 0" to null to listOf("asked $TWO") + two),
      "goes elsewhere at once" to ("${go(TWO)}; ${go("about:blank")}" to null to listOf("asked about:blank") + blank),
      "stops while the app is asked" to (go(TWO) to "window.stop()" to listOf("asked $TWO", "finished $TWO")),
      "goes elsewhere while the app is asked" to (go(TWO) to go("about:blank") to listOf("asked $TWO", "asked about:blank") + blank),
      "goes nowhere while the app is asked" to (go(TWO) to go("myapp://x") to listOf("asked $TWO", "asked myapp://x", "finished $TWO")),
      "goes to a data: address, as WebKit lets none" to (go(ONE) to null to listOf("asked $ONE", "finished $ONE")),
      "takes a frame away while the app is asked" to
        ("var f = document.createElement('iframe'); f.src = 'data:text/html,x'; document.body.append(f); 0" to "f.remove()" to listOf("asked data:text/html,x part")))
    override = { view, request ->
      first.getAndSet(null)?.let { script ->
        view.evaluateJavascript(script, null)
        busy(100)
      }
      request.url.scheme == "myapp"
    }
    for ((what, change) in changes) for (i in 1..3) {
      val (scripts, hears) = change
      load(web, start)
      // A late picture of the initial page could otherwise settle a cancelled navigation.
      waitFor("the initial page to be drawn", 3) { settled() }
      heard.clear()
      first.set(scripts.second)
      evaluate(web, scripts.first)
      quiet(200)
      waitFor("nothing to be drawn once the page $what", 3) { settled() }
      assertEquals("the page $what", hears, heard)
      load(web, start)
      waitFor("nothing to be drawn", 3) { settled() }
    }
  }

  /** Refused while the page still loads: on a device an error page has its place, so its own end is not heard. Here it loads on, and `settle` waits for that and
   *  no longer. An app with a network leaves it for the address, which ends it, before that one fails. */
  @Test fun aPageThatIsRefusedAnAddressWhileItLoadsSettles() = onScreen { web ->
    // Each frame adds the next before it has ended, so the page has turns of its own between them and still loads.
    val frames = "<body><script>var left = 40; function more() { if (left-- > 0) document.body.append(Object.assign(document.createElement('iframe'), " +
      "{srcdoc: '<script>for (const t = Date.now(); Date.now() < t + 20;); parent.more()<' + '/script>'})) } more()</script>"
    val stays = context.checkSelfPermission(android.Manifest.permission.INTERNET) != android.content.pm.PackageManager.PERMISSION_GRANTED  // the page does, and has no error page after it
    val errors = mapOf("https://bank.invalid/" to unreached, "myapp://x" to "net::ERR_UNKNOWN_URL_SCHEME")
    for ((to, error) in errors) for (stops in listOf(false, true)) {
      heard.clear()
      onMain { web.put("<title>There</title><script>setTimeout(() => location.href = '$to', 100)</script>$frames") }
      waitFor("the refusal") { heard.contains("finished $to") }
      if (stops) onMain { web.stopLoading() }
      waitFor("the page's own end", 5) { settled() }
      quiet(50)
      assertEquals(listOf("started $BASE", "visited $BASE", "visible $BASE", "asked $to") + failed(to, error).filter { !it.startsWith("title") }.take(if (stays || to.startsWith("myapp")) 3 else 5),
        heard.filter { !it.startsWith("title") && (it != "finished $BASE" || !network || to.startsWith("myapp")) })
    }
  }

  // ---------------------------------------------------------------- one load after another

  /** An address that differs from the page's behind the '#' only is a place in that page, but a text the app gives is a new page. */
  @Test fun theAppGoesToAPlaceInThePage() = onScreen { web ->
    fun hears(what: String, vararg events: String, load: (WebView) -> Unit) {
      heard.clear()
      val at = System.nanoTime()
      onMain { load(web) }
      waitFor(what) { heard.contains(events.last()) }
      waitFor("$what to be drawn", 5) { settled() }
      val took = (System.nanoTime() - at) / 1_000_000
      assertEquals(what, events.toList(), heard)
      assertTrue("$what took $took ms", took < 1900)
    }
    fun new(url: String, vararg title: String) = arrayOf("started $url", "visited $url", "visible $url", *title, "finished $url")
    val place = "$BASE#it's/a%20place"
    for (n in 1..3) hears("text $n", "started $place", "visited $place", "visible $place", "title $n", "finished $place") {
      it.put("<title>$n</title><p>text $n</p><script>var at = location.hash</script>", place)
    }.also { assertEquals("[\"text $n\",\"#it's/a%20place\"]", evaluate(web, "[document.querySelector('p').textContent, at]")) }
    evaluate(web, go(TWO))
    waitFor("the page's next") { heard.contains("finished $TWO") }
    assertEquals("the place is not the next page's", "\"\"", evaluate(web, "location.hash"))

    hears("an address", *new("$ONE#a", "title One")) { it.loadUrl("$ONE#a") }
    evaluate(web, "var kept = 5")
    hears("a place in it", "visited $ONE#b", "finished $ONE#b") { it.loadUrl("$ONE#b") }
    assertEquals("[5,\"#b\"]", evaluate(web, "[window.kept, location.hash]"))
    assertEquals(listOf("$ONE#b", "One"), onMain { listOf(web.url, web.title) })
    hears("the same address", *new("$ONE#b", "title One")) { it.loadUrl("$ONE#b") }
    assertEquals("[null,\"#b\"]", evaluate(web, "[window.kept, location.hash]"))
    hears("two places at once", "visited $ONE#d", "finished $ONE#d") { it.loadUrl("$ONE#c"); it.loadUrl("$ONE#d") }

    onMain { web.loadDataWithBaseURL(null, "text", "text/html", null, null) }
    waitFor("a text without an address") { heard.contains("finished about:blank") }
    hears("an empty page after it", *new("about:blank#x", "title about:blank#x")) { it.loadUrl("about:blank#x") }
    assertEquals("[\"\",\"#x\"]", evaluate(web, "[document.body.textContent, location.hash]"))
    assertEquals(emptyList<String>(), wrong)
  }

  /** Whichever page a load that is stopped leaves there, the app is told that one's address and title. */
  @Test fun aStoppedLoadIsThereOrIsNot() {
    val web = web()
    var there = 0
    for (i in 0 until 80) {
      load(web, start)
      heard.clear()
      onMain { web.loadUrl(ONE) }
      val until = System.nanoTime() + i % 40 * 700_000L
      while (System.nanoTime() < until) Thread.onSpinWait()
      onMain { web.stopLoading() }
      waitFor("the end of $i") { heard.contains("finished $ONE") }
      quiet(30)
      val title = evaluate(web, "document.title").trim('"')
      if (title == "One") there++
      assertEquals("$i: $heard", listOf(if (title == "One") ONE else "about:blank", title), onMain { listOf(web.url, web.title) })
      assertEquals("$i: $heard", if (title == "One") 1 else 0, heard.count { it == "started $ONE" })
    }
    println("stopped too late $there times of 80")
  }

  /** What an address that cannot be replaces is not heard of any more, stopped or not. */
  @Test fun aRefusedLoadEndsTheOneBefore() {
    val web = web()
    for (stops in listOf(false, true)) {
      load(web, start)
      heard.clear()
      onMain { web.put("<p>a", OTHER); web.loadUrl("myapp://no"); if (stops) web.stopLoading() }
      waitFor("the end") { heard.contains("finished myapp://no") }
      quiet(300)
      assertEquals("stops: $stops", failed("myapp://no", "net::ERR_UNKNOWN_URL_SCHEME"), heard)
    }
  }

  /** A `#place` that a load brought along, which was stopped, is not the next page's. */
  @Test fun aStoppedLoadLeavesNoPlaceBehind() {
    val web = web()
    load(web, start)
    onMain { web.put("<p>again", "$BASE#x"); web.stopLoading() }
    quiet(300)
    heard.clear()
    evaluate(web, go(TWO))
    waitFor("the page's next") { heard.contains("finished $TWO") }
    assertEquals("\"\"", evaluate(web, "location.hash"))
  }

  /** What an app hears of WebView's error page, as on a phone: a new title only where it is one, and that a reload is one. */
  @Test fun aFailedLoadHasAnErrorPage() {
    val web = web()
    load(web, start)
    val reloads = CopyOnWriteArrayList<Boolean>()
    onMain {
      val client = web.webViewClient
      web.webViewClient = object : WebViewClient() {
        override fun doUpdateVisitedHistory(view: WebView, url: String, isReload: Boolean) { reloads += isReload; client.doUpdateVisitedHistory(view, url, isReload) }
        override fun onPageCommitVisible(view: WebView, url: String) = client.onPageCommitVisible(view, url)
      }
    }
    fun end(what: String, hears: List<String>, move: () -> Unit) {
      heard.clear()
      onMain(move)
      waitFor("the end of $what") { heard.any { it.startsWith("visible") } }
      quiet(100)
      assertEquals(what, hears, heard)
    }
    val titled = listOf("visited myapp://no", "title $errorTitle", "visible myapp://no")
    end("a load", titled) { web.loadUrl("myapp://no") }
    assertEquals(listOf("myapp://no", errorTitle), onMain { listOf(web.url, web.title) })
    end("reload()", titled - "title $errorTitle") { web.reload() }
    end("the same address again, which has a title anew", titled) { web.loadUrl("myapp://no") }
    assertEquals(listOf(false, true, true), reloads)
    assertEquals("one entry", 2, onMain { web.copyBackForwardList().size })
    end("back", listOf("visited $BASE", "visible $BASE", "title There")) { web.goBack() }
    assertEquals("There", onMain { web.title })
    assertEquals("the entry keeps it", errorTitle, onMain { web.copyBackForwardList().getItemAtIndex(1).title })
    end("forward, from a page of another title", titled) { web.goForward() }
    end("another address", titled.map { it.replace("myapp://no", "myapp://other") }) { web.loadUrl("myapp://other") }
    end("back, from an error page", titled - "title $errorTitle") { web.goBack() }
    assertEquals(listOf(false, true, true, false, false, false, false), reloads)
  }

  /** Many apps have a page of their own for it, and load that from onReceivedError: it is not to be covered, whichever callback it comes from. */
  @Test fun theAppsOwnErrorPageStays() {
    val to = "myapp://no"
    val all = failed(to, "net::ERR_UNKNOWN_URL_SCHEME")
    val own = listOf("started $OTHER", "visited $OTHER", "visible $OTHER", "title Own", "finished $OTHER")
    // What is heard of the failed load by then; onPageFinished is its end in any case.
    for ((where, before) in listOf("error" to all.take(3), "visited" to all.take(4), "title" to all.take(5), "visible" to all)) {
      val web = web()
      load(web, start)
      heard.clear()
      within = { event, view -> if (event == where) { within = { _, _ -> }; view.put("<title>Own</title>own", OTHER) } }
      onMain { web.loadUrl(to) }
      waitFor("the app's page from $where") { heard.contains("finished $OTHER") }
      quiet()
      assertEquals("from $where", before + own, heard)
      assertEquals("from $where", "Own", onMain { web.title })
      assertEquals("from $where", "own", text(web))
    }
  }

  @Test fun aFallbackThatAlsoFailsHasItsOwnErrorPage() {
    val first = "myapp://a"
    val second = "myapp://b"
    val expected = failed(first, "net::ERR_UNKNOWN_URL_SCHEME").take(3) + failed(second, "net::ERR_UNKNOWN_URL_SCHEME")
    for (fromError in listOf(true, false)) {
      val web = web()
      heard.clear()
      if (fromError) within = { event, view ->
        if (event == "error") {
          within = { _, _ -> }
          view.loadUrl(second)
        }
      }
      onMain {
        web.loadUrl(first)
        if (!fromError) web.loadUrl(second)
      }
      waitFor("both failures") { heard.contains("finished $second") }
      quiet()
      assertEquals("from onReceivedError: $fromError", expected, heard)
      assertEquals(listOf(second, errorTitle), onMain { listOf(web.url, web.title) })
    }
  }

  @Test fun returningFromAnErrorRestoresTheTitleToTheApp() {
    val web = web()
    val page = "file:///android_asset/web/next.html"
    onMain { web.loadUrl(page) }
    waitFor("the page") { heard.contains("finished $page") && heard.contains("title Next") }
    evaluate(web, "history.pushState(null, '', '#pushed'); 0")
    waitFor("the second entry") { heard.contains("visited $page#pushed") }
    onMain { web.loadUrl("myapp://no") }
    waitFor("the error page") { heard.contains("visible myapp://no") }
    heard.clear()
    onMain { web.goBackOrForward(-2) }
    waitFor("back to the page") { heard.contains("finished $page") }
    quiet()
    assertEquals("Next", onMain { web.title })
    assertEquals(listOf("title Next"), heard.filter { it.startsWith("title ") })
  }

  @Test fun aViewDestroyedInAFailedLoadIsSilent() {
    val to = "myapp://no"
    val all = failed(to, "net::ERR_UNKNOWN_URL_SCHEME")
    for ((where, before) in listOf("visited" to all.take(4), "title" to all.take(5))) {
      val web = web(keep = false)
      load(web, start)
      heard.clear()
      within = { event, view -> if (event == where) { within = { _, _ -> }; view.destroy() } }
      onMain { web.loadUrl(to) }
      waitFor(where) { heard.any { it.startsWith(where) } }
      quiet()
      assertEquals("from $where", before, heard)
    }
  }

  /** Its app has heard no title yet, though the list it was given has one. */
  @Test fun aRestoredErrorPageHasItsTitleSaid() {
    val state = android.os.Bundle()
    val web = web()
    onMain { web.loadUrl("myapp://no") }
    waitFor("the error page") { heard.contains("visible myapp://no") }
    onMain { web.saveState(state) }
    val other = web()
    heard.clear()
    onMain { other.restoreState(state) }
    waitFor("the error page again") { heard.contains("visible myapp://no") }
    assertEquals(1, heard.count { it == "title $errorTitle" })
    assertEquals(errorTitle, onMain { other.title })
  }

  /** Chromium's words for it, which a device takes once, when it starts the app: here they follow the language. */
  @Test fun theErrorPageIsNamedInTheAppsLanguage() {
    assumeTrue("a device's is read once", runCatching { Class.forName("dev.apksim.Host", false, WebView::class.java.classLoader) }.isSuccess
      || android.os.Build.FINGERPRINT.startsWith("apksim/standalone/"))
    val names = mapOf("en-US" to "Webpage not available", "en-AU" to "Web page not available", "pt-BR" to "Página da Web não disponível", "pt-PT" to "Página Web não disponível",
      "es-MX" to "Página web no disponible", "de-AT" to "Webseite nicht verfügbar", "ja-JP" to "ウェブページへのアクセス不可", "zh-Hans-CN" to "网页无法打开", "zh-Hant-TW" to "網頁無法使用",
      "he-IL" to "דף האינטרנט אינו זמין", "nb-NO" to "Nettsiden er ikke tilgjengelig", "sr-Latn-RS" to "Veb-stranica nije dostupna", "eo" to "Webpage not available")
    val was = Locale.getDefault()
    val web = web()
    try {
      assertEquals(names, names.mapValues { (tag, _) ->
        Locale.setDefault(Locale.forLanguageTag(tag))
        heard.clear()
        onMain { web.loadUrl("myapp://$tag") }
        waitFor("the error page in $tag") { heard.contains("visible myapp://$tag") }
        onMain { web.title }
      })
    } finally {
      Locale.setDefault(was)
    }
  }

  /** No address to WebKit, which drops such a load; on a phone the text is there, at about:blank. */
  @Test fun aTextAtAScriptsAddressIsAPage() = onScreen { web ->
    val base = "javascript:1"
    for (html in listOf("<title>Kept</title>text", "text")) {
      heard.clear()
      onMain { web.put(html, base) }
      waitFor("the end") { heard.containsAll(listOf("finished $base", "visible $base")) }
      assertEquals(listOf("started $base", "visited $base", "title ${if (html == "text") "about:blank" else "Kept"}", "finished $base"), heard - "visible $base")
      assertEquals("about:blank", onMain { web.url })
      assertEquals("text", text(web))
    }
    waitFor("nothing to be drawn", 3) { settled() }
    load(web, start)
  }

  /** Many in a row, of one origin or each of its own, which has a process of its own in WebKit: the last is always there. */
  @Test fun theLastOfManyLoadsIsThere() {
    val web = web()
    val slow = ArrayList<Long>()
    for (i in 1..150) {
      val base = "https://site${i % 7}.invalid/$i"
      heard.clear()
      val at = System.nanoTime()
      onMain {
        for (n in 1..i % 4) when ((i + n) % 5) {
          0 -> web.loadUrl(ONE)
          1 -> web.put("<p>first</p>", "https://site${(i + n) % 7}.invalid/")
          2 -> web.put("<p>first</p>", base)
          3 -> web.loadUrl("about:blank")
          4 -> { web.put("<p>first</p>", "https://first$i.invalid/"); web.stopLoading() }
        }
      }
      if (i % 3 == 0) Thread.sleep((i % 40).toLong())  // the first has started by now, or has committed
      onMain { web.put("<p>last $i</p>", base) }
      waitFor("page $i") { heard.contains("finished $base") && text(web) == "last $i" }
      slow += (System.nanoTime() - at) / 1_000_000
      assertEquals("page $i: $heard", emptyList<String>(), heard.filter { it.startsWith("error") || it.startsWith("asked") })
    }
    slow.sort()
    assertTrue("none waited for a load that was gone: the slowest took ${slow.takeLast(5)} ms", slow.last() < 1900)
  }

  /** The app loads as an earlier load of its own is about to be there: that one's end must not make this one the page's. */
  @Test fun aLoadAsAnotherEndsIsStillTheAppsOwn() {
    val web = web()
    for (i in 1..300) {
      val base = "https://site${i % 7}.invalid/again$i"
      heard.clear()
      onMain {
        web.put("<p>first</p>", base)
        web.loadUrl("about:blank")
      }
      Thread.sleep(8L + i % 24)
      onMain { web.put("<p>$i</p>", base) }
      waitFor("page $i") { heard.contains("finished $base") }
      assertEquals("page $i: $heard", emptyList<String>(), heard.filter { it.startsWith("asked") })
    }
  }

  /** A page that reloads itself after the app loaded or reloaded it is the page's own navigation, and asked about. */
  @Test fun aPagesOwnReloadOfWhatTheAppLoadedIsAsked() {
    val web = web()
    onMain { web.settings.allowFileAccess = true }
    val file = "file:///android_asset/web/next.html"
    onMain { web.loadUrl(file) }
    waitFor("the file") { heard.contains("finished $file") }
    heard.clear()
    evaluate(web, "location.reload(); 0")
    waitFor("the file again") { heard.contains("finished $file") }
    assertEquals("$heard", listOf("asked $file"), heard.filter { it.startsWith("asked") })

    load(web, start)
    evaluate(web, "history.pushState(null, '', 'b.html'); 0")
    heard.clear()
    val pushed = BASE.replace("page.html", "b.html")
    onMain { web.reload() }
    waitFor("the reload") { heard.any { it.startsWith("finished") } }
    heard.clear()
    evaluate(web, "location.href = '$BASE'; 0")
    waitFor("the page's own navigation from $pushed") { heard.any { it.startsWith("asked") } }
  }

  // ---------------------------------------------------------------- pages that take their time

  private fun onScreen(block: (WebView) -> Unit) {
    ActivityScenario.launch<WebViewActivity>(Intent(context, WebViewActivity::class.java).putExtra("blank", true)).use { scenario ->
      val activity = AtomicReference<WebViewActivity>()
      scenario.onActivity { activity.set(it) }
      block(web(activity.get().web))
    }
  }

  /** What `settle` waits for in a page: apksim's own, so read from there. */
  private fun settled(): Boolean {
    val host = runCatching { Class.forName("dev.apksim.Host", false, WebView::class.java.classLoader) }.getOrNull()
    if (host != null) return onMain { host.getField("drawingElsewhere").get(null) == null }
    if (android.os.Build.FINGERPRINT.startsWith("apksim/standalone/")) {
      return instrumentation.uiAutomation.executeShellCommand("apksim settle 0").use {
        android.os.ParcelFileDescriptor.AutoCloseInputStream(it).readBytes().decodeToString().trim().startsWith("settled")
      }
    }
    return true
  }

  /** As a device: nothing is heard of a load whose server does not answer, and it ends at once when the app has had enough. */
  @Test fun slowLoadIsStoppedOrReplacedAtOnce() {
    needsSlowPages()
    val endings = listOf<Triple<String, (WebView) -> Unit, List<String>>>(
      Triple("stopLoading", { it.stopLoading() }, listOf("finished $HANGS")),
      Triple("loadDataWithBaseURL", { it.put("<p>other</p>", OTHER) }, listOf("started $OTHER", "visited $OTHER", "visible $OTHER", "title about:blank", "finished $OTHER")),
      Triple("loadUrl", { it.loadUrl(ONE) }, listOf("started $ONE", "visited $ONE", "visible $ONE", "title One", "finished $ONE")),
      Triple("another slow page", { it.loadUrl("$TEST://page/slow?ms=30") }, listOf("$TEST://page/slow?ms=30").flatMap { listOf("started $it", "visited $it", "visible $it", "title /slow", "finished $it") }),
      Triple("an address that cannot be", { it.loadUrl("https://no.invalid/") }, failed("https://no.invalid/", unreached)))
    // The app's own load, or where the page went; sooner and later; in a view with a page and in a new one.
    for ((what, end, hears) in endings) for (own in listOf(true, false)) for (after in listOf(0L, 5L, 30L, 400L)) {
      val web = if (own && after != 5L) web().also { load(it, start) } else web()
      if (!own) load(web, start)
      heard.clear()
      if (own) onMain { web.loadUrl(HANGS); if (after == 0L) end(web) }
      else evaluate(web, go(HANGS)).also { waitFor("the question") { heard.remove("asked $HANGS") } }
      if (after > 0 || !own) {
        Thread.sleep(after)
        if (own) assertEquals(HANGS, onMain { web.url })
        assertEquals("nothing is heard of it", emptyList<String>(), heard)
        onMain { end(web) }
      }
      val at = System.nanoTime()
      waitFor("$what after $after ms") { heard.size >= hears.size }
      val took = (System.nanoTime() - at) / 1_000_000
      assertTrue("$what after $after ms took $took ms", took < 1500)
      quiet(50)
      assertEquals("$what after $after ms, own $own", hears, heard)
      if (what == "stopLoading" && (!own || after != 5L)) {
        assertEquals("the page before is there again", listOf("about:blank", "There"), onMain { listOf(web.url, web.title) })
        assertEquals("there", text(web).substringBefore("var"))
        evaluate(web, "document.title = 'Still'")
        waitFor("its title") { heard.contains("title Still") }
      }
      onMain { web.destroy() }
    }
    assertEquals(emptyList<String>(), wrong)
  }

  /** The page goes on from its onload and has an end of its own after that, when the next is on its way. */
  @Test fun slowPageBehindOneThatEndsMeanwhile() {
    needsSlowPages()
    onScreen { web ->
      val next = "$TEST://page/slow?ms=700"
      val there = "<title>There</title><body onload=\"location.href = '$next'; setTimeout(() => { for (const t = Date.now(); Date.now() < t + 100;); }, 0)\">there"
      val first = listOf("started $BASE", "visited $BASE", "visible $BASE", "title There", "asked $next", "finished $BASE")
      for (stop in listOf("not", "after", "within")) for (i in 1..3) {
        load(web, start)
        waitFor("nothing to be drawn") { settled() }
        heard.clear()
        atEnd = { view, url -> if (stop == "within" && url == BASE) view.stopLoading() }
        onMain { web.put(there) }
        waitFor("the end of the first") { heard.contains("finished $BASE") }
        if (stop == "after") quiet(50).also { onMain { web.stopLoading() } }
        waitFor("the end of the next") {
          val settled = settled()
          assertTrue("settled with the next page on its way: $heard", !settled || heard.contains("finished $next"))
          heard.contains("finished $next")
        }
        if (stop != "not") quiet(900)
        assertEquals("stopped: $stop", first.sorted() + if (stop == "not") listOf("started $next", "visited $next", "visible $next", "title /slow", "finished $next") else listOf("finished $next"),
          heard.take(first.size).sorted() + heard.drop(first.size))
        waitFor("its picture", 5) { settled() }
        atEnd = { _, _ -> }
      }
      assertEquals(emptyList<String>(), wrong)
    }
  }

  /** A second link before the first has arrived: that one ends as a load that is stopped does, and the second is a page like any. */
  @Test fun slowLinkIsLeftForAnother() {
    needsSlowPages()
    onScreen { web ->
      val seconds = mapOf(TWO to "title Two", "about:blank" to "title about:blank", "$TEST://page/two?ms=300" to "title /two", HANGS to null)
      // Issue 1303: replace an allowed link even before WebKit starts its provisional load.
      for ((to, title) in seconds) for (after in listOf(0L, 60L, 300L)) {
        load(web, start)
        heard.clear()
        evaluate(web, go(HANGS))
        waitFor("the question") { heard.isNotEmpty() }
        Thread.sleep(after)
        evaluate(web, go(to))
        waitFor("the second question") { heard.count { it.startsWith("asked") } == 2 }
        if (to == HANGS) {
          waitFor("the first's end") { heard.contains("finished $HANGS") }
          quiet(700)
          assertEquals(listOf("asked $HANGS", "asked $HANGS", "finished $HANGS"), heard)
          assertTrue("the second is on its way", !settled())
          heard.clear()
          onMain { web.stopLoading() }
          waitFor("its end") { heard.isNotEmpty() }
          quiet(50)
          assertEquals(listOf("finished $HANGS"), heard)
        } else {
          waitFor("the second") {
            val settled = settled()
            assertTrue("settled with the second on its way: $heard", !settled || heard.contains("finished $to"))
            heard.contains("finished $to")
          }
          quiet(50)
          assertEquals(listOf("asked $HANGS", "asked $to", "finished $HANGS", "started $to", "visited $to", "visible $to") + listOfNotNull(title) + "finished $to", heard)
        }
        waitFor("nothing to be drawn", 5) { settled() }
      }
      assertEquals(emptyList<String>(), wrong)
    }
  }

  /** The loop of [theLastOfManyLoadsIsThere], each time with a load that hangs before it. */
  @Test fun slowLoadsManyInARow() {
    needsSlowPages()
    val web = web()
    val slow = ArrayList<Long>()
    for (i in 1..200) {
      val base = "https://site${i % 7}.invalid/$i"
      heard.clear()
      onMain { web.loadUrl(if (i % 2 == 0) HANGS else "$TEST://page/x?ms=${i % 11}") }
      Thread.sleep((i * 7 % 60).toLong())
      val at = System.nanoTime()
      onMain {
        if (i % 5 == 0) web.stopLoading()
        if (i % 3 == 0) web.loadUrl(HANGS)
        web.put("<p>last $i</p>", base)
      }
      waitFor("page $i") { heard.contains("finished $base") && text(web) == "last $i" }
      slow += (System.nanoTime() - at) / 1_000_000
    }
    slow.sort()
    assertTrue("the slowest took ${slow.takeLast(5)} ms", slow.last() < 1900)
  }

  /** A redirect of the app's own load is asked about, on a device the first thing an app hears of a sign-in that is done. */
  @Test fun slowPagesRedirect() {
    needsSlowPages()
    for (own in listOf(true, false)) for (to in listOf("myapp://callback?code=1", "$TEST://page/two")) for (taken in listOf(true, false)) {
      val from = "$TEST://to?$to"
      val web = web()  // TestPages' tasks do not end with a load WebKit gave up
      load(web, start)
      heard.clear()
      override = { _, request -> taken && request.isRedirect }
      if (own) onMain { web.loadUrl(from) } else evaluate(web, go(from))
      waitFor("the end of $from") { heard.any { it.startsWith("finished") } }
      quiet(100)
      val hears = when {
        taken -> listOf("finished $to")
        to.startsWith("myapp") -> failed(to, "net::ERR_UNKNOWN_URL_SCHEME")
        else -> listOf("started $to", "visited $to", "visible $to", "title /two", "finished $to")
      }
      assertEquals("own $own, taken $taken", (if (own) emptyList() else listOf("asked $from")) + "asked $to redirect" + hears, heard)
      assertEquals(if (taken) "about:blank" else to, onMain { web.url })
      override = { _, _ -> false }
    }
    val web = web()
    load(web, start)
    heard.clear()
    override = { view, request -> if (request.isRedirect) view.put("<p>other</p>", OTHER); false }
    onMain { web.loadUrl("$TEST://to?myapp://callback") }
    waitFor("the app's page") { heard.contains("finished $OTHER") }
    quiet(100)
    assertEquals(listOf("asked myapp://callback redirect", "started $OTHER", "visited $OTHER", "visible $OTHER", "title about:blank", "finished $OTHER"), heard)
    assertEquals(emptyList<String>(), wrong)
  }

  /** While the app's load is on its way the page there was goes nowhere by a script. */
  @Test fun slowLoadIsNotLeftByThePageBefore() {
    needsSlowPages()
    override = { _, _ -> true }
    for (own in listOf("$TEST://page/slow?ms=300", BASE)) for (i in 1..10) {
      val web = web()
      load(web, start)
      evaluate(web, "setInterval(() => location.href = 'myapp://x', ${i % 3 * 4 + 1}); 0")
      waitFor("the page's own moves") { heard.any { it.startsWith("asked") } }
      onMain { if (own == BASE) web.put("<p>the app's") else web.loadUrl(own) }
      quiet(100)
      heard.removeAll { it.startsWith("asked") }
      waitFor("the app's page") { heard.contains("finished $own") }
      assertTrue("$i: $heard", heard.none { it.startsWith("asked") })
      onMain { web.destroy() }
      heard.clear()
    }
  }

  /** The page's process ends while a question is open: the app hears it as a failed page, once. */
  @Test fun slowPageCrashesWhileItAsks() {
    needsSlowPages()
    for (answer in listOf(true, false)) {
      val web = web()
      load(web, start)
      heard.clear()
      override = { _, _ -> busy(600); answer }
      evaluate(web, "setTimeout(() => new Image().src = '$TEST://crash', 100); ${go(TWO)}")
      waitFor("the failure") { heard.any { it.startsWith("finished") } }
      quiet()
      assertEquals(listOf("asked $TWO", "started about:blank", "error about:blank net::ERR_FAILED main", "finished about:blank"), heard)
      override = { _, _ -> false }
      load(web, start)
      assertEquals("there", text(web).substringBefore("var"))
    }
  }

  /** `settle` waits for a page somebody sees: one that hangs in a hidden view would hold it for good. */
  @Test fun slowLoadHoldsSettleOnlyWhereItIsSeen() {
    needsSlowPages()
    onScreen { web ->
      onMain { web.visibility = View.INVISIBLE; web.put(start) }
      assertTrue("a page from memory, also where nobody sees it", !settled())
      waitFor("a hidden page's end") { settled() }
      onMain { web.loadUrl(HANGS) }
      for (i in 1..20) { assertTrue("a hidden load", settled()); Thread.sleep(20) }
      onMain { web.visibility = View.VISIBLE }
      for (i in 1..20) { assertTrue("a load that is seen", !settled()); Thread.sleep(20) }
      onMain { web.visibility = View.GONE }
      assertTrue("hidden again", settled())
      // Shown as the page is there: its picture is waited for.
      onMain { web.put("<body style='background:#00f'>") }
      waitFor("onPageFinished") { heard.last() == "finished $BASE" }
      onMain { web.visibility = View.VISIBLE }
      assertTrue("its picture is still to come", !settled())
      waitFor("its picture") { settled() }
      // From the question on until the page is there.
      heard.clear()
      evaluate(web, go("$TEST://page/slow?ms=300"))
      waitFor("the question") { heard.isNotEmpty() }
      waitFor("the page") {
        assertTrue("a link's page on its way: $heard", !settled() || heard.any { it.startsWith("finished") })
        heard.any { it.startsWith("finished") }
      }
      waitFor("its picture") { settled() }
    }
  }

  private companion object {
    const val BASE = "https://example.invalid/page.html"
    const val OTHER = "https://other.invalid/"
    const val ONE = "data:text/html,%3Ctitle%3EOne%3C/title%3E%3Cp%3Eone"
    const val TWO = "blob:"
    const val MADE = "URL.createObjectURL(new Blob(['<title>Two</title><p>two'], {type: 'text/html'}))"
    const val TEST = "apksim-test"
    const val HANGS = "apksim-test-hang://x"
  }
}

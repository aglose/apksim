package dev.apksim.composeapp

import android.graphics.Bitmap
import android.os.Build
import android.os.Looper
import android.os.Message
import android.webkit.CookieManager
import android.webkit.WebChromeClient
import android.webkit.WebResourceError
import android.webkit.WebResourceRequest
import android.webkit.WebResourceResponse
import android.webkit.WebSettings
import android.webkit.WebView
import android.webkit.WebViewClient
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import java.net.URLEncoder
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.atomic.AtomicReference
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.rules.Timeout
import org.junit.runner.RunWith

/**
 * Pages from web addresses (issue 916): what loads, and what the app hears. Only with `-e webviewWeb PORT` and the servers of
 * scripts/webview-fixture.py behind *.apksim.test (webview-check.py part `web`); PORT is the plain one's.
 */
@RunWith(AndroidJUnit4::class)
class WebViewNetworkTest {
  private val instrumentation = InstrumentationRegistry.getInstrumentation()
  private val context = instrumentation.targetContext
  private val port: String? = InstrumentationRegistry.getArguments().getString("webviewWeb")
  private val views = ArrayList<WebView>()
  private val heard = CopyOnWriteArrayList<String>()
  private val wrong = CopyOnWriteArrayList<String>()
  @Volatile private var resends = false
  @Volatile private var override: (WebView, WebResourceRequest) -> Boolean = { _, _ -> false }

  @get:Rule val timeout: Timeout = Timeout.seconds(120)

  @Before fun needsTheServers() = assumeTrue("no -e webviewWeb PORT", port != null)

  @After fun destroy() = onMain { for (v in views) v.destroy() }

  private fun <T> onMain(block: () -> T): T {
    val result = AtomicReference<Result<T>>()
    instrumentation.runOnMainSync { result.set(runCatching(block)) }
    return result.get().getOrThrow()
  }

  private fun waitFor(what: String, seconds: Int = 20, condition: () -> Boolean) {
    val deadline = System.nanoTime() + seconds * 1_000_000_000L
    while (!condition()) {
      if (System.nanoTime() >= deadline) throw AssertionError("timed out waiting for $what; heard $heard")
      Thread.sleep(5)
    }
  }

  private fun quiet(ms: Long = 500) {
    Thread.sleep(ms)
    onMain {}
  }

  private fun more(request: WebResourceRequest) = (if (request.isForMainFrame) "" else " part") + if (request.method == "GET") "" else " ${request.method}"

  private open inner class Client : WebViewClient() {
    override fun onLoadResource(view: WebView, url: String) { heard += "resource $url" }
    override fun onPageStarted(view: WebView, url: String, favicon: Bitmap?) { heard += "started $url" }
    override fun doUpdateVisitedHistory(view: WebView, url: String, isReload: Boolean) { heard += "visited $url${if (isReload) " again" else ""}" }
    override fun onPageCommitVisible(view: WebView, url: String) { heard += "visible $url" }
    override fun onPageFinished(view: WebView, url: String) {
      heard += "finished $url"
      if (view.progress != 100) wrong += "progress ${view.progress} in onPageFinished $url"
    }
    override fun onReceivedError(view: WebView, request: WebResourceRequest, error: WebResourceError) {
      heard += "error ${request.url} ${error.errorCode} ${error.description}${more(request)}"
    }
    override fun onReceivedHttpError(view: WebView, request: WebResourceRequest, response: WebResourceResponse) {
      heard += "http ${request.url} ${response.statusCode} ${response.reasonPhrase} ${response.mimeType}${more(request)}"
      if (response.data != null || response.responseHeaders.none { it.key.equals("Content-Length", true) }) wrong += "${response.responseHeaders} ${response.data}"
    }
    override fun shouldOverrideUrlLoading(view: WebView, request: WebResourceRequest): Boolean {
      heard += "asked ${request.url}${if (request.isRedirect) " redirect" else ""}"
      if (request.method != "GET" || !request.isForMainFrame || Looper.myLooper() != Looper.getMainLooper()) wrong += "asked for ${request.method} ${request.url}"
      return override(view, request)
    }
    override fun onFormResubmission(view: WebView, dontResend: Message, resend: Message) {
      heard += "resubmission"
      if (resends) resend.sendToTarget() else super.onFormResubmission(view, dontResend, resend)
    }
  }

  private fun web(client: WebViewClient = Client()): WebView = onMain {
    WebView(context).also { web ->
      views += web
      web.settings.javaScriptEnabled = true
      web.webViewClient = client
      web.webChromeClient = object : WebChromeClient() {
        override fun onReceivedTitle(view: WebView, title: String?) { heard += "title $title" }
      }
    }
  }

  /** Loads and waits for its end; what the app heard. */
  private fun load(web: WebView, url: String, end: String = url): List<String> {
    heard.clear()
    onMain { web.loadUrl(url) }
    waitFor("the end of $end") { heard.contains("finished $end") }
    quiet(100)
    return heard.toList()
  }

  private fun evaluate(web: WebView, script: String): String {
    val value = AtomicReference<String>()
    onMain { web.evaluateJavascript(script) { value.set(it ?: "null") } }
    waitFor("the result of $script") { value.get() != null }
    return value.get().trim('"')
  }

  private fun text(web: WebView) = evaluate(web, "document.body.textContent")

  private fun page(html: String, title: String = "page", at: String = WEB) =
    "$at/page?title=$title&html=${URLEncoder.encode(html, "utf-8")}"

  private fun arrives(url: String, title: String) = listOf("started $url", "visited $url", "visible $url", "title $title", "finished $url")

  // ---------------------------------------------------------------- the callbacks

  @Test fun aPageArrives() {
    val web = web()
    for (at in listOf(WEB, PLAIN, "http://127.0.0.1:$port")) {
      assertEquals(listOf("resource $at/ok") + arrives("$at/ok", "ok"), load(web, "$at/ok"))
      assertEquals("$at/ok ok", onMain { "${web.url} ${web.title}" })
      assertEquals("ok", text(web))
    }
    assertEquals("an address is written as a browser writes it", "started $WEB/", load(web, " HTTPS://web.apksim.test ", "$WEB/").first { it.startsWith("started") })
    assertEquals(emptyList<String>(), wrong)
  }

  @Test fun theAppIsAskedOnEveryHop() {
    val web = web()
    val last = "$PLAIN/ok"
    val second = "$OTHER/redirect?to=$last"
    val first = "$WEB/redirect?to=${URLEncoder.encode(second, "utf-8")}"
    assertEquals(listOf("resource $first", "asked $second redirect", "asked $last redirect") + arrives(last, "ok"), load(web, first, last))
    assertEquals(last, onMain { web.url })
    // The sign-in's last hop is the app's: no error, and the page that was there stays.
    val back = "$WEB/redirect?to=${URLEncoder.encode("myapp://cb?code=1", "utf-8")}"
    override = { _, request -> request.url.scheme == "myapp" }
    assertEquals(listOf("resource $back", "asked myapp://cb?code=1 redirect", "finished myapp://cb?code=1"), load(web, back, "myapp://cb?code=1"))
    assertEquals("$last ok", onMain { "${web.url} ${web.title}" })
    assertEquals("ok", text(web))
    // Or it loads another from within the question.
    override = { view, request -> (request.url.scheme == "myapp").also { if (it) view.loadUrl("$WEB/count?after") } }
    load(web, back, "$WEB/count?after")
    assertEquals("$heard", listOf("finished $WEB/count?after"), heard.filter { it.startsWith("finished") || it.startsWith("error") })
    assertEquals(emptyList<String>(), wrong)
  }

  @Test fun anHttpErrorIsAPageToo() {
    val web = web()
    assertEquals(listOf("resource $WEB/gone", "http $WEB/gone 404 Not Found text/html") + arrives("$WEB/gone", "gone"), load(web, "$WEB/gone"))
    assertEquals("no such page", text(web))
    assertEquals(listOf("resource $WEB/login", "http $WEB/login 401 Unauthorized text/html") + arrives("$WEB/login", "login"), load(web, "$WEB/login"))
    assertEquals("who are you", text(web))
    assertEquals(emptyList<String>(), wrong)
  }

  /** Some servers say 999 to a client they take for a robot; WebResourceResponse's public constructor takes no such status. */
  @Test fun anHttpStatusThatIsNoneIsHeard() {
    val web = web()
    load(web, "$WEB/odd")
    assertEquals("$heard", 1, heard.count { it.contains("999") })
  }

  /** A second pull to refresh while the first is still on its way. */
  @Test fun reloadTwiceStaysOnThePage() {
    val web = web()
    load(web, "$WEB/ok")
    evaluate(web, "location.href = '$WEB/slow?ms=50'; 0")
    waitFor("the link's page") { heard.contains("finished $WEB/slow?ms=50") }
    heard.clear()
    onMain { web.reload(); web.reload() }
    waitFor("it again") { heard.contains("finished $WEB/slow?ms=50") }
    quiet()
    onMain { web.reload() }
    Thread.sleep(20)
    onMain { web.reload() }
    waitFor("and again") { heard.count { it == "finished $WEB/slow?ms=50" } >= 2 }
    quiet()
    assertEquals("$WEB/slow?ms=50", onMain { web.url })
    assertEquals("$heard", emptyList<String>(), heard.filter { it.contains("$WEB/ok") })
  }

  /** The app gives up a load, loads another from within onPageFinished and gives that up too. */
  @Test fun aLoadFromWithinTheEndOfAnotherCanBeStopped() {
    val ends = ArrayList<String>()
    val web = web(object : Client() {
      override fun onPageFinished(view: WebView, url: String) {
        super.onPageFinished(view, url)
        ends += url
        if (ends.size == 1) { view.loadUrl("$WEB/hang?second"); view.stopLoading() }
      }
    })
    onMain { web.loadUrl("$WEB/hang?first") }
    quiet(300)
    onMain { web.stopLoading() }
    waitFor("both ends") { ends.size == 2 }
    assertEquals(listOf("$WEB/hang?first", "$WEB/hang?second"), ends)
  }

  @Test fun nothingAndAFileLeaveThePageThere() {
    val web = web()
    load(web, "$WEB/ok")
    assertEquals(listOf("resource $WEB/nothing", "finished $WEB/nothing"), load(web, "$WEB/nothing"))
    assertEquals("$WEB/ok", onMain { web.url })
    heard.clear()
    onMain { web.loadUrl("$WEB/file") }
    waitFor("the request") { heard.isNotEmpty() }
    quiet(1000)
    assertEquals(listOf("resource $WEB/file"), heard.toList())
    assertEquals("$WEB/ok", onMain { web.url })
    assertEquals("ok", text(web))
    load(web, "$WEB/count")  // and the next one loads
    // A PDF is one to a WebView, which has no viewer.
    heard.clear()
    onMain { web.loadUrl("$WEB/pdf") }
    waitFor("the request") { heard.isNotEmpty() }
    quiet(1000)
    assertEquals(listOf("resource $WEB/pdf"), heard.toList())
    assertEquals("$WEB/count", onMain { web.url })
  }

  /** "Your download will start": the page's own end is heard all the same. */
  @Test fun aPageThatGoesToAFileWhileItLoadsEnds() {
    for ((to, heardOfIt) in listOf("/file" to emptyList(), "/nothing" to listOf("finished $WEB/nothing"))) {
      val web = web()
      val url = page("<img src='/pixel?ms=900'><script>setTimeout(() => { location.href = '$to' }, 100)</script>")
      load(web, url)
      quiet(1200)
      assertEquals("$heard", heardOfIt + "finished $url", heard.filter { it.startsWith("finished") || it.startsWith("error") })
      assertEquals(url, onMain { web.url })
      // The app's own next load does the same to a page that is still loading.
      heard.clear()
      val slow = page("<img src='/pixel?ms=3000'>", "slow")
      onMain { web.loadUrl(slow) }
      waitFor("the page") { heard.contains("visible $slow") }
      onMain { web.loadUrl("$WEB$to") }
      waitFor("the end") { heard.contains("finished $slow") }
      quiet()
      assertEquals("$heard", heardOfIt + "finished $slow", heard.filter { it.startsWith("finished") || it.startsWith("error") })
    }
  }

  /** The first load of a view may end without a page, and the app reloads. */
  @Test fun reloadWithoutAPageLoadsAgain() {
    val cb = "$WEB/redirect?to=${URLEncoder.encode("myapp://cb", "utf-8")}"
    override = { _, request -> request.url.scheme == "myapp" }
    for (url in listOf("$WEB/nothing", "$WEB/file", "$WEB/hang", cb)) {
      val web = web()
      heard.clear()
      onMain { web.loadUrl(url) }
      waitFor("the request") { heard.contains("resource $url") }
      quiet()
      onMain { web.stopLoading() }
      quiet()
      heard.clear()
      onMain { web.reload() }
      waitFor("$url again") { heard.contains("resource $url") }
      onMain { web.stopLoading() }
    }
  }

  @Test fun aFailureHasAndroidsNameForIt() {
    val web = web()
    val names = mapOf(
      "https://refused.apksim.test/a" to "-6 net::ERR_CONNECTION_REFUSED",
      "http://refused.apksim.test/a" to "-6 net::ERR_CONNECTION_REFUSED",
      // Longer than a part of a name may be: no resolver asks another machine for it.
      "https://${"a".repeat(64)}.apksim.test/" to "-2 net::ERR_NAME_NOT_RESOLVED",
      "https://bad.apksim.test/ok" to "-11 net::ERR_CERT_AUTHORITY_INVALID",
      "https://plain.apksim.test/ok" to "-11 net::ERR_SSL_PROTOCOL_ERROR",
      "$WEB/redirect?to=/redirect%3Fto%3Dhttps://refused.apksim.test/b" to "-6 net::ERR_CONNECTION_REFUSED")
    load(web, "$WEB/ok")
    for ((url, error) in names) {
      val end = if (url.contains("refused.apksim.test/b")) "https://refused.apksim.test/b" else url
      val got = load(web, url, end).filter { !it.startsWith("resource") && !it.startsWith("asked") }
      assertEquals(listOf("started $end", "error $end $error", "finished $end"), got)
      assertEquals(end, onMain { web.url })
    }
    // Reloading what failed asks for that again.
    heard.clear()
    onMain { web.reload() }
    waitFor("the end") { heard.contains("finished https://refused.apksim.test/b") }
    assertTrue("$heard", heard.any { it.startsWith("error https://refused.apksim.test/b") })
    // To the app the page before has gone: a #place in it is a page to load, not a move.
    val there = load(web, "$WEB/ok#there")
    assertEquals("$there", listOf("resource $WEB/ok", "started $WEB/ok#there"), there.filter { it.startsWith("resource") || it.startsWith("started") })
    assertEquals("$WEB/ok#there ok", onMain { "${web.url} ${web.title}" })
    assertEquals("ok", text(web))
    assertEquals(emptyList<String>(), wrong)
  }

  @Test fun aPageThatBreaksOffStays() {
    val web = web()
    val got = load(web, "$WEB/broken")
    assertEquals("$got", 1, got.count { it.startsWith("started") })
    assertEquals("$got", 1, got.count { it.startsWith("finished") })
    assertTrue(text(web).contains("half a page"))
  }

  @Test fun aServerThatNeverAnswersHoldsNobodyUp() {
    val web = web()
    load(web, "$WEB/ok")
    fun hang() {
      heard.clear()
      onMain { web.loadUrl("$WEB/hang") }
      waitFor("the request") { heard.contains("resource $WEB/hang") }
      quiet(700)
      assertEquals(listOf("resource $WEB/hang"), heard.toList())
    }
    hang()
    onMain { web.stopLoading() }
    waitFor("the end", 3) { heard.contains("finished $WEB/hang") }
    quiet()
    assertEquals(listOf("resource $WEB/hang", "finished $WEB/hang"), heard.toList())
    assertEquals("$WEB/ok", onMain { web.url })
    hang()
    val at = System.nanoTime()
    load(web, "$WEB/count")
    assertTrue("${(System.nanoTime() - at) / 1_000_000} ms", System.nanoTime() - at < 3_000_000_000L)
    assertEquals(listOf("finished $WEB/count"), heard.filter { it.startsWith("finished") })
  }

  // ---------------------------------------------------------------- what is in a page

  @Test fun whatAPageAsksFor() {
    val web = web()
    val url = page("""<img src="$WEB/pixel"><img src="$WEB/gone"><img src="https://refused.apksim.test/image"><iframe src="$OTHER/ok"></iframe>
      <script>said = {}; const got = k => r => said[k] = r;
        fetch('$OTHER/data').then(r => r.json()).then(j => got('data')(j.n), got('data'));
        fetch('https://refused.apksim.test/data').then(got('refused'), () => got('refused')('failed'));
        const s = new WebSocket('wss://web.apksim.test/socket'); s.onopen = () => s.send('hello'); s.onmessage = e => got('socket')(e.data);</script>""")
    val got = load(web, url)
    waitFor("the scripts") { evaluate(web, "Object.keys(said).length") == "3" }
    assertEquals("1 failed HELLO", evaluate(web, "said.data + ' ' + said.refused + ' ' + said.socket"))
    waitFor("the errors") { heard.count { it.startsWith("error") } == 2 }
    assertEquals(setOf("error https://refused.apksim.test/image -6 net::ERR_CONNECTION_REFUSED part", "error https://refused.apksim.test/data -6 net::ERR_CONNECTION_REFUSED part",
      "http $WEB/gone 404 Not Found text/html part"), heard.filter { it.startsWith("error") || it.startsWith("http ") }.toSet())
    for (part in listOf("$WEB/pixel", "$WEB/gone", "$OTHER/ok", "$OTHER/data")) assertEquals("$part in $heard", 1, heard.count { it == "resource $part" })
    assertEquals("$got", listOf("started $url"), heard.filter { it.startsWith("started") })
    // A plain page's plain socket.
    load(web, page("""<script>const s = new WebSocket('ws://plain.apksim.test/socket'); s.onopen = () => s.send('hey'); s.onmessage = e => document.title = e.data</script>""", at = PLAIN))
    waitFor("the socket") { heard.contains("title HEY") }
    assertEquals(emptyList<String>(), wrong)
  }

  @Test fun aFormIsPostedOnce() {
    val web = web()
    load(web, page("<form method=post action=/posted><input name=a value=1></form>"))
    heard.clear()
    evaluate(web, "document.forms[0].submit(); 0")
    waitFor("the answer") { heard.contains("finished $WEB/posted") }
    assertTrue("$heard", heard.none { it.startsWith("asked") })
    val answer = text(web)
    assertTrue(answer, answer.startsWith("POST a=1 "))
    heard.clear()
    onMain { web.reload() }
    quiet()
    assertEquals("not again, unless the app says so", listOf("resubmission"), heard.toList())
    assertEquals(answer, text(web))
    resends = true
    var last = answer
    repeat(2) {
      heard.clear()
      onMain { web.reload() }
      waitFor("the answer") { heard.contains("finished $WEB/posted") }
      assertEquals("resubmission", heard.first())
      val now = text(web)
      assertTrue(now, now.startsWith("POST a=1 "))
      assertNotEquals(last, now)
      last = now
    }
  }

  @Test fun aFormThatFailsWasAPost() {
    val web = web()
    load(web, page("<form method=post action=/posted-gone><input name=a value=1></form>"))
    heard.clear()
    evaluate(web, "document.forms[0].submit(); 0")
    waitFor("the answer") { heard.contains("finished $WEB/posted-gone") }
    assertTrue("$heard", heard.contains("http $WEB/posted-gone 404 Not Found text/html POST"))
    val refused = "https://refused.apksim.test/form"
    load(web, page("<form method=post action='$refused'><input name=a value=1></form>"))
    val error = "error $refused -6 net::ERR_CONNECTION_REFUSED POST"
    heard.clear()
    evaluate(web, "document.forms[0].submit(); 0")
    waitFor("the error") { heard.contains("finished $refused") }
    assertTrue("$heard", heard.contains(error))
    heard.clear()
    onMain { web.reload() }
    quiet()
    assertEquals(listOf("resubmission"), heard.toList())
    resends = true
    onMain { web.reload() }
    waitFor("the error again") { heard.contains("finished $refused") }
    assertTrue("$heard", heard.contains(error))
  }

  /** It takes this view's place, with what is posted. */
  @Test fun aFormForANewWindowIsPosted() {
    val web = web()
    val form = page("<form method=post target=_blank action=/posted><input name=a value='1 \u00e9'></form>")
    load(web, form)
    heard.clear()
    evaluate(web, "document.forms[0].submit(); 0")
    quiet()
    assertEquals("nobody has touched the page", emptyList<String>(), heard.toList())
    onMain { web.settings.javaScriptCanOpenWindowsAutomatically = true }
    evaluate(web, "document.forms[0].submit(); 0")
    waitFor("the answer") { heard.contains("finished $WEB/posted") }
    val answer = text(web)
    assertTrue(answer, answer.startsWith("POST a=1+%C3%A9 "))
    assertEquals(listOf("resource $WEB/posted") + arrives("$WEB/posted", "posted"), heard.toList())
    heard.clear()
    onMain { web.reload() }
    quiet()
    assertEquals(listOf("resubmission"), heard.toList())
  }

  @Test fun anAddressIsSentAsABrowserSendsIt() {
    val web = web()
    val sent = "/asked/%C3%A9?q=%C3%BC&a[]=1|2&b=%zz"
    load(web, "$WEB/asked/\u00e9?q=\u00fc&a[]=1|2&b=%zz", "$WEB$sent")
    assertEquals(sent, text(web))
    assertEquals("$WEB$sent", onMain { web.url })
    load(web, "https://b\u00fccher.apksim.test/ok", "https://xn--bcher-kva.apksim.test/ok")
    assertEquals("ok", text(web))
    val got = load(web, "https://999999999999/")
    assertEquals(listOf("started https://999999999999/", "error https://999999999999/ -12 net::ERR_INVALID_URL", "finished https://999999999999/"), got)
  }

  @Test fun aTextMayNameTheWeb() {
    val web = web()
    val html = "<title>text</title><img id=i src='$WEB/pixel'>"
    onMain { web.loadDataWithBaseURL("$WEB/base", html, "text/html", "utf-8", null) }
    waitFor("the page") { heard.contains("finished $WEB/base") }
    assertEquals("1", evaluate(web, "document.getElementById('i').naturalWidth"))
    // Its page goes on to the web by a link.
    heard.clear()
    evaluate(web, "location.href = '/ok'; 0")
    waitFor("the link") { heard.contains("finished $WEB/ok") }
    assertEquals(listOf("asked $WEB/ok", "resource $WEB/ok") + arrives("$WEB/ok", "ok"), heard.toList())
    assertEquals("$WEB/ok", onMain { web.url })
  }

  /** These two have the web by themselves only as the first of a launch: webview-check.py gives each its own. */
  @Test fun aTextMayNameWhatIsBesideIt() {
    // Said in the log, as such an app misses something from here on.
    val web = web(object : Client() {
      override fun shouldInterceptRequest(view: WebView, request: WebResourceRequest): WebResourceResponse? = null
    })
    onMain { web.loadDataWithBaseURL("$WEB/base", "<title>text</title><img id=i src=pixel>", "text/html", "utf-8", null) }
    waitFor("the page") { heard.contains("finished $WEB/base") }
    assertEquals("1", evaluate(web, "document.getElementById('i').naturalWidth"))
  }

  @Test fun aScriptMayNameWhatIsBesideIt() {
    val web = web()
    onMain { web.loadDataWithBaseURL("$WEB/base", "<title>text</title><p>x</p>", "text/html", "utf-8", null) }
    waitFor("the page") { heard.contains("finished $WEB/base") }
    evaluate(web, "said = ''; fetch('/headers').then(r => said = r.status, e => said = String(e)); 0")
    waitFor("the answer") { evaluate(web, "said") != "" }
    assertEquals("200", evaluate(web, "said"))
    assertEquals("$heard", 0, heard.count { it.startsWith("error") })
  }

  /** What a page says of itself while a link is on its way is of the page, not of the link. */
  @Test fun aPageMovesWhileALinkLoads() {
    val web = web()
    load(web, "$WEB/ok")
    heard.clear()
    evaluate(web, "location.href = '/nothing?ms=700'; setTimeout(() => history.replaceState(0, '', '/ok?state'), 200); 0")
    waitFor("the end") { heard.contains("finished $WEB/nothing?ms=700") }
    quiet()
    assertEquals(listOf("asked $WEB/nothing?ms=700", "resource $WEB/nothing?ms=700", "visited $WEB/ok?state", "finished $WEB/nothing?ms=700"), heard.toList())
    assertEquals("$WEB/ok?state", onMain { web.url })
    heard.clear()
    evaluate(web, "location.href = '/hang'; setTimeout(() => history.pushState(0, '', '/pushed'), 200); 0")
    waitFor("the move") { heard.any { it.startsWith("visited") } }
    onMain { web.stopLoading() }
    waitFor("the end") { heard.contains("finished $WEB/hang") }
    quiet()
    assertEquals(listOf("visited $WEB/pushed"), heard.filter { it.startsWith("visited") })
    assertEquals("$WEB/pushed", onMain { web.url })
    heard.clear()
    evaluate(web, "location.href = '/hang?2'; setTimeout(() => { location.hash = 'h' }, 200); 0")
    waitFor("the place") { heard.contains("finished $WEB/pushed#h") }
    quiet()
    assertEquals(listOf("asked $WEB/hang?2"), heard.filter { it.startsWith("asked") })
    assertEquals("$heard", 1, heard.count { it == "finished $WEB/pushed#h" })
    onMain { web.stopLoading() }
    quiet()
    assertEquals("$WEB/pushed#h", onMain { web.url })
    // And while the app's own load is.
    onMain { web.loadUrl("$WEB/hang?3") }
    evaluate(web, "history.replaceState(0, '', '/mine'); 0")
    quiet()
    assertEquals("$WEB/hang?3", onMain { web.url })
    onMain { web.stopLoading() }
    quiet()
    assertEquals("$WEB/mine", onMain { web.url })
  }

  @Test fun aPageChangesItsAddress() {
    val web = web()
    load(web, page("<p id=there>x</p>"))
    heard.clear()
    evaluate(web, "history.pushState(null, '', '/pushed'); 0")
    waitFor("it") { heard.isNotEmpty() }
    quiet()
    assertEquals(listOf("visited $WEB/pushed"), heard.toList())
    assertEquals("$WEB/pushed", onMain { web.url })
    heard.clear()
    evaluate(web, "location.hash = 'there'; 0")
    waitFor("the place") { heard.contains("finished $WEB/pushed#there") }
    assertEquals(listOf("visited $WEB/pushed#there", "finished $WEB/pushed#there"), heard.toList())
  }

  @Test fun aNewWindowIsThisView() {
    val web = web()
    load(web, page("<p>x</p>"))
    heard.clear()
    evaluate(web, "window.open('$WEB/ok'); 0")
    quiet()
    assertEquals("nobody has touched the page", emptyList<String>(), heard.toList())
    onMain { web.settings.javaScriptCanOpenWindowsAutomatically = true }
    evaluate(web, "window.open('$WEB/ok'); 0")
    waitFor("the window's page") { heard.contains("finished $WEB/ok") }
    assertEquals(listOf("asked $WEB/ok", "resource $WEB/ok") + arrives("$WEB/ok", "ok"), heard.toList())
  }

  // ---------------------------------------------------------------- what is sent

  @Test fun reloadIsOfThePageThatIsThere() {
    val web = web()
    load(web, "$WEB/ok")
    evaluate(web, "location.href = '/count'; 0")
    waitFor("the link") { heard.contains("finished $WEB/count") }
    val before = text(web).toInt()
    heard.clear()
    onMain { web.reload() }
    waitFor("it again") { heard.contains("finished $WEB/count") }
    assertEquals(listOf("resource $WEB/count", "started $WEB/count", "visited $WEB/count again", "visible $WEB/count", "title count", "finished $WEB/count"), heard.toList())
    assertEquals(before + 1, text(web).toInt())
    // A link home that ends at the page there is is none; the page's own address is one.
    val home = "$WEB/redirect?to=/count"
    assertTrue("$heard", load(web, home, "$WEB/count").contains("visited $WEB/count"))
    assertTrue("$heard", load(web, "$WEB/count").contains("visited $WEB/count again"))
  }

  @Test fun theUserAgentIsAnAndroidWebViews() {
    val web = web()
    val agent = onMain { web.settings.userAgentString }
    assertEquals(agent, WebSettings.getDefaultUserAgent(context))
    assertTrue(agent, Regex("Mozilla/5\\.0 \\(Linux; Android ${Build.VERSION.RELEASE}; .*; wv\\) AppleWebKit/537\\.36 \\(KHTML, like Gecko\\) Version/4\\.0 Chrome/\\d{3}[.\\d]* (Mobile )?Safari/537\\.36").matches(agent))
    assertTrue(agent, agent.contains(Build.MODEL))
    load(web, "$WEB/headers")
    assertEquals(agent, evaluate(web, "JSON.parse(document.body.textContent)['user-agent']"))
    assertEquals(agent, evaluate(web, "navigator.userAgent"))
    onMain { web.settings.userAgentString = "mine/1" }
    load(web, "$WEB/headers")
    assertEquals("mine/1", evaluate(web, "JSON.parse(document.body.textContent)['user-agent']"))
  }

  /** What is not there yet is said in the log (webview-check.py reads it): cookies of one's own, going back, headers. */
  @Test fun whatIsMissingIsSaid() {
    CookieManager.getInstance().getCookie(WEB)
    val web = web()
    load(web, "$WEB/ok")
    assertEquals(false, onMain { web.canGoBack() })
    load(web, "$WEB/count")
    repeat(2) { assertEquals(false, onMain { web.canGoBack() }) }
    onMain { web.loadUrl("$WEB/headers", mapOf("X-Mine" to "1")) }
    waitFor("the page") { heard.contains("finished $WEB/headers") }
  }

  /** Twice, as a test's pages leave nothing for the next: whichever runs second would find it. */
  @Test fun aTestLeavesNothingForTheNext() = leavesNothing()

  @Test fun norTheNextForThisOne() = leavesNothing()

  private fun leavesNothing() {
    val web = web()
    load(web, "$WEB/cookie")
    assertEquals("none", text(web))
    load(web, "$WEB/cookie?again")
    assertEquals("visit=1", text(web))
    load(web, "$WEB/cached")
    val got = text(web)
    load(web, "$WEB/ok")
    load(web, "$WEB/cached")
    assertEquals("from the cache", got, text(web))
    assertNotEquals(cached, got)
    cached = got
  }

  private companion object {
    const val WEB = "https://web.apksim.test"
    const val OTHER = "https://other.apksim.test"
    const val PLAIN = "http://plain.apksim.test"
    var cached = ""
  }
}

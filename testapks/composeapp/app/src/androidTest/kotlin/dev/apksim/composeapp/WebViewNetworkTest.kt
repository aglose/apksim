package dev.apksim.composeapp

import android.graphics.Bitmap
import android.os.Build
import android.os.Bundle
import android.os.Looper
import android.os.Message
import android.os.Parcel
import android.os.ParcelFileDescriptor
import android.webkit.CookieManager
import android.webkit.JavascriptInterface
import android.webkit.WebChromeClient
import android.webkit.WebResourceError
import android.webkit.WebResourceRequest
import android.webkit.WebResourceResponse
import android.webkit.WebSettings
import android.webkit.WebView
import android.webkit.WebViewClient
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import androidx.webkit.ProfileStore
import androidx.webkit.WebViewCompat
import androidx.webkit.WebViewFeature
import java.net.URLDecoder
import java.net.URLEncoder
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.atomic.AtomicInteger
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
    override fun onLoadResource(view: WebView, url: String) { if (!url.endsWith("/favicon.ico")) heard += "resource $url" }
    override fun onPageStarted(view: WebView, url: String, favicon: Bitmap?) { heard += "started $url" }
    override fun doUpdateVisitedHistory(view: WebView, url: String, isReload: Boolean) { heard += "visited $url${if (isReload) " again" else ""}" }
    override fun onPageCommitVisible(view: WebView, url: String) { heard += "visible $url" }
    override fun onPageFinished(view: WebView, url: String) {
      heard += "finished $url"
      if (view.progress != 100) wrong += "progress ${view.progress} in onPageFinished $url"
    }
    override fun onReceivedError(view: WebView, request: WebResourceRequest, error: WebResourceError) {
      if (request.url.path != "/favicon.ico") heard += "error ${request.url} ${error.errorCode} ${error.description}${more(request)}"
    }
    override fun onReceivedHttpError(view: WebView, request: WebResourceRequest, response: WebResourceResponse) {
      if (request.url.path == "/favicon.ico") return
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

  private fun web(client: WebViewClient = Client(), profile: String? = null): WebView = onMain {
    WebView(context).also { web ->
      views += web
      if (profile != null) WebViewCompat.setProfile(web, profile)
      web.settings.javaScriptEnabled = true
      web.webViewClient = client
      web.webChromeClient = object : WebChromeClient() {
        override fun onReceivedTitle(view: WebView, title: String?) { heard += "title $title" }
      }
    }
  }

  /** What comes after onPageFinished of a load that failed: WebView's own page for it, in whatever language. */
  private fun errorPage(of: String) = listOf("visited $of", "title $errorTitle", "visible $of")

  private val errorTitle by lazy {
    val before = heard.toList()
    val web = web()
    onMain { web.loadUrl("myapp://none") }
    waitFor("the error page") { heard.contains("visible myapp://none") }
    heard.clear()
    heard.addAll(before)
    onMain { web.title!! }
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

  private fun enc(text: String) = URLEncoder.encode(text, "utf-8")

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

  /** The app's own page, whose parts are of the web: the log says that a device would not give its script the answer. */
  @Test fun aPageFromAssetsUsesTheWeb() {
    val web = web()
    load(web, "file:///android_asset/web/next.html")
    evaluate(web, "var said = '-'; fetch('$WEB/ok').then(r => r.text()).then(t => said = 'read', () => said = 'refused'); 0")
    waitFor("the answer") { evaluate(web, "said") != "-" }
    assertEquals("read", evaluate(web, "said"))
    assertTrue("$heard", heard.contains("resource $WEB/ok"))
    load(web, "$WEB/ok")
    onMain { web.goBack() }
    waitFor("the way back") { evaluate(web, "document.title") == "Next" }
  }

  /** Not by a redirect, and not by a frame of the app's own page: the frame is the web's. */
  @Test fun theWebIsNotLedToTheAppsFiles() {
    val web = web()
    val content = "content://${context.packageName}.shared/some"
    onMain { web.settings.allowFileAccess = true }
    // Its address is heard of as visited only once, after the error and for the error page: never for what is there.
    fun onlyRefused(to: String) = assertEquals(listOf("started $to", "error $to -1 net::ERR_UNSAFE_REDIRECT", "finished $to") + errorPage(to),
      heard.filter { !it.startsWith("resource") && !it.startsWith("asked") })
    for (to in listOf("file:///android_asset/web/next.html", content)) {
      load(web, "$WEB/ok")
      heard.clear()
      onMain { web.loadUrl("$WEB/redirect?to=${enc(to)}") }
      waitFor("an end") { heard.any { it.startsWith("finished") } }
      quiet()
      if (to == content) onlyRefused(to) else assertTrue("$heard", heard.none { it == "visited $to" } && heard.any { it.startsWith("error") })
    }
    // Nor by going back to a page whose server has thought better of it.
    val once = "$WEB/once?to=${enc(content)}"
    load(web, once)
    load(web, "$WEB/ok")
    heard.clear()
    onMain { web.goBack() }
    waitFor("an end") { heard.any { it.startsWith("finished") } }
    quiet()
    onlyRefused(content)
    onMain { web.settings.javaScriptCanOpenWindowsAutomatically = true }  // or neither would come as far as the question whose it is
    val frame = page("<a id=a target=_top href='$content'>a</a><script>onmessage = e => { if (e.data == 'link') document.getElementById('a').click(); else open('file:///android_asset/web/next.html') }; parent.postMessage('there', '*')</script>")
    load(web, "file:///android_asset/web/next.html")
    for (how in listOf("link", "window")) {
      evaluate(web, "var there = false; onmessage = () => there = true; var f = document.createElement('iframe'); f.src = '$frame'; document.body.append(f); 0")
      waitFor("the frame") { evaluate(web, "there") == "true" }
      heard.clear()
      evaluate(web, "f.contentWindow.postMessage('$how', '*'); 0")
      quiet()
      assertEquals("$how in a frame", emptyList<String>(), heard.filter { !it.startsWith("resource") })
    }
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

  /** A server's icon, also by way of a redirect; and one it does not have is asked for once, as a phone's WebView 159 does. */
  @Test fun theIconOfAServersPage() {
    val icons = CopyOnWriteArrayList<String>()
    val web = web(object : Client() {
      override fun onReceivedHttpError(view: WebView, request: WebResourceRequest, response: WebResourceResponse) { icons += "${response.statusCode} ${request.url}${more(request)}" }
    })
    onMain { web.webChromeClient = object : WebChromeClient() { override fun onReceivedIcon(view: WebView, icon: Bitmap) { icons += "${icon.width}x${icon.height}" } } }
    fun page(icon: String) = "$WEB/page?html=" + java.net.URLEncoder.encode("<head><link rel=icon href='$icon'></head>x", "UTF-8")
    load(web, page("/pixel"))
    waitFor("the picture") { icons.toList() == listOf("1x1") }
    load(web, page("/redirect?to=/pixel"))
    waitFor("the other one") { icons.toList() == listOf("1x1", "1x1") }
    icons.clear()
    load(web, page("/gone"))
    waitFor("the error") { icons.toList() == listOf("404 $WEB/gone part") }
    load(web, page("/gone") + "&again")
    quiet()
    assertEquals(listOf("404 $WEB/gone part"), icons.toList())
    heard.clear()
    onMain { web.reload() }
    waitFor("the reload") { heard.any { it.startsWith("finished") } }
    quiet()
    assertEquals("nor after a reload", listOf("404 $WEB/gone part"), icons.toList())
  }

  /** A server that does not answer for the icon holds nothing of a view that is gone. */
  @Test fun anIconThatNeverComesHoldsNoView() {
    val waits = { Thread.getAllStackTraces().values.count { s -> s.any { it.className == "dev.apksim.webview.PageIcons" && it.methodName == "fetch" } } }
    val before = waits()
    val web = web()
    load(web, "$WEB/page?html=" + java.net.URLEncoder.encode("<head><link rel=icon href='/hang'></head>x", "UTF-8"))
    waitFor("the request") { waits() == before + 1 }
    onMain { web.destroy() }
    waitFor("its end") { waits() == before }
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
      assertEquals(listOf("started $end", "error $end $error", "finished $end") + errorPage(end), got)
      assertEquals(end, onMain { web.url })
    }
    // Reloading what failed asks for that again.
    heard.clear()
    onMain { web.reload() }
    waitFor("the end") { heard.contains("finished https://refused.apksim.test/b") }
    onMain {}
    assertTrue("$heard", heard.any { it.startsWith("error https://refused.apksim.test/b") } && heard.contains("visited https://refused.apksim.test/b again"))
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
    assertEquals(listOf("started https://999999999999/", "error https://999999999999/ -12 net::ERR_INVALID_URL", "finished https://999999999999/") + errorPage("https://999999999999/"), got)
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
    val web = web(Asking())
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
    assertEquals(listOf("resource $WEB/count", "started $WEB/count", "visited $WEB/count again", "visible $WEB/count", "finished $WEB/count"), heard.toList())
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

  private val cookies get() = CookieManager.getInstance()

  /** The cookies a server gets with the next page, in any order. */
  private fun sent(web: WebView, at: String): Set<String> {
    load(web, at)
    return split(web, "JSON.parse(document.body.textContent).cookie || ''")
  }

  private fun split(web: WebView, script: String) =
    URLDecoder.decode(evaluate(web, "encodeURIComponent($script)"), "utf-8").split("; ").filter { it.isNotEmpty() }.toSet()

  /** The same HTTPS origin, reached through the mapped loopback fixture and PageProxy, in three stores. */
  @Test fun profilesIsolateCookiesAndStorage() {
    val supported = WebViewFeature.isFeatureSupported(WebViewFeature.MULTI_PROFILE)
    if (InstrumentationRegistry.getArguments().getString("profilesOffline") == "true") {
      assertTrue("The Mac WebView must support MULTI_PROFILE", supported)
    }
    assumeTrue(supported)
    val work = onMain { ProfileStore.getInstance().getOrCreateProfile("work").cookieManager }
    cookies.setCookie(WEB, "account=default; Path=/")
    work.setCookie(WEB, "account=work; Path=/")
    val first = web(profile = "work")
    assertEquals(setOf("account=work"), sent(first, "$WEB/headers"))
    evaluate(first, "localStorage.setItem('which','work'); document.cookie='page=one; path=/'")
    waitFor("the work page's cookie") { work.getCookie(WEB)?.contains("page=one") == true }
    val normal = web()
    assertEquals(setOf("account=default"), sent(normal, "$WEB/headers"))
    assertEquals("null", evaluate(normal, "localStorage.getItem('which')"))
    val second = web(profile = "other")
    assertEquals(emptySet<String>(), sent(second, "$WEB/headers"))
    assertEquals("null", evaluate(second, "localStorage.getItem('which')"))
    load(second, "$WEB/set?cookie=${enc("account=other; HttpOnly; Path=/")}")
    val other = onMain { WebViewCompat.getProfile(second).cookieManager }
    waitFor("the other server cookie") { other.getCookie(WEB) == "account=other" }
    val again = web(profile = "work")
    assertEquals(setOf("account=work", "page=one"), sent(again, "$WEB/headers"))
    assertEquals("work", evaluate(again, "localStorage.getItem('which')"))
    load(first, "$WEB/cached")
    val cachedInWork = text(first)
    load(first, "$WEB/ok")
    load(normal, "$WEB/cached")
    assertNotEquals(cachedInWork, text(normal))
    // WKWebView can keep a response in the view's own memory cache.
    load(first, "$WEB/cached")
    assertEquals(cachedInWork, text(first))
    work.removeAllCookies(null)
    assertEquals(emptySet<String>(), sent(first, "$WEB/headers"))
    assertEquals(setOf("account=other"), sent(second, "$WEB/headers"))
    assertEquals(setOf("account=default"), sent(normal, "$WEB/headers"))
    if (InstrumentationRegistry.getArguments().getString("profilesOffline") == "true") {
      val blocked = "https://unmapped.invalid/"
      val events = load(again, blocked)
      assertTrue("$events", events.any { it.startsWith("error $blocked -2 net::ERR_INTERNET_DISCONNECTED") })
    }
  }

  /** A page writes the only cookie. Another view starts compiling its request rules just as the app clears it. */
  @Test fun clearingCookiesWaitsForAnotherViewsRules() {
    for (name in listOf(null, "work")) {
      if (name != null && !WebViewFeature.isFeatureSupported(WebViewFeature.MULTI_PROFILE)) continue
      val page = web(profile = name)
      val jar = if (name == null) cookies else onMain { WebViewCompat.getProfile(page).cookieManager }
      load(page, "$WEB/ok")
      assertEquals("only=1", evaluate(page, "document.cookie='only=1; path=/'; document.cookie"))
      val other = web(Asking())
      val removed = AtomicReference<Boolean>()
      onMain {
        other.loadUrl("$WEB/ok?rules")
        jar.removeAllCookies { removed.set(it) }
      }
      waitFor("removal") { removed.get() != null }
      assertEquals("cookie removed from $name", true, removed.get())
      assertEquals(emptySet<String>(), sent(page, "$WEB/headers"))
      assertEquals(null, jar.getCookie(WEB))
    }
  }

  /** A named page opened the network. The text gives no hint that it will use Default's cookies. */
  private fun defaultAfterNamed(accept: Boolean) {
    assumeTrue(WebViewFeature.isFeatureSupported(WebViewFeature.MULTI_PROFILE))
    cookies.setAcceptCookie(accept)
    cookies.setCookie(WEB, "account=default; Path=/")
    load(web(profile = "work"), "$WEB/ok")
    val normal = web()
    val html = """<script>
      fetch ('/headers').then(r => r.text()).then(t => {
        document.title = t.includes('account=default') ? 'sent' : 'empty'
      })
    </script>"""
    onMain { normal.loadDataWithBaseURL("$WEB/", html, "text/html", "utf-8", null) }
    waitFor("the first fetch") { onMain { normal.title in listOf("sent", "empty") } }
    assertEquals(if (accept) "sent" else "empty", onMain { normal.title })
    if (!accept) evaluate(normal, "document['coo'+'kie']='refused=1; path=/'")
    assertEquals(if (accept) "account=default" else "", evaluate(normal, "document['coo'+'kie']"))
    assertEquals("account=default", cookies.getCookie(WEB))
  }

  @Test fun defaultHasCookiesAfterANamedPage() = defaultAfterNamed(true)

  @Test fun defaultCanRefuseCookiesAfterANamedPage() = defaultAfterNamed(false)

  /** A preflight without a view mark must never be handed to a different profile's client. */
  @Test fun aProfileWithoutAnInterceptorDoesNotBorrowOne() {
    assumeTrue(WebViewFeature.isFeatureSupported(WebViewFeature.MULTI_PROFILE))
    load(web(Asking()), "$WEB/ok")
    val other = web(profile = "other")
    load(other, "$WEB/ok")
    asked.clear()
    assertEquals("failed TypeError", later(other, "fetch('$OTHER/ok', {headers: {'X-Ask': '1'}})"))
    assertEquals(emptyList<String>(), asked.toList())
  }

  /** An app that signed in by itself opens its site: the first page has the cookies, whatever is in them. */
  @Test fun theAppsCookiesAreThePages() {
    val odd = listOf("a=1", "json={\"a\":1,\"b\":[2,3]}", "base64=ab+/c==", "quoted=\"x y\"", "empty=", "percent=%7B%20%7D", "long=${"x".repeat(3500)}")
    for (c in odd) cookies.setCookie(WEB, "$c; Path=/")
    cookies.setCookie(WEB, "secret=2; HttpOnly; Secure; SameSite=Strict")
    cookies.setCookie(WEB, "wide=3; Domain=apksim.test; Max-Age=1000")
    cookies.setCookie("$WEB./", "dot=7")
    cookies.setCookie(WEB, "elsewhere=4; Path=/elsewhere")
    cookies.setCookie(WEB, "lost=5; Max-Age=0")
    cookies.setCookie(OTHER, "others=6; SameSite=None; Secure")
    val web = web()
    assertEquals(odd.toSet() + setOf("secret=2", "wide=3", "dot=7"), sent(web, "$WEB/headers"))
    assertEquals(odd.toSet() + "wide=3" + "dot=7", split(web, "document.cookie"))
    assertEquals(setOf("others=6", "wide=3"), sent(web, "$OTHER/headers"))
    assertEquals(setOf("wide=3"), sent(web, "$PLAIN/headers"))
    // And as they were for the app.
    assertEquals((odd + "secret=2" + "wide=3" + "dot=7").joinToString("; "), cookies.getCookie("$WEB/"))
    assertEquals("elsewhere=4", cookies.getCookie("$WEB/elsewhere/in")!!.substringBefore(";"))
    cookies.setCookie(WEB, "a=changed; Path=/")
    assertTrue(sent(web, "$WEB/headers").containsAll(listOf("a=changed", "secret=2")))
  }

  /** A page given as text has those of the address it is said to be from. */
  @Test fun aTextHasTheCookiesOfItsAddress() {
    cookies.setCookie(WEB, "a=1; Path=/")
    val web = web()
    onMain { web.loadDataWithBaseURL("$WEB/", "<title>text</title><script>document.cookie='b=2; path=/';document.title=document.cookie</script>", "text/html", "utf-8", null) }
    waitFor("the text") { heard.contains("finished $WEB/") }
    assertEquals(setOf("a=1", "b=2"), split(web, "document.cookie"))
    waitFor("the text's cookie") { cookies.getCookie("$WEB/") == "a=1; b=2" }
  }

  /** A user signs in on a page: the app has the session at each point where apps look for it. */
  @Test fun aPagesCookiesAreTheApps() {
    val seen = CopyOnWriteArrayList<String>()
    fun note(at: String) { seen += "$at ${cookies.getCookie("$WEB/")}" }
    val web = web(object : Client() {
      override fun shouldOverrideUrlLoading(view: WebView, request: WebResourceRequest): Boolean { note("asked"); return false }
      override fun onPageStarted(view: WebView, url: String, favicon: Bitmap?) { super.onPageStarted(view, url, favicon); note("started") }
      override fun onPageFinished(view: WebView, url: String) { super.onPageFinished(view, url); note("finished") }
    })
    val hop = "$WEB/set?cookie=${enc("hop=1; HttpOnly; Path=/")}&to=${enc("$WEB/set?cookie=${enc("in=2; Path=/; Max-Age=1000")}")}"
    onMain { web.loadUrl(hop) }
    waitFor("the page") { seen.any { it.startsWith("finished") } }
    assertEquals(listOf("asked hop=1", "started hop=1; in=2", "finished hop=1; in=2"), seen)
    assertEquals("in=2", evaluate(web, "document.cookie = 'mine=3; path=/', 'in=2'"))
    waitFor("the page's cookie") { cookies.getCookie("$WEB/") == "hop=1; in=2; mine=3" }
    assertTrue(cookies.hasCookies())
    evaluate(web, "document.cookie = 'in=; path=/; max-age=0', 1")
    waitFor("it to go") { cookies.getCookie("$WEB/") == "hop=1; mine=3" }
  }

  /** The app signs the user out. */
  @Test fun removedCookiesAreGoneFromPages() {
    val web = web()
    load(web, "$WEB/set?cookie=${enc("session=1; Path=/; HttpOnly")}")
    load(web, "$WEB/set?cookie=${enc("kept=2; Path=/; Max-Age=1000; Domain=apksim.test")}")
    val heard = CopyOnWriteArrayList<Boolean>()
    onMain { cookies.removeSessionCookies { heard += it } }
    assertEquals(setOf("kept=2"), sent(web, "$WEB/headers"))
    waitFor("the answer") { heard == listOf(true) }
    cookies.setCookie(WEB, "kept=; Domain=apksim.test; Path=/; Expires=Thu, 01 Jan 1970 00:00:00 GMT")
    assertEquals(emptySet<String>(), sent(web, "$WEB/headers"))
    load(web, "$WEB/set?cookie=${enc("again=3; Path=/")}")
    onMain {
      cookies.removeAllCookies { heard += it }
      cookies.setCookie(WEB, "after=4; Path=/")
    }
    assertEquals(setOf("after=4"), sent(web, "$WEB/headers"))
    waitFor("the answer") { heard == listOf(true, true) }
  }

  @Test fun pagesHaveNoCookiesInAnAppThatAcceptsNone() {
    val web = web()
    load(web, "$WEB/set?cookie=${enc("before=1; Path=/")}")
    cookies.setAcceptCookie(false)
    cookies.setCookie(WEB, "mine=2; Path=/")
    assertEquals("before=1; mine=2", cookies.getCookie("$WEB/"))
    assertEquals(emptySet<String>(), sent(web, "$WEB/headers"))
    load(web, "$WEB/set?cookie=${enc("refused=3; Path=/")}")
    evaluate(web, "document.cookie = 'refused=4; path=/', 1")
    assertEquals(emptySet<String>(), sent(web, "$WEB/headers"))
    assertEquals("before=1; mine=2", cookies.getCookie("$WEB/"))
    cookies.setAcceptCookie(true)
    assertEquals(setOf("before=1", "mine=2"), sent(web, "$WEB/headers"))
  }

  /** Before the first page too. */
  @Test fun noneIsSentFromTheStartToo() {
    cookies.setAcceptCookie(false)
    cookies.setCookie(WEB, "mine=2; Path=/")
    val web = web()
    load(web, "$WEB/set?cookie=${enc("refused=3; Path=/")}")
    assertEquals(emptySet<String>(), sent(web, "$WEB/headers"))
    assertEquals("mine=2", cookies.getCookie("$WEB/"))
  }

  /** A script sets a cookie and at once calls the app, which reads it. */
  @Test fun aScriptsCookieIsThereForTheCallAfterIt() {
    val wrong = AtomicInteger()
    val web = web()
    onMain {
      web.addJavascriptInterface(object {
        @JavascriptInterface fun look(n: Int): String {
          val got = cookies.getCookie("$WEB/")
          if (got != "n=$n") wrong.incrementAndGet()
          return got ?: "none"
        }
      }, "app")
    }
    load(web, "$WEB/ok")
    evaluate(web, "for (let n = 0; n < 2000; n++) { document.cookie = 'n=' + n + '; path=/'; app.look(n) } 1")
    val allowed = if (cookiesMayBeLate) 10 else 0
    assertTrue("${wrong.get()} of 2000 came late", wrong.get() <= allowed)
  }

  // ---------------------------------------------------------------- back and forward

  /** The list, by the pages' titles, with the current one in brackets; checked against the other answers there are. */
  private fun list(web: WebView): String = onMain {
    val list = web.copyBackForwardList()
    val at = list.currentIndex
    for (steps in -list.size - 1..list.size + 1) {
      if (web.canGoBackOrForward(steps) != (at + steps in 0 until list.size)) wrong += "canGoBackOrForward($steps) at $at of ${list.size}"
    }
    if (web.canGoBack() != (at > 0) || web.canGoForward() != (at < list.size - 1)) wrong += "canGoBack, canGoForward at $at of ${list.size}"
    if (list.currentItem?.url != web.url || list.currentItem?.title != web.title) wrong += "${list.currentItem?.url} is not ${web.url}"
    (0 until list.size).joinToString(" ") { val title = list.getItemAtIndex(it).title.substringAfterLast('/'); if (it == at) "[$title]" else title }
  }

  /** Does it, and waits for the end of that; what the app heard. */
  private fun goes(end: String, move: () -> Unit): List<String> {
    heard.clear()
    onMain(move)
    waitFor("the end of $end") { heard.contains("finished $end") }
    quiet(100)
    return heard.filter { !it.startsWith("resource") }
  }

  @Test fun theAppGoesBackAndForward() {
    val web = web()
    assertEquals("", list(web))
    val one = page("1", "one")
    val two = page("2", "two", OTHER)
    val three = page("3", "three", PLAIN)
    load(web, one)
    load(web, two)
    goes(three) { web.evaluateJavascript("location.href = '$three'", null) }
    assertEquals("one two [three]", list(web))
    assertEquals(arrives(two, "two"), goes(two) { web.goBack() })
    assertEquals("one [two] three", list(web))
    assertEquals(arrives(three, "three"), goes(three) { web.goForward() })
    assertEquals(arrives(one, "one"), goes(one) { web.goBack(); web.goBack() })  // the first is on its way
    assertEquals("[one] two three", list(web))
    assertEquals(arrives(three, "three"), goes(three) { web.goBackOrForward(2) })
    assertEquals("3", text(web))
    goes(one) { web.goBackOrForward(-2) }
    heard.clear()
    onMain { web.goBack(); web.goBackOrForward(3); web.goBackOrForward(-1) }
    quiet()
    assertEquals("nowhere to go", emptyList<String>(), heard.toList())
    val four = page("4", "four")
    load(web, four)
    assertEquals("one [four]", list(web))
    load(web, four)
    goes(four) { web.reload() }
    assertEquals("the same page is one entry", "one [four]", list(web))
    assertEquals(emptyList<String>(), wrong)
  }

  @Test fun aPageGoneBackToIsWhereItWas() {
    val web = web()
    val long = page("<div style='height:9000px'>long</div>", "long")
    onMain { web.layout(0, 0, 800, 1200) }
    load(web, long)
    onMain { web.scrollTo(0, 2000) }
    waitFor("the scroll") { evaluate(web, "scrollY") != "0" }
    val at = evaluate(web, "scrollY")
    load(web, page("2", "two", OTHER))
    assertEquals(0, onMain { web.scrollY })
    goes(long) { web.goBack() }
    waitFor("its place") { evaluate(web, "scrollY") == at && onMain { web.scrollY } == 2000 }
  }

  /** WebKit's own list has neither. */
  @Test fun textsAndFailuresHaveTheirPlace() {
    val web = web()
    val one = page("1", "one")
    val gone = "https://refused.apksim.test/gone"
    load(web, one)
    goes(BASE) { web.loadDataWithBaseURL(BASE, "<title>text</title>t", "text/html", "utf-8", null) }
    assertEquals("one [text]", list(web))
    load(web, one)
    assertEquals("one text [one]", list(web))
    load(web, gone)
    assertEquals("one text one [$errorTitle]", list(web))
    load(web, gone)
    goes(gone) { web.reload() }
    assertEquals("one text one [$errorTitle]", list(web))
    assertEquals(arrives(one, "one"), goes(one) { web.goBack() })
    assertEquals(listOf("started $BASE", "visited $BASE", "visible $BASE", "title text", "finished $BASE"), goes(BASE) { web.goBack() })
    assertEquals("one [text] one $errorTitle", list(web))
    assertEquals("t", text(web))
    goes(one) { web.goBack() }
    assertEquals("[one] text one $errorTitle", list(web))
    goes(one) { web.goBackOrForward(2) }
    assertEquals("one text [one] $errorTitle", list(web))
    assertTrue(goes(gone) { web.goForward() }.contains("error $gone -6 net::ERR_CONNECTION_REFUSED"))
    assertEquals("one text one [$errorTitle]", list(web))
    goes(BASE) { web.goBackOrForward(-2) }
    val two = page("2", "two", OTHER)
    goes(two) { web.evaluateJavascript("location.href = '$two'", null) }
    assertEquals("one text [two]", list(web))
    goes(BASE) { web.goBack() }
    goes(two) { web.evaluateJavascript("location.replace('$two')", null) }
    assertEquals("one [two]".let { "$it two" }, list(web))
    goes(one) { web.goBack() }
    assertEquals("[one] two two", list(web))
    assertEquals(emptyList<String>(), wrong)
  }

  /** The page's own moves: its history, a #place, another page in its place, back by itself. */
  @Test fun thePagesOwnHistoryIsTheApps() {
    val web = web()
    val one = page("<p>1</p>", "one")
    load(web, one)
    evaluate(web, "onpopstate = e => { document.title = 'state ' + JSON.stringify(e.state) }; window.kept = 1; history.pushState(5, '', '/pushed'); 0")
    evaluate(web, "history.pushState(6, ''); 0")
    waitFor("the entries") { onMain { web.copyBackForwardList().size } == 3 }
    assertEquals(listOf("visited $WEB/pushed", "visited $WEB/pushed"), heard.filter { it.startsWith("visited") }.takeLast(2))
    heard.clear()
    onMain { web.goBack() }
    waitFor("the state") { heard.contains("title state 5") }
    quiet(100)
    assertEquals("what the script has just said", "state 5", onMain { web.title })
    onMain { web.goBack() }
    waitFor("the state") { heard.contains("title state null") }
    quiet(100)
    assertEquals(listOf("visited $WEB/pushed", "visited $one"), heard.filter { !it.startsWith("title") })
    assertEquals("1", evaluate(web, "window.kept"))
    assertEquals(0, onMain { web.copyBackForwardList().currentIndex })
    val place = "$one#there"
    goes(place) { web.evaluateJavascript("location.hash = 'there'", null) }
    assertEquals(2, onMain { web.copyBackForwardList().size })
    assertEquals(listOf("visited $one", "finished $one"), goes(one) { web.goBack() }.filter { !it.startsWith("title") })
    assertEquals(listOf("visited $place", "finished $place"), goes(place) { web.goForward() }.filter { !it.startsWith("title") })
    val two = page("2", "two", OTHER)
    val three = page("3", "three")
    goes(two) { web.loadUrl(two) }
    goes(three) { web.evaluateJavascript("location.replace('$three')", null) }
    assertEquals("another in its place", listOf(one, place, three), onMain { web.copyBackForwardList().let { l -> (0 until l.size).map { l.getItemAtIndex(it).url } } })
    assertTrue(goes(place) { web.evaluateJavascript("history.back()", null) }.none { it.startsWith("asked") })
    assertEquals(1, onMain { web.copyBackForwardList().currentIndex })
    goes(three) { web.goForward() }
    assertEquals(2, onMain { web.copyBackForwardList().currentIndex })
    assertEquals(emptyList<String>(), wrong)
  }

  /** Nothing is posted a second time by going back to its answer. */
  @Test fun aFormIsNotSentAgainByGoingBack() {
    val web = web()
    val start = page("<form method=post action=/posted><input name=a value=1></form>", "start")
    load(web, start)
    goes("$WEB/posted") { web.evaluateJavascript("document.forms[0].submit()", null) }
    val answer = text(web)
    val after = page("after", "after")
    load(web, after)
    val miss = "error $WEB/posted -1 net::ERR_CACHE_MISS POST"
    assertEquals(listOf("started $WEB/posted", miss, "finished $WEB/posted") + errorPage("$WEB/posted"), goes("$WEB/posted") { web.goBack() })
    assertEquals("start [$errorTitle] after", list(web))
    heard.clear()
    onMain { web.reload() }
    quiet()
    assertEquals(listOf("resubmission"), heard.toList())
    resends = true
    goes("$WEB/posted") { web.reload() }
    assertTrue(text(web).startsWith("POST a=1 "))
    assertNotEquals(answer, text(web))
    assertEquals(3, onMain { web.copyBackForwardList().size })
    goes(after) { web.goForward() }
    goes(start) { web.goBackOrForward(-2) }
    goes(after) { web.goBackOrForward(2) }
    heard.clear()
    evaluate(web, "history.back(); 0")
    quiet()
    assertEquals("nor by the page", emptyList<String>(), heard.filter { it.startsWith("started") })
    assertEquals(emptyList<String>(), wrong)
  }

  @Test fun aFormsAnswerCanMoveInItself() {
    val web = web()
    load(web, page("<form method=post action=/posted><input name=a value=1></form>", "start"))
    goes("$WEB/posted") { web.evaluateJavascript("document.forms[0].submit()", null) }
    val answer = text(web)
    evaluate(web, "history.pushState(1, '', '/ok'); 0")
    waitFor("the entry") { onMain { web.url } == "$WEB/ok" }
    heard.clear()
    onMain { web.goBack() }
    waitFor("the answer") { onMain { web.url } == "$WEB/posted" }
    quiet(100)
    assertEquals(listOf("visited $WEB/posted"), heard.toList())
    assertEquals(answer, text(web))
    onMain { web.goForward() }
    waitFor("the entry") { onMain { web.url } == "$WEB/ok" }
    val after = page("after", "after")
    load(web, after)
    assertEquals("an ordinary address from elsewhere", arrives("$WEB/ok", "ok"), goes("$WEB/ok") { web.goBack() })
    goes("$WEB/posted") { web.goBack() }
    val state = Bundle()
    onMain { web.saveState(state) }
    val other = web()
    resends = true
    val miss = listOf("started $WEB/posted", "error $WEB/posted -1 net::ERR_CACHE_MISS POST", "finished $WEB/posted")
    assertEquals(miss + listOf("visited $WEB/posted again", "title $errorTitle", "visible $WEB/posted"), goes("$WEB/posted") { other.restoreState(state) })
    assertEquals("what was sent is gone", miss + listOf("visited $WEB/posted again", "visible $WEB/posted"), goes("$WEB/posted") { other.reload() })
    assertEquals(null, onMain { other.restoreState(Bundle().apply { putByteArray("WEBVIEW_CHROMIUM_STATE", byteArrayOf(0, 0, 0, 1, 0)) }) })
    assertEquals(null, onMain { WebView::class.java.getMethod("saveState", Bundle::class.java).invoke(web, null) })
  }

  /** The answer's address, asked for as a page that cannot be had: its entry is an ordinary one from then on. */
  @Test fun aFailureInTheFormsPlaceIsNoForm() {
    val web = web()
    val posted = "$WEB/posted"
    fun network(state: String) = instrumentation.uiAutomation.executeShellCommand("apksim network $state").use { ParcelFileDescriptor.AutoCloseInputStream(it).readBytes() }
    load(web, page("<form method=post action=/posted><input name=a value=1></form>", "start"))
    goes(posted) { web.evaluateJavascript("document.forms[0].submit()", null) }
    network("offline")
    try {
      assertTrue(goes(posted) { web.loadUrl(posted) }.any { it.startsWith("error $posted") })
    } finally {
      network("online")
    }
    load(web, page("after", "after"))
    assertEquals(arrives(posted, "posted"), goes(posted) { web.goBack() })
    assertTrue(text(web), text(web).startsWith("GET "))
    assertEquals("start [posted] after", list(web))
  }

  /** Each entry has the title it had, though the document's is another by now. */
  @Test fun aTitleStaysWithItsEntry() {
    val web = web()
    load(web, page("1", "Home"))
    evaluate(web, "history.pushState(1, '', '/details'); document.title = 'Details'; 0")
    waitFor("the title") { heard.contains("title Details") }
    onMain { web.goBack() }
    waitFor("the first") { onMain { web.title } == "Home" }
    assertEquals("[Home] Details", list(web))
    onMain { web.goForward() }
    waitFor("the second") { onMain { web.title } == "Details" }
    load(web, "https://refused.apksim.test/gone")
    onMain { web.goBackOrForward(-2) }
    waitFor("the first again") { onMain { web.title } == "Home" }
    quiet(100)
    assertEquals("[Home] Details $errorTitle", list(web))
  }

  @Test fun aStoppedMoveLeavesTheListAlone() {
    val web = web()
    val one = page("1", "one")
    val two = page("2", "two", OTHER)
    val three = page("3", "three")
    for (at in listOf(one, two, three)) load(web, at)
    assertEquals(three, onMain { web.goBack(); web.url })
    waitFor("the second") { heard.contains("finished $two") }
    goes(three) { web.goForward() }
    goes(two) { web.goBack(); web.stopLoading(); web.goBack() }
    quiet()
    assertEquals("one [two] three", list(web))
    evaluate(web, "history.pushState(1, '', '/pushed'); 0")
    waitFor("the entry") { onMain { web.url } == "$OTHER/pushed" }
    onMain { web.goBack(); web.stopLoading() }
    quiet()
    assertEquals(evaluate(web, "location.href"), onMain { web.url })
    assertEquals(onMain { web.url }, onMain { web.copyBackForwardList().currentItem!!.url })
    assertEquals(3, onMain { web.copyBackForwardList().size })
    val other = web()
    fun put(title: String) = goes(BASE) { other.loadDataWithBaseURL(BASE, "<title>$title</title>$title", "text/html", "utf-8", null) }
    put("a")
    put("b")
    onMain { other.goBack(); other.stopLoading() }
    quiet()
    if (list(other) == "a [b]") {  // stopped in time
      goes(BASE) { other.reload() }
      assertEquals("a [b]", list(other))
      assertEquals("b", text(other))
    }
    assertEquals(emptyList<String>(), wrong)
  }

  /** WebKit's item is still the page before a text: a place in that page is no move in the text. */
  @Test fun backOverATextToAPlaceInOnePage() {
    val web = web()
    val one = page("<p>page</p>", "one")
    load(web, one)
    goes("$one#a") { web.evaluateJavascript("location.hash = 'a'", null) }
    goes(BASE) { web.loadDataWithBaseURL(BASE, "text", "text/html", "utf-8", null) }
    goes(one) { web.goBackOrForward(-2) }
    assertEquals("page", text(web))
    assertEquals(one, evaluate(web, "location.href"))
    assertEquals(0, onMain { web.copyBackForwardList().currentIndex })
  }

  @Test fun theListIsClearedSavedAndRestored() {
    val web = web()
    val one = page("1", "one")
    val two = page("2", "two", OTHER)
    val from = "$WEB/redirect?to=${enc(two)}"
    load(web, one)
    load(web, from, two)
    goes(BASE) { web.loadDataWithBaseURL(BASE, "<title>text</title>t\u00e9", "text/html", "utf-8", null) }
    goes(two) { web.goBack() }
    assertEquals("one [two] text", list(web))
    assertEquals(from, onMain { web.originalUrl })
    val state = Bundle()
    assertEquals(3, onMain { web.saveState(state)!!.size })
    val parcel = Parcel.obtain()
    parcel.writeBundle(state)
    parcel.setDataPosition(0)
    val other = web()
    assertEquals(null, onMain { other.saveState(Bundle()) })
    assertEquals(null, onMain { other.restoreState(Bundle()) })
    goes(two) { assertEquals(1, other.restoreState(parcel.readBundle(null)!!)!!.currentIndex) }
    parcel.recycle()
    assertEquals("one [two] text", list(other))
    assertEquals(from, onMain { other.originalUrl })
    goes(BASE) { other.goForward() }
    assertEquals("t\u00e9", text(other))
    goes(one) { other.goBackOrForward(-2) }
    assertEquals("[one] two text", list(other))
    onMain { web.clearHistory() }
    assertEquals("[two]", list(web))
    heard.clear()
    evaluate(web, "history.back(); 0")
    quiet()
    assertEquals("nor for the page", emptyList<String>(), heard.toList())
    load(web, one)
    assertEquals("two [one]", list(web))
    heard.clear()
    onMain { web.goBack(); web.stopLoading() }
    waitFor("the end") { heard.isNotEmpty() }
    quiet(100)
    assertEquals("a move that is stopped is none", "two [one]", list(web))
    assertEquals(emptyList<String>(), wrong)
  }

  // ---------------------------------------------------------------- what the app sends itself, and files

  private fun header(web: WebView, name: String) = evaluate(web, "JSON.parse(document.body.textContent)['$name'] || 'none'")

  /** A payment page's first step. */
  @Test fun theAppPosts() {
    val web = web()
    val posted = "$WEB/posted"
    load(web, "$WEB/ok")
    heard.clear()
    onMain { web.postUrl(posted, "a=1&b=\u00e9".toByteArray()) }
    waitFor("the answer") { heard.contains("finished $posted") }
    quiet(100)
    assertEquals(listOf("resource $posted") + arrives(posted, "posted"), heard.toList())
    val first = text(web)
    assertTrue(first, first.startsWith("POST a=1&b=\u00e9 "))
    assertEquals("ok [posted]", list(web))
    // Another one there is no reload, and a reload sends it again only if the app says so.
    goes(posted) { web.postUrl(posted, "c=2".toByteArray()) }
    assertEquals("$heard", listOf("visited $posted"), heard.filter { it.startsWith("visited") })
    assertTrue(text(web), text(web).startsWith("POST c=2 "))
    heard.clear()
    onMain { web.reload() }
    quiet()
    assertEquals(listOf("resubmission"), heard.toList())
    resends = true
    goes(posted) { web.reload() }
    assertTrue(text(web), text(web).startsWith("POST c=2 "))
    assertTrue("$heard", heard.contains("visited $posted again"))
    // Nothing is posted by going back.
    load(web, "$WEB/ok")
    goes(posted) { web.goBack() }
    assertTrue("$heard", heard.contains("error $posted -1 net::ERR_CACHE_MISS POST"))
    goes("$WEB/headers") { web.postUrl("$WEB/headers", ByteArray(0)) }
    assertEquals("application/x-www-form-urlencoded 0", header(web, "content-type") + " " + header(web, "content-length"))
    // An app without a page yet, a server that is not there, and what is no address of the web.
    val refused = "https://refused.apksim.test/post"
    val other = web()
    goes(refused) { other.postUrl(refused, ByteArray(3)) }
    assertEquals("$heard", 1, heard.count { it.startsWith("error $refused ") && it.endsWith(" POST") })
    goes("data:text/html,x") { other.postUrl("data:text/html,x", ByteArray(3)) }
    assertEquals("x", text(other))
    assertEquals(emptyList<String>(), wrong)
  }

  /** A token of the app's goes with the page it was given for, however that is loaded, and nowhere else. */
  @Test fun theAppsHeadersGoWithItsPage() {
    val web = web()
    val agent = onMain { web.settings.userAgentString }
    val at = "$WEB/headers"
    fun shows(what: String, value: String, act: () -> Unit) {
      goes(at, act)
      assertEquals(what, value, header(web, "x-mine"))
    }
    shows("loadUrl", "1") { web.loadUrl(at, mapOf("X-Mine" to "1", "User-Agent" to "mine", "Referer" to "$OTHER/from")) }
    assertEquals(agent, header(web, "user-agent"))
    assertEquals("$OTHER/from", header(web, "referer"))
    shows("reload()", "1") { web.reload() }
    assertTrue("$heard", heard.contains("visited $at again"))
    evaluate(web, "fetch('/headers').then(r => r.text()).then(t => window.part = t.includes('x-mine') ? 'sent' : 'not sent'); 0")
    waitFor("the page's own request") { evaluate(web, "window.part") != "null" }
    assertEquals("not sent", evaluate(web, "part"))
    goes("$at?link") { web.evaluateJavascript("location.href = '/headers?link'", null) }
    assertEquals("a link", "none", header(web, "x-mine"))
    shows("goBack()", "1") { web.goBack() }
    assertEquals("[headers] headers", list(web))
    shows("without", "none") { web.loadUrl(at) }
    shows("reload() after that", "none") { web.reload() }
    // However the app writes the address.
    goes("$WEB/") { web.loadUrl(WEB, mapOf("X-Mine" to "1")) }
    goes("$WEB/") { web.loadUrl(" HTTPS://WEB.apksim.test:443") }
    load(web, "$WEB/ok")
    load(web(), "$WEB/carried")
    goes("$WEB/") { web.goBack() }
    val asks = web()
    load(asks, "$WEB/carried")
    assertEquals("nobody", text(asks))
    shows("other ones", "2") { web.loadUrl(at, mapOf("X-Mine" to "2")) }
    onMain { web.settings.javaScriptCanOpenWindowsAutomatically = true }
    load(web, "$WEB/ok")
    shows("the page's window.open()", "none") { web.evaluateJavascript("window.open('/headers')", null) }
    for (bad in listOf(mapOf("X-Mine" to "1\r\nX-More: 2"), mapOf("X\nMine" to "1"), mapOf("X-Mine" to "\u0000")))
      assertTrue("$bad", runCatching { onMain { web.loadUrl(at, bad) } }.exceptionOrNull() is IllegalArgumentException)
    quiet(100)
    assertEquals(at, onMain { web.url })
    assertEquals(emptyList<String>(), wrong)
  }

  /** As Chromium: not to another site's server, wherever the first one sends the page. */
  @Test fun theAppsHeadersStayOnItsSite() {
    val web = web()
    val mine = mapOf("X-Mine" to "1")
    val away = "http://127.0.0.1:$port/headers"
    for ((last, value) in listOf("$OTHER/headers" to "1", away to "none")) {
      val first = "$WEB/redirect?to=${enc(last)}"
      heard.clear()
      onMain { web.loadUrl(first, mine) }
      waitFor("the last one") { heard.contains("finished $last") }
      quiet(200)
      assertEquals(last, value, header(web, "x-mine"))
      assertEquals(listOf("resource $first", "asked $last redirect") + arrives(last, "headers"), heard.toList())
      assertEquals("$last $first", onMain { "${web.url} ${web.originalUrl}" })
    }
    // On from there, and there and back: gone for good.
    for (on in listOf("$WEB/headers?on", "http://127.0.0.1:$port/headers?on")) {
      val first = "$WEB/redirect?to=${enc("http://127.0.0.1:$port/redirect?to=${enc(on)}")}"
      heard.clear()
      onMain { web.loadUrl(first, mine) }
      waitFor("the last one") { heard.contains("finished $on") }
      assertEquals(on, "none", header(web, "x-mine"))
      assertEquals("$heard", emptyList<String>(), heard.filter { it.startsWith("error") })
    }
    // Every way to a page asks its server again, which by now may send it on to a sign-in elsewhere.
    val session = "$WEB/session?to=${enc(away)}"
    val again = listOf<Pair<String, (WebView) -> Unit>>(
      "reload()" to { it.reload() },
      "location.reload()" to { it.evaluateJavascript("location.reload()", null) },
      "both" to { it.reload() },
      "loadUrl()" to { it.loadUrl(session, mine) },
      "goBack()" to { it.goBack() })
    for ((what, act) in again) {
      load(web, "$WEB/set?cookie=${enc("over=1; Path=/session; Max-Age=0")}")
      goes(session) { web.loadUrl(session, mine) }
      assertEquals("in", text(web))
      if (what == "goBack()") load(web, "$WEB/ok")
      if (what == "both") goes(session) { web.evaluateJavascript("location.reload()", null) }
      evaluate(web, "fetch('/set?cookie=' + encodeURIComponent('over=1; Path=/session')).then(() => window.over = 1); 0")
      waitFor("the cookie") { evaluate(web, "window.over") == "1" }
      load(web(), "$WEB/carried")
      goes(away) { act(web) }
      assertEquals(what, "none", header(web, "x-mine"))
      assertEquals(away, onMain { web.url })
      assertEquals("$what: $heard", 1, heard.count { it.startsWith("started") })
      assertEquals("$what: $heard", emptyList<String>(), heard.filter { it.startsWith("error") })
      val asks = web()
      load(asks, "$WEB/carried")
      // WebKit does not send them for the page's own reload, nor the app's after it.
      assertEquals(what, if (what == "location.reload()" || what == "both") "nobody" else "web.apksim.test/session", text(asks))
    }
    load(web, "$WEB/set?cookie=${enc("over=1; Path=/session; Max-Age=0")}")
    // To a place in the page there is.
    load(web, away)
    onMain { web.loadUrl("$WEB/redirect?to=${enc("$away#place")}", mine) }
    waitFor("the place") { heard.contains("finished $away#place") }
    quiet(200)
    val asks = web()
    load(asks, "$WEB/carried")
    assertEquals("web.apksim.test/redirect", text(asks))
    // Given up on the way there, or left for another.
    val slow = "$WEB/redirect?to=${enc("http://127.0.0.1:$port/slow?ms=2000")}"
    heard.clear()
    onMain { web.loadUrl(slow, mine) }
    waitFor("the redirect") { heard.any { it.startsWith("asked") } }
    onMain { web.stopLoading() }
    waitFor("the end") { heard.any { it.startsWith("finished") } }
    quiet(300)
    assertEquals("$heard", 1, heard.count { it.startsWith("finished") || it.startsWith("started") })
    heard.clear()
    onMain { web.loadUrl(slow, mine) }
    waitFor("the redirect") { heard.any { it.startsWith("asked") } }
    onMain { web.loadUrl("$WEB/ok") }
    waitFor("the other") { heard.contains("finished $WEB/ok") }
    quiet(300)
    assertEquals("$heard", listOf("finished $WEB/ok"), heard.filter { it.startsWith("finished") || it.startsWith("error") })
    assertEquals(emptyList<String>(), wrong)
  }

  private fun files(web: WebView) = onMain {
    web.setDownloadListener { url, agent, disposition, type, length ->
      heard += "file $url $disposition $type $length"
      if (agent != web.settings.userAgentString || Looper.myLooper() != Looper.getMainLooper() || web.url?.startsWith("$WEB/page") != true) wrong += "$agent ${web.url}"
    }
  }

  /** What the app hears of a file, and that the page stays as it is. */
  private fun file(web: WebView, url: String, act: () -> Unit): List<String> {
    val there = onMain { web.url }
    heard.clear()
    onMain(act)
    waitFor("the file") { heard.any { it.startsWith("file ") } }
    quiet(300)
    assertEquals("$heard", 1, heard.count { it.startsWith("file $url") })
    assertEquals(there, onMain { web.url })
    assertEquals("here", evaluate(web, "document.querySelector('p').textContent"))
    return heard.filter { !it.startsWith("resource") }.map { it.replace(url, "URL") }
  }

  /** A text whose link is all it has of the web: webview-check.py also runs it as the first of a launch. */
  @Test fun aTextMayHaveAFileToFetch() {
    val web = web()
    files(web)
    onMain { web.loadDataWithBaseURL("$WEB/page", "<p>here</p><a id=link href=/file download>a</a>", "text/html", "utf-8", "$WEB/page") }
    waitFor("the page") { heard.contains("finished $WEB/page") }
    assertEquals(listOf("file URL attachment; filename=a.csv text/csv 4"), file(web, "$WEB/file") { web.evaluateJavascript("document.getElementById('link').click()", null) })
    assertEquals(emptyList<String>(), wrong)
  }

  @Test fun aFileIsTheAppsToFetch() {
    val web = web()
    files(web)
    val csv = "file URL attachment; filename=a.csv text/csv 4"
    val html = "<p>here</p><a id=link href=/file>a</a><a id=saves href=/ok download=x.html>b</a><a id=blob download>c</a><a id=data download href='data:text/plain,abc'>d</a>" +
      "<a id=late download href='/redirect?to=/file'>e</a><a id=none download href=/gone>f</a><iframe id=frame></iframe>" +
      "<script>blob.href = URL.createObjectURL(new Blob(['12345'], {type: 'text/csv'}))</script>"
    load(web, page(html))
    val click = { id: String -> { web.evaluateJavascript("document.getElementById('$id').click()", null) } }
    assertEquals(listOf(csv), file(web, "$WEB/file") { web.loadUrl("$WEB/file") })
    assertEquals(listOf("asked URL", csv), file(web, "$WEB/file", click("link")))
    assertEquals("a type no page has", "file URL  application/pdf", file(web, "$WEB/pdf") { web.loadUrl("$WEB/pdf") }.single().substringBeforeLast(' '))
    assertEquals(listOf(csv), file(web, "$WEB/file") { web.postUrl("$WEB/file", ByteArray(1)) })
    // <a download>, which is no navigation: for anything, one a page can show too.
    assertTrue("$heard", file(web, "$WEB/ok", click("saves")).single().startsWith("file URL  text/html "))
    val blob = evaluate(web, "blob.href")
    assertTrue(blob, blob.startsWith("blob:$WEB/"))
    assertEquals(listOf("file URL  text/csv 5"), file(web, blob, click("blob")))
    assertEquals(listOf("file URL  text/plain 3"), file(web, "data:text/plain,abc", click("data")))
    assertEquals(listOf(csv), file(web, "$WEB/file", click("late")))
    assertEquals(listOf(csv), file(web, "$WEB/file") { web.evaluateJavascript("frame.src = '/file'", null) })
    heard.clear()
    onMain(click("none"))
    quiet(700)
    assertEquals("there is no such file", emptyList<String>(), heard.filter { !it.startsWith("resource") })
    // "Your download has started": the page goes on at once.
    repeat(5) {
      load(web, page(html))
      heard.clear()
      onMain { web.evaluateJavascript("document.getElementById('saves').click(); location.href = '/page?title=started&html=x'", null) }
      waitFor("the next page") { heard.any { it.startsWith("finished $WEB/page?title=started") } }
      quiet(300)
      assertEquals("$heard", 1, heard.count { it.startsWith("file $WEB/ok ") })
    }
    // The app shows it with another page, from within.
    onMain { web.setDownloadListener { url, _, _, _, _ -> web.loadUrl("$WEB/asked?$url") } }
    load(web, "$WEB/file", "$WEB/asked?$WEB/file")
    assertEquals("$heard", emptyList<String>(), heard.filter { it.startsWith("error") })
    assertEquals(emptyList<String>(), wrong)
  }

  // ---------------------------------------------------------------- shouldInterceptRequest: what is left to the server (else WebViewInterceptTest)

  private val asked = CopyOnWriteArrayList<String>()

  private inner class Asking(val answer: (WebResourceRequest) -> WebResourceResponse? = { null }) : Client() {
    override fun shouldInterceptRequest(view: WebView, request: WebResourceRequest): WebResourceResponse? {
      if (request.url.path != "/favicon.ico") asked += "${request.method} ${request.url}"
      return answer(request)
    }
  }

  private fun later(web: WebView, promise: String): String {
    evaluate(web, "window.said = undefined; ($promise).then(v => said = String(v), e => said = 'failed ' + e.name); 0")
    waitFor("what comes of $promise") { evaluate(web, "said === undefined") == "false" }
    return evaluate(web, "said")
  }

  @Test fun whatTheAppLeavesIsTheServers() {
    val web = web(Asking { if (it.url.path == "/mine") WebResourceResponse("text/plain", "utf-8", "mine".byteInputStream()) else null })
    for (at in listOf(WEB, PLAIN)) {
      asked.clear()
      assertEquals(listOf("resource $at/ok") + arrives("$at/ok", "ok"), load(web, "$at/ok"))
      assertEquals("mine", later(web, "fetch('/mine').then(r => r.text())"))
      val big = "POST ${"y".repeat(200_000)} "
      assertEquals("true", later(web, "fetch('/posted?$at', {method: 'POST', body: 'y'.repeat(200000)}).then(r => r.text()).then(t => t.includes('$big'))"))
      assertEquals(listOf("GET $at/ok", "GET $at/mine", "POST $at/posted?$at"), asked.toList())
      assertEquals("$heard", 0, heard.count { it == "resource $at/mine" })
    }
    load(web, "$WEB/headers")
    val sent = text(web)
    assertTrue("a server is not told which view asks: $sent", !sent.contains("apksim-view") && sent.contains("accept-encoding"))
    assertEquals(listOf("resource $WEB/gone", "http $WEB/gone 404 Not Found text/html") + arrives("$WEB/gone", "gone"), load(web, "$WEB/gone"))
    assertEquals("half a page", load(web, "$WEB/broken").filter { it.startsWith("error") }, emptyList<String>())
    assertEquals("HI", later(web, "new Promise(k => { const s = new WebSocket('wss://web.apksim.test/socket'); s.onopen = () => s.send('hi'); s.onmessage = e => k(e.data) })"))
    assertTrue("a socket is not asked about: $asked", asked.none { it.contains("/socket") })
    load(web, "$WEB/cookie")
    load(web, "$WEB/sent")
    assertEquals("sent visit=1", onMain { web.title })
    assertEquals(emptyList<String>(), wrong)
  }

  /** Where a redirect leads is not asked about, but the same address is when the app or the page wants it. */
  @Test fun aRedirectIsAskedAboutOnce() {
    val web = web(Asking())
    val last = "$OTHER/ok"
    val first = "$WEB/redirect?to=${enc(last)}"
    load(web, first, last)
    assertEquals(listOf("GET $first"), asked.toList())
    load(web, last)
    assertEquals(listOf("GET $first", "GET $last"), asked.toList())
    asked.clear()
    // The app takes the redirect and loads its address itself.
    override = { view, request -> request.isRedirect.also { if (it) view.loadUrl(request.url.toString()) } }
    load(web, first, last)
    assertEquals(listOf("GET $first", "GET $last"), asked.toList())
  }

  /** Before there was such a client WebKit kept connections nobody reads. */
  @Test fun aSecondViewIsAskedAboutAServerTheFirstHas() {
    val one = web()
    val two = web(Asking { WebResourceResponse("text/plain", "utf-8", "mine".byteInputStream()) })
    load(one, "$PLAIN/ok")
    load(one, "$WEB/ok")
    for (at in listOf(WEB, PLAIN)) {
      load(two, "$at/ok")
      assertEquals("mine", text(two))
      load(one, "$at/ok")  // which has no such client
      assertEquals("ok", text(one))
    }
  }

  @Test fun whatFailsSaysWhyOnce() {
    val web = web(Asking())
    for ((url, error) in listOf("https://bad.apksim.test/" to "-11 net::ERR_CERT_AUTHORITY_INVALID", "https://refused.apksim.test/" to "-6 net::ERR_CONNECTION_REFUSED")) {
      asked.clear()
      load(web, url)
      assertEquals(listOf("error $url $error"), heard.filter { it.startsWith("error") })
      assertEquals(listOf("GET $url"), asked.toList())
    }
  }

  /** WebKit goes to this machine's own addresses by itself: the log says once that the app is not asked. On a device it is. */
  @Test fun aServerOfThisMachineIsNotAskedAbout() {
    val web = web(Asking { WebResourceResponse("text/plain", "utf-8", "mine".byteInputStream()) })
    val url = "http://127.0.0.1:$port/headers"
    for (at in listOf(url, "$url?2")) {
      assertEquals(listOf("resource $at") + arrives(at, "headers"), load(web, at))
      assertTrue("a server is not told which view asks: ${text(web)}", !text(web).contains("apksim-view"))
    }
    assertEquals(emptyList<String>(), asked.toList())
  }

  /** What the app hears of a server's page is the same whether it may answer or not. */
  @Test fun aPageThatIsAskedAboutIsTheSamePage() {
    val html = page("<img src=/pixel><img src=/gone><script>fetch('/data')</script>")
    val events = listOf(web(), web(Asking())).map { web ->
      load(web, html)
      waitFor("its parts") { heard.any { it.startsWith("http") } && heard.contains("resource $WEB/data") }
      heard.sorted()
    }
    assertEquals(events[0], events[1])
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
    if (WebViewFeature.isFeatureSupported(WebViewFeature.MULTI_PROFILE)) {
      assertEquals(null, onMain { ProfileStore.getInstance().getProfile("reset") })
      val named = web(profile = "reset")
      assertEquals(emptySet<String>(), sent(named, "$WEB/headers"))
      assertEquals("null", evaluate(named, "localStorage.getItem('reset')"))
      evaluate(named, "localStorage.setItem('reset','yes'); document.cookie='reset=1; path=/'")
      assertEquals(setOf("reset=1"), sent(named, "$WEB/headers"))
      assertEquals("yes", evaluate(named, "localStorage.getItem('reset')"))
    }
  }

  private companion object {
    const val BASE = "https://web.apksim.test/base/"
    const val WEB = "https://web.apksim.test"
    const val OTHER = "https://other.apksim.test"
    const val PLAIN = "http://plain.apksim.test"
    var cached = ""
  }
}

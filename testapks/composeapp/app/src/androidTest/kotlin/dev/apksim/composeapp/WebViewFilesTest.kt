package dev.apksim.composeapp

import android.graphics.Bitmap
import android.webkit.WebResourceError
import android.webkit.WebResourceRequest
import android.webkit.WebView
import android.webkit.WebViewClient
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import java.io.File
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.atomic.AtomicReference
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.rules.Timeout
import org.junit.runner.RunWith

/** Pages from the app's assets, resources, files and providers (issue 916). As WebViewPageTest only with `-e webview true`. */
@RunWith(AndroidJUnit4::class)
class WebViewFilesTest {
  private val instrumentation = InstrumentationRegistry.getInstrumentation()
  private val context = instrumentation.targetContext
  private val views = ArrayList<WebView>()
  private val heard = CopyOnWriteArrayList<String>()

  @get:Rule val timeout: Timeout = Timeout.seconds(60)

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
      Thread.sleep(5)
    }
  }

  private fun web(): WebView = onMain {
    WebView(context).also { web ->
      views += web
      web.settings.javaScriptEnabled = true
      web.webViewClient = object : WebViewClient() {
        override fun onPageStarted(view: WebView, url: String, favicon: Bitmap?) { heard += "started $url" }
        override fun onPageFinished(view: WebView, url: String) { heard += "finished $url" }
        override fun onLoadResource(view: WebView, url: String) { if (!url.endsWith("/favicon.ico")) heard += "resource $url" }
        override fun doUpdateVisitedHistory(view: WebView, url: String, isReload: Boolean) { heard += "visited $url${if (isReload) " again" else ""}" }
        override fun shouldOverrideUrlLoading(view: WebView, request: WebResourceRequest) = false.also { heard += "asked ${request.url}" }
        override fun onReceivedError(view: WebView, request: WebResourceRequest, error: WebResourceError) {
          if (request.url.path != "/favicon.ico") heard += "error ${request.url} ${error.errorCode} ${error.description} ${if (request.isForMainFrame) "main" else "part"}"
        }
      }
    }
  }

  private fun loads(web: WebView, url: String, ends: String = url, load: (WebView) -> Unit = { it.loadUrl(url) }) {
    heard.clear()
    onMain { load(web) }
    waitFor("the end of $ends") { heard.contains("finished $ends") }
    onMain {}  // an error page comes right after
  }

  private fun evaluate(web: WebView, script: String): String {
    val value = AtomicReference<String>()
    onMain { web.evaluateJavascript(script) { value.set(it ?: "null") } }
    waitFor("the result of $script") { value.get() != null }
    return value.get()
  }

  private fun file(name: String, text: String) = File(context.filesDir, name).apply { writeText(text) }

  @Test fun aPageFromAssetsHasItsParts() {
    val web = web()
    loads(web, "$ASSETS/index.html")
    assertEquals("\"From assets é\"", evaluate(web, "document.title"))
    assertEquals("a page that does not say what it is encoded in", "\"déjà vu\"", evaluate(web, "document.getElementById('text').textContent"))
    assertEquals("\"rgb(1, 2, 3)\"", evaluate(web, "getComputedStyle(document.getElementById('text')).color"))
    assertEquals("3", evaluate(web, "document.getElementById('dot').naturalWidth"))
    assertEquals("\"ran ran\"", evaluate(web, "window.fromAssets + ' ' + window.fromResources"))
    assertEquals("\"$ASSETS/index.html\"", evaluate(web, "location.href"))
    val gone = "file:///android_asset/web/sub/gone.png"
    waitFor("the error of the picture") { heard.contains("error $gone -1 net::ERR_FILE_NOT_FOUND part") }
    assertEquals("$heard", 1, heard.count { it.startsWith("error") })
    // As on a phone, which opens the app's own files without a word and says onLoadResource only of one that is not there.
    assertEquals("$heard", listOf("resource $ASSETS/sub/gone.png"), heard.filter { it.startsWith("resource") })
    assertEquals("$heard", 1, heard.count { it == "visited $ASSETS/index.html" })
    val latin = File(context.filesDir, "latin.html").apply { writeBytes("<meta charset=iso-8859-1><p id=text>déjà</p>".toByteArray(Charsets.ISO_8859_1)) }
    onMain { web.settings.allowFileAccess = true }
    loads(web, "file://${latin.path}")
    assertEquals("one that does", "\"déjà\"", evaluate(web, "document.getElementById('text').textContent"))
  }

  @Test fun linksReloadAndBackStayAmongAssets() {
    val web = web()
    val next = "$ASSETS/next.html?q=1#there"
    loads(web, "$ASSETS/index.html")
    loads(web, next) { it.evaluateJavascript("document.getElementById('next').click()", null) }
    assertTrue("$heard", heard.contains("asked $next"))
    assertEquals("\"Next?q=1#there\"", evaluate(web, "document.title"))
    assertEquals(next, onMain { web.url })
    loads(web, next) { it.reload() }
    assertTrue("$heard", heard.contains("visited $next again"))
    assertTrue(onMain { web.canGoBack() })
    loads(web, "$ASSETS/index.html") { it.goBack() }
    assertEquals("\"ran\"", evaluate(web, "window.fromAssets"))
    evaluate(web, "history.pushState(null, '', '#pushed'); 0")
    waitFor("the page's own place") { heard.contains("visited $ASSETS/index.html#pushed") }
    assertEquals("$ASSETS/index.html#pushed", onMain { web.url })
  }

  @Test fun aTextWithTheAddressOfAssetsHasThem() {
    val web = web()
    loads(web, "$ASSETS/") {
      it.loadDataWithBaseURL("$ASSETS/", "<img id=dot src=sub/dot.png><script src=sub/page.js></script><a id=a href=next.html>next</a>", "text/html", "utf-8", null)
    }
    assertEquals("\"ran 3\"", evaluate(web, "window.fromAssets + ' ' + document.getElementById('dot').naturalWidth"))
    loads(web, "$ASSETS/") { it.reload() }
    assertTrue("$heard", heard.contains("visited $ASSETS/ again"))
    loads(web, "$ASSETS/next.html") { it.evaluateJavascript("document.getElementById('a').click()", null) }
    assertEquals("\"Next\"", evaluate(web, "document.title"))
  }

  @Test fun whatIsNotThereIsAnError() {
    val web = web()
    for (url in listOf("$ASSETS/none.html", "file:///android_res/raw/none.html", "file:///android_res/none", "file:///android_asset/", "content://${context.packageName}.none/x")) {
      loads(web, url)
      assertEquals(listOf("started $url", "error $url -1 net::ERR_FILE_NOT_FOUND main", "finished $url", "visited $url"), heard.filter { !it.startsWith("resource") })
      assertEquals("before the page", "resource $url", heard.first())
    }
    val refused = "content://${context.packageName}.documents/x"  // its provider throws that it knows no such address
    loads(web, refused)
    assertEquals("$heard", listOf("resource $refused", "started $refused"), heard.take(2))
    assertEquals("$heard", 1, heard.count { it.startsWith("error $refused") && it.endsWith("main") })
  }

  @Test fun filesAreForAnAppThatAllowsThem() {
    val web = web()
    val other = file("web-other.txt", "other")
    val page = file("web page.html", "<title>file</title><p>of the app's</p>")
    val url = "file://${page.path.replace(" ", "%20")}"
    assertFalse("the default of an app that targets Android 11 or later", onMain { web.settings.allowFileAccess })
    loads(web, url)
    assertTrue("$heard", heard.contains("error $url -1 net::ERR_ACCESS_DENIED main"))
    onMain { web.settings.allowFileAccess = true }
    loads(web, url)
    assertEquals("$heard", 0, heard.count { it.startsWith("error") })
    assertEquals("\"of the app's\"", evaluate(web, "document.body.textContent"))
    assertEquals("the page is itself again when its file has changed", "\"new\"", run {
      page.writeText("<p>new</p>")
      loads(web, url) { it.reload() }
      evaluate(web, "document.body.textContent")
    })
    assertEquals("without a title it has its file's name", "web page.html", onMain { web.title })
    val asks = "var x = new XMLHttpRequest(), said = ''; try { x.open('GET', 'file://${other.path}', false); x.send(); said = x.responseText } catch (e) { said = 'refused' } said"
    assertEquals("\"refused\"", evaluate(web, asks))
    evaluate(web, "var said2 = '-'; fetch('web-other.txt').then(r => r.text()).then(t => said2 = t, () => said2 = 'refused'); 0")
    waitFor("fetch") { evaluate(web, "said2") != "\"-\"" }
    assertEquals("\"refused\"", evaluate(web, "said2"))
    onMain { web.settings.allowFileAccessFromFileURLs = true }
    loads(web, url)
    assertEquals("\"other\"", evaluate(web, asks))
    onMain { web.settings.allowFileAccess = false }
    assertNotEquals("whatever the page may read by script", "\"other\"", evaluate(web, asks))
  }

  @Test fun contentIsTheProviders() {
    val web = web()
    val url = "content://${context.packageName}.shared/some"
    loads(web, url)
    assertEquals("\"shared by the test app\"", evaluate(web, "document.body.textContent"))
    onMain { web.settings.allowContentAccess = false }
    loads(web, url)
    assertTrue("$heard", heard.contains("error $url -1 net::ERR_ACCESS_DENIED main"))
  }

  @Test fun aProvidersVideoPlays() {
    val web = web()
    loads(web, "$ASSETS/") { it.loadDataWithBaseURL("$ASSETS/", "<video id=v muted src='content://${context.packageName}.shared/clip.mp4'></video>", "text/html", "utf-8", null) }
    waitFor("the video") { evaluate(web, "var v = document.getElementById('v'); v.readyState > 0 || v.error != null") == "true" }
    assertEquals("true", evaluate(web, "v.videoWidth > 0"))
  }

  @Test fun aLargeFileArrivesWholeAndIsLetGo() {
    val web = web()
    val large = File(context.filesDir, "large.txt")
    large.writeText("0123456789abcdef".repeat(1 shl 20))  // 16 MB
    onMain { web.settings.allowFileAccess = true; web.settings.allowFileAccessFromFileURLs = true }
    val page = file("reads.html", "reads")
    loads(web, "file://${page.path}")
    fun read(times: Int) {
      evaluate(web, "var sizes = []; (async () => { for (var i = 0; i < $times; i++) sizes.push((await (await fetch('large.txt')).arrayBuffer()).byteLength) })(); 0")
      waitFor("$times times the file") { evaluate(web, "sizes.length") == "$times" }
      assertEquals("true", evaluate(web, "sizes.every(s => s == ${16 shl 20})"))
    }
    read(2)
    val before = resident()
    read(12)
    val more = resident() - before
    println("192 MB read, $more MB more resident than $before")
    assertTrue("192 MB read, $more MB more resident", more < 100)
  }

  /** MB of this process. */
  private fun resident(): Long = File("/proc/self/status").readLines().first { it.startsWith("VmRSS:") }.filter { it.isDigit() }.toLong() / 1024

  /** A page of the web's, or a text without the address of a file, has nothing of the app's. */
  @Test fun otherPagesHaveNoFiles() {
    val web = web()
    onMain { web.settings.allowFileAccess = true }
    val content = "content://${context.packageName}.shared/some"
    file("web-secret.js", "window.secret = 'read'")
    for (base in listOf("http://example.invalid/", "about:blank")) {
      loads(web, base) {
        it.loadDataWithBaseURL(base, """<script>var said = []</script><script src="$ASSETS/sub/page.js" onerror="said.push('asset')"></script>
          <script src="file://${context.filesDir}/web-secret.js" onerror="said.push('file')"></script>
          <iframe src="$content"></iframe><img src="$content" onerror="said.push('content')"><a id=a href="$content">a</a><a id=b href="$ASSETS/next.html">b</a>""",
          "text/html", "utf-8", null)
      }
      waitFor("the page's errors at $base") { evaluate(web, "said.length") != "0" && evaluate(web, "said.includes('content')") == "true" }
      assertEquals("\"undefined undefined\"", evaluate(web, "typeof window.fromAssets + ' ' + typeof window.secret"))
      heard.clear()
      evaluate(web, "document.getElementById('a').click(); document.getElementById('b').click(); 0")
      Thread.sleep(300)
      assertEquals("$base goes nowhere", emptyList<String>(), heard.toList())
      assertEquals("\"b\"", evaluate(web, "document.getElementById('b').textContent"))
    }
  }

  private companion object {
    const val ASSETS = "file:///android_asset/web"
  }
}

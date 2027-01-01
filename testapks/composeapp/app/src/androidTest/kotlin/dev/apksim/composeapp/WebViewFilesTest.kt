package dev.apksim.composeapp

import android.graphics.Bitmap
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.webkit.WebResourceError
import android.webkit.WebResourceRequest
import android.webkit.WebResourceResponse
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
  private var leaving: (WebView) -> Unit = {}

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
        override fun shouldOverrideUrlLoading(view: WebView, request: WebResourceRequest) = false.also { heard += "asked ${request.url}"; leaving(view) }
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

  /** Not yet by WebKitGTK. */
  private val textsHaveFiles = runCatching { Class.forName("dev.apksim.HostOs", false, WebView::class.java.classLoader).getField("MAC").getBoolean(null) }.getOrDefault(true)

  private fun parts(own: String = "web-secret.js") = """<script>var said = []</script><link rel=stylesheet href="$ASSETS/sub/page.css"><script src="$ASSETS/sub/page.js" onerror="said.push('asset')"></script>
    <script src="file://${context.filesDir}/$own" onerror="said.push('file')"></script><img id=dot src="$ASSETS/sub/dot.png" onerror="said.push('dot')">"""

  private fun has(web: WebView) = evaluate(web, "[typeof window.fromAssets, typeof window.secret, document.getElementById('dot').naturalWidth, document.styleSheets.length].join(' ')").trim('"')

  private fun text(web: WebView, base: String, html: String, ends: String = base) = loads(web, ends) { it.loadDataWithBaseURL(base, html, "text/html", "utf-8", null) }

  /** What a script in the page hears: `ask` ends with a call of `said`. */
  private fun hears(web: WebView, ask: String): String {
    evaluate(web, "window.word = null; (said => { $ask })(w => window.word = String(w)); 0")
    waitFor("the end of $ask") { evaluate(web, "window.word") != "null" }
    return evaluate(web, "window.word").trim('"')
  }

  /** A text of the app's shows the app's files whatever its address (AwContents.loadUrl says so), and its scripts read none. */
  @Test fun aTextOfAnyAddressShowsFiles() {
    assumeTrue(textsHaveFiles)
    val asset = "$ASSETS/sub/page.js"
    for ((n, base) in listOf("http://example.invalid/", "https://example.invalid/a?x=a|b{c}", "myapp://here/", "about:blank").withIndex()) for (allowed in listOf(true, false)) {
      val own = file("web-$n-$allowed.js", "window.secret = 'read'").name  // one each: a phone keeps what another view was given
      val web = web()
      onMain { web.settings.allowFileAccess = allowed }
      heard.clear()
      onMain { web.loadDataWithBaseURL(base, parts(own) + "<iframe id=child></iframe>", "text/html", "utf-8", null) }
      waitFor("the end of $base") { heard.any { it.startsWith("finished") } }
      assertEquals("$base, files $allowed", if (allowed) "string string 3 1" else "string undefined 3 1", has(web))
      assertEquals("$base", if (allowed) 0 else 1, heard.count { it.startsWith("error") && it.endsWith("net::ERR_ACCESS_DENIED part") })
      assertEquals("fetch", "kept", hears(web, "fetch('$asset').then(() => said('read'), () => said('kept'))"))
      assertEquals("another window's fetch", "kept", hears(web, "document.getElementById('child').contentWindow.fetch.call(window, '$asset').then(() => said('read'), () => said('kept'))"))
      assertEquals("XMLHttpRequest", "kept", hears(web, "const x = new XMLHttpRequest(); x.open('GET', '$asset'); x.onload = () => said('read'); x.onerror = () => said('kept'); x.send()"))
      assertEquals("a picture", "SecurityError", hears(web, "const k = document.createElement('canvas'); k.getContext('2d').drawImage(document.getElementById('dot'), 0, 0); try { k.toDataURL(); said('read') } catch (e) { said(e.name) }"))
      if (base.startsWith("http")) assertEquals("a worker", "kept",
        hears(web, "const k = new Worker(URL.createObjectURL(new Blob([\"fetch('$asset').then(() => postMessage('read'), () => postMessage('kept'))\"]))); k.onmessage = e => said(e.data); k.onerror = () => said('kept')"))
    }
  }

  /** Only what asks for a file is touched on its way: not what the page says, nor its scripts. */
  @Test fun aTextWithFilesSaysWhatItSaid() {
    assumeTrue(textsHaveFiles)
    val web = web()
    val base = "https://example.invalid/"
    text(web, base, """<!doctype html><!-- <img src="file:///a"> --><style>#a { background: url( "$ASSETS/sub/dot.png" ) }</style>
      <p id=p title="src='file:///t'">&lt;img src="file:///é"&gt; file:///x</p><i id=a></i><i id=b style="background:url('$ASSETS/sub/dot.png')"></i>
      <img id=s srcset="$ASSETS/sub/dot.png 1x, $ASSETS/sub/dot.png 2x"><IMG ID=u SRC=$ASSETS/sub/dot.png alt="a > b"><script>word = '<img src="file:///s">'</script>""")
    waitFor("the pictures") { evaluate(web, "[s, u].map(i => i.naturalWidth > 0).join()") == "\"true,true\"" }
    assertEquals("\"<img src=\\\"file:///é\\\"> file:///x|src='file:///t'|<img src=\\\"file:///s\\\">|a > b\"",
      evaluate(web, "[p.textContent, p.title, word, u.alt].join('|')").replace("\\u003C", "<"))
    assertEquals("$heard", 0, heard.count { it.startsWith("error") || it.contains("apksim") })
    text(web, base, "<textarea id=t><img src='file:///t'></textarea><title><a href='file:///u'></title><input id=v value=\"url(file:///v) src='file:///w'\"><!--".repeat(1) + " <!-- <a href=\"x ".repeat(20000))
    assertEquals("\"<img src='file:///t'>|<a href='file:///u'>|url(file:///v) src='file:///w'\"", evaluate(web, "[t.value, document.title, v.value].join('|')").replace("\\u003C", "<"))
    text(web, base, "<p " + "long ".repeat(100_000) + "><img id=s src=$ASSETS/sub/dot.png>")
    waitFor("the picture after a long tag") { evaluate(web, "s.naturalWidth") == "3" }
    text(web, base, "<p title=it's class = x=\"y><style>#s { color: red }</style><img id=s src=$ASSETS/sub/dot.png alt = 'a > b'>")
    waitFor("the picture after quotes that quote nothing") { evaluate(web, "s.naturalWidth") == "3" }
    assertEquals("\"it's|x=\\\"y|a > b\"", evaluate(web, "[document.querySelector('p').title, document.querySelector('p').className, s.alt].join('|')"))
    text(web, base, "<!--><p style=\"background:url(&#x27;$ASSETS/sub/dot.png&#x27;)\"><iframe><!-- </iframe><img id=s src=$ASSETS/sub/dot.png>")
    waitFor("the picture after a comment with nothing in it") { evaluate(web, "s.naturalWidth") == "3" }
    loads(web, base) { it.loadDataWithBaseURL(base, "<html xmlns='http://www.w3.org/1999/xhtml'><head><title/><script src='$ASSETS/sub/page.js'/></head><body><img id='s' src='$ASSETS/sub/dot.png'/></body></html>", "application/xhtml+xml", "utf-8", null) }
    waitFor("the picture after tags that end in themselves") { evaluate(web, "document.getElementById('s').naturalWidth") == "3" }
    text(web, "content://${context.packageName}.shared/", "<img id=s src=$ASSETS/sub/dot.png>")
    waitFor("the picture of a text of a provider's") { evaluate(web, "s.naturalWidth") == "3" }
    loads(web, base) { it.loadDataWithBaseURL(base, "<a href=\"file:///x\">", "text/plain", "utf-8", null) }
    assertEquals("plain text", "\"<a href=\\\"file:///x\\\">\"", evaluate(web, "document.body.textContent").replace("\\u003C", "<"))
  }

  /** In svg and math a tag that ends in "/>" has nothing in it, and what HTML has inside them begins one again. */
  @Test fun aDrawingInATextKeepsItsFiles() {
    assumeTrue(textsHaveFiles)
    val web = web()
    val base = "https://text.example/"
    val dot = "<img id=s src=$ASSETS/sub/dot.png>"
    for (drawing in listOf("<svg><title/></svg>", "<svg><style/><script/></svg>", "<math><mi>x</mi><style/></math>", "<svg><desc><p>x</p></desc><title/></svg>", "<svg/>",
      "<math><annotation-xml><title/></annotation-xml></math>", "<math href=x/><title/></math>")) {
      text(web, base, drawing + dot)
      waitFor("the picture after $drawing") { evaluate(web, "document.getElementById('s') ? s.naturalWidth : 0") == "3" }
    }
    for (before in listOf("<svg></svg>", "<svg/>", "<svg><foreignObject>", "<math><mi>", "<math><annotation-xml encoding='text/html'>")) {
      text(web, base, "$before<textarea id=t /><a href='file:///t'></textarea>")
      assertEquals(before, "\"<a href='file:///t'>\"", evaluate(web, "t.value").replace("\\u003C", "<"))
    }
  }

  /** What is of the web has nothing of the app's: a page, also of a text's own site after it, and a frame in a text. */
  /** What a provider says to a page of the app's own is not there for somebody else's frame beside it. */
  @Test fun whatAProviderSaidIsNotAnothersToHave() {
    val shared = "content://${context.packageName}.shared/mark.js"
    val tags = "<script>addEventListener('message', e => window.heard = e.data)</script><script src='$shared'></script>"
    val page = file("web-shared.html", tags)
    val web = web()
    onMain {
      web.settings.allowFileAccess = true
      web.webViewClient = object : WebViewClient() {
        override fun onPageFinished(view: WebView, url: String) { heard += "finished $url" }
        override fun shouldInterceptRequest(view: WebView, request: WebResourceRequest): WebResourceResponse? =
          if (request.url.host == "web.invalid") WebResourceResponse("text/html", "utf-8",
            "<!doctype html><script src='$shared'></script><script>parent.postMessage(typeof window.shared, '*')</script>".byteInputStream()) else null
      }
    }
    fun framed(what: String) {
      assertEquals(what, "\"read\"", evaluate(web, "window.shared"))
      evaluate(web, "document.body.append(Object.assign(document.createElement('iframe'), {src: 'https://web.invalid/frame'})); 0")
      waitFor("the frame in $what") { evaluate(web, "window.heard") != "null" }
      assertEquals("a frame in $what", "\"undefined\"", evaluate(web, "window.heard"))
    }
    loads(web, "file://${page.path}")
    framed("a file")
    text(web, "$ASSETS/", tags)
    framed("a text of a file's")
    text(web, "content://${context.packageName}.shared/", tags)
    framed("a text of a provider's")
  }

  @Test fun otherPagesHaveNoFiles() {
    file("web-secret.js", "window.secret = 'read'")
    val shared = "content://${context.packageName}.shared/mark.js"
    val card = file("web-card.html", "<script src='$shared'></script><script>parent.postMessage('card ' + window.shared, '*')</script>")
    val client = object : WebViewClient() {
      override fun onPageFinished(view: WebView, url: String) { heard += "finished $url" }
      override fun shouldInterceptRequest(view: WebView, request: WebResourceRequest): WebResourceResponse? =
        if (request.url.host == "web.invalid" && request.url.path != "/favicon.ico") WebResourceResponse("text/html", "utf-8", ("<!doctype html><script src='$shared'></script>" + parts() + parts().replace("file:", "apksim-file:").replace("id=dot", "id=dot2") +
          "<script>addEventListener('load', () => fetch('$ASSETS/sub/page.js').then(() => 'read', () => 'kept').then(how => parent.postMessage([typeof window.fromAssets, typeof window.secret, typeof window.shared, dot.naturalWidth, dot2.naturalWidth, how].join(' '), '*')))</script>")
          .byteInputStream()) else null
    }
    val web = web()
    onMain { web.settings.allowFileAccess = true; web.webViewClient = client }
    fun none(what: String) = assertEquals(what, "\"undefined undefined undefined 0 0\"", evaluate(web, "[typeof window.fromAssets, typeof window.secret, typeof window.shared, dot.naturalWidth, dot2.naturalWidth].join(' ')"))
    loads(web, "https://web.invalid/page")
    none("a page")
    for (base in listOf("http://example.invalid/", "https://web.invalid/")) {
      text(web, base, "<script>addEventListener('message', e => window.heard = e.data)</script><iframe src='$ASSETS/index.html'></iframe><iframe src='file://${card.path}'></iframe>" + parts())
      if (textsHaveFiles) waitFor("the file in a frame") { evaluate(web, "window.heard") == "\"card read\"" }
      evaluate(web, "window.heard = null; 0")
      evaluate(web, "document.body.append(Object.assign(document.createElement('iframe'), {src: 'https://web.invalid/frame'})); 0")  // after a file in a frame has had its own parts
      waitFor("the frame") { evaluate(web, "window.heard") != "null" }
      assertEquals("a frame", "\"undefined undefined undefined 0 0 kept\"", evaluate(web, "window.heard"))
      evaluate(web, "location.href = 'https://web.invalid/after'; 0")
      waitFor("the page after the text") { heard.contains("finished https://web.invalid/after") }
      none("where a text at $base leads")
      loads(web, "https://web.invalid/again")
      none("a page of the app's after that")
      text(web, base, parts())
      loads(web, "https://web.invalid/next")
      none("a page of the app's after a text at $base")
    }
  }

  /** Nor does a file that a text has in a frame read others. */
  @Test fun aFileInATextsFrameReadsNone() {
    assumeTrue(textsHaveFiles)
    val secret = "file://" + file("web-secret.txt", "secret")
    val page = "file://" + file("web-frame.html", """<iframe id=child></iframe><script>
      const ask = (w, u) => w.fetch(u).then(() => 'read', () => 'kept');
      onload = async () => parent.postMessage([await ask(self, '$secret'), await ask(self, '$secret'.replace('file:', 'apksim-file:')), await ask(child.contentWindow, '$secret'),
        await ask(child.contentWindow, '$secret'.replace('file:', 'apksim-file:'))].join(' '), '*')</script>""")
    val web = web()
    onMain { web.settings.allowFileAccess = true }
    text(web, "https://example.invalid/", "<script>addEventListener('message', e => window.heard = e.data)</script><iframe src='$page'></iframe>")
    waitFor("the frame") { evaluate(web, "window.heard") != "null" }
    assertEquals("\"kept kept kept kept\"", evaluate(web, "window.heard"))
  }

  /** Links and frames of a text go to files and content. */
  @Test fun aTextOfAnyAddressGoesToFiles() {
    assumeTrue(textsHaveFiles)
    val content = "content://${context.packageName}.shared/some"
    val base = "https://example.invalid/"
    val web = web()
    for (to in listOf("$ASSETS/next.html", content)) {
      text(web, base, parts() + "<iframe id=f src='$to'></iframe><a id=a href='$to'>a</a>")
      waitFor("the frame") { heard.contains("asked $to") && evaluate(web, "f.contentDocument") == "null" && evaluate(web, "(() => { try { return f.contentWindow.location.href } catch (e) { return e.name } })()") == "\"SecurityError\"" }
      assertEquals("$heard", 0, heard.count { it.startsWith("error $to") })
      heard.clear()
      evaluate(web, "a.click(); 0")
      waitFor("where the link goes") { heard.contains("finished $to") }
      assertEquals(to, onMain { web.url })
      assertEquals("\"$to\"", evaluate(web, "location.href"))
    }
  }

  /** A phone lets a text have files as the app loads it, and no more when it comes again: only one with a file's base has them still. */
  @Test fun aTextThatComesAgainHasNoFiles() {
    assumeTrue(textsHaveFiles)
    val content = "content://${context.packageName}.shared/some"
    for ((base, still) in listOf("https://example.invalid/" to false, "about:blank" to false, "myapp://here/" to false, "$ASSETS/" to true)) for (how in listOf("back", "reload", "reload as it leaves", "restore", "reload on its way")) {
      var web = web()
      val html = parts() + "<iframe id=f src='$ASSETS/next.html'></iframe><iframe id=c src='$content'></iframe><a id=a href='$ASSETS/next.html'>a</a>"
      fun again(load: (WebView) -> Unit) { heard.clear(); onMain { load(web) }; waitFor("$base, $how") { heard.any { it.startsWith("finished") } } }
      if (how == "reload on its way") again { it.loadDataWithBaseURL(base, html, "text/html", "utf-8", null); it.reload() }
      else again { it.loadDataWithBaseURL(base, html, "text/html", "utf-8", null) }
      waitFor("$base, first") { has(web).startsWith("string undefined 3") }
      when (how) {
        "back" -> { loads(web, "about:blank"); again { it.goBack() } }
        "reload as it leaves" -> {
          leaving = { view -> Handler(Looper.getMainLooper()).post { view.reload() }; leaving = {} }
          // The cancelled navigation can finish first, while the old document is still there.
          loads(web, base) { it.evaluateJavascript("location.href = 'https://web.invalid/'; 0", null) }
          heard.removeAll { it == "asked https://web.invalid/" || it.startsWith("error https://web.invalid/") }
        }
        "reload" -> again { it.reload() }
        "restore" -> { val state = Bundle(); onMain { web.saveState(state) }; web = web(); again { it.restoreState(state) } }
      }
      val files = still || how == "reload on its way"
      if (files) waitFor("$base, $how: its parts") { has(web).startsWith("string undefined 3") && evaluate(web, "[f, c].some(f => { try { return f.contentWindow.location.href == 'about:blank' } catch (e) { return false } })") == "false" }
      else {
        assertEquals("$base, $how", "undefined undefined 0", has(web).substringBeforeLast(' '))
        assertEquals("$base, $how: its frames", "true", evaluate(web, "[f, c].every(f => !f.contentWindow || f.contentWindow.location.href == 'about:blank')"))
        assertEquals("$base, $how: $heard", 0, heard.count { it.startsWith("asked") || it.startsWith("error") })
      }
      heard.clear()
      evaluate(web, "a.click(); setTimeout(() => clicked = true, 200); 0")
      if (files) waitFor("$base, $how: its link") { heard.contains("finished $ASSETS/next.html") }
      else { waitFor("a while") { evaluate(web, "typeof clicked") == "\"boolean\"" }; assertEquals("$base, $how: its link", 0, heard.count { it.startsWith("asked") || it.startsWith("started") }) }
    }
  }

  private companion object {
    const val ASSETS = "file:///android_asset/web"
  }
}

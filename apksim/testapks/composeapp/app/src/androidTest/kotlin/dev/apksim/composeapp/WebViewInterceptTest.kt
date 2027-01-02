package dev.apksim.composeapp

import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.os.Looper
import android.util.Base64
import android.webkit.CookieManager
import android.webkit.WebChromeClient
import android.webkit.WebResourceError
import android.webkit.JavascriptInterface
import android.webkit.WebResourceRequest
import android.webkit.WebResourceResponse
import android.webkit.WebSettings
import android.webkit.WebView
import android.webkit.WebViewClient
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import androidx.webkit.WebViewCompat
import androidx.webkit.WebViewFeature
import dev.apksim.plugin.part.Late
import dev.apksim.plugin.part.Pong
import java.io.ByteArrayInputStream
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.InputStream
import java.net.InetAddress
import java.net.ServerSocket
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicReference
import kotlin.concurrent.thread
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.rules.Timeout
import org.junit.runner.RunWith

/**
 * WebViewClient.shouldInterceptRequest (issue 916) for addresses no server has: all there is of these pages is what the app answers, so
 * they need neither a network nor the INTERNET permission. Only with `-e webview true`. WebViewNetworkTest has what is left to a server.
 */
@RunWith(AndroidJUnit4::class)
class WebViewInterceptTest {
  private val instrumentation = InstrumentationRegistry.getInstrumentation()
  private val context = instrumentation.targetContext
  private val views = ArrayList<WebView>()
  private val heard = CopyOnWriteArrayList<String>()
  private val requests = CopyOnWriteArrayList<WebResourceRequest>()

  private val servers = mutableListOf<ServerSocket>()

  @get:Rule val timeout: Timeout = Timeout.seconds(60)

  @Before fun needsAWebView() = assumeTrue("no -e webview true", InstrumentationRegistry.getArguments().getString("webview") == "true")

  @After fun destroy() {
    for (s in servers) s.close()
    onMain { for (v in views) v.destroy() }
  }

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

  private open inner class Client(val answer: (WebResourceRequest) -> WebResourceResponse?) : WebViewClient() {
    override fun shouldInterceptRequest(view: WebView, request: WebResourceRequest): WebResourceResponse? {
      requests += request
      if (Looper.myLooper() == Looper.getMainLooper()) heard += "on the main thread"
      return answer(request)
    }
    override fun onPageStarted(view: WebView, url: String, favicon: Bitmap?) { heard += "started $url" }
    override fun onPageFinished(view: WebView, url: String) { heard += "finished $url" }
    override fun onLoadResource(view: WebView, url: String) { heard += "resource $url" }
    override fun onReceivedError(view: WebView, request: WebResourceRequest, error: WebResourceError) {
      heard += "error ${request.url} ${error.errorCode} ${error.description} ${if (request.isForMainFrame) "main" else "part"}"
    }
    override fun onReceivedHttpError(view: WebView, request: WebResourceRequest, response: WebResourceResponse) {
      heard += "http ${request.url} ${response.statusCode} ${if (request.isForMainFrame) "main" else "part"}"
      if (request.url.path == "/gone.png") heard += "${response.reasonPhrase}, headers ${response.responseHeaders != null}"
    }
  }

  private fun web(client: WebViewClient): WebView = onMain {
    WebView(context).also { web ->
      views += web
      web.settings.javaScriptEnabled = true
      web.webViewClient = client
    }
  }

  private fun web(answer: (WebResourceRequest) -> WebResourceResponse?) = web(Client(answer))

  private fun text(body: String, type: String = "text/html", status: Int = 200, reason: String = "OK", headers: Map<String, String> = emptyMap()) =
    WebResourceResponse(type, "utf-8", status, reason, headers, body.byteInputStream())

  private fun loads(web: WebView, url: String, ends: String = url, load: (WebView) -> Unit = { it.loadUrl(url) }) {
    heard.clear()
    requests.clear()
    onMain { load(web) }
    waitFor("the end of $ends") { heard.contains("finished $ends") }
  }

  private fun evaluate(web: WebView, script: String): String {
    val value = AtomicReference<String>()
    onMain { web.evaluateJavascript(script) { value.set(it ?: "null") } }
    waitFor("the result of $script") { value.get() != null }
    return value.get().trim('"')
  }

  /** The value a promise comes to. */
  private fun later(web: WebView, promise: String): String {
    evaluate(web, "window.said = undefined; ($promise).then(v => said = String(v), e => said = 'failed ' + e.name); 0")
    waitFor("what comes of $promise") { evaluate(web, "said === undefined") == "false" }
    return evaluate(web, "said")
  }

  private fun of(path: String) = requests.filter { it.url.path == path }

  /** As a phone's WebView 159: after onPageFinished, the page's own icons, the last first, or else the site's /favicon.ico. */
  @Test fun aSiteIsAskedForItsIcon() {
    val png = ByteArrayOutputStream().also { Bitmap.createBitmap(16, 16, Bitmap.Config.ARGB_8888).compress(Bitmap.CompressFormat.PNG, 100, it) }.toByteArray()
    val picture = "data:image/png;base64," + Base64.encodeToString(png, Base64.NO_WRAP)
    val pages = mapOf(
      "/many" to (0..16).joinToString("") { "<link rel=icon href=/i$it>".repeat(2) },
      "/large" to "<link rel=icon href=/large.png>",
      "/none" to "", "/inside" to "<link rel=icon href='$picture'>", "/mixed" to "<link rel=icon href='http://plain.invalid/one.png'>", "/gone" to "<link rel=icon href=/gone.png>", "/links" to "<link rel=icon href=/one.png><link rel='shortcut icon' href=/two.png><link rel=icon href=/print.png media=print>",
      "/data" to "<link rel=icon href='data:,'>", "/touch" to "<link rel=apple-touch-icon href=/touch.png><link rel=mask-icon href=/mask.svg>", "/body" to "<p>text</p><link rel=icon href=/late.png>")
    val web = web(object : Client({ r ->
      pages[r.url.path]?.let { text("<title>t</title>$it<p>x") } ?: when (r.url.path) {
        "/large.png" -> {
          val bytes = ByteArrayOutputStream()
          Bitmap.createBitmap(1025, 1024, Bitmap.Config.ARGB_8888).compress(Bitmap.CompressFormat.PNG, 100, bytes)
          WebResourceResponse("image/png", null, ByteArrayInputStream(bytes.toByteArray()))
        }
        "/one.png", "/two.png" -> WebResourceResponse("image/png", null, ByteArrayInputStream(png))
        "/gone.png" -> WebResourceResponse("image/png", null, ByteArrayInputStream(png)).apply { setStatusCodeAndReasonPhrase(404, "Gone") }  // no headers given
        else -> null
      }
    }) {
      override fun onPageStarted(view: WebView, url: String, favicon: Bitmap?) { heard += "started $url ${favicon?.width}" }
    })
    onMain { web.webChromeClient = object : WebChromeClient() { override fun onReceivedIcon(view: WebView, icon: Bitmap) { heard += "icon ${icon.width}" } } }
    fun icons(path: String, vararg wanted: String) {
      loads(web, "$HOST$path")
      waitFor("the icons of $path") { requests.size >= 1 + wanted.size }
      Thread.sleep(150)
      assertEquals(path, listOf(path).plus(wanted).sorted(), requests.map { it.url.path!! }.sorted())
      for (r in requests.drop(1)) assertEquals("$path: ${r.url}", "GET false false true", "${r.method} ${r.isForMainFrame} ${r.hasGesture()} ${r.requestHeaders["Accept"]?.startsWith("image/")}")
    }
    icons("/none", "/favicon.ico")
    waitFor("its error") { heard.any { it.startsWith("error $HOST/favicon.ico") && it.endsWith("part") } }
    assertEquals("after the page", listOf("started $HOST/none null", "finished $HOST/none", "resource $HOST/favicon.ico"), heard.filter { !it.startsWith("error") })
    assertNull(onMain { web.favicon })
    icons("/links", "/one.png", "/two.png")
    waitFor("both") { heard.count { it == "icon 16" } == 2 }
    assertEquals("nothing of what the app has answered", emptyList<String>(), heard.filter { it.startsWith("resource") || it.startsWith("error") })
    assertEquals(16, onMain { web.favicon?.width })
    icons("/data")
    assertEquals("the last there was", "started $HOST/data 16", heard.first())
    icons("/inside")
    waitFor("the picture in the address") { heard.contains("icon 16") }
    icons("/mixed")  // http of an https page, which the settings do not let through
    icons("/gone", "/gone.png")
    waitFor("the app's own 404") { heard.contains("http $HOST/gone.png 404 part") }
    waitFor("its reason") { heard.contains("Gone, headers true") }
    assertEquals("no picture", 0, heard.count { it.startsWith("icon") })
    icons("/gone")  // not again
    if (runCatching { Class.forName("dev.apksim.Host", false, WebView::class.java.classLoader) }.isSuccess) {
      icons("/many", *(1..16).map { "/i$it" }.toTypedArray())
      icons("/large", "/large.png")
      loads(web, "$HOST/data")
      assertEquals("the oversized icon was ignored", 16, onMain { web.favicon?.width })
    }
    icons("/touch", "/favicon.ico")
    icons("/body", "/favicon.ico")
    loads(web, "$HOST/text") { it.loadDataWithBaseURL("$HOST/text", "text", "text/html", "utf-8", null) }
    waitFor("a text's site") { of("/favicon.ico").size == 1 }
    onMain { web.settings.blockNetworkLoads = true }
    icons("/none", "/favicon.ico")
    waitFor("the refusal") { heard.contains("error $HOST/favicon.ico -1 net::ERR_CACHE_MISS part") }
    loads(web, "about:blank")
    Thread.sleep(150)
    assertEquals("no site", emptyList<String>(), requests.map { it.url.path }.filter { it != null && it.contains("icon") })
  }

  @Test fun aPublicIconLastsOnlyInItsViewAndWhileFresh() {
    assumeTrue(runCatching { Class.forName("dev.apksim.Host", false, WebView::class.java.classLoader) }.isSuccess)
    val png = ByteArrayOutputStream().also { Bitmap.createBitmap(16, 16, Bitmap.Config.ARGB_8888).compress(Bitmap.CompressFormat.PNG, 100, it) }.toByteArray()
    // Only what a server answers is kept, so the picture is one's: this Mac's own. The app is still asked about each request for it.
    // Not where no server is reached: without the INTERNET permission, and under --no-network.
    if (context.checkSelfPermission(android.Manifest.permission.INTERNET) != PackageManager.PERMISSION_GRANTED || System.getProperty("apksim.noNetwork") == "true") return
    val policy = AtomicReference(mapOf("Cache-Control" to "public, max-age=60"))
    val server = ServerSocket(0, 50, InetAddress.getByName("127.0.0.1"))
    servers += server
    thread(isDaemon = true) {
      while (!server.isClosed) runCatching {
        server.accept().use { socket ->
          val lines = socket.getInputStream().bufferedReader(Charsets.ISO_8859_1)
          while (!lines.readLine().isNullOrEmpty()) Unit
          val head = mapOf("Content-Type" to "image/png", "Content-Length" to "${png.size}", "Connection" to "close") + policy.get()
          socket.getOutputStream().write(("HTTP/1.1 200 OK\r\n" + head.entries.joinToString("") { "${it.key}: ${it.value}\r\n" } + "\r\n").toByteArray() + png)
        }
      }
    }
    fun site() = web { r ->
      if (r.url.path == "/picture.png") null
      else text("<title>site</title><link rel=icon href='http://127.0.0.1:${server.localPort}/picture.png'><p>page")
    }.also { w ->
      onMain { w.settings.mixedContentMode = WebSettings.MIXED_CONTENT_ALWAYS_ALLOW }
      onMain { w.webChromeClient = object : WebChromeClient() {
        override fun onReceivedIcon(view: WebView, icon: Bitmap) { heard += "icon " + icon.width }
      } }
    }
    var page = 0
    fun visit(w: WebView, fetched: Boolean) {
      loads(w, "$HOST/page${++page}")
      waitFor("icon on page $page") { heard.contains("icon 16") }
      assertEquals("page $page", if (fetched) 1 else 0, of("/picture.png").size)
    }
    val first = site()
    visit(first, true)
    visit(first, false)
    visit(site(), true)
    onMain { first.clearCache(false) }
    visit(first, true)
    onMain { first.clearCache(true) }
    for (rule in listOf("public, max-age=60, no-store", "private, max-age=60", "public, no-cache, max-age=60", "public", "public, max-age=0")) {
      policy.set(mapOf("Cache-Control" to rule))
      visit(first, true)
    }
    for (header in listOf("Age" to "60", "Vary" to "Cookie", "Set-Cookie" to "test=1")) {
      policy.set(mapOf("cache-control" to "public, max-age=60", header))
      visit(first, true)
    }
    policy.set(mapOf("Cache-Control" to "public, max-age=1"))
    visit(first, true)
    Thread.sleep(1100)
    visit(first, true)
  }

  /** A page on a server of the app's own has its icon wherever the page itself is there: under --no-network too. */
  @Test fun aPageOfThisDevicesServerHasItsIcon() {
    if (context.checkSelfPermission(android.Manifest.permission.INTERNET) != PackageManager.PERMISSION_GRANTED) return
    val png = ByteArrayOutputStream().also { Bitmap.createBitmap(16, 16, Bitmap.Config.ARGB_8888).compress(Bitmap.CompressFormat.PNG, 100, it) }.toByteArray()
    val server = ServerSocket(0, 50, InetAddress.getByName("127.0.0.1"))
    servers += server
    thread(isDaemon = true) {
      while (!server.isClosed) runCatching {
        val one = server.accept()
        thread(isDaemon = true) { runCatching { one.use { socket ->  // WebKit may connect ahead and say nothing
          val lines = socket.getInputStream().bufferedReader(Charsets.ISO_8859_1)
          val icon = lines.readLine().startsWith("GET /favicon.ico ")
          while (!lines.readLine().isNullOrEmpty()) Unit
          val body = if (icon) png else "<title>own</title><p>page".toByteArray()
          socket.getOutputStream().write(("HTTP/1.1 200 OK\r\nContent-Type: ${if (icon) "image/png" else "text/html"}\r\nContent-Length: ${body.size}\r\nConnection: close\r\n\r\n").toByteArray() + body)
        } } }
      }
    }
    val web = web { null }
    onMain { web.webChromeClient = object : WebChromeClient() { override fun onReceivedIcon(view: WebView, icon: Bitmap) { heard += "icon ${icon.width}" } } }
    loads(web, "http://127.0.0.1:${server.localPort}/")
    waitFor("the icon") { heard.any { it.startsWith("icon") || it.startsWith("error") } }
    assertEquals("$heard", listOf("icon 16"), heard.filter { it.startsWith("icon") || it.startsWith("error") })
  }

  /** Also one the app lets be cached: what it answers itself is not kept, so it is asked again for the next page. */
  @Test fun anIconTheAppAnswersIsAskedForAgain() {
    val png = ByteArrayOutputStream().also { Bitmap.createBitmap(16, 16, Bitmap.Config.ARGB_8888).compress(Bitmap.CompressFormat.PNG, 100, it) }.toByteArray()
    val web = web { r ->
      if (r.url.path == "/own.png") WebResourceResponse("image/png", null, 200, "OK", mapOf("Cache-Control" to "public, max-age=60"), ByteArrayInputStream(png))
      else text("<link rel=icon href=/own.png><p>x")
    }
    onMain { web.webChromeClient = object : WebChromeClient() { override fun onReceivedIcon(view: WebView, icon: Bitmap) { heard += "icon ${icon.width}" } } }
    for (path in listOf("/one", "/two")) {
      loads(web, "$HOST$path")
      waitFor("the icon of $path") { heard.contains("icon 16") }
      assertEquals(path, 1, of("/own.png").size)
    }
  }

  @Test fun aPageAndItsPartsAreTheApps() {
    val web = web { request ->
      when (request.url.path) {
        "/index.html" -> text("<title>mine é</title><link rel=stylesheet href=page.css><p id=p>x</p><script src=/page.js></script><iframe src=/frame.html></iframe><img id=i src=/dot.gif>")
        "/page.css" -> text("p{color:rgb(1,2,3)}", "text/css")
        "/page.js" -> text("window.ran = 'ran'", "text/javascript")
        "/frame.html" -> text("<script>parent.framed = location.href</script>")
        "/dot.gif" -> WebResourceResponse("image/gif", null, ByteArrayInputStream(GIF))
        "/data.json" -> text("{\"n\": 7}", "application/json", 201, "Made", mapOf("X-Mine" to "yes"))
        else -> null
      }
    }
    CookieManager.getInstance().setCookie(HOST, "secret=1")
    loads(web, "$HOST/index.html?q=1#there")
    assertEquals("mine é", evaluate(web, "document.title"))
    assertEquals("rgb(1, 2, 3)", evaluate(web, "getComputedStyle(document.getElementById('p')).color"))
    assertEquals("ran $HOST/frame.html 1", evaluate(web, "ran + ' ' + framed + ' ' + document.getElementById('i').naturalWidth"))
    assertEquals("$HOST $HOST true", evaluate(web, "origin + ' ' + location.origin + ' ' + isSecureContext"))
    assertEquals("201 yes 7", later(web, "fetch('data.json', {headers: {'X-Asks': 'it'}}).then(async r => r.status + ' ' + r.headers.get('X-Mine') + ' ' + (await r.json()).n)"))
    // Chromium wants a picture for the page besides, which nobody has.
    assertEquals("$heard", listOf("started $HOST/index.html?q=1#there", "finished $HOST/index.html?q=1#there"), heard.filter { !it.contains("favicon") })

    val page = of("/index.html").single()
    assertEquals("$HOST/index.html?q=1#there GET main", "${page.url} ${page.method} ${if (page.isForMainFrame) "main" else "part"}")
    assertEquals(false, page.isRedirect || page.hasGesture())
    val headers = page.requestHeaders.mapKeys { it.key.lowercase() }
    assertEquals(onMain { web.settings.userAgentString }, headers["user-agent"])
    assertTrue("$headers", headers["accept"]!!.contains("text/html") && headers["upgrade-insecure-requests"] == "1")
    assertEquals("nothing a device does not say", emptySet<String>(), headers.keys.filter { it == "cookie" || it == "host" || it.startsWith("x-") || it.startsWith("sec-fetch") }.toSet())
    assertTrue("only the page is", requests.none { it.isForMainFrame && it !== page })
    assertEquals("it", of("/data.json").single().requestHeaders.entries.single { it.key.equals("X-Asks", true) }.value)
  }

  /** A library's client names a class of an optional dependency that the app does not have, in a method nobody calls. */
  private inner class NamesAMissingClass : WebViewClient() {
    @Suppress("unused") fun forTheOptionalOne(pong: Pong) = pong.hashCode()
    override fun shouldInterceptRequest(view: WebView, request: WebResourceRequest) = text("<title>there</title>")
    override fun onPageFinished(view: WebView, url: String) { heard += "finished $url" }
  }

  @Test fun aClientMayNameAClassTheAppLacks() {
    assertThrows(ClassNotFoundException::class.java) { Class.forName("dev.apksim.plugin.part.Pong") }
    val web = web(NamesAMissingClass())
    loads(web, "https://example.invalid/")
    assertEquals("there", evaluate(web, "document.title"))
  }

  private open class ForAPage : ForAPageInJava.Base() {
    @JavascriptInterface open fun hidden() = "the one below has no annotation"
    @JavascriptInterface fun inherited(n: Int) = n + 1
  }

  interface AlsoForAPage {
    @JavascriptInterface fun sum(numbers: IntArray): Int
  }

  /** The same of an object for the page's scripts. */
  private class NamesAMissingClassToo : ForAPage(), ForAPageInJava, ForAPageInJava.Below, AlsoForAPage {
    companion object {
      @JvmStatic @JavascriptInterface fun version(plus: Int) = 40 + plus
    }
    override fun sum(numbers: IntArray) = numbers.sum()
    @JavascriptInterface fun missing(pong: Pong) = pong.hashCode()
    var last = ""
    @Suppress("unused") fun forTheOptionalOne(pong: Pong) = pong.hashCode()
    fun notForThePage() = "no annotation"
    override fun hidden() = "no annotation"
    @JavascriptInterface fun hello(name: String, times: Int) = "hello $name".repeat(times)
    @JavascriptInterface fun keep(what: String) { last = what }
    @JavascriptInterface fun fails(): String = throw IllegalStateException("as the test asks")
  }

  @Test fun anObjectMayNameAClassTheAppLacks() {
    val given = NamesAMissingClassToo()
    val web = web(NamesAMissingClass())
    onMain { web.addJavascriptInterface(given, "given") }
    loads(web, "https://example.invalid/")
    assertEquals("hello youhello you", evaluate(web, "given.hello('you', 2)"))
    assertEquals("3", evaluate(web, "given.inherited(2)"))
    assertEquals("undefined", evaluate(web, "typeof given.keep('this')"))
    assertEquals("this", given.last)
    assertEquals("42", evaluate(web, "given.version(2)"))
    assertEquals("above", evaluate(web, "given.fromAbove()"))
    assertEquals("undefined", evaluate(web, "typeof given.onlyOnTheInterface"))
    val offered = evaluate(web, "Object.keys(given).sort().join()").split(",") - "missing"  // a device may list it
    assertEquals(listOf("besideAPrivateOne", "fails", "fromAbove", "hello", "inherited", "keep", "version"), offered)
    assertEquals("the interface's", evaluate(web, "given.besideAPrivateOne()"))
    assertEquals("an error", evaluate(web, "(() => { try { return given.fails() } catch (e) { return 'an error' } })()"))
  }

  private class TakesALateClass {
    @JavascriptInterface fun always() = "here"
    @JavascriptInterface fun late(late: Late?) = "called with $late"
  }

  /** The file with the class comes onto the app's path once a page has had the object, as a dynamic feature does (SplitCompat). */
  @Test fun aMethodWhoseClassComesLaterIsThereThen() {
    fun field(of: Any, name: String) = generateSequence<Class<*>>(of.javaClass) { it.superclass }
      .firstNotNullOf { c -> c.declaredFields.firstOrNull { it.name == name } }.apply { isAccessible = true }
    val target = InstrumentationRegistry.getInstrumentation().targetContext
    val apk = java.io.File(target.codeCacheDir, "late.apk").apply { delete() }
    InstrumentationRegistry.getInstrumentation().context.assets.open("plugin.apk").use { from -> apk.outputStream().use { from.copyTo(it) } }
    apk.setReadOnly()
    val given = TakesALateClass()
    fun offered(): String {
      val web = web { text("<title>page</title>") }
      onMain { web.addJavascriptInterface(given, "given") }
      loads(web, "$HOST/")
      return evaluate(web, "Object.keys(given).sort().join() + ' ' + (given.late ? given.late(null) : 'none')")
    }
    assertTrue(offered().startsWith("always"))  // the interpreter, and maybe a device, lists the other already
    val path = field(target.classLoader, "pathList").get(target.classLoader)!!
    val feature = dalvik.system.DexClassLoader(apk.path, null, null, String::class.java.classLoader)
    val theirs = field(feature, "pathList").get(feature)!!
    val elements = field(path, "dexElements")
    val before = elements.get(path) as Array<*>
    val more = elements.get(theirs) as Array<*>
    val both = java.lang.reflect.Array.newInstance(before.javaClass.componentType!!, before.size + more.size)
    (before.toList() + more).forEachIndexed { i, e -> java.lang.reflect.Array.set(both, i, e) }
    elements.set(path, both)
    try {
      assertEquals("always,late called with null", offered())
    } finally {
      elements.set(path, before)
    }
  }

  @Test fun anAnswerWithNothingInItIsAnError() {
    val web = web { request ->
      when (request.url.path) {
        "/" -> text("<title>page</title><img src=/gone.png><img src=/refused.png>")
        "/gone.png" -> WebResourceResponse(null, null, null)
        "/refused.png" -> text("no", "text/plain", 403, "Forbidden")
        else -> WebResourceResponse(null, null, null)
      }
    }
    loads(web, "$HOST/")
    waitFor("both") { heard.any { it.startsWith("error") } && heard.any { it.startsWith("http $HOST/refused.png") } }
    assertEquals(listOf("error $HOST/gone.png -1 There was a network error. part"), heard.filter { it.startsWith("error") && !it.contains("favicon") })
    assertTrue("$heard", heard.contains("http $HOST/refused.png 403 part"))
    assertEquals("404", later(web, "fetch('/other').then(r => r.status)"))
    heard.clear()
    onMain { web.loadUrl("$HOST/nothing") }  // no onPageFinished is heard of this one on a device
    waitFor("the page's") { heard.contains("http $HOST/nothing 404 main") }
    assertTrue("$heard", heard.contains("error $HOST/nothing -1 There was a network error. main"))
  }

  /** What it leaves alone goes to the server, which these have none of. */
  @Test fun whatIsLeftAloneFailsOnce() {
    val web = web { request -> if (request.url.path == "/") text("<title>page</title><p>page") else null }
    loads(web, "$HOST/")
    assertEquals("failed TypeError", later(web, "fetch('/left')"))
    waitFor("the error") { heard.any { it.startsWith("error $HOST/left") } }
    assertEquals("$heard", 1, heard.count { it == "resource $HOST/left" })
    assertEquals("asked once", 1, of("/left").size)
    loads(web, "$HOST/none")
    assertEquals("$heard", 1, heard.count { it.startsWith("error $HOST/none") && it.endsWith("main") })
    assertEquals("asked once", 1, of("/none").size)
    assertTrue("$heard", heard.indexOf("resource $HOST/none") < heard.indexOf("started $HOST/none"))
    loads(web, "$HOST/")
    assertEquals("page", evaluate(web, "document.body.textContent"))
  }

  /** Requests wait each for its own answer, off the main thread, which the app may use meanwhile, as may the cookies. */
  @Test fun oneSlowAnswerHoldsUpNoOther() {
    val go = CountDownLatch(1)
    val cookies = AtomicReference<String>()
    val web = web { request ->
      when (request.url.path) {
        "/" -> text("<title>page</title><p>page")
        "/slow" -> {
          cookies.set(CookieManager.getInstance().getCookie(HOST) ?: "none")
          text("slow ${go.await(10, TimeUnit.SECONDS)}", "text/plain")
        }
        else -> text("fast", "text/plain")
      }
    }
    CookieManager.getInstance().setCookie(HOST, "c=1")
    loads(web, "$HOST/")
    evaluate(web, "window.slow = ''; fetch('/slow').then(r => r.text()).then(t => slow = t); 0")
    waitFor("the slow one") { cookies.get() != null }
    assertEquals("fast", later(web, "fetch('/fast').then(r => r.text())"))
    assertEquals("c=1", cookies.get())
    assertEquals("", evaluate(web, "slow"))
    go.countDown()
    waitFor("it") { evaluate(web, "slow") == "slow true" }
  }

  /** An answer reaches the page as it is made, and one the page gives up is closed. */
  @Test fun anAnswerCanBeAStream() {
    val more = CountDownLatch(1)
    val closed = AtomicBoolean()
    val endless = AtomicBoolean()
    val web = web { request ->
      when (request.url.path) {
        "/" -> text("<title>page</title><p>page")
        "/stream" -> WebResourceResponse("text/plain", "utf-8", object : InputStream() {
          private var at = 0
          override fun read() = throw AssertionError("one by one")
          override fun read(b: ByteArray, off: Int, len: Int): Int {
            if (at == 1) more.await(10, TimeUnit.SECONDS)
            if (at == 2) return -1
            val n = minOf(len, 4096)  // a device looks at the beginning before the page has any of it
            b.fill(('a' + at++).code.toByte(), off, off + n)
            return n
          }
          override fun close() { closed.set(true) }
        })
        else -> WebResourceResponse("text/plain", "utf-8", object : InputStream() {
          override fun read() = 'x'.code
          override fun close() { endless.set(true) }
        })
      }
    }
    loads(web, "$HOST/")
    evaluate(web, "window.got = ''; fetch('/stream').then(async r => { const s = r.body.getReader(); for (;;) { const {done, value} = await s.read(); if (done) break; got += new TextDecoder().decode(value).replace(/(.)\\1+/g, '$1') } got += '.' }); 0")
    waitFor("the first piece") { evaluate(web, "got") == "a" }
    assertEquals(false, closed.get())
    more.countDown()
    waitFor("the rest") { evaluate(web, "got") == "ab." && closed.get() }
    evaluate(web, "var c = new AbortController(); fetch('/endless', {signal: c.signal}).catch(() => {}); setTimeout(() => c.abort(), 200); 0")
    waitFor("its end") { endless.get() }
  }

  /** Two views with a page of the same address: each asks its own app code, also for what a frame and a worker want. */
  @Test fun eachViewAsksItsOwnClient() {
    val profiles = WebViewFeature.isFeatureSupported(WebViewFeature.MULTI_PROFILE)
    val preflights = CopyOnWriteArrayList<String>()
    fun client(name: String): (WebResourceRequest) -> WebResourceResponse? = { request ->
      when (request.url.path) {
        "/" -> text("<title>$name</title><iframe src='$OTHER/frame'></iframe>")
        "/frame" -> text("<script>fetch('/who').then(r => r.text()).then(t => parent.postMessage(t, '*'))</script>")
        "/worker.js" -> text("fetch('/who').then(r => r.text()).then(t => postMessage(t))", "text/javascript")
        "/who" -> {
          if (request.method == "OPTIONS") preflights += name
          val allowed = if (profiles) "x-ask-$name" else "x-ask"
          text(name, "text/plain", headers = mapOf("Access-Control-Allow-Origin" to "*", "Access-Control-Allow-Headers" to allowed))
        }
        else -> null
      }
    }
    val one = web(client("one"))
    val two = web(client("two"))
    onMain {
      if (profiles) WebViewCompat.setProfile(two, "two")
      one.loadUrl("$HOST/")
      two.loadUrl("$HOST/")
    }
    waitFor("both") { heard.count { it == "finished $HOST/" } == 2 }
    for ((web, name) in listOf(one to "one", two to "two")) {
      assertEquals(name, evaluate(web, "document.title"))
      assertEquals(name, later(web, "fetch('/who').then(r => r.text())"))
      assertEquals(name, later(web, "new Promise(k => { onmessage = e => k(e.data); document.querySelector('iframe').src += '?again' })"))
      assertEquals(name, later(web, "new Promise(k => { const w = new Worker('/worker.js'); w.onmessage = e => k(e.data) })"))
      val header = if (profiles) "X-Ask-$name" else "X-Ask"
      assertEquals(name, later(web, "fetch('$OTHER/who', {headers: {'$header': '1'}}).then(r => r.text())"))
    }
    if (profiles) assertEquals(listOf("one", "two"), preflights.toList())
    assertTrue("a question before one to another site", requests.any { it.method == "OPTIONS" && it.url.toString() == "$OTHER/who" })
  }

  /** The page has the origin of its address, and what the app answers is as another site's is without the header that allows it. */
  @Test fun anotherSitesAnswerNeedsItsWord() {
    val web = web { request ->
      when (request.url.path) {
        "/" -> text("<title>page</title>")
        "/open" -> text("open", "text/plain", headers = mapOf("Access-Control-Allow-Origin" to HOST))
        "/closed" -> text("closed", "text/plain")
        else -> null
      }
    }
    loads(web, "$HOST/")
    assertEquals("open", later(web, "fetch('$OTHER/open').then(r => r.text())"))
    assertEquals("failed TypeError", later(web, "fetch('$OTHER/closed').then(r => r.text())"))
  }

  /** The body is not the app's to see, but it does not get in the way of what comes next. */
  @Test fun whatIsPostedCanBeAnswered() {
    val web = web { request -> text(if (request.url.path == "/") "<title>page</title>" else request.method, "text/html") }
    loads(web, "$HOST/")
    for (i in 1..3) assertEquals("POST", later(web, "fetch('/post$i', {method: 'POST', body: 'x'.repeat(300000)}).then(r => r.text())"))
    assertEquals("PUT", later(web, "fetch('/put', {method: 'PUT', body: new Blob(['abc'])}).then(r => r.text())"))
    loads(web, "$HOST/form") { it.postUrl("$HOST/form", "a=b".toByteArray()) }
    assertEquals("POST", evaluate(web, "document.body.textContent"))
    assertEquals("POST", of("/form").single().method)
  }

  @Test fun aVideoIsTheAppsToo() {
    val clip = context.contentResolver.openInputStream(android.net.Uri.parse("content://${context.packageName}.shared/clip.mp4"))!!.use { it.readBytes() }
    val web = web { request ->
      if (request.url.path == "/clip.mp4") WebResourceResponse("video/mp4", null, java.io.BufferedInputStream(ByteArrayInputStream(clip))) else text("<title>page</title><video id=v muted src=/clip.mp4></video>")
    }
    loads(web, "$HOST/")
    waitFor("the video") { evaluate(web, "var v = document.getElementById('v'); v.readyState > 0 || v.error != null") == "true" }
    assertEquals("true", evaluate(web, "v.videoWidth > 0"))
    if (System.getProperty("java.vm.name") == "Dalvik") return  // a device's player cannot go to a place in such an answer; the Mac's plays nothing it cannot have in parts
    assertEquals("true", later(web, "new Promise(k => { v.onseeked = () => k(v.currentTime > 0); v.currentTime = v.duration / 2 })"))
    assertTrue("in parts", of("/clip.mp4").size > 1)
  }

  /** As on a device: the app gives all of it, and the page has what is there from where its part begins, whatever end it named. */
  @Test fun aPartOfAnAnswer() {
    val web = web { request -> if (request.url.path == "/ten") text("0123456789", "text/plain") else text("<title>page</title>") }
    loads(web, "$HOST/")
    assertEquals("200 3456789", later(web, "fetch('/ten', {headers: {Range: 'bytes=3-5'}}).then(async r => r.status + ' ' + await r.text())"))
    assertEquals("200 89", later(web, "fetch('/ten', {headers: {Range: 'bytes=8-'}}).then(async r => r.status + ' ' + await r.text())"))
    assertEquals("bytes=8-", of("/ten").last().requestHeaders.entries.single { it.key.equals("Range", true) }.value)
  }

  /** Whatever the app says of the part: Capacitor's 206 has the whole file, and one that is cut already is too short. */
  @Test fun aPartTheAppSaysItself() {
    fun ranged(size: Int, request: WebResourceRequest, type: String, stream: (from: Int, to: Int) -> InputStream): WebResourceResponse {
      val (from, end) = Regex("bytes=(\\d+)-(\\d*)").find(request.requestHeaders.entries.single { it.key.equals("Range", true) }.value)!!.destructured
      val to = end.toIntOrNull() ?: (size - 1)
      return WebResourceResponse(type, null, 206, "Partial Content", mapOf("Accept-Ranges" to "bytes", "Content-Range" to "bytes $from-$to/$size"), stream(from.toInt(), to))
    }
    val clip = context.contentResolver.openInputStream(android.net.Uri.parse("content://${context.packageName}.shared/clip.mp4"))!!.use { it.readBytes() }
    val ten = "0123456789".toByteArray()
    // More than is read ahead to know a length: the clip and a box of nothing, from a stream that does not say how long it is.
    val nothing = 70 shl 20
    val box = java.nio.ByteBuffer.allocate(8).putInt(nothing).put("free".toByteArray()).array()
    val zeros = object : InputStream() {
      override fun read() = 0
      override fun read(b: ByteArray, off: Int, len: Int) = len.also { b.fill(0, off, off + len) }
    }
    fun long() = java.io.SequenceInputStream(ByteArrayInputStream(clip + box), object : java.io.FilterInputStream(zeros) {
      var left = nothing - 8
      override fun read() = if (left > 0) 0.also { left-- } else -1
      override fun read(b: ByteArray, off: Int, len: Int) = if (left == 0) -1 else super.read(b, off, minOf(len, left)).also { left -= it }
    })
    fun unsaid(bytes: ByteArray) = java.io.BufferedInputStream(ByteArrayInputStream(bytes))
    fun pipe(bytes: ByteArray): InputStream {
      val (read, write) = android.os.ParcelFileDescriptor.createPipe()
      kotlin.concurrent.thread {
        Thread.sleep(50)  // nothing is available at first
        runCatching { android.os.ParcelFileDescriptor.AutoCloseOutputStream(write).use { it.write(bytes) } }
      }
      return android.os.ParcelFileDescriptor.AutoCloseInputStream(read)
    }
    val web = web { request ->
      when (request.url.path) {
        "/ten" -> ranged(10, request, "text/plain") { _, _ -> ByteArrayInputStream(ten) }
        "/cut" -> ranged(10, request, "text/plain") { from, to -> ByteArrayInputStream(ten.copyOfRange(from, to + 1)) }
        "/ten-unsaid" -> ranged(10, request, "text/plain") { _, _ -> unsaid(ten) }
        "/cut-unsaid" -> ranged(10, request, "text/plain") { from, to -> unsaid(ten.copyOfRange(from, to + 1)) }
        "/skipped" -> ranged(10, request, "text/plain") { from, _ -> ByteArrayInputStream(ten.copyOfRange(from, 10)) }
        "/skipped-unsaid" -> ranged(10, request, "text/plain") { from, _ -> unsaid(ten.copyOfRange(from, 10)) }
        "/whole.mp4" -> ranged(clip.size, request, "video/mp4") { _, _ -> ByteArrayInputStream(clip) }
        "/unsaid.mp4" -> ranged(clip.size, request, "video/mp4") { _, _ -> unsaid(clip) }
        "/pipe.mp4" -> ranged(clip.size, request, "video/mp4") { _, _ -> pipe(clip) }
        "/long.mp4" -> ranged(clip.size + nothing, request, "video/mp4") { _, _ -> long() }
        "/cut.mp4" -> ranged(clip.size, request, "video/mp4") { from, to -> ByteArrayInputStream(clip.copyOfRange(from, to + 1)) }
        "/cut-unsaid.mp4" -> ranged(clip.size, request, "video/mp4") { from, to -> unsaid(clip.copyOfRange(from, to + 1)) }
        "/skipped.mp4" -> ranged(clip.size, request, "video/mp4") { from, _ -> ByteArrayInputStream(clip.copyOfRange(from, clip.size)) }
        else -> text("<title>page</title>")
      }
    }
    loads(web, "$HOST/")
    fun part(path: String, range: String) = later(web, "fetch('$path', {headers: {Range: '$range'}}).then(async r => r.status + ' ' + r.headers.get('Content-Range') + ' ' + await r.text())")
    assertEquals("206 bytes 3-5/10 3456789", part("/ten", "bytes=3-5"))
    assertEquals("206 bytes 8-9/10 89", part("/ten", "bytes=8-"))
    assertEquals("failed TypeError", part("/cut", "bytes=3-5"))
    assertEquals("206 bytes 0-3/10 0123", part("/cut", "bytes=0-3"))
    // The Mac's player asks for later parts as well, and marks what it asks. A clip this short it may have in one.
    if (android.os.Build.FINGERPRINT == "robolectric") for (path in listOf("/ten", "/ten-unsaid", "/cut", "/cut-unsaid", "/skipped", "/skipped-unsaid")) {
      fun player(range: String) = later(web, "fetch('$path', {headers: {Range: '$range', 'X-Playback-Session-Id': '1'}}).then(async r => r.status + ' ' + r.headers.get('Content-Range') + ' ' + await r.text())")
      assertEquals(path, "206 bytes 0-1/10 01", player("bytes=0-1"))
      assertEquals(path, "206 bytes 3-5/10 345", player("bytes=3-5"))
      assertEquals(path, "206 bytes 7-9/10 789", player("bytes=7-"))
    }
    for (path in listOf("/whole.mp4", "/unsaid.mp4", "/pipe.mp4", "/long.mp4", "/cut.mp4", "/cut-unsaid.mp4", "/skipped.mp4")) {
      val video = "const v = document.createElement('video'); v.muted = true; v.preload = 'auto'; v.onerror = () => k('error'); v.onseeked = () => { const w = v.videoWidth; v.removeAttribute('src'); v.load(); v.remove(); k('there ' + w) }; " +
        "v.onloadeddata = () => { v.currentTime = v.duration / 2 }; v.src = '$path'; document.body.append(v)"  // one at a time: a device's decoders run out
      assertEquals(path, "there 640", later(web, "new Promise(k => { $video })"))
    }
  }

  /** The older method, whose view the newer one calls by itself. */
  @Suppress("DEPRECATION", "OVERRIDE_DEPRECATION")
  @Test fun theOlderMethodIsAskedToo() {
    val web = web(object : WebViewClient() {
      override fun shouldInterceptRequest(view: WebView, url: String) = text("<title>$url</title>")
      override fun onPageFinished(view: WebView, url: String) { heard += "finished $url" }
    })
    loads(web, "$HOST/old")
    assertEquals("$HOST/old", evaluate(web, "document.title"))
  }

  /** The app sets its client once the page is there, and answers from then on. */
  @Test fun aClientThatComesLaterIsAsked() {
    val web = web(object : WebViewClient() {
      override fun onPageFinished(view: WebView, url: String) { heard += "finished $url" }
    })
    loads(web, "$HOST/") { it.loadDataWithBaseURL("$HOST/", "<title>text</title>", "text/html", "utf-8", null) }
    onMain { web.webViewClient = Client { text("late", "text/plain") } }
    loads(web, "$HOST/later")
    assertEquals("late", evaluate(web, "document.body.textContent"))
    loads(web, "$HOST/") { it.loadDataWithBaseURL("$HOST/", "<title>text</title><script src=/part.js></script>", "text/html", "utf-8", "$HOST/") }
    assertEquals(1, of("/part.js").size)
  }

  /** Also about what the page there wants from then on. */
  @Test fun thePageThereIsAskedAboutToo() {
    val web = web(object : WebViewClient() {
      override fun onPageFinished(view: WebView, url: String) { heard += "finished $url" }
    })
    loads(web, "$HOST/") { it.loadDataWithBaseURL("$HOST/", "<title>text</title><a id=a href=/next>next</a>", "text/html", "utf-8", null) }
    onMain { web.webViewClient = Client { text(it.url.path!!, "text/plain") } }
    assertEquals("/data", later(web, "fetch('/data').then(r => r.text())"))
    evaluate(web, "document.getElementById('a').click()")
    waitFor("the link") { heard.contains("finished $HOST/next") }
    assertEquals("/next", evaluate(web, "document.body.textContent"))
  }

  /** A page that names nothing, whose link the app answers. */
  @Test fun aTextsLinkIsAskedAbout() {
    val web = web { request -> request.url.path?.let { text(it, "text/plain") } }  // a device asks about the text itself too, as data:
    loads(web, "about:blank") { it.loadDataWithBaseURL(null, "<title>text</title><p id=p>x</p>", "text/html", "utf-8", null) }
    evaluate(web, "var a = document.createElement('a'); a.href = 'https:' + '//appassets.androidplatform.net/next'; document.body.append(a); a.click()")
    waitFor("the link") { heard.contains("finished $HOST/next") }
    assertEquals("/next", evaluate(web, "document.body.textContent"))
  }

  /** file: is asked about first, the app's own assets only where there is none. */
  @Test fun filesAreAskedAbout() {
    val there = File(context.filesDir, "asked.html").apply { writeText("<title>file</title>") }
    val web = web { request ->
      when {
        request.url.path!!.endsWith("/mine.html") -> text("<title>mine</title><script src='file:///android_asset/web/gone.js'></script>")
        request.url.path!!.endsWith("/gone.js") -> text("window.ran = 'ran'", "text/javascript")
        else -> null
      }
    }
    onMain { web.settings.allowFileAccess = false }
    loads(web, "file:///nowhere/mine.html")
    assertEquals("not where the app may show no files", emptyList<WebResourceRequest>(), requests.toList())
    assertTrue("$heard", heard.contains("error file:///nowhere/mine.html -1 net::ERR_ACCESS_DENIED main"))
    loads(web, "file:///android_asset/web/mine.html")
    assertEquals("but about an asset that is missing", "mine ran", evaluate(web, "document.title + ' ' + ran"))
    onMain { web.settings.allowFileAccess = true }
    loads(web, "file:///nowhere/mine.html")
    assertEquals("mine ran", evaluate(web, "document.title + ' ' + ran"))
    loads(web, "file:///android_asset/web/next.html")
    assertEquals("not about an asset that is there", emptyList<WebResourceRequest>(), requests.toList())
    loads(web, "file://${there.path}")
    assertEquals("file", evaluate(web, "document.title"))
    assertEquals("$heard", 1, heard.count { it == "resource file://${there.path}" })
    assertEquals(1, requests.size)
  }

  /** Only with `-e webviewThrows true`, in a run of its own, where it fails with that exception: on a device the app does not outlive it. */
  @Test fun whatItThrowsIsTheAppsCrash() {
    assumeTrue("no -e webviewThrows true", InstrumentationRegistry.getArguments().getString("webviewThrows") == "true")
    val web = web { throw IllegalStateException("thrown by shouldInterceptRequest") }
    onMain { web.loadUrl("$HOST/") }
    Thread.sleep(10_000)
  }

  private companion object {
    const val HOST = "https://appassets.androidplatform.net"
    const val OTHER = "https://assets.invalid"
    val GIF = android.util.Base64.decode("R0lGODlhAQABAPAAAP8AAAAAACwAAAAAAQABAAACAkQBADs=", 0)
  }
}

package dev.apksim.composeapp

import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.os.Looper
import android.webkit.WebResourceError
import android.webkit.WebResourceRequest
import android.webkit.WebResourceResponse
import android.webkit.WebView
import android.webkit.WebViewClient
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import androidx.webkit.WebViewCompat
import androidx.webkit.WebViewFeature
import java.io.ByteArrayInputStream
import java.io.ByteArrayOutputStream
import java.net.InetAddress
import java.net.ServerSocket
import java.net.Socket
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.atomic.AtomicReference
import java.util.zip.GZIPOutputStream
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
 * An app's own pages at https://localhost and http://localhost, as Capacitor and Cordova have them (issue 916): no server is there, the app
 * answers. What it leaves goes to a server of this test's. Only with `-e webview true`; needs the INTERNET permission, and not --no-network.
 */
@RunWith(AndroidJUnit4::class)
class WebViewLocalhostTest {
  private val instrumentation = InstrumentationRegistry.getInstrumentation()
  private val context = instrumentation.targetContext
  private val views = ArrayList<WebView>()
  private val heard = CopyOnWriteArrayList<String>()
  private val requests = CopyOnWriteArrayList<WebResourceRequest>()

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

  private open inner class Client(val answer: (WebResourceRequest) -> WebResourceResponse?) : WebViewClient() {
    override fun shouldOverrideUrlLoading(view: WebView, request: WebResourceRequest): Boolean {
      heard += "to ${request.url} ${request.isRedirect}"
      return request.url.scheme == "app"
    }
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
    }
  }

  private fun web(client: WebViewClient): WebView = onMain {
    WebView(context).also { web ->
      views += web
      web.settings.javaScriptEnabled = true
      web.settings.domStorageEnabled = true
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

  private val servers = ArrayList<ServerSocket>()

  @After fun close() = servers.forEach { it.close() }

  private class Asked(val method: String, val path: String, val headers: Map<String, String>, val body: ByteArray)

  /** A server on this machine: `answer` gives all it says. CORS is answered here. */
  private fun server(asked: MutableList<Asked>, answer: (Asked, Socket) -> ByteArray?): String {
    val socket = ServerSocket(0, 50, InetAddress.getByName("127.0.0.1")).also { servers += it }
    kotlin.concurrent.thread(isDaemon = true) {
      while (true) {
        val s = try { socket.accept() } catch (e: java.io.IOException) { break }
        kotlin.concurrent.thread(isDaemon = true) {
          runCatching {
            s.use {
              val input = s.getInputStream().buffered()
              fun line(): String { val b = StringBuilder(); while (true) { val c = input.read(); if (c < 0 || c == 10) return b.toString().trimEnd('\r'); b.append(c.toChar()) } }
              val first = line().split(" ")
              if (first.size < 3) return@runCatching
              val headers = java.util.TreeMap<String, String>(String.CASE_INSENSITIVE_ORDER)
              while (true) { val l = line(); if (l.isEmpty()) break; headers[l.substringBefore(":")] = l.substringAfter(":").trim() }
              val body = ByteArray(headers["Content-Length"]?.toInt() ?: 0).also { java.io.DataInputStream(input).readFully(it) }
              val a = Asked(first[0], first[1], headers, body)
              if (a.method == "OPTIONS") {
                s.getOutputStream().write(reply("", "200 OK", "Access-Control-Allow-Headers: *, Authorization, Content-Type", "Access-Control-Allow-Methods: *"))
              } else {
                if (a.path != "/favicon.ico") asked += a
                answer(a, s)?.let { s.getOutputStream().write(it) }
              }
              s.getOutputStream().flush()
            }
          }
        }
      }
    }
    return "http://127.0.0.1:${socket.localPort}"
  }

  private fun reply(body: String, status: String = "200 OK", vararg headers: String) = reply(body.toByteArray(), status, *headers)

  private fun reply(body: ByteArray, status: String, vararg headers: String) =
    ("HTTP/1.1 $status\r\nContent-Length: ${body.size}\r\nConnection: close\r\nAccess-Control-Allow-Origin: *\r\nAccess-Control-Expose-Headers: *\r\n" +
      headers.joinToString("") { "$it\r\n" } + (if (headers.any { it.startsWith("Content-Type") }) "" else "Content-Type: text/html\r\n") + "\r\n").toByteArray() + body

  /** The Mac may have a program there, which has no page either. */
  private fun nothingListens(at: String) = listOf("127.0.0.1", "::1").none { runCatching { Socket(it, if (at.startsWith("https")) 443 else 80).close() }.isSuccess }

  private fun paths() = requests.map { "${it.method} ${it.url.path}" }.filter { it != "GET /favicon.ico" }

  @Test fun aPageAndItsPartsAreTheApps() {
    val web = web { request ->
      when (request.url.path) {
        "/" -> text("""<title>home</title><link rel=stylesheet href=/style.css><script type=module>import {n} from './mod.js'; window.mod = n</script>
          <iframe src=/frame></iframe><script>window.w = new Promise(k => { const w = new Worker('/worker.js'); w.onmessage = e => k(e.data) });
          window.f = new Promise(k => onmessage = e => k(e.data))</script><p id=p>page""")
        "/style.css" -> text("#p{color:rgb(1,2,3)}", "text/css")
        "/mod.js" -> text("export const n = 7 + ' ' + import.meta.url", "text/javascript")
        "/worker.js" -> text("fetch('/data.json').then(r => r.json()).then(d => postMessage(self.origin + ' ' + d.n))", "text/javascript")
        "/frame" -> text("<script>parent.postMessage(origin + ' ' + document.referrer, '*')</script>")
        "/data.json" -> text("""{"n": 1}""", "application/json", headers = mapOf("X-Mine" to "yes"))
        "/late" -> text("<title>late</title>")
        else -> text("", status = 404, reason = "Not Found")
      }
    }
    // The localhost scheme handler builds its own requests. They must carry this view's profile too.
    if (WebViewFeature.isFeatureSupported(WebViewFeature.MULTI_PROFILE)) onMain { WebViewCompat.setProfile(web, "local") }
    for (scheme in listOf("https", "http")) {
      val at = "$scheme://localhost"
      loads(web, "$at/")
      assertEquals("$at true true", evaluate(web, "origin + ' ' + isSecureContext + ' ' + !!crypto.subtle"))
      assertEquals("rgb(1, 2, 3)", evaluate(web, "getComputedStyle(p).color"))
      assertEquals("7 $at/mod.js", evaluate(web, "window.mod"))
      assertEquals("$at 1", later(web, "w"))
      assertEquals("$at $at/", later(web, "f"))
      assertEquals("200 yes $at/data.json?q=1 1", later(web, "fetch('/data.json?q=1', {headers: {'X-Asks': 'a'}}).then(async r => r.status + ' ' + r.headers.get('X-Mine') + ' ' + r.url + ' ' + (await r.json()).n)"))
      assertEquals("a", requests.single { it.url.query == "q=1" }.requestHeaders.entries.single { it.key.equals("X-Asks", true) }.value)
      assertEquals("true", evaluate(web, "localStorage.setItem('k', '$scheme'); localStorage.getItem('k') === '$scheme'"))
      assertEquals("1", evaluate(web, "(() => { const x = new XMLHttpRequest(); x.open('GET', '/data.json', false); x.send(); return JSON.parse(x.responseText).n })()"))
      val main = requests.first()
      assertEquals("$at/ true GET", "${main.url} ${main.isForMainFrame} ${main.method}")
      assertTrue("${requests.map { it.isForMainFrame }}", requests.drop(1).none { it.isForMainFrame })
      assertEquals(listOf("started $at/", "finished $at/"), heard.filter { it.startsWith("started") || it.startsWith("finished") })
      assertTrue("$heard", heard.none { it.startsWith("resource") && !it.endsWith("favicon.ico") })
    }
  }

  @Test fun backAndForward() {
    val web = web { request -> text("<title>${request.url.path}</title>") }
    onMain { web.loadDataWithBaseURL(null, "<title>text</title>", "text/html", "utf-8", null) }
    waitFor("the text") { heard.any { it.startsWith("finished") } }
    loads(web, "https://localhost/one")
    loads(web, "https://localhost/two")
    loads(web, "https://localhost/one") { it.goBack() }
    assertEquals("/one", evaluate(web, "document.title"))
    loads(web, "https://localhost/one") { it.reload() }
    assertEquals(listOf("GET /one"), paths())
    loads(web, "about:blank") { it.goBack() }
    assertEquals("text", evaluate(web, "document.title"))
    loads(web, "https://localhost/one") { it.goForward() }
    assertEquals("/one https://localhost", evaluate(web, "document.title + ' ' + origin"))
    assertEquals("true", onMain { web.canGoForward() }.toString())
  }

  @Test fun whatIsPostedCanBeAnswered() {
    val web = web { request -> text("<title>${request.method} ${request.url.path}</title><form id=f method=post action=/form><input name=a value=b></form>") }
    loads(web, "https://localhost/posted") { it.postUrl("https://localhost/posted", "a=b".toByteArray()) }
    assertEquals("POST /posted", evaluate(web, "document.title"))
    heard.clear()
    evaluate(web, "f.submit()")
    waitFor("the form") { heard.contains("finished https://localhost/form") }
    assertEquals("POST /form", evaluate(web, "document.title"))
  }

  @Test fun aVideoSeeks() {
    val clip = context.contentResolver.openInputStream(android.net.Uri.parse("content://${context.packageName}.shared/clip.mp4"))!!.use { it.readBytes() }
    val web = web { request ->
      if (request.url.path != "/clip.mp4") return@web text("<title>page</title>")
      val (from, end) = Regex("bytes=(\\d+)-(\\d*)").find(request.requestHeaders.entries.single { it.key.equals("Range", true) }.value)!!.destructured
      WebResourceResponse("video/mp4", null, 206, "Partial Content", mapOf("Content-Range" to "bytes $from-${end.ifEmpty { "${clip.size - 1}" }}/${clip.size}"), ByteArrayInputStream(clip))
    }
    for (at in listOf("https://localhost", "http://localhost")) {
      loads(web, "$at/")
      assertEquals("there 640", later(web, "new Promise(k => { const v = document.createElement('video'); v.muted = true; v.preload = 'auto'; v.onerror = () => k('error'); " +
        "v.onseeked = () => k('there ' + v.videoWidth); v.onloadeddata = () => { v.currentTime = v.duration / 2 }; v.src = '/clip.mp4'; document.body.append(v) })"))
    }
  }

  @Test fun whatIsNotThereFails() {
    val web = web { request -> if (request.url.path == "/page") text("<title>page</title>") else if (request.url.path == "/empty") WebResourceResponse("text/html", "utf-8", null) else null }
    for (at in listOf("https://localhost", "http://localhost").filter { nothingListens(it) }) {
      heard.clear()
      onMain { web.loadUrl("$at/none") }
      waitFor("the refusal") { heard.any { it.startsWith("error") } }
      assertTrue("$heard", heard.contains("error $at/none -6 net::ERR_CONNECTION_REFUSED main"))
      assertTrue("$heard", heard.contains("resource $at/none"))
      loads(web, "$at/page")
      assertEquals("failed TypeError", later(web, "fetch('/none')"))
      assertEquals("404", later(web, "fetch('/empty').then(r => r.status)"))
      waitFor("the errors") { heard.contains("http $at/empty 404 part") }
      assertTrue("$heard", heard.contains("error $at/empty -1 There was a network error. part"))
      assertTrue("$heard", heard.contains("error $at/none -6 net::ERR_CONNECTION_REFUSED part"))
    }
  }

  /** What the app leaves reaches its server as from any browser: whole, and led on without what was for the first alone. */
  @Test fun aServerIsAskedForTheRest() {
    val asked = CopyOnWriteArrayList<Asked>()
    val other = server(asked) { a, _ -> reply("other ${a.method}") }
    val zipped = ByteArrayOutputStream().also { GZIPOutputStream(it).use { z -> z.write("zipped".toByteArray()) } }.toByteArray()
    val server = server(asked) { a, _ ->
      when (a.path) {
        "/zipped" -> reply(zipped, "200 OK", "Content-Encoding: gzip", "Content-Type: text/plain")
        "/chunks" -> "HTTP/1.1 200 OK\r\nAccess-Control-Allow-Origin: *\r\nTransfer-Encoding: chunked\r\nContent-Type: text/plain\r\n\r\n3\r\nabc\r\n2;x=y\r\nde\r\n0\r\n\r\n".toByteArray()
        "/cut" -> "HTTP/1.1 200 OK\r\nAccess-Control-Allow-Origin: *\r\nContent-Length: 10\r\nContent-Type: text/plain\r\n\r\nabc".toByteArray()
        "/away" -> reply("", "302 Found", "Location: $other/there")
        "/again" -> reply("", "307 Temporary Redirect", "Location: /there")
        "/query" -> reply("", "302 Found", "Location: /there?q={1}|2")
        "/round" -> reply("", "302 Found", "Location: /round")
        "/gone" -> reply("no", "404 Not Found")
        else -> reply("${a.method} ${String(a.body)}")
      }
    }
    val web = web { request -> if (request.url.host == "localhost") text("<title>page</title>") else null }
    loads(web, "http://localhost/")
    fun got(path: String, init: String = "{}") = later(web, "fetch('$server$path', $init).then(async r => r.status + ' ' + r.redirected + ' ' + await r.text())")
    assertEquals("200 false zipped", got("/zipped"))
    assertTrue(asked.last().headers.toString(), asked.last().headers["Accept-Encoding"]!!.contains("gzip"))
    val language = java.util.Locale.getDefault().toLanguageTag()
    assertTrue(asked.last().headers.toString(), asked.last().headers["Accept-Language"]!!.startsWith(language))
    assertEquals("http://localhost", asked.last().headers["Origin"])
    assertEquals("200 false abcde", got("/chunks"))
    assertEquals("failed TypeError", got("/cut"))
    assertEquals("404 false no", got("/gone"))
    waitFor("the error") { heard.contains("http $server/gone 404 part") }
    assertEquals("200 false POST text", got("/", "{method: 'POST', body: 'text'}"))
    assertEquals("200 false POST ", got("/", "{method: 'POST', headers: {'Content-Type': 'application/json'}}"))
    assertEquals("200 true POST kept", got("/again", "{method: 'POST', body: 'kept'}"))
    assertEquals("200 true GET ", got("/query"))
    assertEquals("/there?q={1}|2", asked.last().path)
    assertEquals("200 true other GET", got("/away", "{method: 'POST', body: 'a', headers: {Authorization: 'Bearer x', 'Content-Type': 'text/plain', 'X-Mine': '1'}}"))
    val led = asked.last().headers
    assertEquals("null 1", "${led["Authorization"]} ${led["X-Mine"]}")
    assertEquals("failed TypeError", got("/round"))
    assertTrue("$heard", heard.contains("resource $server/zipped"))
  }

  @Test fun filesAreSentWhole() {
    val asked = CopyOnWriteArrayList<Asked>()
    val server = server(asked) { a, _ -> reply("${a.headers["Content-Type"]?.substringBefore(";")} ${String(a.body).replace(Regex("(?s)--.*?boundary\\S*|[\r\n]+", RegexOption.IGNORE_CASE), "|")}") }
    val web = web { request -> if (request.url.host == "localhost") text("<title>page</title>") else null }
    loads(web, "http://localhost/")
    val blob = "new Blob(['in a blob'], {type: 'text/plain'})"
    val form = "(() => { const f = new FormData(); f.append('a', 'b'); f.append('file', new File(['in a file'], 'n.txt', {type: 'text/x-mine'})); return f })()"
    fun text(promise: String) = later(web, "$promise.then(r => r.text())")
    assertEquals("text/plain in a blob", text("fetch('$server/', {method: 'POST', body: $blob})"))
    assertEquals("text/plain in a blob", text("fetch(new Request('$server/', {method: 'POST', body: $blob}))"))
    fun xhr(body: String) = later(web, "new Promise(k => { const x = new XMLHttpRequest(); x.open('POST', '$server/'); x.onload = () => k(x.responseText); x.onerror = () => k('error'); x.send($body) })")
    assertEquals("text/plain in a blob", xhr(blob))
    for (sent in listOf(text("fetch('$server/', {method: 'POST', body: $form})"), xhr(form))) {
      assertTrue(sent, sent.startsWith("multipart/form-data ") && sent.contains("in a file") && sent.contains("name=\\\"a\\\"") && sent.contains("text/x-mine"))
    }
    assertEquals("true", evaluate(web, "navigator.sendBeacon('$server/beacon', $blob)"))
    waitFor("the beacon") { asked.any { it.path == "/beacon" } }
    assertEquals("in a blob", String(asked.single { it.path == "/beacon" }.body))
  }

  /** As a sign-in goes: to another site, which leads to a link of the app's own. Or back here, but the app is not asked about where a server leads. */
  @Test fun aPageGoesElsewhereAndIsLedBack() {
    val asked = CopyOnWriteArrayList<Asked>()
    val other = server(asked) { _, _ -> reply("<title>other</title>") }
    val server = server(asked) { a, _ ->
      when (a.path) {
        "/back" -> reply("", "302 Found", "Location: http://localhost/signed-in")
        "/other" -> reply("", "302 Found", "Location: $other/there#section")
        "/app" -> reply("", "302 Found", "Location: app://done")
        else -> reply("<title>elsewhere</title><a id=a href=/back>back</a><a id=b href=/app>app</a><a id=c href=/other>other</a>")
      }
    }
    val web = web { request -> if (request.url.host == "localhost") text("<title>${request.url.path}</title><a id=a href='$server/'>go</a>") else null }
    loads(web, "http://localhost/")
    heard.clear()
    evaluate(web, "a.click()")
    waitFor("elsewhere") { heard.contains("finished $server/") }
    assertEquals("elsewhere $server", evaluate(web, "document.title + ' ' + origin"))
    evaluate(web, "b.click()")
    waitFor("the app's link") { heard.contains("to app://done true") }
    assertEquals("elsewhere", evaluate(web, "document.title"))
    heard.clear()
    evaluate(web, "c.click()")
    waitFor("the other") { heard.contains("finished $other/there#section") }
    assertEquals("#section", evaluate(web, "location.hash"))
    assertEquals("other", evaluate(web, "document.title"))
    assertEquals(1, asked.count { it.path == "/there" })
    evaluate(web, "history.back()")
    waitFor("elsewhere again") { evaluate(web, "document.title") == "elsewhere" }
    asked.clear()
    heard.clear()
    evaluate(web, "a.click()")
    waitFor("back") { heard.contains("finished http://localhost/signed-in") }
    assertTrue("$heard", heard.contains("to http://localhost/signed-in true"))
    if (nothingListens("http://localhost")) assertTrue("$heard", heard.contains("error http://localhost/signed-in -6 net::ERR_CONNECTION_REFUSED main"))
    assertTrue("${paths()}", "GET /signed-in" !in paths())
    loads(web, "$other/there#section") { it.loadUrl("$server/other") }
    assertEquals("other", evaluate(web, "document.title"))
    assertEquals(1, asked.count { it.path == "/there" })
    loads(web, "http://localhost/home")
    assertEquals("/home", evaluate(web, "document.title"))
  }

  @Test fun whatNobodyWaitsForEnds() {
    val ended = java.util.concurrent.CountDownLatch(2)
    val server = server(CopyOnWriteArrayList()) { a, socket ->
      val out = socket.getOutputStream()
      out.write("HTTP/1.1 200 OK\r\nAccess-Control-Allow-Origin: *\r\nContent-Type: text/event-stream\r\n".toByteArray())
      val event = "data: first\n\n".toByteArray()
      if (a.path == "/1") {
        out.write("Transfer-Encoding: chunked\r\n\r\n${event.size.toString(16)}\r\n".toByteArray())
        out.write(event)
        out.write("\r\n".toByteArray())
      } else {
        out.write("Content-Encoding: gzip\r\n\r\n".toByteArray())
        GZIPOutputStream(out, true).apply { write(event); flush() }
      }
      socket.getOutputStream().flush()
      runCatching { socket.getInputStream().read() }  // until the page's end is closed
      ended.countDown()
      null
    }
    val web = web { request -> if (request.url.host == "localhost") text("<title>page</title>") else null }
    loads(web, "http://localhost/")
    assertEquals("first", later(web, "new Promise(k => { window.events = new EventSource('$server/1'); events.onmessage = e => k(e.data) })"))
    assertEquals("data: first", later(web, "(() => { window.c = new AbortController(); return fetch('$server/2', {signal: c.signal}).then(async r => new TextDecoder().decode((await r.body.getReader().read()).value).trim()) })()"))
    evaluate(web, "c.abort()")
    loads(web, "http://localhost/next")
    assertTrue("the server still has them", ended.await(10, java.util.concurrent.TimeUnit.SECONDS))
  }

  @Test fun anAppsStreamIsClosedOnce() {
    val closes = java.util.concurrent.atomic.AtomicInteger()
    val web = web { request ->
      if (request.url.path == "/split") return@web WebResourceResponse(null, null,
        java.io.SequenceInputStream("<".byteInputStream(), "html><title>split</title>".byteInputStream()))
      if (request.url.path != "/data") return@web text("<title>page</title>")
      WebResourceResponse("text/plain", "utf-8", object : ByteArrayInputStream("body".toByteArray()) {
        override fun close() { closes.incrementAndGet() }
      })
    }
    loads(web, "http://localhost/")
    assertEquals("body", later(web, "fetch('/data').then(r => r.text())"))
    waitFor("the stream to close") { closes.get() > 0 }
    assertEquals(1, closes.get())
    loads(web, "http://localhost/split")
    assertEquals("split", evaluate(web, "document.title"))
  }

  @Test fun aFileIsForTheDownloadListener() {
    val web = web { request ->
      if (request.url.path == "/file") text("a,b", "text/csv", headers = mapOf("Content-Disposition" to "attachment; filename=a.csv"))
      else text("<title>page</title><a id=a href=/file>file</a><a id=b download href=/file?2>file</a>")
    }
    val files = CopyOnWriteArrayList<String>()
    onMain { web.setDownloadListener { url, _, disposition, type, _ -> files += "$url $disposition $type" } }
    loads(web, "https://localhost/")
    evaluate(web, "a.click()")
    waitFor("the file") { files.size == 1 }
    evaluate(web, "b.click()")
    waitFor("the other") { files.size == 2 }
    assertEquals(listOf("https://localhost/file attachment; filename=a.csv text/csv", "https://localhost/file?2 attachment; filename=a.csv text/csv"), files)
    assertEquals("page", evaluate(web, "document.title"))
  }

  /** A load of the app's that brings no page, from a page of its own: that one stays, with all it has. */
  @Test fun aLoadWithoutAPageLeavesTheOneThereIs() {
    val waits = java.util.concurrent.CountDownLatch(1)
    val server = server(CopyOnWriteArrayList()) { a, socket ->
      when (a.path) {
        "/report.pdf" -> reply("%PDF", "200 OK", "Content-Type: application/pdf", "Content-Disposition: attachment; filename=report.pdf")
        "/nothing" -> "HTTP/1.1 204 No Content\r\nConnection: close\r\n\r\n".toByteArray()
        "/hangs" -> { waits.countDown(); runCatching { socket.getInputStream().read() }; null }
        else -> reply("<title>other</title><body style='background:blue'>")
      }
    }
    val web = web { request -> if (request.url.host == "localhost") text("<title>page</title><body style='background:red'>") else null }
    fun shows(colour: Int) = onMain {
      val bitmap = Bitmap.createBitmap(1, 1, Bitmap.Config.ARGB_8888)
      web.draw(Canvas(bitmap).apply { translate(-50f, -50f) })
      val pixel = bitmap.getPixel(0, 0).also { bitmap.recycle() }
      listOf<(Int) -> Int>(Color::red, Color::green, Color::blue).all { kotlin.math.abs(it(pixel) - it(colour)) <= 24 }
    }
    val files = CopyOnWriteArrayList<String>()
    onMain { web.setDownloadListener { url, _, _, _, _ -> files += url } }
    loads(web, "http://localhost/")
    onMain { web.layout(0, 0, 300, 200) }
    waitFor("the first picture") { shows(Color.RED) }
    evaluate(web, "window.kept = 1")
    val host = runCatching { Class.forName("dev.apksim.Host", false, WebView::class.java.classLoader) }.getOrNull()
    val drawing = host?.getField("drawingElsewhere")
    fun settled() = onMain { drawing?.get(null) == null }
    fun stays(after: String) = assertEquals(after, "1 page http://localhost/ 1", evaluate(web, "window.kept + ' ' + document.title") + " " + onMain { "${web.url} ${web.copyBackForwardList().size}" })
    waitFor("the page to settle before the download") { settled() }
    onMain { web.loadUrl("$server/report.pdf") }
    waitFor("the file") { files.isNotEmpty() }
    waitFor("the page to settle after the download") { settled() }
    stays("a file")
    loads(web, "$server/nothing")
    stays("204")
    onMain { web.loadUrl("$server/hangs") }
    assertTrue("the server is asked", waits.await(10, java.util.concurrent.TimeUnit.SECONDS))
    onMain { web.layout(0, 0, 320, 240) }
    evaluate(web, "window.kept++")  // the page there runs until the next one comes
    evaluate(web, "window.kept--")
    heard.clear()
    onMain { web.stopLoading() }
    waitFor("the end") { heard.any { it.startsWith("finished") } }
    stays("stopLoading")
    assertTrue("the old picture stays", shows(Color.RED))
    loads(web, "$server/page")
    waitFor("the new picture") { shows(Color.BLUE) }
    assertEquals("other undefined", evaluate(web, "document.title + ' ' + window.kept"))
    loads(web, "http://localhost/") { it.goBack() }
    assertEquals("page", evaluate(web, "document.title"))
  }

  /** Not by a load of the app's: a splash screen's script, or a link of a text. */
  @Test fun aPageGoesToTheAppsByItself() {
    val web = web { request -> if (request.url.host == "localhost") text("<title>${request.url.path}</title>") else null }
    onMain { web.loadDataWithBaseURL(null, "<title>splash</title><script>onload = () => setTimeout(() => location.replace('https://localhost/home'), 50)</script>", "text/html", "utf-8", null) }
    waitFor("the app's page") { heard.contains("finished https://localhost/home") }
    assertEquals("/home https://localhost", evaluate(web, "document.title + ' ' + origin"))
    assertTrue("$heard", heard.contains("to https://localhost/home false"))
    assertEquals(listOf("GET /home"), paths().filter { "null" !in it })  // a device asks about the text's data: address too
  }

  @Test fun aClientSetAfterTheLoadIsAsked() {
    onMain {
      val web = WebView(context).also { views += it }
      web.settings.javaScriptEnabled = true
      web.loadUrl("https://localhost/late")
      web.webViewClient = Client { text("<title>${it.url.path}</title>") }
    }
    waitFor("the page") { heard.contains("finished https://localhost/late") }
    assertEquals("/late", evaluate(views.single(), "document.title"))
    assertTrue("$heard", heard.none { it.startsWith("error") })
  }

  /** The first may be there already when the app asks for the next, which it has not heard of. */
  @Test fun twoLoadsInOneTurnEndWithTheSecond() {
    val web = web { request -> text("<title>${request.url.path}</title>") }
    onMain {
      web.loadUrl("https://localhost/one")
      Thread.sleep(1000)
      web.loadUrl("https://localhost/one#place")
    }
    waitFor("the second") { heard.contains("finished https://localhost/one#place") }
    assertEquals("/one #place", evaluate(web, "document.title + ' ' + location.hash"))
  }

  @Test fun aClientAfterARefusedLoad() {
    onMain {
      val web = WebView(context).also { views += it }
      web.loadUrl("https://localhost/first")
      web.loadUrl("market://details?id=x")
      web.webViewClient = Client { text("<title>${it.url.path}</title>") }
    }
    waitFor("the refusal") { heard.contains("finished market://details?id=x") }  // a device tells this client no error
  }

  @Test fun whatIsTooMuchOrGivenUpIsSaid() {
    val asked = CopyOnWriteArrayList<Asked>()
    val server = server(asked) { _, _ -> reply("") }
    val web = web { request -> if (request.url.host == "localhost") text("<title>page</title><iframe></iframe>") else null }
    loads(web, "http://localhost/")
    assertEquals("false", evaluate(web, "navigator.sendBeacon('$server/much', new Blob([new Uint8Array(70000)]))"))
    assertEquals("true", evaluate(web, "navigator.sendBeacon('$server/little', new Blob([new Uint8Array(60000)]))"))
    waitFor("the beacon") { asked.any { it.path == "/little" } }
    assertEquals(60000, asked.single { it.path == "/little" }.body.size)
    assertEquals("abort loadend 0", evaluate(web, "(() => { const x = new XMLHttpRequest(), all = []; x.onabort = x.onloadend = x.onload = x.onerror = e => all.push(e.type); " +
      "x.open('POST', '$server/given-up'); x.send(new Blob(['a'])); x.abort(); return all.join(' ') + ' ' + x.readyState })()"))
    assertEquals("200", later(web, "new Promise(resolve => { const x = new XMLHttpRequest(); x.onload = () => resolve(x.status); " +
      "x.onabort = () => { x.onabort = () => resolve('aborted'); x.open('GET', '$server/retry'); x.send() }; " +
      "x.open('POST', '$server/given-up'); x.send(new Blob(['a'])); x.abort() })"))
    assertEquals("200", later(web, "fetch('$server/frame', {method: 'POST', body: new frames[0].Blob(['of a frame'])}).then(r => r.status)"))
    assertEquals("of a frame", String(asked.single { it.path == "/frame" }.body))
    assertTrue(asked.none { it.path == "/given-up" || it.path == "/much" })
  }

  @Test fun eachViewHasItsOwn() {
    val one = web { text("<title>one</title>") }
    val two = web { text("<title>two</title>") }
    val none = web(object : WebViewClient() {
      override fun onReceivedError(view: WebView, request: WebResourceRequest, error: WebResourceError) { heard += "none ${error.errorCode}" }
    })
    loads(one, "https://localhost/1")
    loads(two, "https://localhost/2")
    assertEquals("one two", evaluate(one, "document.title") + " " + evaluate(two, "document.title"))
    onMain { none.loadUrl("https://localhost/3") }
    waitFor("the refusal") { heard.any { it.startsWith("none ") } }
  }
}

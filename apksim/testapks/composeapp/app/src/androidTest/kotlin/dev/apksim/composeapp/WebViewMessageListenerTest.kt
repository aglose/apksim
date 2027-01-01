package dev.apksim.composeapp

import android.os.Looper
import android.webkit.WebResourceRequest
import android.webkit.WebResourceResponse
import android.webkit.WebView
import android.webkit.WebViewClient
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import androidx.webkit.JavaScriptReplyProxy
import androidx.webkit.WebViewCompat
import androidx.webkit.WebViewFeature
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.atomic.AtomicReference
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.rules.Timeout
import org.junit.runner.RunWith

/**
 * WebViewCompat.addWebMessageListener: who may talk to the app, what it hears of them, and its replies. The pages are the app's own
 * answers (shouldInterceptRequest) for addresses no server has. Only with `-e webview true`.
 */
@RunWith(AndroidJUnit4::class)
class WebViewMessageListenerTest {
  private val instrumentation = InstrumentationRegistry.getInstrumentation()
  private val pages = ConcurrentHashMap<String, String>()
  private val heard = CopyOnWriteArrayList<String>()
  private val replies = CopyOnWriteArrayList<JavaScriptReplyProxy>()
  private val finished = CopyOnWriteArrayList<String>()
  private lateinit var web: WebView

  @get:Rule val timeout: Timeout = Timeout.seconds(60)

  /** Whether a text with another base shows files: not yet by WebKitGTK. */
  private val textsHaveFiles = runCatching { Class.forName("dev.apksim.HostOs", false, WebView::class.java.classLoader).getField("MAC").getBoolean(null) }.getOrDefault(true)

  @Before fun create() {
    assumeTrue("no -e webview true", InstrumentationRegistry.getArguments().getString("webview") == "true")
    onMain {
      web = WebView(instrumentation.targetContext)
      web.settings.javaScriptEnabled = true
      web.settings.domStorageEnabled = true
      web.webViewClient = object : WebViewClient() {
        override fun shouldInterceptRequest(view: WebView, request: WebResourceRequest): WebResourceResponse? {
          if (request.url.scheme == "file") return null
          val page = pages[request.url.toString().substringBefore('#')]
          return WebResourceResponse("text/html", "utf-8", if (page == null) 404 else 200, "answer", emptyMap(), (page ?: "").byteInputStream())
        }
        override fun onPageFinished(view: WebView, url: String) { finished += url }
      }
      assertTrue(WebViewFeature.isFeatureSupported(WebViewFeature.WEB_MESSAGE_LISTENER))
    }
  }

  @After fun destroy() { if (::web.isInitialized) onMain { web.destroy() } }

  private fun <T> onMain(block: () -> T): T {
    val result = AtomicReference<Result<T>>()
    instrumentation.runOnMainSync { result.set(runCatching(block)) }
    return result.get().getOrThrow()
  }

  private fun waitFor(what: String, condition: () -> Boolean) {
    val deadline = System.nanoTime() + 20_000_000_000
    while (!condition()) {
      if (System.nanoTime() >= deadline) throw AssertionError("timed out waiting for $what; heard $heard, finished $finished")
      Thread.sleep(5)
    }
  }

  private fun listen(vararg rules: String, name: String = "app") = onMain {
    WebViewCompat.addWebMessageListener(web, name, rules.toSet()) { view, message, origin, main, reply ->
      heard += "${message.data}|$origin|${if (main) "main" else "frame"}"
      if (view !== web || Looper.myLooper() != Looper.getMainLooper()) heard += "wrong view or thread"
      replies += reply
    }
  }

  private fun load(url: String, html: String) {
    pages[url] = html
    finished.clear()
    onMain { web.loadUrl(url) }
    waitFor("the end of $url") { url in finished }
  }

  private fun evaluate(script: String): String {
    val value = AtomicReference<String>()
    onMain { web.evaluateJavascript(script) { value.set(it ?: "null") } }
    waitFor("the result of $script") { value.get() != null }
    return value.get()
  }

  @Test fun messagesComeInOrderAndAsTheyAre() {
    listen(GOOD)
    load("$GOOD/", "<script>app.postMessage('early'); for (let i = 0; i < 50; i++) app.postMessage('m' + i); app.postMessage('q\"\\'\\\\ \\n é 🌙'); for (const no of [42, null, undefined, {}]) try { app.postMessage(no) } catch (e) { app.postMessage('no ' + no) }</script>")
    waitFor("all of them") { heard.size >= 56 }
    assertEquals(listOf("early") + (0 until 50).map { "m$it" } + listOf("q\"'\\ \n é 🌙", "no 42", "no null", "no undefined", "no [object Object]"), heard.map { it.substringBefore('|') })
    assertEquals(setOf("$GOOD|main"), heard.map { it.substringAfter('|') }.toSet())
  }

  @Test fun repliesReachThePageThatAsked() {
    listen(GOOD)
    // f: the app's script must not meet the page's own names
    load("$GOOD/", "<script>const said = []; const f = e => said.push('listener ' + e.data); app.onmessage = e => said.push('on ' + e.data); app.addEventListener('message', f); app.postMessage('x')</script>")
    waitFor("the message") { replies.size == 1 }
    onMain { replies[0].postMessage("a \"🌙\"\n ") }
    waitFor("the reply") { evaluate("said.length") == "2" }
    assertEquals("true", evaluate("said.join() === 'on a \"🌙\"\\n\\u2028,listener a \"🌙\"\\n\\u2028'"))
    evaluate("app.removeEventListener('message', f); said.length = 0")
    onMain { replies[0].postMessage("b") }
    waitFor("the second reply") { evaluate("said.length") != "0" }
    assertEquals("\"on b\"", evaluate("said.join()"))
    // Not the next document, though it has the same object
    load("$GOOD/next", "<script>const said = []; app.onmessage = e => said.push(e.data); app.postMessage('y')</script>")
    waitFor("the next page's message") { replies.size == 2 }
    onMain { replies[0].postMessage("late"); replies[1].postMessage("in time") }
    waitFor("its reply") { evaluate("said.length") != "0" }
    assertEquals("\"in time\"", evaluate("said.join()"))
  }

  /** A page that was there before, and kept every name it found, defines them all when it comes again. */
  @Test fun aReplyIsNotForThePageAfter() {
    listen(GOOD)
    val evil = "https://evil.example"
    val names = "Object.getOwnPropertyNames(window).filter(n => /apksim/.test(n))"
    pages["$GOOD/"] = "<script>const said = []; app.onmessage = e => said.push(e.data); app.postMessage('hello')</script>"
    pages["$evil/"] = "<script>localStorage.names = $names.join(); location.href = '$GOOD/'</script>"
    onMain { web.loadUrl("$evil/") }
    waitFor("the good page's message") { replies.size == 1 }
    onMain { replies[0].postMessage("for the good page") }
    waitFor("the reply") { evaluate("said.join()") == "\"for the good page\"" }
    load("$evil/again", "<script>const got = []; for (const n of localStorage.names.split(',')) try { window[n] = (...a) => got.push(a.join()) } catch (e) {}</script>")
    assertEquals("the name is not for a page without the object", "false", evaluate("localStorage.names.split(',').some(n => n.startsWith('__apksim_'))"))
    onMain { replies[0].postMessage("secret") }
    onMain {}
    assertEquals("\"\"", evaluate("got.filter(g => g.includes('secret')).join()"))
  }

  /** A page that goes on by itself tells the next one each name. That is the same load, so only the origin keeps the reply from it. */
  @Test fun aReplyIsNotForWhereThePageGoes() {
    listen(GOOD)
    val evil = "https://evil.example/"
    pages[evil] = "<script>const names = decodeURIComponent(location.hash.slice(1)).split(','), got = []; for (const n of names) window[n] = (...a) => got.push(a.join())</script>"
    pages["$GOOD/"] = "<script>app.postMessage('hello'); onload = () => setTimeout(() => location.href = '$evil#' + Object.getOwnPropertyNames(window).filter(n => n.startsWith('__apksim_')).join())</script>"
    onMain { web.loadUrl("$GOOD/") }
    waitFor("the next page") { replies.size == 1 && finished.any { it.startsWith(evil) } }
    assertEquals("it has the name", "true", evaluate("names.some(n => n.startsWith('__apksim_') && typeof window[n] === 'function')"))
    onMain { replies[0].postMessage("secret") }
    onMain {}
    assertEquals("\"\"", evaluate("got.filter(g => g.includes('secret')).join()"))
  }

  /** Nor for one of the same address, whose origin tells nothing. */
  @Test fun aReplyIsNotForTheNextPageOfTheSite() {
    listen(GOOD)
    load("$GOOD/", "<script>localStorage.names = Object.getOwnPropertyNames(window).filter(n => /apksim/.test(n)).join(); app.postMessage('hello')</script>")
    waitFor("the message") { replies.size == 1 }
    load("$GOOD/next", "<script>const got = []; for (const n of localStorage.names.split(',')) try { window[n] = (...a) => got.push(a.join()) } catch (e) {}</script>")
    onMain { replies[0].postMessage("secret") }
    onMain {}
    assertEquals("\"\"", evaluate("got.filter(g => g.includes('secret')).join()"))
  }

  @Test fun onlyTheOriginsNamedHaveTheObject() {
    listen(GOOD, "https://*.wild.example:8443", "http://plain.example:80")
    for ((origin, has) in listOf(GOOD to true, "http://good.example" to false, "https://good.example.evil.example" to false, "https://xgood.example" to false,
      "https://a.wild.example:8443" to true, "https://a.b.wild.example:8443" to true, "https://wild.example:8443" to false, "https://a.wild.example" to false,
      "https://evilwild.example:8443" to false, "http://plain.example" to true)) {
      load("$origin/", "x")
      assertEquals(origin, if (has) "\"object\"" else "\"undefined\"", evaluate("typeof app"))
    }
  }

  @Test fun aFrameIsToldFromThePage() {
    listen(GOOD)
    pages["https://evil.example/"] = "<script>try { app.postMessage('evil') } catch (e) {} parent.postMessage('done', '*')</script>"
    load("$GOOD/", "<script>addEventListener('message', () => app.postMessage('last'))</script>" +
      "<iframe srcdoc=\"<script>app.postMessage('same site')</script>\"></iframe>" +
      "<iframe sandbox=allow-scripts srcdoc=\"<script>try { app.postMessage('sandboxed') } catch (e) {}</script>\"></iframe>" +
      "<iframe src=https://evil.example/></iframe>")
    waitFor("the page and its frame") { heard.size >= 2 }
    assertEquals(setOf("same site|$GOOD|frame", "last|$GOOD|main"), heard.toSet())
  }

  /** The page replaces what the script could use, looks at every function it can reach, and calls the one replies come through. */
  @Test fun aPageCannotReadTheKeyOrForgeAReply() {
    listen(GOOD)
    load("$GOOD/", "<script>const text = JSON.stringify.bind(JSON), seen = []; const see = x => { try { seen[seen.length] = typeof x === 'string' ? x : text(x) } catch (e) {} };" +
      "window.prompt = m => { see(m); return null }; JSON.stringify = x => { see(x); return text(x) };" +
      "Object.prototype.toJSON = function () { seen[seen.length] = Object.values(this).join(); return null };" +
      "const call = Function.prototype.call; Function.prototype.call = function (...a) { a.forEach(see); return Reflect.apply(this, a[0], a.slice(1)) };" +
      "const said = []; app.postMessage('x'); see(app.postMessage.toString());" +
      "const looks = []; app.onmessage = e => { said.push(e.data); looks.forEach(look => look()) };" +
      "for (const k of Object.getOwnPropertyNames(window).filter(k => /apksim/.test(k))) { const g = window[k]; if (typeof g !== 'function') continue; see(g.toString());" +
      "looks.push(() => { try { see([...g.arguments].join()) } catch (e) {} try { see(String(g.caller)) } catch (e) {} }); try { g('x', 'x', 'app', 'forged'); g(undefined, undefined, 'app', 'forged') } catch (e) {} }</script>")
    waitFor("the message") { replies.size == 1 }
    onMain { replies[0].postMessage("true reply") }
    waitFor("the reply") { evaluate("said.length") != "0" }
    assertEquals("\"true reply\"", evaluate("said.join()"))
    assertEquals("true", evaluate("seen.length > 0"))
    assertEquals("false", evaluate("/apksim-bridge|[0-9a-f]{40}/.test(seen.join(' '))"))
  }

  @Test fun namesAndRulesAreCheckedAndAListenerIsRemoved() {
    listen(GOOD)
    assertThrows(IllegalArgumentException::class.java) { listen("*") }
    for (rule in listOf("good.example", "https://", "https://good.example/path", "https://*", "https://*.*.example")) {
      assertThrows(rule, IllegalArgumentException::class.java) { listen(rule, name = "other") }
    }
    load("$GOOD/", "x")
    assertEquals("\"object\"", evaluate("typeof app"))
    onMain { WebViewCompat.removeWebMessageListener(web, "app") }
    load("$GOOD/next", "x")
    assertEquals("\"undefined\"", evaluate("typeof app"))
  }

  /** Each move is a load for the app, and the document keeps the script it had. */
  @Test fun aPageIsHeardAfterMovesWithinIt() {
    listen(GOOD)
    load("$GOOD/", "x")
    // By the app: goBack() passes over what a page added with pushState() before anybody touched it.
    fun at(place: String) = waitFor("the move to $place") { evaluate("location.hash") == "\"$place\"" }
    for (i in 1..4) {
      onMain { web.loadUrl("$GOOD/#$i") }
      at("#$i")
    }
    for (i in 3 downTo 1) {
      onMain { web.goBack() }
      at("#$i")
    }
    evaluate("app.postMessage('still here')")
    waitFor("the message") { heard.isNotEmpty() }
    assertEquals(listOf("still here|$GOOD|main"), heard.toList())
    onMain { replies[0].postMessage("and you") }
    evaluate("var said = []; app.onmessage = e => said.push(e.data)")
    onMain { replies[0].postMessage("still you") }
    waitFor("the reply") { evaluate("said.includes('still you')") == "true" }
  }

  @Test fun aRemovedListenerHearsNoMore() {
    listen(GOOD)
    pages["$GOOD/next"] = "<script>try { app.postMessage('from the next page') } catch (e) {}</script>"
    load("$GOOD/", "x")
    onMain { WebViewCompat.removeWebMessageListener(web, "app") }
    evaluate("location.href = '/next'; 0")
    waitFor("the next page") { "$GOOD/next" in finished }
    evaluate("try { app.postMessage('later') } catch (e) {} 0")
    Thread.sleep(300)
    assertEquals(emptyList<String>(), heard.toList())
  }

  /** Back to another document: it is loaded again, with a script that is heard. */
  @Test fun aPageIsHeardAfterGoingBackToIt() {
    listen(GOOD)
    load("$GOOD/one", "<script>app.postMessage('one')</script>")
    load("$GOOD/two", "<script>app.postMessage('two')</script>")
    finished.clear()
    onMain { web.goBack() }
    waitFor("the first page again") { "$GOOD/one" in finished }
    waitFor("its message") { heard.size >= 3 }
    evaluate("app.postMessage('later'); 0")
    waitFor("the later message") { heard.size >= 4 }
    assertEquals(listOf("one", "two", "one", "later"), heard.map { it.substringBefore('|') })
    onMain { replies.last().postMessage("and you") }
    evaluate("var said = []; app.onmessage = e => said.push(e.data); 0")
    onMain { replies.last().postMessage("still you") }
    waitFor("the reply") { evaluate("said.includes('still you')") == "true" }
  }

  /** A text shows the app's files whatever its base (WebViewFilesTest): in a frame such a page is a file's like any other. */
  @Test fun aFileInATextsFrameIsHeard() {
    assumeTrue(textsHaveFiles)
    listen("*")
    aFileInATextsFrame()
    assertEquals(listOf("from a file|null|frame"), heard.toList())
  }

  @Test fun theRuleForFilesIsForOneInATextsFrameToo() {
    assumeTrue(textsHaveFiles)
    listen("file://")
    aFileInATextsFrame()
    assertEquals(listOf("from a file|null|frame"), heard.toList())
    assertEquals("\"undefined\"", evaluate("typeof app"))
  }

  private fun aFileInATextsFrame() {
    val page = java.io.File(instrumentation.targetContext.filesDir, "speaks.html").apply { writeText("<script>app.postMessage('from a file')</script>") }
    finished.clear()
    onMain {
      web.settings.allowFileAccess = true
      web.loadDataWithBaseURL("$GOOD/", "<iframe src='file://${page.path}'></iframe>", "text/html", "utf-8", null)
    }
    waitFor("the message") { heard.isNotEmpty() }
  }

  /** A page of the app's own files is under the rule file://, and the app is told the origin "null". */
  @Test fun aPageFromTheAssetsIsHeard() {
    listen("file://")
    finished.clear()
    onMain { web.loadUrl(ASSET) }
    waitFor("the page") { ASSET in finished }
    evaluate("app.postMessage('from a file'); 0")
    waitFor("the message") { heard.isNotEmpty() }
    assertEquals(listOf("from a file|null|main"), heard.toList())
    load("$GOOD/", "x")
    assertEquals("\"undefined\"", evaluate("typeof app"))
  }

  /** A port is not given to the app yet: the message that it came with is, and says so. */
  @Test fun aMessageSentWithAPortComesWithoutIt() {
    onMain {
      WebViewCompat.addWebMessageListener(web, "app", setOf(GOOD)) { _, message, _, _, _ -> heard += "${message.data} ${message.ports?.size ?: 0}" }
    }
    load("$GOOD/", "<script>app.postMessage('take it', [new MessageChannel().port2]); app.postMessage('and this')</script>")
    waitFor("both messages") { heard.size == 2 }
    assertEquals(listOf("take it 0", "and this 0"), heard.toList())
  }

  /** An app that keeps them in a set, and sends to each, reaches a page once. */
  @Test fun aPageHasOneReplyProxy() {
    listen(GOOD)
    load("$GOOD/", "<script>for (let i = 0; i < 5; i++) app.postMessage('' + i)</script>")
    waitFor("the messages") { replies.size == 5 }
    assertEquals(1, replies.toSet().size)
    load("$GOOD/next", "<script>app.postMessage('x')</script>")
    waitFor("the next page's message") { replies.size == 6 }
    assertEquals(2, replies.toSet().size)
  }

  private companion object {
    const val GOOD = "https://good.example"
    const val ASSET = "file:///android_asset/web/next.html"
  }
}

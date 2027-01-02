package dev.apksim.composeapp

import android.content.Intent
import android.webkit.JsPromptResult
import android.webkit.JsResult
import android.webkit.WebChromeClient
import android.webkit.WebResourceRequest
import android.webkit.WebResourceResponse
import android.webkit.WebView
import android.webkit.WebViewClient
import androidx.test.core.app.ActivityScenario
import androidx.test.espresso.Espresso.onView
import androidx.test.espresso.action.ViewActions.click
import androidx.test.espresso.action.ViewActions.replaceText
import androidx.test.espresso.assertion.ViewAssertions.matches
import androidx.test.espresso.matcher.RootMatchers.isDialog
import androidx.test.espresso.matcher.ViewMatchers.isAssignableFrom
import androidx.test.espresso.matcher.ViewMatchers.isDisplayed
import androidx.test.espresso.matcher.ViewMatchers.withId
import androidx.test.espresso.matcher.ViewMatchers.withText
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import java.io.ByteArrayInputStream
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.atomic.AtomicReference
import org.json.JSONTokener
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.rules.Timeout
import org.junit.runner.RunWith

/**
 * A page's `alert`, `confirm` and `prompt` (issue 916). The pages are the app's own answers, so an app without the INTERNET
 * permission passes too. Only with `-e webview true`.
 */
@RunWith(AndroidJUnit4::class)
class WebViewDialogsTest {
  private val instrumentation = InstrumentationRegistry.getInstrumentation()
  private lateinit var web: WebView
  private val heard = CopyOnWriteArrayList<String>()

  @get:Rule val timeout: Timeout = Timeout.seconds(60)

  @Before fun needsAWebView() = assumeTrue("no -e webview true", InstrumentationRegistry.getArguments().getString("webview") == "true")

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

  private val page = object : WebViewClient() {
    override fun shouldInterceptRequest(view: WebView, request: WebResourceRequest): WebResourceResponse =
      WebResourceResponse("text/html", "utf-8", ByteArrayInputStream("<body>a page</body>".toByteArray()))
    override fun onPageFinished(view: WebView, url: String) { heard += "finished $url" }
  }

  private fun screen(client: WebViewClient, chrome: WebChromeClient? = WebChromeClient(), block: () -> Unit) {
    ActivityScenario.launch<WebViewActivity>(Intent(instrumentation.targetContext, WebViewActivity::class.java).putExtra("blank", true)).use { scenario ->
      scenario.onActivity {
        web = it.web
        web.settings.javaScriptEnabled = true
        web.webViewClient = client
        web.webChromeClient = chrome
      }
      block()
    }
  }

  private fun load(url: String) {
    val before = heard.count { it == "finished $url" }
    onMain { web.loadUrl(url) }
    waitFor("the end of $url") { heard.count { it == "finished $url" } > before }
  }

  private fun js(script: String): Any? {
    val value = AtomicReference<String>()
    onMain { web.evaluateJavascript(script) { value.set(it ?: "null") } }
    waitFor("the result of $script") { value.get() != null }
    return JSONTokener(value.get()).nextValue()
  }

  /** Runs [script] once this one is over: a dialog holds its script, and evaluateJavascript with it. */
  private fun later(script: String) = js("window.said = 'nothing'; setTimeout(() => { window.said = String($script) }); 0")

  private fun said(what: String) = waitFor("the script to have $what") { js("window.said") == what }

  @Test fun theFrameworksDialogsAreShown() = screen(page) {
    load("$AT/page")
    later("alert('look here')")
    dialog("look here")
    onView(withText(android.R.string.ok)).inRoot(isDialog()).perform(click())
    said("undefined")
    later("confirm('go on?')")
    dialog("go on?")
    onView(withText(android.R.string.ok)).inRoot(isDialog()).perform(click())
    said("true")
    later("confirm('go on?')")
    dialog("go on?")
    onView(withText(android.R.string.cancel)).inRoot(isDialog()).perform(click())
    said("false")
    later("prompt('your name?', 'nobody')")
    dialog("your name?")
    onView(isAssignableFrom(android.widget.EditText::class.java)).inRoot(isDialog()).check(matches(withText("nobody"))).perform(replaceText("Zoë"))
    onView(withText(android.R.string.ok)).inRoot(isDialog()).perform(click())
    said("Zoë")
  }

  private fun dialog(text: String) {
    waitFor("the dialog") { runCatching { onView(withText(text)).inRoot(isDialog()).check(matches(isDisplayed())) }.isSuccess }
  }

  @Test fun theAppsChromeClientAnswers() {
    val waits = AtomicReference<JsResult>()
    screen(page, object : WebChromeClient() {
      override fun onJsAlert(view: WebView, url: String, message: String, result: JsResult): Boolean {
        heard += "alert $url $message"
        waits.set(result)
        return true
      }
      override fun onJsConfirm(view: WebView, url: String, message: String, result: JsResult): Boolean {
        heard += "confirm $message"
        if (message == "yes") result.confirm() else result.cancel()
        return true
      }
      override fun onJsPrompt(view: WebView, url: String, message: String, defaultValue: String, result: JsPromptResult): Boolean {
        heard += "prompt $message $defaultValue"
        if (message == "cancel") result.cancel() else result.confirm("$defaultValue and more")
        return true
      }
    }) {
      load("$AT/page")
      heard.clear()
      later("alert('one\\ntwo')")
      waitFor("the alert") { waits.get() != null }
      Thread.sleep(300)
      onMain { waits.get().confirm() }
      said("undefined")
      later("confirm('yes')")
      said("true")
      later("confirm('no')")
      said("false")
      later("prompt('text', 'some')")
      said("some and more")
      later("prompt('cancel')")
      said("null")
      assertEquals(listOf("alert $AT/page one\ntwo", "confirm yes", "confirm no", "prompt text some", "prompt cancel "), heard)
    }
  }

  @Test fun withoutAChromeClientEachIsCancelled() = screen(page, chrome = null) {
    load("$AT/page")
    later("[alert('x'), confirm('x'), prompt('x', 'y')]")
    said(",false,")
  }

  @Test fun aLoadLeavesAnOpenDialogBehind() {
    val waits = AtomicReference<JsResult>()
    screen(page, object : WebChromeClient() {
      override fun onJsAlert(view: WebView, url: String, message: String, result: JsResult): Boolean {
        waits.set(result)
        return true
      }
    }) {
      load("$AT/page")
      later("alert('wait')")
      waitFor("the alert") { waits.get() != null }
      load("$AT/next")
      onMain { waits.get().confirm() }
      assertEquals("/next", js("location.pathname"))
    }
  }

  /** The page stays, so its dialog is the app's to answer: WebKit runs `popstate` before it tells of the move. */
  @Test fun aMoveWithinThePageKeepsItsDialogs() {
    val waits = AtomicReference<JsResult>()
    screen(page, object : WebChromeClient() {
      override fun onJsConfirm(view: WebView, url: String, message: String, result: JsResult): Boolean {
        heard += "confirm $url"
        waits.set(result)
        return true
      }
    }) {
      load("$AT/page")
      js("window.said = 'nothing'; history.pushState(1, '', '/two'); addEventListener('popstate', () => { window.said = String(confirm('leave?')) }); 0")
      waitFor("the entry") { onMain { web.canGoBack() } }
      js("setTimeout(() => { window.there = confirm('there?') }); 0")
      waitFor("the confirm there") { waits.get() != null }
      onMain { waits.getAndSet(null).confirm() }
      waitFor("its answer") { js("window.there") == true }
      onMain { web.goBack() }
      waitFor("the confirm of goBack") { waits.get() != null }
      onMain { waits.getAndSet(null).confirm() }
      said("true")
      waitFor("the move back") { onMain { web.url } == "$AT/page" }
      js("window.said = 'nothing'; 0")
      onMain { web.loadUrl("$AT/page#place") }
      waitFor("the confirm of loadUrl") { waits.get() != null }
      onMain { waits.getAndSet(null).confirm() }
      said("true")
      assertEquals("/page#place", js("location.pathname + location.hash"))
      // Each with the address the page has by then.
      assertEquals(listOf("confirm $AT/two", "confirm $AT/page", "confirm $AT/page#place"), heard.filter { it.startsWith("confirm") })
      // One that is open already is still the app's to answer, and the move waits for it.
      js("setTimeout(() => { window.first = confirm('open') }); 0")
      waitFor("the open one") { waits.get() != null }
      val open = waits.getAndSet(null)
      onMain { web.loadUrl("${AT.replace("dialogs", "DIALOGS")}/page#other") }
      onMain { open.confirm() }
      waitFor("the next confirm") { waits.get() != null }
      onMain { waits.getAndSet(null).confirm() }
      waitFor("the move") { js("location.hash") == "#other" }
      assertEquals(true, js("window.first"))
      // From one load within the page to another away from it.
      load("$AT/next")
      assertEquals("/next", js("location.pathname"))
      // Written as getUrl() writes it.
      load("$AT/page?f={x}|y")
      later("confirm('there?')")
      waitFor("the confirm of the query") { waits.get() != null }
      assertEquals("confirm ${onMain { web.url }}", heard.last())
      onMain { waits.getAndSet(null).confirm() }
    }
  }

  /** WebKit loads a page of its own there, though the address is that of the text and a place in it. */
  @Test fun aPlaceOverATextLeavesTheDialogBehind() {
    val waits = AtomicReference<JsResult>()
    screen(page, object : WebChromeClient() {
      override fun onJsConfirm(view: WebView, url: String, message: String, result: JsResult): Boolean {
        waits.set(result)
        return true
      }
    }) {
      onMain { web.loadDataWithBaseURL("$AT/base", "<body>a text</body>", "text/html", "utf-8", null) }
      waitFor("the text") { heard.any { it.startsWith("finished") } }
      later("confirm('wait')")
      waitFor("the confirm") { waits.get() != null }
      load("$AT/base#place")
      assertEquals("a page", js("document.body.textContent"))
    }
  }

  /** goBackOrForward(0) is a reload, not a move within the page. */
  @Test fun aReloadLeavesTheDialogBehind() {
    val waits = AtomicReference<JsResult>()
    screen(page, object : WebChromeClient() {
      override fun onJsConfirm(view: WebView, url: String, message: String, result: JsResult): Boolean {
        waits.set(result)
        return true
      }
    }) {
      load("$AT/page")
      later("confirm('wait')")
      waitFor("the confirm") { waits.get() != null }
      onMain { web.goBackOrForward(0) }
      waitFor("the page again") { heard.count { it == "finished $AT/page" } == 2 }
      assertEquals("undefined", js("typeof window.said"))
    }
  }

  /** WebKit keeps the page before behind an error page, and its scripts: what they ask is not of the address that failed. */
  @Test fun thePageBehindAnErrorPageAsksNobody() {
    val failing = object : WebViewClient() {
      override fun shouldInterceptRequest(view: WebView, request: WebResourceRequest): WebResourceResponse? =
        if (request.url.path == "/none") null else page.shouldInterceptRequest(view, request)
      override fun onPageFinished(view: WebView, url: String) { heard += "finished $url" }
      override fun onReceivedError(view: WebView, request: WebResourceRequest, error: android.webkit.WebResourceError) { heard += "failed ${request.url}" }
    }
    screen(failing, object : WebChromeClient() {
      override fun onJsConfirm(view: WebView, url: String, message: String, result: JsResult): Boolean {
        heard += "confirm $url"
        result.confirm()
        return true
      }
    }) {
      load("$AT/page")
      js("const at = Date.now() + 2000; setInterval(() => { if (Date.now() > at) confirm('still here?') }, 50); 0")
      load("$AT/none")
      assertTrue("$heard", "failed $AT/none" in heard)
      Thread.sleep(2500)
      assertEquals(listOf<String>(), heard.filter { it.startsWith("confirm") })
      load("$AT/next")
      assertEquals("/next", js("location.pathname"))
    }
  }

  /** The page's script goes on to its next dialog, which must not hold up the load either. */
  @Test fun aLoadLeavesTheNextDialogBehindToo() {
    val waits = AtomicReference<JsResult>()
    screen(page, object : WebChromeClient() {
      override fun onJsConfirm(view: WebView, url: String, message: String, result: JsResult): Boolean {
        waits.set(result)
        return true
      }
    }) {
      load("$AT/page")
      later("[confirm('one'), confirm('two'), confirm('three')]")
      waitFor("the first") { waits.get() != null }
      load("$AT/next")
      assertEquals("/next", js("location.pathname"))
    }
  }

  /** Said as the page is read, so the page's end waits for the answer; and of a text, whose address is the one it was given. */
  @Test fun aPageThatAsksAsItLoads() {
    val waits = AtomicReference<JsResult>()
    screen(page, object : WebChromeClient() {
      override fun onJsConfirm(view: WebView, url: String, message: String, result: JsResult): Boolean {
        heard += "confirm $url"
        waits.set(result)
        return true
      }
    }) {
      onMain { web.loadDataWithBaseURL("$AT/base", "<body><script>window.said = String(confirm('go on?'))</script>", "text/html", "utf-8", null) }
      waitFor("the confirm") { waits.get() != null }
      Thread.sleep(300)
      assertEquals(listOf("confirm $AT/base"), heard)
      onMain { waits.get().confirm() }
      waitFor("the page's end") { heard.any { it.startsWith("finished") } }
      said("true")
      // Whatever address the app gives it for the history.
      for (history in listOf("$AT/history", "data:text/html,history")) {
        waits.set(null)
        heard.clear()
        onMain { web.loadDataWithBaseURL("$AT/base", "<body><script>confirm('go on?')</script>", "text/html", "utf-8", history) }
        waitFor("the confirm, history $history") { waits.get() != null }
        assertEquals(listOf("confirm $AT/base"), heard)
        onMain { waits.get().confirm() }
        waitFor("its end") { heard.any { it.startsWith("finished") } }
      }
      waits.set(null)
      heard.clear()
      onMain { web.loadData("<body><script>confirm('go on?')</script>", "text/html", "utf-8") }
      waitFor("the confirm of data") { waits.get() != null }
      assertTrue("$heard", heard.single().startsWith("confirm data:text/html,"))
      onMain { waits.get().confirm() }
      waitFor("its end") { heard.any { it.startsWith("finished") } }
    }
  }

  /** The dialog's page goes with its view: the answer is for nobody, and another view's page has its own. */
  @Test fun aDestroyedViewsDialogIsOver() {
    val waits = AtomicReference<JsResult>()
    val chrome = object : WebChromeClient() {
      override fun onJsConfirm(view: WebView, url: String, message: String, result: JsResult): Boolean {
        waits.set(result)
        return true
      }
    }
    screen(page, chrome) {
      load("$AT/page")
      later("confirm('one')")
      waitFor("the first") { waits.get() != null }
      val first = waits.getAndSet(null)
      onMain {
        val into = web.parent as android.view.ViewGroup
        into.removeView(web)
        web.destroy()
        web = WebView(into.context).apply {
          settings.javaScriptEnabled = true
          webViewClient = page
          webChromeClient = chrome
        }
        into.addView(web, android.view.ViewGroup.LayoutParams(400, 400))
      }
      load("$AT/other")
      later("confirm('two')")
      waitFor("the second") { waits.get() != null }
      onMain { first.confirm() }
      onMain { waits.get().cancel() }
      said("false")
    }
  }

  private companion object {
    const val AT = "https://dialogs.apksim.invalid"
  }
}

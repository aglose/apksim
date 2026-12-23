package dev.apksim.composeapp

import android.annotation.SuppressLint
import android.app.Activity
import android.graphics.Bitmap
import android.os.Bundle
import android.view.ViewGroup
import android.view.ViewGroup.LayoutParams.MATCH_PARENT
import android.view.ViewGroup.LayoutParams.WRAP_CONTENT
import android.webkit.JavascriptInterface
import android.webkit.WebChromeClient
import android.webkit.WebResourceError
import android.webkit.WebResourceRequest
import android.webkit.WebView
import android.webkit.WebViewClient
import android.widget.LinearLayout
import android.widget.TextView

/**
 * apksim://webview: a page from memory (loadDataWithBaseURL) in a WebView, under four lines that say what the app heard
 * of it: the clients' calls, the title and progress, what the page's script got from a @JavascriptInterface while it
 * waited, and evaluateJavascript's answer. The page is green with a colour in each corner. ?url=URL loads that instead.
 * Drives scripts/webview-check.py; WebViewPageTest gives [WebViewActivity] pages of its own (the extra "blank").
 */
class WebViewActivity : Activity() {
  lateinit var web: WebView
    private set

  private inner class Bridge {
    @JavascriptInterface
    fun ask(count: Int, what: String): String = "$what $count"
  }

  @SuppressLint("SetJavaScriptEnabled")
  override fun onCreate(savedInstanceState: Bundle?) {
    super.onCreate(savedInstanceState)
    fun line(text: String) = TextView(this).apply { this.text = text; textSize = 14f; setPadding(24, 4, 24, 4) }
    val page = line("page:")
    val title = line("title:")
    val bridge = line("bridge:")
    val answer = line("evaluate:")
    web = WebView(this)
    web.settings.javaScriptEnabled = true
    web.addJavascriptInterface(Bridge(), "app")
    web.webViewClient = object : WebViewClient() {
      override fun onPageStarted(view: WebView, url: String, favicon: Bitmap?) {
        page.append(" started")
      }

      override fun onPageFinished(view: WebView, url: String) {
        page.append(" finished")
        view.evaluateJavascript("document.body ? document.body.getAttribute('data-app') : null") { bridge.text = "bridge: $it" }
        view.evaluateJavascript("[innerWidth, innerHeight, devicePixelRatio]") { answer.text = "evaluate: $it" }
      }

      override fun onReceivedError(view: WebView, request: WebResourceRequest, error: WebResourceError) {
        page.append(" error ${error.errorCode} ${error.description}")
      }
    }
    web.webChromeClient = object : WebChromeClient() {
      override fun onReceivedTitle(view: WebView, text: String?) {
        title.text = "title: $text, progress ${view.progress}"
      }

      override fun onProgressChanged(view: WebView, progress: Int) {
        title.text = "title: ${view.title}, progress $progress"
      }
    }
    setContentView(LinearLayout(this).apply {
      orientation = LinearLayout.VERTICAL
      fitsSystemWindows = true
      for (v in listOf(page, title, bridge, answer)) addView(v, LinearLayout.LayoutParams(MATCH_PARENT, WRAP_CONTENT))
      addView(web, LinearLayout.LayoutParams(MATCH_PARENT, 0, 1f))
    })
    if (intent.getBooleanExtra("blank", false)) return
    val url = intent.data?.getQueryParameter("url")
    if (url != null) web.loadUrl(url) else web.loadDataWithBaseURL(BASE, PAGE, "text/html", "utf-8", null)
  }

  override fun onDestroy() {
    (web.parent as? ViewGroup)?.removeView(web)
    web.destroy()
    super.onDestroy()
  }

  companion object {
    const val BASE = "https://webview.apksim.test/page.html"

    /** Corners of 40 CSS pixels: red, blue, yellow, magenta, from the top left by rows. */
    val PAGE = """
      <!doctype html>
      <html><head><meta name="viewport" content="width=device-width, initial-scale=1"><title>apksim WebView</title>
      <style>
        html, body { margin: 0; height: 100%; background: #00cc00; font: 16px sans-serif; }
        i { position: fixed; width: 40px; height: 40px; }
      </style></head>
      <body>
        <i style="left:0;top:0;background:#ff0000"></i><i style="right:0;top:0;background:#0000ff"></i>
        <i style="left:0;bottom:0;background:#ffff00"></i><i style="right:0;bottom:0;background:#ff00ff"></i>
        <h1 style="margin:0;padding:60px 20px">A page in a WebView</h1>
        <script>document.body.setAttribute('data-app', app.ask(3, 'answered'));</script>
      </body></html>
    """.trimIndent()
  }
}

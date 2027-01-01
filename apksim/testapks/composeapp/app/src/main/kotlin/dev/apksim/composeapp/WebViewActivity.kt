package dev.apksim.composeapp

import android.annotation.SuppressLint
import android.app.Activity
import android.graphics.Bitmap
import android.os.Bundle
import android.view.View
import android.view.ViewGroup
import android.view.ViewGroup.LayoutParams.MATCH_PARENT
import android.view.ViewGroup.LayoutParams.WRAP_CONTENT
import android.webkit.JavascriptInterface
import android.webkit.WebChromeClient
import android.webkit.WebResourceError
import android.webkit.WebResourceRequest
import android.webkit.WebView
import android.webkit.WebViewClient
import android.widget.Button
import android.widget.EditText
import android.widget.LinearLayout
import android.widget.TextView
import androidx.webkit.WebViewCompat
import androidx.webkit.WebViewFeature

/**
 * apksim://webview: a page from memory (loadDataWithBaseURL) in a WebView, under four lines that say what the app heard
 * of it: the clients' calls, the title and progress, what the page's script got from a @JavascriptInterface while it
 * waited, and evaluateJavascript's answer. The page is green with a colour in each corner. ?url=URL loads that instead,
 * ?input a long page with a button, four fields and a list that scrolls, which says in the "bridge" line what it was given,
 * ?link=URL a green page that is a link there, ?login a page and a native form with the same labels.
 * With &profile=NAME the page is in that AndroidX profile. With &hidden the view is not shown, with &throws the app throws when asked
 * about the link.
 * Drives scripts/webview-check.py; WebViewPageTest gives [WebViewActivity] pages of its own (the extra "blank").
 */
class WebViewActivity : Activity() {
  lateinit var web: WebView
    private set

  private lateinit var bridge: TextView

  private inner class Bridge {
    @JavascriptInterface
    fun ask(count: Int, what: String): String = "$what $count"

    @JavascriptInterface
    fun say(what: String) = web.post { bridge.text = "bridge: $what" }
  }

  @SuppressLint("SetJavaScriptEnabled")
  override fun onCreate(savedInstanceState: Bundle?) {
    super.onCreate(savedInstanceState)
    fun line(text: String) = TextView(this).apply { this.text = text; textSize = 14f; setPadding(24, 4, 24, 4) }
    val page = line("page:")
    val title = line("title:")
    bridge = line("bridge:")
    val answer = line("evaluate:")
    web = WebView(this)
    intent.data?.getQueryParameter("profile")?.let {
      if (!WebViewFeature.isFeatureSupported(WebViewFeature.MULTI_PROFILE)) {
        setContentView(line("WebView profiles unavailable"))
        return
      }
      WebViewCompat.setProfile(web, it)
    }
    web.settings.javaScriptEnabled = true
    web.addJavascriptInterface(Bridge(), "app")
    web.webViewClient = object : WebViewClient() {
      override fun shouldOverrideUrlLoading(view: WebView, request: WebResourceRequest): Boolean {
        if (intent.data?.getQueryParameter("throws") != null) throw IllegalStateException("thrown by shouldOverrideUrlLoading")
        return false
      }

      override fun onPageStarted(view: WebView, url: String, favicon: Bitmap?) {
        page.append(" started")
      }

      override fun onPageFinished(view: WebView, url: String) {
        page.append(" finished")
        if (intent.data?.getQueryParameter("input") == null) view.evaluateJavascript("document.body ? document.body.getAttribute('data-app') : null") { bridge.text = "bridge: $it" }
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
    val login = intent.data?.getQueryParameter("login") != null
    setContentView(LinearLayout(this).apply {
      orientation = LinearLayout.VERTICAL
      fitsSystemWindows = true
      for (v in listOf(page, title, bridge, answer)) addView(v, LinearLayout.LayoutParams(MATCH_PARENT, WRAP_CONTENT))
      addView(web, LinearLayout.LayoutParams(MATCH_PARENT, 0, 1f))
      if (login) {
        val user = EditText(context).apply { hint = "Username" }
        if (intent.data?.getQueryParameter("login") == "child") web.addView(user) else addView(user)
        addView(Button(context).apply {
          text = "Sign in"
          setOnClickListener { text = "App signed in as ${user.text}" }
        })
      }
    })
    if (intent.getBooleanExtra("blank", false)) return
    val url = intent.data?.getQueryParameter("url")
    if (intent.data?.getQueryParameter("hidden") != null) web.visibility = View.INVISIBLE
    val link = intent.data?.getQueryParameter("link")
    val html = when {
      login -> LOGIN
      intent.data?.getQueryParameter("input") != null -> INPUT
      link != null -> LINK.format(link)
      else -> PAGE
    }
    if (url != null) web.loadUrl(url) else web.loadDataWithBaseURL(BASE, html, "text/html", "utf-8", null)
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

    const val LINK = "<!doctype html><body style='background:#00cc00'><a href='%s' style='position:fixed;inset:0'></a>"

    const val LOGIN = """<!doctype html><input aria-label="Username" oninput="statusLine.textContent='Page filled'">
      <button onclick="statusLine.textContent='Page submitted'">Sign in</button><p id="statusLine">Page untouched</p>"""

    /** Places in CSS pixels: the button at y 20 to 60, the field to 120, the password to 180, the list 200 to 300, a code of
     * four letters that goes on to a PIN by itself to 360, the PIN to 420; 2000 high. */
    val INPUT = """
      <!doctype html>
      <html><head><meta name="viewport" content="width=device-width, initial-scale=1"><title>apksim WebView input</title>
      <style>
        html, body { margin: 0; height: 2000px; background: linear-gradient(#ffffff, #000000); font: 16px sans-serif; }
        body > * { position: absolute; left: 20px; width: 300px; height: 40px; box-sizing: border-box; }
      </style></head>
      <body>
        <button style="top:20px" onclick="taps++; say()">tap</button><input id="text" style="top:80px"><input id="secret" type="password" style="top:140px">
        <div id="list" style="top:200px;height:100px;overflow:auto;background:#ffcc00"><div style="height:600px">list</div></div>
        <input id="code" maxlength="4" style="top:320px" oninput="if (value.length === 4) { wait(300); of('pin').focus() }"><input id="pin" type="password" inputmode="text" style="top:380px">
        <iframe sandbox="" style="left:330px;top:20px;width:70px;border:0" srcdoc="<body style='margin:0'><input type=password style='width:70px;height:40px;box-sizing:border-box'>"></iframe><div id="closed" style="left:330px;top:80px;width:70px"></div><iframe sandbox="allow-scripts" style="left:330px;top:140px;width:70px;border:0" srcdoc="<body style='margin:0;display:flex'><input type=password style='width:35px;height:40px;box-sizing:border-box'><input style='width:35px;height:40px;box-sizing:border-box'>"></iframe>
        <script>
          let taps = 0;
          const of = id => document.getElementById(id);
          function say() {
            app.say(`taps ${'$'}{taps}, text ${'$'}{of('text').value}, secret ${'$'}{of('secret').value.length}, at ${'$'}{Math.round(scrollY)}, list ${'$'}{Math.round(of('list').scrollTop)}, code ${'$'}{of('code').value}, pin ${'$'}{of('pin').value.length}`);
          }
          function wait(ms) { for (const t = Date.now(); Date.now() < t + ms;); }  // a page that takes its time
          of('closed').attachShadow({mode: 'closed'}).innerHTML = "<input type=password style='width:70px;height:40px;box-sizing:border-box'>";
          for (const type of ['input', 'scroll']) addEventListener(type, say, true);
          addEventListener('keydown', e => { if (e.key === 'Tab') wait(60) });
          say();
        </script>
      </body></html>
    """.trimIndent()
  }
}

package dev.apksim.webviewcheck;

import android.app.Activity;
import android.graphics.Bitmap;
import android.os.Bundle;
import android.os.Looper;
import android.view.KeyEvent;
import android.view.ViewGroup;
import android.webkit.CookieManager;
import android.webkit.JavascriptInterface;
import android.webkit.WebView;
import android.webkit.WebViewClient;
import android.widget.FrameLayout;

public final class Client extends Activity {
  private static final String URL = "https://fixture.invalid/";
  private static final String HTML =
      "<!doctype html><meta name='viewport' content='width=device-width,initial-scale=1'>"
          + "<title>Bridge</title>"
          + "<style>"
          + "html,body{margin:0;padding:0;background:#f4f6f8;font-family:sans-serif}"
          + "#banner{height:120px;background:#cc2244;color:#fff;font-size:24px;display:flex;align-items:center;justify-content:center}"
          + "#btn{display:block;width:90%;height:96px;margin:12px auto;font-size:24px;background:#223344;color:#fff;border:0}"
          + "#inp{display:block;width:86%;height:76px;margin:12px auto;font-size:24px;padding:0 8px;border:3px solid #223344;background:#fff;color:#111}"
          + "#tall{height:2200px;background:linear-gradient(180deg,#1144cc 0%,#dd8811 50%,#118877 100%);color:#fff;padding:24px;font-size:22px}"
          + "</style>"
          + "<div id='banner'>Offline</div>"
          + "<button id='btn' type='button'>Action</button>"
          + "<input id='inp' type='text' autocomplete='off'>"
          + "<div id='tall'>Scrollable content</div>"
          + "<script>"
          + "const banner=document.getElementById('banner');"
          + "document.getElementById('btn').addEventListener('click',()=>{"
          + "  banner.style.background='#119944';banner.textContent='Clicked';"
          + "  requestAnimationFrame(()=>requestAnimationFrame(()=>App.event('clicked')));"
          + "});"
          + "document.getElementById('inp').addEventListener('input',e=>{"
          + "  if(e.target.value==='Hello42'){"
          + "    requestAnimationFrame(()=>requestAnimationFrame(()=>App.event('typed:'+e.target.value)));"
          + "  }"
          + "});"
          + "let reportedScroll=false;"
          + "window.addEventListener('scroll',()=>{"
          + "  if(!reportedScroll && window.scrollY>=120){"
          + "    reportedScroll=true;"
          + "    requestAnimationFrame(()=>requestAnimationFrame(()=>App.event('scrolled:'+Math.round(window.scrollY))));"
          + "  }"
          + "},{passive:true});"
          + "</script>";

  private FrameLayout root;
  private WebView page;
  private boolean destroyed;

  public static final class Echo {
    @JavascriptInterface
    public String reply(String text) {
      return Looper.myLooper() == Looper.getMainLooper() ? "wrong thread" : "echo " + text;
    }

    @JavascriptInterface
    public void event(String what) {
      System.err.println("WebViewCheck event " + what);
    }

    public String hidden() {
      return "hidden";
    }
  }

  private static void check(boolean ok, String what) {
    if (!ok) throw new AssertionError(what);
  }

  @Override
  protected void onCreate(Bundle state) {
    super.onCreate(state);
    var info = WebView.getCurrentWebViewPackage();
    check(info != null && info.versionName != null, "package lookup");
    System.err.println("WebViewCheck package " + info.versionName);
    CookieManager jar = CookieManager.getInstance();
    jar.setAcceptCookie(true);
    jar.setCookie(URL, "theme=green; Path=/");
    jar.setCookie(URL, "private=yes; HttpOnly; Path=/");
    root = new FrameLayout(this);
    setContentView(root);
    page = new WebView(this);
    page.setFocusable(true);
    page.setFocusableInTouchMode(true);
    root.addView(
        page,
        new FrameLayout.LayoutParams(
            ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT));
    page.getSettings().setJavaScriptEnabled(true);
    page.getSettings().setBlockNetworkLoads(true);
    page.addJavascriptInterface(new Echo(), "App");
    page.setWebViewClient(
        new WebViewClient() {
          boolean started;

          @Override
          public void onPageStarted(WebView view, String url, Bitmap icon) {
            started = true;
          }

          @Override
          public void onPageFinished(WebView view, String url) {
            check(started, "missing page start");
            view.evaluateJavascript(
                "document.cookie='fromjs=yes; Path=/';"
                    + "[document.title, App.reply('你好'), typeof App.hidden,"
                    + " document.cookie.includes('theme=green'), document.cookie.includes('private=')]",
                value -> {
                  check(Looper.myLooper() == Looper.getMainLooper(), "callback thread");
                  check(
                      "[\"Bridge\",\"echo 你好\",\"undefined\",true,false]".equals(value),
                      "script " + value);
                  String cookies = jar.getCookie(URL);
                  check(
                      cookies != null
                          && cookies.contains("fromjs=yes")
                          && cookies.contains("private=yes"),
                      "cookies");
                  jar.removeAllCookies(
                      removed ->
                          view.evaluateJavascript(
                              "document.cookie.length",
                              length -> {
                                check(removed && "0".equals(length), "clear cookies");
                                view.evaluateJavascript(
                                    "new Promise(r=>requestAnimationFrame(()=>requestAnimationFrame(()=>r(innerWidth+','+innerHeight))))",
                                    dims -> {
                                      int[] loc = new int[2];
                                      view.getLocationOnScreen(loc);
                                      float density = getResources().getDisplayMetrics().density;
                                      System.err.println(
                                          "WebViewCheck ready "
                                              + loc[0]
                                              + " "
                                              + loc[1]
                                              + " "
                                              + view.getWidth()
                                              + " "
                                              + view.getHeight()
                                              + " "
                                              + density);
                                    });
                              }));
                });
          }
        });
    page.loadDataWithBaseURL(URL, HTML, "text/html", "UTF-8", null);
  }

  @Override
  public boolean dispatchKeyEvent(KeyEvent event) {
    if (event.getKeyCode() == KeyEvent.KEYCODE_F1 && event.getAction() == KeyEvent.ACTION_DOWN) {
      if (!destroyed && page != null) {
        destroyed = true;
        page.removeJavascriptInterface("App");
        root.removeView(page);
        page.destroy();
        System.err.println("WebViewCheck passed");
      }
      return true;
    }
    return super.dispatchKeyEvent(event);
  }
}

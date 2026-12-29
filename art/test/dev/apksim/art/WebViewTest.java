package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import dev.apksim.webview.Mac;
import java.net.InetAddress;
import java.net.ServerSocket;
import java.net.SocketTimeoutException;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.List;
import java.util.concurrent.TimeUnit;
import java.util.function.BooleanSupplier;

/** Real offline pages driven through the guest WebView and its main looper. No app window. */
public final class WebViewTest {
  private final Vm vm;
  private final Web web;

  private WebViewTest(Path compose) throws Exception {
    vm = new Vm(compose == null ? List.of() : Apk.read(compose).files(), "fixture");
    vm.offlineWebView = true;
    vm.network = vm.networkAllowed = false;
    vm.framework.launch("Landroid/app/Activity;");
    Obj activity = vm.framework.stack.element().activity;
    Obj peer = vm.construct("Landroid/webkit/WebView;", "(Landroid/content/Context;)V", activity);
    vm.call(activity, "setContentView", "(Landroid/view/View;)V", peer);
    vm.framework.tick();
    web = (Web) peer.data;
  }

  private void until(BooleanSupplier ready, String what) throws Exception {
    long end = System.nanoTime() + TimeUnit.SECONDS.toNanos(15);
    while (!ready.getAsBoolean()) {
      if (System.nanoTime() >= end) throw new AssertionError("WebView timeout: " + what + ", title=" + web.getTitle());
      vm.framework.tick();
      Thread.sleep(5);
    }
  }

  private void settle() throws Exception { until(() -> !Mac.loading(), "settle"); }

  private String eval(String script) throws Exception {
    String[] out = {null};
    Obj cb = vm.valueObject("Landroid/webkit/ValueCallback;");
    cb.data = new Dynamic.Target() {
      @Override public boolean matches(String key) { return key.startsWith("onReceiveValue("); }
      @Override public Object call(Vm ignored, String key, Object[] words) { out[0] = (String) words[1]; return null; }
    };
    web.evaluateJavascript(script, cb);
    until(() -> out[0] != null, "eval " + script);
    return out[0];
  }

  private static void expect(String expected, String actual) {
    if (!expected.equals(actual)) throw new AssertionError("Expected " + expected + ", got " + actual);
  }

  private boolean center(int color) {
    var image = vm.framework.render();
    try { return image.getRGB(image.getWidth() / 2, image.getHeight() / 2) == color; }
    finally { image.flush(); }
  }

  private void check(boolean compose) throws Exception {
    vm.call(web.getSettings(), "setJavaScriptEnabled", "(Z)V", 1);
    expect("3", eval("1 + 2"));
    if (web.getUrl() != null || web.canGoBack()) throw new AssertionError("initial script added a page");
    web.loadUrl("about:blank");
    settle();
    expect("\"about:blank\"", eval("location.href"));
    web.loadData("PHA+YmFzZTY0PC9wPg==", "text/html", "base64");
    settle();
    expect("\"base64\"", eval("document.body.textContent"));
    vm.call(web.getSettings(), "setJavaScriptEnabled", "(Z)V", 0);
    String html = """
        <!doctype html><meta name="viewport" content="width=device-width,initial-scale=1"><title>plain</title>
        <style>body{margin:0;height:3000px;background:#00cc00} input{position:absolute;left:0;top:0;width:200px;height:60px}</style>
        <input id="box" onclick="document.body.style.background='#ff0000'">
        <script>document.title='scripted'</script>
        """;
    web.loadData(html, "text/html", "utf-8");
    if (!Mac.loading()) throw new AssertionError("missing load");
    settle();
    expect("plain", web.getTitle());
    until(() -> center(0xff00cc00), "script-disabled frame");
    expect("null", eval("1+1"));
    vm.call(web.getSettings(), "setJavaScriptEnabled", "(Z)V", 1);
    try (ServerSocket trap = new ServerSocket(0, 8, InetAddress.getByName("127.0.0.1"))) {
      String url = "http://127.0.0.1:" + trap.getLocalPort() + "/";
      web.loadDataWithBaseURL(url, html + "<img src='" + url + "'>", "text/html", "utf-8", null);
      settle();
      expect("scripted", web.getTitle());
      expect("\"about:blank\"", eval("location.href"));
      expect("4", eval("2+2"));
      eval("fetch('" + url + "fetch').catch(()=>{});0");
      web.onSizeChanged(360, 280, web.width, web.height);
      expect("[180,140]", eval("[innerWidth,innerHeight]"));
      web.onSizeChanged(web.width, web.height, 360, 280);
      web.onTouchEvent(Motion.make(vm, 0, 1, 1, 80, 50));
      web.onTouchEvent(Motion.make(vm, 1, 1, 2, 80, 50));
      settle();
      expect("\"box\"", eval("document.activeElement.id"));
      until(() -> center(0xffff0000), "tap frame");
      if (!web.onCheckIsTextEditor()) throw new AssertionError("no editor");
      Obj ic = (Obj) web.onCreateInputConnection(null);
      vm.call(ic, "commitText", "(Ljava/lang/CharSequence;I)Z", "typed123", 1);
      settle();
      expect("\"typed123\"", eval("document.querySelector('input').value"));
      web.onKeyDown(67, Keys.make(vm, 0, 67, 0));
      web.onKeyUp(67, Keys.make(vm, 1, 67, 0));
      settle();
      expect("\"typed12\"", eval("document.querySelector('input').value"));
      web.onTouchEvent(Motion.make(vm, 0, 3, 3, 150, 600));
      web.onTouchEvent(Motion.make(vm, 2, 3, 4, 150, 200));
      web.onTouchEvent(Motion.make(vm, 1, 3, 5, 150, 200));
      settle();
      if (web.scrollY <= 0 || Double.parseDouble(eval("scrollY")) <= 0) throw new AssertionError("drag did not scroll");
      web.loadUrl(url);
      settle();
      expect("null", eval("document.title"));
      web.goBack();
      settle();
      expect("scripted", web.getTitle());
      if (!Integer.valueOf(0).equals(vm.call(ic, "commitText", "(Ljava/lang/CharSequence;I)Z", "stale", 1)))
        throw new AssertionError("old connection accepted input");
      web.onTouchEvent(Motion.make(vm, 0, 6, 6, 80, 50));
      web.onTouchEvent(Motion.make(vm, 1, 6, 7, 80, 50));
      settle();
      Obj next = (Obj) web.onCreateInputConnection(null);
      vm.call(next, "commitText", "(Ljava/lang/CharSequence;I)Z", "new", 1);
      settle();
      expect("\"new\"", eval("document.querySelector('input').value"));
      eval("location.href='" + url + "navigate';0");
      trap.setSoTimeout(300);
      try (var unexpected = trap.accept()) {
        throw new AssertionError("offline page reached loopback");
      } catch (SocketTimeoutException expected) {}
      expect("\"about:blank\"", eval("location.href"));
      if (Mac.require().name().equals("webkit-macos")) {
        String base = "https://127.0.0.1:" + trap.getLocalPort() + "/path/";
        web.loadDataWithBaseURL(base, "<img src='image'><script>fetch('relative').catch(()=>{})</script>",
            "text/html", "utf-8", null);
        settle();
        expect("\"" + base + "\"", eval("location.href"));
        expect("about:blank", web.getUrl());
        eval("location.href='navigate';0");
        try (var unexpected = trap.accept()) {
          throw new AssertionError("offline HTTPS base contacted loopback");
        } catch (SocketTimeoutException expected) {}
        expect("\"" + base + "\"", eval("location.href"));
        web.loadDataWithBaseURL("file:///android_asset/", "<p>text</p>", "text/html", "utf-8", null);
        settle();
        expect("\"about:blank\"", eval("location.href"));
      }
    }
    if (compose) {
      String type = "Ldev/apksim/composeapp/WebViewActivity$Bridge;";
      web.addJavascriptInterface(vm.allocate(type), "app");
      web.loadData("<script>document.title=app.ask(3,'answered')</script>", "text/html", null);
      settle();
      expect("answered 3", web.getTitle());
      expect("\"undefined\"", eval("typeof app.getClass"));
      web.removeJavascriptInterface("app");
      expect("\"again 4\"", eval("app.ask(4,'again')"));
      web.reload();
      settle();
      expect("\"undefined\"", eval("typeof app"));
    }
    web.destroy();
    if (Mac.loading()) throw new AssertionError("still busy after destroy");
  }

  public static void main(String[] args) throws Exception {
    Path apk = Path.of("testapks/composeapp/app/build/outputs/apk/debug/app-debug.apk");
    boolean compose = Files.isRegularFile(apk);
    Mac.require();
    WebViewTest test = new WebViewTest(compose ? apk : null);
    try (var threads = test.vm.threads) {
      test.check(compose);
    } finally {
      Mac.reset();
    }
    System.out.println("ART offline WebView passed (Compose bridge checked: " + compose + ")");
  }
}

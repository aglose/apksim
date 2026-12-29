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

  private void shortcut(int code) throws Exception {
    if (!web.onKeyDown(code, Keys.make(vm, 0, code, 0x1000))) throw new AssertionError("unhandled shortcut " + code);
    web.onKeyUp(code, Keys.make(vm, 1, code, 0x1000));
    settle();
  }

  private void clipboard() throws Exception {
    Object board = vm.call(web.context, "getSystemService", "(Ljava/lang/String;)Ljava/lang/Object;", "clipboard");
    vm.call(board, "setText", "(Ljava/lang/CharSequence;)V", "guest");
    shortcut(29); // Ctrl+A
    shortcut(31); // Ctrl+C
    expect("typed12", (String) vm.call(board, "getText", "()Ljava/lang/CharSequence;"));
    vm.call(board, "setText", "(Ljava/lang/CharSequence;)V", "pasted ✓");
    shortcut(50); // Ctrl+V reads the guest's new clip
    expect("\"pasted ✓\"", eval("document.activeElement.value"));
    vm.call(board, "setText", "(Ljava/lang/CharSequence;)V", "before cut");
    shortcut(29);
    shortcut(52); // Ctrl+X
    expect("\"\"", eval("document.activeElement.value"));
    expect("pasted ✓", (String) vm.call(board, "getText", "()Ljava/lang/CharSequence;"));
    vm.call(board, "clearPrimaryClip", "()V");
    shortcut(50);
    expect("\"\"", eval("document.activeElement.value"));
  }

  private int centerPixel() {
    var image = vm.framework.render();
    try { return image.getRGB(image.getWidth() / 2, image.getHeight() / 2); }
    finally { image.flush(); }
  }

  private boolean center(int color) { return centerPixel() == color; }

  private boolean darkCenter() {
    int c = centerPixel();
    return (c >>> 24) == 255 && (c >> 16 & 255) < 80 && (c >> 8 & 255) < 80 && (c & 255) < 80;
  }

  private void darkening() throws Exception {
    vm.framework.context.nightMode = 0x10;
    Themes.set((Obj) web.context, A.Theme_DeviceDefault);
    vm.call(web.getSettings(), "setJavaScriptEnabled", "(Z)V", 1);
    web.loadData("<!doctype html><p>Plain text</p>", "text/html", null);
    settle();
    expect("true", eval("matchMedia('(prefers-color-scheme: dark)').matches"));
    expect("\"rgb(0, 0, 0)\"", eval("getComputedStyle(document.body).color"));
    until(() -> center(0xffffffff), "plain page");
    vm.call(web.getSettings(), "setAlgorithmicDarkeningAllowed", "(Z)V", 1);
    if (!Integer.valueOf(1).equals(vm.call(web.getSettings(), "isAlgorithmicDarkeningAllowed", "()Z")))
      throw new AssertionError("darkening setting was not retained");
    settle();
    expect("\"dark\"", eval("getComputedStyle(document.documentElement).colorScheme"));
    expect("\"rgb(255, 255, 255)\"", eval("getComputedStyle(document.body).color"));
    until(this::darkCenter, "dark plain page");
    vm.call(web.getSettings(), "setAlgorithmicDarkeningAllowed", "(Z)V", 0);
    settle();
    until(() -> center(0xffffffff), "plain page after opt-out");

    var settings = (Web.Settings) web.getSettings().data;
    Thread worker = new Thread(() -> settings.setAlgorithmicDarkeningAllowed(true), "apksim-test-web-settings");
    worker.start();
    worker.join();
    if (!settings.isAlgorithmicDarkeningAllowed() || Mac.loading())
      throw new AssertionError("worker must defer page work to the main looper");
    vm.framework.tick();
    settle();
    expect("\"dark\"", eval("getComputedStyle(document.documentElement).colorScheme"));
    eval("document.body.style.backgroundColor='#abcdef';0");
    expect("\"normal\"", eval("getComputedStyle(document.documentElement).colorScheme"));
    until(() -> center(0xffabcdef), "late author background");

    web.loadData("<div id='host'></div><script>document.getElementById('host').attachShadow({mode:'open'})"
        + ".innerHTML='<style>p{background:white}</style><p>Label</p>'</script>", "text/html", null);
    settle();
    expect("\"rgb(0, 0, 0)\"", eval("getComputedStyle(document.getElementById('host').shadowRoot.querySelector('p')).color"));
    web.loadData("<p>Plain before insertion</p>", "text/html", null);
    settle();
    expect("\"dark\"", eval("getComputedStyle(document.documentElement).colorScheme"));
    eval("document.body.insertAdjacentHTML('beforeend','<section><app-label></app-label></section>');0");
    expect("\"normal\"", eval("getComputedStyle(document.documentElement).colorScheme"));

    web.loadData("<style>body{background:#123456}</style><p>Styled</p>", "text/html", null);
    settle();
    expect("\"normal\"", eval("getComputedStyle(document.documentElement).colorScheme"));
    until(() -> center(0xff123456), "author background");
    web.loadData("<meta name='color-scheme' content='only light'><p>Light only</p>", "text/html", null);
    settle();
    until(() -> center(0xffffffff), "author opted out");

    vm.call(web.getSettings(), "setJavaScriptEnabled", "(Z)V", 0);
    web.loadData("<title>plain</title><script>document.title='ran'</script>", "text/html", null);
    settle();
    expect("plain", web.getTitle());
    until(this::darkCenter, "dark with page scripts disabled");

    vm.framework.context.nightMode = 0x20;
    Themes.set((Obj) web.context, A.Theme_DeviceDefault_Light_DarkActionBar);
    vm.call(web.getSettings(), "setJavaScriptEnabled", "(Z)V", 1);
    web.loadData("<p>Light context</p>", "text/html", null);
    settle();
    expect("false", eval("matchMedia('(prefers-color-scheme: dark)').matches"));
    until(() -> center(0xffffffff), "light view in night mode");

    // An overlay alone has no isLightTheme value. Night mode is not a dark theme declaration.
    vm.call(Themes.of(vm, (Obj) web.context).peer(), "setTo", "(" + Themes.THEME + ")V", new Themes().peer());
    Themes.set((Obj) web.context, A.Widget_Material_Toolbar_Button_Navigation);
    if (new Attrs(vm, (Obj) web.context, null, 0, 0).has(0x01010590)) throw new AssertionError("expected no isLightTheme");
    web.loadData("<p>Unspecified theme</p>", "text/html", null);
    settle();
    expect("false", eval("matchMedia('(prefers-color-scheme: dark)').matches"));
    until(() -> center(0xffffffff), "unresolved isLightTheme");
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
      clipboard();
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
    if (Mac.require().name().equals("webkit-macos")) darkening();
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

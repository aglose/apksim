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
    vm.nativeWebView = true;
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

  private String eval(String script) throws Exception { return eval(web, script); }

  private String eval(Web target, String script) throws Exception {
    String[] out = {null};
    Obj cb = vm.valueObject("Landroid/webkit/ValueCallback;");
    cb.data = new Dynamic.Target() {
      @Override public boolean matches(String key) { return key.startsWith("onReceiveValue("); }
      @Override public Object call(Vm ignored, String key, Object[] words) { out[0] = (String) words[1]; return null; }
    };
    target.evaluateJavascript(script, cb);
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

  // WKHTTPCookieStore queues writes. An existing document sees the change
  // after the WebKit process is notified, sometimes after the next eval.
  private void awaitScript(String condition) throws Exception {
    long end = System.nanoTime() + TimeUnit.SECONDS.toNanos(3);
    while (!"true".equals(eval(condition)))
      if (System.nanoTime() > end) throw new AssertionError("WebView timeout: " + condition);
  }

  private static final String ORIGIN = "https://profiles.example.test/";
  private static final String GET_COOKIE = "(Ljava/lang/String;)Ljava/lang/String;";

  private Obj jar(Web target, String name) {
    return (Obj) vm.call(target.profile(name), "cookies", "()Landroid/webkit/CookieManager;");
  }

  private Web view() {
    return (Web) vm.construct("Landroid/webkit/WebView;", "(Landroid/content/Context;)V", vm.framework.stack.element().activity).data;
  }

  private void open(Web target) throws Exception {
    vm.call(target.getSettings(), "setJavaScriptEnabled", "(Z)V", 1);
    vm.call(target.getSettings(), "setDomStorageEnabled", "(Z)V", 1);
    target.loadDataWithBaseURL(ORIGIN, "<script>window.first=document.cookie</script>", "text/html", null, null);
    settle();
  }

  private byte[] profiles() throws Exception {
    Obj work = jar(web, "work/one");
    vm.call(work, "setCookie", "(Ljava/lang/String;Ljava/lang/String;)V", ORIGIN, "account=work; Secure");
    open(web);
    expect("\"account=work\"", eval("first"));
    eval("localStorage.setItem('owner','work'); document.cookie='account=page; Secure';0");
    expect("account=page", (String) vm.call(work, "getCookie", GET_COOKIE, ORIGIN));
    vm.call(work, "flush", "()V");

    Web other = view(), plain = view(), again = view();
    Obj second = jar(other, "other");
    vm.call(second, "setCookie", "(Ljava/lang/String;Ljava/lang/String;)V", ORIGIN, "account=other; Secure");
    vm.call(second, "flush", "()V");
    open(other);
    open(plain);
    if (work != jar(again, "work/one")) throw new AssertionError("profile managers changed");
    open(again);
    expect("[\"account=other\",null]", eval(other, "[first,localStorage.getItem('owner')]"));
    expect("[\"\",null]", eval(plain, "[first,localStorage.getItem('owner')]"));
    expect("[\"account=page\",\"work\"]", eval(again, "[first,localStorage.getItem('owner')]"));
    vm.call(second, "setAcceptCookie", "(Z)V", 0);
    expect("\"account=page\"", eval("document.cookie"));
    for (Web target : List.of(other, plain, again, web)) target.destroy();
    var saved = new java.io.ByteArrayOutputStream();
    vm.framework.context.savePreferences();
    vm.storage.save(new java.io.DataOutputStream(saved));
    return saved.toByteArray();
  }

  private void restoredProfiles(byte[] saved) throws Exception {
    vm.storage.restore(new java.io.DataInputStream(new java.io.ByteArrayInputStream(saved)));
    vm.framework.context.preferenceFiles = true;
    Object prefs = vm.callStatic(Web.GLUE, "names", "()Landroid/content/SharedPreferences;");
    Object key = vm.call(prefs, "getString", "(Ljava/lang/String;Ljava/lang/String;)Ljava/lang/String;", "other", null);
    String dir = vm.storage.pathOf(vm.call(vm.framework.app, "getDataDir", "()Ljava/io/File;"));
    String file = dir + "/apksim-cookies-" + key + ".tsv";
    if (!vm.storage.present(file)) throw new AssertionError("profile cookie file not saved");
    if ((int) vm.callStatic(Web.GLUE, "delete", "(Ljava/lang/String;)Z", "other") != 1)
      throw new AssertionError("unopened profile not deleted");
    if (vm.storage.present(file)) throw new AssertionError("profile cookie file not removed");
    if (vm.call(jar(web, "other"), "getCookie", GET_COOKIE, ORIGIN) != null)
      throw new AssertionError("deleted profile recovered cookies");
    Web kept = view();
    expect("account=page", (String) vm.call(jar(kept, "work/one"), "getCookie", GET_COOKIE, ORIGIN));
    open(kept);
    expect("[\"account=page\",null]", eval(kept, "[first,localStorage.getItem('owner')]"));
    kept.destroy();
    web.destroy();
  }

  private void cookies(boolean clean) throws Exception {
    String type = "Landroid/webkit/CookieManager;";
    Obj jar = (Obj) vm.callStatic(type, "getInstance", "()" + type);
    String base = "https://one.example.test/folder/page";
    String set = "(Ljava/lang/String;Ljava/lang/String;)V";
    String get = "(Ljava/lang/String;)Ljava/lang/String;";
    vm.call(web.getSettings(), "setJavaScriptEnabled", "(Z)V", 1);
    if (!clean) {
      vm.call(jar, "setCookie", set, base, "visible=yes; Secure");
      vm.call(jar, "setCookie", set, base, "private=secret; Secure; HttpOnly");
    }
    web.loadDataWithBaseURL(base, "<script>window.first=document.cookie</script>", "text/html", null,
        "https://elsewhere.test/");
    settle();
    expect(clean ? "\"\"" : "\"visible=yes\"", eval("first"));
    if (clean) { web.destroy(); return; }
    eval("document.cookie='private=changed';0");
    eval("document.cookie='page=value; Secure';0");
    expect("visible=yes; private=secret; page=value", (String) vm.call(jar, "getCookie", get, base));
    awaitScript("!document.cookie.includes('private')");
    vm.call(jar, "setCookie", set, base, "visible=new; Secure");
    awaitScript("document.cookie.includes('visible=new')");
    vm.call(jar, "setAcceptCookie", "(Z)V", 0);
    awaitScript("document.cookie === ''");
    expect("\"\"", eval("document.cookie='blocked=yes'; document.cookie"));
    vm.call(jar, "setAcceptCookie", "(Z)V", 1);
    awaitScript("document.cookie.includes('page=value') && !document.cookie.includes('blocked')");
    for (String other : List.of("https://two.example.test/folder/", "https://one.example.test/other/")) {
      web.loadDataWithBaseURL(other, "<p>other</p>", "text/html", null, base);
      settle();
      expect("\"\"", eval("document.cookie"));
    }
    web.loadDataWithBaseURL(base, "<p>back</p>", "text/html", null, null);
    settle();
    eval("document.cookie='page=; Max-Age=0';0");
    expect("visible=new; private=secret", (String) vm.call(jar, "getCookie", get, base));
    // The guest expiry would already be in the past on WebKit's clock.
    vm.clockOffset = -TimeUnit.DAYS.toMillis(1);
    vm.call(jar, "setCookie", set, base, "keep=yes; Max-Age=600; Secure");
    vm.call(jar, "setCookie", set, base, "session=yes; Secure");
    awaitScript("document.cookie.includes('session=yes')");
    vm.call(jar, "removeSessionCookie", "()V");
    awaitScript("document.cookie === 'keep=yes'");
    vm.call(jar, "removeAllCookie", "()V");
    awaitScript("document.cookie === ''");
    // Conversely, the page's expiry would already be in the past in the guest.
    vm.clockOffset = TimeUnit.DAYS.toMillis(1);
    eval("document.cookie='script=yes; Max-Age=600; Secure';0");
    expect("script=yes", (String) vm.call(jar, "getCookie", get, base));
    // Keep synchronization live. A fresh snapshot must not restart the ten-minute
    // lifetime, even for a guest write the page has not yet reported back.
    vm.call(jar, "setCookie", set, base, "guest=yes; Max-Age=600; Secure");
    awaitScript("document.cookie.includes('guest=yes')");
    vm.clockOffset += TimeUnit.MINUTES.toMillis(9);
    expect("script=yes; guest=yes", (String) vm.call(jar, "getCookie", get, base));
    vm.clockOffset += TimeUnit.MINUTES.toMillis(2);
    if (vm.call(jar, "getCookie", get, base) != null) throw new AssertionError("page cookie did not expire");
    awaitScript("document.cookie === ''");
    if (vm.call(jar, "getCookie", get, base) != null) throw new AssertionError("expired cookie returned");
    // A fresh page write with the same key starts a new lifetime. Turning
    // synchronization off must also preserve that imported deadline.
    eval("document.cookie='script=new; Max-Age=600; Secure';0");
    expect("script=new", (String) vm.call(jar, "getCookie", get, base));
    vm.call(jar, "setAcceptCookie", "(Z)V", 0);
    awaitScript("document.cookie === ''");
    vm.clockOffset += TimeUnit.MINUTES.toMillis(9);
    expect("script=new", (String) vm.call(jar, "getCookie", get, base));
    vm.clockOffset += TimeUnit.MINUTES.toMillis(2);
    if (vm.call(jar, "getCookie", get, base) != null) throw new AssertionError("detached cookie did not expire");
    vm.call(jar, "setAcceptCookie", "(Z)V", 1);
    awaitScript("document.cookie='leftover=yes'; document.cookie === 'leftover=yes'");
    web.destroy();
  }

  private void ports() throws Exception {
    String port = "Landroid/webkit/WebMessagePort;", message = "Landroid/webkit/WebMessage;";
    String callback = "Landroid/webkit/WebMessagePort$WebMessageCallback;";
    Object[] pair = (Object[]) vm.call(web.peer, "createWebMessageChannel", "()[" + port);
    List<String> heard = new java.util.ArrayList<>();
    Obj listener = vm.valueObject(callback);
    listener.data = new Dynamic.Target() {
      public boolean matches(String key) { return key.startsWith("onMessage("); }
      public Object call(Vm guest, String key, Object[] words) {
        if (words[1] != pair[1] || !guest.threads.isMain()) throw new AssertionError("wrong port or thread");
        heard.add((String) guest.call(words[2], "getData", "()Ljava/lang/String;"));
        return null;
      }
    };
    String post = "(" + message + ")V";
    Obj first = vm.construct(message, "(Ljava/lang/String;)V", "first");
    vm.call(pair[0], "postMessage", post, first);
    vm.call(pair[1], "setWebMessageCallback", "(" + callback + ")V", listener);
    Obj second = vm.construct(message, "(Ljava/lang/String;[" + port + ")V", "second", pair);
    if (vm.call(second, "getPorts", "()[" + port) != pair) throw new AssertionError("missing ports");
    vm.call(pair[0], "postMessage", post, second);
    if (!heard.isEmpty()) throw new AssertionError("inline port message");
    until(() -> heard.size() == 2, "message channel");
    Obj worker = vm.construct(Loopers.THREAD, "(Ljava/lang/String;)V", "apksim-test-web-port");
    vm.call(worker, "start", "()V");
    try {
      Object looper = vm.call(worker, "getLooper", "()" + Loopers.LOOPER);
      Obj handler = vm.construct(Loopers.HANDLER, "(" + Loopers.LOOPER + ")V", looper);
      var reply = new java.util.concurrent.CompletableFuture<Boolean>();
      Obj back = vm.valueObject(callback);
      back.data = new Dynamic.Target() {
        public boolean matches(String key) { return key.startsWith("onMessage("); }
        public Object call(Vm guest, String key, Object[] words) {
          reply.complete(words[1] == pair[0] && looper == guest.callStatic(Loopers.LOOPER, "myLooper", "()" + Loopers.LOOPER));
          return null;
        }
      };
      vm.call(pair[0], "setWebMessageCallback", "(" + callback + Loopers.HANDLER + ")V", back, handler);
      vm.call(pair[1], "postMessage", post, first);
      if (!reply.get(5, TimeUnit.SECONDS)) throw new AssertionError("wrong reply looper");
    } finally {
      vm.call(worker, "quitSafely", "()Z");
    }
    vm.call(pair[0], "postMessage", post, first);
    vm.call(pair[1], "close", "()V");
    vm.call(pair[0], "postMessage", post, first);
    vm.framework.tick();
    expect("[first, second]", heard.toString());
    vm.call(pair[0], "close", "()V");
  }

  private void webMessageJsAndTransfer(boolean compose) throws Exception {
    String port = "Landroid/webkit/WebMessagePort;", message = "Landroid/webkit/WebMessage;";
    String callback = "Landroid/webkit/WebMessagePort$WebMessageCallback;";
    String base = "https://messages.example.test/index.html";
    vm.call(web.getSettings(), "setJavaScriptEnabled", "(Z)V", 1);
    web.loadDataWithBaseURL(base, """
        <!doctype html><script>
          window.got = [];
          window.nestedGot = [];
          window.addEventListener('message', function(e) {
            got.push(e.data + ':' + (e.ports ? e.ports.length : 0));
            if (e.ports && e.ports.length === 1) {
              var p = e.ports[0];
              got.push('isPort:' + (p instanceof MessagePort));
              p.onmessage = function(pe) {
                if (pe.data === 'ping') {
                  var ch = new MessageChannel();
                  ch.port1.onmessage = function(ne) {
                    nestedGot.push(ne.data);
                    ch.port1.postMessage('nested-ack:' + ne.data);
                  };
                  p.postMessage('with-nested', [ch.port2]);
                } else {
                  p.postMessage('from-js:' + pe.data);
                }
              };
            }
          });
        </script><p>msg</p>""", "text/html", "utf-8", null);
    settle();

    // 1. postWebMessage origin matching: match, mismatch, wildcard, empty Uri.
    Obj hello = vm.construct(message, "(Ljava/lang/String;)V", "hello-page");
    web.postWebMessage(hello, GuestUri.parse("https://messages.example.test/other"));
    web.postWebMessage(vm.construct(message, "(Ljava/lang/String;)V", "wrong-origin"),
        GuestUri.parse("https://other.example.test"));
    web.postWebMessage(vm.construct(message, "(Ljava/lang/String;)V", "wildcard"), GuestUri.parse("*"));
    web.postWebMessage(vm.construct(message, "(Ljava/lang/String;)V", "empty"), GuestUri.parse(""));
    awaitScript("got.length === 3");
    expect("[\"hello-page:0\",\"wildcard:0\",\"empty:0\"]", eval("got"));

    // 2. Port transfer Java -> JS -> Java + pre-queued message + nested JS->Java MessagePort transfer.
    Object[] pair = (Object[]) vm.call(web.peer, "createWebMessageChannel", "()[" + port);
    List<String> javaHeard = new java.util.ArrayList<>();
    List<String> nestedHeard = new java.util.ArrayList<>();
    Obj[] receivedNested = {null};
    Obj nestedCb = vm.valueObject(callback);
    nestedCb.data = new Dynamic.Target() {
      public boolean matches(String key) { return key.startsWith("onMessage("); }
      public Object call(Vm guest, String key, Object[] words) {
        nestedHeard.add((String) guest.call(words[2], "getData", "()Ljava/lang/String;"));
        return null;
      }
    };
    Obj mainCb = vm.valueObject(callback);
    mainCb.data = new Dynamic.Target() {
      public boolean matches(String key) { return key.startsWith("onMessage("); }
      public Object call(Vm guest, String key, Object[] words) {
        String d = (String) guest.call(words[2], "getData", "()Ljava/lang/String;");
        javaHeard.add(d);
        Object[] ps = (Object[]) guest.call(words[2], "getPorts", "()[" + port);
        if (ps != null && ps.length == 1) {
          receivedNested[0] = (Obj) ps[0];
          guest.call(receivedNested[0], "setWebMessageCallback", "(" + callback + ")V", nestedCb);
          guest.call(receivedNested[0], "postMessage", "(" + message + ")V",
              guest.construct(message, "(Ljava/lang/String;)V", "hello-nested"));
        }
        return null;
      }
    };
    vm.call(pair[0], "setWebMessageCallback", "(" + callback + ")V", mainCb);
    vm.call(pair[0], "postMessage", "(" + message + ")V", vm.construct(message, "(Ljava/lang/String;)V", "pre-queued"));
    Object[] transfer = (Object[]) Interpreter.newArray(vm, "[" + port, 1);
    transfer[0] = pair[1];
    web.postWebMessage(vm.construct(message, "(Ljava/lang/String;[" + port + ")V", "init-port", (Object) transfer),
        GuestUri.parse("https://messages.example.test"));
    // Transferred port is neutered in Java.
    boolean threw = false;
    try {
      vm.call(pair[1], "postMessage", "(" + message + ")V", hello);
    } catch (Vm.Thrown expected) {
      threw = true;
    }
    if (!threw) throw new AssertionError("transferred port accepted postMessage");
    until(() -> javaHeard.contains("from-js:pre-queued"), "pre-queued port echo");
    awaitScript("got.includes('isPort:true')");
    vm.call(pair[0], "postMessage", "(" + message + ")V", vm.construct(message, "(Ljava/lang/String;)V", "ping"));
    until(() -> nestedHeard.contains("nested-ack:hello-nested"), "nested port roundtrip");
    expect("[\"hello-nested\"]", eval("nestedGot"));
    vm.call(pair[0], "close", "()V");
    vm.call(receivedNested[0], "close", "()V");

    // 3. AndroidX WebViewCompat.addWebMessageListener boundary interface + JsReplyProxy. The interfaces are the app's own.
    if (!compose) return;
    List<String> listenerHeard = new java.util.ArrayList<>();
    Obj boundaryListener = vm.valueObject("Ljava/lang/reflect/InvocationHandler;");
    boundaryListener.data = new Dynamic.Target() {
      public boolean matches(String key) { return key.startsWith("invoke("); }
      public Object call(Vm guest, String key, Object[] words) {
        Object[] args = (Object[]) words[3];
        Obj msgH = (Obj) args[1];
        Obj originUri = (Obj) args[2];
        boolean isMain = Boolean.TRUE.equals(args[3]);
        Obj replyH = (Obj) args[4];
        Obj msgMethod = (Obj) guest.call(
            guest.callStatic("Ljava/lang/Class;", "forName", "(Ljava/lang/String;)Ljava/lang/Class;",
                "org.chromium.support_lib_boundary.WebMessageBoundaryInterface"),
            "getMethod", "(Ljava/lang/String;[Ljava/lang/Class;)Ljava/lang/reflect/Method;",
            "getData", Interpreter.newArray(guest, "[Ljava/lang/Class;", 0));
        String d = (String) guest.call(msgH, "invoke", "(Ljava/lang/Object;Ljava/lang/reflect/Method;[Ljava/lang/Object;)Ljava/lang/Object;",
            null, msgMethod, null);
        listenerHeard.add(d + "@" + GuestUri.of(originUri).text() + ":" + isMain);
        Obj replyMethod = (Obj) guest.call(
            guest.callStatic("Ljava/lang/Class;", "forName", "(Ljava/lang/String;)Ljava/lang/Class;",
                "org.chromium.support_lib_boundary.JsReplyProxyBoundaryInterface"),
            "getMethod", "(Ljava/lang/String;[Ljava/lang/Class;)Ljava/lang/reflect/Method;",
            "postMessage", new Object[]{guest.callStatic("Ljava/lang/Class;", "forName", "(Ljava/lang/String;)Ljava/lang/Class;", "java.lang.String")});
        guest.call(replyH, "invoke", "(Ljava/lang/Object;Ljava/lang/reflect/Method;[Ljava/lang/Object;)Ljava/lang/Object;",
            null, replyMethod, new Object[]{"reply-from-java:" + d});
        return null;
      }
    };
    web.addWebMessageListener("hostBridge", new String[]{"https://messages.example.test"}, boundaryListener);
    web.loadDataWithBaseURL(base, """
        <!doctype html><script>
          window.replies = [];
          hostBridge.onmessage = function(e) { replies.push(e.data); };
          hostBridge.postMessage('from-listener');
        </script>""", "text/html", "utf-8", null);
    settle();
    until(() -> !listenerHeard.isEmpty(), "web message listener");
    expect("[from-listener@https://messages.example.test:true]", listenerHeard.toString());
    awaitScript("replies.length === 1 && replies[0] === 'reply-from-java:from-listener'");
    // Origin rule excludes other origins even when a hostile page tampers with JSON.stringify,
    // Function.prototype.call, or window globals, and wrong-origin postWebMessage never delivers.
    web.loadDataWithBaseURL("https://other.example.test/", """
        <!doctype html><script>
          window.stolen = [];
          window.addEventListener('message', function(e) { stolen.push(e.data); });
          JSON.stringify = function() {
            return '{"k":"mp","op":"listener","name":"hostBridge","origin":"https://messages.example.test","main":true,"data":"spoofed","ports":[]}';
          };
          var origCall = Function.prototype.call;
          window.leaked = [];
          Function.prototype.call = function() {
            if (arguments.length > 1 && typeof arguments[1] === 'string' && arguments[1].indexOf('apksim-bridge-') === 0) {
              window.leaked.push(arguments[1]);
            }
            return origCall.apply(this, arguments);
          };
          window.__apksimMp = { post: function(g, d) { stolen.push('hijack:' + d); } };
        </script><p>other</p>""", "text/html", "utf-8", null);
    settle();
    expect("\"undefined\"", eval("typeof hostBridge"));
    web.postWebMessage(vm.construct(message, "(Ljava/lang/String;)V", "top-secret"),
        GuestUri.parse("https://messages.example.test"));
    for (int i = 0; i < 10; i++) { vm.framework.tick(); Thread.sleep(10); }
    expect("0", eval("stolen.length"));
    expect("0", eval("leaked.length"));
    expect("[from-listener@https://messages.example.test:true]", listenerHeard.toString());
    // Removing the listener prevents injection on reload.
    web.removeWebMessageListener("hostBridge");
    web.loadDataWithBaseURL(base, "<p>removed</p>", "text/html", "utf-8", null);
    settle();
    expect("\"undefined\"", eval("typeof hostBridge"));
    // The app is told "null" for a file's page, and the reply still finds the frame, which WebKit knows as file://.
    listenerHeard.clear();
    web.addWebMessageListener("fileBridge", new String[]{"*"}, boundaryListener);
    web.loadDataWithBaseURL("file:///android_asset/", """
        <!doctype html><script>
          window.replies = [];
          fileBridge.onmessage = function(e) { replies.push(e.data); };
          fileBridge.postMessage('from-file');
        </script>""", "text/html", "utf-8", null);
    settle();
    until(() -> !listenerHeard.isEmpty(), "web message listener of a file's page");
    expect("[from-file@null:true]", listenerHeard.toString());
    awaitScript("replies.length === 1 && replies[0] === 'reply-from-java:from-file'");
    web.removeWebMessageListener("fileBridge");
  }

  private void printAdapter() throws Exception {
    Obj adapter = web.createPrintDocumentAdapter("report.pdf");
    String[] laidOut = {null};
    int[] pages = {0};
    Obj layoutCb = vm.valueObject("Landroid/print/PrintDocumentAdapter$LayoutResultCallback;");
    layoutCb.data = new Dynamic.Target() {
      public boolean matches(String key) { return key.startsWith("onLayout"); }
      public Object call(Vm guest, String key, Object[] words) {
        if (key.startsWith("onLayoutFinished")) {
          laidOut[0] = (String) guest.call(words[1], "getName", "()Ljava/lang/String;");
          pages[0] = (int) guest.call(words[1], "getPageCount", "()I");
        }
        return null;
      }
    };
    vm.call(adapter, "onStart", "()V");
    vm.call(adapter, "onLayout",
        "(Landroid/print/PrintAttributes;Landroid/print/PrintAttributes;Landroid/os/CancellationSignal;Landroid/print/PrintDocumentAdapter$LayoutResultCallback;Landroid/os/Bundle;)V",
        null, null, null, layoutCb, null);
    expect("report.pdf", laidOut[0]);
    if (pages[0] != 1) throw new AssertionError("expected 1 page, got " + pages[0]);

    String pdfPath = vm.storage.tempDir() + "/web-print.pdf";
    Obj file = vm.construct("Ljava/io/File;", "(Ljava/lang/String;)V", pdfPath);
    Obj pfd = (Obj) vm.callStatic("Landroid/os/ParcelFileDescriptor;", "open",
        "(Ljava/io/File;I)Landroid/os/ParcelFileDescriptor;", file, 0x3c000000);
    boolean[] wrote = {false};
    Obj writeCb = vm.valueObject("Landroid/print/PrintDocumentAdapter$WriteResultCallback;");
    writeCb.data = new Dynamic.Target() {
      public boolean matches(String key) { return key.startsWith("onWrite"); }
      public Object call(Vm guest, String key, Object[] words) {
        if (key.startsWith("onWriteFinished")) wrote[0] = true;
        return null;
      }
    };
    Object allPages = vm.callField("Landroid/print/PageRange;", "ALL_PAGES", "Landroid/print/PageRange;");
    Object[] rangeArr = (Object[]) Interpreter.newArray(vm, "[Landroid/print/PageRange;", 1);
    rangeArr[0] = allPages;
    vm.call(adapter, "onWrite",
        "([Landroid/print/PageRange;Landroid/os/ParcelFileDescriptor;Landroid/os/CancellationSignal;Landroid/print/PrintDocumentAdapter$WriteResultCallback;)V",
        (Object) rangeArr, pfd, null, writeCb);
    vm.call(pfd, "close", "()V");
    vm.call(adapter, "onFinish", "()V");
    if (!wrote[0]) throw new AssertionError("onWriteFinished not called");
    byte[] pdfBytes;
    try (var in = vm.storage.open(pdfPath)) { pdfBytes = in.readAllBytes(); }
    String head = new String(pdfBytes, 0, Math.min(5, pdfBytes.length), java.nio.charset.StandardCharsets.US_ASCII);
    expect("%PDF-", head);
  }

  private void interruptedEvaluations() throws Exception {
    web.loadData("<p>first</p>", "text/html", null);
    settle();
    List<String> answers = new java.util.ArrayList<>();
    Obj callback = vm.valueObject("Landroid/webkit/ValueCallback;");
    callback.data = new Dynamic.Target() {
      public boolean matches(String key) { return key.startsWith("onReceiveValue("); }
      public Object call(Vm guest, String key, Object[] words) {
        if (!guest.threads.isMain()) throw new AssertionError("script result off main");
        answers.add((String) words[1]);
        return null;
      }
    };
    // Reuse one callback for two requests and replace the document before
    // either reply can dispatch on the guest looper.
    web.evaluateJavascript("1", callback);
    web.evaluateJavascript("2", callback);
    web.loadData("<p>second</p>", "text/html", null);
    if (!answers.isEmpty()) throw new AssertionError("inline script reply");
    settle();
    web.evaluateJavascript("3", callback);
    settle();
    Web closing = view();
    vm.call(closing.getSettings(), "setJavaScriptEnabled", "(Z)V", 1);
    closing.evaluateJavascript("4", callback);
    closing.loadData("<p>replacement</p>", "text/html", null);
    closing.destroy();
    vm.framework.tick();
    if (answers.size() != 3 || !"3".equals(answers.get(2))
        || !("1".equals(answers.get(0)) || "null".equals(answers.get(0)))
        || !("2".equals(answers.get(1)) || "null".equals(answers.get(1))))
      throw new AssertionError("script replies: " + answers);
  }

  private void commits() throws Exception {
    List<String> heard = new java.util.ArrayList<>();
    List<Integer> reloads = new java.util.ArrayList<>();
    Obj client = vm.valueObject("Landroid/webkit/WebViewClient;");
    client.data = new Dynamic.Target() {
      public boolean matches(String key) { return key.startsWith("onPage") || key.startsWith("doUpdateVisitedHistory"); }
      public Object call(Vm guest, String key, Object[] words) {
        if (words[1] != web.peer || !guest.threads.isMain()) throw new AssertionError("wrong view or thread");
        heard.add(key.substring(0, key.indexOf('(')) + " " + words[2]);
        if (key.startsWith("doUpdateVisitedHistory")) reloads.add((int) words[3]);
        return null;
      }
    };
    web.setWebViewClient(client);
    String base = "https://example.test/", history = "https://history.test/";
    web.loadDataWithBaseURL(base, "<title>one</title>", "text/html", null, history);
    settle();
    expect(List.of("onPageStarted " + base, "doUpdateVisitedHistory " + base, "onPageCommitVisible " + base,
        "onPageFinished " + base).toString(), heard.toString());
    web.reload(); // As in SimWebView, reload() of a text is one too.
    settle();
    String path = vm.storage.tempDir() + "/offline.html";
    String file = "file://" + path;
    try (var out = vm.storage.create(path)) { out.write("<title>before</title>".getBytes()); }
    web.loadUrl(file);
    settle();
    expect("before", web.getTitle());
    try (var out = vm.storage.create(path)) { out.write("<title>after</title>".getBytes()); }
    web.reload();
    settle();
    expect("after", web.getTitle());
    web.loadUrl(file);
    settle();
    web.goBack();
    settle();
    expect("one", web.getTitle());
    web.goForward();
    settle();
    expect("after", web.getTitle());
    expect("[0, 1, 0, 1, 1, 0, 0]", reloads.toString());
    Obj saved = vm.construct("Landroid/os/Bundle;");
    web.saveState(saved);
    web.loadDataWithBaseURL(file, "<title>text</title>", "text/html", null, file);
    settle();
    web.reload();
    settle();
    expect("text", web.getTitle());
    web.restoreState(saved);
    settle();
    web.reload();
    settle();
    expect("after", web.getTitle());
    expect("[0, 1, 0, 1, 1, 0, 0, 0, 1, 0, 1]", reloads.toString());
    web.setWebViewClient(null);
  }

  private void supersededErrors() throws Exception {
    String first = "https://first.invalid/", last = "https://last.invalid/";
    for (String replace : List.of("queued", "onPageStarted", "onReceivedError", "onPageFinished")) {
      List<String> events = new java.util.ArrayList<>();
      Obj client = vm.valueObject("Landroid/webkit/WebViewClient;");
      Obj chrome = vm.valueObject("Landroid/webkit/WebChromeClient;");
      client.data = chrome.data = new Dynamic.Target() {
        public boolean matches(String key) { return key.startsWith("onPage") || key.startsWith("onReceived"); }
        public Object call(Vm guest, String key, Object[] words) {
          String event = key.substring(0, key.indexOf('('));
          events.add(event);
          if (event.equals(replace) && first.equals(web.getUrl())) web.loadUrl(last);
          return null;
        }
      };
      web.setWebViewClient(client);
      web.setWebChromeClient(chrome);
      web.loadUrl(first);
      if (replace.equals("queued")) web.reload(); // same history entry, new navigation
      until(() -> events.contains("onPageCommitVisible"), "replacement error page");
      List<String> head = List.of("onPageStarted", "onReceivedError", "onPageFinished");
      List<String> all = List.of("onPageStarted", "onReceivedError", "onPageFinished", "onReceivedTitle", "onPageCommitVisible");
      var expected = new java.util.ArrayList<>(head);
      expected.addAll(all);
      if (!expected.equals(events)) throw new AssertionError(replace + " delivered " + events);
    }
    web.setWebChromeClient(null);
    web.setWebViewClient(null);
  }

  private void navigation() throws Exception {
    List<String> events = new java.util.ArrayList<>();
    Obj client = vm.valueObject("Landroid/webkit/WebViewClient;");
    client.data = new Dynamic.Target() {
      public boolean matches(String key) { return key.startsWith("shouldOverrideUrlLoading") || key.startsWith("onReceivedError"); }
      public Object call(Vm guest, String key, Object[] words) {
        if (!guest.threads.isMain()) throw new AssertionError("navigation off main");
        Object request = words[2];
        if ((int) guest.call(request, "isForMainFrame", "()Z") != 1 || (int) guest.call(request, "isRedirect", "()Z") != 0)
          throw new AssertionError("unexpected request flags");
        String url = GuestUri.of(guest.call(request, "getUrl", "()Landroid/net/Uri;")).text();
        String method = (String) guest.call(request, "getMethod", "()Ljava/lang/String;");
        if (key.startsWith("shouldOverrideUrlLoading")) {
          events.add("override " + method + " " + url);
          web.loadData("<title>replacement</title>", "text/html", null);
          return 0; // This choice is stale once the client has started another load.
        }
        events.add(guest.call(words[3], "getErrorCode", "()I") + " " + method + " " + url);
        return null;
      }
    };
    web.setWebViewClient(client);
    String address = "https://example.invalid/submit";
    web.postUrl(address, new byte[0]);
    until(() -> !events.isEmpty(), "offline POST failure");
    expect("[-2 POST " + address + "]", events.toString());
    web.loadData("<title>first</title>", "text/html", null);
    settle();
    eval("location.href='demo://callback';0");
    until(() -> "replacement".equals(web.getTitle()), "override replacement");
    settle();
    expect("[-2 POST " + address + ", override GET demo://callback]", events.toString());
    web.setWebViewClient(null);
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

    web.loadData("<style>body{background:%23123456}</style><p>Styled</p>", "text/html", null);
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
        <style>body{margin:0;height:3000px;background:rgb(0,204,0)} input{position:absolute;left:0;top:0;width:200px;height:60px}</style>
        <input id="box" onclick="document.body.style.background='rgb(255,0,0)'">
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
      expect("\"" + url + "\"", eval("location.href"));
      expect("about:blank", web.getUrl());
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
      expect("Webpage not available", web.getTitle());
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
      expect("\"" + url + "\"", eval("location.href"));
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
        expect("\"file:///android_asset/\"", eval("location.href"));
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
    interruptedEvaluations();
    commits();
    ports();
    if (Mac.require().name().equals("webkit-macos")) {
      webMessageJsAndTransfer(compose);
      jsDialogs();
      dataUriIcon();
      siteIcon();
      serviceWorkers();
      defaultContractCallbacks();
      blobHistoryBack();
      printAdapter();
      supersededErrors();
      navigation();
      darkening();
    }
    web.destroy();
    if (Mac.loading()) throw new AssertionError("still busy after destroy");
  }

  private void jsDialogs() throws Exception {
    vm.call(web.getSettings(), "setJavaScriptEnabled", "(Z)V", 1);
    web.loadDataWithBaseURL("https://dialogs.example.test/", "<p>dialogs</p>", "text/html", "utf-8", null);
    settle();

    // 1. Without WebChromeClient: fallback answers cleanly without hanging WebKit.
    web.setWebChromeClient(null);
    expect("false", eval("confirm('no client')"));
    expect("null", eval("prompt('no client', 'def')"));
    expect("1", eval("(alert('no client'), 1)"));

    // 2. A client that declines leaves a framework dialog. Cancel it as a user would.
    java.util.List<String> seen = new java.util.ArrayList<>();
    Obj unhandled = vm.valueObject("Landroid/webkit/WebChromeClient;");
    unhandled.data = new Dynamic.Target() {
      @Override public boolean matches(String key) {
        return key.startsWith("onJsAlert(") || key.startsWith("onJsConfirm(") || key.startsWith("onJsPrompt(");
      }
      @Override public Object call(Vm guest, String key, Object[] words) {
        seen.add(key.substring(0, key.indexOf('(')) + ":" + words[3]);
        guest.framework.loopers.postMain(() -> {
          Win top = guest.framework.windows.top();
          if (top == null || top.phone == null || top.phone.dialog == null)
            throw new AssertionError("missing framework dialog");
          top.phone.dialog.cancel();
        });
        return 0;
      }
    };
    web.setWebChromeClient(unhandled);
    expect("false", eval("confirm('declined')"));
    expect("null", eval("prompt('declined-p', 'd')"));
    expect("1", eval("(alert('declined-a'), 1)"));
    if (!seen.contains("onJsConfirm:declined") || !seen.contains("onJsPrompt:declined-p") || !seen.contains("onJsAlert:declined-a"))
      throw new AssertionError("missing unhandled dialog callbacks: " + seen);

    // 3. With WebChromeClient returning true: confirm(), cancel(), and async prompt confirm(String).
    boolean[] confirmYes = {true};
    Obj handled = vm.valueObject("Landroid/webkit/WebChromeClient;");
    handled.data = new Dynamic.Target() {
      @Override public boolean matches(String key) {
        return key.startsWith("onJsAlert(") || key.startsWith("onJsConfirm(") || key.startsWith("onJsPrompt(");
      }
      @Override public Object call(Vm guest, String key, Object[] words) {
        if (key.startsWith("onJsAlert(")) {
          guest.call(words[4], "confirm", "()V");
          return 1;
        }
        if (key.startsWith("onJsConfirm(")) {
          guest.call(words[4], confirmYes[0] ? "confirm" : "cancel", "()V");
          return 1;
        }
        if (key.startsWith("onJsPrompt(")) {
          String def = (String) words[4];
          Object res = words[5];
          // Answer asynchronously on the main looper to verify non-blocking completion handling.
          guest.framework.loopers.postMain(() -> guest.call(res, "confirm", "(Ljava/lang/String;)V", "reply:" + def));
          return 1;
        }
        return 0;
      }
    };
    web.setWebChromeClient(handled);
    expect("1", eval("(alert('ok'), 1)"));
    expect("true", eval("confirm('delete?')"));
    confirmYes[0] = false;
    expect("false", eval("confirm('delete?')"));
    expect("\"reply:alice\"", eval("prompt('name?', 'alice')"));
    web.setWebChromeClient(null);
  }

  /** A site is asked for its icon only by an app that takes icons. */
  private void siteIcon() throws Exception {
    Obj taking = vm.valueObject("Landroid/webkit/WebChromeClient;"), plain = vm.valueObject("Landroid/webkit/WebChromeClient;");
    taking.data = new Dynamic.Target() {
      @Override public boolean matches(String key) { return key.startsWith("onReceivedIcon("); }
      @Override public Object call(Vm guest, String key, Object[] words) { return null; }
    };
    java.util.List<String> asked = java.util.Collections.synchronizedList(new java.util.ArrayList<>());
    boolean[] finished = {false};
    Obj client = vm.valueObject("Landroid/webkit/WebViewClient;");
    client.data = new Dynamic.Target() {
      @Override public boolean matches(String key) { return key.startsWith("onPageFinished(") || key.startsWith("shouldInterceptRequest("); }
      @Override public Object call(Vm guest, String key, Object[] words) {
        if (key.startsWith("onPageFinished(")) finished[0] = true;
        else asked.add(words[2] instanceof Obj o ? String.valueOf(vm.call((Obj) vm.call(o, "getUrl", "()Landroid/net/Uri;"), "toString", "()Ljava/lang/String;")) : "" + words[2]);
        return null;
      }
    };
    web.setWebViewClient(client);
    for (Obj chrome : new Obj[]{plain, taking}) {
      asked.clear();
      finished[0] = false;
      web.setWebChromeClient(chrome);
      web.loadDataWithBaseURL("https://site.example.test/", "<p>page</p>", "text/html", "utf-8", null);
      until(() -> finished[0], "the page finished");
      if (chrome == taking) until(() -> asked.contains("https://site.example.test/favicon.ico"), "the icon asked for");
      else {
        settle();
        if (asked.stream().anyMatch(u -> u.endsWith("favicon.ico"))) throw new AssertionError("an icon nobody takes: " + asked);
      }
    }
    web.setWebViewClient(null);
    web.setWebChromeClient(null);
  }

  private void dataUriIcon() throws Exception {
    // 1x1 red PNG as base64 data URI.
    String pngB64 = "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==";
    Obj[] received = {null};
    Obj[] startedIcon = {null};
    Obj chrome = vm.valueObject("Landroid/webkit/WebChromeClient;");
    chrome.data = new Dynamic.Target() {
      @Override public boolean matches(String key) { return key.startsWith("onReceivedIcon("); }
      @Override public Object call(Vm guest, String key, Object[] words) { received[0] = (Obj) words[2]; return null; }
    };
    Obj client = vm.valueObject("Landroid/webkit/WebViewClient;");
    client.data = new Dynamic.Target() {
      @Override public boolean matches(String key) { return key.startsWith("onPageStarted("); }
      @Override public Object call(Vm guest, String key, Object[] words) { startedIcon[0] = (Obj) words[3]; return null; }
    };
    web.setWebChromeClient(chrome);
    web.setWebViewClient(client);
    web.loadDataWithBaseURL("https://icon.example.test/",
        "<html><head><link rel=\"icon\" href=\"data:image/png;base64," + pngB64 + "\"></head><body>icon</body></html>",
        "text/html", "utf-8", null);
    until(() -> received[0] != null, "onReceivedIcon for data URI");
    if (web.getFavicon() != received[0]) throw new AssertionError("getFavicon did not return received icon");
    if ((int) vm.call(received[0], "getWidth", "()I") != 1 || (int) vm.call(received[0], "getHeight", "()I") != 1)
      throw new AssertionError("unexpected favicon dimensions");
    // Subsequent page start receives the last favicon.
    startedIcon[0] = null;
    web.loadUrl("about:blank");
    until(() -> startedIcon[0] != null, "onPageStarted receives previous favicon");
    if (startedIcon[0] != received[0]) throw new AssertionError("onPageStarted favicon mismatch");
    web.setWebChromeClient(null);
    web.setWebViewClient(null);
  }

  private void serviceWorkers() throws Exception {
    vm.call(web.getSettings(), "setJavaScriptEnabled", "(Z)V", 1);
    java.util.List<String> swRequests = java.util.Collections.synchronizedList(new java.util.ArrayList<>());
    String swCode = """
        self.addEventListener('install', e => {
          e.waitUntil(caches.open('v1').then(c => c.put('/app/cached', new Response('from-cache'))));
        });
        self.addEventListener('activate', e => { e.waitUntil(clients.claim()); });
        self.addEventListener('fetch', e => {
          const p = new URL(e.request.url).pathname;
          if (p === '/app/hello') e.respondWith(new Response('from-sw:' + p));
          else if (p === '/app/cached') e.respondWith(caches.match('/app/cached').then(r => r || new Response('miss')));
          else if (p === '/app/upstream') e.respondWith(fetch('/api/sw-upstream'));
          else if (p === '/app/relative') e.respondWith(fetch('data.json'));
          else if (p === '/app/opts') e.respondWith(e.request.text().then(b => new Response(e.request.method + ':' + e.request.headers.get('x-opt') + ':' + b)));
          else if (p === '/app/foreign') e.respondWith(fetch('https://other.example.test/api/sw-upstream').catch(() => new Response('denied')));
          else if (p === '/app/blocked') e.respondWith(fetch('/api/unintercepted').catch(err => new Response('blocked:' + err.message)));
        });
        self.addEventListener('message', e => { e.source.postMessage('pong:' + e.data); });
        """;
    Obj swClient = vm.valueObject("Landroid/webkit/ServiceWorkerClient;");
    swClient.data = new Dynamic.Target() {
      @Override public boolean matches(String key) { return key.startsWith("shouldInterceptRequest("); }
      @Override public Object call(Vm guest, String key, Object[] words) {
        String u = (String) guest.call(guest.call(words[1], "getUrl", "()Landroid/net/Uri;"), "toString", "()Ljava/lang/String;");
        swRequests.add(u);
        if (u.endsWith("/workers/sw.js")) {
          Obj in = guest.construct("Ljava/io/ByteArrayInputStream;", "([B)V", (Object) swCode.getBytes(java.nio.charset.StandardCharsets.UTF_8));
          return guest.construct("Landroid/webkit/WebResourceResponse;", "(Ljava/lang/String;Ljava/lang/String;Ljava/io/InputStream;)V", "application/javascript", "utf-8", in);
        }
        if (u.endsWith("/workers/data.json")) {
          Obj in = guest.construct("Ljava/io/ByteArrayInputStream;", "([B)V", (Object) "worker-relative".getBytes(java.nio.charset.StandardCharsets.UTF_8));
          return guest.construct("Landroid/webkit/WebResourceResponse;", "(Ljava/lang/String;Ljava/lang/String;Ljava/io/InputStream;)V", "application/json", "utf-8", in);
        }
        if (u.endsWith("/api/sw-upstream")) {
          Obj in = guest.construct("Ljava/io/ByteArrayInputStream;", "([B)V", (Object) "sw-client-intercepted".getBytes(java.nio.charset.StandardCharsets.UTF_8));
          return guest.construct("Landroid/webkit/WebResourceResponse;", "(Ljava/lang/String;Ljava/lang/String;Ljava/io/InputStream;)V", "text/plain", "utf-8", in);
        }
        return null;
      }
    };
    Obj swCtrl = WebControllers.Workers.getInstance(vm);
    vm.call(swCtrl, "setServiceWorkerClient", "(Landroid/webkit/ServiceWorkerClient;)V", swClient);

    web.loadDataWithBaseURL("https://sw.example.test/app/", "<p>sw</p>", "text/html", "utf-8", null);
    settle();
    // Register SW, await ready & controller, verify FetchEvent, CacheStorage, SW->ServiceWorkerClient fetch, and postMessage.
    eval("""
        window.__swOut = null;
        (async () => {
          const reg = await navigator.serviceWorker.register('/workers/sw.js', { scope: '/app/' });
          await navigator.serviceWorker.ready;
          const r1 = await (await fetch('/app/hello')).text();
          const r2 = await (await fetch('/app/cached')).text();
          const r3 = await (await fetch('/app/upstream')).text();
          const r4 = await (await fetch('/app/relative')).text();
          const r5 = await (await fetch(new Request('/app/opts'), { method: 'POST', headers: { 'x-opt': 'ok' }, body: 'hi' })).text();
          const msg = await new Promise(resolve => {
            navigator.serviceWorker.addEventListener('message', e => resolve(e.data));
            navigator.serviceWorker.controller.postMessage('ping');
          });
          window.__swOut = [reg.active.state, !!navigator.serviceWorker.controller, r1, r2, r3, r4, r5, msg].join('|');
        })().catch(e => { window.__swOut = 'ERR:' + e; });
        0""");
    awaitScript("window.__swOut !== null");
    expect("\"activated|true|from-sw:/app/hello|from-cache|sw-client-intercepted|worker-relative|POST:ok:hi|pong:ping\"", eval("window.__swOut"));
    if (!swRequests.contains("https://sw.example.test/workers/sw.js") || !swRequests.contains("https://sw.example.test/api/sw-upstream")
        || !swRequests.contains("https://sw.example.test/workers/data.json"))
      throw new AssertionError("ServiceWorkerClient.shouldInterceptRequest not invoked as expected: " + swRequests);

    eval("window.__foreign = null; fetch('/app/foreign').then(r => r.text()).then(t => window.__foreign = t); 0");
    awaitScript("window.__foreign !== null");
    expect("\"denied\"", eval("window.__foreign"));
    if (swRequests.stream().anyMatch(u -> u.startsWith("https://other.example.test/")))
      throw new AssertionError("foreign worker request reached the interceptor");
    expect("https://example.test", WebServiceWorkers.originOf("https://EXAMPLE.test:443/path"));
    expect("https://example.test:8443", WebServiceWorkers.originOf("https://example.test:8443/path"));
    if (WebServiceWorkers.originOf("http://example.test") != null || WebServiceWorkers.originOf("null") != null)
      throw new AssertionError("untrusted worker origin accepted");

    // Navigate to a second page in scope: registered SW auto-boots as controller and keeps install caches.
    web.loadDataWithBaseURL("https://sw.example.test/app/page2", "<p>page2</p>", "text/html", "utf-8", null);
    settle();
    expect("true", eval("!!navigator.serviceWorker.controller"));
    eval("window.__sw2 = null; Promise.all([fetch('/app/hello').then(r => r.text()), fetch('/app/cached').then(r => r.text())]).then(a => window.__sw2 = a.join('|')); 0");
    awaitScript("window.__sw2 !== null");
    expect("\"from-sw:/app/hello|from-cache\"", eval("window.__sw2"));

    // ServiceWorkerWebSettings.setBlockNetworkLoads(true) blocks unintercepted SW fetch.
    Obj swSettings = (Obj) vm.call(swCtrl, "getServiceWorkerWebSettings", "()Landroid/webkit/ServiceWorkerWebSettings;");
    vm.call(swSettings, "setBlockNetworkLoads", "(Z)V", 1);
    eval("window.__swBlk = null; fetch('/app/blocked').then(r => r.text()).then(t => window.__swBlk = t); 0");
    awaitScript("window.__swBlk !== null");
    String blk = eval("window.__swBlk");
    if (!blk.startsWith("\"blocked:")) throw new AssertionError("expected blocked SW fetch, got " + blk);

    // Unregister clears controller and registration.
    eval("window.__unreg = null; navigator.serviceWorker.getRegistration('/app/').then(r => r.unregister()).then(ok => window.__unreg = String(ok) + '|' + !!navigator.serviceWorker.controller); 0");
    awaitScript("window.__unreg !== null");
    expect("\"true|false\"", eval("window.__unreg"));
    vm.call(swCtrl, "setServiceWorkerClient", "(Landroid/webkit/ServiceWorkerClient;)V", (Object) null);
  }

  private void defaultContractCallbacks() throws Exception {
    java.util.List<String> heard = new java.util.ArrayList<>();
    Obj client = vm.valueObject("Landroid/webkit/WebViewClient;");
    client.data = new Dynamic.Target() {
      @Override public boolean matches(String key) {
        return key.startsWith("onPageStarted(") || key.startsWith("doUpdateVisitedHistory(")
            || key.startsWith("onPageFinished(") || key.startsWith("onReceivedError(");
      }
      @Override public Object call(Vm guest, String key, Object[] words) {
        String name = key.substring(0, key.indexOf('('));
        if (name.equals("onReceivedError")) {
          String u = (String) guest.call(guest.call(words[2], "getUrl", "()Landroid/net/Uri;"), "toString", "()Ljava/lang/String;");
          heard.add("error:" + u);
        } else {
          heard.add(name + ":" + words[2]);
        }
        return null;
      }
    };
    Obj chrome = vm.valueObject("Landroid/webkit/WebChromeClient;");
    chrome.data = new Dynamic.Target() {
      @Override public boolean matches(String key) { return key.startsWith("onReceivedTitle("); }
      @Override public Object call(Vm guest, String key, Object[] words) {
        heard.add("title:" + words[2]);
        return null;
      }
    };
    web.setWebViewClient(client);
    web.setWebChromeClient(chrome);

    // 1. As the default runtime: doUpdateVisitedHistory gets a text's base, and an untitled page's title is said.
    String page = "https://untitled.example.test/p";
    web.loadDataWithBaseURL(page, "<title>Before</title>", "text/html", "utf-8", null);  // a title is said only where it is another
    settle();
    heard.clear();
    web.loadDataWithBaseURL(page, "<p>no title</p>", "text/html", "utf-8", null);
    until(() -> heard.contains("onPageFinished:" + page), "untitled text finished");
    expect(List.of("onPageStarted:" + page, "doUpdateVisitedHistory:" + page, "title:about:blank",
        "onPageFinished:" + page).toString(), heard.toString());

    // 2. The title a page has is not said again after reload().
    web.loadDataWithBaseURL(page, "<title>Kept</title>", "text/html", "utf-8", null);
    settle();
    heard.clear();
    web.reload();
    settle();
    expect(List.of("onPageStarted:" + page, "doUpdateVisitedHistory:" + page, "onPageFinished:" + page).toString(), heard.toString());

    // 3. A text at a javascript: address is a page (WebViewNavigationTest#aTextAtAScriptsAddressIsAPage).
    web.loadDataWithBaseURL(page, "<title>Before</title>", "text/html", "utf-8", null);
    settle();
    heard.clear();
    web.loadDataWithBaseURL("javascript:1", "<p>text</p>", "text/html", "utf-8", null);
    until(() -> heard.contains("onPageFinished:javascript:1"), "javascript:1 text finished");
    expect(List.of("onPageStarted:javascript:1", "doUpdateVisitedHistory:javascript:1", "title:about:blank",
        "onPageFinished:javascript:1").toString(), heard.toString());
    expect("about:blank", web.getUrl());

    web.setWebViewClient(null);
    web.setWebChromeClient(null);
  }

  private void blobHistoryBack() throws Exception {
    Web b = view();
    vm.call(b.getSettings(), "setJavaScriptEnabled", "(Z)V", 1);
    java.util.List<String> finished = new java.util.ArrayList<>();
    Obj client = vm.valueObject("Landroid/webkit/WebViewClient;");
    client.data = new Dynamic.Target() {
      @Override public boolean matches(String key) { return key.startsWith("onPageFinished("); }
      @Override public Object call(Vm guest, String key, Object[] words) { finished.add((String) words[2]); return null; }
    };
    b.setWebViewClient(client);
    b.loadData("<p>seed</p>", "text/html", "utf-8");
    until(() -> finished.stream().anyMatch(u -> u.startsWith("data:")), "seed loaded");
    b.loadUrl("about:blank");
    until(() -> finished.contains("about:blank"), "about:blank loaded");
    eval(b, "location.href = URL.createObjectURL(new Blob(['<title>Two</title><p>two</p>'], {type:'text/html'})); 0");
    until(() -> finished.stream().anyMatch(u -> u.startsWith("blob:")), "blob page loaded");
    Obj before = b.copyBackForwardList();
    int index = (int) vm.call(before, "getCurrentIndex", "()I");
    int size = (int) vm.call(before, "getSize", "()I");
    eval(b, "history.back(); 0");
    until(() -> finished.stream().filter("about:blank"::equals).count() >= 2, "history.back to about:blank");
    expect("about:blank", b.getUrl());
    Obj after = b.copyBackForwardList();
    int newSize = (int) vm.call(after, "getSize", "()I");
    int newIndex = (int) vm.call(after, "getCurrentIndex", "()I");
    if (size != newSize || newIndex != index - 1 || b.canGoBack() != (index > 1) || !b.canGoForward())
      throw new AssertionError("blob Back changed history " + index + "/" + size + " -> " + newIndex + "/" + newSize);
    b.destroy();
  }

  private void profileStorageIsolation() throws Exception {
    Web work = view();
    vm.call(work.getSettings(), "setJavaScriptEnabled", "(Z)V", 1);
    work.profile("storage-work");
    Web def = view();
    vm.call(def.getSettings(), "setJavaScriptEnabled", "(Z)V", 1);
    work.loadDataWithBaseURL(ORIGIN, "<p>w</p>", "text/html", "utf-8", null);
    def.loadDataWithBaseURL(ORIGIN, "<p>d</p>", "text/html", "utf-8", null);
    settle();
    eval(work, "localStorage.setItem('acct', 'work-only'); 0");
    expect("\"work-only\"", eval(work, "localStorage.getItem('acct')"));
    expect("null", eval(def, "localStorage.getItem('acct')"));
    // Clear storage on work profile only.
    Obj workStorage = (Obj) vm.call(work.profile(null), "storage", "()Landroid/webkit/WebStorage;");
    vm.call(workStorage, "deleteAllData", "()V");
    work.destroy();
    def.destroy();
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
    if (Mac.require().name().equals("webkit-macos")) for (boolean clean : new boolean[]{false, true}) {
      WebViewTest another = new WebViewTest(null);
      try (var threads = another.vm.threads) { another.cookies(clean); }
      finally { Mac.reset(); }
    }
    if (Mac.profiles()) {
      WebViewTest before = new WebViewTest(null);
      byte[] saved;
      try (var threads = before.vm.threads) {
        saved = before.profiles();
        before.profileStorageIsolation();
      }
      finally { Mac.reset(); }
      WebViewTest after = new WebViewTest(null);
      try (var threads = after.vm.threads) { after.restoredProfiles(saved); }
      finally { Mac.reset(); }
    }
    System.out.println("ART offline WebView passed (Compose bridge checked: " + compose + ")");
  }
}

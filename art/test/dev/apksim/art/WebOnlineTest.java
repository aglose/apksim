package dev.apksim.art;

import dev.apksim.dex.DexFile;
import dev.apksim.webview.Mac;
import java.io.*;
import java.lang.reflect.Method;
import java.net.*;
import java.nio.ByteBuffer;
import java.nio.charset.StandardCharsets;
import java.util.*;
import java.util.zip.GZIPOutputStream;

/** Portable unit tests for ART's WebView transport, error mapping, history, and package visibility. */
public final class WebOnlineTest {
  private static void expect(Object want, Object got) {
    if (!Objects.equals(want, got)) throw new AssertionError("expected " + want + ", got " + got);
  }

  private static void checkLocations() {
    expect("https://other.test/next", WebTransport.resolveLocation("https://web.test/a/b", "https://other.test/next"));
    expect("https://web.test/a/c", WebTransport.resolveLocation("https://web.test/a/b", "c"));
    expect("https://web.test/top?q=1#h", WebTransport.resolveLocation("https://web.test/a/b", "../top?q=1#h"));
    expect("app://done", WebTransport.resolveLocation("http://127.0.0.1:8080/app", "app://done"));
    expect("myapp://cb?code=1", WebTransport.resolveLocation("https://web.test/redirect", "myapp://cb?code=1"));
    expect("content://pkg.shared/some", WebTransport.resolveLocation("https://web.test/redirect", "content://pkg.shared/some"));
    expect("https://web.test/p", WebTransport.resolveLocation("https://web.test/a", "https://web.test:443/p"));
  }

  private static void checkHosts() {
    expect(true, WebTransport.thisMacHost("http://127.0.0.1:8080/headers"));
    expect(true, WebTransport.thisMacHost("http://[::1]:8080/headers"));
    expect(false, WebTransport.thisMacHost("https://localhost/app"));
    expect(false, WebTransport.thisMacHost("https://web.apksim.test/ok"));
  }

  private static void checkHttpResponse() throws Exception {
    ByteArrayOutputStream gz = new ByteArrayOutputStream();
    try (GZIPOutputStream out = new GZIPOutputStream(gz)) {
      out.write("zipped body".getBytes(StandardCharsets.UTF_8));
    }
    byte[] payload = gz.toByteArray();
    String head = "HTTP/1.1 200 OK\r\nContent-Encoding: gzip\r\nContent-Length: " + payload.length
        + "\r\nSet-Cookie: a=1; Path=/\r\nX-Test: yes\r\n\r\n";
    ByteArrayOutputStream raw = new ByteArrayOutputStream();
    raw.write(head.getBytes(StandardCharsets.ISO_8859_1));
    raw.write(payload);
    List<String> cookies = new ArrayList<>();
    try (WebTransport.Response res = WebTransport.response(new ByteArrayInputStream(raw.toByteArray()), "GET", cookies::add)) {
      expect(200, res.status());
      expect("OK", res.reason());
      expect(null, res.headers().get("Content-Encoding"));
      expect(null, res.headers().get("Content-Length"));
      expect("yes", res.headers().get("X-Test"));
      expect(List.of("a=1; Path=/"), cookies);
      expect("zipped body", new String(res.body().readAllBytes(), StandardCharsets.UTF_8));
    }
    // Custom status code (e.g. 999) and chunked encoding.
    String chunked = "HTTP/1.1 999 Custom\r\nTransfer-Encoding: chunked\r\n\r\n5\r\nhello\r\n0\r\n\r\n";
    try (WebTransport.Response res = WebTransport.response(
        new ByteArrayInputStream(chunked.getBytes(StandardCharsets.ISO_8859_1)), "GET", c -> {})) {
      expect(999, res.status());
      expect("hello", new String(res.body().readAllBytes(), StandardCharsets.UTF_8));
    }
  }

  private static void checkOfflineGating() throws Exception {
    Vm vm = new Vm(List.of(), "dev.apksim.test");
    vm.network = false;
    vm.nativeWebView = true;
    boolean threw = false;
    try {
      vm.webTransport.fetch(vm, "http://127.0.0.1:1/", "GET", Map.of(), null, null, c -> {}, s -> {});
    } catch (WebTransport.TransportException e) {
      threw = e.nsError == -1009;
    }
    if (!threw) throw new AssertionError("expected offline refusal");
    WebTransport.Failure f = vm.webTransport.failure("http://127.0.0.1:1/", 0);
    if (f == null || f.reason() != WebTransport.Reason.OFFLINE) throw new AssertionError("missing offline failure: " + f);
    if (!Packages.hasWebView(vm)) throw new AssertionError("expected WebView package when nativeWebView is true");
  }

  private static void checkErrors() {
    expect("Webpage not available", WebErrors.title(Locale.US));
    String pt = WebErrors.title(Locale.forLanguageTag("pt-BR"));
    if (pt.isEmpty() || pt.equals("Webpage not available")) throw new AssertionError("expected localized pt-BR title, got " + pt);
    WebErrors e = WebErrors.of("NSURLErrorDomain", -1004, "https://refused.test/", null, 0);
    expect(-6, e.code());
    expect("net::ERR_CONNECTION_REFUSED", e.text());
    WebErrors cert = WebErrors.of("NSURLErrorDomain", -1202, "https://bad.test/", null, 0);
    expect(-11, cert.code());
    expect("net::ERR_CERT_AUTHORITY_INVALID", cert.text());
    WebErrors missing = WebErrors.of(WebErrors.FILE_DOMAIN, WebErrors.FILE_NOT_FOUND, "file:///x", null, 0);
    expect(-1, missing.code());
    expect("net::ERR_FILE_NOT_FOUND", missing.text());
  }

  private static void checkHistory() {
    WebHistory h = new WebHistory();
    WebHistory.Entry e1 = h.arrived(true, null, "https://a.test/", 1, false);
    e1.url = e1.original = "https://a.test/";
    e1.title = "A";
    WebHistory.Entry e2 = h.arrived(true, null, "https://b.test/", 2, false);
    e2.url = e2.original = "https://b.test/";
    e2.title = "B";
    expect(1, h.currentIndex());
    expect(true, h.from(null, -1) != null);
    expect(false, h.from(null, 1) != null);
    byte[] saved = h.save();
    WebHistory restored = new WebHistory();
    expect(true, restored.restore(saved));
    expect(1, restored.currentIndex());
    expect("https://b.test/", restored.current().url);
    expect("A", restored.from(null, -1).title);
    expect(false, restored.restore(new byte[]{0, 0, 0, 1, 0}));
  }

  private static void checkWebSocketSecurityAndLifecycle() throws Exception {
    // Reject CRLF header injection in subprotocol, duplicate protocols, and CRLF in Origin.
    boolean rejected = false;
    try {
      WebTransport.validateWebSocketHead("/ws", "127.0.0.1", "dGhlIHNhbXBsZSBub25jZQ==",
          "https://app.test", "UA", null, List.of("chat\r\nOrigin: https://evil.test"));
    } catch (IOException expected) {
      rejected = true;
    }
    if (!rejected) throw new AssertionError("expected CRLF subprotocol injection to be rejected");
    boolean dupRejected = false;
    try {
      WebTransport.validateWebSocketHead("/ws", "127.0.0.1", "dGhlIHNhbXBsZSBub25jZQ==",
          "https://app.test", "UA", null, List.of("chat", "chat"));
    } catch (IOException expected) {
      dupRejected = true;
    }
    if (!dupRejected) throw new AssertionError("expected duplicate subprotocols to be rejected");
    boolean originRejected = false;
    try {
      WebTransport.validateWebSocketHead("/ws", "127.0.0.1", "dGhlIHNhbXBsZSBub25jZQ==",
          "https://app.test\r\nX-Inject: 1", "UA", null, List.of("chat"));
    } catch (IOException expected) {
      originRejected = true;
    }
    if (!originRejected) throw new AssertionError("expected CRLF Origin injection to be rejected");
    WebTransport.validateWebSocketHead("/ws?q=1", "127.0.0.1", "dGhlIHNhbXBsZSBub25jZQ==",
        "https://app.test", "UA", "a=1", List.of("chat", "superchat"));
  }

  private static void checkNetworkHostAllowedWithoutOnlineWebView() {
    new Main().parse(new String[]{"--engine", "art", "--no-defaults", "--headless",
        "--network-host", "api.example.test=127.0.0.1:8080", "testapks/keyboard-fixture/keyboard-fixture.apk"});
  }

  private static void checkWebMessageOriginRulesAndPorts() {
    expect("*", WebMessages.normalizeTargetOrigin(""));
    expect("*", WebMessages.normalizeTargetOrigin("*"));
    expect("https://example.test", WebMessages.normalizeTargetOrigin("https://Example.Test:443/path?q=1"));
    expect("http://a.test:8080", WebMessages.normalizeTargetOrigin("http://A.Test:8080/x"));
    expect(null, WebMessages.normalizeTargetOrigin("not-a-uri"));

    expect("*", WebMessages.normalizeRule("*"));
    expect("file://", WebMessages.normalizeRule("file://"));
    expect("file://", WebMessages.normalizeRule("FILE://"));
    expect("custom://", WebMessages.normalizeRule("custom://"));
    expect("custom://app.example", WebMessages.normalizeRule("Custom://App.Example"));
    expect("custom://*.example", WebMessages.normalizeRule("custom://*.Example"));
    expect("ftp://example.test", WebMessages.normalizeRule("ftp://example.test"));
    expect("https://app.example.test", WebMessages.normalizeRule("https://APP.Example.Test:443"));
    expect("http://plain.example", WebMessages.normalizeRule("http://plain.example:80"));
    expect("https://*.example.test", WebMessages.normalizeRule("https://*.Example.Test"));
    expect("http://*.example.test:8080", WebMessages.normalizeRule("http://*.example.test:8080"));
    expect("http://[::1]:8080", WebMessages.normalizeRule("http://[::1]:8080"));
    expect("https://[2001:db8::1]", WebMessages.normalizeRule("https://[2001:db8::1]:443"));
    expect(true, WebMessages.matchesAny("file://", List.of("file://")));
    expect(false, WebMessages.matchesAny("https://good.example", List.of("file://")));
    expect(true, WebMessages.matchesAny("custom://sub.example", List.of("custom://*.example")));
    expect(false, WebMessages.matchesAny("custom://example", List.of("custom://*.example")));
    expect(true, WebMessages.matchesAny("https://sub.example.test", List.of("https://*.example.test")));
    expect(false, WebMessages.matchesAny("https://example.test", List.of("https://*.example.test")));
    expect(false, WebMessages.matchesAny("https://evil-example.test", List.of("https://*.example.test")));
    expect(false, WebMessages.matchesAny("http://sub.example.test", List.of("https://*.example.test")));
    expect(true, WebMessages.matchesAny("null", List.of("*")));
    for (String bad : Arrays.asList(null, "", "good.example", "http://", "https://", "https://example.test/path",
        "https://user@example.test", "https://*", "https://*.*.example", "file://:80", "file:///android_asset",
        "custom://host:8080", "ftp://example.test:21", "https://example.test:0", "https://example.test:65536")) {
      boolean threw = false;
      try { WebMessages.normalizeRule(bad); }
      catch (Vm.Thrown expected) { threw = true; }
      if (!threw) throw new AssertionError("expected invalid origin rule rejected: " + bad);
    }

    // In-guest WebMessagePort transfer state checks and PrintDocumentAdapter smoke test (no native browser needed).
    Vm vm = new Vm(List.of(), "dev.apksim.test");
    vm.framework.launch("Landroid/app/Activity;");
    Vm.Obj activity = vm.framework.stack.element().activity;
    Vm.Obj peer = vm.construct("Landroid/webkit/WebView;", "(Landroid/content/Context;)V", activity);
    Web web = (Web) peer.data;
    Object[] pair = web.createWebMessageChannel();
    expect(1, vm.call(pair[0], "canTransfer", "()Z"));
    vm.call(pair[0], "close", "()V");
    expect(0, vm.call(pair[0], "canTransfer", "()Z"));
    // Posting a message with a closed port must throw IllegalStateException.
    Object[] badPorts = (Object[]) Interpreter.newArray(vm, "[Landroid/webkit/WebMessagePort;", 1);
    badPorts[0] = pair[0];
    Vm.Obj badMsg = vm.construct("Landroid/webkit/WebMessage;", "(Ljava/lang/String;[Landroid/webkit/WebMessagePort;)V", "x", (Object) badPorts);
    boolean closedThrew = false;
    try { web.postWebMessage(badMsg, GuestUri.parse("*")); }
    catch (Vm.Thrown expected) { closedThrew = true; }
    if (!closedThrew) throw new AssertionError("expected closed port transfer rejection");
    // ServiceWorkerWebSettings defaults and permission check without INTERNET.
    Vm.Obj sw = WebControllers.Workers.getInstance(vm);
    Vm.Obj swSettings = (Vm.Obj) vm.call(sw, "getServiceWorkerWebSettings", "()Landroid/webkit/ServiceWorkerWebSettings;");
    expect(-1, vm.call(swSettings, "getCacheMode", "()I"));
    expect(1, vm.call(swSettings, "getAllowContentAccess", "()Z"));
    expect(1, vm.call(swSettings, "getAllowFileAccess", "()Z"));
    // PrintDocumentAdapter returned non-null even without nativeWebView.
    Vm.Obj adapter = web.createPrintDocumentAdapter("doc");
    if (adapter == null) throw new AssertionError("expected non-null PrintDocumentAdapter");
  }

  private static void checkHeadersAndFramingEdgeCases() throws Exception {
    expect(true, WebTransport.header("X-Custom", "value-1"));
    expect(false, WebTransport.header("Connection", "keep-alive"));
    expect(false, WebTransport.header("Cookie", "a=1"));
    expect(false, WebTransport.header("Transfer-Encoding", "chunked"));
    expect(false, WebTransport.header("X-Bad", "a\r\nb"));
    expect(false, WebTransport.header("Bad Name", "v"));

    // 100 Continue followed by 204 No Content and multiple Set-Cookie + merged Vary headers.
    String wire = "HTTP/1.1 100 Continue\r\n\r\n"
        + "HTTP/1.1 204 No Content\r\n"
        + "Set-Cookie: a=1; Path=/\r\n"
        + "Set-Cookie: b=2; Path=/; HttpOnly\r\n"
        + "Vary: Origin\r\n"
        + "Vary: Accept-Encoding\r\n\r\n";
    List<String> cookies = new ArrayList<>();
    try (WebTransport.Response res = WebTransport.response(
        new ByteArrayInputStream(wire.getBytes(StandardCharsets.ISO_8859_1)), "GET", cookies::add)) {
      expect(204, res.status());
      expect(List.of("a=1; Path=/", "b=2; Path=/; HttpOnly"), cookies);
      expect("Origin, Accept-Encoding", res.headers().get("Vary"));
      expect(0, res.body().readAllBytes().length);
    }
  }

  private static void checkProxyOverrideRulesAndRouting() throws Exception {
    Vm vm = new Vm(List.of(), "dev.apksim.test");
    vm.nativeWebView = true;
    vm.network = vm.networkAllowed = true;

    // 1. SupportLibReflectionUtil advertises PROXY_OVERRIDE & PROXY_OVERRIDE_REVERSE_BYPASS and wires ProxyController.
    Vm.Obj factory = (Vm.Obj) vm.callStatic(Web.GLUE, "createWebViewProviderFactory", "()Ljava/lang/reflect/InvocationHandler;");
    Method getFeatures = ProxyFactoryStub.class.getMethod("getSupportedFeatures");
    Object[] feats = (Object[]) vm.call(factory, "invoke", "(Ljava/lang/Object;Ljava/lang/reflect/Method;[Ljava/lang/Object;)Ljava/lang/Object;",
        null, getFeatures, null);
    Set<String> featSet = new HashSet<>();
    for (Object f : feats) featSet.add((String) Interpreter.identity(f));
    if (!featSet.contains("PROXY_OVERRIDE") || !featSet.contains("PROXY_OVERRIDE_REVERSE_BYPASS"))
      throw new AssertionError("missing proxy features: " + featSet);

    Method getProxy = ProxyFactoryStub.class.getMethod("getProxyController");
    Vm.Obj controller = (Vm.Obj) vm.call(factory, "invoke", "(Ljava/lang/Object;Ljava/lang/reflect/Method;[Ljava/lang/Object;)Ljava/lang/Object;",
        null, getProxy, null);
    if (controller == null) throw new AssertionError("null proxy controller");

    // 2. Unit test rule selection, bypass rules, implicit loopback bypass, <-loopback>, and reverseBypass.
    vm.webTransport.setProxyOverride(
        new String[][]{{"http", "http://127.0.0.1:8888"}, {"https", "127.0.0.1:8443"}},
        new String[]{"*.skip.test", "<local>"}, false);
    WebTransport.ProxyRule r1 = vm.webTransport.selectProxy("http", "example.com", 80);
    if (r1 == null || !r1.host().equals("127.0.0.1") || r1.port() != 8888) throw new AssertionError("unexpected http proxy: " + r1);
    WebTransport.ProxyRule r2 = vm.webTransport.selectProxy("https", "example.com", 443);
    if (r2 == null || !r2.host().equals("127.0.0.1") || r2.port() != 8443) throw new AssertionError("unexpected https proxy: " + r2);
    expect(null, vm.webTransport.selectProxy("http", "api.skip.test", 80));
    expect(null, vm.webTransport.selectProxy("http", "intranet", 80)); // <local>
    expect(null, vm.webTransport.selectProxy("http", "127.0.0.1", 8080)); // implicit loopback bypass

    // <-loopback> allows proxying localhost / 127.0.0.1.
    vm.webTransport.setProxyOverride(
        new String[][]{{"*", "http://127.0.0.1:9999"}},
        new String[]{"<-loopback>"}, false);
    WebTransport.ProxyRule r3 = vm.webTransport.selectProxy("http", "127.0.0.1", 8080);
    if (r3 == null || r3.port() != 9999) throw new AssertionError("expected loopback proxied with <-loopback>: " + r3);

    // reverseBypass: only hosts matching bypassRules use the proxy.
    vm.webTransport.setProxyOverride(
        new String[][]{{"*", "http://127.0.0.1:9999"}},
        new String[]{"*.proxied.test"}, true);
    if (vm.webTransport.selectProxy("http", "a.proxied.test", 80) == null) throw new AssertionError("expected reverse-bypass match");
    expect(null, vm.webTransport.selectProxy("http", "other.test", 80));

    // direct:// rule bypasses proxy.
    vm.webTransport.setProxyOverride(new String[][]{{"http", "direct://"}, {"*", "http://127.0.0.1:9999"}}, new String[0], false);
    expect(null, vm.webTransport.selectProxy("http", "example.com", 80));
    if (vm.webTransport.selectProxy("https", "example.com", 443) == null) throw new AssertionError("expected https rule after direct://");

    // Invalid rule and unsupported proxy schemes (e.g. socks://, socks5://) are rejected, never silently downgraded.
    for (String[][] bad : new String[][][]{
        {{"ftp", "http://127.0.0.1:8080"}},
        {{"*", "socks://127.0.0.1:1080"}},
        {{"*", "socks5://127.0.0.1:1080"}}
    }) {
      boolean badThrew = false;
      try { vm.webTransport.setProxyOverride(bad, new String[0], false); }
      catch (Vm.Thrown expected) { badThrew = true; }
      if (!badThrew) throw new AssertionError("expected invalid proxy rule rejected: " + Arrays.toString(bad[0]));
    }

    // Clear restores direct routing.
    vm.webTransport.clearProxyOverride();
    expect(null, vm.webTransport.selectProxy("http", "example.com", 80));

    // 3. Per-profile proxy isolation + ACTUAL loopback HTTP proxy forwarding (not just rule matching!).
    try (ServerSocket origin = new ServerSocket(0, 10, InetAddress.getLoopbackAddress());
         ServerSocket proxy = new ServerSocket(0, 10, InetAddress.getLoopbackAddress())) {
      int originPort = origin.getLocalPort();
      int proxyPort = proxy.getLocalPort();
      List<String> proxyRequests = Collections.synchronizedList(new ArrayList<>());
      Thread originThread = new Thread(() -> {
        for (int i = 0; i < 4; i++) {
          try (Socket s = origin.accept()) {
            BufferedReader r = new BufferedReader(new InputStreamReader(s.getInputStream(), StandardCharsets.ISO_8859_1));
            for (String line; (line = r.readLine()) != null && !line.isEmpty(); ) {}
            s.getOutputStream().write("HTTP/1.1 200 OK\r\nContent-Length: 13\r\nConnection: close\r\n\r\ndirect-origin".getBytes(StandardCharsets.ISO_8859_1));
            s.getOutputStream().flush();
          } catch (IOException ignored) { break; }
        }
      }, "test-origin");
      Thread proxyThread = new Thread(() -> {
        for (int i = 0; i < 4; i++) {
          try (Socket s = proxy.accept()) {
            BufferedReader r = new BufferedReader(new InputStreamReader(s.getInputStream(), StandardCharsets.ISO_8859_1));
            String first = r.readLine();
            if (first != null) proxyRequests.add(first);
            for (String line; (line = r.readLine()) != null && !line.isEmpty(); ) {}
            s.getOutputStream().write("HTTP/1.1 200 OK\r\nContent-Length: 9\r\nConnection: close\r\n\r\nvia-proxy".getBytes(StandardCharsets.ISO_8859_1));
            s.getOutputStream().flush();
          } catch (IOException ignored) { break; }
        }
      }, "test-proxy");
      originThread.setDaemon(true);
      proxyThread.setDaemon(true);
      originThread.start();
      proxyThread.start();

      // Configure profileId=7 with the loopback proxy, leaving profileId=0 (Default) direct.
      vm.webTransport.setProxyOverride(7L,
          new String[][]{{"*", "http://127.0.0.1:" + proxyPort}},
          new String[]{"<-loopback>"}, false);
      String targetUrl = "http://127.0.0.1:" + originPort + "/ping";
      URL u = new URL(targetUrl);
      try (WebTransport.Response r = vm.webTransport.sendHttp(vm, 7L, u, "127.0.0.1", originPort, "GET", Map.of(), null, null, c -> {}, s -> {})) {
        expect("via-proxy", new String(r.body().readAllBytes(), StandardCharsets.UTF_8));
      }
      if (proxyRequests.isEmpty() || !proxyRequests.get(0).equals("GET " + targetUrl + " HTTP/1.1"))
        throw new AssertionError("proxy did not receive absolute-URI request: " + proxyRequests);
      // Profile 0 (Default) goes direct to origin, unaffected by profile 7's proxy.
      try (WebTransport.Response r = vm.webTransport.sendHttp(vm, 0L, u, "127.0.0.1", originPort, "GET", Map.of(), null, null, c -> {}, s -> {})) {
        expect("direct-origin", new String(r.body().readAllBytes(), StandardCharsets.UTF_8));
      }
      // Clearing profile 7's proxy restores direct routing.
      vm.webTransport.clearProxyOverride(7L);
      try (WebTransport.Response r = vm.webTransport.sendHttp(vm, 7L, u, "127.0.0.1", originPort, "GET", Map.of(), null, null, c -> {}, s -> {})) {
        expect("direct-origin", new String(r.body().readAllBytes(), StandardCharsets.UTF_8));
      }

      // https:// proxy must initiate a TLS handshake (ClientHello 0x16), never plain HTTP.
      try (ServerSocket tlsProxy = new ServerSocket(0, 5, InetAddress.getLoopbackAddress())) {
        int[] firstByte = {-1};
        Thread t = new Thread(() -> {
          try (Socket s = tlsProxy.accept()) {
            firstByte[0] = s.getInputStream().read();
          } catch (IOException ignored) {}
        }, "test-https-proxy");
        t.setDaemon(true);
        t.start();
        vm.webTransport.setProxyOverride(7L,
            new String[][]{{"*", "https://127.0.0.1:" + tlsProxy.getLocalPort()}},
            new String[]{"<-loopback>"}, false);
        try {
          vm.webTransport.sendHttp(vm, 7L, u, "127.0.0.1", originPort, "GET", Map.of(), null, null, c -> {}, s -> {});
        } catch (IOException expected) {}
        t.join(2000);
        if (firstByte[0] != 0x16) throw new AssertionError("expected TLS ClientHello (0x16) to https:// proxy, got 0x" + Integer.toHexString(firstByte[0]));
        vm.webTransport.clearProxyOverride(7L);
      }
    }
  }

  private interface ProxyFactoryStub {
    String[] getSupportedFeatures();
    java.lang.reflect.InvocationHandler getProxyController();
  }

  private static void checkIconCacheLifetimeAndFileTitles() {
    if (WebIcons.lifetime(Map.of("Cache-Control", "public, max-age=60")) <= 0)
      throw new AssertionError("expected positive lifetime for public, max-age=60");
    expect(0L, WebIcons.lifetime(Map.of("Cache-Control", "private, max-age=60")));
    expect(0L, WebIcons.lifetime(Map.of("Cache-Control", "public, max-age=60, no-store")));
    expect(0L, WebIcons.lifetime(Map.of("Cache-Control", "public, max-age=60", "Vary", "Cookie")));
    expect(0L, WebIcons.lifetime(Map.of("Cache-Control", "public, max-age=60", "Set-Cookie", "a=1")));
    expect(0L, WebIcons.lifetime(Map.of("Cache-Control", "public, max-age=60", "Age", "60")));
    expect("readme.html", WebHistory.title("", "file:///data/app/readme.html?x=1#top"));
    expect("example.com/a", WebHistory.title("", "https://example.com/a"));
    expect("Custom", WebHistory.title("Custom", "file:///data/app/readme.html"));
  }

  // Genuine d8-compiled DEX containing com.test.OptionalClient and com.test.OptionalInterceptClient
  // (both extending android.webkit.WebViewClient and declaring unusedOptional(com.missing.OptionalDep)
  // while com.missing.OptionalDep is absent from the DEX — issue #1684).
  private static final String OPTIONAL_CLIENT_DEX_B64 =
      "ZGV4CjAzOAAh1S29WKtJuV2wLnWAqleoEQ22cBCnOzWYBAAAcAAAAHhWNBIAAAAAAAAAAAQEAAAQAAAAcAAAAAgAAACwAAAAAwAAANAAAAAAAAAAAAAAAAYAAAD0AAAAAgAAACQBAAA0AwAAZAEAAPYBAAD+AQAAAwIAACgCAABOAgAAaAIAAIgCAACjAgAAvgIAAOICAAD3AgAAFQMAABgDAAAcAwAANAMAAEQDAAACAAAAAwAAAAQAAAAFAAAABgAAAAcAAAAIAAAACwAAAAEAAAABAAAA6AEAAAsAAAAHAAAAAAAAAAwAAAAHAAAA8AEAAAMAAQAAAAAABQABAAAAAAAFAAIADgAAAAYAAQAAAAAABgAAAA0AAAAGAAIADgAAAAUAAAABAAAAAwAAAAAAAAAJAAAAAAAAAOMDAAAAAAAABgAAAAEAAAADAAAAAAAAAAoAAAAAAAAA8QMAAAAAAAABAAEAAQAAAM4BAAAEAAAAcBAAAAAADgACAAIAAAAAANIBAAABAAAADgAAAAMAAwAAAAAA1wEAAAIAAAASAREBAQABAAEAAADdAQAABAAAAHAQAAAAAA4AAgACAAAAAADhAQAAAQAAAA4ABAAOAAUBAA4ACQIAAA4ABwAOAAgBAA4AAAACAAAAAgAAAAEAAAAEAAY8aW5pdD4AA0xMTAAjTGFuZHJvaWQvd2Via2l0L1dlYlJlc291cmNlUmVxdWVzdDsAJExhbmRyb2lkL3dlYmtpdC9XZWJSZXNvdXJjZVJlc3BvbnNlOwAYTGFuZHJvaWQvd2Via2l0L1dlYlZpZXc7AB5MYW5kcm9pZC93ZWJraXQvV2ViVmlld0NsaWVudDsAGUxjb20vbWlzc2luZy9PcHRpb25hbERlcDsAGUxjb20vdGVzdC9PcHRpb25hbENsaWVudDsAIkxjb20vdGVzdC9PcHRpb25hbEludGVyY2VwdENsaWVudDsAE09wdGlvbmFsQ2xpZW50LmphdmEAHE9wdGlvbmFsSW50ZXJjZXB0Q2xpZW50LmphdmEAAVYAAlZMABZzaG91bGRJbnRlcmNlcHRSZXF1ZXN0AA51bnVzZWRPcHRpb25hbACcAX5+RDh7ImJhY2tlbmQiOiJkZXgiLCJjb21waWxhdGlvbi1tb2RlIjoiZGVidWciLCJoYXMtY2hlY2tzdW1zIjpmYWxzZSwibWluLWFwaSI6MjYsInNoYS0xIjoiMDg0YTg5MTI2YWUwNTk2YzU5OTE0M2RmNTdhNjU0NjQ2YWYyODMxMyIsInZlcnNpb24iOiI5LjIuNC1kZXYifQAAAAEBAYGABOQCAgH8AgAAAQIDgYAEpAMEAZADAQG8AwAMAAAAAAAAAAEAAAAAAAAAAQAAABAAAABwAAAAAgAAAAgAAACwAAAAAwAAAAMAAADQAAAABQAAAAYAAAD0AAAABgAAAAIAAAAkAQAAASAAAAUAAABkAQAAAyAAAAUAAADOAQAAARAAAAIAAADoAQAAAiAAABAAAAD2AQAAACAAAAIAAADjAwAAABAAAAEAAAAEBAAA";

  private static void checkWebViewClientMissingOptionalClassResilience() {
    // Load the genuine DEX with OptionalClient & OptionalInterceptClient referencing missing com.missing.OptionalDep.
    DexFile dex = new DexFile(ByteBuffer.wrap(Base64.getDecoder().decode(OPTIONAL_CLIENT_DEX_B64)));
    Vm vm = new Vm(List.of(dex), "dev.apksim.test");
    // Prove com.missing.OptionalDep is genuinely absent while OptionalClient declares unusedOptional(OptionalDep).
    if (vm.definition("Lcom/missing/OptionalDep;") != null)
      throw new AssertionError("expected com.missing.OptionalDep to be absent");
    DexClass optDef = vm.definition("Lcom/test/OptionalClient;");
    if (optDef == null || optDef.declared(vm.key("unusedOptional", "(Lcom/missing/OptionalDep;)V")) == null)
      throw new AssertionError("expected OptionalClient.unusedOptional(OptionalDep) in DEX");
    boolean missingThrew = false;
    try {
      vm.callStatic("Ljava/lang/Class;", "forName", "(Ljava/lang/String;)Ljava/lang/Class;", "com.missing.OptionalDep");
    } catch (Vm.Thrown expected) {
      if (vm.isInstance(expected.value, "Ljava/lang/ClassNotFoundException;")) missingThrew = true;
    }
    if (!missingThrew) throw new AssertionError("expected Class.forName(com.missing.OptionalDep) to throw ClassNotFoundException");

    vm.framework.launch("Landroid/app/Activity;");
    Vm.Obj activity = vm.framework.stack.element().activity;
    Vm.Obj peer = vm.construct("Landroid/webkit/WebView;", "(Landroid/content/Context;)V", activity);
    Web web = (Web) peer.data;

    // 1. OptionalClient (no shouldInterceptRequest override) loads URL without NoClassDefFoundError and asks() == false.
    Vm.Obj optClient = vm.construct("Lcom/test/OptionalClient;");
    web.setWebViewClient(optClient);
    expect(false, web.asks());
    web.loadUrl("about:blank");

    // 2. OptionalInterceptClient (overrides shouldInterceptRequest AND references missing OptionalDep) -> asks() == true.
    Vm.Obj optIntercept = vm.construct("Lcom/test/OptionalInterceptClient;");
    web.setWebViewClient(optIntercept);
    expect(true, web.asks());
    web.loadUrl("about:blank");

    web.setWebViewClient(null);
    web.destroy();
  }

  // Minimal d8-compiled DEX declaring org.chromium.support_lib_boundary.WebMessageListenerBoundaryInterface#onPostMessage.
  private static final String BOUNDARY_LISTENER_DEX_B64 =
      "ZGV4CjAzOABCraJBtsjL8KviC7kPAmmC3y/lB3+1I+AYAwAAcAAAAHhWNBIAAAAAAAAAAJwCAAALAAAAcAAAAAcAAACcAAAAAQAAALgAAAAAAAAAAAAAAAEAAADEAAAAAQAAAMwAAAAsAgAA7AAAAPoAAAANAQAAJwEAADsBAABiAQAAqwEAAK4BAAC2AQAA4AEAAOMBAADyAQAAAAAAAAEAAAACAAAAAwAAAAQAAAAFAAAACAAAAAYAAAAFAAAA7AAAAAQAAAAJAAAABAAAAAEGAAACAAAAAAAAAAcAAAAAAAAAkwIAAAAAAAAFAAAAAQADAAAABgADABFMYW5kcm9pZC9uZXQvVXJpOwAYTGFuZHJvaWQvd2Via2l0L1dlYlZpZXc7ABJMamF2YS9sYW5nL09iamVjdDsAJUxqYXZhL2xhbmcvcmVmbGVjdC9JbnZvY2F0aW9uSGFuZGxlcjsAR0xvcmcvY2hyb21pdW0vc3VwcG9ydF9saWJfYm91bmRhcnkvV2ViTWVzc2FnZUxpc3RlbmVyQm91bmRhcnlJbnRlcmZhY2U7AAFWAAZWTExMWkwAKFdlYk1lc3NhZ2VMaXN0ZW5lckJvdW5kYXJ5SW50ZXJmYWNlLmphdmEAAVoADW9uUG9zdE1lc3NhZ2UAngF+fkQ4eyJiYWNrZW5kIjoiZGV4IiwiY29tcGlsYXRpb24tbW9kZSI6InJlbGVhc2UiLCJoYXMtY2hlY2tzdW1zIjpmYWxzZSwibWluLWFwaSI6MjYsInNoYS0xIjoiYWJhYWI0NjliNWViZDRkZDJiYjkxYmEwZWQ2ZjQ1Mjc3ZmFhZTRjYSIsInZlcnNpb24iOiI4LjYuMi1kZXYifQAAAAABAIEIAAAKAAAAAAAAAAEAAAAAAAAAAQAAAAsAAABwAAAAAgAAAAcAAACcAAAAAwAAAAEAAAC4AAAABQAAAAEAAADEAAAABgAAAAEAAADMAAAAARAAAAEAAADsAAAAAiAAAAsAAAD6AAAAACAAAAEAAACTAgAAABAAAAEAAACcAgAA";

  private static void checkWebMessageListenerSemantics() throws Exception {
    DexFile boundaryDex = new DexFile(ByteBuffer.wrap(Base64.getDecoder().decode(BOUNDARY_LISTENER_DEX_B64)));
    Vm vm = new Vm(List.of(boundaryDex), "dev.apksim.test");
    vm.framework.launch("Landroid/app/Activity;");
    Vm.Obj activity = vm.framework.stack.element().activity;
    Vm.Obj peer = vm.construct("Landroid/webkit/WebView;", "(Landroid/content/Context;)V", activity);
    Web web = (Web) peer.data;
    WebMessages wm = new WebMessages(web);

    List<String> heard = new ArrayList<>();
    List<Vm.Obj> replyHandlers = new ArrayList<>();
    Vm.Obj listener = vm.valueObject("Ljava/lang/reflect/InvocationHandler;");
    listener.data = new Dynamic.Target() {
      public boolean matches(String key) { return key.startsWith("invoke("); }
      public Object call(Vm guest, String key, Object[] words) {
        Object[] callArgs = (Object[]) words[3];
        Vm.Obj msgH = (Vm.Obj) callArgs[1];
        Vm.Obj originUri = (Vm.Obj) callArgs[2];
        boolean isMain = Boolean.TRUE.equals(callArgs[3]);
        Vm.Obj replyH = (Vm.Obj) callArgs[4];
        Vm.Obj msgMethod = (Vm.Obj) guest.call(
            guest.callStatic("Ljava/lang/Class;", "forName", "(Ljava/lang/String;)Ljava/lang/Class;",
                "android.webkit.WebMessage"),
            "getMethod", "(Ljava/lang/String;[Ljava/lang/Class;)Ljava/lang/reflect/Method;",
            "getData", Interpreter.newArray(guest, "[Ljava/lang/Class;", 0));
        String data = (String) guest.call(msgH, "invoke",
            "(Ljava/lang/Object;Ljava/lang/reflect/Method;[Ljava/lang/Object;)Ljava/lang/Object;",
            null, msgMethod, null);
        heard.add(data + "|" + GuestUri.of(originUri).text() + "|" + isMain);
        replyHandlers.add(replyH);
        return null;
      }
    };

    // 1. Duplicate listener name throws IllegalArgumentException; removing lets it be added again.
    wm.addListener("app", new String[]{"https://good.example"}, listener);
    boolean dupThrew = false;
    try {
      wm.addListener("app", new String[]{"*"}, listener);
    } catch (Vm.Thrown expected) {
      if (expected.getCause() instanceof IllegalArgumentException) dupThrew = true;
    }
    if (!dupThrew) throw new AssertionError("expected duplicate listener name to throw IllegalArgumentException");
    wm.removeListener("app");
    wm.addListener("app", new String[]{"https://good.example"}, listener);
    wm.addListener("other", new String[]{"https://good.example"}, listener);
    wm.addListener("files", new String[]{"file://"}, listener);
    wm.addListener("custom", new String[]{"custom://app.example"}, listener);

    // 2. Generated JS is strict, uses window.origin, rejects non-string postMessage, and guards the reply hook.
    int gen1 = wm.nextGen();
    wm.onCommit("https://good.example/");
    String script = wm.script("apksim-bridge-", gen1);
    if (!script.contains("'use strict';")) throw new AssertionError("expected strict mode in WebMessages script");
    if (!script.contains("window.origin")) throw new AssertionError("expected window.origin in WebMessages script");
    if (!script.contains("typeof data!=='string')throw new TypeError")) {
      throw new AssertionError("expected non-string TypeError guard in WebMessages script");
    }
    if (!script.contains("O===\"file://\"")) throw new AssertionError("expected file:// rule check in WebMessages script");
    if (!script.contains("O===\"custom://app.example\"")) throw new AssertionError("expected custom scheme rule check");
    if (!script.contains("if(O==='apksim-file://')O='file://';")) {
      throw new AssertionError("expected apksim-file:// O normalization in WebMessages script");
    }
    if (script.contains("LOC==='apksim-file://'")) {
      throw new AssertionError("LOC must stay raw so replyScript location.origin matches PageTexts frames");
    }
    if (!script.contains("for(var any in listeners){DP(window,RKEY,")) {
      throw new AssertionError("expected reply hook scoped to matching pages only");
    }

    // 3. Same document + listener name reuses one reply proxy; different name or frame gets its own.
    wm.handle(Map.of("k", "mp", "op", "listener", "g", gen1, "doc", "doc-a", "l", "https://good.example",
        "name", "app", "data", "m1", "ports", List.of()), "https://good.example", true, 10L);
    wm.handle(Map.of("k", "mp", "op", "listener", "g", gen1, "doc", "doc-a", "l", "https://good.example",
        "name", "app", "data", "m2", "ports", List.of()), "https://good.example", true, 11L);
    wm.handle(Map.of("k", "mp", "op", "listener", "g", gen1, "doc", "doc-a", "l", "https://good.example",
        "name", "other", "data", "m3", "ports", List.of()), "https://good.example", true, 12L);
    wm.handle(Map.of("k", "mp", "op", "listener", "g", gen1, "doc", "doc-iframe", "l", "null",
        "name", "app", "data", "m4", "ports", List.of()), "https://good.example", false, 13L);
    expect(4, replyHandlers.size());
    if (replyHandlers.get(0) != replyHandlers.get(1)) throw new AssertionError("expected same reply proxy for same doc+name");
    if (replyHandlers.get(0) == replyHandlers.get(2)) throw new AssertionError("expected distinct reply proxy for different name");
    if (replyHandlers.get(0) == replyHandlers.get(3)) throw new AssertionError("expected distinct reply proxy for iframe doc");

    // 4. Same-document hash moves keep the active load and reply proxy alive.
    for (int i = 0; i < 5; i++) wm.nextGen();
    wm.handle(Map.of("k", "mp", "op", "listener", "g", gen1, "doc", "doc-a", "l", "https://good.example",
        "name", "app", "data", "after-hash", "ports", List.of()), "https://good.example", true, 14L);
    expect(5, replyHandlers.size());
    if (replyHandlers.get(0) != replyHandlers.get(4)) throw new AssertionError("expected same reply proxy after hash move");
    String replyJsBeforeCommit = wm.replyJs(1, "app", "hi");
    if (replyJsBeforeCommit == null || !replyJsBeforeCommit.contains("if(location.origin===\"https://good.example\")")) {
      throw new AssertionError("expected active reply JS with location.origin guard, got: " + replyJsBeforeCommit);
    }

    // 5. Navigating to a new document clears old replies and yields a new reply proxy.
    int gen2 = wm.nextGen();
    wm.onCommit("https://good.example/next");
    expect(null, wm.replyJs(1, "app", "secret"));
    wm.handle(Map.of("k", "mp", "op", "listener", "g", gen2, "doc", "doc-b", "l", "https://good.example",
        "name", "app", "data", "next-doc", "ports", List.of()), "https://good.example", true, 15L);
    expect(6, replyHandlers.size());
    if (replyHandlers.get(0) == replyHandlers.get(5)) throw new AssertionError("expected new reply proxy after navigation");

    // 6. file:// rule matches file:// origin and reports "null" to the app; custom scheme matches only its origin.
    wm.handle(Map.of("k", "mp", "op", "listener", "g", gen2, "doc", "doc-file", "l", "file://",
        "name", "files", "data", "from-file", "ports", List.of()), "file://", true, 16L);
    wm.handle(Map.of("k", "mp", "op", "listener", "g", gen2, "doc", "doc-web", "l", "https://good.example",
        "name", "files", "data", "rejected", "ports", List.of()), "https://good.example", true, 17L);
    wm.handle(Map.of("k", "mp", "op", "listener", "g", gen2, "doc", "doc-custom", "l", "custom://app.example",
        "name", "custom", "data", "from-custom", "ports", List.of()), "custom://app.example", true, 18L);
    expect("from-file|null|true", heard.get(6));
    expect("from-custom|custom://app.example|true", heard.get(7));
    expect(8, heard.size());

    // 7. Removing a listener stops messages from already-loaded pages.
    wm.removeListener("app");
    wm.handle(Map.of("k", "mp", "op", "listener", "g", gen2, "doc", "doc-b", "l", "https://good.example",
        "name", "app", "data", "ignored", "ports", List.of()), "https://good.example", true, 19L);
    expect(8, heard.size());

    web.destroy();
  }

  public static void main(String[] args) throws Exception {
    checkLocations();
    checkHosts();
    checkHttpResponse();
    checkOfflineGating();
    checkErrors();
    checkHistory();
    checkWebSocketSecurityAndLifecycle();
    checkNetworkHostAllowedWithoutOnlineWebView();
    checkWebMessageOriginRulesAndPorts();
    checkWebMessageListenerSemantics();
    checkHeadersAndFramingEdgeCases();
    checkProxyOverrideRulesAndRouting();
    checkIconCacheLifetimeAndFileTitles();
    checkWebViewClientMissingOptionalClassResilience();
    System.out.println("ART online WebView helpers passed");
  }
}

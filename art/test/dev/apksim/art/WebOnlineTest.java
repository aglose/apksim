package dev.apksim.art;

import java.io.*;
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

  private static void checkNetworkHostRequiresOnlineWebView() {
    boolean rejected = false;
    try {
      new Main().parse(new String[]{"--engine", "art", "--no-defaults", "--headless",
          "--network-host", "api.example.test=127.0.0.1:8080", "testapks/keyboard-fixture/keyboard-fixture.apk"});
    } catch (IllegalArgumentException expected) {
      rejected = expected.getMessage() != null && expected.getMessage().contains("--webview on");
    } catch (Throwable ignored) {}
    if (!rejected) throw new AssertionError("expected --network-host without --webview on to be rejected");
  }

  public static void main(String[] args) throws Exception {
    checkLocations();
    checkHosts();
    checkHttpResponse();
    checkOfflineGating();
    checkErrors();
    checkHistory();
    checkWebSocketSecurityAndLifecycle();
    checkNetworkHostRequiresOnlineWebView();
    System.out.println("ART online WebView helpers passed");
  }
}

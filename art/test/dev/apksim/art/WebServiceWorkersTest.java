package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import dev.apksim.net.BrowserJson;
import dev.apksim.webview.BrowserProvider;
import java.io.*;
import java.net.*;
import java.nio.charset.StandardCharsets;
import java.util.*;
import java.util.concurrent.*;
import java.util.concurrent.atomic.AtomicInteger;
import java.util.function.Consumer;

/** Portable tests for ART WebView Service Workers: CacheStorage persistence, fetch options, redirects, relative URLs. */
public final class WebServiceWorkersTest {
  private static final String PREFIX = "apksim-sw-test:";

  private static void expect(Object want, Object got) {
    if (!Objects.equals(want, got)) throw new AssertionError("expected " + want + ", got " + got);
  }

  private static void check(boolean cond, String detail) {
    if (!cond) throw new AssertionError(detail);
  }

  private static final class MockPage implements BrowserProvider.Page {
    final BlockingQueue<String> replies = new LinkedBlockingQueue<>();
    @Override public long id() { return 1; }
    @Override public void resize(int w, int h, int ow, boolean oh, float d) {}
    @Override public void shown(boolean v) {}
    @Override public void transparent(boolean t) {}
    @Override public void focus(boolean f) {}
    @Override public void load(BrowserProvider.LoadRequest r) {}
    @Override public void post(long f, byte[] u, byte[] b) {}
    @Override public void clearHistory() {}
    @Override public void stop(long t, boolean r) {}
    @Override public void decide(long d, boolean a) {}
    @Override public void evaluate(String s, boolean w, Consumer<String> c) {}
    @Override public void call(long t, String s, boolean w, boolean u) {}
    @Override public void tap(long t, String s, float x, float y) {}
    @Override public void text(long t, int w, String tx, int st, int l) {}
    @Override public void command(long t, String n, String c) {}
    @Override public void key(long t, boolean d, int c, String tx, int m, boolean r, String cm, String cl) {}
    @Override public void answerBridge(long callId, String jsonResult) {
      replies.add(jsonResult == null ? "" : jsonResult);
    }
    @Override public void close() {}
  }

  private static Map<String, Object> bridge(WebServiceWorkers sw, String frameOrigin, String json) throws Exception {
    MockPage page = new MockPage();
    sw.handleBridge(page, 1L, json, frameOrigin);
    String reply = page.replies.poll(10, TimeUnit.SECONDS);
    check(reply != null, "bridge timed out for " + json);
    return BrowserJson.parseObject(reply);
  }

  private static WebServiceWorkers.Transport loopbackTransport() {
    return (vm, profileId, url, method, headers, body, cookie, keepCookie) -> {
      URL u = new URL(url);
      int port = u.getPort() < 0 ? u.getDefaultPort() : u.getPort();
      return vm.webTransport.sendHttp(vm, profileId, u, u.getHost(), port, method, headers, body, cookie, keepCookie, ignored -> {});
    };
  }

  private static Vm newOnlineVm() throws IOException {
    Vm vm = new Vm(List.of(), "dev.apksim.test");
    vm.framework.manifest = Apk.read(java.nio.file.Path.of("testapks/view-fixture/view-fixture.apk")).manifest();
    vm.framework.manifest.startTag("uses-permission", Map.of("android:name", "android.permission.INTERNET"));
    vm.nativeWebView = true;
    vm.network = vm.networkAllowed = true;
    return vm;
  }

  private static Web newWeb(Vm vm) {
    vm.framework.launch("Landroid/app/Activity;");
    Obj activity = vm.framework.stack.element().activity;
    Obj peer = vm.construct("Landroid/webkit/WebView;", "(Landroid/content/Context;)V", activity);
    return (Web) peer.data;
  }

  private static void checkCachePersistenceAndIsolation() throws Exception {
    Vm vm = new Vm(List.of(), "dev.apksim.test");
    Web web = newWeb(vm);
    WebServiceWorkers sw = new WebServiceWorkers(web);
    String originA = "https://a.example.test";
    String originB = "https://b.example.test";

    // Untrusted origin is rejected.
    Map<String, Object> bad = bridge(sw, "http://insecure.example.test", "{\"k\":\"sw\",\"op\":\"cacheKeys\"}");
    check(bad.get("error") != null, "expected untrusted origin error: " + bad);

    // Put entries across two caches on originA, verify insertion order and match semantics.
    expect(true, bridge(sw, originA, "{\"k\":\"sw\",\"op\":\"cacheOpen\",\"name\":\"v1\"}").get("ok"));
    expect(true, bridge(sw, originA, "{\"k\":\"sw\",\"op\":\"cacheHas\",\"name\":\"v1\"}").get("ok"));
    expect(false, bridge(sw, originA, "{\"k\":\"sw\",\"op\":\"cacheHas\",\"name\":\"v2\"}").get("ok"));
    String bodyB64 = Base64.getEncoder().encodeToString("hello-cache".getBytes(StandardCharsets.UTF_8));
    expect(true, bridge(sw, originA, "{\"k\":\"sw\",\"op\":\"cachePut\",\"name\":\"v1\",\"url\":\"https://a.example.test/app/a\","
        + "\"status\":200,\"statusText\":\"OK\",\"headers\":{\"content-type\":\"text/plain\"},\"body\":\"" + bodyB64
        + "\",\"responseUrl\":\"https://a.example.test/app/final\",\"redirected\":true}").get("ok"));
    String body2B64 = Base64.getEncoder().encodeToString("second".getBytes(StandardCharsets.UTF_8));
    expect(true, bridge(sw, originA, "{\"k\":\"sw\",\"op\":\"cachePut\",\"name\":\"v2\",\"url\":\"https://a.example.test/app/b\","
        + "\"status\":200,\"statusText\":\"OK\",\"headers\":{},\"body\":\"" + body2B64 + "\"}").get("ok"));

    // A second WebServiceWorkers instance (simulating a new WebView/document in the same VM & profile) sees persisted caches.
    WebServiceWorkers sw2 = new WebServiceWorkers(web);
    expect(List.of("v1", "v2"), bridge(sw2, originA, "{\"k\":\"sw\",\"op\":\"cacheKeys\"}").get("keys"));
    Map<String, Object> hit = bridge(sw2, originA, "{\"k\":\"sw\",\"op\":\"cacheMatch\",\"url\":\"https://a.example.test/app/a\"}");
    expect(true, hit.get("found"));
    expect(200L, ((Number) hit.get("status")).longValue());
    expect("https://a.example.test/app/final", hit.get("url"));
    expect(true, hit.get("redirected"));
    expect(bodyB64, hit.get("body"));

    // Origin B cannot see Origin A's caches.
    expect(List.of(), bridge(sw2, originB, "{\"k\":\"sw\",\"op\":\"cacheKeys\"}").get("keys"));
    expect(false, bridge(sw2, originB, "{\"k\":\"sw\",\"op\":\"cacheMatch\",\"url\":\"https://a.example.test/app/a\"}").get("found"));

    // Entry keys, matchAll, deleteEntry, cacheDelete.
    expect(List.of("https://a.example.test/app/a"),
        bridge(sw2, originA, "{\"k\":\"sw\",\"op\":\"cacheEntryKeys\",\"name\":\"v1\"}").get("keys"));
    List<?> allV1 = (List<?>) bridge(sw2, originA, "{\"k\":\"sw\",\"op\":\"cacheMatchAll\",\"name\":\"v1\"}").get("entries");
    expect(1, allV1.size());
    expect(true, bridge(sw2, originA, "{\"k\":\"sw\",\"op\":\"cacheDeleteEntry\",\"name\":\"v1\",\"url\":\"https://a.example.test/app/a\"}").get("ok"));
    expect(false, bridge(sw2, originA, "{\"k\":\"sw\",\"op\":\"cacheMatch\",\"name\":\"v1\",\"url\":\"https://a.example.test/app/a\"}").get("found"));
    expect(true, bridge(sw2, originA, "{\"k\":\"sw\",\"op\":\"cacheDelete\",\"name\":\"v1\"}").get("ok"));
    expect(List.of("v2"), bridge(sw2, originA, "{\"k\":\"sw\",\"op\":\"cacheKeys\"}").get("keys"));

    // WebStorage.deleteOrigin clears only that origin; deleteAllData clears the profile.
    expect(true, bridge(sw2, originB, "{\"k\":\"sw\",\"op\":\"cacheOpen\",\"name\":\"b1\"}").get("ok"));
    Obj storage = Web.Storage.getInstance(vm);
    vm.call(storage, "deleteOrigin", "(Ljava/lang/String;)V", originA);
    expect(List.of(), bridge(sw2, originA, "{\"k\":\"sw\",\"op\":\"cacheKeys\"}").get("keys"));
    expect(List.of("b1"), bridge(sw2, originB, "{\"k\":\"sw\",\"op\":\"cacheKeys\"}").get("keys"));
    vm.call(storage, "deleteAllData", "()V");
    expect(List.of(), bridge(sw2, originB, "{\"k\":\"sw\",\"op\":\"cacheKeys\"}").get("keys"));
  }

  private record RecordedHttp(String method, String target, Map<String, String> headers, String body) {}

  private static final class LoopbackServer implements AutoCloseable {
    final ServerSocket socket;
    final int port;
    final List<RecordedHttp> requests = Collections.synchronizedList(new ArrayList<>());
    private volatile boolean closed;

    LoopbackServer() throws IOException {
      socket = new ServerSocket(0, 32, InetAddress.getByName("127.0.0.1"));
      port = socket.getLocalPort();
      Thread t = new Thread(this::serve, "sw-test-http");
      t.setDaemon(true);
      t.start();
    }

    String origin() { return "http://127.0.0.1:" + port; }

    private void serve() {
      while (!closed) {
        try {
          Socket s = socket.accept();
          Thread h = new Thread(() -> handle(s), "sw-test-conn");
          h.setDaemon(true);
          h.start();
        } catch (IOException e) {
          break;
        }
      }
    }

    private void handle(Socket s) {
      try (Socket sock = s) {
        sock.setSoTimeout(5000);
        InputStream in = new BufferedInputStream(sock.getInputStream());
        String first = readLine(in);
        if (first == null || first.isEmpty()) return;
        String[] parts = first.split(" ");
        String method = parts[0], target = parts.length > 1 ? parts[1] : "/";
        Map<String, String> hdrs = new TreeMap<>(String.CASE_INSENSITIVE_ORDER);
        for (String line; (line = readLine(in)) != null && !line.isEmpty(); ) {
          int colon = line.indexOf(':');
          if (colon > 0) hdrs.put(line.substring(0, colon).strip(), line.substring(colon + 1).strip());
        }
        int len = hdrs.containsKey("Content-Length") ? Integer.parseInt(hdrs.get("Content-Length")) : 0;
        byte[] bodyBytes = len > 0 ? in.readNBytes(len) : new byte[0];
        String body = new String(bodyBytes, StandardCharsets.UTF_8);
        requests.add(new RecordedHttp(method, target, hdrs, body));

        OutputStream out = sock.getOutputStream();
        if (target.equals("/workers/sw.js")) {
          writeResp(out, 200, "OK", Map.of("Content-Type", "application/javascript"), SW_SCRIPT);
        } else if (target.equals("/workers/redir")) {
          writeResp(out, 302, "Found", Map.of("Location", "final", "Set-Cookie", "hop=yes; Path=/"), "redirecting");
        } else if (target.equals("/workers/redir-301")) {
          writeResp(out, 301, "Moved Permanently", Map.of("Location", "/workers/echo"), "");
        } else if (target.equals("/workers/redir-303")) {
          writeResp(out, 303, "See Other", Map.of("Location", "/workers/echo"), "");
        } else if (target.equals("/workers/redir-307")) {
          writeResp(out, 307, "Temporary Redirect", Map.of("Location", "/workers/echo"), "");
        } else if (target.equals("/workers/redir-308")) {
          writeResp(out, 308, "Permanent Redirect", Map.of("Location", "/workers/echo"), "");
        } else if (target.equals("/workers/redir-no-loc")) {
          writeResp(out, 302, "Found", Map.of("Content-Type", "text/plain"), "no-location-body");
        } else if (target.equals("/workers/evil-redir")) {
          writeResp(out, 302, "Found", Map.of("Location", "https://evil.example.test/steal"), "");
        } else if (target.startsWith("/workers/chain/")) {
          int n = Integer.parseInt(target.substring("/workers/chain/".length()));
          if (n <= 0) writeResp(out, 200, "OK", Map.of("Content-Type", "text/plain"), "chain-done");
          else writeResp(out, 302, "Found", Map.of("Location", "/workers/chain/" + (n - 1)), "");
        } else if (target.equals("/workers/final")) {
          String cookie = hdrs.getOrDefault("Cookie", "");
          writeResp(out, 200, "OK", Map.of("Content-Type", "text/plain", "X-Cookie-Seen", cookie), "final-body");
        } else if (target.equals("/workers/echo")) {
          String summary = method + "|" + hdrs.getOrDefault("Content-Type", "")
              + "|" + hdrs.getOrDefault("X-Keep", "")
              + "|" + hdrs.getOrDefault("X-Old", "")
              + "|" + hdrs.getOrDefault("X-New", "")
              + "|" + hdrs.getOrDefault("Cookie", "")
              + "|" + body;
          writeResp(out, 200, "OK", Map.of("Content-Type", "text/plain"), summary);
        } else if (target.equals("/workers/data.json")) {
          writeResp(out, 200, "OK", Map.of("Content-Type", "application/json"), "from-workers-dir");
        } else if (target.equals("/workers/rel-cached.txt")) {
          writeResp(out, 200, "OK", Map.of("Content-Type", "text/plain"), "rel-from-workers");
        } else if (target.equals("/app/data.json")) {
          writeResp(out, 200, "OK", Map.of("Content-Type", "application/json"), "WRONG-from-app-dir");
        } else {
          writeResp(out, 404, "Not Found", Map.of("Content-Type", "text/plain"), "not-found:" + target);
        }
      } catch (IOException ignored) {}
    }

    private static String readLine(InputStream in) throws IOException {
      ByteArrayOutputStream b = new ByteArrayOutputStream();
      for (int c; (c = in.read()) != -1; ) {
        if (c == '\n') return b.toString(StandardCharsets.ISO_8859_1).stripTrailing();
        b.write(c);
      }
      return b.size() == 0 ? null : b.toString(StandardCharsets.ISO_8859_1).stripTrailing();
    }

    private static void writeResp(OutputStream out, int status, String reason, Map<String, String> headers, String body) throws IOException {
      byte[] bytes = body.getBytes(StandardCharsets.UTF_8);
      StringBuilder sb = new StringBuilder("HTTP/1.1 ").append(status).append(' ').append(reason).append("\r\n");
      for (var e : headers.entrySet()) sb.append(e.getKey()).append(": ").append(e.getValue()).append("\r\n");
      sb.append("Content-Length: ").append(bytes.length).append("\r\nConnection: close\r\n\r\n");
      out.write(sb.toString().getBytes(StandardCharsets.ISO_8859_1));
      out.write(bytes);
      out.flush();
    }

    @Override public void close() throws IOException {
      closed = true;
      socket.close();
    }
  }

  private static String decodeBody(Map<String, Object> resp) {
    Object b = resp.get("body");
    if (b == null || b.toString().isEmpty()) return "";
    return new String(Base64.getDecoder().decode(b.toString()), StandardCharsets.UTF_8);
  }

  private static void checkHttpRedirectsAndCredentials(LoopbackServer server) throws Exception {
    Vm vm = newOnlineVm();
    Web web = newWeb(vm);
    WebServiceWorkers sw = new WebServiceWorkers(web, loopbackTransport());
    String origin = server.origin();
    String payloadB64 = Base64.getEncoder().encodeToString("payload-data".getBytes(StandardCharsets.UTF_8));

    // 1. Default follow: 302 with relative Location + fragment preserved (and not sent on wire) + cookie carried across hop.
    Map<String, Object> follow = bridge(sw, origin,
        "{\"k\":\"sw\",\"op\":\"fetch\",\"url\":\"" + origin + "/workers/redir#sec\",\"method\":\"GET\",\"headers\":{},\"credentials\":\"same-origin\",\"redirect\":\"follow\",\"body\":\"\"}");
    expect(true, follow.get("ok"));
    expect(200L, ((Number) follow.get("status")).longValue());
    expect(origin + "/workers/final#sec", follow.get("url"));
    expect(true, follow.get("redirected"));
    expect("final-body", decodeBody(follow));
    @SuppressWarnings("unchecked")
    Map<String, Object> followHeaders = (Map<String, Object>) follow.get("headers");
    expect("hop=yes", followHeaders.get("X-Cookie-Seen"));
    check(server.requests.stream().noneMatch(r -> r.target.contains("#")), "fragment leaked on wire: " + server.requests);

    // 2. credentials: 'omit' neither sends stored cookie nor persists Set-Cookie across redirect hops.
    Map<String, Object> omit = bridge(sw, origin,
        "{\"k\":\"sw\",\"op\":\"fetch\",\"url\":\"" + origin + "/workers/redir\",\"method\":\"GET\",\"headers\":{},\"credentials\":\"omit\",\"redirect\":\"follow\",\"body\":\"\"}");
    expect(200L, ((Number) omit.get("status")).longValue());
    @SuppressWarnings("unchecked")
    Map<String, Object> omitHeaders = (Map<String, Object>) omit.get("headers");
    expect("", omitHeaders.get("X-Cookie-Seen"));

    // 3. 301 POST -> GET, body dropped, Content-Type dropped, X-Keep preserved.
    Map<String, Object> r301 = bridge(sw, origin,
        "{\"k\":\"sw\",\"op\":\"fetch\",\"url\":\"" + origin + "/workers/redir-301\",\"method\":\"POST\","
            + "\"headers\":{\"Content-Type\":\"application/json\",\"X-Keep\":\"yes\"},\"credentials\":\"omit\",\"redirect\":\"follow\",\"body\":\"" + payloadB64 + "\"}");
    expect("GET||yes||||", decodeBody(r301));

    // 4. 303 PUT -> GET, body dropped, Content-Type dropped, X-Keep preserved.
    Map<String, Object> r303 = bridge(sw, origin,
        "{\"k\":\"sw\",\"op\":\"fetch\",\"url\":\"" + origin + "/workers/redir-303\",\"method\":\"PUT\","
            + "\"headers\":{\"Content-Type\":\"text/plain\",\"X-Keep\":\"yes\"},\"credentials\":\"omit\",\"redirect\":\"follow\",\"body\":\"" + payloadB64 + "\"}");
    expect("GET||yes||||", decodeBody(r303));

    // 5. 307 & 308 POST -> POST, body & Content-Type preserved.
    for (String path : List.of("/workers/redir-307", "/workers/redir-308")) {
      Map<String, Object> r = bridge(sw, origin,
          "{\"k\":\"sw\",\"op\":\"fetch\",\"url\":\"" + origin + path + "\",\"method\":\"POST\","
              + "\"headers\":{\"Content-Type\":\"text/plain\",\"X-Keep\":\"yes\"},\"credentials\":\"omit\",\"redirect\":\"follow\",\"body\":\"" + payloadB64 + "\"}");
      expect("POST|text/plain|yes||||payload-data", decodeBody(r));
    }

    // 6. redirect: 'error' rejects redirect.
    Map<String, Object> err = bridge(sw, origin,
        "{\"k\":\"sw\",\"op\":\"fetch\",\"url\":\"" + origin + "/workers/redir\",\"method\":\"GET\",\"headers\":{},\"redirect\":\"error\",\"body\":\"\"}");
    check(err.get("error") != null, "expected error for redirect:error, got " + err);

    // 7. redirect: 'manual' returns opaque redirect without following.
    Map<String, Object> manual = bridge(sw, origin,
        "{\"k\":\"sw\",\"op\":\"fetch\",\"url\":\"" + origin + "/workers/redir\",\"method\":\"GET\",\"headers\":{},\"redirect\":\"manual\",\"body\":\"\"}");
    expect(true, manual.get("ok"));
    expect(true, manual.get("opaqueRedirect"));
    expect(origin + "/workers/redir", manual.get("url"));

    // 8. 302 without Location is returned as-is (not a redirect).
    Map<String, Object> noLoc = bridge(sw, origin,
        "{\"k\":\"sw\",\"op\":\"fetch\",\"url\":\"" + origin + "/workers/redir-no-loc\",\"method\":\"GET\",\"headers\":{},\"redirect\":\"follow\",\"body\":\"\"}");
    expect(302L, ((Number) noLoc.get("status")).longValue());
    expect(false, noLoc.get("redirected"));
    expect("no-location-body", decodeBody(noLoc));

    // 9. Cross-origin redirect is rejected.
    Map<String, Object> evil = bridge(sw, origin,
        "{\"k\":\"sw\",\"op\":\"fetch\",\"url\":\"" + origin + "/workers/evil-redir\",\"method\":\"GET\",\"headers\":{},\"redirect\":\"follow\",\"body\":\"\"}");
    check(evil.get("error") != null && evil.get("error").toString().contains("origin"), "expected cross-origin rejection: " + evil);

    // 10. Redirect loop limit: 20 hops succeeds, 21 hops fails.
    Map<String, Object> ok20 = bridge(sw, origin,
        "{\"k\":\"sw\",\"op\":\"fetch\",\"url\":\"" + origin + "/workers/chain/20\",\"method\":\"GET\",\"headers\":{},\"redirect\":\"follow\",\"body\":\"\"}");
    expect(200L, ((Number) ok20.get("status")).longValue());
    expect("chain-done", decodeBody(ok20));
    Map<String, Object> tooMany = bridge(sw, origin,
        "{\"k\":\"sw\",\"op\":\"fetch\",\"url\":\"" + origin + "/workers/chain/21\",\"method\":\"GET\",\"headers\":{},\"redirect\":\"follow\",\"body\":\"\"}");
    check(tooMany.get("error") != null && tooMany.get("error").toString().contains("Too many redirects"), "expected too many redirects: " + tooMany);
  }

  private static final String SW_SCRIPT = """
      self.addEventListener('install', e => {
        e.waitUntil((async () => {
          const c = await caches.open('v1');
          await c.put('/app/cached', new Response('cached-in-install'));
          await c.put('/app/no-content', new Response(null, { status: 204 }));
          await c.add('rel-cached.txt');
          await c.add('redir');
          await c.put('/app/install-base', new Response(location.href + '|' + new Request('data.json').url));
        })());
      });
      self.addEventListener('activate', e => { e.waitUntil(clients.claim()); });
      self.addEventListener('fetch', e => {
        const u = new URL(e.request.url);
        if (u.pathname === '/app/cached') {
          e.respondWith(caches.match('/app/cached').then(r => r || new Response('MISS')));
        } else if (u.pathname === '/app/no-content') {
          e.respondWith(caches.match('/app/no-content'));
        } else if (u.pathname === '/app/rel-cached') {
          e.respondWith(caches.match('rel-cached.txt').then(r => r || new Response('MISS')));
        } else if (u.pathname === '/app/redir-cached') {
          e.respondWith(caches.match('redir').then(async r => r
              ? new Response(r.status + ':' + r.redirected + ':' + new URL(r.url).pathname + ':' + (await r.text()))
              : new Response('MISS')));
        } else if (u.pathname === '/app/install-base') {
          e.respondWith(caches.match('/app/install-base').then(r => r || new Response('MISS')));
        } else if (u.pathname === '/app/echo-req') {
          e.respondWith(e.request.text().then(body => new Response(JSON.stringify({
            method: e.request.method,
            oldH: e.request.headers.get('x-old'),
            optH: e.request.headers.get('x-opt'),
            credentials: e.request.credentials,
            body
          }))));
        } else if (u.pathname === '/app/sw-fetch-opts') {
          const base = new Request('echo', { method: 'GET', headers: { 'X-Old': '1' } });
          e.respondWith(fetch(base, {
            method: 'POST', body: 'sw-body', headers: { 'X-New': '2', 'X-Keep': 'k' }, credentials: 'omit'
          }));
        } else if (u.pathname === '/app/sw-redir-follow') {
          e.respondWith(fetch('redir').then(async r => {
            const c = r.clone();
            return new Response([r.status, r.redirected, new URL(r.url).pathname, c.redirected, new URL(c.url).pathname, await r.text()].join('|'));
          }));
        } else if (u.pathname === '/app/sw-redir-error') {
          e.respondWith(fetch('redir', { redirect: 'error' }).then(r => new Response('UNEXPECTED:' + r.status), err => new Response('rejected:' + err.name)));
        } else if (u.pathname === '/app/sw-redir-manual') {
          e.respondWith(fetch('redir', { redirect: 'manual' }).then(r => {
            const c = r.clone();
            return new Response([r.type, r.status, r.ok, r.redirected, c.type, c.status].join('|'));
          }));
        } else if (u.pathname === '/app/sw-add-manual') {
          e.respondWith(caches.open('v1').then(c => c.add(new Request('redir', { redirect: 'manual' })))
              .then(() => new Response('UNEXPECTED'), err => new Response('rejected:' + err.name)));
        } else if (u.pathname === '/app/sw-relative') {
          e.respondWith((async () => {
            const a = await (await fetch('data.json')).text();
            const b = await (await self.fetch('data.json')).text();
            const c = await (await fetch(new Request('data.json'))).text();
            const cache = await caches.open('v1');
            const keys = await cache.keys();
            const inst = [e.request instanceof Request, keys.length > 0 && keys[0] instanceof Request, new Request('data.json') instanceof Request].join(',');
            return new Response([a, b, c, location.pathname, self.location.pathname, inst].join('|'));
          })());
        }
      });
      """;

  private static boolean hasNode() {
    try {
      Process p = new ProcessBuilder("node", "--version").start();
      return p.waitFor(5, TimeUnit.SECONDS) && p.exitValue() == 0;
    } catch (Exception e) {
      return false;
    }
  }

  private static String runJsDocument(WebServiceWorkers sw, String pageUrl, String scenarioJs) throws Exception {
    String origin = WebServiceWorkers.originOf(pageUrl);
    String swRuntime = WebServiceWorkers.script(PREFIX);
    String harness = """
        const fs = require('fs');
        const PAGE_URL = %s;
        const PREFIX = %s;
        function readLineSync() {
          const chunks = [];
          const buf = Buffer.alloc(1);
          while (true) {
            const n = fs.readSync(0, buf, 0, 1, null);
            if (n === 0 || buf[0] === 10) break;
            chunks.push(buf[0]);
          }
          return Buffer.from(chunks).toString('utf8');
        }
        globalThis.window = globalThis;
        globalThis.location = new URL(PAGE_URL);
        if (!globalThis.navigator) globalThis.navigator = {};
        globalThis.window.prompt = function(msg) {
          fs.writeSync(1, 'BRIDGE:' + msg + '\\n');
          return readLineSync();
        };
        const UndiciRequest = globalThis.Request;
        globalThis.Request = class WindowRequest extends UndiciRequest {
          constructor(input, init) {
            if (input instanceof UndiciRequest) {
              if (init === undefined) super(input); else super(input, init);
            } else {
              const resolved = new URL(String(input), globalThis.location.href).href;
              if (init === undefined) super(resolved); else super(resolved, init);
            }
          }
        };
        globalThis.window.fetch = async function(input, init) {
          const r = init === undefined ? new globalThis.Request(input) : new globalThis.Request(input, init);
          const body = r.method !== 'GET' && r.method !== 'HEAD' ? await r.text() : '';
          return new Response(['orig', r.method, new URL(r.url).pathname, r.headers.get('x-fall') || '', body].join('|'));
        };
        eval(%s);
        (async () => {
          const out = await (async () => {
            %s
          })();
          fs.writeSync(1, 'RESULT:' + JSON.stringify(out) + '\\n');
        })().catch(e => {
          fs.writeSync(1, 'ERROR:' + (e && e.stack ? e.stack : String(e)) + '\\n');
          process.exit(1);
        });
        """.formatted(BrowserJson.quote(pageUrl), BrowserJson.quote(PREFIX), BrowserJson.quote(swRuntime), scenarioJs);

    java.nio.file.Path scriptFile = java.nio.file.Files.createTempFile("apksim-sw-", ".js");
    java.nio.file.Files.writeString(scriptFile, harness, StandardCharsets.UTF_8);
    Process p = new ProcessBuilder("node", scriptFile.toString()).start();
    MockPage page = new MockPage();
    AtomicInteger callId = new AtomicInteger();
    try (BufferedReader out = new BufferedReader(new InputStreamReader(p.getInputStream(), StandardCharsets.UTF_8));
         BufferedWriter in = new BufferedWriter(new OutputStreamWriter(p.getOutputStream(), StandardCharsets.UTF_8))) {
      String line;
      while ((line = out.readLine()) != null) {
        if (line.startsWith("BRIDGE:")) {
          String raw = line.substring("BRIDGE:".length());
          check(raw.startsWith(PREFIX), "unexpected prompt: " + raw);
          sw.handleBridge(page, callId.incrementAndGet(), raw.substring(PREFIX.length()), origin);
          String reply = page.replies.poll(10, TimeUnit.SECONDS);
          check(reply != null, "bridge timeout");
          in.write(reply.replace("\n", " ") + "\n");
          in.flush();
        } else if (line.startsWith("RESULT:")) {
          p.waitFor(5, TimeUnit.SECONDS);
          return line.substring("RESULT:".length());
        } else if (line.startsWith("ERROR:")) {
          throw new AssertionError("JS error: " + line);
        }
      }
      String err = new String(p.getErrorStream().readAllBytes(), StandardCharsets.UTF_8);
      throw new AssertionError("node exited " + p.waitFor() + ": " + err);
    } finally {
      p.destroyForcibly();
      try { p.waitFor(2, TimeUnit.SECONDS); } catch (InterruptedException ignored) { Thread.currentThread().interrupt(); }
      try { java.nio.file.Files.deleteIfExists(scriptFile); } catch (java.io.IOException ignored) {}
    }
  }

  private static void checkEndToEndJsRuntime(LoopbackServer server) throws Exception {
    if (!hasNode()) return;
    Vm vm = newOnlineVm();
    Web web = newWeb(vm);
    // Seed a cookie to verify credentials:'omit' suppresses it on swFetch(req, init).
    web.keepCookie(server.origin() + "/", "sid=secret; Path=/");
    WebServiceWorkers sw = new WebServiceWorkers(web, loopbackTransport());
    String origin = server.origin();

    // Document 1: /app/page1.html registers /workers/sw.js with scope /app/
    Map<String, Object> page1 = BrowserJson.parseObject(runJsDocument(sw, origin + "/app/page1.html", """
        await navigator.serviceWorker.register('/workers/sw.js', { scope: '/app/' });
        await navigator.serviceWorker.ready;
        const cached1 = await (await fetch('/app/cached')).text();
        const winCached = await (await window.caches.match('/app/cached')).text();
        const noContentStatus = (await fetch('/app/no-content')).status;
        const relCached1 = await (await fetch('/app/rel-cached')).text();
        const redirCached1 = await (await fetch('/app/redir-cached')).text();
        const installBase = await (await fetch('/app/install-base')).text();
        const pageFetchOpts = await (await fetch(new Request('/app/echo-req', { method: 'GET', headers: { 'x-old': '1' } }), {
          method: 'POST', body: 'page-body', headers: { 'x-opt': 'yes' }, credentials: 'omit'
        })).text();
        const fallthrough = await (await fetch(new Request('/app/fallthrough', { method: 'POST', body: 'keep-me' }), {
          headers: { 'x-fall': '1' }
        })).text();
        const pageRel = await (await fetch('page-rel.json')).text();
        const swFetchOpts = await (await fetch('/app/sw-fetch-opts')).text();
        const redirFollow = await (await fetch('/app/sw-redir-follow')).text();
        const redirError = await (await fetch('/app/sw-redir-error')).text();
        const redirManual = await (await fetch('/app/sw-redir-manual')).text();
        const addManual = await (await fetch('/app/sw-add-manual')).text();
        const relative = await (await fetch('/app/sw-relative')).text();
        return {
          cached1, winCached, noContentStatus, relCached1, redirCached1, installBase,
          pageFetchOpts, fallthrough, pageRel, swFetchOpts, redirFollow, redirError, redirManual, addManual, relative
        };
        """));

    expect("cached-in-install", page1.get("cached1"));
    expect("cached-in-install", page1.get("winCached"));
    expect(204L, ((Number) page1.get("noContentStatus")).longValue());
    expect("rel-from-workers", page1.get("relCached1"));
    expect("200:true:/workers/final:final-body", page1.get("redirCached1"));
    expect(origin + "/workers/sw.js|" + origin + "/workers/data.json", page1.get("installBase"));
    Map<String, Object> pf = BrowserJson.parseObject(String.valueOf(page1.get("pageFetchOpts")));
    expect("POST", pf.get("method"));
    expect(null, pf.get("oldH"));
    expect("yes", pf.get("optH"));
    expect("omit", pf.get("credentials"));
    expect("page-body", pf.get("body"));
    expect("orig|POST|/app/fallthrough|1|keep-me", page1.get("fallthrough"));
    expect("orig|GET|/app/page-rel.json||", page1.get("pageRel"));
    // swFetch(req, init): POST, no Content-Type? (plain string adds text/plain;charset=UTF-8), X-Keep=k, X-Old absent, X-New=2, Cookie absent (omit!), body=sw-body
    String swOpts = String.valueOf(page1.get("swFetchOpts"));
    check(swOpts.startsWith("POST|") && swOpts.endsWith("|k||2||sw-body"), "unexpected swFetchOpts: " + swOpts);
    expect("200|true|/workers/final|true|/workers/final|final-body", page1.get("redirFollow"));
    expect("rejected:TypeError", page1.get("redirError"));
    expect("opaqueredirect|0|false|false|opaqueredirect|0", page1.get("redirManual"));
    expect("rejected:TypeError", page1.get("addManual"));
    expect("from-workers-dir|from-workers-dir|from-workers-dir|/workers/sw.js|/workers/sw.js|true,true,true", page1.get("relative"));

    // Document 2: fresh JS document in scope (/app/page2.html) — worker auto-boots WITHOUT install event; caches persist!
    Map<String, Object> page2 = BrowserJson.parseObject(runJsDocument(sw, origin + "/app/page2.html", """
        await navigator.serviceWorker.ready;
        const cached2 = await (await fetch('/app/cached')).text();
        const relCached2 = await (await fetch('/app/rel-cached')).text();
        const redirCached2 = await (await fetch('/app/redir-cached')).text();
        const relative2 = await (await fetch('/app/sw-relative')).text();
        return { controller: !!navigator.serviceWorker.controller, cached2, relCached2, redirCached2, relative2 };
        """));

    expect(true, page2.get("controller"));
    expect("cached-in-install", page2.get("cached2"));
    expect("rel-from-workers", page2.get("relCached2"));
    expect("200:true:/workers/final:final-body", page2.get("redirCached2"));
    expect("from-workers-dir|from-workers-dir|from-workers-dir|/workers/sw.js|/workers/sw.js|true,true,true", page2.get("relative2"));
  }

  public static void main(String[] args) throws Exception {
    checkCachePersistenceAndIsolation();
    try (LoopbackServer server = new LoopbackServer()) {
      checkHttpRedirectsAndCredentials(server);
      checkEndToEndJsRuntime(server);
    }
    System.out.println("ART Service Workers tests passed");
  }
}

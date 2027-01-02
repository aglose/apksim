package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import dev.apksim.net.BrowserJson;
import dev.apksim.webview.BrowserProvider;
import dev.apksim.webview.Mac;
import java.io.IOException;
import java.io.InputStream;
import java.net.URI;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.Base64;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.concurrent.ConcurrentHashMap;

/**
 * In-page Service Worker runtime and per-profile registration store for ART WebView.
 * WKWebView disables native Service Workers when WKURLSchemeHandler intercepts http/https
 * (and requires WKAppBoundDomains for native SWs), so ART injects a standards-shaped
 * navigator.serviceWorker + CacheStorage runtime whose script loads and SW fetch() calls
 * route through Java's ServiceWorkerClient.shouldInterceptRequest, ServiceWorkerWebSettings,
 * and per-profile WebTransport.
 */
final class WebServiceWorkers {
  private static final String SW_CLIENT = "Landroid/webkit/ServiceWorkerClient;";
  private static final String REQUEST = "Landroid/webkit/WebResourceRequest;";
  private static final String RESPONSE = "Landroid/webkit/WebResourceResponse;";
  private static final int MAX_BODY = 16 << 20;
  private static final int MAX_REDIRECTS = 20;

  interface Transport {
    WebTransport.Response fetch(Vm vm, long profileId, String url, String method, Map<String, String> headers,
        byte[] body, String cookie, java.util.function.Consumer<String> keepCookie) throws IOException;
  }

  record Registration(String scope, String scriptUrl, String code) {}

  record CachedResponse(int status, String statusText, Map<String, String> headers, byte[] body,
      String url, boolean redirected, boolean opaqueRedirect) {}

  static final class OriginCaches {
    private final Map<String, Map<String, CachedResponse>> caches = new LinkedHashMap<>();

    synchronized void open(String name) {
      caches.computeIfAbsent(name, ignored -> new LinkedHashMap<>());
    }

    synchronized boolean has(String name) {
      return caches.containsKey(name);
    }

    synchronized boolean delete(String name) {
      return caches.remove(name) != null;
    }

    synchronized List<String> keys() {
      return new ArrayList<>(caches.keySet());
    }

    synchronized void put(String name, String url, CachedResponse entry) {
      caches.computeIfAbsent(name, ignored -> new LinkedHashMap<>()).put(url, entry);
    }

    synchronized CachedResponse match(String name, String url) {
      if (name != null) {
        Map<String, CachedResponse> m = caches.get(name);
        return m == null ? null : m.get(url);
      }
      for (Map<String, CachedResponse> m : caches.values()) {
        CachedResponse hit = m.get(url);
        if (hit != null) return hit;
      }
      return null;
    }

    synchronized List<CachedResponse> matchAll(String name, String url) {
      Map<String, CachedResponse> m = caches.get(name);
      if (m == null) return List.of();
      if (url == null) return new ArrayList<>(m.values());
      CachedResponse hit = m.get(url);
      return hit == null ? List.of() : List.of(hit);
    }

    synchronized boolean deleteEntry(String name, String url) {
      Map<String, CachedResponse> m = caches.get(name);
      return m != null && m.remove(url) != null;
    }

    synchronized List<String> entryKeys(String name) {
      Map<String, CachedResponse> m = caches.get(name);
      return m == null ? List.of() : new ArrayList<>(m.keySet());
    }
  }

  static final class Registry {
    // Key: profileId + "|" + origin -> (scope -> Registration)
    private final Map<String, Map<String, Registration>> byOrigin = new ConcurrentHashMap<>();
    // Key: profileId + "|" + origin -> OriginCaches (survives document navigations)
    private final Map<String, OriginCaches> cachesByOrigin = new ConcurrentHashMap<>();

    private static String key(long profileId, String origin) {
      return profileId + "|" + (origin == null ? "" : origin.toLowerCase(Locale.ROOT));
    }

    void put(long profileId, String origin, String scope, String scriptUrl, String code) {
      byOrigin.computeIfAbsent(key(profileId, origin), k -> new ConcurrentHashMap<>())
          .put(scope, new Registration(scope, scriptUrl, code));
    }

    boolean remove(long profileId, String origin, String scope) {
      Map<String, Registration> m = byOrigin.get(key(profileId, origin));
      return m != null && m.remove(scope) != null;
    }

    List<Registration> list(long profileId, String origin) {
      Map<String, Registration> m = byOrigin.get(key(profileId, origin));
      return m == null ? List.of() : new ArrayList<>(m.values());
    }

    Registration match(long profileId, String origin, String pageUrl) {
      Map<String, Registration> m = byOrigin.get(key(profileId, origin));
      if (m == null || pageUrl == null) return null;
      Registration best = null;
      for (Registration r : m.values()) {
        if (pageUrl.startsWith(r.scope()) && (best == null || r.scope().length() > best.scope().length())) {
          best = r;
        }
      }
      return best;
    }

    OriginCaches caches(long profileId, String origin) {
      return cachesByOrigin.computeIfAbsent(key(profileId, origin), ignored -> new OriginCaches());
    }

    void clearCaches(long profileId) {
      String prefix = profileId + "|";
      cachesByOrigin.keySet().removeIf(k -> k.startsWith(prefix));
    }

    void clearCaches(long profileId, String origin) {
      String norm = originOf(origin);
      if (norm != null) cachesByOrigin.remove(key(profileId, norm));
    }
  }

  private final Web web;
  private final Transport transport;

  WebServiceWorkers(Web web) {
    this(web, WebServiceWorkers::defaultTransport);
  }

  WebServiceWorkers(Web web, Transport transport) {
    this.web = web;
    this.transport = transport;
  }

  private static WebTransport.Response defaultTransport(Vm vm, long profileId, String url, String method,
      Map<String, String> headers, byte[] body, String cookie, java.util.function.Consumer<String> keepCookie) throws IOException {
    if (!Mac.online()) throw new IOException("Network offline");
    return vm.webTransport.fetch(vm, profileId, url, method, headers, body, cookie, keepCookie, ignored -> {});
  }

  static Registry registry(Vm vm) {
    return vm.state(Registry.class, ignored -> new Registry());
  }

  // Only WebKit knows which frame sent the message. The guest transport has no browser CORS
  // implementation, so only same-origin requests may reach it or the app's interceptors.
  static String originOf(String url) {
    if (url == null) return null;
    try {
      URI uri = URI.create(url);
      String host = uri.getHost();
      if (host == null || uri.getRawUserInfo() != null || uri.getPort() > 65535) return null;
      host = host.toLowerCase(Locale.ROOT);
      boolean tls = "https".equalsIgnoreCase(uri.getScheme());
      if (!tls && !("http".equalsIgnoreCase(uri.getScheme())
          && (host.equals("localhost") || host.equals("127.0.0.1") || host.equals("[::1]")))) return null;
      int port = uri.getPort();
      return (tls ? "https://" : "http://") + host + (port == -1 || port == (tls ? 443 : 80) ? "" : ":" + port);
    } catch (IllegalArgumentException invalid) { return null; }
  }

  /** Handles an EV_BRIDGE message with {"k":"sw",...} on a background thread and answers callId. */
  void handleBridge(BrowserProvider.Page owner, long callId, String payload, String frameOrigin) {
    if (owner == null) return;
    Map<String, Object> msg = BrowserJson.parseObject(payload);
    String op = String.valueOf(msg.get("op"));
    String origin = originOf(frameOrigin);
    if (origin == null || !switch (op) {
      case "list", "cacheOpen", "cacheHas", "cacheDelete", "cacheKeys",
          "cachePut", "cacheMatch", "cacheMatchAll", "cacheDeleteEntry", "cacheEntryKeys" -> true;
      case "boot", "fetch" -> origin.equals(originOf(str(msg.get("url"))));
      case "register" -> origin.equals(originOf(str(msg.get("scope"))))
          && origin.equals(originOf(str(msg.get("scriptUrl"))));
      case "unregister" -> origin.equals(originOf(str(msg.get("scope"))));
      default -> false;
    }) {
      owner.answerBridge(callId, "{\"error\":\"Unsupported worker origin\"}");
      return;
    }
    long profileId = web.profileId();
    Registry reg = registry(web.vm);
    switch (op) {
      case "boot" -> {
        String pageUrl = str(msg.get("url"));
        Registration r = reg.match(profileId, origin, pageUrl);
        if (r == null) {
          owner.answerBridge(callId, "{}");
        } else {
          owner.answerBridge(callId, "{\"scope\":" + BrowserJson.quote(r.scope())
              + ",\"scriptUrl\":" + BrowserJson.quote(r.scriptUrl())
              + ",\"code\":" + BrowserJson.quote(r.code()) + "}");
        }
      }
      case "register" -> {
        String scope = str(msg.get("scope"));
        String scriptUrl = str(msg.get("scriptUrl"));
        String code = str(msg.get("code"));
        reg.put(profileId, origin, scope, scriptUrl, code);
        owner.answerBridge(callId, "{\"ok\":true}");
      }
      case "unregister" -> {
        String scope = str(msg.get("scope"));
        boolean removed = reg.remove(profileId, origin, scope);
        owner.answerBridge(callId, "{\"ok\":" + removed + "}");
      }
      case "list" -> {
        List<Registration> all = reg.list(profileId, origin);
        StringBuilder sb = new StringBuilder("[");
        for (int i = 0; i < all.size(); i++) {
          if (i > 0) sb.append(',');
          Registration r = all.get(i);
          sb.append("{\"scope\":").append(BrowserJson.quote(r.scope()))
              .append(",\"scriptUrl\":").append(BrowserJson.quote(r.scriptUrl())).append('}');
        }
        sb.append(']');
        owner.answerBridge(callId, sb.toString());
      }
      case "cacheOpen" -> {
        reg.caches(profileId, origin).open(str(msg.get("name")));
        owner.answerBridge(callId, "{\"ok\":true}");
      }
      case "cacheHas" -> {
        boolean has = reg.caches(profileId, origin).has(str(msg.get("name")));
        owner.answerBridge(callId, "{\"ok\":" + has + "}");
      }
      case "cacheDelete" -> {
        boolean deleted = reg.caches(profileId, origin).delete(str(msg.get("name")));
        owner.answerBridge(callId, "{\"ok\":" + deleted + "}");
      }
      case "cacheKeys" -> owner.answerBridge(callId,
          "{\"keys\":" + jsonStringArray(reg.caches(profileId, origin).keys()) + "}");
      case "cachePut" -> owner.answerBridge(callId, handleCachePut(reg.caches(profileId, origin), msg));
      case "cacheMatch" -> {
        Object rawName = msg.get("name");
        String name = rawName == null ? null : rawName.toString();
        CachedResponse hit = reg.caches(profileId, origin).match(name, str(msg.get("url")));
        owner.answerBridge(callId, hit == null ? "{\"found\":false}" : jsonCachedResponse(hit));
      }
      case "cacheMatchAll" -> {
        Object rawUrl = msg.get("url");
        String url = rawUrl == null ? null : rawUrl.toString();
        List<CachedResponse> hits = reg.caches(profileId, origin).matchAll(str(msg.get("name")), url);
        StringBuilder sb = new StringBuilder("{\"entries\":[");
        for (int i = 0; i < hits.size(); i++) {
          if (i > 0) sb.append(',');
          sb.append(jsonCachedResponse(hits.get(i)));
        }
        sb.append("]}");
        owner.answerBridge(callId, sb.toString());
      }
      case "cacheDeleteEntry" -> {
        boolean removed = reg.caches(profileId, origin).deleteEntry(str(msg.get("name")), str(msg.get("url")));
        owner.answerBridge(callId, "{\"ok\":" + removed + "}");
      }
      case "cacheEntryKeys" -> owner.answerBridge(callId,
          "{\"keys\":" + jsonStringArray(reg.caches(profileId, origin).entryKeys(str(msg.get("name")))) + "}");
      case "fetch" -> WebRequests.pool.execute(() -> {
        String reply;
        try {
          reply = performFetch(origin, msg);
        } catch (Throwable t) {
          reply = "{\"error\":" + BrowserJson.quote(t.getMessage() == null ? t.toString() : t.getMessage()) + "}";
        }
        owner.answerBridge(callId, reply);
      });
      default -> owner.answerBridge(callId, "{}");
    }
  }

  private static String handleCachePut(OriginCaches store, Map<String, Object> msg) {
    String name = str(msg.get("name"));
    String url = str(msg.get("url"));
    boolean opaque = Boolean.TRUE.equals(msg.get("opaqueRedirect"));
    int status = opaque ? 0 : intVal(msg.get("status"), 200);
    if (!opaque && (status < 200 || status > 599)) {
      return "{\"error\":\"Invalid response status\"}";
    }
    String statusText = opaque ? "" : str(msg.get("statusText"));
    String responseUrl = str(msg.get("responseUrl"));
    boolean redirected = !opaque && Boolean.TRUE.equals(msg.get("redirected"));
    Map<String, String> headers = opaque ? Map.of() : headersMap(msg.get("headers"));
    byte[] body;
    if (opaque) {
      body = new byte[0];
    } else {
      String bodyB64 = str(msg.get("body"));
      try {
        body = bodyB64.isEmpty() ? new byte[0] : Base64.getDecoder().decode(bodyB64);
      } catch (IllegalArgumentException e) {
        return "{\"error\":\"Invalid cache body\"}";
      }
      if (body.length > MAX_BODY) {
        return "{\"error\":\"Cache entry too large\"}";
      }
    }
    store.put(name, url, new CachedResponse(status, statusText, headers, body, responseUrl, redirected, opaque));
    return "{\"ok\":true}";
  }

  private record HopResult(int status, String reason, Map<String, String> headers, byte[] body,
      String redirectTo, String error) {}

  private String performFetch(String origin, Map<String, Object> msg) throws IOException {
    if (web.isDestroyed()) return "{\"error\":\"WebView destroyed\"}";
    String rawUrl = str(msg.get("url"));
    int hash = rawUrl.indexOf('#');
    String url = hash < 0 ? rawUrl : rawUrl.substring(0, hash);
    String fragment = hash < 0 ? null : rawUrl.substring(hash);

    String method = str(msg.get("method"));
    if (method.isEmpty()) method = "GET";
    String redirect = str(msg.get("redirect"));
    if (redirect.isEmpty()) redirect = "follow";
    if (!redirect.equals("follow") && !redirect.equals("error") && !redirect.equals("manual")) {
      return "{\"error\":\"Invalid redirect mode\"}";
    }
    Map<String, String> headers = headersMap(msg.get("headers"));
    headers.keySet().removeIf(name -> name.equalsIgnoreCase("Cookie") || name.equalsIgnoreCase("Cookie2"));
    String bodyB64 = str(msg.get("body"));
    byte[] body;
    try {
      body = bodyB64.isEmpty() ? null : Base64.getDecoder().decode(bodyB64);
    } catch (IllegalArgumentException e) {
      return "{\"error\":\"Invalid request body\"}";
    }
    boolean credentials = !"omit".equals(msg.get("credentials"));

    boolean redirected = false;
    for (int hops = 0; ; hops++) {
      if (web.isDestroyed()) return "{\"error\":\"WebView destroyed\"}";
      if (!origin.equals(originOf(url))) {
        return "{\"error\":\"Unsupported worker origin\"}";
      }

      HopResult hop = fetchOnce(url, method, headers, body, credentials);
      if (hop.error != null) return hop.error;

      if (hop.redirectTo == null) {
        String finalUrl = fragment == null ? url : url + fragment;
        return jsonResponse(hop.status, hop.reason, hop.headers, hop.body, finalUrl, redirected);
      }

      if (redirect.equals("error")) {
        return "{\"error\":\"Redirect rejected by redirect mode\"}";
      }
      if (redirect.equals("manual")) {
        String finalUrl = fragment == null ? url : url + fragment;
        return "{\"ok\":true,\"opaqueRedirect\":true,\"url\":" + BrowserJson.quote(finalUrl) + "}";
      }
      if (hops >= MAX_REDIRECTS) {
        return "{\"error\":\"Too many redirects\"}";
      }
      int nextHash = hop.redirectTo.indexOf('#');
      String nextUrl = nextHash < 0 ? hop.redirectTo : hop.redirectTo.substring(0, nextHash);
      if (nextHash >= 0) fragment = hop.redirectTo.substring(nextHash);
      if (!origin.equals(originOf(nextUrl))) {
        return "{\"error\":\"Unsupported worker origin\"}";
      }
      if (((hop.status == 301 || hop.status == 302) && method.equalsIgnoreCase("POST"))
          || (hop.status == 303 && !method.equalsIgnoreCase("GET") && !method.equalsIgnoreCase("HEAD"))) {
        method = "GET";
        body = null;
        headers.keySet().removeIf(WebServiceWorkers::isRequestBodyHeader);
      }
      url = nextUrl;
      redirected = true;
    }
  }

  private HopResult fetchOnce(String url, String method, Map<String, String> headers, byte[] body, boolean credentials) throws IOException {
    // 1. Consult ServiceWorkerClient.shouldInterceptRequest for this WebView's profile.
    WebControllers.Workers sw = web.serviceWorkers();
    WebControllers.Settings swSettings = sw.settingsPeer();
    Obj swClient = sw.client();
    if (swClient != null) {
      Obj req = web.makeRequest(url, method, 0, new LinkedHashMap<>(headers));
      Object ans = web.vm.call(swClient, "shouldInterceptRequest", "(" + REQUEST + ")" + RESPONSE, req);
      if (ans instanceof Obj resp) {
        return hopFromAnswer(url, WebRequests.answer(web.vm, resp));
      }
    }

    // 2. Also allow WebViewClient.shouldInterceptRequest if set and ServiceWorkerClient returned null.
    if (web.asks()) {
      Obj resp = web.intercept(url, method, new LinkedHashMap<>(headers), false, false);
      if (resp != null) {
        return hopFromAnswer(url, WebRequests.answer(web.vm, resp));
      }
    }

    // 3. Enforce ServiceWorkerWebSettings.getBlockNetworkLoads().
    if (swSettings.getBlockNetworkLoads()) {
      return new HopResult(0, null, null, null, null, "{\"error\":\"Network loads blocked by ServiceWorkerWebSettings\"}");
    }

    // 4. Perform real HTTP/HTTPS fetch via per-profile WebTransport.
    String cookie = credentials ? web.cookieFor(url) : null;
    try (WebTransport.Response res = transport.fetch(
        web.vm, web.profileId(), url, method, headers, body, cookie,
        setCookie -> { if (credentials) web.keepCookie(url, setCookie); })) {
      String redirectTo = redirectTarget(url, res.status(), res.headers());
      byte[] bytes = redirectTo != null ? new byte[0] : readBytes(res.body());
      return new HopResult(res.status(), res.reason(), res.headers(), bytes, redirectTo, null);
    }
  }

  private static HopResult hopFromAnswer(String url, WebRequests.Answer a) throws IOException {
    String redirectTo = redirectTarget(url, a.status, a.headers);
    if (redirectTo != null) {
      if (a.body != null) a.body.close();
      return new HopResult(a.status, a.reason, a.headers, new byte[0], redirectTo, null);
    }
    return new HopResult(a.status, a.reason, a.headers, readBytes(a.body), null, null);
  }

  private static String redirectTarget(String requestUrl, int status, Map<String, String> headers) {
    if (status != 301 && status != 302 && status != 303 && status != 307 && status != 308) return null;
    if (headers == null) return null;
    String location = null;
    for (var e : headers.entrySet()) {
      if ("location".equalsIgnoreCase(e.getKey())) {
        location = e.getValue();
        break;
      }
    }
    if (location == null || location.isEmpty()) return null;
    return WebTransport.resolveLocation(requestUrl, location);
  }

  private static boolean isRequestBodyHeader(String name) {
    return name.equalsIgnoreCase("Content-Encoding")
        || name.equalsIgnoreCase("Content-Language")
        || name.equalsIgnoreCase("Content-Location")
        || name.equalsIgnoreCase("Content-Type")
        || name.equalsIgnoreCase("Content-Length");
  }

  private static Map<String, String> headersMap(Object rawHeaders) {
    Map<String, String> headers = new LinkedHashMap<>();
    if (rawHeaders instanceof Map<?, ?> map) {
      map.forEach((k, v) -> {
        if (k != null && v != null) headers.put(k.toString(), v.toString());
      });
    }
    return headers;
  }

  private static int intVal(Object o, int fallback) {
    if (o instanceof Number n) return n.intValue();
    if (o != null) {
      try { return Integer.parseInt(o.toString()); } catch (NumberFormatException ignored) {}
    }
    return fallback;
  }

  private static byte[] readBytes(InputStream in) throws IOException {
    if (in == null) return new byte[0];
    try (InputStream closeable = in) {
      return closeable.readNBytes(MAX_BODY);
    }
  }

  private static String jsonStringArray(List<String> values) {
    StringBuilder sb = new StringBuilder("[");
    for (int i = 0; i < values.size(); i++) {
      if (i > 0) sb.append(',');
      sb.append(BrowserJson.quote(values.get(i)));
    }
    return sb.append(']').toString();
  }

  private static String jsonCachedResponse(CachedResponse hit) {
    if (hit.opaqueRedirect()) {
      return "{\"found\":true,\"opaqueRedirect\":true,\"url\":" + BrowserJson.quote(hit.url()) + "}";
    }
    StringBuilder sb = new StringBuilder();
    sb.append("{\"found\":true,\"status\":").append(hit.status())
        .append(",\"statusText\":").append(BrowserJson.quote(hit.statusText() == null ? "" : hit.statusText()))
        .append(",\"url\":").append(BrowserJson.quote(hit.url() == null ? "" : hit.url()))
        .append(",\"redirected\":").append(hit.redirected())
        .append(",\"headers\":");
    appendHeaders(sb, hit.headers());
    sb.append(",\"body\":").append(BrowserJson.quote(Base64.getEncoder().encodeToString(hit.body()))).append('}');
    return sb.toString();
  }

  private static String jsonResponse(int status, String reason, Map<String, String> headers, byte[] body,
      String url, boolean redirected) {
    StringBuilder sb = new StringBuilder();
    sb.append("{\"ok\":true,\"status\":").append(status)
        .append(",\"statusText\":").append(BrowserJson.quote(reason == null ? "" : reason))
        .append(",\"url\":").append(BrowserJson.quote(url == null ? "" : url))
        .append(",\"redirected\":").append(redirected)
        .append(",\"headers\":");
    appendHeaders(sb, headers);
    sb.append(",\"body\":").append(BrowserJson.quote(Base64.getEncoder().encodeToString(body))).append('}');
    return sb.toString();
  }

  private static void appendHeaders(StringBuilder sb, Map<String, String> headers) {
    sb.append('{');
    boolean first = true;
    if (headers != null) {
      for (var e : headers.entrySet()) {
        if (e.getKey() == null || e.getValue() == null) continue;
        if (e.getKey().equalsIgnoreCase("Set-Cookie") || e.getKey().equalsIgnoreCase("Set-Cookie2")) continue;
        if (!first) sb.append(',');
        first = false;
        sb.append(BrowserJson.quote(e.getKey())).append(':').append(BrowserJson.quote(e.getValue()));
      }
    }
    sb.append('}');
  }

  private static String str(Object o) { return o == null ? "" : o.toString(); }

  /** Builds the document-start JS runtime that implements navigator.serviceWorker and CacheStorage. */
  static String script(String bridgePrefix) {
    String pre = BrowserJson.quote(bridgePrefix);
    return """
        (() => {
          if (window.__apksimSwInstalled) return;
          window.__apksimSwInstalled = true;
          const PRE = %s;
          const prompt = window.prompt.bind(window);
          const origFetch = window.fetch ? window.fetch.bind(window) : null;
          const BaseRequest = window.Request;
          const BaseResponse = window.Response;
          function callBridge(obj) {
            const raw = prompt(PRE + JSON.stringify(obj));
            if (!raw) return {};
            try { return JSON.parse(raw); } catch (e) { return {}; }
          }
          function b64ToBytes(b64) {
            if (!b64) return new Uint8Array(0);
            const bin = atob(b64), out = new Uint8Array(bin.length);
            for (let i = 0; i < bin.length; i++) out[i] = bin.charCodeAt(i);
            return out;
          }
          function bytesToB64(bytes) {
            let s = '';
            for (let i = 0; i < bytes.length; i++) s += String.fromCharCode(bytes[i]);
            return btoa(s);
          }
          function isSecureSwContext() {
            const p = location.protocol, h = location.hostname;
            return p === 'https:' || (p === 'http:' && (h === 'localhost' || h === '127.0.0.1' || h === '[::1]'));
          }
          function tagResponse(r, url, redirected) {
            const origClone = r.clone.bind(r);
            Object.defineProperties(r, {
              url: { value: url || '', configurable: true },
              redirected: { value: !!redirected, configurable: true },
              clone: { value() { return tagResponse(origClone(), url, redirected); }, configurable: true }
            });
            return r;
          }
          function makeResponse(res) {
            if (res.opaqueRedirect) {
              const r = new BaseResponse(null, { status: 200 });
              Object.defineProperties(r, {
                type: { value: 'opaqueredirect', configurable: true },
                status: { value: 0, configurable: true },
                ok: { value: false, configurable: true },
                statusText: { value: '', configurable: true },
                url: { value: res.url || '', configurable: true },
                redirected: { value: false, configurable: true },
                clone: { value() { return makeResponse(res); }, configurable: true }
              });
              return r;
            }
            const status = res.status || 200;
            const noBody = status === 204 || status === 205 || status === 304;
            const r = new BaseResponse(noBody ? null : b64ToBytes(res.body), {
              status, statusText: res.statusText || '', headers: res.headers || {}
            });
            if (res.url || res.redirected) tagResponse(r, res.url, res.redirected);
            return r;
          }
          function buildRequest(input, init, baseUrl) {
            if (input instanceof BaseRequest) {
              return init === undefined ? new BaseRequest(input) : new BaseRequest(input, init);
            }
            const resolved = baseUrl ? new URL(String(input), baseUrl).href : input;
            return init === undefined ? new BaseRequest(resolved) : new BaseRequest(resolved, init);
          }
          async function swFetch(input, init, baseUrl) {
            const req = buildRequest(input, init, baseUrl);
            const hdrs = {};
            req.headers.forEach((v, k) => { hdrs[k] = v; });
            let bodyB64 = '';
            if (req.method !== 'GET' && req.method !== 'HEAD') {
              try {
                const buf = await req.clone().arrayBuffer();
                if (buf && buf.byteLength) bodyB64 = bytesToB64(new Uint8Array(buf));
              } catch (e) {}
            }
            const res = callBridge({
              k: 'sw', op: 'fetch', url: req.url, method: req.method,
              headers: hdrs, credentials: req.credentials, redirect: req.redirect, body: bodyB64
            });
            if (!res.ok) throw new TypeError(res.error || 'Failed to fetch');
            return makeResponse(res);
          }
          function makeCacheStorage(getBaseUrl, fetchFn) {
            function keyOf(req) {
              return req instanceof BaseRequest ? req.url : new URL(String(req), getBaseUrl()).href;
            }
            function checkBridge(res) {
              if (res.error) throw new TypeError(res.error);
              return res;
            }
            class SimCache {
              constructor(name) { this._name = name; }
              async put(req, resp) {
                const k = keyOf(req);
                const opaque = resp.type === 'opaqueredirect';
                let bodyB64 = '';
                const hdrs = {};
                if (!opaque) {
                  const clone = resp.clone();
                  const buf = await clone.arrayBuffer();
                  if (buf && buf.byteLength) bodyB64 = bytesToB64(new Uint8Array(buf));
                  clone.headers.forEach((v, n) => { hdrs[n] = v; });
                }
                checkBridge(callBridge({
                  k: 'sw', op: 'cachePut', name: this._name, url: k,
                  status: opaque ? 0 : resp.status, statusText: opaque ? '' : resp.statusText,
                  headers: hdrs, body: bodyB64, responseUrl: resp.url || '',
                  redirected: !!resp.redirected, opaqueRedirect: opaque
                }));
              }
              async add(req) {
                const r = await fetchFn(req);
                if (!r.ok) throw new TypeError('Request failed');
                await this.put(req, r);
              }
              async addAll(reqs) { for (const r of reqs) await this.add(r); }
              async match(req) {
                const res = checkBridge(callBridge({ k: 'sw', op: 'cacheMatch', name: this._name, url: keyOf(req) }));
                return res.found ? makeResponse(res) : undefined;
              }
              async matchAll(req) {
                const msg = req === undefined
                    ? { k: 'sw', op: 'cacheMatchAll', name: this._name }
                    : { k: 'sw', op: 'cacheMatchAll', name: this._name, url: keyOf(req) };
                const res = checkBridge(callBridge(msg));
                return (res.entries || []).map(makeResponse);
              }
              async delete(req) {
                return !!checkBridge(callBridge({ k: 'sw', op: 'cacheDeleteEntry', name: this._name, url: keyOf(req) })).ok;
              }
              async keys() {
                const res = checkBridge(callBridge({ k: 'sw', op: 'cacheEntryKeys', name: this._name }));
                return (res.keys || []).map(u => new BaseRequest(u));
              }
            }
            return {
              async open(name) {
                const n = String(name);
                checkBridge(callBridge({ k: 'sw', op: 'cacheOpen', name: n }));
                return new SimCache(n);
              },
              async has(name) {
                return !!checkBridge(callBridge({ k: 'sw', op: 'cacheHas', name: String(name) })).ok;
              },
              async delete(name) {
                return !!checkBridge(callBridge({ k: 'sw', op: 'cacheDelete', name: String(name) })).ok;
              },
              async keys() {
                return checkBridge(callBridge({ k: 'sw', op: 'cacheKeys' })).keys || [];
              },
              async match(req) {
                const res = checkBridge(callBridge({ k: 'sw', op: 'cacheMatch', url: keyOf(req) }));
                return res.found ? makeResponse(res) : undefined;
              }
            };
          }
          const pageCaches = makeCacheStorage(() => location.href, (input, init) => swFetch(input, init, location.href));
          if (isSecureSwContext()) {
            try { Object.defineProperty(window, 'caches', { value: pageCaches, configurable: true }); } catch (e) {}
          }
          class Emitter {
            constructor() { this._l = new Map(); }
            addEventListener(type, fn) {
              if (!fn) return;
              if (!this._l.has(type)) this._l.set(type, new Set());
              this._l.get(type).add(fn);
            }
            removeEventListener(type, fn) { const s = this._l.get(type); if (s) s.delete(fn); }
            _emit(type, ev) {
              const handler = this['on' + type];
              if (typeof handler === 'function') handler.call(this, ev);
              const s = this._l.get(type);
              if (s) for (const fn of [...s]) {
                if (typeof fn === 'function') fn.call(this, ev);
                else if (fn && typeof fn.handleEvent === 'function') fn.handleEvent(ev);
              }
            }
          }
          let activeWorker = null;
          let activeReg = null;
          let readyResolve = null;
          let readyPromise = new Promise(r => { readyResolve = r; });
          const container = Object.assign(new Emitter(), {
            controller: null,
            ready: readyPromise,
            startMessages() {},
            async register(scriptURL, options) {
              if (!isSecureSwContext()) throw new DOMException('Only secure origins are allowed.', 'SecurityError');
              const resolvedScript = new URL(scriptURL, location.href);
              if (resolvedScript.origin !== location.origin) throw new DOMException('Cross-origin script', 'SecurityError');
              const defaultScope = new URL('./', resolvedScript).href;
              const resolvedScope = options && options.scope ? new URL(options.scope, location.href).href : defaultScope;
              if (new URL(resolvedScope).origin !== location.origin) throw new DOMException('Cross-origin scope', 'SecurityError');
              const resp = await swFetch(resolvedScript.href);
              if (!resp.ok) throw new TypeError('Failed to fetch Service Worker script: ' + resp.status);
              const code = await resp.text();
              const reg = await bootWorker(resolvedScope, resolvedScript.href, code, false);
              callBridge({ k: 'sw', op: 'register', scope: resolvedScope, scriptUrl: resolvedScript.href, code });
              return reg;
            },
            async getRegistration(scope) {
              if (!activeReg) return undefined;
              if (!scope) return activeReg;
              const s = new URL(scope, location.href).href;
              return s.startsWith(activeReg.scope) ? activeReg : undefined;
            },
            async getRegistrations() { return activeReg ? [activeReg] : []; }
          });
          async function bootWorker(scope, scriptUrl, code, alreadyActivated) {
            const swEmitter = new Emitter();
            const workerFetch = (input, init) => swFetch(input, init, scriptUrl);
            class WorkerRequest extends BaseRequest {
              constructor(input, init) {
                if (input instanceof BaseRequest) {
                  if (init === undefined) super(input);
                  else super(input, init);
                } else {
                  const resolved = new URL(String(input), scriptUrl).href;
                  if (init === undefined) super(resolved);
                  else super(resolved, init);
                }
              }
              static [Symbol.hasInstance](x) { return x instanceof BaseRequest; }
            }
            const workerCaches = makeCacheStorage(() => scriptUrl, workerFetch);
            const workerLocation = new URL(scriptUrl);
            const workerObj = Object.assign(new Emitter(), {
              scriptURL: scriptUrl,
              state: alreadyActivated ? 'activated' : 'installing',
              postMessage(data) {
                const ev = { data, origin: location.origin, source: { id: 'client-1', postMessage(reply) {
                  queueMicrotask(() => container._emit('message', { data: reply, origin: location.origin, source: workerObj }));
                } } };
                queueMicrotask(() => swEmitter._emit('message', ev));
              }
            });
            const reg = Object.assign(new Emitter(), {
              scope,
              installing: alreadyActivated ? null : workerObj,
              waiting: null,
              active: alreadyActivated ? workerObj : null,
              async update() { return reg; },
              async unregister() {
                const res = callBridge({ k: 'sw', op: 'unregister', scope });
                if (activeReg === reg) {
                  activeReg = null;
                  activeWorker = null;
                  container.controller = null;
                  workerObj.state = 'redundant';
                  workerObj._emit('statechange', { target: workerObj });
                }
                return !!res.ok;
              }
            });
            const selfScope = Object.assign(swEmitter, {
              registration: reg,
              caches: workerCaches,
              location: workerLocation,
              fetch: workerFetch,
              Request: WorkerRequest,
              clients: {
                async claim() {
                  container.controller = workerObj;
                  container._emit('controllerchange', { target: container });
                },
                async matchAll() {
                  return [{ id: 'client-1', url: location.href, type: 'window', postMessage(msg) {
                    queueMicrotask(() => container._emit('message', { data: msg, origin: location.origin, source: workerObj }));
                  } }];
                }
              },
              async skipWaiting() {}
            });
            function importScripts(...urls) {
              for (const u of urls) {
                const full = new URL(u, scriptUrl).href;
                const res = callBridge({ k: 'sw', op: 'fetch', url: full, method: 'GET', headers: {}, redirect: 'follow', body: '' });
                if (!res.ok || (res.status && res.status >= 400)) throw new Error('importScripts failed: ' + full);
                const text = new TextDecoder().decode(b64ToBytes(res.body));
                new Function('self', 'caches', 'clients', 'registration', 'skipWaiting', 'fetch', 'importScripts',
                    'addEventListener', 'removeEventListener', 'location', 'Request', text)(
                    selfScope, workerCaches, selfScope.clients, reg, selfScope.skipWaiting, workerFetch, importScripts,
                    swEmitter.addEventListener.bind(swEmitter), swEmitter.removeEventListener.bind(swEmitter),
                    workerLocation, WorkerRequest);
              }
            }
            selfScope.importScripts = importScripts;
            new Function('self', 'caches', 'clients', 'registration', 'skipWaiting', 'fetch', 'importScripts',
                'addEventListener', 'removeEventListener', 'location', 'Request', code)(
                selfScope, workerCaches, selfScope.clients, reg, selfScope.skipWaiting, workerFetch, importScripts,
                swEmitter.addEventListener.bind(swEmitter), swEmitter.removeEventListener.bind(swEmitter),
                workerLocation, WorkerRequest);
            function makeExtendable(type) {
              const waits = [];
              return { type, waitUntil(p) { waits.push(Promise.resolve(p)); }, _waits: waits };
            }
            if (!alreadyActivated) {
              const installEv = makeExtendable('install');
              swEmitter._emit('install', installEv);
              await Promise.all(installEv._waits);
              workerObj.state = 'installed';
              workerObj._emit('statechange', { target: workerObj });
              reg.installing = null;
              reg.waiting = workerObj;
              workerObj.state = 'activating';
              workerObj._emit('statechange', { target: workerObj });
              reg.waiting = null;
              reg.active = workerObj;
              const actEv = makeExtendable('activate');
              swEmitter._emit('activate', actEv);
              await Promise.all(actEv._waits);
              workerObj.state = 'activated';
              workerObj._emit('statechange', { target: workerObj });
            } else {
              container.controller = workerObj;
            }
            activeWorker = { worker: workerObj, emitter: swEmitter, scope };
            activeReg = reg;
            if (readyResolve) { const r = readyResolve; readyResolve = null; r(reg); }
            else { container.ready = Promise.resolve(reg); }
            return reg;
          }
          if (origFetch) {
            window.fetch = function(input, init) {
              if (!activeWorker || !container.controller) return origFetch.apply(window, arguments);
              let req;
              try {
                req = buildRequest(input, init);
              } catch (e) {
                return Promise.reject(e);
              }
              let responded = null;
              const waits = [];
              const fetchEv = {
                type: 'fetch',
                request: req,
                clientId: 'client-1',
                respondWith(p) { responded = Promise.resolve(p); },
                waitUntil(p) { waits.push(Promise.resolve(p)); }
              };
              activeWorker.emitter._emit('fetch', fetchEv);
              if (responded) return responded;
              return origFetch(req);
            };
          }
          try {
            Object.defineProperty(navigator, 'serviceWorker', { value: container, configurable: true });
          } catch (e) {}
          if (isSecureSwContext()) {
            const existing = callBridge({ k: 'sw', op: 'boot', url: location.href });
            if (existing && existing.code && existing.scope && existing.scriptUrl) {
              bootWorker(existing.scope, existing.scriptUrl, existing.code, true);
            }
          }
        })()""".formatted(pre);
  }
}

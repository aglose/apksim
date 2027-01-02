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

  record Registration(String scope, String scriptUrl, String code) {}

  static final class Registry {
    // Key: profileId + "|" + origin -> (scope -> Registration)
    private final Map<String, Map<String, Registration>> byOrigin = new ConcurrentHashMap<>();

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
  }

  private final Web web;

  WebServiceWorkers(Web web) {
    this.web = web;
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
      case "list" -> true;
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
      case "fetch" -> WebRequests.pool.execute(() -> {
        String reply;
        try {
          reply = performFetch(msg);
        } catch (Throwable t) {
          reply = "{\"error\":" + BrowserJson.quote(t.getMessage() == null ? t.toString() : t.getMessage()) + "}";
        }
        owner.answerBridge(callId, reply);
      });
      default -> owner.answerBridge(callId, "{}");
    }
  }

  private String performFetch(Map<String, Object> msg) throws IOException {
    if (web.isDestroyed()) return "{\"error\":\"WebView destroyed\"}";
    String url = str(msg.get("url"));
    String method = str(msg.get("method"));
    if (method.isEmpty()) method = "GET";
    Map<String, String> headers = new LinkedHashMap<>();
    Object rawHeaders = msg.get("headers");
    if (rawHeaders instanceof Map<?, ?> map) {
      map.forEach((k, v) -> {
        if (k != null && v != null) headers.put(k.toString(), v.toString());
      });
    }
    String bodyB64 = str(msg.get("body"));
    byte[] body = bodyB64.isEmpty() ? null : Base64.getDecoder().decode(bodyB64);

    // 1. Consult ServiceWorkerClient.shouldInterceptRequest for this WebView's profile.
    WebControllers.Workers sw = web.serviceWorkers();
    WebControllers.Settings swSettings = sw.settingsPeer();
    Obj swClient = sw.client();
    if (swClient != null) {
      Obj req = web.makeRequest(url, method, 0, headers);
      Object ans = web.vm.call(swClient, "shouldInterceptRequest", "(" + REQUEST + ")" + RESPONSE, req);
      if (ans instanceof Obj resp) {
        WebRequests.Answer a = WebRequests.answer(web.vm, resp);
        byte[] bytes = readBytes(a.body);
        return jsonResponse(a.status, a.reason, a.headers, bytes);
      }
    }

    // 2. Also allow WebViewClient.shouldInterceptRequest if set and ServiceWorkerClient returned null.
    if (web.asks()) {
      Obj resp = web.intercept(url, method, headers, false, false);
      if (resp != null) {
        WebRequests.Answer a = WebRequests.answer(web.vm, resp);
        byte[] bytes = readBytes(a.body);
        return jsonResponse(a.status, a.reason, a.headers, bytes);
      }
    }

    // 3. Enforce ServiceWorkerWebSettings.getBlockNetworkLoads().
    if (swSettings.getBlockNetworkLoads()) {
      return "{\"error\":\"Network loads blocked by ServiceWorkerWebSettings\"}";
    }

    // 4. Perform real HTTP/HTTPS fetch via per-profile WebTransport.
    if (!Mac.online()) {
      return "{\"error\":\"Network offline\"}";
    }
    boolean credentials = !"omit".equals(msg.get("credentials"));
    headers.keySet().removeIf(name -> name.equalsIgnoreCase("Cookie") || name.equalsIgnoreCase("Cookie2"));
    String cookie = credentials ? web.cookieFor(url) : null;
    try (WebTransport.Response res = web.vm.webTransport.fetch(
        web.vm, web.profileId(), url, method, headers, body, cookie,
        setCookie -> { if (credentials) web.keepCookie(url, setCookie); }, ignored -> {})) {
      byte[] bytes = readBytes(res.body());
      return jsonResponse(res.status(), res.reason(), res.headers(), bytes);
    }
  }

  private static byte[] readBytes(InputStream in) throws IOException {
    if (in == null) return new byte[0];
    try (InputStream closeable = in) {
      return closeable.readNBytes(MAX_BODY);
    }
  }

  private static String jsonResponse(int status, String reason, Map<String, String> headers, byte[] body) {
    StringBuilder sb = new StringBuilder();
    sb.append("{\"ok\":true,\"status\":").append(status)
        .append(",\"statusText\":").append(BrowserJson.quote(reason == null ? "" : reason))
        .append(",\"headers\":{");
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
    sb.append("},\"body\":").append(BrowserJson.quote(Base64.getEncoder().encodeToString(body))).append('}');
    return sb.toString();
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
          function makeCacheStorage() {
            const stores = new Map();
            function keyOf(req) { return typeof req === 'string' ? new URL(req, location.href).href : req.url; }
            class SimCache {
              constructor(map) { this._m = map; }
              async put(req, resp) {
                const k = keyOf(req);
                const clone = resp.clone();
                const buf = await clone.arrayBuffer();
                const hdrs = {};
                clone.headers.forEach((v, n) => { hdrs[n] = v; });
                this._m.set(k, { status: clone.status, statusText: clone.statusText, headers: hdrs, body: new Uint8Array(buf) });
              }
              async add(req) { const r = await swFetch(req); if (!r.ok) throw new TypeError('Request failed'); await this.put(req, r); }
              async addAll(reqs) { for (const r of reqs) await this.add(r); }
              async match(req) {
                const e = this._m.get(keyOf(req));
                return e ? new Response(e.body.slice(), { status: e.status, statusText: e.statusText, headers: e.headers }) : undefined;
              }
              async matchAll(req) { const r = await this.match(req); return r ? [r] : []; }
              async delete(req) { return this._m.delete(keyOf(req)); }
              async keys() { return [...this._m.keys()].map(u => new Request(u)); }
            }
            return {
              async open(name) { if (!stores.has(name)) stores.set(name, new Map()); return new SimCache(stores.get(name)); },
              async has(name) { return stores.has(name); },
              async delete(name) { return stores.delete(name); },
              async keys() { return [...stores.keys()]; },
              async match(req) {
                for (const m of stores.values()) {
                  const hit = await new SimCache(m).match(req);
                  if (hit) return hit;
                }
                return undefined;
              }
            };
          }
          const swCaches = makeCacheStorage();
          if (typeof window.caches === 'undefined') {
            try { Object.defineProperty(window, 'caches', { value: swCaches, configurable: true }); } catch (e) {}
          }
          async function swFetch(input, init) {
            const req = input instanceof Request ? input : new Request(input, init);
            const hdrs = {};
            req.headers.forEach((v, k) => { hdrs[k] = v; });
            let bodyB64 = '';
            if (req.method !== 'GET' && req.method !== 'HEAD') {
              try {
                const buf = await req.clone().arrayBuffer();
                if (buf && buf.byteLength) bodyB64 = bytesToB64(new Uint8Array(buf));
              } catch (e) {}
            }
            const res = callBridge({ k: 'sw', op: 'fetch', url: req.url, method: req.method, headers: hdrs, credentials: req.credentials, body: bodyB64 });
            if (res.error) throw new TypeError(res.error);
            const status = res.status || 200;
            const noBody = status === 204 || status === 205 || status === 304;
            return new Response(noBody ? null : b64ToBytes(res.body), {
              status, statusText: res.statusText || '', headers: res.headers || {}
            });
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
              caches: swCaches,
              location: new URL(scriptUrl),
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
                const res = callBridge({ k: 'sw', op: 'fetch', url: full, method: 'GET', headers: {}, body: '' });
                if (res.error || (res.status && res.status >= 400)) throw new Error('importScripts failed: ' + full);
                const text = new TextDecoder().decode(b64ToBytes(res.body));
                new Function('self', 'caches', 'clients', 'registration', 'skipWaiting', 'fetch', 'importScripts',
                    'addEventListener', 'removeEventListener', text)(
                    selfScope, swCaches, selfScope.clients, reg, selfScope.skipWaiting, swFetch, importScripts,
                    swEmitter.addEventListener.bind(swEmitter), swEmitter.removeEventListener.bind(swEmitter));
              }
            }
            new Function('self', 'caches', 'clients', 'registration', 'skipWaiting', 'fetch', 'importScripts',
                'addEventListener', 'removeEventListener', code)(
                selfScope, swCaches, selfScope.clients, reg, selfScope.skipWaiting, swFetch, importScripts,
                swEmitter.addEventListener.bind(swEmitter), swEmitter.removeEventListener.bind(swEmitter));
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
              if (!activeWorker || !container.controller) return origFetch(input, init);
              const req = input instanceof Request ? input : new Request(input, init);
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
              return origFetch(input, init);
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

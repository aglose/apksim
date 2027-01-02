package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import dev.apksim.net.BrowserJson;
import dev.apksim.webview.BrowserProvider;
import dev.apksim.webview.Mac;
import java.net.URI;
import java.security.SecureRandom;
import java.util.*;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.atomic.AtomicInteger;
import java.util.regex.Matcher;
import java.util.regex.Pattern;

/**
 * Bidirectional Java/guest <-> WKWebView JS messaging for {@code WebView.postWebMessage},
 * {@code WebMessagePort} transfer, and AndroidX {@code WebViewCompat.addWebMessageListener}.
 * Uses real browser {@code MessageChannel} and {@code window.postMessage} in JS and the
 * per-run random {@code bridgePrefix} prompt channel back to the guest main looper. A message to a listener comes without
 * the ports sent with it: each frame numbers its own, so those of two frames would be mixed up.
 *
 * <p>Sender origin and main-frame identity are taken from WebKit's native {@code WKFrameInfo}
 * (never from page-controlled JSON), the JS dispatcher is strict and non-writable under a per-load
 * random key + capability token, and every port and reply proxy is bound to its document commit
 * and frame. A document and listener name share one reply proxy, and the reply hook is exposed
 * only to pages that actually receive a listener object.
 */
final class WebMessages {
  private static final String PORT = "Landroid/webkit/WebMessagePort;";
  private static final String MESSAGE = "Landroid/webkit/WebMessage;";
  private static final int MAX_LOADS = 4;
  private static final int MAX_REPLIES = 256;
  private static final SecureRandom RNG = new SecureRandom();
  private static final Pattern ORIGIN_RULE = Pattern.compile(
      "([a-z][a-z0-9+.-]*)://((?:\\*\\.)?[a-z0-9_-]+(?:\\.[a-z0-9_-]+)*\\.?|\\[[0-9a-f:.]+])?(?::([0-9]{1,5}))?");

  private final Web web;
  private final Vm vm;
  private final AtomicInteger nextPortId = new AtomicInteger(1);
  private final AtomicInteger nextReplyId = new AtomicInteger(1);
  private final Map<Long, PortBinding> ports = new ConcurrentHashMap<>();
  private final Map<Integer, ReplyBinding> repliesById = new HashMap<>();
  private final Map<ReplyKey, ReplyBinding> repliesByKey = new LinkedHashMap<>();
  private final Map<String, Listener> listeners = new LinkedHashMap<>();
  // By load generation, oldest first: a same-document move creates a new script without committing.
  private final Map<Integer, Load> loads = new LinkedHashMap<>();

  private int loadGen;
  private int docId;
  private Load latest;
  private Load activeLoad;
  private String committedOrigin = "null";

  private record Listener(String name, List<String> rules, Obj handler) {}
  private record Load(int gen, String bridgeKey, String replyKey, String token, Map<String, Listener> listeners) {}
  private record PortBinding(Obj peer, Load load, long frameToken, String origin) {}
  private record ReplyKey(int docId, int loadGen, String docToken, String name) {}

  private static final class ReplyBinding {
    final int id;
    final int docId;
    final Load load;
    final String docToken;
    final String locOrigin;
    final String name;
    final String origin;
    final Obj handler;
    volatile long frameToken;

    ReplyBinding(int id, int docId, Load load, String docToken, String locOrigin, String name,
        long frameToken, String origin, Obj handler) {
      this.id = id;
      this.docId = docId;
      this.load = load;
      this.docToken = docToken;
      this.locOrigin = locOrigin;
      this.name = name;
      this.frameToken = frameToken;
      this.origin = origin;
      this.handler = handler;
    }
  }

  WebMessages(Web web) {
    this.web = web;
    this.vm = web.vm;
  }

  private static String randomHex(int bytes) {
    byte[] b = new byte[bytes];
    RNG.nextBytes(b);
    return HexFormat.of().formatHex(b);
  }

  synchronized int currentGen() { return docId; }

  synchronized int nextGen() {
    int g = ++loadGen;
    Load load = new Load(g, "__apksimMp_" + randomHex(8), "__apksimMr_" + randomHex(8),
        randomHex(32), new LinkedHashMap<>(listeners));
    latest = load;
    loads.put(g, load);
    // Keep the first (active document's) load and the newest loads; drop intermediate moves.
    while (loads.size() > MAX_LOADS) {
      Iterator<Integer> it = loads.keySet().iterator();
      it.next();
      if (it.hasNext()) {
        it.next();
        it.remove();
      }
    }
    return g;
  }

  synchronized void onCommit(String url) {
    docId++;
    ports.clear();
    repliesById.clear();
    repliesByKey.clear();
    activeLoad = latest;
    loads.values().removeIf(load -> load != latest);
    String norm = normalizeTargetOrigin(url);
    committedOrigin = norm == null || "*".equals(norm) ? "null" : norm;
  }

  private static long key(int d, int id) { return ((long) d << 32) | (id & 0xffffffffL); }

  synchronized void clearDocument() {
    docId++;
    ports.clear();
    repliesById.clear();
    repliesByKey.clear();
    loads.clear();
    latest = null;
    activeLoad = null;
    committedOrigin = "null";
  }

  synchronized void closeAll() {
    clearDocument();
    listeners.clear();
  }

  private synchronized Load activeOrLatest() {
    return activeLoad != null ? activeLoad : latest;
  }

  String script(String bridgePrefix, int g) {
    Load load;
    synchronized (this) {
      load = loads.get(g);
    }
    if (load == null) return "";
    StringBuilder b = new StringBuilder();
    String qKey = BrowserJson.quote(load.bridgeKey);
    String qReplyKey = BrowserJson.quote(load.replyKey);
    String qTok = BrowserJson.quote(load.token);
    b.append("(function(){'use strict';var KEY=").append(qKey).append(",RKEY=").append(qReplyKey)
        .append(",TOK=").append(qTok).append(",GEN=").append(g)
        .append(",DOC=Math.random().toString(36).slice(2)+Math.random().toString(36).slice(2),")
        .append("O=''+(window.origin||'null'),LOC=''+(location.origin||'null');")
        .append("if(O==='apksim-file://')O='file://';"); // PageTexts
    b.append("if(window[KEY])return;");
    // Capture intrinsics at document start so page overrides of prompt, Function.prototype.call,
    // JSON.stringify, Object.prototype.toJSON, Array.prototype.join, or postMessage cannot tamper.
    b.append("var send=window.prompt.bind(window),S=JSON.stringify,PM=window.postMessage.bind(window),")
        .append("MC=window.MessageChannel,ME=window.MessageEvent,ST=window.setTimeout.bind(window),")
        .append("DP=Object.defineProperty,FR=Object.freeze,")
        .append("PRE=").append(BrowserJson.quote(bridgePrefix))
        .append(",ports=Object.create(null),nextId=1000000,listeners=Object.create(null);");
    b.append("function idList(a){var s='[';if(a){for(var i=0;i<a.length;i++){if(i>0)s+=',';s+=(a[i]|0);}}return s+']';}");
    b.append("function sendPort(id,d,ids){try{send(PRE+'{\"k\":\"mp\",\"op\":\"port\",\"g\":'+GEN+',\"id\":'+(id|0)+',\"data\":'+(d===null?'null':S(d))+',\"ports\":'+idList(ids)+'}');}catch(e){}}");
    b.append("function sendListener(nm,d){try{send(PRE+'{\"k\":\"mp\",\"op\":\"listener\",\"g\":'+GEN+',\"doc\":'+S(DOC)+',\"l\":'+S(LOC)+',\"name\":'+S(nm)+',\"data\":'+S(d)+'}');}catch(e){}}");
    b.append("function wirePort(id,p){ports[id]=p;p.onmessage=function(e){var ids=[];")
        .append("if(e.ports&&e.ports.length){for(var i=0;i<e.ports.length;i++){var nid=nextId++;wirePort(nid,e.ports[i]);ids.push(nid);}}")
        .append("var d=e.data;if(d!==null&&d!==undefined&&typeof d!=='string')d=String(d);")
        .append("sendPort(id,d===undefined?null:d,ids);};}");
    b.append("function makeTransfer(ids){var list=[];if(ids){for(var i=0;i<ids.length;i++){var ch=new MC();wirePort(ids[i],ch.port1);list.push(ch.port2);}}return list;}");
    b.append("var api=FR({")
        .append("post:function(t,data,origin,ids){if(t!==TOK)return;var tr=makeTransfer(ids);PM(data,(!origin||origin==='*')?'*':origin,tr);},")
        .append("deliver:function(t,id,data,ids){if(t!==TOK)return;var p=ports[id];if(!p)return;var tr=makeTransfer(ids);p.postMessage(data,tr);},")
        .append("close:function(t,id){if(t!==TOK)return;var p=ports[id];if(p){delete ports[id];try{p.close();}catch(e){}}}")
        .append("});");
    b.append("DP(window,KEY,{value:api,writable:false,configurable:false,enumerable:false});");
    if (!load.listeners.isEmpty()) {
      b.append("function under(s,r){return O.length>s.length+r.length&&O.slice(0,s.length)===s&&O.slice(-r.length)===r;}");
      b.append("function make(nm){var o={},l=[],h=null;")
          .append("o.postMessage=function(data){if(typeof data!=='string')throw new TypeError('postMessage takes a string');")
          .append("sendListener(nm,data);};")
          .append("o.addEventListener=function(t,f){if(t==='message'&&f&&(typeof f==='function'||typeof f.handleEvent==='function')&&l.indexOf(f)<0)l[l.length]=f;};")
          .append("o.removeEventListener=function(t,f){var i=l.indexOf(f);if(t==='message'&&i>=0)l.splice(i,1);};")
          .append("DP(o,'onmessage',{enumerable:true,get:function(){return h;},set:function(f){h=typeof f==='function'?f:null;}});")
          .append("listeners[nm]=function(d){var ev=new ME('message',{data:d}),a=l.slice();if(h)a.unshift(h);")
          .append("for(var i=0;i<a.length;i++)try{typeof a[i]==='function'?a[i].call(o,ev):a[i].handleEvent(ev);}catch(x){(function(x){ST(function(){throw x;},0);})(x);}};")
          .append("window[nm]=o;}");
      for (Listener l : load.listeners.values()) {
        b.append("if(").append(originCheckJs(l.rules)).append(")make(").append(BrowserJson.quote(l.name)).append(");");
      }
      // Expose the reply hook only to pages that actually matched a listener rule.
      b.append("for(var any in listeners){DP(window,RKEY,{value:function(t,doc,nm,d){if(t===TOK&&doc===DOC&&listeners[nm])listeners[nm](d);},writable:false,configurable:false,enumerable:false});break;}");
    }
    b.append("})();");
    return b.toString();
  }

  private static String originCheckJs(List<String> rules) {
    if (rules.isEmpty()) return "false";
    StringBuilder b = new StringBuilder();
    for (int i = 0; i < rules.size(); i++) {
      if (i > 0) b.append("||");
      String rule = rules.get(i);
      if (rule.equals("*")) return "true";
      int split = rule.indexOf("://*.");
      if (split >= 0) {
        String scheme = rule.substring(0, split + 3);
        String suffix = rule.substring(split + 4);
        b.append("under(").append(BrowserJson.quote(scheme)).append(',').append(BrowserJson.quote(suffix)).append(')');
      } else {
        b.append("O===").append(BrowserJson.quote(rule));
      }
    }
    return b.toString();
  }

  synchronized void addListener(String name, String[] rules, Obj handler) {
    if (name == null || name.isEmpty()) throw new Vm.Thrown(new IllegalArgumentException("jsObjectName shouldn't be null or empty"));
    if (rules == null) throw new Vm.Thrown(new IllegalArgumentException("allowedOriginRules must not be null"));
    if (handler == null) throw new Vm.Thrown(new NullPointerException("listener"));
    List<String> normalized = new ArrayList<>(rules.length);
    for (String r : rules) normalized.add(normalizeRule(r));
    if (listeners.putIfAbsent(name, new Listener(name, List.copyOf(normalized), handler)) != null) {
      throw new Vm.Thrown(new IllegalArgumentException("jsObjectName " + name + " was already added."));
    }
  }

  synchronized void removeListener(String name) {
    if (name != null) listeners.remove(name);
  }

  private synchronized ReplyBinding activeReply(int replyId, String name) {
    ReplyBinding b = repliesById.get(replyId);
    if (b == null || b.docId != docId || loads.get(b.load.gen) != b.load || !b.name.equals(name)) return null;
    return b;
  }

  private static String replyScript(ReplyBinding b, String data) {
    return "if(location.origin===" + BrowserJson.quote(b.locOrigin) + ")"
        + "(function(f){if(f)f(" + BrowserJson.quote(b.load.token) + "," + BrowserJson.quote(b.docToken) + ","
        + BrowserJson.quote(b.name) + "," + (data == null ? "null" : BrowserJson.quote(data)) + ")})"
        + "(window[" + BrowserJson.quote(b.load.replyKey) + "]);0";
  }

  String replyJs(int replyId, String name, String data) {
    ReplyBinding b = activeReply(replyId, name);
    return b == null ? null : replyScript(b, data);
  }

  void replyListener(int replyId, String name, String data) {
    if (web.isDestroyed() || web.pageHandle() == null) return;
    ReplyBinding b = activeReply(replyId, name);
    if (b == null) return;
    web.evalInFrame(b.frameToken, b.origin, replyScript(b, data));
  }

  /** Android WebView.postWebMessage(WebMessage, Uri). */
  void postWebMessage(Obj message, Obj targetOrigin) {
    if (message == null) throw new Vm.Thrown(new NullPointerException("message"));
    if (targetOrigin == null) throw new Vm.Thrown(new NullPointerException("targetOrigin"));
    if (web.isDestroyed()) return;
    String originStr = GuestUri.of(targetOrigin).text();
    String target = normalizeTargetOrigin(originStr);
    Object[] rawPorts = (Object[]) vm.call(message, "getPorts", "()[" + PORT);
    String data = (String) vm.call(message, "getData", "()Ljava/lang/String;");
    if (web.pageHandle() == null) {
      if (rawPorts != null) validatePorts(rawPorts);
      return;
    }
    if (target == null) return; // Unmatchable non-origin URI: drop silently like Chromium.
    // Check committed main-frame origin before even transferring ports or evaluating JS;
    // webview.m re-checks the live WKWebView URL origin on the macOS main thread too.
    String committed;
    synchronized (this) {
      committed = committedOrigin;
    }
    if (!"*".equals(target) && (committed == null || !target.equalsIgnoreCase(committed))) {
      if (rawPorts != null) validatePorts(rawPorts);
      return;
    }
    String prefix = ensureBridgeScript();
    Load load;
    int d;
    synchronized (this) {
      load = activeOrLatest();
      d = docId;
    }
    if (load == null) return;
    List<Transferred> transferred = transferPorts(rawPorts, d, load, 0L, target);
    String js = (prefix == null ? "" : prefix)
        + "window[" + BrowserJson.quote(load.bridgeKey) + "]&&window[" + BrowserJson.quote(load.bridgeKey) + "].post("
        + BrowserJson.quote(load.token) + ","
        + (data == null ? "null" : BrowserJson.quote(data)) + ","
        + BrowserJson.quote(target) + "," + idArrayJson(transferred) + ");0";
    web.evalInFrame(0L, target, js);
    drainQueued(transferred, d);
  }

  /** Called via KitNatives when Java calls postMessage on a WebMessagePort entangled with JS. */
  void postToJs(int targetDoc, int portId, String data, Object[] rawPorts) {
    if (web.isDestroyed() || web.pageHandle() == null) return;
    synchronized (this) {
      if (targetDoc != docId) return;
    }
    PortBinding binding = ports.get(key(targetDoc, portId));
    if (binding == null) return;
    List<Transferred> transferred = transferPorts(rawPorts, targetDoc, binding.load, binding.frameToken, binding.origin);
    String js = "window[" + BrowserJson.quote(binding.load.bridgeKey) + "]&&window[" + BrowserJson.quote(binding.load.bridgeKey) + "].deliver("
        + BrowserJson.quote(binding.load.token) + "," + portId + ","
        + (data == null ? "null" : BrowserJson.quote(data)) + "," + idArrayJson(transferred) + ");0";
    web.evalInFrame(binding.frameToken, binding.origin, js);
    drainQueued(transferred, targetDoc);
  }

  /** Called via KitNatives when Java closes a WebMessagePort entangled with JS. */
  void closeInJs(int targetDoc, int portId) {
    PortBinding binding = ports.remove(key(targetDoc, portId));
    if (web.isDestroyed() || web.pageHandle() == null || binding == null) return;
    synchronized (this) {
      if (targetDoc != docId) return;
    }
    String js = "window[" + BrowserJson.quote(binding.load.bridgeKey) + "]&&window[" + BrowserJson.quote(binding.load.bridgeKey) + "].close("
        + BrowserJson.quote(binding.load.token) + "," + portId + ");0";
    web.evalInFrame(binding.frameToken, binding.origin, js);
  }

  /** Handles an incoming bridge message from JS (on guest main looper), using native WKFrameInfo metadata. */
  void handle(Map<String, Object> m, String nativeOrigin, boolean mainFrame, long frameToken) {
    if (web.isDestroyed()) return;
    int g = Web.intVal(m, "g", 0);
    Load load;
    int d;
    synchronized (this) {
      load = loads.get(g);
      d = docId;
    }
    if (load == null) return;
    String origin = nativeOrigin == null || nativeOrigin.isEmpty() ? "null" : nativeOrigin;
    String op = String.valueOf(m.get("op"));
    String data = m.get("data") instanceof String s ? s : null;
    if ("port".equals(op)) {
      int id = Web.intVal(m, "id", 0);
      PortBinding target = ports.get(key(d, id));
      if (target == null) return;
      Object[] incomingPorts = materializeIncomingPorts(d, load, m.get("ports"), frameToken, origin);
      Obj msg = vm.construct(MESSAGE, "(Ljava/lang/String;[" + PORT + ")V", data, incomingPorts);
      vm.call(target.peer, "receive", "(" + MESSAGE + ")V", msg);
    } else if ("listener".equals(op)) {
      String name = m.get("name") instanceof String s ? s : "";
      String docToken = m.get("doc") instanceof String s ? s : "";
      String locOrigin = m.get("l") instanceof String s ? s : origin;
      Listener l;
      ReplyBinding existing;
      synchronized (this) {
        l = load.listeners.get(name);
        if (l == null || l != listeners.get(name) || !matchesAny(origin, l.rules)) return;
        existing = repliesByKey.get(new ReplyKey(d, load.gen, docToken, name));
        if (existing != null) existing.frameToken = frameToken;
      }
      Obj replyHandler;
      if (existing != null) {
        replyHandler = existing.handler;
      } else {
        int replyId = nextReplyId.getAndIncrement();
        Obj created = (Obj) vm.callStatic(Web.GLUE, "replyProxyHandler",
            "(Landroid/webkit/WebView;ILjava/lang/String;)Ljava/lang/reflect/InvocationHandler;",
            web.peer, replyId, name);
        synchronized (this) {
          if (web.isDestroyed() || docId != d || loads.get(load.gen) != load || listeners.get(name) != l) return;
          ReplyKey rk = new ReplyKey(d, load.gen, docToken, name);
          ReplyBinding race = repliesByKey.get(rk);
          if (race != null) {
            race.frameToken = frameToken;
            replyHandler = race.handler;
          } else {
            if (repliesByKey.size() >= MAX_REPLIES) {
              Iterator<Map.Entry<ReplyKey, ReplyBinding>> it = repliesByKey.entrySet().iterator();
              if (it.hasNext()) {
                ReplyBinding evicted = it.next().getValue();
                it.remove();
                repliesById.remove(evicted.id);
              }
            }
            ReplyBinding binding = new ReplyBinding(replyId, d, load, docToken, locOrigin, name, frameToken, origin, created);
            repliesByKey.put(rk, binding);
            repliesById.put(replyId, binding);
            replyHandler = created;
          }
        }
      }
      // A file's page is file:// for the rules, ports and replies, as WebKit has it. Android tells the app "null".
      Obj uri = GuestUri.parse(origin.equals("file://") ? "null" : origin);
      vm.callStatic(Web.GLUE, "deliverWebMessage",
          "(Landroid/webkit/WebView;Ljava/lang/reflect/InvocationHandler;Ljava/lang/String;Landroid/net/Uri;ZLjava/lang/reflect/InvocationHandler;)V",
          web.peer, l.handler, data, uri, mainFrame ? 1 : 0, replyHandler);
    }
  }

  private Object[] materializeIncomingPorts(int d, Load load, Object rawList, long frameToken, String origin) {
    if (!(rawList instanceof List<?> ids) || ids.isEmpty()) return null;
    Object[] arr = (Object[]) Interpreter.newArray(vm, "[" + PORT, ids.size());
    for (int i = 0; i < ids.size(); i++) {
      int pid = ids.get(i) instanceof Number num ? num.intValue() : 0;
      Obj remote = (Obj) vm.callStatic(PORT, "remote", "(Landroid/webkit/WebView;II)" + PORT, web.peer, d, pid);
      ports.put(key(d, pid), new PortBinding(remote, load, frameToken, origin));
      arr[i] = remote;
    }
    return arr;
  }

  private record Transferred(int id, Object[] queued) {}

  private void validatePorts(Object[] rawPorts) {
    Set<Object> seen = Collections.newSetFromMap(new IdentityHashMap<>());
    for (Object p : rawPorts) {
      if (p == null) throw new Vm.Thrown(new IllegalArgumentException("Port cannot be null"));
      if (!seen.add(p)) throw new Vm.Thrown(new IllegalArgumentException("Duplicate port in transfer list"));
      if ((int) vm.call(p, "canTransfer", "()Z") == 0) {
        throw new Vm.Thrown(new IllegalStateException("Port is already closed, started, or transferred"));
      }
    }
  }

  private List<Transferred> transferPorts(Object[] rawPorts, int d, Load load, long frameToken, String origin) {
    if (rawPorts == null || rawPorts.length == 0) return List.of();
    validatePorts(rawPorts);
    List<Transferred> out = new ArrayList<>(rawPorts.length);
    for (Object p : rawPorts) {
      int id = nextPortId.getAndIncrement();
      Object[] pair = (Object[]) vm.call(p, "transferToJs", "(Landroid/webkit/WebView;II)[Ljava/lang/Object;", web.peer, d, id);
      Obj peerObj = pair != null && pair.length > 0 && pair[0] instanceof Obj o ? o : null;
      Object[] queued = pair != null && pair.length > 1 && pair[1] instanceof Object[] q ? q : null;
      if (peerObj != null) ports.put(key(d, id), new PortBinding(peerObj, load, frameToken, origin));
      out.add(new Transferred(id, queued));
    }
    return out;
  }

  private void drainQueued(List<Transferred> transferred, int d) {
    for (Transferred t : transferred) {
      if (t.queued == null) continue;
      for (Object m : t.queued) {
        if (m instanceof Obj msg) {
          String str = (String) vm.call(msg, "getData", "()Ljava/lang/String;");
          Object[] sub = (Object[]) vm.call(msg, "getPorts", "()[" + PORT);
          postToJs(d, t.id, str, sub);
        }
      }
    }
  }

  private static String idArrayJson(List<Transferred> transferred) {
    if (transferred.isEmpty()) return "[]";
    StringBuilder b = new StringBuilder("[");
    for (int i = 0; i < transferred.size(); i++) {
      if (i > 0) b.append(',');
      b.append(transferred.get(i).id);
    }
    return b.append(']').toString();
  }

  private String ensureBridgeScript() {
    synchronized (this) {
      if (activeOrLatest() != null) return null;
    }
    try {
      BrowserProvider p = Mac.require();
      int g = nextGen();
      synchronized (this) {
        activeLoad = latest;
      }
      return script(p.bridgePrefix(), g);
    } catch (java.io.IOException e) {
      return null;
    }
  }

  static String normalizeTargetOrigin(String raw) {
    if (raw == null || raw.isEmpty() || raw.equals("*")) return "*";
    try {
      URI u = URI.create(raw);
      String sc = u.getScheme();
      String host = u.getHost();
      if (sc == null || host == null) return null;
      sc = sc.toLowerCase(Locale.ROOT);
      host = host.toLowerCase(Locale.ROOT);
      int port = u.getPort();
      int def = sc.equals("https") ? 443 : sc.equals("http") ? 80 : -1;
      return sc + "://" + host + (port < 0 || port == def ? "" : ":" + port);
    } catch (IllegalArgumentException e) {
      return null;
    }
  }

  /** "*", or scheme://host[:port] with "*." for subdomains; non-http/https schemes take optional host and no port. */
  static String normalizeRule(String raw) {
    if ("*".equals(raw)) return "*";
    String r = raw == null ? "" : raw.toLowerCase(Locale.ROOT);
    Matcher m = ORIGIN_RULE.matcher(r);
    boolean web = r.startsWith("http://") || r.startsWith("https://");
    if (!m.matches() || (m.group(2) == null && (web || m.group(3) != null)) || (m.group(3) != null && !web)) {
      throw new Vm.Thrown(new IllegalArgumentException("allowedOriginRules " + raw + " is invalid"));
    }
    String scheme = m.group(1);
    String host = m.group(2);
    String portStr = m.group(3);
    if (portStr != null) {
      int port = Integer.parseInt(portStr);
      if (port < 1 || port > 65535) {
        throw new Vm.Thrown(new IllegalArgumentException("allowedOriginRules " + raw + " is invalid"));
      }
      int def = scheme.equals("http") ? 80 : 443;
      portStr = port == def ? null : Integer.toString(port);
    }
    return scheme + "://" + (host == null ? "" : host) + (portStr == null ? "" : ":" + portStr);
  }

  static boolean matchesAny(String origin, List<String> rules) {
    if (origin == null) return false;
    String o = origin.toLowerCase(Locale.ROOT);
    for (String r : rules) {
      if (r.equals("*") || r.equals(o)) return true;
      int split = r.indexOf("://*.");
      if (split < 0) continue;
      String scheme = r.substring(0, split + 3);
      String tail = r.substring(split + 4);
      if (o.startsWith(scheme) && o.endsWith(tail) && o.length() > scheme.length() + tail.length()) return true;
    }
    return false;
  }
}

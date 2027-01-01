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

/**
 * Bidirectional Java/guest <-> WKWebView JS messaging for {@code WebView.postWebMessage},
 * {@code WebMessagePort} transfer, and AndroidX {@code WebViewCompat.addWebMessageListener}.
 * Uses real browser {@code MessageChannel} and {@code window.postMessage} in JS and the
 * per-run random {@code bridgePrefix} prompt channel back to the guest main looper.
 *
 * <p>Sender origin and main-frame identity are taken from WebKit's native {@code WKFrameInfo}
 * (never from page-controlled JSON), the JS dispatcher is non-writable under a per-load random
 * key + capability token, and every port and reply proxy is bound to its document commit and frame.
 */
final class WebMessages {
  private static final String PORT = "Landroid/webkit/WebMessagePort;";
  private static final String MESSAGE = "Landroid/webkit/WebMessage;";
  private static final SecureRandom RNG = new SecureRandom();

  private final Web web;
  private final Vm vm;
  private final AtomicInteger nextPortId = new AtomicInteger(1);
  private final AtomicInteger nextReplyId = new AtomicInteger(1);
  private final Map<Long, PortBinding> ports = new ConcurrentHashMap<>();
  private final Map<Integer, ReplyBinding> replies = new ConcurrentHashMap<>();
  private final Map<String, Listener> listeners = new LinkedHashMap<>();

  private int loadGen;
  private int docId;
  private String bridgeKey = "";
  private String bridgeToken = "";
  private String committedOrigin = "null";

  private record Listener(String name, List<String> rules, Obj handler) {}
  private record PortBinding(Obj peer, long frameToken, String origin) {}
  private record ReplyBinding(int docId, String name, long frameToken, String origin) {}

  WebMessages(Web web) {
    this.web = web;
    this.vm = web.vm;
  }

  int currentGen() { return docId; }

  int nextGen() {
    loadGen++;
    docId++;
    bridgeKey = "__apksimMp_" + Long.toHexString(RNG.nextLong());
    bridgeToken = Long.toHexString(RNG.nextLong()) + Long.toHexString(RNG.nextLong());
    ports.clear();
    replies.clear();
    return loadGen;
  }

  void onCommit(String url) {
    docId++;
    ports.clear();
    replies.clear();
    String norm = normalizeTargetOrigin(url);
    committedOrigin = norm == null || "*".equals(norm) ? "null" : norm;
  }

  private static long key(int d, int id) { return ((long) d << 32) | (id & 0xffffffffL); }

  void clearDocument() {
    onCommit(null);
  }

  void closeAll() {
    docId++;
    ports.clear();
    replies.clear();
    listeners.clear();
  }

  String script(String bridgePrefix, int g) {
    StringBuilder b = new StringBuilder();
    String qKey = BrowserJson.quote(bridgeKey);
    String qTok = BrowserJson.quote(bridgeToken);
    b.append("(function(){var KEY=").append(qKey).append(",TOK=").append(qTok).append(",GEN=").append(g).append(';');
    b.append("if(window[KEY])return;");
    // Capture intrinsics at document start so page overrides of prompt, Function.prototype.call,
    // JSON.stringify, Object.prototype.toJSON, Array.prototype.join, or postMessage cannot tamper.
    b.append("var send=window.prompt.bind(window),S=JSON.stringify,PM=window.postMessage.bind(window),")
        .append("MC=window.MessageChannel,ME=window.MessageEvent,DP=Object.defineProperty,FR=Object.freeze,")
        .append("PRE=").append(BrowserJson.quote(bridgePrefix)).append(",ports={},nextId=1000000,listeners={};");
    b.append("function idList(a){var s='[';if(a){for(var i=0;i<a.length;i++){if(i>0)s+=',';s+=(a[i]|0);}}return s+']';}");
    b.append("function sendPort(id,d,ids){try{send(PRE+'{\"k\":\"mp\",\"op\":\"port\",\"g\":'+GEN+',\"id\":'+(id|0)+',\"data\":'+(d===null?'null':S(d))+',\"ports\":'+idList(ids)+'}');}catch(e){}}");
    b.append("function sendListener(nm,d,ids){try{send(PRE+'{\"k\":\"mp\",\"op\":\"listener\",\"g\":'+GEN+',\"name\":'+S(nm)+',\"data\":'+(d===null?'null':S(d))+',\"ports\":'+idList(ids)+'}');}catch(e){}}");
    b.append("function wirePort(id,p){ports[id]=p;p.onmessage=function(e){var ids=[];")
        .append("if(e.ports&&e.ports.length){for(var i=0;i<e.ports.length;i++){var nid=nextId++;wirePort(nid,e.ports[i]);ids.push(nid);}}")
        .append("var d=e.data;if(d!==null&&d!==undefined&&typeof d!=='string')d=String(d);")
        .append("sendPort(id,d===undefined?null:d,ids);};}");
    b.append("function makeTransfer(ids){var list=[];if(ids){for(var i=0;i<ids.length;i++){var ch=new MC();wirePort(ids[i],ch.port1);list.push(ch.port2);}}return list;}");
    b.append("var api=FR({")
        .append("post:function(t,data,origin,ids){if(t!==TOK)return;var tr=makeTransfer(ids);PM(data,(!origin||origin==='*')?'*':origin,tr);},")
        .append("deliver:function(t,id,data,ids){if(t!==TOK)return;var p=ports[id];if(!p)return;var tr=makeTransfer(ids);p.postMessage(data,tr);},")
        .append("close:function(t,id){if(t!==TOK)return;var p=ports[id];if(p){delete ports[id];try{p.close();}catch(e){}}},")
        .append("reply:function(t,name,data){if(t!==TOK)return;var o=listeners[name];if(!o)return;var ev=new ME('message',{data:data});")
        .append("if(typeof o.onmessage==='function')try{o.onmessage(ev);}catch(_){}")
        .append("if(o._l){var cp=o._l.slice();for(var i=0;i<cp.length;i++){try{cp[i].call(o,ev);}catch(_){}}}}")
        .append("});");
    b.append("DP(window,KEY,{value:api,writable:false,configurable:false,enumerable:false});");
    if (!listeners.isEmpty()) {
      b.append("var origin=location.origin||'null';if(origin==='apksim-file://')origin='file://';");  // PageTexts
      for (Listener l : listeners.values()) {
        b.append("if(").append(originCheckJs(l.rules)).append("){")
            .append("(function(nm){var o={onmessage:null,_l:[],")
            .append("postMessage:function(data,ps){var ids=[];if(ps&&ps.length){for(var i=0;i<ps.length;i++){var nid=nextId++;wirePort(nid,ps[i]);ids.push(nid);}}")
            .append("var d=data;if(d!==null&&d!==undefined&&typeof d!=='string')d=String(d);")
            .append("sendListener(nm,d===undefined?null:d,ids);},")
            .append("addEventListener:function(t,f){if(t==='message'&&typeof f==='function')this._l.push(f);},")
            .append("removeEventListener:function(t,f){if(t==='message')this._l=this._l.filter(function(x){return x!==f;});}};")
            .append("listeners[nm]=o;window[nm]=o;})(").append(BrowserJson.quote(l.name)).append(");}");
      }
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
      if (rule.contains("://*.")) {
        int split = rule.indexOf("://*.");
        String scheme = rule.substring(0, split + 3);
        String suffix = rule.substring(split + 4);
        int portIdx = suffix.lastIndexOf(':');
        String hostSuffix = portIdx >= 0 ? suffix.substring(0, portIdx) : suffix;
        String portSuffix = portIdx >= 0 ? suffix.substring(portIdx) : "";
        b.append("(origin.indexOf(").append(BrowserJson.quote(scheme)).append(")===0&&origin.endsWith(")
            .append(BrowserJson.quote(hostSuffix + portSuffix)).append(")&&origin.length>")
            .append(scheme.length() + hostSuffix.length() + portSuffix.length()).append(')');
      } else {
        b.append("origin===").append(BrowserJson.quote(rule));
      }
    }
    return b.toString();
  }

  void addListener(String name, String[] rules, Obj handler) {
    if (name == null || name.isEmpty()) throw new Vm.Thrown(new IllegalArgumentException("jsObjectName must not be empty"));
    if (rules == null) throw new Vm.Thrown(new IllegalArgumentException("allowedOriginRules must not be null"));
    if (handler == null) throw new Vm.Thrown(new NullPointerException("listener"));
    List<String> normalized = new ArrayList<>(rules.length);
    for (String r : rules) normalized.add(normalizeRule(r));
    listeners.put(name, new Listener(name, List.copyOf(normalized), handler));
  }

  void removeListener(String name) {
    if (name != null) listeners.remove(name);
  }

  void replyListener(int replyId, String name, String data) {
    if (web.isDestroyed() || web.pageHandle() == null) return;
    ReplyBinding b = replies.get(replyId);
    if (b == null || b.docId != docId || !b.name.equals(name)) return;
    String js = "window[" + BrowserJson.quote(bridgeKey) + "]&&window[" + BrowserJson.quote(bridgeKey)
        + "].reply(" + BrowserJson.quote(bridgeToken) + "," + BrowserJson.quote(name) + ","
        + (data == null ? "null" : BrowserJson.quote(data)) + ");0";
    web.evalInFrame(b.frameToken, b.origin, js);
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
    if (!"*".equals(target) && (committedOrigin == null || !target.equalsIgnoreCase(committedOrigin))) {
      if (rawPorts != null) validatePorts(rawPorts);
      return;
    }
    String prefix = ensureBridgeScript();
    int d = docId;
    List<Transferred> transferred = transferPorts(rawPorts, d, 0L, target);
    String js = (prefix == null ? "" : prefix)
        + "window[" + BrowserJson.quote(bridgeKey) + "]&&window[" + BrowserJson.quote(bridgeKey) + "].post("
        + BrowserJson.quote(bridgeToken) + ","
        + (data == null ? "null" : BrowserJson.quote(data)) + ","
        + BrowserJson.quote(target) + "," + idArrayJson(transferred) + ");0";
    web.evalInFrame(0L, target, js);
    drainQueued(transferred, d);
  }

  /** Called via KitNatives when Java calls postMessage on a WebMessagePort entangled with JS. */
  void postToJs(int targetDoc, int portId, String data, Object[] rawPorts) {
    if (web.isDestroyed() || web.pageHandle() == null || targetDoc != docId) return;
    PortBinding binding = ports.get(key(targetDoc, portId));
    if (binding == null) return;
    List<Transferred> transferred = transferPorts(rawPorts, targetDoc, binding.frameToken, binding.origin);
    String js = "window[" + BrowserJson.quote(bridgeKey) + "]&&window[" + BrowserJson.quote(bridgeKey) + "].deliver("
        + BrowserJson.quote(bridgeToken) + "," + portId + ","
        + (data == null ? "null" : BrowserJson.quote(data)) + "," + idArrayJson(transferred) + ");0";
    web.evalInFrame(binding.frameToken, binding.origin, js);
    drainQueued(transferred, targetDoc);
  }

  /** Called via KitNatives when Java closes a WebMessagePort entangled with JS. */
  void closeInJs(int targetDoc, int portId) {
    PortBinding binding = ports.remove(key(targetDoc, portId));
    if (web.isDestroyed() || web.pageHandle() == null || targetDoc != docId || binding == null) return;
    String js = "window[" + BrowserJson.quote(bridgeKey) + "]&&window[" + BrowserJson.quote(bridgeKey) + "].close("
        + BrowserJson.quote(bridgeToken) + "," + portId + ");0";
    web.evalInFrame(binding.frameToken, binding.origin, js);
  }

  /** Handles an incoming bridge message from JS (on guest main looper), using native WKFrameInfo metadata. */
  void handle(Map<String, Object> m, String nativeOrigin, boolean mainFrame, long frameToken) {
    int g = Web.intVal(m, "g", 0);
    if (g != loadGen || web.isDestroyed()) return;
    int d = docId;
    String origin = nativeOrigin == null || nativeOrigin.isEmpty() ? "null" : nativeOrigin;
    String op = String.valueOf(m.get("op"));
    String data = m.get("data") instanceof String s ? s : null;
    if ("port".equals(op)) {
      int id = Web.intVal(m, "id", 0);
      PortBinding target = ports.get(key(d, id));
      if (target == null) return;
      Object[] incomingPorts = materializeIncomingPorts(d, m.get("ports"), frameToken, origin);
      Obj msg = vm.construct(MESSAGE, "(Ljava/lang/String;[" + PORT + ")V", data, incomingPorts);
      vm.call(target.peer, "receive", "(" + MESSAGE + ")V", msg);
    } else if ("listener".equals(op)) {
      String name = m.get("name") instanceof String s ? s : "";
      Listener l = listeners.get(name);
      if (l == null) return;
      if (!matchesAny(origin, l.rules)) return;
      Object[] incomingPorts = materializeIncomingPorts(d, m.get("ports"), frameToken, origin);
      int replyId = nextReplyId.getAndIncrement();
      replies.put(replyId, new ReplyBinding(d, name, frameToken, origin));
      // A file's page is file:// for the rules, ports and replies, as WebKit has it. Android tells the app "null".
      Obj uri = GuestUri.parse(origin.equals("file://") ? "null" : origin);
      vm.callStatic(Web.GLUE, "deliverWebMessage",
          "(Landroid/webkit/WebView;Ljava/lang/reflect/InvocationHandler;Ljava/lang/String;[" + PORT + "Landroid/net/Uri;ZLjava/lang/String;I)V",
          web.peer, l.handler, data, incomingPorts, uri, mainFrame ? 1 : 0, name, replyId);
    }
  }

  private Object[] materializeIncomingPorts(int d, Object rawList, long frameToken, String origin) {
    if (!(rawList instanceof List<?> ids) || ids.isEmpty()) return null;
    Object[] arr = (Object[]) Interpreter.newArray(vm, "[" + PORT, ids.size());
    for (int i = 0; i < ids.size(); i++) {
      int pid = ids.get(i) instanceof Number num ? num.intValue() : 0;
      Obj remote = (Obj) vm.callStatic(PORT, "remote", "(Landroid/webkit/WebView;II)" + PORT, web.peer, d, pid);
      ports.put(key(d, pid), new PortBinding(remote, frameToken, origin));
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

  private List<Transferred> transferPorts(Object[] rawPorts, int d, long frameToken, String origin) {
    if (rawPorts == null || rawPorts.length == 0) return List.of();
    validatePorts(rawPorts);
    List<Transferred> out = new ArrayList<>(rawPorts.length);
    for (Object p : rawPorts) {
      int id = nextPortId.getAndIncrement();
      Object[] pair = (Object[]) vm.call(p, "transferToJs", "(Landroid/webkit/WebView;II)[Ljava/lang/Object;", web.peer, d, id);
      Obj peerObj = pair != null && pair.length > 0 && pair[0] instanceof Obj o ? o : null;
      Object[] queued = pair != null && pair.length > 1 && pair[1] instanceof Object[] q ? q : null;
      if (peerObj != null) ports.put(key(d, id), new PortBinding(peerObj, frameToken, origin));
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
    if (loadGen > 0) return null;
    try {
      BrowserProvider p = Mac.require();
      return script(p.bridgePrefix(), nextGen());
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

  static String normalizeRule(String raw) {
    if (raw == null || raw.isEmpty()) throw new Vm.Thrown(new IllegalArgumentException("Empty origin rule"));
    if (raw.equals("*")) return "*";
    String work = raw;
    boolean wildcard = false;
    int proto = work.indexOf("://");
    if (proto <= 0) throw new Vm.Thrown(new IllegalArgumentException("Invalid origin rule: " + raw));
    String sc = work.substring(0, proto).toLowerCase(Locale.ROOT);
    if (!sc.equals("http") && !sc.equals("https")) throw new Vm.Thrown(new IllegalArgumentException("Unsupported scheme in origin rule: " + raw));
    String rest = work.substring(proto + 3);
    if (rest.contains("/") || rest.contains("?") || rest.contains("#") || rest.contains("@")) {
      throw new Vm.Thrown(new IllegalArgumentException("Origin rule must not have path, query, fragment, or userinfo: " + raw));
    }
    if (rest.startsWith("*.")) {
      wildcard = true;
      rest = rest.substring(2);
    }
    if (rest.isEmpty() || rest.contains("*")) throw new Vm.Thrown(new IllegalArgumentException("Invalid host in origin rule: " + raw));
    try {
      URI u = URI.create(sc + "://" + rest);
      if (u.getHost() == null) throw new IllegalArgumentException();
      int port = u.getPort();
      int def = sc.equals("https") ? 443 : 80;
      String host = u.getHost().toLowerCase(Locale.ROOT);
      return sc + "://" + (wildcard ? "*." : "") + host + (port < 0 || port == def ? "" : ":" + port);
    } catch (IllegalArgumentException e) {
      throw new Vm.Thrown(new IllegalArgumentException("Invalid origin rule: " + raw));
    }
  }

  static boolean matchesAny(String origin, List<String> rules) {
    if (origin == null) return false;
    for (String r : rules) {
      if (r.equals("*")) return true;
      if (r.contains("://*.")) {
        int split = r.indexOf("://*.");
        String scheme = r.substring(0, split + 3);
        String tail = r.substring(split + 4);
        if (origin.startsWith(scheme) && origin.endsWith(tail) && origin.length() > scheme.length() + tail.length()) return true;
      } else if (origin.equalsIgnoreCase(r)) {
        return true;
      }
    }
    return false;
  }
}

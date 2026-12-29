package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import dev.apksim.net.BrowserJson;
import dev.apksim.webview.BrowserProvider;
import dev.apksim.webview.Mac;
import java.net.URI;
import java.util.*;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.atomic.AtomicInteger;

/**
 * Bidirectional Java/guest <-> WKWebView JS messaging for {@code WebView.postWebMessage},
 * {@code WebMessagePort} transfer, and AndroidX {@code WebViewCompat.addWebMessageListener}.
 * Uses real browser {@code MessageChannel} and {@code window.postMessage} in JS and the
 * per-run random {@code bridgePrefix} prompt channel back to the guest main looper.
 */
final class WebMessages {
  private static final String PORT = "Landroid/webkit/WebMessagePort;";
  private static final String MESSAGE = "Landroid/webkit/WebMessage;";
  private static final String END = "Landroid/webkit/WebMessagePort$End;";

  private final Web web;
  private final Vm vm;
  private final AtomicInteger nextPortId = new AtomicInteger(1);
  private final Map<Long, Obj> ports = new ConcurrentHashMap<>();
  private final Map<String, Listener> listeners = new LinkedHashMap<>();
  private int gen;

  private record Listener(String name, List<String> rules, Obj handler) {}

  WebMessages(Web web) {
    this.web = web;
    this.vm = web.vm;
  }

  int currentGen() { return gen; }
  int nextGen() { return ++gen; }

  private static long key(int g, int id) { return ((long) g << 32) | (id & 0xffffffffL); }

  void clearDocument() {
    ports.clear();
  }

  void closeAll() {
    ports.clear();
    listeners.clear();
  }

  String script(String bridgePrefix, int g) {
    StringBuilder b = new StringBuilder();
    b.append("(function(){if(window.__apksimMpGen===").append(g).append(")return;window.__apksimMpGen=").append(g).append(';');
    b.append("var P=window.prompt,PRE=").append(BrowserJson.quote(bridgePrefix)).append(",GEN=").append(g)
        .append(",ports={},nextId=1000000,listeners={};");
    b.append("function sendBridge(m){m.g=GEN;try{P.call(window,PRE+JSON.stringify(m));}catch(e){}}");
    b.append("function wirePort(id,p){ports[id]=p;p.onmessage=function(e){var ids=[];")
        .append("if(e.ports&&e.ports.length){for(var i=0;i<e.ports.length;i++){var nid=nextId++;wirePort(nid,e.ports[i]);ids.push(nid);}}")
        .append("var d=e.data;if(d!==null&&d!==undefined&&typeof d!=='string')d=String(d);")
        .append("sendBridge({k:'mp',op:'port',id:id,data:d===undefined?null:d,ports:ids});};}");
    b.append("function makeTransfer(ids){var list=[];if(ids){for(var i=0;i<ids.length;i++){var ch=new MessageChannel();wirePort(ids[i],ch.port1);list.push(ch.port2);}}return list;}");
    b.append("window.__apksimMp={")
        .append("post:function(g,data,origin,ids){if(g!==GEN)return;var t=(!origin||origin==='*')?'*':origin;var tr=makeTransfer(ids);window.postMessage(data,t,tr);},")
        .append("deliver:function(g,id,data,ids){if(g!==GEN)return;var p=ports[id];if(!p)return;var tr=makeTransfer(ids);p.postMessage(data,tr);},")
        .append("close:function(g,id){if(g!==GEN)return;var p=ports[id];if(p){delete ports[id];try{p.close();}catch(e){}}},")
        .append("reply:function(g,name,data){if(g!==GEN)return;var o=listeners[name];if(!o)return;var ev=new MessageEvent('message',{data:data});")
        .append("if(typeof o.onmessage==='function')try{o.onmessage(ev);}catch(_){}")
        .append("if(o._l)o._l.slice().forEach(function(f){try{f.call(o,ev);}catch(_){}});}")
        .append("};");
    if (!listeners.isEmpty()) {
      b.append("var origin=location.origin||'null';");
      for (Listener l : listeners.values()) {
        b.append("if(").append(originCheckJs(l.rules)).append("){")
            .append("(function(nm){var o={onmessage:null,_l:[],")
            .append("postMessage:function(data,ps){var ids=[];if(ps&&ps.length){for(var i=0;i<ps.length;i++){var nid=nextId++;wirePort(nid,ps[i]);ids.push(nid);}}")
            .append("var d=data;if(d!==null&&d!==undefined&&typeof d!=='string')d=String(d);")
            .append("sendBridge({k:'mp',op:'listener',name:nm,origin:location.origin||'null',main:window===window.top,data:d===undefined?null:d,ports:ids});},")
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
        String suffix = rule.substring(split + 4); // ".example.com" or ".example.com:8443"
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

  void replyListener(int targetGen, String name, String data) {
    if (web.isDestroyed() || web.pageHandle() == null || targetGen != gen) return;
    String js = "window.__apksimMp&&window.__apksimMp.reply(" + targetGen + "," + BrowserJson.quote(name) + ","
        + (data == null ? "null" : BrowserJson.quote(data)) + ");0";
    web.evalInternal(js);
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
      // No document loaded yet (e.g. WebViewProviderTest smoke call on a fresh WebView):
      // validate ports cleanly without crashing.
      if (rawPorts != null) validatePorts(rawPorts);
      return;
    }
    if (target == null) return; // Unmatchable non-origin URI: drop silently like Chromium.
    String prefix = ensureBridgeScript();
    int g = gen;
    List<Transferred> transferred = transferPorts(rawPorts, g);
    String js = (prefix == null ? "" : prefix)
        + "window.__apksimMp&&window.__apksimMp.post(" + g + ","
        + (data == null ? "null" : BrowserJson.quote(data)) + ","
        + BrowserJson.quote(target) + "," + idArrayJson(transferred) + ");0";
    web.evalInternal(js);
    drainQueued(transferred, g);
  }

  /** Called via KitNatives when Java calls postMessage on a WebMessagePort entangled with JS. */
  void postToJs(int targetGen, int portId, String data, Object[] rawPorts) {
    if (web.isDestroyed() || web.pageHandle() == null || targetGen != gen) return;
    List<Transferred> transferred = transferPorts(rawPorts, targetGen);
    String js = "window.__apksimMp&&window.__apksimMp.deliver(" + targetGen + "," + portId + ","
        + (data == null ? "null" : BrowserJson.quote(data)) + "," + idArrayJson(transferred) + ");0";
    web.evalInternal(js);
    drainQueued(transferred, targetGen);
  }

  /** Called via KitNatives when Java closes a WebMessagePort entangled with JS. */
  void closeInJs(int targetGen, int portId) {
    ports.remove(key(targetGen, portId));
    if (web.isDestroyed() || web.pageHandle() == null || targetGen != gen) return;
    web.evalInternal("window.__apksimMp&&window.__apksimMp.close(" + targetGen + "," + portId + ");0");
  }

  /** Handles an incoming bridge message from JS (on guest main looper). */
  void handle(Map<String, Object> m) {
    int g = Web.intVal(m, "g", 0);
    if (g != gen || web.isDestroyed()) return;
    String op = String.valueOf(m.get("op"));
    String data = m.get("data") instanceof String s ? s : null;
    Object[] incomingPorts = materializeIncomingPorts(g, m.get("ports"));
    if ("port".equals(op)) {
      int id = Web.intVal(m, "id", 0);
      Obj target = ports.get(key(g, id));
      if (target == null) return;
      Obj msg = vm.construct(MESSAGE, "(Ljava/lang/String;[" + PORT + ")V", data, incomingPorts);
      vm.call(target, "receive", "(" + MESSAGE + ")V", msg);
    } else if ("listener".equals(op)) {
      String name = m.get("name") instanceof String s ? s : "";
      Listener l = listeners.get(name);
      if (l == null) return;
      String origin = m.get("origin") instanceof String s ? s : "null";
      if (!matchesAny(origin, l.rules)) return;
      boolean main = Boolean.TRUE.equals(m.get("main"));
      Obj uri = GuestUri.parse(origin);
      vm.callStatic(Web.GLUE, "deliverWebMessage",
          "(Landroid/webkit/WebView;Ljava/lang/reflect/InvocationHandler;Ljava/lang/String;[" + PORT + "Landroid/net/Uri;ZLjava/lang/String;I)V",
          web.peer, l.handler, data, incomingPorts, uri, main ? 1 : 0, name, g);
    }
  }

  private Object[] materializeIncomingPorts(int g, Object rawList) {
    if (!(rawList instanceof List<?> ids) || ids.isEmpty()) return null;
    Object[] arr = (Object[]) Interpreter.newArray(vm, "[" + PORT, ids.size());
    for (int i = 0; i < ids.size(); i++) {
      int pid = ids.get(i) instanceof Number num ? num.intValue() : 0;
      Obj remote = (Obj) vm.callStatic(PORT, "remote", "(Landroid/webkit/WebView;II)" + PORT, web.peer, g, pid);
      ports.put(key(g, pid), remote);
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

  private List<Transferred> transferPorts(Object[] rawPorts, int g) {
    if (rawPorts == null || rawPorts.length == 0) return List.of();
    validatePorts(rawPorts);
    List<Transferred> out = new ArrayList<>(rawPorts.length);
    for (Object p : rawPorts) {
      int id = nextPortId.getAndIncrement();
      Object[] pair = (Object[]) vm.call(p, "transferToJs", "(Landroid/webkit/WebView;II)[Ljava/lang/Object;", web.peer, g, id);
      Obj peerObj = pair != null && pair.length > 0 && pair[0] instanceof Obj o ? o : null;
      Object[] queued = pair != null && pair.length > 1 && pair[1] instanceof Object[] q ? q : null;
      if (peerObj != null) ports.put(key(g, id), peerObj);
      out.add(new Transferred(id, queued));
    }
    return out;
  }

  private void drainQueued(List<Transferred> transferred, int g) {
    for (Transferred t : transferred) {
      if (t.queued == null) continue;
      for (Object m : t.queued) {
        if (m instanceof Obj msg) {
          String d = (String) vm.call(msg, "getData", "()Ljava/lang/String;");
          Object[] sub = (Object[]) vm.call(msg, "getPorts", "()[" + PORT);
          postToJs(g, t.id, d, sub);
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
    if (gen > 0) return null;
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

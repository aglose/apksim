package dev.apksim.webview;

import android.net.Uri;
import java.lang.reflect.InvocationHandler;
import java.lang.reflect.Method;
import java.security.SecureRandom;
import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.concurrent.Callable;
import org.json.JSONException;
import org.json.JSONObject;

/**
 * androidx.webkit's WebViewCompat.addWebMessageListener: an object in the pages of the origins an app names, whose
 * {@code postMessage} reaches the app on its main thread, and which hears the app's replies. Like {@link JsBridge} it is
 * defined before the page's own scripts and calls through {@code prompt()}.
 *
 * <p>The app is told the page's origin and frame, and may trust them. WebKit says both on a Mac. On Linux it says neither: there they
 * are what this script read (origin and not location's, which a srcdoc frame has not) before any of the page's ran. A message without
 * its load's key is dropped. So nothing here may show the key to the page: what a page can
 * replace ({@code prompt}, {@code JSON.stringify}, {@code toJSON}, {@code call}) is taken at the start or not used on an object.
 * A reply is for the document that sent the message: it is dropped once another has come, and the script it comes by looks at the
 * page's address first, which no page can replace, as the next one may be there before this side hears of it.
 * It is strict, or the page could read the key from {@code arguments} of the function a reply comes through, and no function
 * the page can reach has the key or the prefix in its text ({@code toString()}).
 *
 * <p>Not here: ports with a message, ArrayBuffers (anything but a string throws, as in Chromium: androidx.webkit has a feature of its
 * own for them, which is not listed), and replies to a frame inside the page, as WebKit runs an app's script in the main one.
 */
final class WebMessageListeners {
  private static final String BOUNDARY = "org.chromium.support_lib_boundary.WebMessageListenerBoundaryInterface";
  private static final SecureRandom RANDOM = new SecureRandom();

  private record Listener(List<String> rules, InvocationHandler handler) {}

  /** What one script is for. A page has the same reply proxy for all its messages: apps keep them in a set, and send to each. */
  private record Load(String key, String hook, Map<String, Listener> listeners, Map<String, InvocationHandler> replies) {}

  private static final int REPLIES = 256;  // documents and frames of one load; a page can make any number

  private final SimWebView view;
  private final Map<String, Listener> listeners = new LinkedHashMap<>();
  /** By key, oldest first: a move within the page is a load for the app too, but the document keeps the script it had. */
  private final Map<String, Load> loads = new LinkedHashMap<>();
  private Load latest;  // null: its page has no listeners. As in JsBridge, adding is for the next page

  WebMessageListeners(SimWebView view) {
    this.view = view;
  }

  synchronized void add(String name, String[] rules, InvocationHandler handler) {
    if (name == null || name.isEmpty()) throw new IllegalArgumentException("jsObjectName shouldn't be null or empty");
    List<String> origins = new ArrayList<>();
    for (String rule : rules) origins.add(rule(rule));
    if (listeners.putIfAbsent(name, new Listener(origins, handler)) != null) {
      throw new IllegalArgumentException("jsObjectName " + name + " was already added.");
    }
  }

  synchronized void remove(String name) {
    listeners.remove(name);
  }

  /**
   * Asked again where the message arrives: the app may have removed the listener since the page sent it. Stricter than an API 36
   * emulator, where messages already on their way still come.
   */
  private synchronized boolean isThere(String name, Listener listener) {
    return listeners.get(name) == listener;
  }

  synchronized void clear() {
    listeners.clear();
    loads.clear();
    latest = null;
  }

  synchronized boolean isEmpty() {
    return listeners.isEmpty();
  }

  private synchronized boolean isThere(Load load) {
    return loads.get(load.key) == load;
  }

  /** Another document is there, with the latest script: nothing of those before is heard. */
  synchronized void committed() {
    loads.values().removeIf(load -> load != latest);
  }

  /** "*", or scheme://host[:port] with "*." for every name under it. As a page's origin has it: small letters, no usual port. */
  static String rule(String rule) {
    if ("*".equals(rule)) return rule;
    String r = rule == null ? "" : rule.toLowerCase(Locale.ROOT);
    java.util.regex.Matcher m = java.util.regex.Pattern
        .compile("([a-z][a-z0-9+.-]*)://((?:\\*\\.)?[a-z0-9_-]+(?:\\.[a-z0-9_-]+)*\\.?|\\[[0-9a-f:.]+])?(?::([0-9]{1,5}))?").matcher(r);
    boolean web = r.startsWith("http://") || r.startsWith("https://");
    if (!m.matches() || (m.group(2) == null && (web || m.group(3) != null)) || (m.group(3) != null && !web)) {
      throw new IllegalArgumentException("allowedOriginRules " + rule + " is invalid");
    }
    String port = m.group(3);
    if (port != null && Integer.parseInt(port) == (m.group(1).equals("http") ? 80 : 443)) port = null;
    return m.group(1) + "://" + (m.group(2) == null ? "" : m.group(2)) + (port == null ? "" : ":" + Integer.parseInt(port));
  }

  static boolean allows(List<String> rules, String origin) {
    for (String rule : rules) {
      int any = rule.indexOf("://*.");
      if (rule.equals("*") || rule.equals(origin)) return true;
      if (any < 0) continue;
      String scheme = rule.substring(0, any + 3), rest = rule.substring(any + 4);  // ".example.com:8080"
      if (origin.startsWith(scheme) && origin.endsWith(rest) && origin.length() > scheme.length() + rest.length()) return true;
    }
    return false;
  }

  /** For a load: the script that defines the objects in its page, or null when there are none. */
  synchronized String script() {
    latest = null;
    if (listeners.isEmpty()) return null;
    String key = random(32), hook = "__apksim_" + random(8);
    latest = new Load(key, hook, new LinkedHashMap<>(listeners), new LinkedHashMap<>() {
      @Override protected boolean removeEldestEntry(Map.Entry<String, InvocationHandler> eldest) { return size() > REPLIES; }
    });
    loads.put(key, latest);
    // The first is the document's, and the last ones may get one. Those between were moves within the page.
    while (loads.size() > 4) loads.remove(new ArrayList<>(loads.keySet()).get(1));
    // DOC tells this document from the next one the page goes to by itself, which has the same script.
    StringBuilder b = new StringBuilder("(function(){'use strict';var K='").append(key).append("',B=").append(JSONObject.quote(Mac.BRIDGE)).append(",DOC=''+Math.random(),O=window.origin==='"+PageTexts.SCHEME+"://'?'file://':''+window.origin,L=''+location.origin,M=window===window.top,")
        .append("send=window.prompt.bind(window),S=JSON.stringify,E=window.MessageEvent,T=window.setTimeout.bind(window),D=Object.defineProperty,all=Object.create(null);")
        .append("function under(s,r){return O.length>s.length+r.length&&O.slice(0,s.length)===s&&O.slice(-r.length)===r;}")
        .append("function make(n){var o={},l=[],h=null;")
        .append("o.postMessage=function(d){if(typeof d!=='string')throw new TypeError('postMessage takes a string');")
        .append("send(B+'{\"w\":'+S(n)+',\"k\":\"'+K+'\",\"doc\":\"'+DOC+'\",\"o\":'+S(O)+',\"l\":'+S(L)+',\"m\":'+M+',\"d\":'+S(d)+'}');};")
        .append("o.addEventListener=function(t,f){if(t==='message'&&f&&l.indexOf(f)<0)l[l.length]=f;};")
        .append("o.removeEventListener=function(t,f){var i=l.indexOf(f);if(t==='message'&&i>=0)l.splice(i,1);};")
        .append("D(o,'onmessage',{enumerable:true,get:function(){return h;},set:function(f){h=typeof f==='function'?f:null;}});")
        .append("all[n]=function(d){var e=new E('message',{data:d}),a=l.slice();if(h)a.unshift(h);")
        .append("for(var i=0;i<a.length;i++)try{typeof a[i]==='function'?a[i].call(o,e):a[i].handleEvent(e);}catch(x){(function(x){T(function(){throw x;},0);})(x);}};")
        .append("window[n]=o;}");
    for (Map.Entry<String, Listener> e : listeners.entrySet()) {
      b.append("if(").append(allowed(e.getValue().rules)).append(")make(").append(JSONObject.quote(e.getKey())).append(");");
    }
    // The name of the function for replies is not for pages that have no object, nor for frames, which get none.
    return b.append("for(var any in all)if(M){D(window,'").append(hook).append("',{value:function(k,doc,n,d){if(k===K&&doc===DOC&&all[n])all[n](d);}});break;}})();").toString();
  }

  /** {@link #allows} as the page's script has it, for its origin O. */
  private static String allowed(List<String> rules) {
    StringBuilder b = new StringBuilder("false");
    for (String rule : rules) {
      int any = rule.indexOf("://*.");
      if (rule.equals("*")) b.append("||true");
      else if (any < 0) b.append("||O===").append(JSONObject.quote(rule));
      else b.append("||under(").append(JSONObject.quote(rule.substring(0, any + 3))).append(',').append(JSONObject.quote(rule.substring(any + 4))).append(')');
    }
    return b.toString();
  }

  private static String random(int bytes) {
    byte[] b = new byte[bytes];
    RANDOM.nextBytes(b);
    return java.util.HexFormat.of().formatHex(b);
  }

  static boolean isMessage(String json) {
    return json.startsWith("{\"w\":");
  }

  /**
   * A message from a page, on the bridge thread. The script waits only until it is on its way to the main thread.
   *
   * @param from the origin of the frame as WebKit has it, null where it does not say (Linux): then the script's
   * @param isMain whether that is the main frame, by WebKit too
   */
  String call(String json, String from, boolean isMain) {
    try {
      JSONObject c = new JSONObject(json);
      String name = c.optString("w"), origin = from == null ? c.optString("o") : from.isEmpty() ? "null" : from;
      boolean main = from == null ? c.optBoolean("m") : isMain;
      Listener listener;
      InvocationHandler reply;
      synchronized (this) {
        Load load = loads.get(c.optString("k"));
        listener = load == null ? null : load.listeners.get(name);
        // Removed, or another in its place: the page still has the object, and nobody hears it.
        if (listener == null || listener != listeners.get(name) || !allows(listener.rules, origin)) return "{}";
        String doc = c.optString("doc"), at = c.optString("l");
        reply = load.replies.computeIfAbsent(doc + ' ' + name, k -> reply(load, doc, at, name, main));
      }
      Uri told = Uri.parse(origin.equals("file://") ? "null" : origin);  // the rules know a file's page as file://, the app is told "null"
      Mac.onMain(() -> {
        if (isThere(name, listener)) view.message(listener.handler, message(c.optString("d")), told, main, reply);
      });
    } catch (JSONException e) {
      // not one of ours
    }
    return "{}";
  }

  /** WebMessageBoundaryInterface. */
  private static InvocationHandler message(String data) {
    return (self, method, args) -> switch (method.getName()) {
      case "getData" -> data;
      case "getPorts" -> new InvocationHandler[0];
      case "getMessagePayload" -> null;
      case "getSupportedFeatures" -> new String[0];
      default -> throw SupportLibGlue.missing(method.getName());
    };
  }

  /** JsReplyProxyBoundaryInterface: for as long as the document that sent the message is there. `at`: its location.origin. */
  private InvocationHandler reply(Load load, String doc, String at, String name, boolean main) {
    Object[] peer = new Object[1];
    return (self, method, args) -> switch (method.getName()) {
      case "getOrCreatePeer" -> {
        synchronized (peer) {
          if (peer[0] == null) peer[0] = ((Callable<?>) args[0]).call();
          yield peer[0];
        }
      }
      case "postMessage" -> {
        if (main) {
          String script = "if(location.origin===" + JSONObject.quote(at) + ")(function(f){if(f)f('" + load.key + "'," + JSONObject.quote(doc) + ","
              + JSONObject.quote(name) + "," + JSONObject.quote((String) args[0]) + ")})(window['" + load.hook + "'])";
          Mac.onMain(() -> {  // from any thread, and the page is the main one's
            if (isThere(load)) view.reply(script);
          });
        } else {
          System.err.println("[apksim] webview: a reply to a frame inside a page does not reach it");
        }
        yield null;
      }
      default -> throw SupportLibGlue.missing(method.getName());
    };
  }

  /** The library's handler finds the method in the app's own copy of the interface, so it is given that one. */
  static void deliver(InvocationHandler handler, Object... args) throws Throwable {
    for (Method m : Class.forName(BOUNDARY, false, handler.getClass().getClassLoader()).getMethods()) {
      if (m.getName().equals("onPostMessage")) {
        handler.invoke(null, m, args);
        return;
      }
    }
    throw SupportLibGlue.missing("onPostMessage");
  }
}

package dev.apksim.webview;

import android.webkit.JavascriptInterface;
import dev.apksim.AnnotatedMethods;
import dev.apksim.AppLoader;
import java.lang.invoke.MethodHandle;
import java.lang.invoke.MethodType;
import java.lang.reflect.Array;
import java.lang.reflect.InvocationTargetException;
import java.lang.reflect.Method;
import java.lang.reflect.Modifier;
import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Map;
import java.util.Set;
import org.json.JSONArray;
import org.json.JSONObject;

/**
 * addJavascriptInterface: the app's objects as the page's scripts see them. Each is a JavaScript object, defined
 * before the page's own scripts run in every frame, with a function per public @JavascriptInterface method. A call
 * must return the Java method's value to the script that made it, and WebKit's message handlers only post: so the
 * function calls {@code prompt()} with a prefix no page uses (Mac.BRIDGE) and the call as JSON, which stops the
 * script until WebKit's UI delegate is answered. The delegate hands the call to the bridge thread (as Android runs
 * interface methods on a thread of their own, never the main one) and is answered with the result; nothing waits
 * for it but the script.
 */
final class JsBridge {
  private final Map<String, Object> objects = new LinkedHashMap<>();
  /** What the page last asked for has: adding and removing is for the next one, as on a device. */
  private Map<String, Object> loaded = Map.of();
  /** What the page before has, whose scripts run until the next one is there. */
  private Map<String, Object> before = Map.of();
  private int load;

  synchronized void add(String name, Object object) {
    if (object == null) objects.remove(name);
    else objects.put(name, object);
  }

  synchronized void remove(String name) {
    objects.remove(name);
  }

  synchronized void clear() {
    objects.clear();
    loaded = before = Map.of();
  }

  synchronized boolean isEmpty() {
    return objects.isEmpty();
  }

  /** The page last asked for is there: nothing of the one before is kept. */
  synchronized void committed() {
    before = Map.of();
  }

  /** A method a page can call: {@code method}, or where reflection cannot list the class's methods {@code handle}. */
  private record Offered(String name, Class<?>[] types, Class<?> returns, Method method, MethodHandle handle) {
    Object call(Object target, Object[] values) throws Throwable {
      if (method != null) {
        method.setAccessible(true);
        return method.invoke(target, values);
      }
      Object[] all = new Object[values.length + 1];
      all[0] = target;
      System.arraycopy(values, 0, all, 1, values.length);
      try {
        return handle.invokeWithArguments(all);
      } catch (Throwable e) {
        throw new InvocationTargetException(e);
      }
    }
  }

  /** {@code partial}: a class it names was not on the app's path, which was {@code path}. */
  private record Listing(List<Offered> methods, boolean partial, Object path) {}

  /** By class: a listing that fails does so again each time, and a page may call often. */
  private static final ClassValue<Listing> METHODS = new ClassValue<>() {
    @Override protected Listing computeValue(Class<?> c) {
      return methods(c);
    }
  };

  private static List<Offered> methods(Object o) {
    Listing known = METHODS.get(o.getClass());
    if (known.partial && known.path != AppLoader.path()) {  // a dynamic feature has come, and may have the class
      METHODS.remove(o.getClass());
      known = METHODS.get(o.getClass());
    }
    return known.methods;
  }

  private static Listing methods(Class<?> c) {
    Object path = AppLoader.path();
    boolean partial = false;
    List<Offered> out = new ArrayList<>();
    try {
      for (Method m : c.getMethods()) {
        if (Modifier.isPublic(m.getModifiers()) && m.isAnnotationPresent(JavascriptInterface.class)) {
          out.add(new Offered(m.getName(), m.getParameterTypes(), m.getReturnType(), m, null));
        }
      }
    } catch (LinkageError e) {  // some public method, which need not be one of these, names a class the app lacks
      partial = true;
      out.clear();
      for (AnnotatedMethods.Found f : AnnotatedMethods.of(c, "android/webkit/JavascriptInterface")) {
        MethodType type = f.handle().type().dropParameterTypes(0, 1);
        out.add(new Offered(f.name(), type.parameterArray(), type.returnType(), null, f.handle().asFixedArity()));
      }
    }
    return new Listing(out, partial, path);
  }

  /** For a load: the script that defines the objects in its page, or null when there are none. */
  synchronized String script() {
    before = loaded;
    loaded = new LinkedHashMap<>(objects);
    load++;
    if (objects.isEmpty()) return null;
    StringBuilder b = new StringBuilder("(function(){var p=window.prompt,S=JSON.stringify,P=JSON.parse;function call(o,m,a){var r=p.call(window,")
        .append(JSONObject.quote(Mac.BRIDGE)).append("+S({l:").append(load).append(",o:o,m:m,a:Array.prototype.slice.call(a)}));if(!r)return undefined;r=P(r);")
        .append("if(r.e)throw new Error(r.e);return r.v;}");
    for (Map.Entry<String, Object> e : objects.entrySet()) {
      Set<String> names = new LinkedHashSet<>();
      for (Offered m : methods(e.getValue())) names.add(m.name());
      String object = JSONObject.quote(e.getKey());
      b.append("var o={};");
      for (String n : names) {
        String method = JSONObject.quote(n);
        b.append("o[").append(method).append("]=function(){return call(").append(object).append(',').append(method).append(",arguments);};");
      }
      b.append("window[").append(object).append("]=o;");
    }
    return b.append("})();").toString();
  }

  /** A call from a page ({l, o, m, a}), on the bridge thread: the answer for the script, {v: value}, {} or {e: message}. */
  String call(String json) {
    try {
      JSONObject c = new JSONObject(json);
      Object target;
      synchronized (this) {
        target = (c.optInt("l") == load ? loaded : before).get(c.optString("o"));
      }
      if (target == null) return error("Java bridge object is gone");
      JSONArray args = c.optJSONArray("a");
      int n = args == null ? 0 : args.length();
      Offered method = null;
      for (Offered m : methods(target)) {
        if (m.name().equals(c.optString("m")) && m.types().length == n) {
          method = m;
          break;
        }
      }
      if (method == null) return error("Method not found");
      Object[] values = new Object[n];
      for (int i = 0; i < n; i++) values[i] = toJava(args.opt(i), method.types()[i]);
      Object result = method.call(target, values);
      if (method.returns() == void.class) return "{}";
      JSONObject out = new JSONObject();
      out.put("v", toJson(result));
      return out.toString();
    } catch (InvocationTargetException e) {
      // As a device logs it; the script gets an exception.
      System.err.println("[apksim] webview: exception in a @JavascriptInterface method: " + e.getCause());
      return error("Java exception was raised during method invocation");
    } catch (Throwable e) {
      return error("Java bridge method can't be invoked: " + e);
    }
  }

  private static String error(String message) {
    try {
      return new JSONObject().put("e", message).toString();
    } catch (org.json.JSONException e) {
      return "{\"e\":\"error\"}";
    }
  }

  private static Object toJava(Object v, Class<?> type) {
    if (v == JSONObject.NULL) v = null;
    if (type == String.class || type == CharSequence.class) {
      if (v == null) return null;
      if (v instanceof Number num) return number(num);
      return v.toString();
    }
    if (type == boolean.class || type == Boolean.class) return v instanceof Boolean b ? b : type == boolean.class ? Boolean.FALSE : null;
    if (type.isPrimitive() || Number.class.isAssignableFrom(type) || type == Character.class) {
      double d = v instanceof Number num ? num.doubleValue() : v instanceof Boolean b ? (b ? 1 : 0) : 0;
      if (v instanceof String s) {
        try {
          d = Double.parseDouble(s.trim());
        } catch (NumberFormatException e) {
          d = 0;
        }
      }
      if (v == null && !type.isPrimitive()) return null;
      if (type == int.class || type == Integer.class) return (int) d;
      if (type == long.class || type == Long.class) return (long) d;
      if (type == double.class || type == Double.class) return d;
      if (type == float.class || type == Float.class) return (float) d;
      if (type == short.class || type == Short.class) return (short) d;
      if (type == byte.class || type == Byte.class) return (byte) d;
      if (type == char.class || type == Character.class) return v instanceof String s && !s.isEmpty() ? s.charAt(0) : (char) d;
      return d;
    }
    if (type.isArray()) {
      if (!(v instanceof JSONArray a)) return null;
      Object out = Array.newInstance(type.getComponentType(), a.length());
      for (int i = 0; i < a.length(); i++) Array.set(out, i, toJava(a.opt(i), type.getComponentType()));
      return out;
    }
    if (type == Object.class) return v instanceof JSONArray || v instanceof JSONObject ? null : v;
    return null;  // a JavaScript value is never an arbitrary Java object
  }

  /** A whole number as JavaScript prints it: 42, not 42.0. */
  private static String number(Number n) {
    double d = n.doubleValue();
    return d == Math.rint(d) && Math.abs(d) < 1e15 ? Long.toString((long) d) : n.toString();
  }

  private static Object toJson(Object v) throws org.json.JSONException {
    if (v == null) return JSONObject.NULL;
    if (v instanceof String || v instanceof Boolean) return v;
    if (v instanceof Character c) return c.toString();
    if (v instanceof Number n) {
      double d = n.doubleValue();
      return Double.isNaN(d) || Double.isInfinite(d) ? JSONObject.NULL : n;
    }
    if (v.getClass().isArray()) {
      JSONArray a = new JSONArray();
      for (int i = 0, n = Array.getLength(v); i < n; i++) a.put(toJson(Array.get(v, i)));
      return a;
    }
    return JSONObject.NULL;  // other objects do not cross
  }
}

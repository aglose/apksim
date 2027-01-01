package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import dev.apksim.dex.DexFile;
import dev.apksim.net.BrowserJson;
import java.lang.reflect.Modifier;
import java.util.*;

/**
 * Guest {@code WebView.addJavascriptInterface} bridge for ART.
 *
 * <p>Uses the same synchronous {@code prompt(bridgePrefix + JSON)} protocol as Robolectric's {@code JsBridge}
 * so JavaScript calls into guest {@code @JavascriptInterface} methods return values directly while executing
 * on a dedicated guest HandlerThread with its own Looper.
 */
final class ArtJsBridge {
  private static final String JS_IFACE = "Landroid/webkit/JavascriptInterface;";

  private final Vm vm;
  private final Map<String, Obj> objects = new LinkedHashMap<>();
  private Map<String, Obj> loaded = Map.of();
  private int loadSerial;

  ArtJsBridge(Vm vm) {
    this.vm = vm;
  }

  synchronized void add(String name, Obj object) {
    if (name == null) return;
    if (object == null) objects.remove(name);
    else objects.put(name, object);
  }

  synchronized void remove(String name) {
    if (name != null) objects.remove(name);
  }

  synchronized void clear() {
    objects.clear();
    loaded = Map.of();
  }

  synchronized boolean hasObjects() {
    return !objects.isEmpty();
  }

  /** Builds the document-start JS script defining all registered bridge objects, or null if none. */
  synchronized String script(String bridgePrefix, boolean enabled) {
    loaded = enabled ? new LinkedHashMap<>(objects) : Map.of();
    loadSerial++;
    if (loaded.isEmpty()) return null;
    StringBuilder b = new StringBuilder(
        "(function(){var send=window.prompt.bind(window),S=JSON.stringify,P=JSON.parse;"
            + "function call(o,m,a){var arr=[];for(var i=0;i<a.length;i++)arr.push(a[i]);var r=send(")
        .append(BrowserJson.quote(bridgePrefix))
        .append("+S({l:").append(loadSerial).append(",o:o,m:m,a:arr}));"
            + "if(!r)return undefined;r=P(r);if(r.e)throw new Error(r.e);return r.v;}");
    for (Map.Entry<String, Obj> e : loaded.entrySet()) {
      Set<String> names = new LinkedHashSet<>();
      for (DexMethod m : exposedMethods(e.getValue())) names.add(m.key.name);
      String objName = BrowserJson.quote(e.getKey());
      b.append("var o={};");
      for (String methodName : names) {
        String quoted = BrowserJson.quote(methodName);
        b.append("o[").append(quoted).append("]=function(){return call(")
            .append(objName).append(',').append(quoted).append(",arguments);};");
      }
      b.append("window[").append(objName).append("]=o;");
    }
    return b.append("})();").toString();
  }

  /** Invokes the named guest @JavascriptInterface method from the bridge thread and returns JSON. */
  String call(String json) {
    try {
      Map<String, Object> req = BrowserJson.parseObject(json);
      if (req.isEmpty()) return error("Invalid bridge call");
      int reqLoad = req.get("l") instanceof Number n ? n.intValue() : -1;
      String objName = req.get("o") instanceof String s ? s : "";
      String methodName = req.get("m") instanceof String s ? s : "";
      List<?> args = req.get("a") instanceof List<?> l ? l : List.of();
      Obj target;
      synchronized (this) {
        target = reqLoad == loadSerial ? loaded.get(objName) : null;
      }
      if (target == null) return error("Java bridge object is gone");
      DexMethod chosen = null;
      for (DexMethod m : exposedMethods(target)) {
        if (m.key.name.equals(methodName) && m.key.params.length == args.size()) {
          chosen = m;
          break;
        }
      }
      if (chosen == null) return error("Method not found: " + methodName);
      MethodKey key = chosen.key;
      Object[] guestArgs = new Object[args.size()];
      for (int i = 0; i < args.size(); i++) guestArgs[i] = toGuest(args.get(i), key.params[i]);
      // A private method on a superclass may share the name of an inherited interface default.
      Object result = vm.callback(chosen.owner.type, chosen.isStatic() ? null : target, key.name, key.descriptor, guestArgs);
      if (key.ret.equals("V")) return "{}";
      return "{\"v\":" + toJson(result, key.ret) + "}";
    } catch (Vm.Thrown t) {
      System.err.println("[apksim] art webview: exception in @JavascriptInterface: " + t.getMessage());
      return error("Java exception was raised during method invocation");
    } catch (RuntimeException | LinkageError t) {
      return error("Java bridge method cannot be invoked");
    }
  }

  private List<DexMethod> exposedMethods(Obj target) {
    DexClass root = vm.definition(target.type);
    if (root == null) return List.of();
    List<DexMethod> out = new ArrayList<>();
    Set<String> visited = new HashSet<>();
    Deque<String> pending = new ArrayDeque<>();
    // Class methods take precedence over defaults. Look only at annotated DEX entries:
    // resolving the types of unrelated methods can fail on an optional dependency.
    pending.add(root.type);
    while (!pending.isEmpty()) {
      String type = pending.remove();
      if (!visited.add(type)) continue;
      DexClass owner = vm.definition(type);
      if (owner == null) continue;
      if (owner.parent != null && !owner.isInterface) pending.addFirst(owner.parent);
      Collections.addAll(pending, owner.interfaces);
      DexFile f = owner.file;
      int idx = f.classDefIndex(type.substring(1, type.length() - 1));
      int dir = f.i32(f.classDefOffset(idx) + 20);
      if (dir == 0) continue;
      int fields = f.i32(dir + 4), methods = f.i32(dir + 8);
      for (int i = 0; i < methods; i++) {
        int entry = dir + 16 + 8 * (fields + i);
        if (vm.reflection.annotations(f, f.i32(entry + 4), 1, JS_IFACE).isEmpty()) continue;
        DexFile.MethodRef ref = f.method(f.i32(entry));
        MethodKey key = vm.key(ref.name(), ref.descriptor());
        DexMethod m = owner.methods.get(key);
        if (key.intrinsic || key.name.startsWith("<") || m == null || !Modifier.isPublic(m.access) || Modifier.isAbstract(m.access)) continue;
        // An override without the annotation hides it. Static interface methods are never inherited.
        if (owner.isInterface && (m.isStatic() || platformOverrides(root.platformParent, key))) continue;
        DexMethod selected = m.isStatic() ? root.declared(key) : root.select(m, key);
        if (selected != null && selected.owner == owner) out.add(m);
      }
    }
    return out;
  }

  private boolean platformOverrides(String type, MethodKey key) {
    for (; type != null; type = vm.superType(type)) {
      GuestMember member = GuestMember.platform(type, key.name, key.descriptor, false, false);
      if (member != null && Modifier.isPublic(member.accessFlags)) return true;
    }
    return false;
  }

  private Object toGuest(Object v, String desc) {
    return switch (desc) {
      case "Ljava/lang/String;", "Ljava/lang/CharSequence;" -> {
        if (v == null) yield null;
        if (v instanceof Number n) yield formatNumber(n);
        yield v.toString();
      }
      case "Z" -> (v instanceof Boolean b && b) ? 1 : 0;
      case "Ljava/lang/Boolean;" -> v instanceof Boolean b ? b : null;
      case "I" -> (int) toDouble(v);
      case "J" -> (long) toDouble(v);
      case "D" -> Double.doubleToRawLongBits(toDouble(v));
      case "F" -> Float.floatToRawIntBits((float) toDouble(v));
      case "S" -> (int) (short) toDouble(v);
      case "B" -> (int) (byte) toDouble(v);
      case "C" -> v instanceof String s && !s.isEmpty() ? (int) s.charAt(0) : (int) (char) toDouble(v);
      case "Ljava/lang/Integer;" -> v == null ? null : Integer.valueOf((int) toDouble(v));
      case "Ljava/lang/Long;" -> v == null ? null : Long.valueOf((long) toDouble(v));
      case "Ljava/lang/Double;" -> v == null ? null : Double.valueOf(toDouble(v));
      case "Ljava/lang/Float;" -> v == null ? null : Float.valueOf((float) toDouble(v));
      default -> {
        if (desc.startsWith("[")) {
          if (!(v instanceof List<?> list)) yield null;
          Object arr = Interpreter.newArray(vm, desc, list.size());
          String elem = desc.substring(1);
          for (int i = 0; i < list.size(); i++) Interpreter.arrayPut(vm, arr, i, toGuest(list.get(i), elem));
          yield arr;
        }
        yield null;
      }
    };
  }

  private static double toDouble(Object v) {
    if (v instanceof Number n) return n.doubleValue();
    if (v instanceof Boolean b) return b ? 1 : 0;
    if (v instanceof String s) {
      try { return Double.parseDouble(s.trim()); } catch (NumberFormatException ignored) {}
    }
    return 0;
  }

  private static String formatNumber(Number n) {
    double d = n.doubleValue();
    return d == Math.rint(d) && Math.abs(d) < 1e15 ? Long.toString((long) d) : n.toString();
  }

  private static String toJson(Object value, String ret) {
    if (value == null) return "null";
    return switch (ret) {
      case "Z" -> ((Number) value).intValue() != 0 ? "true" : "false";
      case "B", "S", "I", "J" -> Long.toString(((Number) value).longValue());
      case "C" -> BrowserJson.quote(Character.toString((char) ((Number) value).intValue()));
      case "F" -> BrowserJson.stringify(Float.intBitsToFloat(((Number) value).intValue()));
      case "D" -> BrowserJson.stringify(Double.longBitsToDouble(((Number) value).longValue()));
      default -> BrowserJson.stringify(value);
    };
  }

  private static String error(String msg) {
    return "{\"e\":" + BrowserJson.quote(msg == null ? "error" : msg) + "}";
  }
}

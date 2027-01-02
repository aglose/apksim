package dev.apksim;

import java.lang.invoke.MethodHandle;
import java.lang.invoke.MethodHandles;
import java.lang.invoke.MethodType;
import java.util.ArrayList;
import java.util.Collection;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.atomic.AtomicLong;
import org.robolectric.internal.bytecode.InvokeDynamicSupport;

/**
 * The service report ({@code gaps services}): per system service, the calls an app made on its manager and who answered
 * each ("stand-in": a shadow; "framework": the framework's own code, which reaches the service's binder; "native, no
 * stand-in": an unshadowed native, whose body is the default), and how many answers look like a default (null, false,
 * 0, an empty string, collection, map or array). A call answered with a default by a stand-in is what to build next
 * for that app. Off unless asked ({@code gaps services on} or {@code -Dapksim.serviceReport=true}): turning it on
 * rebinds the managers' call sites with a counting handle in front (InvokeDynamicSupport.bindCallSite), turning it off
 * binds them plainly again, so a run that never asks pays nothing. An observer: it passes every argument and answer
 * through unchanged (CallSiteCheck).
 */
public final class ServiceReport {
  private ServiceReport() {}

  private static volatile boolean on = "true".equals(System.getProperty("apksim.serviceReport"));
  /** A class name prefix to watch besides the framework's managers: CallSiteCheck's stand-in manager. */
  private static volatile String extra;

  private static final class Entry {
    final Class<?> owner;
    final String method;
    final String how;
    final AtomicLong calls = new AtomicLong();
    final AtomicLong defaults = new AtomicLong();

    Entry(Class<?> owner, String method, String how) {
      this.owner = owner;
      this.method = method;
      this.how = how;
    }
  }

  private static final Map<String, Entry> ENTRIES = new ConcurrentHashMap<>();

  /** The counting handles, looked up when the report is first used: a launch that never asks does not build them. */
  private static final class Handles {
    static final MethodHandle CALL;
    static final MethodHandle ANSWER;

    static {
      try {
        MethodHandles.Lookup l = MethodHandles.lookup();
        CALL = l.findStatic(ServiceReport.class, "call", MethodType.methodType(void.class, Entry.class));
        ANSWER = l.findStatic(ServiceReport.class, "answer", MethodType.methodType(Object.class, Entry.class, Object.class));
      } catch (ReflectiveOperationException e) {
        throw new AssertionError(e);
      }
    }
  }

  public static boolean isOn() {
    return on;
  }

  /** Watches {@code name} too (a class name, or a prefix): a plain-JVM check has no android.* manager. */
  public static void watch(String name) {
    extra = name;
  }

  /** Turns the report on or off; the call sites of the managers already bound bind again at their next call. */
  public static void setOn(boolean value) {
    if (on == value) return;
    if (value) reset();  // counts start at "on"
    on = value;
    InvokeDynamicSupport.rebindWhere(ServiceReport::managerName);
  }

  /** Whether a class named {@code n} is a system service's manager (the call sites worth counting). */
  public static boolean isManagerName(String n) {
    return managerName(n);
  }

  /** Whether a class named {@code n} is a system service's manager (the call sites worth counting). */
  private static boolean managerName(String n) {
    String x = extra;
    if (x != null && n.startsWith(x)) return true;
    if (!n.startsWith("android.") || n.indexOf('$') >= 0) return false;
    // Not services: the app's own resources and the registry lookup every manager goes through.
    if (n.equals("android.content.res.AssetManager") || n.equals("android.os.ServiceManager")) return false;
    return n.endsWith("Manager") || n.endsWith("ManagerImpl") || n.endsWith("ManagerGlobal")
        || n.equals("android.os.Vibrator") || n.equals("android.os.SystemVibrator");
  }

  /**
   * {@code mh} (the site's target, with {@code how} saying who answers) with a count of each call, and of an answer that
   * looks like a default, around it; mh itself when the report is off or the class is not a manager.
   */
  public static MethodHandle wrap(Class<?> owner, String name, MethodType type, boolean isStatic, String how, MethodHandle mh) {
    if (!on || !managerName(owner.getName())) return mh;
    try {
      if (name.startsWith("__")) return mh;  // $$robo$ plumbing: __constructor__, __staticInitializer__
      MethodType sig = isStatic ? type : type.dropParameterTypes(0, 1);
      Entry e = ENTRIES.computeIfAbsent(owner.getName() + "." + name + sig.toMethodDescriptorString() + "|" + how,
          k -> new Entry(owner, name + sig.toMethodDescriptorString(), how));
      MethodHandle h = mh.asType(type);
      Class<?> rt = type.returnType();
      if (rt != void.class) {
        h = MethodHandles.filterReturnValue(h, MethodHandles.insertArguments(Handles.ANSWER, 0, e).asType(MethodType.methodType(rt, rt)));
      }
      return MethodHandles.foldArguments(h, MethodHandles.insertArguments(Handles.CALL, 0, e));
    } catch (RuntimeException e) {
      return mh;
    }
  }

  @SuppressWarnings("unused")
  private static void call(Entry e) {
    e.calls.incrementAndGet();
  }

  @SuppressWarnings("unused")
  private static Object answer(Entry e, Object v) {
    try {
      if (isDefault(v)) e.defaults.incrementAndGet();
    } catch (RuntimeException ignored) {
      // an answer whose isEmpty() throws is not judged: the report never changes what the app sees
    }
    return v;
  }

  static boolean isDefault(Object v) {
    if (v == null) return true;
    if (v instanceof Boolean b) return !b;
    if (v instanceof Character c) return c == 0;
    if (v instanceof Number n) return n.doubleValue() == 0;
    if (v instanceof CharSequence s) return s.length() == 0;
    if (v instanceof Collection<?> c) return c.isEmpty();
    if (v instanceof Map<?, ?> m) return m.isEmpty();
    if (v.getClass().isArray()) return java.lang.reflect.Array.getLength(v) == 0;
    return false;
  }

  /** A new launch's counts: the standby's warm-up and the previous test run's calls are not the app's. */
  public static void reset() {
    // Zeroed, not dropped: the bound handles hold their entries.
    for (Entry e : ENTRIES.values()) {
      e.calls.set(0);
      e.defaults.set(0);
    }
  }

  /** {@code gaps services [on|off|all|reset]}; {@code a[0]} is "gaps", {@code a[1]} "services". */
  public static String command(String[] a) {
    String arg = a.length > 2 ? a[2] : "";
    switch (arg) {
      case "on" -> {
        setOn(true);
        return "service report on: calls on the managers count from now (a launch or test clears them)";
      }
      case "off" -> {
        setOn(false);
        return "service report off";
      }
      case "reset" -> {
        reset();
        return on ? "service report cleared" : report(false);
      }
      case "", "all" -> {
        return report(arg.equals("all"));
      }
      default -> {
        return Answers.failed("usage: gaps services [on|off|all|reset]");
      }
    }
  }

  /** Name of the service whose manager is {@code c}, or null (SystemServiceRegistry's table, read when asked for). */
  private static String serviceName(Class<?> c) {
    try {
      Class<?> reg = Class.forName("android.app.SystemServiceRegistry", true, c.getClassLoader());
      java.lang.reflect.Field f = reg.getDeclaredField("SYSTEM_SERVICE_NAMES");
      f.setAccessible(true);
      Map<?, ?> names = (Map<?, ?>) f.get(null);
      Object n = names.get(c);
      if (n != null) return n.toString();
      for (Map.Entry<?, ?> e : names.entrySet()) {
        if (e.getKey() instanceof Class<?> k && k.isAssignableFrom(c)) return e.getValue().toString();
      }
      String lazy = LazySystemServices.serviceNameForHierarchy(c);
      if (lazy != null) return lazy;
    } catch (ReflectiveOperationException | RuntimeException | LinkageError e) {
      // not a framework class, or the registry is not there: the class name stands
    }
    return null;
  }

  /**
   * The report: per service, the methods called with how many calls, how many answers looked like a default and who
   * answered. The short list has only the calls with a default answer (what to build next); {@code all} every call.
   */
  public static String report(boolean all) {
    if (ENTRIES.values().stream().noneMatch(e -> e.calls.get() > 0)) {
      return on ? "services: no calls on a system service's manager yet (counting from when it was turned on)"
          : "service report off (gaps services on, or -Dapksim.serviceReport=true)";
    }
    Map<Class<?>, List<Entry>> byClass = new HashMap<>();
    int methods = 0;
    int withDefault = 0;
    for (Entry e : ENTRIES.values()) {
      if (e.calls.get() == 0) continue;
      methods++;
      if (e.defaults.get() > 0) withDefault++;
      if (all || e.defaults.get() > 0) byClass.computeIfAbsent(e.owner, k -> new ArrayList<>()).add(e);
    }
    StringBuilder sb = new StringBuilder("services: " + methods + " methods called, " + withDefault + " with a default answer");
    if (!on) sb.append(" (report off)");
    List<Map.Entry<Class<?>, List<Entry>>> groups = new ArrayList<>(byClass.entrySet());
    groups.sort((x, y) -> {
      long dx = x.getValue().stream().mapToLong(e -> e.defaults.get()).sum();
      long dy = y.getValue().stream().mapToLong(e -> e.defaults.get()).sum();
      return dx != dy ? Long.compare(dy, dx) : x.getKey().getName().compareTo(y.getKey().getName());
    });
    for (Map.Entry<Class<?>, List<Entry>> g : groups) {
      String service = serviceName(g.getKey());
      sb.append('\n');
      if (service != null) sb.append(service).append(' ');
      sb.append(g.getKey().getName());
      List<Entry> l = g.getValue();
      l.sort((x, y) -> x.defaults.get() != y.defaults.get() ? Long.compare(y.defaults.get(), x.defaults.get())
          : x.calls.get() != y.calls.get() ? Long.compare(y.calls.get(), x.calls.get()) : x.method.compareTo(y.method));
      for (Entry e : l) {
        sb.append("\n  ").append(e.method).append(": x").append(e.calls.get());
        if (e.defaults.get() > 0) sb.append(", ").append(e.defaults.get()).append(" default");
        sb.append(" (").append(e.how).append(')');
      }
    }
    if (!all) sb.append("\n(gaps services all: every method called)");
    return sb.toString();
  }
}

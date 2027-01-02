package dev.apksim;

import java.io.IOException;
import java.lang.invoke.MethodHandle;
import java.lang.invoke.MethodHandles;
import java.lang.invoke.MethodType;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.Properties;
import java.util.concurrent.ConcurrentHashMap;

/**
 * {@code calls=CLASS.METHOD[,CLASS.METHOD]} in a plugin's descriptor: {@code ApksimPlugin.onCall} hears of each call of these framework methods. In the
 * descriptor and not registered, as a launch binds a method's call sites for good the first time they run (InvokeDynamicSupport). Both
 * engines read the line here. On ART GuestPlugins tells the plugins.
 */
public final class PluginCalls {
  private PluginCalls() {}

  /** ApksimPlugin.onCall. --engine art compiles this class without the plugin API. */
  interface Listener {
    void onCall(String className, String method, Object[] args, Throwable at);
  }

  /** Whether any plugin of this launch names a method. Written before the framework runs. */
  public static boolean on;
  /** By class and method ("a.b.C.d"), the ids of the plugins that named it. */
  private static Map<String, List<String>> named;
  /** The plugins as the app or this test has them, by id. */
  private static final Map<String, Listener> live = new ConcurrentHashMap<>();
  /** Calls from before the plugins are there, and whether they are. */
  private static final List<Runnable> early = new ArrayList<>();
  private static volatile boolean ready;
  /** From one test's end to the next one's start: nobody is told of what runs then. */
  private static volatile boolean closed;
  private static volatile Thread installer;
  /** Set while a thread is in an onCall: what a plugin calls there is told to nobody, or it would not end. */
  private static final ThreadLocal<Boolean> telling = new ThreadLocal<>();

  public static List<String> read(Properties descriptor) throws IOException {
    List<String> out = new ArrayList<>();
    for (String item : descriptor.getProperty("calls", "").split(",")) {
      String name = item.strip();
      if (name.isEmpty()) continue;
      if (!name.matches("android(\\.\\w+)*\\.[\\w$]+\\.\\w+")) throw new IOException("calls: not a method of Android's, as in android.os.Build.getSerial: " + name);
      out.add(name);
    }
    return List.copyOf(out);
  }

  static void add(String id, List<String> calls) {
    if (calls.isEmpty()) return;
    if (named == null) named = new HashMap<>();
    for (String call : calls) {
      List<String> ids = named.computeIfAbsent(call, k -> new ArrayList<>());
      if (!ids.contains(id)) ids.add(id);
    }
    on = true;
  }

  /** A test starts, before its Application is made. */
  static void starting() {
    closed = false;
  }

  /** The plugins' onInstall, on this thread, whose own calls are not told. */
  static void installing() {
    installer = Thread.currentThread();
  }

  static void add(String id, Listener plugin) {
    if (on) live.put(id, plugin);
  }

  /** Every plugin is installed. They hear first what the app called before. */
  static void installed() {
    List<Runnable> before;
    synchronized (early) {
      before = List.copyOf(early);
      early.clear();
      installer = null;
      ready = true;
    }
    before.forEach(Runnable::run);
  }

  static void clear() {
    synchronized (early) {
      closed = true;
      ready = false;
      installer = null;
      early.clear();
    }
    live.clear();
  }

  /** MH, what a call site of OWNER's method NAME runs, or that with the plugins told first. */
  public static MethodHandle watched(Class<?> owner, String name, MethodType type, boolean isStatic, MethodHandle mh) {
    List<String> ids = named.get(owner.getName() + "." + name);
    if (ids == null) return mh;
    int from = isStatic ? 0 : 1;
    MethodHandle tell;
    try {
      tell = MethodHandles.lookup().findStatic(PluginCalls.class, "tell",
          MethodType.methodType(void.class, List.class, String.class, String.class, Object[].class));
    } catch (ReflectiveOperationException e) {
      throw new AssertionError(e);
    }
    tell = MethodHandles.insertArguments(tell, 0, ids, owner.getName(), name).asCollector(Object[].class, type.parameterCount() - from);
    if (!isStatic) tell = MethodHandles.dropArguments(tell, 0, type.parameterType(0));
    return MethodHandles.foldArguments(mh.asType(type), tell.asType(type.changeReturnType(void.class)));
  }

  private static void tell(List<String> ids, String className, String method, Object[] args) {
    if (closed || telling.get() != null || Thread.currentThread() == installer) return;
    Throwable at = new Throwable();
    Runnable told = () -> tell(ids, className, method, args, at);
    if (!ready) {
      synchronized (early) {
        if (closed) return;
        if (!ready) {
          early.add(told);
          return;
        }
      }
    }
    told.run();
  }

  private static void tell(List<String> ids, String className, String method, Object[] args, Throwable at) {
    telling.set(true);
    try {
      for (String id : ids) {
        Listener plugin = live.get(id);
        if (plugin == null) continue;
        try {
          plugin.onCall(className, method, args.clone(), at);
        } catch (Exception | Error e) {  // the plugin's failure, not the caller's. Without the message, which may quote an argument.
          System.err.println("[apksim] service plugin " + id + " failed in onCall for " + className + "." + method + ": " + e.getClass().getName());
        }
      }
    } finally {
      telling.remove();
    }
  }
}

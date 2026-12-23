package dev.apksim;

import java.io.BufferedReader;
import java.io.IOException;
import java.io.InputStream;
import java.io.InputStreamReader;
import java.lang.reflect.Constructor;
import java.lang.reflect.Method;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.HashSet;
import java.util.List;
import java.util.Map;
import java.util.Set;

/**
 * Lazy loader for {@code android.app.SystemServiceRegistry} entries extracted at build time by
 * {@link FrameworkFlattener} into {@code META-INF/apksim-system-services.tsv}.
 *
 * <p>Android 17's {@code SystemServiceRegistry.<clinit>} eagerly instantiates ~155 anonymous {@code ServiceFetcher}
 * classes and invokes ~31 {@code *FrameworkInitializer} classes, loading ~450-500 unused framework classes
 * (Telephony, Satellite, HealthConnect, AdServices, WifiP2p/Aware/Scanner, Uwb, Nearby, DeviceLock, Virtualization,
 * etc.) on every launch. With this loader, each service's fetcher or framework initializer runs only on first lookup.
 *
 * <p>Off with {@code -Dapksim.lazySystemServices=false} (A/B).
 */
public final class LazySystemServices {
  private static final String RESOURCE = "META-INF/apksim-system-services.tsv";
  private static final boolean LAZY = !"false".equals(System.getProperty("apksim.lazySystemServices"));

  private record Entry(String serviceName, String className, char kind, String spec, String flagOwner, String flagMethod) {}

  private static volatile boolean tableLoaded;
  /** A service can have several rows, each under its own condition (an if and its else). */
  private static Map<String, List<Entry>> byService;
  private static Map<String, List<Entry>> byClass;
  private static final Set<String> ranInitializers = new HashSet<>();
  private static final Set<String> loadedServices = java.util.concurrent.ConcurrentHashMap.newKeySet();

  /** Fetchers a standby's warm-up made ({@link #forgetLoaded}), registered again at the launch's first lookup. */
  private static final Map<String, Object> warmed = new HashMap<>();

  private static Method registerLazy;
  private static Method setInitializing;
  private static Method getFetcher;

  private LazySystemServices() {}

  private static void ensureTable() {
    if (tableLoaded) return;
    synchronized (LazySystemServices.class) {
      if (tableLoaded) return;
      Map<String, List<Entry>> sMap = new HashMap<>(256);
      Map<String, List<Entry>> cMap = new HashMap<>(256);
      ClassLoader cl = ClassLoader.getSystemClassLoader();
      try (InputStream in = cl.getResourceAsStream(RESOURCE)) {
        if (in != null) {
          try (BufferedReader br = new BufferedReader(new InputStreamReader(in, StandardCharsets.UTF_8))) {
            String line;
            while ((line = br.readLine()) != null) {
              if (line.isEmpty()) continue;
              String[] p = line.split("\t", -1);
              if (p.length < 3) continue;
              char kind = p[0].charAt(0);
              String svc = p[1];
              String cls = p[2];
              String spec = p.length > 3 ? p[3] : "";
              String fOwner = p.length > 4 ? p[4] : "";
              String fMethod = p.length > 5 ? p[5] : "";
              Entry e = new Entry(svc, cls, kind, spec, fOwner, fMethod);
              if (kind != 'A') sMap.computeIfAbsent(svc, k -> new ArrayList<>(1)).add(e);
              cMap.computeIfAbsent(cls, k -> new ArrayList<>(1)).add(e);
            }
          }
        }
      } catch (IOException e) {
        throw new IllegalStateException("cannot read " + RESOURCE, e);
      }
      byService = sMap;
      byClass = cMap;
      try {
        Class<?> reg = Class.forName("android.app.SystemServiceRegistry", false, cl);
        registerLazy = reg.getDeclaredMethod("$$apksim$registerLazy", String.class, Class.class, Object.class);
        setInitializing = reg.getDeclaredMethod("$$apksim$setInitializing", boolean.class);
        getFetcher = reg.getDeclaredMethod("$$apksim$getFetcher", String.class);
      } catch (ReflectiveOperationException e) {
        throw new IllegalStateException("SystemServiceRegistry lazy hooks missing", e);
      }
      tableLoaded = true;
    }
  }

  /** Called at the end of {@code SystemServiceRegistry.__staticInitializer__}. */
  public static void onRegistryInit() {
    if (LAZY) return;
    ensureTable();
    for (String svc : byService.keySet()) {
      loadFetcher(svc);
    }
  }

  private static boolean checkFlag(Entry e) {
    if (e.flagOwner.isEmpty()) return true;
    try {
      Class<?> c = Class.forName(e.flagOwner, true, ClassLoader.getSystemClassLoader());
      boolean not = e.flagMethod.startsWith("!");
      Object r = c.getMethod(not ? e.flagMethod.substring(1) : e.flagMethod).invoke(null);
      return (not ? Boolean.FALSE : Boolean.TRUE).equals(r);
    } catch (Throwable t) {
      return false;
    }
  }

  /** The first of a service's (or class's) rows whose condition holds, or null. */
  private static Entry active(List<Entry> rows) {
    if (rows != null) for (Entry e : rows) if (checkFlag(e)) return e;
    return null;
  }

  /** Lazily instantiates and registers the fetcher (or runs the initializer) for {@code serviceName}. */
  public static Object loadFetcher(String serviceName) {
    if (serviceName == null) return null;
    ensureTable();
    List<Entry> rows = byService.get(serviceName);
    if (rows == null) return null;
    Object result;
    synchronized (LazySystemServices.class) {
      try {
        Object existing = getFetcher.invoke(null, serviceName);
        if (existing != null) return existing;
        Entry e = active(rows);
        if (e == null) return null;
        ClassLoader cl = ClassLoader.getSystemClassLoader();
        Object kept = warmed.remove(serviceName);
        if (kept != null) {
          fetchers().put(serviceName, kept);
          result = kept;
        } else if (e.kind == 'F') {
          Class<?> mgr = Class.forName(e.className, false, cl);
          Class<?> fCls = Class.forName(e.spec, true, cl);
          Constructor<?> ctor = fCls.getDeclaredConstructor();
          ctor.setAccessible(true);
          Object fetcher = ctor.newInstance();
          registerLazy.invoke(null, e.serviceName, mgr, fetcher);
          result = fetcher;
        } else if (e.kind == 'I') {
          if (ranInitializers.add(e.spec)) {
            int hash = e.spec.indexOf('#');
            String initCls = e.spec.substring(0, hash);
            String initMethod = e.spec.substring(hash + 1);
            setInitializing.invoke(null, Boolean.TRUE);
            try {
              Class<?> ic = Class.forName(initCls, true, cl);
              Method m = ic.getDeclaredMethod(initMethod);
              m.setAccessible(true);
              m.invoke(null);
            } finally {
              setInitializing.invoke(null, Boolean.FALSE);
            }
          }
          if ("bluetooth".equals(serviceName)) Bluetooth.ensureInitialized();
          result = getFetcher.invoke(null, serviceName);
        } else {
          return null;
        }
      } catch (RuntimeException ex) {
        throw ex;
      } catch (java.lang.reflect.InvocationTargetException ex) {
        Throwable cause = ex.getCause();
        if (cause instanceof RuntimeException re) throw re;
        if (cause instanceof Error err) throw err;
        throw new RuntimeException("lazy system service init failed for " + serviceName, cause);
      } catch (Throwable t) {
        throw new RuntimeException("lazy system service init failed for " + serviceName, t);
      }
    }
    if (result != null) {
      loadedServices.add(serviceName);
      if ("connectivity".equals(serviceName) || "wifi".equals(serviceName)) {
        HostNetworks.ensureInstalled();
      } else if ("alarm".equals(serviceName) && !TestActivities.testRun()) {
        BackgroundWork.enableAlarms();
      }
    }
    return result;
  }

  /**
   * After a standby's warm-up looked services up: they are not loaded again, so the launch's first lookup runs what
   * follows a load (the host's networks, alarms) and {@link #isLoaded} tells of the app's own lookups. The classes stay.
   */
  static void forgetLoaded() throws ReflectiveOperationException {
    synchronized (LazySystemServices.class) {
      if (!LAZY) return;
      Map<String, Object> fetchers = fetchers();
      for (String s : loadedServices) {
        Object f = fetchers.remove(s);
        if (f != null) warmed.put(s, f);
      }
      loadedServices.clear();
    }
  }

  @SuppressWarnings("unchecked")
  private static Map<String, Object> fetchers() throws ReflectiveOperationException {
    var f = Class.forName("android.app.SystemServiceRegistry", false, ClassLoader.getSystemClassLoader())
        .getDeclaredField("SYSTEM_SERVICE_FETCHERS");
    f.setAccessible(true);
    return (Map<String, Object>) f.get(null);
  }

  /** Whether {@code serviceName} has been resolved by the app (always true when lazy mode is off). */
  static boolean isLoaded(String serviceName) {
    return !LAZY || loadedServices.contains(serviceName);
  }

  /** Returns the service name for {@code serviceClass} without loading any other manager class. */
  public static String serviceNameForClass(Class<?> serviceClass) {
    if (serviceClass == null) return null;
    ensureTable();
    Entry e = active(byClass.get(serviceClass.getName()));
    return e == null ? null : e.serviceName;
  }

  /** Returns the service name for a manager class or any of its superclasses (for {@link ServiceReport}). */
  static String serviceNameForHierarchy(Class<?> c) {
    ensureTable();
    for (Class<?> cur = c; cur != null && cur != Object.class; cur = cur.getSuperclass()) {
      List<Entry> rows = byClass.get(cur.getName());
      if (rows != null) return rows.get(0).serviceName;
    }
    return null;
  }

  /** Returns the simple class name for {@code serviceName} without loading the manager class. */
  public static String classNameForService(String serviceName) {
    if (serviceName == null) return null;
    ensureTable();
    Entry e = active(byService.get(serviceName));
    if (e == null) return null;
    String name = e.className;
    int sep = Math.max(name.lastIndexOf('.'), name.lastIndexOf('$'));
    return sep >= 0 ? name.substring(sep + 1) : name;
  }
}

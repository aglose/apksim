package dev.apksim;

import static org.robolectric.Shadows.shadowOf;

import android.app.ActivityThread;
import android.app.Service;
import android.content.ComponentName;
import android.content.Context;
import android.content.Intent;
import android.content.ServiceConnection;
import android.content.pm.PackageManager;
import android.content.pm.PackageParser;
import android.content.pm.ResolveInfo;
import android.content.pm.ServiceInfo;
import android.os.Binder;
import android.os.Handler;
import android.os.IBinder;
import android.os.Looper;
import java.lang.reflect.Constructor;
import java.lang.reflect.Field;
import java.lang.reflect.Method;
import java.util.ArrayDeque;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.Executor;
import org.robolectric.android.controller.ComponentController;
import org.robolectric.android.controller.ServiceController;
import org.robolectric.util.ReflectionHelpers;

/**
 * In-JVM Service lifecycle and binding across primary and guest packages in shared-JVM desktop mode.
 *
 * <p>Enforces Android explicit-intent, {@code exported}, and {@code ServiceInfo.permission} checks; attaches each
 * service to its own package's {@link android.app.Application}, {@link ClassLoader}, and {@link Context}; returns raw
 * binders for same-package binds and {@link DesktopBinders#proxy} for cross-app binds; and tears down services and
 * connections cleanly when a package crashes or stops.
 */
@SuppressWarnings("deprecation")
final class DesktopServices {
  private static final Handler MAIN = new Handler(Looper.getMainLooper());
  private static final Map<ServiceConnection, Dispatcher> CONNECTIONS = new HashMap<>();
  private static final Map<ComponentName, Record> RECORDS = new HashMap<>();
  private static final Set<ComponentName> ASKED = ConcurrentHashMap.newKeySet();
  private static final Map<ComponentName, Integer> QUEUED = new ConcurrentHashMap<>();
  private static final ArrayDeque<Runnable> CALLS = new ArrayDeque<>();
  private static boolean calling;
  private static int startId;

  private record Resolved(String pkg, ServiceInfo info, ComponentName name) {}

  private static final class Record {
    final ComponentName name;
    final String ownerPkg;
    final Map<Intent.FilterComparison, Binding> bindings = new LinkedHashMap<>();
    ServiceController<? extends Service> controller;
    boolean started;

    Record(ComponentName name, String ownerPkg) {
      this.name = name;
      this.ownerPkg = ownerPkg;
    }
  }

  private static final class Binding {
    final Intent intent;
    final List<Conn> conns = new ArrayList<>();
    boolean received;
    boolean bound;
    boolean unbind;
    boolean rebind;
    IBinder binder;

    Binding(Intent intent) {
      this.intent = intent;
    }
  }

  private static final class Dispatcher {
    final String callerPkg;
    final List<Conn> conns = new ArrayList<>();
    final Map<ComponentName, IBinder> active = new HashMap<>();
    volatile boolean forgotten;

    Dispatcher(String callerPkg) {
      this.callerPkg = callerPkg;
    }
  }

  private static final class Conn {
    final ServiceConnection connection;
    final Dispatcher dispatcher;
    final String callerPkg;
    final Intent intent;
    final boolean autoCreate;
    final Executor executor;
    boolean delivered;
    Binding binding;
    Record record;

    Conn(ServiceConnection connection, Dispatcher dispatcher, String callerPkg, Intent intent, int flags, Executor executor) {
      this.connection = connection;
      this.dispatcher = dispatcher;
      this.callerPkg = callerPkg;
      this.intent = intent;
      this.autoCreate = (flags & Context.BIND_AUTO_CREATE) != 0;
      this.executor = executor;
    }
  }

  private DesktopServices() {}

  // ---------------------------------------------------------------- public/package-private entry points

  static ComponentName startService(Context caller, Intent intent) {
    validateServiceIntent(intent);
    String callerPkg = DesktopIpc.callerPackage(caller);
    Resolved r = resolveService(callerPkg, intent, "start");
    if (r == null) return null;
    Intent copy = prepareIntent(callerPkg, r.pkg, r.name, intent);
    ASKED.add(r.name);
    QUEUED.merge(r.name, 1, Integer::sum);
    inOrder(() -> doStart(r, copy));
    return r.name;
  }

  static boolean stopService(Context caller, Intent intent) {
    validateServiceIntent(intent);
    String callerPkg = DesktopIpc.callerPackage(caller);
    Resolved r = resolveService(callerPkg, intent, "stop");
    if (r == null) return false;
    boolean started = ASKED.remove(r.name);
    inOrder(() -> {
      Record rec = RECORDS.get(r.name);
      if (rec != null && rec.started) {
        rec.started = false;
        settle(rec);
      }
    });
    return started;
  }

  static boolean bindService(Context caller, Intent intent, ServiceConnection conn, int flags, Executor executor) {
    validateServiceIntent(intent);
    if (conn == null) throw new IllegalArgumentException("connection is null");
    String callerPkg = DesktopIpc.callerPackage(caller);
    Resolved r = resolveService(callerPkg, intent, "bind to");
    if (r == null) return false;
    ClassLoader loader = DesktopIpc.loaderOf(r.pkg);
    try {
      Class.forName(r.name.getClassName(), false, loader).asSubclass(Service.class);
    } catch (ReflectiveOperationException | ClassCastException | LinkageError e) {
      return false;
    }
    Intent copy = prepareIntent(callerPkg, r.pkg, r.name, intent);
    Conn c;
    synchronized (CONNECTIONS) {
      Dispatcher d = CONNECTIONS.computeIfAbsent(conn, k -> new Dispatcher(callerPkg));
      c = new Conn(conn, d, callerPkg, copy, flags, executor);
      d.conns.add(c);
    }
    inOrder(() -> attach(c, r));
    return true;
  }

  /** Whether the intent names one of the desktop's apps. Others (Play services, a scripted binder) are answered as in any launch. */
  static boolean handles(Intent intent) {
    if (!DesktopIpc.active) return false;
    if (intent == null) return true;  // refused here
    ComponentName c = intent.getComponent();
    String pkg = c != null ? c.getPackageName() : intent.getPackage();
    return pkg == null || DesktopIpc.hasPackage(pkg);
  }

  /** False when the connection has no binding to one of the desktop's apps. */
  static boolean unbindService(ServiceConnection conn) {
    if (conn == null) return false;
    List<Conn> cs;
    synchronized (CONNECTIONS) {
      Dispatcher d = CONNECTIONS.remove(conn);
      if (d == null) return false;
      d.forgotten = true;
      cs = new ArrayList<>(d.conns);
    }
    inOrder(() -> {
      for (Conn c : cs) {
        if (c.binding == null) continue;
        c.binding.conns.remove(c);
        settle(c.record);
      }
    });
    return true;
  }

  /**
   * Instantiates, attaches, and creates a {@link Service} (or {@link android.app.job.JobService}) using {@code pkg}'s
   * own {@link AppComponentFactory}, {@link ClassLoader}, {@link Context}, and {@link android.app.Application}.
   * Bypasses {@code ServiceController.of} which hardcodes {@code RuntimeEnvironment.getApplication()}.
   */
  @SuppressWarnings({"unchecked", "rawtypes"})
  static ServiceController<? extends Service> createService(String pkg, String className, Intent intent) {
    DesktopIpc.AppEntry entry = DesktopIpc.entry(pkg);
    if (entry == null) {
      throw new IllegalStateException("desktop package not registered: " + pkg);
    }
    try {
      return DesktopIpc.withPackage(pkg, () -> {
        ClassLoader loader = entry.loader;
        Class<? extends Service> cls = Class.forName(className, true, loader).asSubclass(Service.class);
        Intent si = intent != null ? intent : new Intent();
        si.setExtrasClassLoader(loader);
        Service service = entry.factory != null
            ? entry.factory.instantiateService(loader, className, si)
            : cls.getDeclaredConstructor().newInstance();

        Constructor<ServiceController> ctor = ServiceController.class.getDeclaredConstructor(Service.class, Intent.class);
        ctor.setAccessible(true);
        ServiceController<? extends Service> controller = ctor.newInstance(service, si);

        Context base = entry.newContext(service);
        Method attachMethod = Service.class.getDeclaredMethod("attach",
            Context.class, ActivityThread.class, String.class, IBinder.class, android.app.Application.class, Object.class);
        attachMethod.setAccessible(true);
        attachMethod.invoke(service, base, ActivityThread.currentActivityThread(), className, new Binder(), entry.app, null);

        Field attached = ComponentController.class.getDeclaredField("attached");
        attached.setAccessible(true);
        attached.setBoolean(controller, true);

        controller.create();
        return controller;
      });
    } catch (RuntimeException e) {
      throw e;
    } catch (Exception e) {
      throw new IllegalStateException("failed to create desktop service " + pkg + "/" + className + ": " + e, e);
    }
  }

  static void tick() {
    if (!RECORDS.isEmpty()) inOrder(DesktopServices::stoppedThemselves);
  }

  static void teardown(String pkg) {
    if (pkg == null) return;
    Runnable work = () -> {
      // 1. Destroy all services owned by pkg and notify surviving bound callers.
      List<Record> owned = new ArrayList<>();
      for (Record rec : RECORDS.values()) {
        if (pkg.equals(rec.ownerPkg)) owned.add(rec);
      }
      for (Record rec : owned) {
        RECORDS.remove(rec.name);
        ASKED.remove(rec.name);
        QUEUED.remove(rec.name);
        ServiceController<? extends Service> ctrl = rec.controller;
        rec.controller = null;
        rec.started = false;
        if (ctrl != null) {
          try {
            DesktopIpc.withPackage(pkg, () -> { ctrl.destroy(); });
          } catch (Throwable ignored) {
            // Best-effort destroy during crash teardown.
          }
          SystemLimits.destroyed(ctrl.get());
        }
        for (Binding b : rec.bindings.values()) {
          for (Conn c : b.conns) {
            if (!pkg.equals(c.callerPkg)) deliverDeath(c, rec.name);
            c.binding = null;
            c.record = null;
          }
        }
        rec.bindings.clear();
      }
      // 2. Unbind all outgoing connections owned by pkg to surviving services.
      List<Conn> outgoing = new ArrayList<>();
      synchronized (CONNECTIONS) {
        CONNECTIONS.entrySet().removeIf(e -> {
          if (!pkg.equals(e.getValue().callerPkg)) return false;
          e.getValue().forgotten = true;
          outgoing.addAll(e.getValue().conns);
          return true;
        });
      }
      for (Conn c : outgoing) {
        if (c.binding == null) continue;
        c.binding.conns.remove(c);
        Record target = c.record;
        c.binding = null;
        c.record = null;
        if (target != null && RECORDS.containsKey(target.name)) settle(target);
      }
    };
    if (Looper.myLooper() == Looper.getMainLooper()) work.run();
    else MAIN.post(work);
  }

  static void clear() {
    synchronized (CONNECTIONS) {
      for (Dispatcher d : CONNECTIONS.values()) d.forgotten = true;
      CONNECTIONS.clear();
    }
    ASKED.clear();
    QUEUED.clear();
    CALLS.clear();
    calling = false;
    List<Record> all = new ArrayList<>(RECORDS.values());
    RECORDS.clear();
    for (Record rec : all) {
      if (rec.controller != null) {
        try {
          DesktopIpc.withPackage(rec.ownerPkg, () -> { rec.controller.destroy(); });
        } catch (Throwable ignored) {
          // Best-effort cleanup.
        }
        SystemLimits.destroyed(rec.controller.get());
      }
      rec.bindings.clear();
    }
  }

  // ---------------------------------------------------------------- resolution & access control

  private static void validateServiceIntent(Intent intent) {
    if (intent == null) throw new IllegalArgumentException("Service Intent must not be null");
    if (intent.getComponent() == null && intent.getPackage() == null) {
      throw new IllegalArgumentException("Service Intent must be explicit: " + intent);
    }
  }

  private static Resolved resolveService(String callerPkg, Intent intent, String verb) {
    ComponentName comp = intent.getComponent();
    if (comp != null) {
      DesktopIpc.AppEntry entry = DesktopIpc.entry(comp.getPackageName());
      if (entry == null) return null;
      ServiceInfo info = findService(entry, comp.getClassName());
      if (info == null || !info.enabled) return null;
      enforceAccess(callerPkg, entry.pkg, info, verb);
      return new Resolved(entry.pkg, info, new ComponentName(entry.pkg, info.name));
    }
    String targetPkg = intent.getPackage();
    DesktopIpc.AppEntry entry = DesktopIpc.entry(targetPkg);
    if (entry == null) return null;
    boolean sameApp = callerPkg != null && callerPkg.equals(entry.pkg);
    ServiceInfo best = null;
    int bestPriority = Integer.MIN_VALUE;
    ServiceInfo blocked = null;
    if (entry.parsed != null && entry.parsed.services != null) {
      for (PackageParser.Service s : entry.parsed.services) {
        ServiceInfo si = s.info;
        if (!si.enabled) continue;
        for (PackageParser.ServiceIntentInfo filter : s.intents) {
          if (filter.match(entry.app.getContentResolver(), intent, true, "desktop") >= 0) {
            if (!sameApp && !si.exported) {
              if (blocked == null) blocked = si;
            } else if (best == null || filter.getPriority() > bestPriority) {
              bestPriority = filter.getPriority();
              best = si;
            }
          }
        }
      }
    } else if (entry.app != null) {
      ResolveInfo ri = entry.app.getPackageManager().resolveService(intent, 0);
      if (ri != null && ri.serviceInfo != null && entry.pkg.equals(ri.serviceInfo.packageName)) {
        best = ri.serviceInfo;
      }
    }
    if (best == null) {
      if (blocked != null) {
        throw new SecurityException("Not allowed to " + verb + " service " + blocked.packageName + "/" + blocked.name
            + " from " + callerPkg);
      }
      return null;
    }
    enforceAccess(callerPkg, entry.pkg, best, verb);
    return new Resolved(entry.pkg, best, new ComponentName(entry.pkg, best.name));
  }

  private static ServiceInfo findService(DesktopIpc.AppEntry entry, String className) {
    String normalized = className.startsWith(".") ? entry.pkg + className : className;
    if (entry.parsed != null && entry.parsed.services != null) {
      for (PackageParser.Service s : entry.parsed.services) {
        if (normalized.equals(s.info.name)) return s.info;
      }
      return null;
    }
    if (entry.app != null) {
      try {
        return entry.app.getPackageManager().getServiceInfo(new ComponentName(entry.pkg, normalized), 0);
      } catch (PackageManager.NameNotFoundException ignored) {
        return null;
      }
    }
    return null;
  }

  private static void enforceAccess(String callerPkg, String ownerPkg, ServiceInfo info, String verb) {
    if (callerPkg != null && callerPkg.equals(ownerPkg)) return;
    if (!info.exported) {
      throw new SecurityException("Not allowed to " + verb + " service " + ownerPkg + "/" + info.name
          + " from " + callerPkg);
    }
    if (info.permission != null && !DesktopIpc.holdsPermission(callerPkg, info.permission)) {
      throw new SecurityException("Not allowed to " + verb + " service " + ownerPkg + "/" + info.name
          + ": requires permission " + info.permission);
    }
  }

  private static Intent prepareIntent(String callerPkg, String targetPkg, ComponentName name, Intent intent) {
    Intent copy = DesktopBinders.copyIntent(intent, callerPkg, targetPkg);
    copy.setComponent(name);
    if (callerPkg != null && !callerPkg.equals(targetPkg)) {
      DesktopProviders.grantForIntent(callerPkg, targetPkg, copy);
    }
    ClassLoader loader = DesktopIpc.loaderOf(targetPkg);
    if (loader != null) copy.setExtrasClassLoader(loader);
    return copy;
  }

  // ---------------------------------------------------------------- serialized lifecycle engine

  private static void inOrder(Runnable call) {
    MAIN.post(() -> {
      CALLS.add(call);
      if (!calling) runCalls();
    });
  }

  private static void runCalls() {
    calling = true;
    try {
      for (Runnable call; (call = CALLS.poll()) != null; ) call.run();
    } finally {
      calling = false;
      if (!CALLS.isEmpty()) MAIN.post(() -> {
        if (!calling) runCalls();
      });
    }
  }

  private static void doStart(Resolved r, Intent intent) {
    stoppedThemselves();
    QUEUED.computeIfPresent(r.name, (k, n) -> n > 1 ? n - 1 : null);
    try {
      Record rec = RECORDS.computeIfAbsent(r.name, n -> new Record(n, r.pkg));
      if (rec.controller == null) {
        rec.controller = createService(r.pkg, r.name.getClassName(), intent);
      } else {
        ReflectionHelpers.setField(shadowOf(rec.controller.get()), "selfStopped", false);
      }
      rec.started = true;
      settle(rec);
      DesktopIpc.withPackage(r.pkg, () -> { rec.controller.withIntent(intent).startCommand(0, ++startId); });
    } catch (RuntimeException e) {
      System.err.println("[apksim] desktop service " + r.name.flattenToShortString() + " failed to start: " + e);
      if (!RECORDS.containsKey(r.name)) ASKED.remove(r.name);
      throw e;
    }
  }

  private static void stoppedThemselves() {
    for (ComponentName c : List.copyOf(RECORDS.keySet())) {
      Record rec = RECORDS.get(c);
      if (rec == null || rec.controller == null || !rec.started) continue;
      if (!shadowOf(rec.controller.get()).isStoppedBySelf()) continue;
      rec.started = false;
      if (!QUEUED.containsKey(c)) ASKED.remove(c);
      settle(rec);
    }
  }

  private static void attach(Conn c, Resolved r) {
    if (c.dispatcher.forgotten) return;
    Record rec = RECORDS.computeIfAbsent(r.name, n -> new Record(n, r.pkg));
    Binding b = rec.bindings.computeIfAbsent(new Intent.FilterComparison(c.intent), k -> new Binding(c.intent));
    c.record = rec;
    c.binding = b;
    b.conns.add(c);
    settle(rec);
  }

  private static void settle(Record rec) {
    boolean autoCreate = false;
    for (Binding b : rec.bindings.values()) {
      for (Conn c : b.conns) autoCreate |= c.autoCreate;
    }
    if (rec.controller == null) {
      if (!autoCreate) return;
      rec.controller = createService(rec.ownerPkg, rec.name.getClassName(), rec.bindings.values().iterator().next().intent);
    }
    Service s = rec.controller.get();
    for (Binding b : rec.bindings.values()) {
      if (!b.conns.isEmpty() && !b.bound) {
        if (!b.received) {
          DesktopIpc.withPackage(rec.ownerPkg, () -> { b.binder = s.onBind(b.intent); });
          b.received = b.unbind = true;
        } else if (b.rebind) {
          DesktopIpc.withPackage(rec.ownerPkg, () -> s.onRebind(b.intent));
          b.unbind = true;
        }
        b.bound = true;
      }
      if (b.bound) {
        for (Conn c : b.conns) {
          if (c.delivered) continue;
          c.delivered = true;
          IBinder forCaller = b.binder == null ? null : DesktopBinders.proxy(b.binder, rec.ownerPkg, c.callerPkg);
          deliver(c, rec.name, forCaller);
        }
      }
    }
    for (Binding b : rec.bindings.values()) {
      if (b.bound && b.conns.isEmpty()) {
        b.bound = false;
        if (b.unbind) {
          boolean[] rebind = new boolean[1];
          DesktopIpc.withPackage(rec.ownerPkg, () -> { rebind[0] = s.onUnbind(b.intent); });
          b.rebind = rebind[0];
        }
        b.unbind = false;
      }
    }
    if (autoCreate || rec.started) return;
    for (Binding b : rec.bindings.values()) {
      if (b.unbind) DesktopIpc.withPackage(rec.ownerPkg, () -> { s.onUnbind(b.intent); });
    }
    DesktopIpc.withPackage(rec.ownerPkg, () -> { rec.controller.destroy(); });
    SystemLimits.destroyed(rec.controller.get());
    rec.controller = null;
    for (Binding b : rec.bindings.values()) {
      for (Conn c : b.conns) {
        deliverDeath(c, rec.name);
        c.binding = null;
        c.record = null;
      }
    }
    rec.bindings.clear();
    RECORDS.remove(rec.name);
  }

  private static void deliver(Conn c, ComponentName name, IBinder binder) {
    post(c, name, binder, false);
  }

  private static void deliverDeath(Conn c, ComponentName name) {
    post(c, name, null, true);
  }

  private static void post(Conn c, ComponentName name, IBinder binder, boolean dead) {
    Dispatcher d = c.dispatcher;
    Runnable callback = () -> {
      IBinder old;
      synchronized (d) {
        if (d.forgotten) return;
        old = d.active.get(name);
        if (binder != null && old == binder) return;
        if (binder != null) d.active.put(name, binder);
        else d.active.remove(name);
      }
      DesktopIpc.withPackage(c.callerPkg, () -> {
        if (old != null) c.connection.onServiceDisconnected(name);
        if (dead) c.connection.onBindingDied(name);
        else if (binder != null) c.connection.onServiceConnected(name, binder);
        else c.connection.onNullBinding(name);
      });
    };
    if (c.executor != null) c.executor.execute(callback);
    else MAIN.post(callback);
  }
}

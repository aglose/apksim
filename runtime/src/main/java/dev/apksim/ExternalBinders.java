package dev.apksim;

import static org.robolectric.Shadows.shadowOf;

import android.app.Application;
import android.content.ComponentName;
import android.content.Intent;
import android.content.ServiceConnection;
import android.content.pm.ActivityInfo;
import android.content.pm.ComponentInfo;
import android.content.pm.PackageInfo;
import android.content.pm.ProviderInfo;
import android.content.pm.ResolveInfo;
import android.content.pm.ServiceInfo;
import android.os.Handler;
import android.os.IBinder;
import android.os.Looper;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.CopyOnWriteArrayList;
import java.util.concurrent.Executor;
import java.util.function.Function;
import java.util.function.Predicate;
import org.robolectric.shadows.ShadowPackageManager;

/**
 * Lazy external bound-service registry and synthetic package/service discovery seam.
 *
 * <p>Shared by core platform services (such as Wear Health Services and Wear Weather) and opt-in
 * external service integrations (such as GMS Wearable or Fused Location) so unmodified APKs can
 * discover services via {@code PackageManager.resolveService} / {@code queryIntentServices} and
 * bind them via {@code Context.bindService} without pre-instantiating binders at startup.
 *
 * <p>When nothing is registered, {@link #hasEntries()} is {@code false} and every hook site takes
 * a single volatile-boolean fast path with zero allocations.
 */
public final class ExternalBinders {
  private record Entry(
      ComponentName component,
      String permission,
      Predicate<Intent> matcher,
      Function<Intent, IBinder> factory,
      boolean lasting) {}

  private static final class BindingToken {
    List<Runnable> calls;
  }

  /** A bind of a lasting service whose onServiceConnected has not been called yet. */
  private record Undelivered(ComponentName component, Intent intent, Executor executor, ServiceConnection connection) {}

  private static final Object LOCK = new Object();
  private static volatile CopyOnWriteArrayList<Entry> entries;
  private static volatile ConcurrentHashMap<String, PackageInfo> syntheticPackages;
  private static volatile ConcurrentHashMap<ServiceConnection, BindingToken> activeBindings;
  private static volatile boolean hasEntries;
  /** Set for good by the first lasting service: until then binding and unbinding take no lock. */
  private static volatile boolean lastingUsed;
  /** Null until a lasting service is bound. */
  private static volatile CopyOnWriteArrayList<Undelivered> undelivered;
  /** The lasting services {@link #clear} removed, until each is registered again; null when there are none. */
  private static volatile CopyOnWriteArrayList<Entry> away;
  /** Binds for those: the ones {@link #clear} cut off, and any made since. */
  private static volatile CopyOnWriteArrayList<Undelivered> cutOff;

  private ExternalBinders() {}

  private static CopyOnWriteArrayList<Entry> entriesForWrite() {
    CopyOnWriteArrayList<Entry> list = entries;
    if (list == null) {
      synchronized (LOCK) {
        list = entries;
        if (list == null) {
          list = new CopyOnWriteArrayList<>();
          entries = list;
        }
      }
    }
    return list;
  }

  private static ConcurrentHashMap<String, PackageInfo> syntheticPackagesForWrite() {
    ConcurrentHashMap<String, PackageInfo> map = syntheticPackages;
    if (map == null) {
      synchronized (LOCK) {
        map = syntheticPackages;
        if (map == null) {
          map = new ConcurrentHashMap<>();
          syntheticPackages = map;
        }
      }
    }
    return map;
  }

  private static ConcurrentHashMap<ServiceConnection, BindingToken> activeBindingsForWrite() {
    ConcurrentHashMap<ServiceConnection, BindingToken> map = activeBindings;
    if (map == null) {
      synchronized (LOCK) {
        map = activeBindings;
        if (map == null) {
          map = new ConcurrentHashMap<>();
          activeBindings = map;
        }
      }
    }
    return map;
  }

  /** Fast-path guard: {@code false} on ordinary launches and standby JVMs with no external binders. */
  public static boolean hasEntries() {
    return hasEntries;
  }

  /**
   * Registers a lazy external bound service. {@code factory} is invoked only when a matching
   * {@code bindService} call arrives, never during registration or {@code PackageManager} queries.
   *
   * <p>If {@code component} is non-null, matching intents are also visible to
   * {@code PackageManager.resolveService} and {@code queryIntentServices}.
   */
  public static void register(
      ComponentName component, Predicate<Intent> matcher, Function<Intent, IBinder> factory) {
    register(component, matcher, factory, false);
  }

  /**
   * As {@link #register}, for a service whose client the app keeps in a static, as Play services' library does, and so
   * from one test of a run to the next. The reset between tests discards an {@code onServiceConnected} still queued on
   * the main looper, and that client would wait for it in every later test. Here the bind is made again when the service
   * is registered for the next test, and so is one the client makes in between. Needs a {@code component}, by which the
   * service is known again.
   */
  public static void registerLasting(
      ComponentName component, Predicate<Intent> matcher, Function<Intent, IBinder> factory) {
    register(component, matcher, factory, true);
  }

  /** The lasting services of COMPONENTS are not registered for this test, so a bind no longer waits for them. */
  static void notLasting(Set<ComponentName> components) {
    synchronized (LOCK) {
      if (away == null) return;
      away.removeIf(e -> components.contains(e.component));
      cutOff.removeIf(u -> components.contains(u.component));
      if (away.isEmpty()) away = null;
    }
  }

  /** When no entry matched: keeps a bind of a lasting service that is not registered again yet. */
  private static int bindLater(Intent intent, Executor executor, ServiceConnection connection) {
    if (!lastingUsed) return NOT_HANDLED;
    synchronized (LOCK) {
      Entry e = lastingFor(intent, away);
      if (e != null) {
        cutOff.add(new Undelivered(e.component, intent, executor, connection));
        return BOUND;
      }
      if (lastingFor(intent, entries) == null) return NOT_HANDLED;
    }
    return bind(intent, executor, connection);  // registered just now, on another thread
  }

  private static Entry lastingFor(Intent intent, List<Entry> list) {
    if (list != null) for (Entry e : list) if (e.lasting && e.matcher.test(intent)) return e;
    return null;
  }

  private static void register(
      ComponentName component, Predicate<Intent> matcher, Function<Intent, IBinder> factory, boolean lasting) {
    register(component, null, matcher, factory, lasting);
  }

  public static void register(
      ComponentName component,
      String permission,
      Predicate<Intent> matcher,
      Function<Intent, IBinder> factory,
      boolean lasting) {
    if (matcher == null || factory == null) {
      throw new IllegalArgumentException("matcher and factory are required");
    }
    if (lasting && component == null) {
      throw new IllegalArgumentException("a lasting service needs a component");
    }
    if (!lasting) {
      entriesForWrite().add(new Entry(component, permission, matcher, factory, false));
      hasEntries = true;
      return;
    }
    lastingUsed = true;
    List<Undelivered> again = new ArrayList<>();
    synchronized (LOCK) {
      entriesForWrite().add(new Entry(component, permission, matcher, factory, true));
      hasEntries = true;
      if (away == null) return;
      away.removeIf(e -> e.component.equals(component));
      if (away.isEmpty()) away = null;
      for (Undelivered u : cutOff) if (u.component.equals(component)) again.add(u);
    }
    for (Undelivered u : again) {
      try {
        bind(u.intent, u.executor, u.connection);
      } catch (RuntimeException e) {
        System.err.println("[apksim] " + component.flattenToShortString() + " could not be bound again: " + e);
        unbind(u.connection);
      }
      if (!forget(cutOff, u)) unbind(u.connection);
    }
  }

  /**
   * Registers synthetic package, activity, and service visibility on {@code PackageManager}.
   *
   * <p>Multiple callers targeting the same external package (for example {@code com.google.android.gms}
   * or {@code com.android.vending}) are merged safely: signatures and the higher version code are
   * preserved without clobbering activities or services registered by earlier callers, and providers and
   * permissions add up.
   */
  public static void registerPackage(
      Application app,
      PackageInfo info,
      List<ResolveInfo> activities,
      List<ResolveInfo> services) {
    if (app == null) throw new IllegalArgumentException("app is required");
    ShadowPackageManager spm = shadowOf(app.getPackageManager());
    if (info != null && info.packageName != null) {
      for (ComponentInfo[] own : new ComponentInfo[][] {info.activities, info.services, info.receivers, info.providers}) {
        if (own != null) for (ComponentInfo one : own) belongs(one, info);
      }
      for (List<ResolveInfo> own : Arrays.asList(activities, services)) {
        if (own == null) continue;
        for (ResolveInfo ri : own) {
          if (ri == null) continue;
          belongs(ri.activityInfo, info);
          belongs(ri.serviceInfo, info);
        }
      }
      PackageInfo existing = syntheticPackagesForWrite().putIfAbsent(info.packageName, info);
      if (existing == null) {
        spm.installPackage(info);
      } else {
        if ((existing.signatures == null || existing.signatures.length == 0)
            && info.signatures != null && info.signatures.length > 0) {
          existing.signatures = info.signatures;
        }
        if (existing.signingInfo == null && info.signingInfo != null) {
          existing.signingInfo = info.signingInfo;
        }
        if (info.getLongVersionCode() > existing.getLongVersionCode()) {
          existing.setLongVersionCode(info.getLongVersionCode());
          if (info.versionName != null) existing.versionName = info.versionName;
        }
        if (info.providers != null) for (ProviderInfo provider : info.providers) spm.addOrUpdateProvider(provider);
        if (info.requestedPermissions != null) grant(existing, info);
        if (info.activities != null) {
          for (ActivityInfo a : info.activities) spm.addOrUpdateActivity(a);
        }
      }
    }
    if (activities != null) {
      for (ResolveInfo ri : activities) {
        if (ri != null && ri.activityInfo != null) {
          ComponentName cn = new ComponentName(ri.activityInfo.packageName, ri.activityInfo.name);
          spm.addOrUpdateActivity(ri.activityInfo);
          if (ri.filter == null) continue;
          try {
            spm.addIntentFilterForActivity(cn, ri.filter);
          } catch (IllegalArgumentException e) {
            // Named in PackageInfo.activities too: Robolectric then keeps no filters for it, as it does for one added by itself.
            spm.removeActivity(cn);
            spm.addOrUpdateActivity(ri.activityInfo);
            spm.addIntentFilterForActivity(cn, ri.filter);
          }
        }
      }
    }
    if (services != null) {
      for (ResolveInfo ri : services) {
        if (ri != null && ri.serviceInfo != null) {
          ComponentName cn = new ComponentName(ri.serviceInfo.packageName, ri.serviceInfo.name);
          spm.addOrUpdateService(ri.serviceInfo);
          if (ri.filter != null) spm.addIntentFilterForService(cn, ri.filter);
        }
      }
    }
  }

  /** A component that names no package is of the one it came with. */
  private static void belongs(ComponentInfo component, PackageInfo info) {
    if (component != null && component.packageName == null) component.packageName = info.packageName;
  }

  /** Adds to {@code to} the permissions that {@code from} asks for, granted where either says so. */
  private static void grant(PackageInfo to, PackageInfo from) {
    List<String> names = new ArrayList<>(to.requestedPermissions == null ? List.of() : List.of(to.requestedPermissions));
    int[] had = to.requestedPermissionsFlags;
    int[] given = from.requestedPermissionsFlags;
    for (String name : from.requestedPermissions) if (!names.contains(name)) names.add(name);
    int[] flags = new int[names.size()];
    if (had != null) System.arraycopy(had, 0, flags, 0, Math.min(had.length, flags.length));
    for (int i = 0; given != null && i < Math.min(given.length, from.requestedPermissions.length); i++) flags[names.indexOf(from.requestedPermissions[i])] |= given[i];
    to.requestedPermissions = names.toArray(new String[0]);
    to.requestedPermissionsFlags = flags;
  }

  static final int NOT_HANDLED = 0;
  static final int BOUND = 1;
  static final int REFUSED = -1;

  /**
   * Attempts to bind {@code intent} to a registered external Binder.
   *
   * <p>Returns {@link #BOUND} if bound, {@link #REFUSED} if an entry matched but its factory
   * returned {@code null} (so {@code bindService} returns {@code false} without falling through to
   * Robolectric's {@code onServiceConnected(null, null)}), or {@link #NOT_HANDLED} if no entry
   * matched.
   */
  static int bind(Intent intent, Executor executor, ServiceConnection connection) {
    if (intent == null || connection == null) return NOT_HANDLED;
    CopyOnWriteArrayList<Entry> list = hasEntries ? entries : null;
    if (list == null) return bindLater(intent, executor, connection);
    for (Entry e : list) {
      if (!e.matcher.test(intent)) continue;
      if (e.permission != null) {
        Application app = org.robolectric.RuntimeEnvironment.getApplication();
        if (app == null || app.checkPermission(e.permission, android.os.Process.myPid(), android.os.Process.myUid())
            != android.content.pm.PackageManager.PERMISSION_GRANTED) {
          throw new SecurityException("Not allowed to bind to service " + e.component + ": requires " + e.permission);
        }
      }
      IBinder binder = e.factory.apply(intent);
      if (binder == null) return REFUSED;
      ComponentName cn = e.component != null ? e.component : intent.getComponent();
      if (cn == null) {
        String pkg = intent.getPackage() != null ? intent.getPackage() : "android";
        cn = new ComponentName(pkg, pkg + ".ExternalService");
      }
      final ComponentName boundComponent = cn;
      // Reuse the token while connection remains bound so binding A then B on one ServiceConnection
      // delivers both callbacks; unbindService removes the token so a later rebind gets a fresh one.
      final BindingToken bindingToken = activeBindingsForWrite().computeIfAbsent(connection, k -> new BindingToken());
      if (binder instanceof dev.apksim.plugin.internal.EndpointBindings.BoundBinder b && b.release != null) {
        synchronized (bindingToken) {
          if (bindingToken.calls == null) bindingToken.calls = new ArrayList<>(1);
          bindingToken.calls.add(b.release);
        }
      }
      final Undelivered waiting = e.lasting ? new Undelivered(cn, intent, executor, connection) : null;
      if (waiting != null) {
        boolean cleared;
        synchronized (LOCK) {
          cleared = entries != list;
          if (!cleared) {
            if (undelivered == null) undelivered = new CopyOnWriteArrayList<>();
            undelivered.add(waiting);
          }
        }
        if (cleared) return bindLater(intent, executor, connection);
      }
      Runnable deliver = () -> {
        boolean bound;
        if (waiting == null) {
          bound = isBound(connection, bindingToken);
        } else {
          synchronized (LOCK) {  // either clear() finds it undelivered and keeps it, or it is delivered here
            bound = forget(undelivered, waiting) && isBound(connection, bindingToken);
          }
        }
        if (bound) {
          connection.onServiceConnected(boundComponent, binder);
        }
      };
      if (executor != null) {
        executor.execute(deliver);
      } else {
        new Handler(Looper.getMainLooper()).post(deliver);
      }
      return BOUND;
    }
    return bindLater(intent, executor, connection);
  }

  /** Unbinds {@code connection} if it was bound via {@link #bind}; returns {@code true} if owned here. */
  static boolean unbind(ServiceConnection connection) {
    if (connection == null) return false;
    boolean waited = false;
    if (lastingUsed) {
      synchronized (LOCK) {
        waited = forget(cutOff, connection);
        forget(undelivered, connection);
      }
    }
    if (!hasEntries) return waited;
    ConcurrentHashMap<ServiceConnection, BindingToken> active = activeBindings;
    Object removed = active != null ? active.remove(connection) : null;
    if (removed instanceof BindingToken token) {
      List<Runnable> calls;
      synchronized (token) {
        calls = token.calls == null ? null : List.copyOf(token.calls);
        token.calls = null;
      }
      if (calls != null) {
        for (Runnable call : calls) {
          try { call.run(); }
          catch (Throwable t) { System.err.println("[apksim] external binder onUnbind failed: " + t); }
        }
      }
    }
    return waited | (removed != null);
  }

  private static boolean isBound(ServiceConnection connection, Object bindingToken) {
    ConcurrentHashMap<ServiceConnection, BindingToken> active = activeBindings;
    return active != null && active.get(connection) == bindingToken;
  }

  private static boolean forget(List<Undelivered> list, Undelivered waiting) {
    // By identity: one connection may be bound twice with equal arguments.
    return list != null && list.removeIf(u -> u == waiting);
  }

  private static boolean forget(List<Undelivered> list, ServiceConnection connection) {
    return list != null && list.removeIf(u -> u.connection == connection);
  }

  /** Returns the first matching {@link ResolveInfo} for {@code PackageManager.resolveService}, or {@code null}. */
  public static ResolveInfo resolveService(Intent intent) {
    if (!hasEntries || intent == null) return null;
    CopyOnWriteArrayList<Entry> list = entries;
    if (list == null) return null;
    for (Entry e : list) {
      if (e.component != null && e.matcher.test(intent)) {
        return toResolveInfo(e.component, e.permission);
      }
    }
    return null;
  }

  /** Returns all matching {@link ResolveInfo} entries for {@code PackageManager.queryIntentServices}. */
  public static List<ResolveInfo> queryIntentServices(Intent intent) {
    if (!hasEntries || intent == null) return List.of();
    CopyOnWriteArrayList<Entry> list = entries;
    if (list == null) return List.of();
    List<ResolveInfo> out = null;
    Set<ComponentName> seen = null;
    for (Entry e : list) {
      if (e.component != null && e.matcher.test(intent)) {
        if (out == null) {
          out = new ArrayList<>(2);
          seen = new LinkedHashSet<>();
        }
        if (seen.add(e.component)) {
          out.add(toResolveInfo(e.component, e.permission));
        }
      }
    }
    return out != null ? out : List.of();
  }

  /**
   * Clears all registrations, synthetic package tracking, and active connections (for tests). Binds of lasting services
   * not delivered yet are kept for {@link #registerLasting}, for the next test only.
   */
  public static void clear() {
    synchronized (LOCK) {
      CopyOnWriteArrayList<Entry> lasting = null;
      if (entries != null) {
        for (Entry e : entries) {
          if (!e.lasting) continue;
          if (lasting == null) lasting = new CopyOnWriteArrayList<>();
          lasting.add(e);
        }
      }
      away = lasting;
      cutOff = lasting == null ? null : undelivered != null ? undelivered : new CopyOnWriteArrayList<>();
      undelivered = null;
      if (entries != null) {
        entries.clear();
        entries = null;
      }
      if (syntheticPackages != null) {
        syntheticPackages.clear();
        syntheticPackages = null;
      }
      if (activeBindings != null) {
        activeBindings.clear();
        activeBindings = null;
      }
      hasEntries = false;
    }
  }

  private static ResolveInfo toResolveInfo(ComponentName component, String permission) {
    ResolveInfo ri = new ResolveInfo();
    ServiceInfo si = new ServiceInfo();
    si.packageName = component.getPackageName();
    si.name = component.getClassName();
    si.permission = permission;
    si.exported = true;
    si.enabled = true;
    ConcurrentHashMap<String, PackageInfo> pkgs = syntheticPackages;
    PackageInfo pi = pkgs != null ? pkgs.get(component.getPackageName()) : null;
    if (pi != null && pi.applicationInfo != null) {
      si.applicationInfo = pi.applicationInfo;
    } else {
      android.content.pm.ApplicationInfo ai = new android.content.pm.ApplicationInfo();
      ai.packageName = component.getPackageName();
      ai.enabled = true;
      si.applicationInfo = ai;
    }
    ri.serviceInfo = si;
    return ri;
  }

  /**
   * {@code selftest external-binders}: verifies lazy allocation, lazy registration,
   * {@code PackageManager} service discovery, multi-caller synthetic package merging,
   * {@code Context.bindService}/{@code unbindService}, null-binder failure handling,
   * multi-service binding and per-binding callback isolation across rebind, and clean reset
   * inside a live {@code apksim} instance.
   */
  static String selftest(Application app) {
    try {
      if (hasEntries()) return Answers.failed("fail: expected hasEntries=false on ordinary launch");
      if (entries != null || syntheticPackages != null || activeBindings != null) {
        return Answers.failed("fail: collections allocated before first registration");
      }

      String pkg = "com.example.extbinders";
      ComponentName svcA = new ComponentName(pkg, pkg + ".ServiceA");
      ComponentName svcB = new ComponentName(pkg, pkg + ".ServiceB");
      ComponentName svcC = new ComponentName(pkg, pkg + ".ServiceC");
      String actA = pkg + ".ACTION_A";
      String actB = pkg + ".ACTION_B";
      String actC = pkg + ".ACTION_C";

      // Caller 1 registers package with signature + v100 and ServiceA
      PackageInfo p1 = new PackageInfo();
      p1.packageName = pkg;
      p1.versionName = "1.0";
      p1.setLongVersionCode(100L);
      p1.signatures = new android.content.pm.Signature[] {new android.content.pm.Signature("01020304")};
      android.content.pm.ApplicationInfo ai1 = new android.content.pm.ApplicationInfo();
      ai1.packageName = pkg;
      ai1.enabled = true;
      p1.applicationInfo = ai1;
      ResolveInfo riA = toResolveInfo(svcA, null);
      riA.filter = new android.content.IntentFilter(actA);
      registerPackage(app, p1, List.of(), List.of(riA));

      // Caller 2 registers same package with NO signatures + v200 and ServiceB -> must merge, not clobber
      PackageInfo p2 = new PackageInfo();
      p2.packageName = pkg;
      p2.versionName = "2.0";
      p2.setLongVersionCode(200L);
      android.content.pm.ApplicationInfo ai2 = new android.content.pm.ApplicationInfo();
      ai2.packageName = pkg;
      ai2.enabled = true;
      p2.applicationInfo = ai2;
      ResolveInfo riB = toResolveInfo(svcB, null);
      riB.filter = new android.content.IntentFilter(actB);
      registerPackage(app, p2, List.of(), List.of(riB));

      PackageInfo merged = app.getPackageManager().getPackageInfo(pkg, android.content.pm.PackageManager.GET_SIGNATURES);
      if (merged.getLongVersionCode() != 200L) return Answers.failed("fail: merged versionCode=" + merged.getLongVersionCode());
      if (merged.signatures == null || merged.signatures.length == 0) return Answers.failed("fail: merged signatures lost");

      java.util.concurrent.atomic.AtomicInteger factoryCalls = new java.util.concurrent.atomic.AtomicInteger();
      android.os.Binder expectedBinderA = new android.os.Binder();
      android.os.Binder expectedBinderC = new android.os.Binder();
      register(svcA, i -> actA.equals(i.getAction()), i -> {
        factoryCalls.incrementAndGet();
        return expectedBinderA;
      });
      register(svcB, i -> actB.equals(i.getAction()), i -> null);
      register(svcC, i -> actC.equals(i.getAction()), i -> expectedBinderC);

      // PackageManager discovery must find registered services without invoking lazy factories,
      // and ServiceInfo.applicationInfo must be populated even for register()-only services (svcC).
      Intent intentA = new Intent(actA);
      Intent intentB = new Intent(actB);
      Intent intentC = new Intent(actC);
      if (app.getPackageManager().resolveService(intentA, 0) == null) return Answers.failed("fail: resolveService(A) null");
      if (app.getPackageManager().queryIntentServices(intentA, 0).size() != 1) return Answers.failed("fail: queryIntentServices(A) != 1");
      if (app.getPackageManager().resolveService(intentB, 0) == null) return Answers.failed("fail: resolveService(B) null");
      ResolveInfo resolvedC = app.getPackageManager().resolveService(intentC, 0);
      if (resolvedC == null || resolvedC.serviceInfo == null || resolvedC.serviceInfo.applicationInfo == null) {
        return Answers.failed("fail: resolveService(C) missing applicationInfo");
      }
      if (factoryCalls.get() != 0) return Answers.failed("fail: factory called eagerly during discovery");

      // bindService(A) invokes lazy factory once and delivers binder via Executor
      java.util.concurrent.atomic.AtomicReference<IBinder> boundBinder = new java.util.concurrent.atomic.AtomicReference<>();
      java.util.concurrent.atomic.AtomicReference<ComponentName> boundComp = new java.util.concurrent.atomic.AtomicReference<>();
      ServiceConnection connA = new ServiceConnection() {
        @Override public void onServiceConnected(ComponentName name, IBinder service) {
          boundComp.set(name);
          boundBinder.set(service);
        }
        @Override public void onServiceDisconnected(ComponentName name) {}
      };
      boolean okA = app.bindService(intentA, android.content.Context.BIND_AUTO_CREATE, Runnable::run, connA);
      if (!okA) return Answers.failed("fail: bindService(A) returned false");
      if (factoryCalls.get() != 1) return Answers.failed("fail: factoryCalls=" + factoryCalls.get());
      if (boundBinder.get() != expectedBinderA || !svcA.equals(boundComp.get())) return Answers.failed("fail: wrong binder/component");
      app.unbindService(connA);

      // bindService(B) where factory returns null must fail cleanly with false and no callback
      java.util.concurrent.atomic.AtomicBoolean calledB = new java.util.concurrent.atomic.AtomicBoolean();
      ServiceConnection connB = new ServiceConnection() {
        @Override public void onServiceConnected(ComponentName name, IBinder service) { calledB.set(true); }
        @Override public void onServiceDisconnected(ComponentName name) {}
      };
      boolean okB = app.bindService(intentB, android.content.Context.BIND_AUTO_CREATE, Runnable::run, connB);
      if (okB || calledB.get()) return Answers.failed("fail: null-binder bindService should return false without callback");

      // Multi-service bind: bind A then bind C with the same ServiceConnection WITHOUT unbinding; both must deliver.
      List<Runnable> multiQueued = new ArrayList<>();
      List<ComponentName> multiComps = new ArrayList<>();
      ServiceConnection multiConn = new ServiceConnection() {
        @Override public void onServiceConnected(ComponentName name, IBinder service) { multiComps.add(name); }
        @Override public void onServiceDisconnected(ComponentName name) {}
      };
      if (!app.bindService(intentA, android.content.Context.BIND_AUTO_CREATE, multiQueued::add, multiConn)
          || !app.bindService(intentC, android.content.Context.BIND_AUTO_CREATE, multiQueued::add, multiConn)) {
        return Answers.failed("fail: multi-service bind returned false");
      }
      for (Runnable r : multiQueued) r.run();
      if (!List.of(svcA, svcC).equals(multiComps)) return Answers.failed("fail: multi-service delivered " + multiComps);
      app.unbindService(multiConn);

      // Rebind race: bind A -> unbind -> bind C with the same ServiceConnection before draining executor.
      // Both callbacks are queued, then drained; only C may reach the client.
      List<Runnable> queued = new ArrayList<>();
      List<ComponentName> deliveredComps = new ArrayList<>();
      List<IBinder> deliveredBinders = new ArrayList<>();
      ServiceConnection reused = new ServiceConnection() {
        @Override public void onServiceConnected(ComponentName name, IBinder service) {
          deliveredComps.add(name);
          deliveredBinders.add(service);
        }
        @Override public void onServiceDisconnected(ComponentName name) {}
      };
      if (!app.bindService(intentA, android.content.Context.BIND_AUTO_CREATE, queued::add, reused)) {
        return Answers.failed("fail: rebind bindService(A) returned false");
      }
      app.unbindService(reused);
      if (!app.bindService(intentC, android.content.Context.BIND_AUTO_CREATE, queued::add, reused)) {
        return Answers.failed("fail: rebind bindService(C) returned false");
      }
      if (queued.size() != 2) return Answers.failed("fail: expected 2 queued callbacks, got " + queued.size());
      for (Runnable r : queued) r.run();
      if (deliveredComps.size() != 1 || !svcC.equals(deliveredComps.get(0)) || deliveredBinders.get(0) != expectedBinderC) {
        return Answers.failed("fail: rebind delivered " + deliveredComps);
      }
      app.unbindService(reused);

      clear();
      if (hasEntries() || entries != null || syntheticPackages != null || activeBindings != null) {
        return Answers.failed("fail: state not cleared after clear()");
      }
      return "ok external-binders merged=200 lazy=1 bind=ok nullFail=ok multi=ok rebind=ok";
    } catch (Throwable t) {
      clear();
      return Answers.failed("fail: " + t);
    }
  }
}

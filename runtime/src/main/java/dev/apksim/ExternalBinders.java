package dev.apksim;

import static org.robolectric.Shadows.shadowOf;

import android.app.Application;
import android.content.ComponentName;
import android.content.Intent;
import android.content.ServiceConnection;
import android.content.pm.PackageInfo;
import android.content.pm.ResolveInfo;
import android.content.pm.ServiceInfo;
import android.os.Handler;
import android.os.IBinder;
import android.os.Looper;
import java.util.ArrayList;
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
      Predicate<Intent> matcher,
      Function<Intent, IBinder> factory) {}

  private static final List<Entry> ENTRIES = new CopyOnWriteArrayList<>();
  private static final Map<String, PackageInfo> SYNTHETIC_PACKAGES = new ConcurrentHashMap<>();
  private static final Set<ServiceConnection> ACTIVE_CONNECTIONS = ConcurrentHashMap.newKeySet();
  private static volatile boolean hasEntries;

  private ExternalBinders() {}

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
    if (matcher == null || factory == null) {
      throw new IllegalArgumentException("matcher and factory are required");
    }
    ENTRIES.add(new Entry(component, matcher, factory));
    hasEntries = true;
  }

  /**
   * Registers synthetic package, activity, and service visibility on {@code PackageManager}.
   *
   * <p>Multiple callers targeting the same external package (for example {@code com.google.android.gms}
   * or {@code com.android.vending}) are merged safely: signatures and the higher version code are
   * preserved without clobbering activities or services registered by earlier callers.
   */
  public static void registerPackage(
      Application app,
      PackageInfo info,
      List<ResolveInfo> activities,
      List<ResolveInfo> services) {
    if (app == null) throw new IllegalArgumentException("app is required");
    ShadowPackageManager spm = shadowOf(app.getPackageManager());
    if (info != null && info.packageName != null) {
      PackageInfo existing = SYNTHETIC_PACKAGES.putIfAbsent(info.packageName, info);
      if (existing == null) {
        spm.installPackage(info);
      } else {
        if ((existing.signatures == null || existing.signatures.length == 0)
            && info.signatures != null && info.signatures.length > 0) {
          existing.signatures = info.signatures;
        }
        if (info.getLongVersionCode() > existing.getLongVersionCode()) {
          existing.setLongVersionCode(info.getLongVersionCode());
          if (info.versionName != null) existing.versionName = info.versionName;
        }
      }
    }
    if (activities != null) {
      for (ResolveInfo ri : activities) {
        if (ri != null && ri.activityInfo != null) {
          ComponentName cn = new ComponentName(ri.activityInfo.packageName, ri.activityInfo.name);
          spm.addOrUpdateActivity(ri.activityInfo);
          if (ri.filter != null) spm.addIntentFilterForActivity(cn, ri.filter);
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
    if (!hasEntries || intent == null || connection == null) return NOT_HANDLED;
    for (Entry e : ENTRIES) {
      if (!e.matcher.test(intent)) continue;
      IBinder binder = e.factory.apply(intent);
      if (binder == null) return REFUSED;
      ComponentName cn = e.component != null ? e.component : intent.getComponent();
      if (cn == null) {
        String pkg = intent.getPackage() != null ? intent.getPackage() : "android";
        cn = new ComponentName(pkg, pkg + ".ExternalService");
      }
      final ComponentName boundComponent = cn;
      ACTIVE_CONNECTIONS.add(connection);
      Runnable deliver = () -> {
        if (ACTIVE_CONNECTIONS.contains(connection)) {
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
    return NOT_HANDLED;
  }

  /** Unbinds {@code connection} if it was bound via {@link #bind}; returns {@code true} if owned here. */
  static boolean unbind(ServiceConnection connection) {
    if (!hasEntries || connection == null) return false;
    return ACTIVE_CONNECTIONS.remove(connection);
  }

  /** Returns the first matching {@link ResolveInfo} for {@code PackageManager.resolveService}, or {@code null}. */
  public static ResolveInfo resolveService(Intent intent) {
    if (!hasEntries || intent == null) return null;
    for (Entry e : ENTRIES) {
      if (e.component != null && e.matcher.test(intent)) {
        return toResolveInfo(e.component);
      }
    }
    return null;
  }

  /** Returns all matching {@link ResolveInfo} entries for {@code PackageManager.queryIntentServices}. */
  public static List<ResolveInfo> queryIntentServices(Intent intent) {
    if (!hasEntries || intent == null) return List.of();
    List<ResolveInfo> out = null;
    Set<ComponentName> seen = null;
    for (Entry e : ENTRIES) {
      if (e.component != null && e.matcher.test(intent)) {
        if (out == null) {
          out = new ArrayList<>(2);
          seen = new LinkedHashSet<>();
        }
        if (seen.add(e.component)) {
          out.add(toResolveInfo(e.component));
        }
      }
    }
    return out != null ? out : List.of();
  }

  /** Drops active service connections (e.g. between tests) while keeping registered factories. */
  public static void resetConnections() {
    ACTIVE_CONNECTIONS.clear();
  }

  /** Clears all registrations, synthetic package tracking, and active connections (for tests). */
  public static void clear() {
    ENTRIES.clear();
    SYNTHETIC_PACKAGES.clear();
    ACTIVE_CONNECTIONS.clear();
    hasEntries = false;
  }

  private static ResolveInfo toResolveInfo(ComponentName component) {
    ResolveInfo ri = new ResolveInfo();
    ServiceInfo si = new ServiceInfo();
    si.packageName = component.getPackageName();
    si.name = component.getClassName();
    si.exported = true;
    si.enabled = true;
    ri.serviceInfo = si;
    return ri;
  }

  /**
   * {@code selftest external-binders}: verifies lazy registration, {@code PackageManager} service
   * discovery, multi-caller synthetic package merging, {@code Context.bindService}/{@code unbindService},
   * null-binder failure handling, and clean reset inside a live {@code apksim} instance.
   */
  static String selftest(Application app) {
    try {
      if (hasEntries()) return "fail: expected hasEntries=false on ordinary launch";

      String pkg = "com.example.extbinders";
      ComponentName svcA = new ComponentName(pkg, pkg + ".ServiceA");
      ComponentName svcB = new ComponentName(pkg, pkg + ".ServiceB");
      String actA = pkg + ".ACTION_A";
      String actB = pkg + ".ACTION_B";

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
      ResolveInfo riA = toResolveInfo(svcA);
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
      ResolveInfo riB = toResolveInfo(svcB);
      riB.filter = new android.content.IntentFilter(actB);
      registerPackage(app, p2, List.of(), List.of(riB));

      PackageInfo merged = app.getPackageManager().getPackageInfo(pkg, android.content.pm.PackageManager.GET_SIGNATURES);
      if (merged.getLongVersionCode() != 200L) return "fail: merged versionCode=" + merged.getLongVersionCode();
      if (merged.signatures == null || merged.signatures.length == 0) return "fail: merged signatures lost";

      java.util.concurrent.atomic.AtomicInteger factoryCalls = new java.util.concurrent.atomic.AtomicInteger();
      android.os.Binder expectedBinder = new android.os.Binder();
      register(svcA, i -> actA.equals(i.getAction()), i -> {
        factoryCalls.incrementAndGet();
        return expectedBinder;
      });
      register(svcB, i -> actB.equals(i.getAction()), i -> null);

      // PackageManager discovery must find both services without invoking lazy factories
      Intent intentA = new Intent(actA);
      Intent intentB = new Intent(actB);
      if (app.getPackageManager().resolveService(intentA, 0) == null) return "fail: resolveService(A) null";
      if (app.getPackageManager().queryIntentServices(intentA, 0).size() != 1) return "fail: queryIntentServices(A) != 1";
      if (app.getPackageManager().resolveService(intentB, 0) == null) return "fail: resolveService(B) null";
      if (factoryCalls.get() != 0) return "fail: factory called eagerly during discovery";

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
      if (!okA) return "fail: bindService(A) returned false";
      if (factoryCalls.get() != 1) return "fail: factoryCalls=" + factoryCalls.get();
      if (boundBinder.get() != expectedBinder || !svcA.equals(boundComp.get())) return "fail: wrong binder/component";
      app.unbindService(connA);

      // bindService(B) where factory returns null must fail cleanly with false and no callback
      java.util.concurrent.atomic.AtomicBoolean calledB = new java.util.concurrent.atomic.AtomicBoolean();
      ServiceConnection connB = new ServiceConnection() {
        @Override public void onServiceConnected(ComponentName name, IBinder service) { calledB.set(true); }
        @Override public void onServiceDisconnected(ComponentName name) {}
      };
      boolean okB = app.bindService(intentB, android.content.Context.BIND_AUTO_CREATE, Runnable::run, connB);
      if (okB || calledB.get()) return "fail: null-binder bindService should return false without callback";

      clear();
      if (hasEntries()) return "fail: hasEntries still true after clear()";
      return "ok external-binders merged=200 lazy=1 bind=ok nullFail=ok";
    } catch (Throwable t) {
      clear();
      return "fail: " + t;
    }
  }
}

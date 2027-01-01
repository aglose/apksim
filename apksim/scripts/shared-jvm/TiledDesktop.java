package check;

import static check.FixturePair.field;
import static check.FixturePair.method;
import static check.FixturePair.runtime;

import android.app.Activity;
import android.app.ActivityManager;
import android.app.ActivityThread;
import android.app.AppComponentFactory;
import android.app.Application;
import android.app.ContextImpl;
import android.app.LoadedApk;
import android.content.ComponentCallbacks2;
import android.content.ContentResolver;
import android.content.Context;
import android.content.Intent;
import android.content.pm.ActivityInfo;
import android.content.pm.ApplicationInfo;
import android.content.pm.PackageInfo;
import android.content.pm.PackageParser;
import android.content.res.Configuration;
import android.graphics.Rect;
import android.os.Bundle;
import android.os.Process;
import android.view.MotionEvent;
import android.view.View;
import android.view.Window;
import dev.apksim.plugin.ApksimPlugin;
import dev.apksim.plugin.PluginContext;
import java.lang.reflect.InvocationTargetException;
import java.lang.reflect.Method;
import java.lang.reflect.Proxy;
import java.nio.file.Path;
import java.util.ArrayList;
import java.util.Collections;
import java.util.HashSet;
import java.util.IdentityHashMap;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.function.BiConsumer;
import java.util.function.BiFunction;
import java.util.function.BiPredicate;
import java.util.function.Function;
import java.util.function.IntSupplier;

/** One movable window per task slot. Host owns the activity stacks and reports tops keyed by stable slotId. */
@SuppressWarnings("deprecation")
public final class TiledDesktop implements ApksimPlugin, Application.ActivityLifecycleCallbacks, ComponentCallbacks2 {
  private Application app;
  private PackageParser.Package primaryParsed;
  private Path primaryApk;
  private final Map<String, GuestPackage> packages = new LinkedHashMap<>();
  private final Map<String, PackageParser.Package> manifests = new LinkedHashMap<>();
  /** The guests' manifests for {@link #early}, once one is asked for. */
  private Map<String, PackageParser.Package> guests;
  private final Map<Activity, DesktopWindow> frames = new IdentityHashMap<>();
  private final Map<Integer, Rect> bounds = new LinkedHashMap<>();
  private final List<Integer> order = new ArrayList<>();
  private Map<Integer, Activity> tops = Map.of();
  private int staticCount;
  private Method desktopWindowsInOrder;
  private Method desktopTaskId;

  @Override public void onInstall(PluginContext context) {
    app = context.application();
    app.registerActivityLifecycleCallbacks(this);
    app.registerComponentCallbacks(this);
    if (System.getProperty("apksim.peer.0") == null) return;
    try {
      method(runtime("dev.apksim.ServicePlugins"), "beside", BiPredicate.class).invoke(null, (BiPredicate<String, Intent>) this::early);
    } catch (Exception e) {
      throw new IllegalStateException(e);
    }
  }

  /**
   * Whether an app of this desktop has the activity INTENT starts, before the desktop is up: the apps may start one from Application.onCreate or
   * their first activity. Any thread. The primary's PackageManager knows the primary's own.
   */
  private synchronized boolean early(String callerPkg, Intent intent) {
    if (guests == null) {
      guests = new LinkedHashMap<>();
      for (int i = 0; ; i++) {
        String peer = System.getProperty("apksim.peer." + i);
        if (peer == null) break;
        try {
          PackageParser.Package parsed = GuestPackage.parse(Path.of(peer));
          guests.put(parsed.packageName, parsed);
        } catch (Exception ignored) {}  // which start() reports
      }
    }
    String pkg = intent.getComponent() != null ? intent.getComponent().getPackageName() : intent.getPackage();
    if (pkg != null) return guests.containsKey(pkg);
    for (var guest : guests.values()) {
      if (GuestPackage.resolve(guest, app.getContentResolver(), intent, !guest.packageName.equals(callerPkg)) != null) return true;
    }
    return false;
  }

  private void registerPrimary(int baseUid) throws Exception {
    String primaryPkg = app.getPackageName();
    if (primaryParsed == null) {
      primaryApk = Path.of(System.getProperty("apksim.apk"));
      primaryParsed = GuestPackage.parse(primaryApk);
    }
    ApplicationInfo primaryAi = app.getApplicationInfo();
    primaryAi.uid = baseUid;
    GuestPackage.stampApplicationInfo(primaryParsed, primaryAi);
    manifests.put(primaryPkg, primaryParsed);

    Object spm = runtime("org.robolectric.shadow.api.Shadow").getMethod("extract", Object.class)
        .invoke(null, app.getPackageManager());
    Class<?> spmClass = runtime("org.robolectric.shadows.ShadowPackageManager");
    PackageInfo mutable = (PackageInfo) spmClass.getMethod("getInternalMutablePackageInfo", String.class)
        .invoke(spm, primaryPkg);
    if (mutable != null && mutable.applicationInfo != null) mutable.applicationInfo.uid = baseUid;
    spmClass.getMethod("setPackagesForUid", int.class, String[].class)
        .invoke(spm, baseUid, new String[]{primaryPkg});
    spmClass.getMethod("setNameForUid", int.class, String.class)
        .invoke(spm, baseUid, primaryPkg);

    ActivityThread thread = ActivityThread.currentActivityThread();
    LoadedApk primaryLoaded = thread.getPackageInfo(primaryAi, null, Context.CONTEXT_INCLUDE_CODE);
    AppComponentFactory primaryFactory = primaryLoaded != null && primaryLoaded.getAppFactory() != null
        ? primaryLoaded.getAppFactory() : new AppComponentFactory();
    Function<Context, Context> primaryContextFactory = outer -> {
      if (primaryLoaded == null) return app;
      try {
        ContextImpl base = (ContextImpl) method(ContextImpl.class, "createAppContext",
            ActivityThread.class, LoadedApk.class).invoke(null, thread, primaryLoaded);
        if (outer != null) method(ContextImpl.class, "setOuterContext", Context.class).invoke(base, outer);
        return base;
      } catch (Exception e) {
        throw new IllegalStateException("could not create primary context", e);
      }
    };
    Class<?> appClassesType = runtime("dev.apksim.AppClasses");
    Object primaryClasses = method(appClassesType, "active").invoke(null);
    method(runtime("dev.apksim.DesktopIpc"), "register", String.class, Application.class,
        PackageParser.Package.class, AppComponentFactory.class, Function.class, appClassesType,
        int.class, Path.class)
        .invoke(null, primaryPkg, app, primaryParsed, primaryFactory, primaryContextFactory,
            primaryClasses, baseUid, primaryApk);
  }

  private static Throwable unwrap(Throwable e) {
    return e instanceof InvocationTargetException ite && ite.getCause() != null ? ite.getCause() : e;
  }

  private static void logGuestCrash(String pkg, Throwable e) {
    Throwable cause = unwrap(e);
    try {
      method(runtime("dev.apksim.Crashes"), "logForPackage", Thread.class, Throwable.class, String.class)
          .invoke(null, Thread.currentThread(), cause, pkg);
    } catch (Throwable ignored) {
      cause.printStackTrace();
    }
    System.err.println("[apksim] desktop guest startup crashed: " + pkg + " (" + cause + ")");
  }

  private void start(Activity root) {
    if (!root.isResumed() || !bounds.isEmpty()) return;
    String starting = app.getPackageName();
    try {
      Class<?> host = runtime("dev.apksim.Host");
      desktopWindowsInOrder = method(host, "desktopWindowsInOrder", List.class);
      desktopTaskId = method(host, "desktopTaskId", int.class);
      int baseUid = Process.myUid();
      registerPrimary(baseUid);
      if (packages.isEmpty()) {
        if (System.getProperty("apksim.peer.0") == null) {
          throw new IllegalArgumentException("expected at least one --peer");
        }
        var names = new HashSet<String>();
        names.add(app.getPackageName());
        for (int i = 0; ; i++) {
          String peer = System.getProperty("apksim.peer." + i);
          if (peer == null) break;
          if (i >= 5) throw new IllegalArgumentException("maximum six desktop apps");
          starting = peer;
          int guestUid = Process.FIRST_APPLICATION_UID
              + ((baseUid - Process.FIRST_APPLICATION_UID + i + 1) % 10000);
          try {
            GuestPackage pkg = GuestPackage.open(app, Path.of(peer), names, guestUid);
            String name = pkg.app.getPackageName();
            packages.put(name, pkg);
            manifests.put(name, pkg.parsed);
            pkg.app.registerActivityLifecycleCallbacks(this);
          } catch (Throwable e) {
            Throwable cause = unwrap(e);
            if (cause instanceof IllegalArgumentException) throw (IllegalArgumentException) cause;
            logGuestCrash(peer, cause);
          }
        }
      } else {
        for (GuestPackage pkg : packages.values()) {
          pkg.registerPackageInfo(app);
          // Still registered: only the activities restarted. A guest that crashed lost its providers.
          method(runtime("dev.apksim.DesktopProviders"), "reinstallGuestProviders", String.class)
              .invoke(null, pkg.app.getPackageName());
        }
      }
      List<Object> guests = new ArrayList<>();
      List<Integer> guestSlots = new ArrayList<>();
      Method withPkg = method(runtime("dev.apksim.DesktopIpc"), "withPackage", String.class, Runnable.class);
      for (GuestPackage pkg : packages.values()) {
        starting = pkg.app.getPackageName();
        Object[] holder = new Object[1];
        Throwable[] thrown = new Throwable[1];
        try {
          withPkg.invoke(null, starting, (Runnable) () -> {
            try {
              holder[0] = pkg.activity();
            } catch (Throwable t) {
              thrown[0] = t;
            }
          });
          if (thrown[0] != null) throw thrown[0];
          guests.add(holder[0]);
          guestSlots.add(guests.size());
        } catch (Throwable e) {
          logGuestCrash(starting, e);
          try {
            method(runtime("dev.apksim.DesktopIpc"), "teardown", String.class).invoke(null, starting);
          } catch (Throwable ignored) { }
        }
      }
      staticCount = 1 + guests.size();
      bounds.put(0, new Rect());
      for (int slotId : guestSlots) {
        order.add(slotId);
        bounds.put(slotId, new Rect());
      }
      order.add(0);
      method(host, "installDesktop", List.class, BiFunction.class, BiFunction.class, BiConsumer.class,
          IntSupplier.class, Runnable.class).invoke(null, guests,
          (BiFunction<String, Intent, ActivityInfo>) this::resolve,
          (BiFunction<ActivityInfo, Intent, Object>) this::attach,
          (BiConsumer<Map<Integer, Activity>, Integer>) this::show,
          (IntSupplier) this::focused, (Runnable) this::reset);
    } catch (Exception | AssertionError e) {
      throw new IllegalStateException("could not start desktop while attaching " + starting, e);
    }
  }

  private ContentResolver resolverFor(String pkg) {
    GuestPackage guest = packages.get(pkg);
    return guest == null ? app.getContentResolver() : guest.app.getContentResolver();
  }

  private ActivityInfo resolve(String callerPkg, Intent intent) {
    var component = intent.getComponent();
    if (component != null) {
      String targetPkg = component.getPackageName();
      PackageParser.Package parsed = manifests.get(targetPkg);
      if (parsed == null) return null;
      GuestPackage.Match match = GuestPackage.resolve(parsed, resolverFor(targetPkg), intent,
          !targetPkg.equals(callerPkg));
      return match == null ? null : match.info();
    }
    String explicitPkg = intent.getPackage();
    if (explicitPkg != null) {
      PackageParser.Package parsed = manifests.get(explicitPkg);
      if (parsed == null) return null;
      GuestPackage.Match match = GuestPackage.resolve(parsed, resolverFor(explicitPkg), intent,
          !explicitPkg.equals(callerPkg));
      return match == null ? null : match.info();
    }
    GuestPackage.Match best = null;
    boolean bestIsCaller = false;
    for (var entry : manifests.entrySet()) {
      String pkg = entry.getKey();
      boolean isCaller = pkg.equals(callerPkg);
      GuestPackage.Match match = GuestPackage.resolve(entry.getValue(), resolverFor(pkg), intent, !isCaller);
      if (match == null) continue;
      if (best == null || match.priority() > best.priority()
          || (match.priority() == best.priority() && isCaller && !bestIsCaller)) {
        best = match;
        bestIsCaller = isCaller;
      }
    }
    return best == null ? null : best.info();
  }

  private Object attach(ActivityInfo info, Intent intent) {
    try {
      return packages.get(info.packageName).attach(info, intent);
    } catch (Exception e) {
      throw new IllegalStateException("could not attach " + info.name, e);
    }
  }

  private int focused() {
    return order.isEmpty() ? 0 : order.getLast();
  }

  private void show(Map<Integer, Activity> next, Integer raiseSlot) {
    frames.keySet().removeIf(Activity::isDestroyed);
    order.removeIf(slotId -> next.get(slotId) == null);
    bounds.keySet().removeIf(slotId -> !next.containsKey(slotId));
    for (var entry : next.entrySet()) {
      int slotId = entry.getKey();
      Activity a = entry.getValue();
      if (a == null) continue;
      if (!order.contains(slotId)) order.add(slotId);
      Rect rect = bounds.computeIfAbsent(slotId, k -> new Rect());
      if (!frames.containsKey(a)) tile(a, slotId, rect);
      else if (tops.get(slotId) != a) frames.get(a).restore();
    }
    if (raiseSlot != null && raiseSlot >= 0 && next.get(raiseSlot) != null) {
      order.remove(Integer.valueOf(raiseSlot));
      order.add(raiseSlot);
    }
    tops = new LinkedHashMap<>(next);
    reorder();
  }

  private void tileAll() {
    List<Integer> live = new ArrayList<>(order);
    Collections.sort(live);
    int n = live.size();
    for (int idx = 0; idx < n; idx++) {
      Activity a = tops.get(live.get(idx));
      DesktopWindow frame = a == null ? null : frames.get(a);
      if (frame != null) frame.tile(idx, n);
    }
  }

  private String titleFor(Activity a, int slotId, boolean dynamic) {
    CharSequence label = null;
    try {
      ActivityManager.TaskDescription td =
          (ActivityManager.TaskDescription) field(Activity.class, "mTaskDescription", a);
      if (td != null && td.getLabel() != null && !td.getLabel().isBlank()) label = td.getLabel();
    } catch (Exception ignored) { }
    if (label == null) {
      ApplicationInfo info = a.getApplicationInfo();
      label = info.nonLocalizedLabel;
      if (info.labelRes != 0) {
        try {
          label = a.getText(info.labelRes);
        } catch (android.content.res.Resources.NotFoundException ignored) { }
      }
    }
    String title = label == null || label.toString().isBlank() ? a.getPackageName() : label.toString();
    if (dynamic && desktopTaskId != null) {
      try {
        int taskId = (int) desktopTaskId.invoke(null, slotId);
        if (taskId > 0) title = title + " #" + taskId;
      } catch (ReflectiveOperationException ignored) { }
    }
    return title;
  }

  private void tile(Activity a, int slotId, Rect rect) {
    Window w = a.getWindow();
    boolean dynamic = slotId >= staticCount;
    String title = titleFor(a, slotId, dynamic);
    DesktopWindow frame = new DesktopWindow(w, title, rect, slotId, Math.max(1, staticCount),
        dynamic, dynamic ? slotId - staticCount : 0, this::tileAll);
    frames.put(a, frame);
    Runnable raise = () -> {
      if (focused() == slotId && a.hasWindowFocus()) return;
      order.remove(Integer.valueOf(slotId));
      order.add(slotId);
      reorder();
    };
    Window.Callback original = w.getCallback();
    w.setCallback((Window.Callback) Proxy.newProxyInstance(Window.Callback.class.getClassLoader(),
        new Class<?>[]{Window.Callback.class}, (proxy, m, args) -> {
          if (m.getName().equals("dispatchTouchEvent") && frame.dispatch((MotionEvent) args[0], raise)) return true;
          try {
            return m.invoke(original, args);
          } catch (InvocationTargetException e) {
            throw e.getCause();
          }
        }));
  }

  private void reorder() {
    try {
      desktopWindowsInOrder.invoke(null, List.copyOf(order));
    } catch (ReflectiveOperationException e) {
      throw new IllegalStateException(e);
    }
  }

  private void reset() {
    frames.clear();
    bounds.clear();
    order.clear();
    tops = Map.of();
    staticCount = 0;
  }

  @Override public void onActivityResumed(Activity a) {
    if (bounds.isEmpty() && a.getApplication() == app) a.getWindow().getDecorView().post(() -> start(a));
  }

  @Override public void onActivityPaused(Activity a) {}

  @Override public void onActivityDestroyed(Activity a) {
    frames.remove(a);
  }

  // The driver asks for an invariant check between gestures, outside the timed interval.
  @Override public void onTrimMemory(int level) {
    if (level != TRIM_MEMORY_RUNNING_MODERATE) return;
    if (order.isEmpty()) return;
    Activity focused = tops.get(focused());
    if (focused == null) return;
    boolean hidden = !focused.isResumed();
    for (int slotId : order) {
      Activity a = tops.get(slotId);
      if (a == null) continue;
      View v = a.getWindow().getDecorView();
      if (a.isResumed() == hidden || v.isShown() == hidden || a.hasWindowFocus() != (!hidden && a == focused)) {
        throw new AssertionError("unexpected window state for " + a);
      }
    }
    System.err.println("[tiles] checked " + (hidden ? "hidden" : focused.getPackageName()));
  }

  @Override public void onActivityCreated(Activity a, Bundle b) {}
  @Override public void onActivityStarted(Activity a) {}
  @Override public void onActivityStopped(Activity a) {}
  @Override public void onActivitySaveInstanceState(Activity a, Bundle b) {}
  @Override public void onConfigurationChanged(Configuration c) {}
  @Override public void onLowMemory() {}

  @Override public void close() {
    if (app != null) {
      for (GuestPackage pkg : packages.values()) pkg.app.unregisterActivityLifecycleCallbacks(this);
      app.unregisterActivityLifecycleCallbacks(this);
      app.unregisterComponentCallbacks(this);
    }
  }
}

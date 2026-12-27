package dev.apksim;

import android.app.AppComponentFactory;
import android.app.Application;
import android.content.Context;
import android.content.pm.PackageManager;
import android.content.pm.PackageParser;
import android.content.pm.PermissionInfo;
import android.os.Process;
import java.nio.file.Path;
import java.util.ArrayList;
import java.util.Collection;
import java.util.Collections;
import java.util.HashSet;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.concurrent.ConcurrentHashMap;
import java.util.function.Function;
import org.robolectric.RuntimeEnvironment;

/**
 * Shared-JVM desktop IPC registry: tracks primary and guest packages, their virtual UIDs, ClassLoaders, manifests,
 * and the current logical package executing on each thread.
 *
 * <p>All runtime hooks check {@link #active} first so single-app launches, standbys, and test runs pay a single
 * volatile read.
 */
@SuppressWarnings("deprecation")
public final class DesktopIpc {
  public static volatile boolean active;

  @FunctionalInterface
  public interface ThrowingSupplier<T> {
    T get() throws Exception;
  }

  static final class AppEntry {
    final String pkg;
    final Application app;
    final PackageParser.Package parsed;
    final AppComponentFactory factory;
    final Function<Context, Context> contextFactory;
    final AppClasses classes;
    final int uid;
    final Path apk;
    final ClassLoader loader;
    final Set<String> requestedPermissions;

    AppEntry(String pkg, Application app, PackageParser.Package parsed, AppComponentFactory factory,
        Function<Context, Context> contextFactory, AppClasses classes, int uid, Path apk) {
      this.pkg = pkg;
      this.app = app;
      this.parsed = parsed;
      this.factory = factory;
      this.contextFactory = contextFactory;
      this.classes = classes;
      this.uid = uid;
      this.apk = apk;
      this.loader = app != null ? app.getClassLoader() : null;
      Set<String> perms = new HashSet<>();
      if (parsed != null && parsed.requestedPermissions != null) {
        perms.addAll(parsed.requestedPermissions);
      }
      this.requestedPermissions = Collections.unmodifiableSet(perms);
    }

    int targetSdkVersion() {
      if (app != null && app.getApplicationInfo() != null && app.getApplicationInfo().targetSdkVersion > 0) {
        return app.getApplicationInfo().targetSdkVersion;
      }
      if (parsed != null && parsed.applicationInfo != null && parsed.applicationInfo.targetSdkVersion > 0) {
        return parsed.applicationInfo.targetSdkVersion;
      }
      return 34;
    }

    Context newContext(Context outer) {
      if (contextFactory != null) {
        Context c = contextFactory.apply(outer);
        if (c != null) return c;
      }
      if (app != null) {
        Context base = app.getBaseContext();
        return base != null ? base : app;
      }
      return outer;
    }
  }

  private static final Map<String, AppEntry> APPS = new ConcurrentHashMap<>();
  private static final Map<Integer, String> BY_UID = new ConcurrentHashMap<>();
  private static final Map<ClassLoader, String> BY_LOADER = new ConcurrentHashMap<>();
  private static final ThreadLocal<String> CURRENT_PKG = new ThreadLocal<>();

  private DesktopIpc() {}

  public static void register(String pkg, Application app, PackageParser.Package parsed, AppComponentFactory factory,
      Function<Context, Context> contextFactory, AppClasses classes, int uid, Path apk) {
    AppEntry entry = new AppEntry(pkg, app, parsed, factory, contextFactory, classes, uid, apk);
    APPS.put(pkg, entry);
    if (uid >= 0) BY_UID.put(uid, pkg);
    if (entry.loader != null && entry.loader != ClassLoader.getSystemClassLoader()) {
      BY_LOADER.put(entry.loader, pkg);
    }
    active = true;
    String primary = primaryPackage();
    if (primary != null && pkg.equals(primary)) {
      DesktopProviders.registerPrimaryProviders(entry);
    }
  }

  public static void unregisterAll() {
    String primary = primaryPackage();
    List<String> guests = new ArrayList<>();
    for (String pkg : APPS.keySet()) {
      if (!pkg.equals(primary)) guests.add(pkg);
    }
    DesktopServices.clear();
    DesktopBinders.clear();
    DesktopProviders.clear();
    DesktopBroadcasts.clear();
    for (String g : guests) {
      BackgroundWork.cancelForPackage(g);
      ShadowSimJobScheduler.cancelForPackage(g);
    }
    APPS.clear();
    BY_UID.clear();
    BY_LOADER.clear();
    CURRENT_PKG.remove();
    active = false;
  }

  /**
   * Tears down runtime IPC state for a single crashed/stopped package without removing its {@link AppEntry} so the
   * package can be relaunched cleanly in the same JVM.
   */
  public static void teardown(String pkg) {
    if (pkg == null) return;
    DesktopServices.teardown(pkg);
    DesktopBinders.teardown(pkg);
    DesktopProviders.teardown(pkg);
    DesktopBroadcasts.teardown(pkg);
    BackgroundWork.cancelForPackage(pkg);
    ShadowSimJobScheduler.cancelForPackage(pkg);
  }

  public static String currentPackage() {
    return CURRENT_PKG.get();
  }

  public static <T> T withPackage(String pkg, ThrowingSupplier<T> action) throws Exception {
    String prevPkg = CURRENT_PKG.get();
    Thread thread = Thread.currentThread();
    ClassLoader prevCl = thread.getContextClassLoader();
    if (pkg == null) CURRENT_PKG.remove();
    else CURRENT_PKG.set(pkg);
    ClassLoader cl = pkg != null ? loaderOf(pkg) : null;
    if (cl != null) thread.setContextClassLoader(cl);
    try {
      return action.get();
    } finally {
      if (prevPkg == null) CURRENT_PKG.remove();
      else CURRENT_PKG.set(prevPkg);
      thread.setContextClassLoader(prevCl);
    }
  }

  public static void withPackage(String pkg, Runnable action) {
    String prevPkg = CURRENT_PKG.get();
    Thread thread = Thread.currentThread();
    ClassLoader prevCl = thread.getContextClassLoader();
    if (pkg == null) CURRENT_PKG.remove();
    else CURRENT_PKG.set(pkg);
    ClassLoader cl = pkg != null ? loaderOf(pkg) : null;
    if (cl != null) thread.setContextClassLoader(cl);
    try {
      action.run();
    } finally {
      if (prevPkg == null) CURRENT_PKG.remove();
      else CURRENT_PKG.set(prevPkg);
      thread.setContextClassLoader(prevCl);
    }
  }

  public static int uidOf(String pkg) {
    if (pkg == null) return -1;
    AppEntry e = APPS.get(pkg);
    return e != null ? e.uid : -1;
  }

  public static String packageOfUid(int uid) {
    return BY_UID.get(uid);
  }

  /** The one package with this class, or null: none, or a library (androidx, Kotlin) that several bring says nothing. */
  public static String packageOfClass(String internalName) {
    if (internalName == null) return null;
    String only = null;
    for (AppEntry e : APPS.values()) {
      if (!hasClass(e, internalName)) continue;
      if (only != null) return null;
      only = e.pkg;
    }
    return only;
  }

  /** Whether {@code c} is {@code pkg}'s own copy of a class: by its loader for a guest, by its DEX for the primary. */
  static boolean owns(String pkg, Class<?> c) {
    String byLoader = packageOfLoader(c.getClassLoader());
    if (byLoader != null) return byLoader.equals(pkg);
    AppEntry e = entry(pkg);
    return e != null && pkg.equals(primaryPackage()) && hasClass(e, c.getName().replace('.', '/'));
  }

  private static boolean hasClass(AppEntry e, String internalName) {
    AppClasses classes = e.classes != null ? e.classes : e.pkg.equals(primaryPackage()) ? AppClasses.active() : null;
    return classes != null && classes.hasClass(internalName);
  }

  public static String packageOfLoader(ClassLoader cl) {
    ClassLoader sys = ClassLoader.getSystemClassLoader();
    for (ClassLoader cur = cl; cur != null && cur != sys; cur = cur.getParent()) {
      String pkg = BY_LOADER.get(cur);
      if (pkg != null) return pkg;
    }
    return null;
  }

  public static ClassLoader loaderOf(String pkg) {
    if (pkg == null) return null;
    AppEntry e = APPS.get(pkg);
    return e != null ? e.loader : null;
  }

  public static Application appOf(String pkg) {
    if (pkg == null) return null;
    AppEntry e = APPS.get(pkg);
    return e != null ? e.app : null;
  }

  public static boolean hasPackage(String pkg) {
    return pkg != null && APPS.containsKey(pkg);
  }

  static AppEntry entry(String pkg) {
    return pkg == null ? null : APPS.get(pkg);
  }

  static Collection<AppEntry> entries() {
    return APPS.values();
  }

  static String primaryPackage() {
    Application app = RuntimeEnvironment.getApplication();
    return app != null ? app.getPackageName() : null;
  }

  static String callerPackage(Context caller) {
    if (caller != null) {
      String p = caller.getPackageName();
      if (p != null && !p.isEmpty()) return p;
    }
    String cur = CURRENT_PKG.get();
    if (cur != null) return cur;
    return primaryPackage();
  }

  public static boolean holdsPermission(String pkg, String perm) {
    if (perm == null) return true;
    if (pkg == null) return false;
    AppEntry e = APPS.get(pkg);
    if (e == null) return false;
    Application checkApp = e.app != null ? e.app : RuntimeEnvironment.getApplication();
    if (checkApp != null) {
      if (checkApp.checkPermission(perm, Process.myPid(), e.uid) == PackageManager.PERMISSION_GRANTED) {
        return true;
      }
      // Normal / custom install-time permissions declared in <uses-permission> count as held unless dangerous.
      if (e.requestedPermissions.contains(perm) && !isDangerous(checkApp.getPackageManager(), perm)) {
        return true;
      }
    }
    return false;
  }

  private static boolean isDangerous(PackageManager pm, String perm) {
    if (pm == null) return false;
    try {
      return (pm.getPermissionInfo(perm, 0).getProtection() & PermissionInfo.PROTECTION_DANGEROUS) != 0;
    } catch (PackageManager.NameNotFoundException | RuntimeException e) {
      return false;
    }
  }
}

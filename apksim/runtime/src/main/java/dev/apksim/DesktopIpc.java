package dev.apksim;

import android.app.AppComponentFactory;
import android.app.Application;
import android.content.Context;
import android.content.pm.PackageManager;
import android.content.pm.PackageParser;
import android.content.pm.PermissionInfo;
import android.os.Process;
import dev.apksim.serve.ApkSigners;
import dev.apksim.video.ShadowSimMediaRecorder;
import java.io.IOException;
import java.nio.ByteBuffer;
import java.nio.file.Path;
import java.util.ArrayList;
import java.util.Collection;
import java.util.Collections;
import java.util.HashMap;
import java.util.HashSet;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.concurrent.ConcurrentHashMap;
import java.util.function.Function;
import org.robolectric.RuntimeEnvironment;
import org.robolectric.Shadows;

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
    /** The permissions its manifest declares, with their protection levels. */
    final Map<String, PermissionInfo> declaredPermissions;
    private Set<ByteBuffer> signers;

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
      Map<String, PermissionInfo> declared = new HashMap<>();
      if (parsed != null && parsed.permissions != null) {
        for (PackageParser.Permission p : parsed.permissions) {
          // The framework's own stay as it declares them, whatever an app says.
          if (!InstallState.platformPermissions().permissions.containsKey(p.info.name)) declared.put(p.info.name, p.info);
        }
      }
      this.declaredPermissions = Collections.unmodifiableMap(declared);
    }

    /** The certificates its APK is signed with: none for an unsigned one, which has no signer in common with any other. */
    private synchronized Set<ByteBuffer> signers() {
      if (signers == null) {
        Set<ByteBuffer> found = new HashSet<>();
        try {
          ApkSigners.Certificates c = apk == null ? null : ApkSigners.certificatesOf(apk);
          if (c != null) for (byte[] cert : c.certs()) found.add(ByteBuffer.wrap(cert));
        } catch (IOException e) {
          System.err.println("[apksim] APK signing certificates of " + pkg + ": " + e.getMessage());
        }
        signers = found;
      }
      return signers;
    }

    boolean sameSigner(AppEntry other) {
      return this == other || !signers().isEmpty() && signers().equals(other.signers());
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
    AppEntry before = APPS.put(pkg, entry);
    if (uid >= 0) BY_UID.put(uid, pkg);
    if (entry.loader != null && entry.loader != ClassLoader.getSystemClassLoader()) {
      BY_LOADER.put(entry.loader, pkg);
    }
    active = true;
    String primary = primaryPackage();
    if (primary != null && pkg.equals(primary)) {
      DesktopProviders.registerPrimaryProviders(entry);
    }
    if (before == null) grantDeclaredPermissions(entry);  // not again after `restart`: a runtime one may be granted by now
  }

  /**
   * The permissions that the desktop's apps declare, as installing them all grants them. Each app was installed before
   * its peers were known, when another app's permission counts as granted (InstallState.eligible).
   */
  private static void grantDeclaredPermissions(AppEntry added) {
    Application primary = RuntimeEnvironment.getApplication();
    if (primary == null) return;
    boolean runtime = "grant".equals(System.getProperty("apksim.permissions"));
    for (AppEntry e : APPS.values()) {
      for (String perm : e.requestedPermissions) {
        AppEntry owner = declarer(perm);
        if (owner == null || e != added && owner != added) continue;
        if (atInstall(e, perm, runtime)) Shadows.shadowOf(primary).grantPermissions(Process.myPid(), e.uid, perm);
        else Shadows.shadowOf(primary).denyPermissions(Process.myPid(), e.uid, perm);
      }
    }
  }

  /** The desktop's app that declares [perm], or null. */
  private static AppEntry declarer(String perm) {
    for (AppEntry e : APPS.values()) {
      if (e.declaredPermissions.containsKey(perm)) return e;
    }
    return null;
  }

  /** Whether installing [e] grants it [perm], which it asks for: a signature permission if its declarer has the same signer. */
  private static boolean atInstall(AppEntry e, String perm, boolean runtime) {
    AppEntry owner = declarer(perm);
    if (owner == null) return e.app != null && InstallState.eligible(e.app.getPackageManager(), e.pkg, perm, runtime);
    int protection = owner.declaredPermissions.get(perm).getProtection();
    return InstallState.grantedAt(protection, runtime,
        protection == PermissionInfo.PROTECTION_SIGNATURE && e.sameSigner(owner));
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
    TestActivities.ShadowSimInstrumentation.teardownJsSandbox(pkg);
    DesktopServices.teardown(pkg);
    ShadowSimMediaRecorder.appEnds(pkg);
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

  /** The packages whose DEX has this class: several for a library (androidx, Kotlin) each brings its own copy of. */
  static List<String> packagesOfClass(String internalName) {
    List<String> out = new ArrayList<>();
    for (AppEntry e : APPS.values()) {
      if (hasClass(e, internalName)) out.add(e.pkg);
    }
    return out;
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

  public static String callerPackage(Context caller) {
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
      // An install-time one stays held where the package manager lost the grant. A runtime one is only what was granted.
      if (e.requestedPermissions.contains(perm) && atInstall(e, perm, false)) return true;
    }
    return false;
  }
}

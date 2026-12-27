package check;

import static check.FixturePair.field;
import static check.FixturePair.method;
import static check.FixturePair.runtime;

import android.app.Activity;
import android.app.ActivityThread;
import android.app.AppComponentFactory;
import android.app.AppOpsManager;
import android.app.Application;
import android.app.ContextImpl;
import android.app.Instrumentation;
import android.app.LoadedApk;
import android.content.AttributionSource;
import android.content.ComponentName;
import android.content.ContentResolver;
import android.content.Context;
import android.content.Intent;
import android.content.pm.ActivityInfo;
import android.content.pm.ApplicationInfo;
import android.content.pm.PackageInfo;
import android.content.pm.PackageManager;
import android.content.pm.PackageParser;
import android.content.res.ApkAssets;
import android.content.res.AssetManager;
import android.content.res.CompatibilityInfo;
import android.content.res.Resources;
import android.os.Binder;
import android.os.IBinder;
import android.os.Process;
import java.lang.reflect.Field;
import java.lang.reflect.Method;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.ArrayList;
import java.util.List;
import java.util.Set;
import java.util.function.Function;

/** One trusted package in the running framework. Never replace the process-wide Application,
 * even temporarily: a callback from the other activity can run while this one is being created. */
@SuppressWarnings("deprecation")
final class GuestPackage {
  final Application app;
  final AppComponentFactory factory;
  final PackageParser.Package parsed;
  final Object appClasses;
  final int uid;
  final Path apk;
  private final ActivityThread thread = ActivityThread.currentActivityThread();
  private final LoadedApk loaded;
  private final ActivityInfo info;
  private final boolean registerIpc;

  record Match(ActivityInfo info, int priority) {}

  static PackageParser.Package parse(Path apk) throws Exception {
    return new PackageParser().parsePackage(apk.toFile(), 0);
  }

  static void stampApplicationInfo(PackageParser.Package parsed, ApplicationInfo ai) {
    if (parsed.activities != null) {
      for (var activity : parsed.activities) activity.info.applicationInfo = ai;
    }
    if (parsed.services != null) {
      for (var service : parsed.services) service.info.applicationInfo = ai;
    }
    if (parsed.providers != null) {
      for (var provider : parsed.providers) provider.info.applicationInfo = ai;
    }
    if (parsed.receivers != null) {
      for (var receiver : parsed.receivers) receiver.info.applicationInfo = ai;
    }
  }

  static GuestPackage open(Application app, String guestName) throws Exception {
    Path apk = Path.of((String) method(runtime("dev.apksim.SystemLink"), "apkOf", String.class)
        .invoke(null, guestName));
    PackageParser.Package parsed = parse(apk);
    if (!parsed.packageName.equals(guestName) || guestName.equals(app.getPackageName())) {
      throw new IllegalArgumentException(guestName);
    }
    return new GuestPackage(app, apk, parsed, Process.myUid(), false);
  }

  static GuestPackage open(Application app, Path apk, Set<String> packages, int uid) throws Exception {
    PackageParser.Package parsed = parse(apk);
    if (!packages.add(parsed.packageName)) throw new IllegalArgumentException("duplicate package " + parsed.packageName);
    return new GuestPackage(app, apk, parsed, uid, true);
  }

  private static boolean targetEnabled(PackageParser.Package parsed, ActivityInfo info) {
    if (info.targetActivity == null) return true;
    for (var activity : parsed.activities) {
      if (activity.info.targetActivity == null && info.targetActivity.equals(activity.info.name)) {
        return activity.info.enabled;
      }
    }
    return false;
  }

  // Like AppInfo.mainRank, keep manifest order on ties. A MAIN on a different filter doesn't count.
  private static ActivityInfo launcher(PackageParser.Package parsed) {
    ActivityInfo best = null;
    long rank = Long.MIN_VALUE;
    for (var activity : parsed.activities) {
      if (!activity.info.enabled || !activity.info.exported || !targetEnabled(parsed, activity.info)) continue;
      for (var filter : activity.intents) {
        if (!filter.hasAction(Intent.ACTION_MAIN) || !filter.hasCategory(Intent.CATEGORY_LAUNCHER)) continue;
        long score = 2L * filter.getPriority() + (filter.hasCategory(Intent.CATEGORY_DEFAULT) ? 1 : 0);
        if (score > rank) {
          best = activity.info;
          rank = score;
        }
      }
    }
    if (!parsed.applicationInfo.enabled || best == null) {
      throw new IllegalArgumentException(parsed.packageName + ": no enabled, exported launcher");
    }
    return best;
  }

  private GuestPackage(Application primary, Path apk, PackageParser.Package parsed, int uid, boolean registerIpc)
      throws Exception {
    this.parsed = parsed;
    this.uid = uid;
    this.apk = apk;
    this.registerIpc = registerIpc;
    info = launcher(parsed);
    Class<?> source = runtime("dev.apksim.AppClasses");
    Object dex = method(source, "isolated", Path.class).invoke(null, apk);
    this.appClasses = dex;
    var ctor = runtime("dev.apksim.LiveInstrumentation$Loader").getDeclaredConstructor(source.arrayType());
    ctor.setAccessible(true);
    Object sources = java.lang.reflect.Array.newInstance(source, 1);
    java.lang.reflect.Array.set(sources, 0, dex);
    ClassLoader loader = (ClassLoader) ctor.newInstance(sources);
    ApplicationInfo ai = parsed.applicationInfo;
    factory = ai.appComponentFactory == null ? new AppComponentFactory()
        : loader.loadClass(ai.appComponentFactory).asSubclass(AppComponentFactory.class).getDeclaredConstructor().newInstance();
    app = factory.instantiateApplication(loader, ai.className == null ? Application.class.getName() : ai.className);
    ai.sourceDir = ai.publicSourceDir = apk.toString();
    ai.uid = uid;
    stampApplicationInfo(parsed, ai);
    // Each sample starts fresh, including the guest. The cache root survives between samples.
    Path data = Files.createDirectories(Path.of(System.getProperty("java.io.tmpdir"), "pair", ai.packageName));
    // Match AndroidTestEnvironment: the ordinary data root and the two explicit storage modes are distinct.
    ai.dataDir = data.toString();
    ai.credentialProtectedDataDir = Files.createDirectories(data.resolve("user")).toString();
    ai.deviceProtectedDataDir = Files.createDirectories(data.resolve("device")).toString();

    // ShadowLoadedApk returns the system loader for other packages. Bind it here so even
    // contexts the framework creates from this package (e.g. DecorContext) use the guest DEX.
    loaded = new LoadedApk(thread, ai, CompatibilityInfo.DEFAULT_COMPATIBILITY_INFO, loader, false, true, false) {
      @Override public ClassLoader getClassLoader() { return loader; }
    };
    AssetManager assets = new AssetManager.Builder().addApkAssets(ApkAssets.loadFromPath(ai.sourceDir)).build();
    Resources device = primary.getResources();
    Resources resources = new Resources(assets, device.getDisplayMetrics(), device.getConfiguration());
    set(LoadedApk.class, "mResources", loaded, resources);
    set(LoadedApk.class, "mApplication", loaded, app);
    if (registerIpc) {
      registerPackageInfo(primary);
      grantInstallPermissions(primary);
    }
    method(Application.class, "attach", Context.class).invoke(app, context(app));
    if (registerIpc) {
      registerIpcAndProviders();
      try {
        method(runtime("dev.apksim.DesktopIpc"), "withPackage", String.class, Runnable.class)
            .invoke(null, ai.packageName, (Runnable) app::onCreate);
      } catch (Throwable t) {
        try {
          method(runtime("dev.apksim.DesktopIpc"), "teardown", String.class).invoke(null, ai.packageName);
        } catch (Throwable ignored) { }
        throw t;
      }
    } else {
      app.onCreate();
    }
  }

  void registerPackageInfo(Application primary) throws Exception {
    String name = parsed.packageName;
    boolean registered = true;
    try {
      primary.getPackageManager().getPackageInfo(name, 0);
    } catch (PackageManager.NameNotFoundException e) {
      registered = false;
    }
    if (!registered) {
      PackageInfo pi = new PackageInfo();
      pi.packageName = name;
      pi.applicationInfo = new ApplicationInfo(parsed.applicationInfo);
      if (parsed.requestedPermissions != null && !parsed.requestedPermissions.isEmpty()) {
        pi.requestedPermissions = parsed.requestedPermissions.toArray(new String[0]);
        pi.requestedPermissionsFlags = new int[pi.requestedPermissions.length];
      }
      method(runtime("dev.apksim.ExternalBinders"), "registerPackage", Application.class,
          PackageInfo.class, List.class, List.class).invoke(null, primary, pi, List.of(), List.of());
    }
    Object spm = runtime("org.robolectric.shadow.api.Shadow").getMethod("extract", Object.class)
        .invoke(null, primary.getPackageManager());
    Class<?> spmClass = runtime("org.robolectric.shadows.ShadowPackageManager");
    PackageInfo mutable = (PackageInfo) spmClass.getMethod("getInternalMutablePackageInfo", String.class)
        .invoke(spm, name);
    if (mutable != null) {
      if (mutable.applicationInfo != null) mutable.applicationInfo.uid = uid;
      if (mutable.requestedPermissions == null && parsed.requestedPermissions != null
          && !parsed.requestedPermissions.isEmpty()) {
        mutable.requestedPermissions = parsed.requestedPermissions.toArray(new String[0]);
        mutable.requestedPermissionsFlags = new int[mutable.requestedPermissions.length];
      }
    }
    spmClass.getMethod("setPackagesForUid", int.class, String[].class)
        .invoke(spm, uid, new String[]{name});
    spmClass.getMethod("setNameForUid", int.class, String.class)
        .invoke(spm, uid, name);

    if (!registered) {
      Method addService = spmClass.getMethod("addOrUpdateService", android.content.pm.ServiceInfo.class);
      Method addServiceFilter = spmClass.getMethod("addIntentFilterForService", ComponentName.class,
          android.content.IntentFilter.class);
      if (parsed.services != null) {
        for (var s : parsed.services) {
          addService.invoke(spm, s.info);
          ComponentName cn = new ComponentName(s.info.packageName, s.info.name);
          for (var f : s.intents) addServiceFilter.invoke(spm, cn, f);
        }
      }
      Method addReceiver = spmClass.getMethod("addOrUpdateReceiver", ActivityInfo.class);
      Method addReceiverFilter = spmClass.getMethod("addIntentFilterForReceiver", ComponentName.class,
          android.content.IntentFilter.class);
      if (parsed.receivers != null) {
        for (var r : parsed.receivers) {
          addReceiver.invoke(spm, r.info);
          ComponentName cn = new ComponentName(r.info.packageName, r.info.name);
          for (var f : r.intents) addReceiverFilter.invoke(spm, cn, f);
        }
      }
    }
    if (!registered || (mutable != null && (mutable.providers == null || mutable.providers.length == 0))) {
      Method addProvider = spmClass.getMethod("addOrUpdateProvider", android.content.pm.ProviderInfo.class);
      Method addProviderFilter = spmClass.getMethod("addIntentFilterForProvider", ComponentName.class,
          android.content.IntentFilter.class);
      if (parsed.providers != null) {
        for (var p : parsed.providers) {
          addProvider.invoke(spm, p.info);
          ComponentName cn = new ComponentName(p.info.packageName, p.info.name);
          for (var f : p.intents) addProviderFilter.invoke(spm, cn, f);
        }
      }
    }
  }

  private void grantInstallPermissions(Application primary) throws Exception {
    String pkg = parsed.packageName;
    if (parsed.requestedPermissions != null && !parsed.requestedPermissions.isEmpty()) {
      boolean runtime = "grant".equals(System.getProperty("apksim.permissions"));
      Method eligible = method(runtime("dev.apksim.InstallState"), "eligible",
          PackageManager.class, String.class, String.class, boolean.class);
      PackageManager pm = primary.getPackageManager();
      List<String> granted = new ArrayList<>();
      for (String perm : parsed.requestedPermissions) {
        if ((boolean) eligible.invoke(null, pm, pkg, perm, runtime)) granted.add(perm);
      }
      if (!granted.isEmpty()) {
        Object shadowApp = runtime("org.robolectric.shadow.api.Shadow").getMethod("extract", Object.class)
            .invoke(null, primary);
        runtime("org.robolectric.shadows.ShadowContextWrapper")
            .getMethod("grantPermissions", int.class, int.class, String[].class)
            .invoke(shadowApp, Process.myPid(), uid, granted.toArray(new String[0]));
      }
    }
    AppOpsManager appOps = primary.getSystemService(AppOpsManager.class);
    if (appOps != null) {
      Object shadowOps = runtime("org.robolectric.shadow.api.Shadow").getMethod("extract", Object.class)
          .invoke(null, appOps);
      shadowOps.getClass().getMethod("setMode", String.class, int.class, String.class, int.class)
          .invoke(shadowOps, AppOpsManager.OPSTR_MANAGE_EXTERNAL_STORAGE, uid, pkg, AppOpsManager.MODE_DEFAULT);
    }
  }

  void registerIpcAndProviders() throws Exception {
    Class<?> ipc = runtime("dev.apksim.DesktopIpc");
    Class<?> appClassesType = runtime("dev.apksim.AppClasses");
    method(ipc, "register", String.class, Application.class, PackageParser.Package.class,
        AppComponentFactory.class, Function.class, appClassesType, int.class, Path.class)
        .invoke(null, parsed.packageName, app, parsed, factory,
            (Function<Context, Context>) this::newContext, appClasses, uid, apk);
    method(runtime("dev.apksim.DesktopProviders"), "installGuestProviders", String.class)
        .invoke(null, parsed.packageName);
  }

  private static void set(Class<?> type, String name, Object target, Object value) throws Exception {
    Field f = type.getDeclaredField(name);
    f.setAccessible(true);
    f.set(target, value);
  }

  Context newContext(Context outer) {
    try {
      return context(outer);
    } catch (Exception e) {
      throw new IllegalStateException("could not create context for " + parsed.packageName, e);
    }
  }

  private Context context(Context outer) throws Exception {
    ContextImpl base = (ContextImpl) method(ContextImpl.class, "createAppContext", ActivityThread.class, LoadedApk.class)
        .invoke(null, thread, loaded);
    method(ContextImpl.class, "setOuterContext", Context.class).invoke(base, outer);
    // ContextImpl.<init> overwrites mOpPackageName with ActivityThread.currentPackageName() whenever
    // ai.uid != Process.myUid(). Restore the guest's op package name and AttributionSource.
    String pkg = parsed.packageName;
    set(ContextImpl.class, "mOpPackageName", base, pkg);
    set(ContextImpl.class, "mAttributionSource", base,
        new AttributionSource.Builder(uid).setPackageName(pkg).build());
    return base;
  }

  static Match resolve(PackageParser.Package parsed, ContentResolver resolver, Intent intent, boolean crossApp) {
    if (!parsed.applicationInfo.enabled) return null;
    if (intent.getPackage() != null && !parsed.packageName.equals(intent.getPackage())) return null;
    var component = intent.getComponent();
    if (component != null && !parsed.packageName.equals(component.getPackageName())) return null;
    ActivityInfo best = null;
    int priority = Integer.MIN_VALUE;
    for (var activity : parsed.activities) {
      ActivityInfo ai = activity.info;
      if (!ai.enabled || !targetEnabled(parsed, ai)) continue;
      if (crossApp && !ai.exported) continue;
      if (component != null) {
        if (ai.name.equals(component.getClassName())) return new Match(ai, 0);
        continue;
      }
      for (var filter : activity.intents) {
        if (filter.hasCategory(Intent.CATEGORY_DEFAULT)
            && filter.match(resolver, intent, true, "desktop") >= 0
            && (best == null || filter.getPriority() > priority)) {
          priority = filter.getPriority();
          best = ai;
        }
      }
    }
    return best == null ? null : new Match(best, priority);
  }

  ActivityInfo resolve(Intent intent, boolean crossApp) {
    Match match = resolve(parsed, app.getContentResolver(), intent, crossApp);
    return match == null ? null : match.info();
  }

  ActivityInfo resolve(Intent intent) {
    return resolve(intent, false);
  }

  Object activity() throws Exception {
    Intent intent = new Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_LAUNCHER)
        .setClassName(info.packageName, info.name);
    if (!registerIpc) {
      Object c = attach(info, intent);
      c.getClass().getMethod("setup").invoke(c);
      return c;
    }
    Class<?> appTasks = runtime("dev.apksim.AppTasks");
    int tid = (int) method(appTasks, "nextTaskId").invoke(null);
    Exception[] err = new Exception[1];
    java.util.function.Supplier<Object> make = () -> {
      try {
        Object c = attach(info, intent);
        c.getClass().getMethod("setup").invoke(c);
        return c;
      } catch (Exception e) {
        err[0] = e;
        return null;
      }
    };
    Object c = method(appTasks, "startInTask", int.class, java.util.function.Supplier.class).invoke(null, tid, make);
    if (err[0] != null) throw err[0];
    return c;
  }

  Object attach(ActivityInfo info, Intent intent) throws Exception {
    ClassLoader loader = app.getClassLoader();
    String target = info.targetActivity == null ? info.name : info.targetActivity;
    Class<? extends Activity> screen = loader.loadClass(target).asSubclass(Activity.class);
    if (loader == ClassLoader.getSystemClassLoader() || screen.getClassLoader() != loader) {
      throw new AssertionError("guest resolved through parent");
    }
    intent.setExtrasClassLoader(loader);
    Activity activity = factory.instantiateActivity(loader, target, intent);

    // ActivityController.of and ShadowActivity.callAttach always choose RuntimeEnvironment's
    // Application. Use their normal controller and API-specific attach with our own arguments.
    Class<?> controller = runtime("org.robolectric.android.controller.ActivityController");
    var ctor = controller.getDeclaredConstructor(Activity.class, Intent.class);
    ctor.setAccessible(true);
    Object c = ctor.newInstance(activity, intent);
    Object reflector = field(controller, "activityReflector", c);
    method(runtime("org.robolectric.shadows.ActivityReflector"), "callAttach", Activity.class, Context.class,
        ActivityThread.class, Instrumentation.class, Application.class, Intent.class, ActivityInfo.class,
        IBinder.class, CharSequence.class, Object.class).invoke(reflector, activity, context(activity), thread,
            thread.getInstrumentation(), app, intent, info, new Binder(), app.getApplicationInfo().nonLocalizedLabel, null);
    if (info.getThemeResource() != 0) activity.setTheme(info.getThemeResource());
    Object shadow = runtime("org.robolectric.shadow.api.Shadow").getMethod("extract", Object.class).invoke(null, activity);
    runtime("org.robolectric.shadows.ShadowActivity").getMethod("attachController", controller).invoke(shadow, c);
    set(controller.getSuperclass(), "attached", c, true);
    return c;
  }
}

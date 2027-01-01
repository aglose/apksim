package dev.apksim;

import android.app.ActivityThread;
import android.app.Instrumentation;
import android.content.ComponentName;
import android.content.Context;
import android.content.ContextWrapper;
import android.content.res.AssetManager;
import android.os.Bundle;
import java.io.IOException;
import java.io.OutputStream;
import java.lang.reflect.Method;
import java.nio.charset.StandardCharsets;
import java.util.Map;
import java.util.concurrent.CompletableFuture;
import java.util.concurrent.ConcurrentHashMap;
import java.util.function.BooleanSupplier;
import org.robolectric.RuntimeEnvironment;

/**
 * `am instrument` over adb for an instrumentation installed beside the running app (see Packages) that targets its own
 * package or Maestro's companion APK: a tool's on-device server, such as the Android CLI's layout server, which reads the screen through
 * UiAutomation and answers on a local socket. On a device it runs in a process of its own; here it runs in the app's
 * process, as a second package: its classes in a loader of their own (they bring their own Kotlin and AndroidX Test),
 * its own context (package name, assets), and an Instrumentation set up as ActivityThread would, then onCreate on the
 * main thread and onStart on its own thread. sendStatus and finish (TestActivities.ShadowSimInstrumentation) print
 * what `am instrument` prints. It keeps running when the adb stream that started it closes, as with `&` on a device,
 * and ends as its process would there with `am force-stop` of its package or another `am instrument` (see kill).
 *
 * <p>Test APKs that target the app run with `apksim --instrument` instead: they need Robolectric's test environment,
 * which a running instance does not have.
 */
final class LiveInstrumentation {
  private static final Map<Instrumentation, LiveInstrumentation> BY_INSTANCE =
      java.util.Collections.synchronizedMap(new java.util.WeakHashMap<>());  // a killed one may still report
  private static final Map<String, LiveInstrumentation> BY_PACKAGE = new ConcurrentHashMap<>();
  private static Thread.UncaughtExceptionHandler appCrashes;  // see keepCrashHandling

  private final Packages.Installed pkg;
  private final ComponentName component;
  private final boolean raw;
  private volatile OutputStream out;
  private final CompletableFuture<String> done = new CompletableFuture<>();  // the last lines `am instrument` prints
  private volatile boolean killed;
  private PackageContext context;
  private volatile java.lang.ref.WeakReference<Instrumentation> instance;  // not strong: BY_INSTANCE keys it

  private LiveInstrumentation(Packages.Installed pkg, ComponentName component, boolean raw, OutputStream out) {
    this.pkg = pkg;
    this.component = component;
    this.raw = raw;
    this.out = out;
  }

  static LiveInstrumentation of(Instrumentation i) {
    return BY_INSTANCE.get(i);
  }

  /** Wait for finish to release the package before pm deletes the APK or the next run installs it. */
  static boolean canUninstall(String name) throws Exception {
    LiveInstrumentation live = running(name);
    if (live == null) return true;
    if (!name.equals(Packages.MAESTRO_TEST) || !MaestroDriver.stop(true)) return false;
    try {
      live.done.get(5, java.util.concurrent.TimeUnit.SECONDS);
      return true;
    } catch (java.util.concurrent.TimeoutException timeout) {
      return false;
    }
  }

  static LiveInstrumentation running(String pkg) {
    return BY_PACKAGE.get(pkg);
  }

  /**
   * Ends PKG's running instrumentation, as the end of its process does on a device: its sockets, receivers and `am
   * instrument`. A thread that waits is interrupted; one that computes goes on unheard. False if none is running.
   */
  static synchronized boolean kill(String pkg) {
    LiveInstrumentation live = pkg.equals(Packages.MAESTRO_TEST) ? null : BY_PACKAGE.get(pkg);
    if (live == null) return false;
    Loader loader;
    synchronized (live) {
      if (live.done.isDone()) return false;
      live.killed = true;
      loader = live.context == null ? null : (Loader) live.context.getClassLoader();
      if (loader != null) loader.killed = true;
    }
    if (loader != null) stop(loader);
    keepCrashHandling();
    live.end("INSTRUMENTATION_RESULT: shortMsg=Process crashed.\nINSTRUMENTATION_CODE: 0\n");
    System.err.println("[apksim] am instrument: " + live.component.flattenToShortString() + " killed");
    return true;
  }

  /** Closes the sockets of a killed instrumentation and interrupts its threads. */
  private static void stop(Loader loader) {
    Thread main = android.os.Looper.getMainLooper().getThread();  // the app's, though onCreate runs on it with this loader
    java.util.List<Thread> threads = new java.util.ArrayList<>();
    for (Thread t : Thread.getAllStackTraces().keySet()) if (t != main && t.getContextClassLoader() == loader) threads.add(t);
    // First: a socket that closes under a thread may end it, which is the end of its own process, not a crash of the app.
    for (Thread t : threads) t.setUncaughtExceptionHandler((thread, e) -> {});
    LocalSockets.closeOwned(loader);  // before the interrupts: a thread told to stop finds its sockets closed
    for (Thread t : threads) t.interrupt();
  }

  /** Whether LOADER is a killed instrumentation's: a thread that goes on must not open the sockets again. */
  static boolean killed(ClassLoader loader) {
    return loader instanceof Loader l && l.killed;
  }

  /**
   * Remembers the app's default uncaught-exception handler, or puts it back if an instrumentation replaced it, which on
   * a device is its own process's. AndroidX's MonitoringInstrumentation.finish sets the one it saved in newApplication,
   * which is not called here: null, and a crash on a thread of the app's no longer ended it. One the app has set since the
   * instrumentation started is lost with that: the one from the start comes back.
   */
  private static synchronized void keepCrashHandling() {
    Thread.UncaughtExceptionHandler now = Thread.getDefaultUncaughtExceptionHandler();
    if (now != null && !(now.getClass().getClassLoader() instanceof Loader)) appCrashes = now;
    else if (appCrashes != null) Thread.setDefaultUncaughtExceptionHandler(appCrashes);
  }

  /**
   * Runs `am instrument` for COMPONENT (pkg/class): starts it and, with -w, prints its status until it finishes or
   * the caller goes away. Returns the shell's exit status.
   */
  static int start(String target, Bundle args, boolean raw, boolean await, OutputStream out, BooleanSupplier gone) throws Exception {
    int slash = target.indexOf('/');
    String pkgName = slash < 0 ? target : target.substring(0, slash);
    Packages.Installed pkg = Packages.get(pkgName);
    String cls = slash < 0 ? (pkg == null ? null : pkg.instrumentation()) : target.substring(slash + 1);
    if (cls != null && cls.startsWith(".")) cls = pkgName + cls;
    String app = System.getProperty("apksim.package");
    if (pkg == null || cls == null || !cls.equals(pkg.instrumentation())) {
      String why = pkgName.equals(app) || pkgName.equals(app + ".test")
          ? "apksim runs test APKs with `apksim --instrument TEST.apk APP.apk` (or scripts/instrument.py), not in a running instance"
          : "Unable to find instrumentation info for: ComponentInfo{" + pkgName + "/" + cls + "}";
      return failed(out, why, pkgName + "/" + cls);
    }
    boolean maestro = pkg.pkg().equals(Packages.MAESTRO_TEST) && Packages.MAESTRO.equals(pkg.target());
    Packages.Installed helper = maestro ? Packages.get(Packages.MAESTRO) : null;
    if (!pkg.pkg().equals(pkg.target()) && helper == null) {
      return failed(out, "apksim runs over adb only an instrumentation that targets its own package; " + pkg.pkg()
          + " targets " + pkg.target() + ": run it with `apksim --instrument`", pkgName + "/" + cls);
    }
    kill(pkg.pkg());  // as a device, which stops the target package first
    LiveInstrumentation live = new LiveInstrumentation(pkg, new ComponentName(pkg.pkg(), cls), raw, out);
    if (BY_PACKAGE.putIfAbsent(pkg.pkg(), live) != null) {
      return failed(out, pkg.pkg() + " is already running its instrumentation in this instance", pkgName + "/" + cls);
    }
    try {
      if (maestro && args.containsKey("port")) {
        int port = Integer.parseInt(args.getString("port"));
        MaestroDriver.prepare(port);
      }
      live.launch(args, helper);
    } catch (Throwable t) {
      if (maestro) MaestroDriver.stop(false);
      keepCrashHandling();
      live.forgetUiAutomation();  // a listener its onCreate set before it threw
      BY_PACKAGE.remove(pkg.pkg(), live);
      BY_INSTANCE.values().remove(live);
      if (live.context != null) {
        PackageContext c = live.context;
        new android.os.Handler(android.os.Looper.getMainLooper()).post(c::unregisterAll);
      }
      System.err.println("[apksim] am instrument " + target + ": " + t);
      t.printStackTrace();
      Throwable cause = t instanceof java.lang.reflect.InvocationTargetException ite && ite.getCause() != null ? ite.getCause() : t;
      live.print(live.done.getNow("INSTRUMENTATION_RESULT: shortMsg=" + cause + "\nINSTRUMENTATION_CODE: 0\n"));
      return 1;
    }
    if (!await) {
      live.out = null;
      return 0;
    }
    while (!live.done.isDone()) {
      try {
        live.done.get(200, java.util.concurrent.TimeUnit.MILLISECONDS);
      } catch (java.util.concurrent.TimeoutException e) {
        if (gone.getAsBoolean()) {
          live.out = null;  // keeps running, as a backgrounded `am instrument -w ... &` does when adb disconnects
          return 0;
        }
      }
    }
    live.print(live.done.join());  // by this thread: a client that no longer reads holds up nothing else
    return 0;
  }

  private static int failed(OutputStream out, String why, String component) throws IOException {
    String s = "INSTRUMENTATION_STATUS: id=ActivityManagerService\nINSTRUMENTATION_STATUS: Error=" + why
        + "\nINSTRUMENTATION_STATUS_CODE: -1\nandroid.util.AndroidException: INSTRUMENTATION_FAILED: " + component + "\n";
    out.write(s.getBytes(StandardCharsets.UTF_8));
    out.flush();
    return 1;
  }

  private void launch(Bundle args, Packages.Installed helper) throws Exception {
    AppClasses classes = AppClasses.isolated(pkg.apk());
    Loader loader = helper == null ? new Loader(classes)
        : new Loader(classes, AppClasses.isolated(helper.apk()));
    Context base = RuntimeEnvironment.getApplication();
    PackageContext context = new PackageContext(base, pkg.pkg(), loader, assets(pkg.apk()));
    synchronized (this) {
      if (killed) return;
      this.context = context;
    }
    keepCrashHandling();
    Instrumentation instr = (Instrumentation) loader.loadClass(component.getClassName()).getDeclaredConstructor().newInstance();
    BY_INSTANCE.put(instr, this);
    instance = new java.lang.ref.WeakReference<>(instr);
    System.err.println("[apksim] am instrument: starting " + component.flattenToShortString());
    AdbShell.onMain(() -> {
      if (loader.killed) return null;
      // As ActivityThread.handleBindApplication: init, then onCreate (which calls start(), whose thread runs onStart).
      Method init = Instrumentation.class.getDeclaredMethod("init", ActivityThread.class, Context.class, Context.class,
          ComponentName.class, Class.forName("android.app.IInstrumentationWatcher"), Class.forName("android.app.IUiAutomationConnection"));
      init.setAccessible(true);
      init.invoke(instr, RuntimeEnvironment.getActivityThread(), context, context, component, null, null);
      // AndroidX Test's onCreate makes the target context's loader the thread's context loader. On a device that is
      // the instrumentation's own main thread; here it is the app's, whose code must keep its own.
      Thread main = Thread.currentThread();
      ClassLoader kept = main.getContextClassLoader();
      Thread.currentThread().setContextClassLoader(loader);
      try {
        instr.onCreate(args);
      } finally {
        main.setContextClassLoader(kept);
        if (loader.killed) {  // meanwhile: with what onCreate has started or set since
          stop(loader);
          keepCrashHandling();
        }
      }
      return null;
    });
  }

  /** The instrumentation APK's assets, as its own context would have them (the Android CLI reads its VERSION). */
  static AssetManager assets(java.nio.file.Path apk) throws Exception {
    AssetManager am = AssetManager.class.getDeclaredConstructor().newInstance();
    Method add = AssetManager.class.getDeclaredMethod("addAssetPath", String.class);
    add.setAccessible(true);
    add.invoke(am, apk.toString());
    return am;
  }

  void status(int code, Bundle results) {
    if (killed || done.isDone()) return;
    String pretty = !raw && results != null ? results.getString(Instrumentation.REPORT_KEY_STREAMRESULT) : null;
    print(pretty != null ? pretty : rawStatus(code, results));
  }

  /** The same block for an adb server's am instrument -r and a test's sendStatus under --instrument. */
  static String rawStatus(int code, Bundle results) {
    StringBuilder b = new StringBuilder();
    if (results != null) for (String k : results.keySet()) b.append("INSTRUMENTATION_STATUS: ").append(k).append('=').append(results.get(k)).append('\n');
    return b.append("INSTRUMENTATION_STATUS_CODE: ").append(code).append('\n').toString();
  }

  void finished(int code, Bundle results) {
    keepCrashHandling();
    StringBuilder b = new StringBuilder();
    String pretty = !raw && results != null ? results.getString(Instrumentation.REPORT_KEY_STREAMRESULT) : null;
    if (pretty != null) {
      b.append(pretty);
    } else {
      if (results != null) for (String k : results.keySet()) b.append("INSTRUMENTATION_RESULT: ").append(k).append('=').append(results.get(k)).append('\n');
      b.append("INSTRUMENTATION_CODE: ").append(code).append('\n');
    }
    if (killed || !end(b.toString())) return;
    System.err.println("[apksim] am instrument: " + component.flattenToShortString() + " finished (" + code + ")");
    if (AdbServer.TRACE) new Throwable("finish(" + code + ", " + results + ") called from").printStackTrace();
  }

  /** Its UiAutomation, whose listener a toast must not reach any more (not another package's, if that is the newest). */
  private void forgetUiAutomation() {
    ShadowSimUiAutomation.forgetOwnedBy(instrumentation());
  }

  private Instrumentation instrumentation() {
    java.lang.ref.WeakReference<Instrumentation> r = instance;
    return r == null ? null : r.get();
  }

  /** The instrumentation that has this UiAutomation, null for none of these. */
  static Instrumentation ownerOf(android.app.UiAutomation automation) {
    synchronized (BY_INSTANCE) {
      for (Instrumentation i : BY_INSTANCE.keySet()) if (ShadowSimUiAutomation.owns(i, automation)) return i;
    }
    return null;
  }

  /** Lets the package go, then `am instrument` prints LAST; false if it has ended already. */
  private synchronized boolean end(String last) {
    if (done.isDone()) return false;
    if (pkg.pkg().equals(Packages.MAESTRO_TEST)) MaestroDriver.stop(false);
    Instrumentation mine = instrumentation();
    if (mine != null) ShadowSimUiAutomation.cancelTouch(mine, false);  // a touch it did not end, not another's
    forgetUiAutomation();
    BY_PACKAGE.remove(pkg.pkg(), this);
    if (context != null) {
      PackageContext c = context;
      new android.os.Handler(android.os.Looper.getMainLooper()).post(c::unregisterAll);
      context = null;  // its classes hold the Instrumentation, this one's key in BY_INSTANCE
    }
    return done.complete(last);
  }

  private void print(String s) {
    OutputStream o = out;
    if (o == null) return;
    try {
      o.write(s.getBytes(StandardCharsets.UTF_8));
      o.flush();
    } catch (IOException e) {
      // The adb stream closed; the instrumentation goes on. Or kill interrupted this, and the last lines are still to come.
      if (!killed) out = null;
    }
  }

  /** Loads the instrumentation APK's classes first, from its own DEX, and everything else (the framework) from apksim's. */
  static final class Loader extends ClassLoader {
    private final AppClasses[] classes;
    private volatile boolean killed;

    static {
      registerAsParallelCapable();
    }

    Loader(AppClasses... classes) {
      super("apksim-instrumentation", ClassLoader.getSystemClassLoader());
      this.classes = classes;
    }

    @Override
    protected Class<?> loadClass(String name, boolean resolve) throws ClassNotFoundException {
      synchronized (getClassLoadingLock(name)) {
        // AndroidJUnit4 probes for this host runner. The instrumentation brings its own Android JUnit.
        if (classes.length == 2 && name.equals("org.robolectric.RobolectricTestRunner")) throw new ClassNotFoundException(name);
        Class<?> c = findLoadedClass(name);
        if (c == null) {
          byte[] bytes = null;
          if (!name.startsWith("java.")) {
            String internal = name.replace('.', '/');
            for (AppClasses source : classes) {
              bytes = source.translate(internal);
              if (bytes != null) break;
            }
          }
          if (bytes != null && classes.length == 2 && name.equals("dev.mobile.maestro.MaestroDriverService")) {
            bytes = MaestroDriver.adapt(bytes);
          }
          c = bytes != null ? defineClass(name, bytes, 0, bytes.length) : getParent().loadClass(name);
        }
        if (resolve) resolveClass(c);
        return c;
      }
    }
  }

  /** The instrumentation package's context: the app's, with that package's name, classes and assets. */
  static final class PackageContext extends ContextWrapper {
    private final String pkg;
    private final ClassLoader loader;
    private final AssetManager assets;

    PackageContext(Context base, String pkg, ClassLoader loader, AssetManager assets) {
      super(base);
      this.pkg = pkg;
      this.loader = loader;
      this.assets = assets;
    }

    @Override
    public String getPackageName() {
      return pkg;
    }

    @Override
    public String getOpPackageName() {
      return pkg;
    }

    @Override
    public ClassLoader getClassLoader() {
      return loader;
    }

    @Override
    public AssetManager getAssets() {
      return assets;
    }

    private android.content.res.Resources resources;

    /** Resources over the package's own AssetManager: its strings and raw files, not the base context's app. */
    @Override
    public synchronized android.content.res.Resources getResources() {
      if (resources == null) {
        android.content.res.Resources base = getBaseContext().getResources();
        resources = new android.content.res.Resources(assets, base.getDisplayMetrics(), base.getConfiguration());
      }
      return resources;
    }

    @Override
    public Context getApplicationContext() {
      return this;
    }

    // Receivers it registers are unregistered when it finishes: on a device they would go with its process, and here
    // a stale one would get the next run's broadcasts, with classes from another loader.
    final java.util.Set<android.content.BroadcastReceiver> receivers = ConcurrentHashMap.newKeySet();
    private volatile boolean ended;

    private android.content.Intent keep(android.content.BroadcastReceiver r, android.content.Intent sticky) {
      if (r != null) receivers.add(r);
      if (ended) unregisterAll();  // by a thread that outlived a kill: AndroidX registers one as it starts
      return sticky;
    }

    @Override
    public android.content.Intent registerReceiver(android.content.BroadcastReceiver r, android.content.IntentFilter f) {
      return keep(r, super.registerReceiver(r, f));
    }

    @Override
    public android.content.Intent registerReceiver(android.content.BroadcastReceiver r, android.content.IntentFilter f, int flags) {
      return keep(r, super.registerReceiver(r, f, flags));
    }

    @Override
    public android.content.Intent registerReceiver(android.content.BroadcastReceiver r, android.content.IntentFilter f,
        String permission, android.os.Handler h) {
      return keep(r, super.registerReceiver(r, f, permission, h));
    }

    @Override
    public android.content.Intent registerReceiver(android.content.BroadcastReceiver r, android.content.IntentFilter f,
        String permission, android.os.Handler h, int flags) {
      return keep(r, super.registerReceiver(r, f, permission, h, flags));
    }

    @Override
    public void unregisterReceiver(android.content.BroadcastReceiver r) {
      receivers.remove(r);
      super.unregisterReceiver(r);
    }

    void unregisterAll() {
      ended = true;
      for (android.content.BroadcastReceiver r : receivers) {
        if (!receivers.remove(r)) continue;
        try {
          getBaseContext().unregisterReceiver(r);
        } catch (RuntimeException e) {
          // Already gone.
        }
      }
    }
  }
}

package dev.apksim;

import static org.robolectric.Shadows.shadowOf;

import android.app.Activity;
import android.app.Application;
import android.app.Instrumentation;
import android.content.ComponentName;
import android.content.Intent;
import android.content.pm.PackageInfo;
import android.content.pm.ProviderInfo;
import android.content.pm.ResolveInfo;
import android.os.Handler;
import android.os.IBinder;
import android.os.Looper;
import android.os.Parcel;
import android.os.StrictMode;
import dev.apksim.plugin.ActivityHandler;
import dev.apksim.plugin.ApksimPlugin;
import dev.apksim.plugin.BoundServiceHandler;
import dev.apksim.plugin.CommandHandler;
import dev.apksim.plugin.PluginContext;
import dev.apksim.plugin.TileRenderer;
import java.io.IOException;
import java.net.URL;
import java.net.URLClassLoader;
import java.nio.file.Path;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.HashMap;
import java.util.HashSet;
import java.util.List;
import java.util.Map;
import java.util.Objects;
import java.util.Properties;
import java.util.Queue;
import java.util.Set;
import java.util.TreeSet;
import java.util.WeakHashMap;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.ConcurrentLinkedQueue;
import java.util.concurrent.CopyOnWriteArrayList;
import java.util.concurrent.atomic.AtomicBoolean;
import java.util.function.BiPredicate;
import java.util.function.Consumer;
import java.util.function.Function;
import java.util.function.Predicate;
import java.util.function.Supplier;
import java.util.jar.JarFile;
import org.robolectric.RuntimeEnvironment;
import org.robolectric.android.controller.ActivityController;
import org.robolectric.shadows.ShadowContentResolver;
import org.robolectric.shadows.ShadowServiceManager;
import org.robolectric.util.ReflectionHelpers;

/** Explicit local service JARs. No class path changes, scanning or plugin code on an ordinary launch. */
final class ServicePlugins {
  private static final String DESCRIPTOR = "META-INF/apksim-plugin.properties";
  /** SHARES: the packages whose classes the app has too. */
  private record Spec(String id, String entry, URL jar, boolean lasting, List<String> shares) {}
  private static final List<Spec> specs = new ArrayList<>();
  private static final List<AutoCloseable> active = new ArrayList<>();
  /** The loaders of the plugins with lasting=true, by id. Open until the process ends, as the app may call into them at any time. */
  private static final Map<String, Loader> lasting = new HashMap<>();
  /** The services each of those registered for the test before. */
  private static final Map<String, Set<ComponentName>> lastingServices = new HashMap<>();

  /** Not a record: one is never equal to that of the test before, even when a lasting plugin registers the same objects again. */
  private static final class Outside {
    final Predicate<Intent> matcher;
    final ActivityHandler handler;

    Outside(Predicate<Intent> matcher, ActivityHandler handler) {
      this.matcher = matcher;
      this.handler = handler;
    }
  }

  private static final List<Outside> activities = new CopyOnWriteArrayList<>();
  /** The activity in startIntentSenderForResult on this thread, which Robolectric's start of the PendingIntent does not name. */
  static final ThreadLocal<Activity> SENDING = new ThreadLocal<>();
  /** What an activity was rebuilt as (process-death), for the answers it waits for. Main thread only. */
  private static final Map<ActivityController<?>, ActivityController<?>> rebuilt = new WeakHashMap<>();
  /** By plugin id. */
  private static final Map<String, CommandHandler> commands = new ConcurrentHashMap<>();

  private static final Map<String, IBinder> systemServices = new ConcurrentHashMap<>();
  /** What Robolectric had under those names, for the next test. */
  private static final Map<String, Object> replaced = new HashMap<>();

  /** Starts with FLAG_ACTIVITY_FORWARD_RESULT that wait for Host to hand over the request they answer ({@link #forward}). */
  private static final Queue<Consumer<ActivityResults>> forwarding = new ConcurrentLinkedQueue<>();

  /** Whether an app of the shared desktop has the activity a package starts, also before Host has the desktop. Null without one. */
  private static volatile BiPredicate<String, Intent> beside;

  private ServicePlugins() {}

  /** Check the entire selection before installing any service or starting app code. */
  static void configure() throws IOException {
    if (BeamSandbox.ON) throw new IllegalArgumentException("--plugin is for local launches only");
    Set<String> ids = new HashSet<>();
    for (int i = 0; ; i++) {
      String file = System.getProperty("apksim.plugin." + i);
      if (file == null) break;
      Path path = Path.of(file);
      try (JarFile jar = new JarFile(path.toFile())) {
        var descriptor = jar.getJarEntry(DESCRIPTOR);
        if (descriptor == null) throw new IOException("missing " + DESCRIPTOR);
        var manifest = jar.getManifest();
        if (manifest != null && manifest.getMainAttributes().getValue("Class-Path") != null) {
          throw new IOException("bundle dependencies in the JAR, manifest Class-Path is unsupported");
        }
        Properties p = new Properties();
        try (var in = jar.getInputStream(descriptor)) {
          p.load(in);
        }
        String id = p.getProperty("id", "");
        String entry = p.getProperty("class", "");
        String lasts = p.getProperty("lasting", "false");
        if (!"1".equals(p.getProperty("api"))) throw new IOException("expected api=1");
        if (!lasts.equals("true") && !lasts.equals("false")) throw new IOException("lasting is true or false");
        if (!id.matches("[a-z][a-z0-9.-]*")) throw new IOException("invalid plugin id: " + id);
        if (!ids.add(id)) throw new IOException("duplicate plugin id: " + id);
        if (entry.isEmpty() || jar.getJarEntry(entry.replace('.', '/') + ".class") == null) {
          throw new IOException("missing plugin class: " + entry);
        }
        specs.add(new Spec(id, entry, path.toUri().toURL(), lasts.equals("true"), PluginShares.read(p)));
        PluginCalls.add(id, PluginCalls.read(p));
      } catch (IOException | IllegalArgumentException e) {
        throw new IOException("--plugin " + file + ": " + e.getMessage(), e);
      }
    }
    Standby.onHalt(ServicePlugins::closeAll);
  }

  // Share Android and the API by identity. Resolve private dependencies inside this JAR, never from
  // the app's DEX or a sibling. This is dependency isolation, not a security boundary.
  private static final class Loader extends URLClassLoader {
    private final List<String> shares;

    Loader(Spec spec) {
      super(new URL[] {spec.jar}, ClassLoader.getPlatformClassLoader());
      shares = spec.shares;
    }

    @Override protected Class<?> loadClass(String name, boolean resolve) throws ClassNotFoundException {
      if (name.startsWith("dev.apksim.plugin.") || platform(name) || PluginShares.has(shares, name)) {
        return ApksimPlugin.class.getClassLoader().loadClass(name);
      }
      return super.loadClass(name, resolve);
    }

    /**
     * Whether NAME is one of Android's beside the JDK's packages (but org.apache.http). The three under `android.` are libraries', so they
     * come with whoever uses them.
     */
    private static boolean platform(String name) {
      if (name.startsWith("android.support.") || name.startsWith("android.arch.") || name.startsWith("android.databinding.")) return false;
      return name.startsWith("android.") || name.startsWith("dalvik.") || name.startsWith("javax.microedition.khronos.") || NAMED.contains(name);
    }

    /** By name, as libraries have more in these packages: org.json.XML, org.xmlpull.mxp1.MXParser. */
    private static final Set<String> NAMED = Set.of("org.json.JSON", "org.json.JSONArray", "org.json.JSONException", "org.json.JSONObject",
        "org.json.JSONStringer", "org.json.JSONTokener", "org.xmlpull.v1.XmlPullParser", "org.xmlpull.v1.XmlPullParserException",
        "org.xmlpull.v1.XmlPullParserFactory", "org.xmlpull.v1.XmlSerializer", "org.xmlpull.v1.sax2.Driver");
  }

  /**
   * The class NAME ("a/b/C") that a plugin shares with the app, or null. AppClasses asks for one that the app does not have, so it is the app's
   * class as any other, and the plugin's loader gets it from there.
   */
  static byte[] shared(String name) throws IOException {
    for (Spec spec : specs) {
      if (!PluginShares.has(spec.shares, name.replace('/', '.'))) continue;
      try (JarFile jar = new JarFile(Path.of(java.net.URI.create(spec.jar.toString())).toFile())) {
        var entry = jar.getJarEntry(name + ".class");
        if (entry == null) continue;
        try (var in = jar.getInputStream(entry)) {
          return in.readAllBytes();
        }
      }
    }
    return null;
  }

  /** The loaders of the plugins that added each package, by its name. */
  private static final Map<String, List<ClassLoader>> packages = new ConcurrentHashMap<>();
  private static final Map<String, Joined> joined = new ConcurrentHashMap<>();

  /** What a context of the package NAME loads classes with, or null if no plugin has added it. */
  static ClassLoader loader(String name) {
    List<ClassLoader> all = name == null ? null : packages.get(name);
    return all == null ? null : all.size() == 1 ? all.get(0) : joined.computeIfAbsent(name, n -> new Joined(all));
  }

  /** Of a package that several plugins added: the classes of each, the first one's before the next one's. As artguest.Plugins has it. */
  private static final class Joined extends ClassLoader {
    private final List<ClassLoader> all;

    Joined(List<ClassLoader> all) {
      super(ClassLoader.getPlatformClassLoader());
      this.all = all;
    }

    @Override protected Class<?> findClass(String name) throws ClassNotFoundException {
      for (ClassLoader one : all) {
        try {
          return one.loadClass(name);
        } catch (ClassNotFoundException e) {
          // the next one may have it
        }
      }
      throw new ClassNotFoundException(name);
    }

    @Override protected URL findResource(String name) {
      for (ClassLoader one : all) {
        URL found = ((URLClassLoader) one).findResource(name);
        if (found != null) return found;
      }
      return null;
    }

    // ServiceLoader asks for these.
    @Override protected java.util.Enumeration<URL> findResources(String name) throws IOException {
      List<URL> found = new ArrayList<>();
      for (ClassLoader one : all) found.addAll(java.util.Collections.list(((URLClassLoader) one).findResources(name)));
      return java.util.Collections.enumeration(found);
    }
  }

  static synchronized void install(Application app) {
    if (!active.isEmpty()) throw new IllegalStateException("service plugins already installed");
    Set<ComponentName> components = new HashSet<>();
    PluginCalls.installing();
    for (Spec spec : specs) {
      try {
        Loader loader;
        if (spec.lasting) {
          loader = lasting.computeIfAbsent(spec.id, id -> new Loader(spec));
        } else {
          loader = new Loader(spec);
          active.add(loader);
        }
        Class<?> type = loader.loadClass(spec.entry);
        if (type.getClassLoader() != loader) throw new IllegalArgumentException("reserved plugin class");
        ApksimPlugin plugin = type.asSubclass(ApksimPlugin.class).getConstructor().newInstance();
        active.add(plugin);
        Context context = new Context(spec.id, loader, app, components, spec.lasting, active);
        try {
          plugin.onInstall(context);
          PluginCalls.add(spec.id, plugin::onCall);
        } finally {
          context.installing = false;
          if (spec.lasting) {  // after a failed install too: what it had registered must not wait for the next test
            Set<ComponentName> before = lastingServices.put(spec.id, context.own);
            if (before != null) {
              before.removeAll(context.own);
              ExternalBinders.notLasting(before);
            }
          }
        }
      } catch (Throwable e) {
        closeAll();
        throw new IllegalStateException("cannot install service plugin " + spec.id, e);
      }
    }
    PluginCalls.installed();
  }

  // Called by the shared desktop's plugin as it is installed.
  static void beside(BiPredicate<String, Intent> apps) {
    beside = apps;
  }

  /**
   * Whether a plugin stands in for the activity that INTENT starts, which is then another app's. The plugin gets it after the call, and Host
   * never does. A test run records the start all the same, for the test to read. Without FROM there is nobody to answer, though Robolectric sends a PendingIntent with request code 0.
   */
  static boolean startActivity(android.content.Context who, Activity from, String target, Intent intent, int requestCode) {
    // Asking for permissions is an activity too, which --permissions and apksim's dialog answer (Permissions).
    if (activities.isEmpty() || "android.content.pm.action.REQUEST_PERMISSIONS".equals(intent.getAction())) return false;
    boolean forward = (intent.getFlags() & Intent.FLAG_ACTIVITY_FORWARD_RESULT) != 0;
    if (forward && requestCode >= 0) return false;  // which Android refuses
    Application app = RuntimeEnvironment.getApplication();
    ComponentName c = intent.getComponent();
    String owner = c != null ? c.getPackageName() : null;
    if (owner == null) {
      ResolveInfo r = app.getPackageManager().resolveActivity(intent, 0);
      if (r != null && r.activityInfo != null) owner = r.activityInfo.packageName;
    }
    String caller = who == null ? "" : who.getPackageName();
    if (app.getPackageName().equals(owner) || beside != null && beside.test(caller, intent) || Host.appStarts(caller, intent)) return false;
    for (Outside o : activities) {
      Intent started = received(intent, o.handler.getClass().getClassLoader());
      try {
        if (!o.matcher.test(started)) continue;
      } catch (Exception | Error e) {  // one that reads the data of a start without any, say
        System.err.println("[apksim] service plugin activity matcher failed, taken as no match: " + e);
        continue;
      }
      // The controller, as the activity may be recreated before the answer. A child of an ActivityGroup has none.
      ActivityController<?> asking = from == null ? null : TestActivities.controller(from);
      if (forward && asking != null && !TestActivities.testRun()) {
        // FROM asks for nothing itself. The answer goes to the activity that started it for a result, which FROM now owes nothing.
        forwarding.add(results -> {
          ActivityController<?> owing = current(asking);  // which may have been relaunched since, its request moved along
          ActivityResults.Request r = results.takePending(owing);
          Integer token = r == null ? results.handOn(owing) : null;
          if (r != null) offer(o, r.record(), r.requester(), r.target(), started, r.code());
          else if (token != null) offer(o, null, null, started, (code, data) -> results.answerHandedOn(token, code, data));
          else offer(o, asking, from, target, started, requestCode);
        });
      } else {
        offer(o, asking, from, target, started, requestCode);
      }
      return true;
    }
    return false;
  }

  /** Host has made the activities started this turn, and is about to answer for those that finished: whose request a forwarded start answers is known. */
  static void forward(ActivityResults results) {
    for (Consumer<ActivityResults> f; (f = forwarding.poll()) != null; ) f.accept(results);
  }

  private static void offer(Outside o, ActivityController<?> asking, Activity from, String target, Intent started, int requestCode) {
    offer(o, asking, from, started, (code, data) -> {
      Activity a = current(asking, from);
      if (a == null || requestCode < 0 || a.isDestroyed()) return;
      Runnable dispatch = () -> shadowOf(a).internalCallDispatchActivityResult(target, requestCode, code, data);
      if (DesktopIpc.active) DesktopIpc.withPackage(a.getPackageName(), dispatch);
      else dispatch.run();
    });
  }

  private static void offer(Outside o, ActivityController<?> asking, Activity from, Intent started, ActivityHandler.Result result) {
    // Android answers for an activity in a new task as cancelled when it starts, and never with what it says.
    boolean newTask = (started.getFlags() & Intent.FLAG_ACTIVITY_NEW_TASK) != 0;
    new Handler(Looper.getMainLooper()).post(() -> ActivityController.whenSettled(() -> {
      if (newTask && activities.contains(o)) result.set(Activity.RESULT_CANCELED, null);
      start(o, current(asking, from), started, newTask ? (code, data) -> {} : result);
    }));
  }

  /** The activity of ASKING as it is now, FROM itself when that has no controller. */
  private static Activity current(ActivityController<?> asking, Activity from) {
    asking = current(asking);
    return asking == null ? from : (Activity) asking.get();
  }

  private static ActivityController<?> current(ActivityController<?> asking) {
    while (rebuilt.containsKey(asking)) asking = rebuilt.get(asking);
    return asking;
  }

  /** INTENT as another app gets it, its extras made anew by LOADER: the app and a plugin may each have a copy of a library's Parcelable. */
  private static Intent received(Intent intent, ClassLoader loader) {
    Parcel parcel = Parcel.obtain();
    try {
      intent.writeToParcel(parcel, 0);
      parcel.setDataPosition(0);
      Intent copy = Intent.CREATOR.createFromParcel(parcel);
      copy.setExtrasClassLoader(loader);
      return copy;
    } finally {
      parcel.recycle();
    }
  }

  /** process-death, or a relaunch on the shared desktop: the activity of WAS lives on as that of NOW. */
  static void rebuilt(ActivityController<?> was, ActivityController<?> now) {
    if (!activities.isEmpty()) rebuilt.put(was, now);
  }

  /**
   * START in a test run, then OFFER unless one of the test's ActivityMonitors took it. A blocking one opens nothing, but Instrumentation returns
   * null for it as for any other start when no result is wanted or given, so its hits tell. They count every thread's starts: hence the lock,
   * under which Instrumentation counts them.
   */
  static Instrumentation.ActivityResult afterMonitors(Instrumentation instrumentation, Supplier<Instrumentation.ActivityResult> start, Runnable offer) {
    Instrumentation.ActivityResult r;
    boolean taken;
    synchronized (ReflectionHelpers.<Object>getField(instrumentation, "mSync")) {
      int before = blocked(instrumentation);
      r = start.get();
      taken = r != null || blocked(instrumentation) != before;
    }
    if (!taken) offer.run();
    return r;
  }

  private static int blocked(Instrumentation instrumentation) {
    List<Instrumentation.ActivityMonitor> monitors = ReflectionHelpers.getField(instrumentation, "mActivityMonitors");
    int hits = 0;
    if (monitors != null) for (Instrumentation.ActivityMonitor m : monitors) if (m.isBlocking()) hits += m.getHits();
    return hits;
  }

  /** RESULT gets one answer, on the main thread, unless the plugins are closed by then. */
  private static void start(Outside o, Activity from, Intent intent, ActivityHandler.Result result) {
    if (!activities.contains(o)) return;
    AtomicBoolean answered = new AtomicBoolean();
    ActivityHandler.Result once = (code, data) -> {
      if (!activities.contains(o)) return;
      Intent sent = data == null ? null : received(data, (from != null ? from : RuntimeEnvironment.getApplication()).getClassLoader());
      if (!answered.compareAndSet(false, true)) return;
      // Not inside onCreate or another transition, whose sleep runs the main queue in a test run.
      new Handler(Looper.getMainLooper()).post(() -> ActivityController.whenSettled(() -> {
        if (activities.contains(o)) result.set(code, sent);
      }));
    };
    try {
      o.handler.onStart(from, intent, once);
    } catch (Exception | Error e) {  // a class missing from the JAR, say: the start's failure, not a crash of the app
      System.err.println("[apksim] service plugin activity failed: " + e);
      once.set(Activity.RESULT_CANCELED, null);
    }
  }

  /** {@code plugin ID [ARGS...]}: what the plugin answers. Main thread. */
  static String command(String[] args) {
    CommandHandler handler = args.length < 2 ? null : commands.get(args[1]);
    if (handler == null) return Answers.failed("error: usage: plugin ID [ARGS...], where ID is one of " + new TreeSet<>(commands.keySet()));
    String answer;
    try {
      answer = handler.run(Arrays.copyOfRange(args, 2, args.length));
    } catch (Crashes.AppCrash e) {
      throw e;
    } catch (Exception | Error e) {  // a class missing from the JAR, say: the command's failure, not a crash of the app
      // Without the message, which may quote an argument, as Integer.parseInt's does.
      String by = "[apksim] service plugin command failed: ";
      for (Throwable t = e; t != null; t = t.getCause(), by = "Caused by: ") {
        System.err.println(by + t.getClass().getName());
        for (StackTraceElement at : t.getStackTrace()) System.err.println("\tat " + at);
      }
      return Answers.failed("error: " + e);
    }
    if (answer == null) return "ok";
    return answer.startsWith("error: ") || answer.startsWith("usage: ") ? Answers.failed(answer) : answer;
  }

  /** A plugin's stand-in for the system service NAME, or null ({@link LazyBinderServices#onMiss}). */
  static IBinder systemService(String name) {
    return systemServices.get(name);
  }

  /** Robolectric's binders by service name, which it looks in before it asks {@link LazyBinderServices}. */
  private static Map<String, Object> binders() {
    return ReflectionHelpers.getStaticField(ShadowServiceManager.class, "binderServices");
  }

  static synchronized void closeAll() {
    if (!active.isEmpty()) TileRenderers.clear();
    activities.clear();
    forwarding.clear();
    rebuilt.clear();
    commands.clear();
    WearManagers.clear();
    PluginCalls.clear();
    packages.clear();
    joined.clear();
    systemServices.clear();
    if (!replaced.isEmpty()) replaced.forEach(binders()::putIfAbsent);
    replaced.clear();
    while (!active.isEmpty()) {
      try {
        active.removeLast().close();
      } catch (Throwable e) {
        System.err.println("[apksim] service plugin cleanup failed: " + e);
      }
    }
  }

  static final class Context implements PluginContext {
    private final String id;
    private final ClassLoader loader;
    private final Application app;
    private final Set<ComponentName> components;
    private final Set<ComponentName> own = new HashSet<>();
    private final boolean lasting;
    private final List<AutoCloseable> cleanup;
    private final Thread owner = Thread.currentThread();
    private boolean installing = true;
    private PortableRuntimeRegistry portable;

    Context(String id, ClassLoader loader, Application app, Set<ComponentName> components, boolean lasting, List<AutoCloseable> cleanup) {
      this.id = id;
      this.loader = loader;
      this.app = app;
      this.components = components;
      this.lasting = lasting;
      this.cleanup = cleanup;
    }

    @Override public Application application() { return app; }

    void checkInstall() {
      if (Thread.currentThread() != owner || !installing) {
        throw new IllegalStateException("register only during onInstall");
      }
    }

    boolean isLasting() { return lasting; }

    void reserveService(ComponentName component) {
      if (!components.add(Objects.requireNonNull(component))) {
        throw new IllegalArgumentException("duplicate plugin service " + component);
      }
    }

    // Ineligible services still reserve their component, but cannot resume a bind from the last test.
    void registeredService(ComponentName component) {
      if (lasting) own.add(component);
    }

    void trackCleanup(AutoCloseable resource) {
      synchronized (ServicePlugins.class) {
        cleanup.add(resource);
      }
    }

    @Override public void addPackage(PackageInfo info, List<ResolveInfo> components) {
      checkInstall();
      Objects.requireNonNull(info.packageName);
      ExternalBinders.registerPackage(app, info, components, components);
      // Known by its authority, without a provider behind it: Robolectric would look for its class among the system's.
      if (info.providers != null) {
        for (ProviderInfo provider : info.providers) {
          if (provider.authority == null) continue;
          for (String authority : provider.authority.split(";")) ShadowContentResolver.registerProviderInternal(authority, null);
        }
      }
      List<ClassLoader> all = packages.computeIfAbsent(info.packageName, n -> new CopyOnWriteArrayList<>());
      if (!all.contains(loader)) all.add(loader);
    }

    @Override public void addBoundService(ComponentName component, Predicate<Intent> matcher, BoundServiceHandler handler) {
      checkInstall();
      reserveService(component);
      if (lasting) {
        ExternalBinders.registerLasting(component, matcher, handler::onBind);
        registeredService(component);
      } else {
        ExternalBinders.register(component, matcher, handler::onBind);
      }
    }

    @Override public dev.apksim.plugin.PortablePlugin.Registry portable() {
      checkInstall();
      if (portable == null) portable = new PortableRuntimeRegistry(app, this);
      return portable;
    }

    @Override public void addTileRenderer(TileRenderer renderer) {
      checkInstall();
      TileRenderers.add(renderer);
    }

    @Override public void addActivity(Predicate<Intent> matcher, ActivityHandler handler) {
      checkInstall();
      activities.add(new Outside(Objects.requireNonNull(matcher), Objects.requireNonNull(handler)));
    }

    @Override public void addCommand(CommandHandler handler) {
      checkInstall();
      if (commands.putIfAbsent(id, Objects.requireNonNull(handler)) != null) throw new IllegalStateException("one command per plugin");
    }

    @Override public <T> void addWearManager(Class<T> type, Function<android.content.Context, T> manager) {
      checkInstall();
      if (type.getClassLoader() == loader) throw new IllegalArgumentException("the app has no " + type.getName() + ": name its package in shares");
      if (!WearManagers.add(type, Objects.requireNonNull(manager))) {
        throw new IllegalArgumentException("duplicate plugin Wear SDK manager " + type.getName());
      }
    }

    @Override public String command(String... args) {
      if (args.length == 0) throw new IllegalArgumentException("no command");
      if (!Looper.getMainLooper().isCurrentThread()) throw new IllegalStateException("command: only on the main thread");
      // It may run inside a call of the app's, whose StrictMode policy is not for what apksim reads and writes.
      StrictMode.ThreadPolicy policy = StrictMode.getThreadPolicy();
      StrictMode.setThreadPolicy(StrictMode.ThreadPolicy.LAX);
      try {
        String answer = TestActivities.testRun() ? AdbShell.testRunControl(args) : Host.runForPlugin(args);
        if (answer == null) throw new IllegalStateException("error: " + args[0] + ": the app is still starting");
        if (Answers.isFailed(answer)) throw new IllegalStateException(answer);
        return answer;
      } catch (RuntimeException e) {
        throw e;
      } catch (Exception e) {
        throw new IllegalStateException("error: " + args[0] + ": " + e, e);
      } finally {
        StrictMode.setThreadPolicy(policy);
      }
    }

    @Override public void addSystemService(String name, IBinder service) {
      checkInstall();
      // Health Connect's comes and goes with --health and `health`, and WebView's is set up after the plugins.
      if (name.equals("healthconnect") || name.equals("webviewupdate")) throw new IllegalArgumentException(name + " is apksim's own");
      if (systemServices.putIfAbsent(name, Objects.requireNonNull(service)) != null) {
        throw new IllegalArgumentException("duplicate plugin system service " + name);
      }
      Object before = binders().remove(name);
      if (before != null) replaced.put(name, before);
      ShadowServiceManager.setServiceAvailability(name, true);
    }
  }
}

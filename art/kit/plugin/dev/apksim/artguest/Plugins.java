package dev.apksim.artguest;

import android.app.Activity;
import android.app.Application;
import android.content.ComponentName;
import android.content.Context;
import android.content.Intent;
import android.content.pm.ApplicationInfo;
import android.content.pm.ActivityInfo;
import android.content.pm.ComponentInfo;
import android.content.pm.PackageInfo;
import android.content.pm.PackageManager;
import android.content.pm.ProviderInfo;
import android.content.pm.ResolveInfo;
import android.content.pm.ServiceInfo;
import android.content.pm.Signature;
import android.os.Handler;
import android.os.IBinder;
import android.os.Looper;
import dev.apksim.plugin.ActivityHandler;
import dev.apksim.plugin.ApksimPlugin;
import dev.apksim.plugin.BoundServiceHandler;
import dev.apksim.plugin.CommandHandler;
import dev.apksim.plugin.PluginContext;
import dev.apksim.plugin.TileRenderer;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.HashMap;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.Objects;
import java.util.concurrent.atomic.AtomicBoolean;
import java.util.function.Consumer;
import java.util.function.Function;
import java.util.function.Predicate;

/**
 * The guest half of plugins with {@code art=dex} (GuestPlugins.java is the engine's). It runs in the app's VM, in a class loader
 * below the boot loader, and each plugin in one below this one. So a plugin never gets the app's copy of a library, and the app reaches
 * a plugin's classes only through a context of its package.
 */
public final class Plugins {
  private record Plugin(String id, ApksimPlugin instance) {}
  private record Bound(ComponentName name, Predicate<Intent> matches, BoundServiceHandler handler, ClassLoader loader) {}
  private record Screen(Predicate<Intent> matches, ActivityHandler handler, ClassLoader loader) {}
  private record Replies(Function<Intent, PluginContext.ActivityReply> handler, ClassLoader loader) {}

  private static final List<Plugin> plugins = new java.util.concurrent.CopyOnWriteArrayList<>();
  /** Those that onCall may reach: installed, and not closed. */
  private static final Map<String, ApksimPlugin> listening = new java.util.concurrent.ConcurrentHashMap<>();
  /** Set while a thread is in an onCall: what a plugin calls there is told to nobody. */
  private static final ThreadLocal<Boolean> telling = new ThreadLocal<>();
  private static final Map<String, PackageInfo> packages = new LinkedHashMap<>();
  private static final Map<String, List<ClassLoader>> loaders = new HashMap<>();
  private static final Map<ComponentName, ServiceInfo> services = new LinkedHashMap<>();
  /** Activities that are found by what they answer, each with its filter. */
  private static final List<ResolveInfo> answering = new ArrayList<>();
  private static final Map<ComponentName, Bound> bound = new LinkedHashMap<>();
  private static final List<Screen> screens = new ArrayList<>();
  private static final List<Replies> replies = new ArrayList<>();
  private static final Map<String, CommandHandler> commands = new HashMap<>();
  private static final Map<String, Function<String, String>> controls = new HashMap<>();
  private static final Map<String, IBinder> system = new java.util.concurrent.ConcurrentHashMap<>();

  private Plugins() {}

  /** One plugin, before the app's providers and Application.onCreate. LOADER has its JAR's DEX files. */
  public static void install(Application app, String id, String type, ClassLoader loader,
      Function<Object, Object> control) throws Exception {
    Class<?> entry = loader.loadClass(type);
    if (entry.getClassLoader() != loader) throw new IllegalArgumentException("Android or the plugin API has a class of this name");
    ApksimPlugin plugin = (ApksimPlugin) entry.getConstructor().newInstance();
    plugins.add(new Plugin(id, plugin)); // closed after a partial installation too
    Registration registration = new Registration(app, id, loader, control);
    try {
      plugin.onInstall(registration);
      listening.put(id, plugin);
    } finally {
      registration.installing = false;
    }
  }

  /** METHOD of Android's CLASSNAME, which the plugin ID listens to (calls=), is about to run. */
  public static void called(String id, String className, String method, Object[] args, Throwable at) {
    ApksimPlugin plugin = listening.get(id);
    if (plugin == null || telling.get() != null) return;
    telling.set(true);
    try {
      plugin.onCall(className, method, args, at);
    } catch (Throwable e) { // the plugin's failure, not the caller's. Without the message, which may quote an argument.
      System.err.println("[apksim] service plugin " + id + " failed in onCall for " + className + "." + method + ": " + e.getClass().getName());
    } finally {
      telling.remove();
    }
  }

  /** The end of the run or of a test, the last plugin first. */
  public static void close() {
    listening.clear();
    for (int i = plugins.size() - 1; i >= 0; i--) {
      try {
        plugins.get(i).instance.close();
      } catch (Throwable e) {
        System.err.println("[apksim] service plugin cleanup failed: " + e);
      }
    }
    plugins.clear();
  }

  /**
   * INTENT as the other side gets it. The app and a plugin may each have a copy of a library's Parcelable: the engine makes an extra the class that
   * LOADER has of its name when it is asked for. One that LOADER lacks stays as it is.
   */
  private static Intent received(Intent intent, ClassLoader loader) {
    Intent copy = new Intent(intent);
    copy.setExtrasClassLoader(loader);
    return copy;
  }

  private static boolean matches(Predicate<Intent> matcher, Intent intent, ClassLoader loader) {
    try {
      return matcher.test(received(intent, loader));
    } catch (RuntimeException e) {
      System.err.println("[apksim] service plugin matcher failed: " + e);
      return false;
    }
  }

  // ---- PackageManager ----

  /** The package as FLAGS asks for it, or null. A copy, as the system gives out. */
  public static PackageInfo find(String name, long flags) {
    PackageInfo from = packages.get(name);
    if (from == null) return null;
    PackageInfo to = new PackageInfo();
    to.packageName = from.packageName;
    to.versionName = from.versionName;
    to.setLongVersionCode(from.getLongVersionCode());
    to.versionCode = (int) from.getLongVersionCode();
    to.applicationInfo = from.applicationInfo;
    if ((flags & PackageManager.GET_ACTIVITIES) != 0) to.activities = from.activities;
    if ((flags & PackageManager.GET_PROVIDERS) != 0) to.providers = from.providers;
    if ((flags & PackageManager.GET_SERVICES) != 0) {
      List<ServiceInfo> own = new ArrayList<>();
      for (ServiceInfo s : services.values()) if (s.packageName.equals(name)) own.add(s);
      if (!own.isEmpty()) to.services = own.toArray(new ServiceInfo[0]);
    }
    if ((flags & PackageManager.GET_PERMISSIONS) != 0) {
      to.requestedPermissions = from.requestedPermissions;
      to.requestedPermissionsFlags = from.requestedPermissionsFlags;
    }
    if ((flags & PackageManager.GET_SIGNATURES) != 0) to.signatures = from.signatures;
    return to;
  }

  public static String[] names() { return packages.keySet().toArray(new String[0]); }

  /** DER certificates. */
  public static Object[] certificates(String name) {
    PackageInfo info = packages.get(name);
    if (info == null || info.signatures == null) return new Object[0];
    return Arrays.stream(info.signatures).map(Signature::toByteArray).toArray();
  }

  public static ServiceInfo service(ComponentName name) { return services.get(name); }

  public static ActivityInfo activity(ComponentName name) {
    PackageInfo info = packages.get(name.getPackageName());
    if (info != null && info.activities != null) for (ActivityInfo a : info.activities) if (name.getClassName().equals(a.name)) return a;
    return null;
  }

  public static ProviderInfo provider(ComponentName name) {
    PackageInfo info = packages.get(name.getPackageName());
    if (info != null && info.providers != null) for (ProviderInfo p : info.providers) if (name.getClassName().equals(p.name)) return p;
    return null;
  }

  public static ProviderInfo provider(String authority) {
    for (PackageInfo info : packages.values()) {
      if (info.providers != null) for (ProviderInfo p : info.providers) {
        if (p.authority != null && Arrays.asList(p.authority.split(";")).contains(authority)) return p;
      }
    }
    return null;
  }

  /** What answers INTENT: the services whose matcher takes it, or the activity it names. */
  public static ResolveInfo[] resolve(Intent intent, boolean service, long flags) {
    List<ResolveInfo> found = new ArrayList<>();
    if (service) {
      for (Bound b : bound.values()) {
        ServiceInfo info = services.get(b.name);
        if (info.enabled && matches(b.matches, intent, b.loader)) found.add(resolved(info));
      }
      // One that only addPackage declares has no matcher: it is found by its name.
      ServiceInfo named = intent.getComponent() == null || bound.containsKey(intent.getComponent()) ? null : services.get(intent.getComponent());
      if (named != null && named.enabled) found.add(resolved(named));
    } else if (intent.getComponent() != null) {
      ActivityInfo info = activity(intent.getComponent());
      if (info != null && info.enabled) found.add(resolved(info));
    } else {
      for (ResolveInfo r : answering) {
        if ((flags & PackageManager.MATCH_DEFAULT_ONLY) != 0 && !r.filter.hasCategory(Intent.CATEGORY_DEFAULT)) continue;
        boolean asked = intent.getPackage() == null || intent.getPackage().equals(r.activityInfo.packageName);
        // Once, whichever of its filters take it.
        boolean has = found.stream().anyMatch(f -> f.activityInfo.packageName.equals(r.activityInfo.packageName) && f.activityInfo.name.equals(r.activityInfo.name));
        if (asked && !has && r.activityInfo.enabled && r.filter.match(null, intent, false, "apksim") >= 0) found.add(resolved(r.activityInfo));
      }
    }
    return found.toArray(new ResolveInfo[0]);
  }

  private static ResolveInfo resolved(ComponentInfo component) {
    ResolveInfo info = new ResolveInfo();
    if (component instanceof ServiceInfo s) info.serviceInfo = s;
    else info.activityInfo = (ActivityInfo) component;
    return info;
  }

  /** The class loader for a context of the package NAME, or null if no plugin has added it. */
  public static ClassLoader loader(String name) {
    List<ClassLoader> all = loaders.get(name);
    return all == null ? null : all.size() == 1 ? all.get(0) : joined.computeIfAbsent(name, n -> new Joined(all));
  }

  private static final Map<String, Joined> joined = new java.util.concurrent.ConcurrentHashMap<>();

  /** Of a package that several plugins added: the classes of each, the first one's before the next one's. */
  private static final class Joined extends ClassLoader {
    private final List<ClassLoader> all;

    Joined(List<ClassLoader> all) {
      super(Plugins.class.getClassLoader());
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
  }

  /** Those that LOADER is made of, or null when it is not one of several plugins' package. */
  public static ClassLoader[] parts(ClassLoader loader) {
    return loader instanceof Joined j ? j.all.toArray(new ClassLoader[0]) : null;
  }

  // ---- Services ----

  /** Null when no plugin's service takes INTENT. Otherwise its name and its binder, which is null for a refused bind. */
  public static Object[] bind(Intent intent) {
    for (Bound b : bound.values()) {
      if (!matches(b.matches, intent, b.loader)) continue;
      ServiceInfo info = services.get(b.name);
      if (!info.enabled) continue;
      if (info.permission != null && application.checkSelfPermission(info.permission) != PackageManager.PERMISSION_GRANTED)
        throw new SecurityException("Not allowed to bind to service " + b.name.flattenToShortString() + ": requires " + info.permission);
      return new Object[] {b.name, b.handler.onBind(received(intent, b.loader))};
    }
    return null;
  }

  private static Application application;

  public static IBinder system(String name) { return system.get(name); }

  private static final Map<Class<?>, Function<Context, ?>> wearManagers = new HashMap<>();

  public static Object wearManager(Context context, Class<?> type) {
    Function<Context, ?> manager = wearManagers.get(type);
    return manager == null ? null : manager.apply(context);
  }

  // ---- Activities ----

  /** Whether a plugin answers this start of another app's activity. ANSWER gets {code, data}, once. */
  public static boolean start(Activity from, Intent intent, boolean forResult, Consumer<Object[]> answer) {
    for (Screen s : screens) {
      if (!matches(s.matches, intent, s.loader)) continue;
      AtomicBoolean answered = new AtomicBoolean();
      ActivityHandler.Result result = (code, data) -> {
        if (answered.compareAndSet(false, true)) answer.accept(new Object[] {code, data == null ? null : received(data, application.getClassLoader())});
      };
      // Android answers for an activity in a new task as cancelled when it starts, and never with what it says.
      if (forResult && (intent.getFlags() & Intent.FLAG_ACTIVITY_NEW_TASK) != 0) result.set(Activity.RESULT_CANCELED, null);
      new Handler(Looper.getMainLooper()).post(() -> {
        try {
          s.handler.onStart(from, received(intent, s.loader), result);
        } catch (Throwable e) {
          System.err.println("[apksim] service plugin activity failed: " + e);
          result.set(Activity.RESULT_CANCELED, null);
        }
      });
      return true;
    }
    if (forResult) for (Replies r : replies) {
      PluginContext.ActivityReply reply = r.handler.apply(received(intent, r.loader));
      if (reply == null) continue;
      answer.accept(new Object[] {reply.code(), reply.data() == null ? null : received(reply.data(), application.getClassLoader())});
      return true;
    }
    return false;
  }

  // ---- Commands ----

  /** The answer to a control command, or null if it is no plugin's. */
  public static String command(String verb, String arg) {
    String said;
    try {
      if (verb.equals("plugin")) {
        String[] words = arg.trim().split("\\s+");
        CommandHandler handler = commands.get(words[0]);
        if (handler == null) return null;
        said = handler.run(Arrays.copyOfRange(words, 1, words.length));
        if (said == null) said = "ok";
      } else {
        Function<String, String> handler = controls.get(verb);
        if (handler == null) return null;
        said = handler.apply(arg);
      }
    } catch (Throwable e) {
      said = "error: " + e;
    }
    return said == null || said.indexOf('\n') >= 0 || said.indexOf('\r') >= 0 ? "error: expected a single line from " + verb : said;
  }

  private static final class Registration implements PluginContext {
    private final Application app;
    private final String id;
    private final ClassLoader loader;
    private final Function<Object, Object> control;
    boolean installing = true;

    Registration(Application app, String id, ClassLoader loader, Function<Object, Object> control) {
      this.control = control;
      this.app = app;
      this.id = id;
      this.loader = loader;
      application = app;
    }

    private void check() {
      if (!installing) throw new IllegalStateException("plugins register in onInstall");
    }

    @Override public Application application() { return app; }

    private ApplicationInfo application(String pkg) {
      PackageInfo known = packages.get(pkg);
      if (known != null) return known.applicationInfo;
      ApplicationInfo info = new ApplicationInfo();
      info.packageName = pkg;
      info.enabled = true;
      return info;
    }

    /** A second one of the same name adds to the first, so that the parts of a plugin, and several plugins, can each name what they have. */
    @Override public void addPackage(PackageInfo info, List<ResolveInfo> list) {
      check();
      String name = Objects.requireNonNull(info.packageName);
      if (name.equals(app.getPackageName())) throw new IllegalArgumentException("the app's own package: " + name);
      if (info.applicationInfo == null) info.applicationInfo = application(name);
      if (info.activities != null) for (ActivityInfo a : info.activities) belongs(a, info);
      if (info.providers != null) for (ProviderInfo p : info.providers) belongs(p, info);
      List<ClassLoader> from = loaders.computeIfAbsent(name, n -> new ArrayList<>());
      if (!from.contains(loader)) from.add(loader);
      PackageInfo old = packages.putIfAbsent(name, info);
      if (old != null) {
        if (info.getLongVersionCode() > old.getLongVersionCode()) {
          old.setLongVersionCode(info.getLongVersionCode());
          if (info.versionName != null) old.versionName = info.versionName;
        }
        if (old.applicationInfo != info.applicationInfo) {
          if (old.applicationInfo.uid == 0) old.applicationInfo.uid = info.applicationInfo.uid;
          old.applicationInfo.flags |= info.applicationInfo.flags;
        }
        if (old.signatures == null || old.signatures.length == 0) old.signatures = info.signatures;
        permissions(old, info);
        if (info.activities != null) old.activities = joined(old.activities, info.activities);
        if (info.providers != null) old.providers = joined(old.providers, info.providers);
      }
      if (info.services != null) for (ServiceInfo s : info.services) {
        belongs(s, info);
        add(s);
      }
      if (list == null) return;
      for (ResolveInfo r : list) {
        if (r == null) continue;
        if (r.serviceInfo != null) {
          belongs(r.serviceInfo, info);
          add(r.serviceInfo);
        }
        if (r.activityInfo == null) continue;
        belongs(r.activityInfo, info);
        PackageInfo all = packages.get(name);
        if (activity(new ComponentName(r.activityInfo.packageName, r.activityInfo.name)) == null) all.activities = joined(all.activities, new ActivityInfo[] {r.activityInfo});
        if (r.filter != null) answering.add(r);
      }
    }

    /** Those of both, each once: granted where either says so. */
    private static void permissions(PackageInfo to, PackageInfo more) {
      if (more.requestedPermissions == null) return;
      Map<String, Integer> all = new LinkedHashMap<>();
      for (PackageInfo one : new PackageInfo[] {to, more}) {
        if (one.requestedPermissions == null) continue;
        int[] flags = one.requestedPermissionsFlags;
        for (int i = 0; i < one.requestedPermissions.length; i++)
          all.merge(one.requestedPermissions[i], flags != null && i < flags.length ? flags[i] : 0, (a, b) -> a | b);
      }
      to.requestedPermissions = all.keySet().toArray(new String[0]);
      to.requestedPermissionsFlags = all.values().stream().mapToInt(i -> i).toArray();
    }

    private static void belongs(ComponentInfo component, PackageInfo info) {
      if (component.packageName == null) component.packageName = info.packageName;
      if (component.applicationInfo == null) component.applicationInfo = info.applicationInfo;
    }

    private static <T> T[] joined(T[] first, T[] second) {
      if (first == null) return second;
      T[] all = Arrays.copyOf(first, first.length + second.length);
      System.arraycopy(second, 0, all, first.length, second.length);
      return all;
    }

    private void add(ServiceInfo service) {
      if (service.applicationInfo == null) service.applicationInfo = application(service.packageName);
      services.put(new ComponentName(service.packageName, service.name), service);
    }

    @Override public void addBoundService(ComponentName name, Predicate<Intent> matcher, BoundServiceHandler handler) {
      check();
      if (bound.putIfAbsent(name, new Bound(name, Objects.requireNonNull(matcher), Objects.requireNonNull(handler), loader)) != null)
        throw new IllegalArgumentException("duplicate plugin service " + name);
      if (services.containsKey(name)) return;
      ServiceInfo info = new ServiceInfo();
      info.packageName = name.getPackageName();
      info.name = name.getClassName();
      info.exported = info.enabled = true;
      add(info);
    }

    @Override public void addActivity(Predicate<Intent> matcher, ActivityHandler handler) {
      check();
      screens.add(new Screen(Objects.requireNonNull(matcher), Objects.requireNonNull(handler), loader));
    }

    @Override public void addActivityResultHandler(Function<Intent, ActivityReply> handler) {
      check();
      replies.add(new Replies(Objects.requireNonNull(handler), loader));
    }

    @Override public void addCommand(CommandHandler handler) {
      check();
      if (commands.putIfAbsent(id, Objects.requireNonNull(handler)) != null) throw new IllegalArgumentException("one command handler per plugin");
    }

    @Override public void addControlCommand(String verb, Function<String, String> handler) {
      check();
      if (!verb.matches("[a-z][a-z0-9.-]*") || controls.putIfAbsent(verb, Objects.requireNonNull(handler)) != null)
        throw new IllegalArgumentException("invalid or duplicate command " + verb);
    }

    @Override public void addSystemService(String name, IBinder service) {
      check();
      if (name.equals("healthconnect") || name.equals("webviewupdate")) throw new IllegalArgumentException(name + " is apksim's own");
      if (system.putIfAbsent(name, Objects.requireNonNull(service)) != null)
        throw new IllegalArgumentException("another plugin has the system service " + name);
    }

    @Override public <T> void addWearManager(Class<T> type, Function<Context, T> manager) {
      check();
      if (type.getClassLoader() == loader) throw new IllegalArgumentException("the app has no " + type.getName() + ": name its package in shares");
      if (wearManagers.putIfAbsent(type, Objects.requireNonNull(manager)) != null)
        throw new IllegalArgumentException("another plugin has the Wear SDK manager " + type.getName());
    }

    @Override public String command(String... args) {
      if (args.length == 0) throw new IllegalArgumentException("no command");
      String said = (String) control.apply(String.join(" ", args));
      if (said.startsWith("error:")) throw new IllegalStateException(said);
      return said;
    }

    @Override public dev.apksim.plugin.PortablePlugin.Registry portable() {
      throw new UnsupportedOperationException("a PortablePlugin in a plugin with art=dex: leave that line out, it runs on the host on both engines");
    }

    @Override public void addTileRenderer(TileRenderer renderer) {
      throw new UnsupportedOperationException("a tile renderer in a plugin with art=dex");
    }
  }
}

package dev.apksim.artguest;

import android.app.Activity;
import android.app.Application;
import android.content.ComponentName;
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
import dalvik.system.InMemoryDexClassLoader;
import dev.apksim.plugin.ActivityHandler;
import dev.apksim.plugin.ApksimPlugin;
import dev.apksim.plugin.BoundServiceHandler;
import dev.apksim.plugin.CommandHandler;
import dev.apksim.plugin.PluginContext;
import dev.apksim.plugin.TileRenderer;
import java.nio.ByteBuffer;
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
 * The guest half of plugins with {@code art=dex} (GuestPlugins.java is the engine's). It runs in the app's VM, in a class loader below
 * the app's own, and each plugin in one below this one. The app reaches a plugin's classes only through a context of its package.
 */
public final class Plugins {
  private record Plugin(String id, ApksimPlugin instance) {}
  private record Bound(ComponentName name, Predicate<Intent> matches, BoundServiceHandler handler) {}
  private record Screen(Predicate<Intent> matches, ActivityHandler handler) {}

  private static final List<Plugin> plugins = new ArrayList<>();
  private static final Map<String, PackageInfo> packages = new LinkedHashMap<>();
  private static final Map<String, ClassLoader> loaders = new HashMap<>();
  private static final Map<ComponentName, ServiceInfo> services = new LinkedHashMap<>();
  private static final Map<ComponentName, Bound> bound = new LinkedHashMap<>();
  private static final List<Screen> screens = new ArrayList<>();
  private static final List<Function<Intent, PluginContext.ActivityReply>> replies = new ArrayList<>();
  private static final Map<String, CommandHandler> commands = new HashMap<>();
  private static final Map<String, Function<String, String>> controls = new HashMap<>();
  private static final Map<String, IBinder> system = new java.util.concurrent.ConcurrentHashMap<>();

  private Plugins() {}

  /** One plugin, before the app's providers and Application.onCreate. CODE is its JAR's DEX files. */
  public static void install(Application app, String id, String type, ByteBuffer[] code) throws Exception {
    ClassLoader loader = new InMemoryDexClassLoader(code, Plugins.class.getClassLoader());
    Class<?> entry = loader.loadClass(type);
    if (entry.getClassLoader() != loader) throw new IllegalArgumentException("the app or the plugin API has a class of this name");
    ApksimPlugin plugin = (ApksimPlugin) entry.getConstructor().newInstance();
    plugins.add(new Plugin(id, plugin)); // closed after a partial installation too
    Registration registration = new Registration(app, id, loader);
    try {
      plugin.onInstall(registration);
    } finally {
      registration.installing = false;
    }
  }

  /** The end of the run or of a test, the last plugin first. */
  public static void close() {
    for (int i = plugins.size() - 1; i >= 0; i--) {
      try {
        plugins.get(i).instance.close();
      } catch (Throwable e) {
        System.err.println("[apksim] service plugin cleanup failed: " + e);
      }
    }
    plugins.clear();
  }

  private static boolean matches(Predicate<Intent> matcher, Intent intent) {
    try {
      return matcher.test(new Intent(intent));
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
  public static ResolveInfo[] resolve(Intent intent, boolean service) {
    List<ResolveInfo> found = new ArrayList<>();
    if (service) {
      for (Bound b : bound.values()) {
        ServiceInfo info = services.get(b.name);
        if (info.enabled && matches(b.matches, intent)) found.add(resolved(info));
      }
    } else if (intent.getComponent() != null) {
      ActivityInfo info = activity(intent.getComponent());
      if (info != null && info.enabled) found.add(resolved(info));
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
  public static ClassLoader loader(String name) { return loaders.get(name); }

  // ---- Services ----

  /** Null when no plugin's service takes INTENT. Otherwise its name and its binder, which is null for a refused bind. */
  public static Object[] bind(Intent intent) {
    for (Bound b : bound.values()) {
      if (!matches(b.matches, intent)) continue;
      ServiceInfo info = services.get(b.name);
      if (!info.enabled) continue;
      if (info.permission != null && application.checkSelfPermission(info.permission) != PackageManager.PERMISSION_GRANTED)
        throw new SecurityException("Not allowed to bind to service " + b.name.flattenToShortString() + ": requires " + info.permission);
      return new Object[] {b.name, b.handler.onBind(new Intent(intent))};
    }
    return null;
  }

  private static Application application;

  public static IBinder system(String name) { return system.get(name); }

  // ---- Activities ----

  /** Whether a plugin answers this start of another app's activity. ANSWER gets {code, data}, once. */
  public static boolean start(Activity from, Intent intent, boolean forResult, Consumer<Object[]> answer) {
    for (Screen s : screens) {
      if (!matches(s.matches, intent)) continue;
      AtomicBoolean answered = new AtomicBoolean();
      ActivityHandler.Result result = (code, data) -> {
        if (answered.compareAndSet(false, true)) answer.accept(new Object[] {code, data == null ? null : new Intent(data)});
      };
      // Android answers for an activity in a new task as cancelled when it starts, and never with what it says.
      if (forResult && (intent.getFlags() & Intent.FLAG_ACTIVITY_NEW_TASK) != 0) result.set(Activity.RESULT_CANCELED, null);
      new Handler(Looper.getMainLooper()).post(() -> {
        try {
          s.handler.onStart(from, new Intent(intent), result);
        } catch (Throwable e) {
          System.err.println("[apksim] service plugin activity failed: " + e);
          result.set(Activity.RESULT_CANCELED, null);
        }
      });
      return true;
    }
    if (forResult) for (Function<Intent, PluginContext.ActivityReply> handler : replies) {
      PluginContext.ActivityReply reply = handler.apply(new Intent(intent));
      if (reply == null) continue;
      answer.accept(new Object[] {reply.code(), reply.data()});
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
    boolean installing = true;

    Registration(Application app, String id, ClassLoader loader) {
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

    /** A second one of the same name adds to the first, so that the parts of a plugin can each name what they have. */
    @Override public void addPackage(PackageInfo info, List<ResolveInfo> list) {
      check();
      String name = Objects.requireNonNull(info.packageName);
      if (name.equals(app.getPackageName())) throw new IllegalArgumentException("the app's own package: " + name);
      if (info.applicationInfo == null) info.applicationInfo = application(name);
      if (info.activities != null) for (ActivityInfo a : info.activities) belongs(a, info);
      if (info.providers != null) for (ProviderInfo p : info.providers) belongs(p, info);
      PackageInfo old = packages.putIfAbsent(name, info);
      if (old == null) {
        loaders.put(name, loader);
      } else if (loaders.get(name) != loader) {
        throw new IllegalArgumentException("another plugin has the package " + name);
      } else {
        if (info.getLongVersionCode() > old.getLongVersionCode()) {
          old.setLongVersionCode(info.getLongVersionCode());
          if (info.versionName != null) old.versionName = info.versionName;
        }
        if (old.signatures == null) old.signatures = info.signatures;
        if (info.requestedPermissions != null) {
          old.requestedPermissions = info.requestedPermissions;
          old.requestedPermissionsFlags = info.requestedPermissionsFlags;
        }
        if (info.activities != null) old.activities = joined(old.activities, info.activities);
        if (info.providers != null) old.providers = joined(old.providers, info.providers);
      }
      if (info.services != null) for (ServiceInfo s : info.services) add(s);
      if (list != null) for (ResolveInfo r : list) if (r != null && r.serviceInfo != null) add(r.serviceInfo);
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
      if (bound.putIfAbsent(name, new Bound(name, Objects.requireNonNull(matcher), Objects.requireNonNull(handler))) != null)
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
      screens.add(new Screen(Objects.requireNonNull(matcher), Objects.requireNonNull(handler)));
    }

    @Override public void addActivityResultHandler(Function<Intent, ActivityReply> handler) {
      check();
      replies.add(Objects.requireNonNull(handler));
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

    @Override public dev.apksim.plugin.PortablePlugin.Registry portable() {
      throw new UnsupportedOperationException("a PortablePlugin in a plugin with art=dex: leave that line out, it runs on the host on both engines");
    }

    @Override public void addTileRenderer(TileRenderer renderer) {
      throw new UnsupportedOperationException("a tile renderer in a plugin with art=dex");
    }
  }
}

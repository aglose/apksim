package dev.apksim;

import static org.robolectric.Shadows.shadowOf;

import android.app.Activity;
import android.app.Application;
import android.content.ComponentName;
import android.content.ContentProvider;
import android.content.Intent;
import android.content.pm.PackageInfo;
import android.content.pm.ProviderInfo;
import android.content.pm.ResolveInfo;
import android.location.Location;
import android.os.IBinder;
import dev.apksim.plugin.ActivityResultHandler;
import dev.apksim.plugin.ApksimPlugin;
import dev.apksim.plugin.BoundServiceHandler;
import dev.apksim.plugin.CommandHandler;
import dev.apksim.plugin.PluginContext;
import java.io.File;
import java.io.IOException;
import java.io.InputStream;
import java.net.URL;
import java.net.URLClassLoader;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.ArrayList;
import java.util.Collections;
import java.util.Comparator;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.Properties;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.CopyOnWriteArrayList;
import java.util.function.Consumer;
import java.util.function.Function;
import java.util.function.Predicate;
import java.util.function.Supplier;
import java.util.jar.JarEntry;
import java.util.jar.JarFile;
import org.robolectric.shadows.ShadowContentResolver;
import org.robolectric.shadows.ShadowPackageManager;

/**
 * Opt-in plugin loader and runtime hook dispatcher.
 *
 * <p>Every hook site in core guards on {@link #ACTIVE}, which is a {@code static final boolean}
 * that is {@code false} unless {@code --plugin} was explicitly passed (and {@code --plugin}
 * launches always opt out of the standby pool). When {@link #ACTIVE} is {@code false}, no plugin
 * jars are opened, no plugin classes are loaded, and JIT folds away every hook check.
 */
public final class Plugins {
  /** True only when one or more plugins were explicitly activated via {@code --plugin}. */
  public static final boolean ACTIVE = hasPluginsProperty();

  private static final String DESCRIPTOR_PATH = "META-INF/apksim-plugin.properties";

  private static boolean hasPluginsProperty() {
    String prop = System.getProperty("apksim.plugins");
    return prop != null && !prop.trim().isEmpty();
  }

  private record LoadedPlugin(
      String id,
      Path jar,
      URLClassLoader loader,
      ApksimPlugin instance,
      boolean frameworkShadows,
      List<String[]> shadows,
      List<String> appPackagePrefixes) {}

  private static volatile boolean loaded;
  private static final List<LoadedPlugin> LOADED = new ArrayList<>();
  private static final Map<String, Supplier<IBinder>> SYSTEM_SERVICES = new ConcurrentHashMap<>();
  private static final List<Function<Intent, ComponentName>> START_SERVICE_HANDLERS = new CopyOnWriteArrayList<>();
  private static final List<Predicate<Intent>> BROADCAST_INTERCEPTORS = new CopyOnWriteArrayList<>();
  private static final List<ActivityResultHandler> ACTIVITY_RESULT_HANDLERS = new CopyOnWriteArrayList<>();
  private static final Map<String, CommandHandler> COMMANDS = new ConcurrentHashMap<>();
  private static final List<Consumer<Location>> LOCATION_OBSERVERS = new CopyOnWriteArrayList<>();
  private static final List<ResolveInfo> EXTRA_ACTIVITIES = new CopyOnWriteArrayList<>();
  private static final List<ResolveInfo> EXTRA_SERVICES = new CopyOnWriteArrayList<>();
  private static final Map<String, PackageInfo> INSTALLED_PACKAGES = new ConcurrentHashMap<>();
  private static volatile boolean hasAppPackagePrefixes;
  private static volatile Application currentApp;
  private static volatile boolean shutdownCalled;

  private Plugins() {}

  /** Loads all explicitly activated plugin jars in isolated child {@link URLClassLoader}s. */
  public static synchronized void ensureLoaded() {
    if (!ACTIVE || loaded) return;
    loaded = true;
    String raw = System.getProperty("apksim.plugins", "");
    String[] entries = raw.split(java.util.regex.Pattern.quote(File.pathSeparator));
    List<LoadedPlugin> list = new ArrayList<>();
    for (String entry : entries) {
      String trimmed = entry.trim();
      if (trimmed.isEmpty()) continue;
      Path jar = Path.of(trimmed);
      if (!Files.isRegularFile(jar)) {
        throw new IllegalStateException("Plugin jar not found: " + jar);
      }
      list.add(loadOne(jar));
    }
    list.sort(Comparator.comparingInt((LoadedPlugin p) -> p.instance.order()).thenComparing(LoadedPlugin::id));
    LOADED.addAll(list);
    for (LoadedPlugin p : LOADED) {
      if (!p.appPackagePrefixes.isEmpty()) {
        hasAppPackagePrefixes = true;
        break;
      }
    }
    if (!Boolean.getBoolean("apksim.quiet") && !LOADED.isEmpty()) {
      StringBuilder sb = new StringBuilder("[apksim] plugins:");
      for (LoadedPlugin p : LOADED) sb.append(' ').append(p.id);
      System.err.println(sb);
    }
  }

  private static LoadedPlugin loadOne(Path jar) {
    Properties props = new Properties();
    try (JarFile jf = new JarFile(jar.toFile())) {
      JarEntry je = jf.getJarEntry(DESCRIPTOR_PATH);
      if (je == null) {
        throw new IllegalStateException("Plugin jar missing " + DESCRIPTOR_PATH + ": " + jar);
      }
      try (InputStream in = jf.getInputStream(je)) {
        props.load(in);
      }
    } catch (IOException e) {
      throw new IllegalStateException("Failed to read plugin descriptor from " + jar, e);
    }
    String id = props.getProperty("id", "").trim();
    String clsName = props.getProperty("class", "").trim();
    if (id.isEmpty() || clsName.isEmpty()) {
      throw new IllegalStateException("Plugin descriptor must define 'id' and 'class': " + jar);
    }
    boolean fwShadows = Boolean.parseBoolean(props.getProperty("frameworkShadows", "false").trim());
    List<String[]> shadows = parseShadows(props.getProperty("shadows", ""));
    List<String> appPrefixes = parseAppPackages(props.getProperty("appPackages", ""));

    List<URL> urls = new ArrayList<>();
    try {
      urls.add(jar.toUri().toURL());
      Path libDir = jar.getParent() != null ? jar.getParent().resolve("lib") : null;
      if (libDir != null && Files.isDirectory(libDir)) {
        try (var stream = Files.list(libDir)) {
          List<Path> jars = stream.filter(p -> p.getFileName().toString().endsWith(".jar"))
              .sorted().toList();
          for (Path dep : jars) urls.add(dep.toUri().toURL());
        }
      }
    } catch (IOException e) {
      throw new IllegalStateException("Failed to build classpath for plugin " + id, e);
    }

    URLClassLoader cl = new URLClassLoader("apksim-plugin-" + id, urls.toArray(URL[]::new),
        ClassLoader.getSystemClassLoader());
    try {
      Class<?> cls = Class.forName(clsName, true, cl);
      Object inst = cls.getDeclaredConstructor().newInstance();
      if (!(inst instanceof ApksimPlugin plugin)) {
        throw new IllegalStateException("Plugin class " + clsName + " does not implement ApksimPlugin");
      }
      return new LoadedPlugin(id, jar, cl, plugin, fwShadows, shadows, appPrefixes);
    } catch (ReflectiveOperationException e) {
      throw new IllegalStateException("Failed to instantiate plugin " + id + " (" + clsName + ")", e);
    }
  }

  private static List<String[]> parseShadows(String raw) {
    if (raw == null || raw.trim().isEmpty()) return List.of();
    List<String[]> out = new ArrayList<>();
    for (String item : raw.split(",")) {
      String t = item.trim();
      int eq = t.indexOf('=');
      if (eq <= 0 || eq >= t.length() - 1) continue;
      String target = t.substring(0, eq).trim();
      String rhs = t.substring(eq + 1).trim();
      String callNative = "0";
      int colon = rhs.lastIndexOf(':');
      if (colon > 0) {
        callNative = rhs.substring(colon + 1).trim();
        rhs = rhs.substring(0, colon).trim();
      }
      out.add(new String[] {target, rhs, callNative});
    }
    return List.copyOf(out);
  }

  private static List<String> parseAppPackages(String raw) {
    if (raw == null || raw.trim().isEmpty()) return List.of();
    List<String> out = new ArrayList<>();
    for (String item : raw.split(",")) {
      String t = item.trim().replace('.', '/');
      if (t.isEmpty()) continue;
      if (!t.endsWith("/")) t = t + "/";
      out.add(t);
    }
    return List.copyOf(out);
  }

  /** Registers framework shadows declared by plugins with {@code frameworkShadows=true}. */
  static void addFrameworkShadows(org.robolectric.internal.bytecode.ShadowMap.Builder builder) {
    if (!ACTIVE) return;
    ensureLoaded();
    for (LoadedPlugin p : LOADED) {
      if (!p.frameworkShadows) continue;
      for (String[] s : p.shadows) {
        org.robolectric.internal.bytecode.LazyShadows.add(builder, s[0], s[1], "1".equals(s[2]));
      }
    }
  }

  /**
   * Serves {@code .class} bytes for prefixes declared in a plugin's {@code appPackages} descriptor
   * property so {@link AppClasses} exposes them to translated APK code.
   */
  static byte[] appClassBytes(String internalName) {
    if (!ACTIVE || !hasAppPackagePrefixes || internalName == null) return null;
    for (LoadedPlugin p : LOADED) {
      for (String prefix : p.appPackagePrefixes) {
        if (internalName.startsWith(prefix)) {
          // Use findResource (not getResourceAsStream) so lookup never delegates back to the
          // parent classloader's AppClasses URL and recurses into appClassBytes.
          URL url = p.loader.findResource(internalName + ".class");
          if (url == null) continue;
          try (InputStream in = url.openStream()) {
            return in.readAllBytes();
          } catch (IOException e) {
            return null;
          }
        }
      }
    }
    return null;
  }

  /** Called before manifest {@code ContentProvider}s and {@code Application.onCreate()}. */
  static void onInstall(Application app) {
    if (!ACTIVE) return;
    ensureLoaded();
    currentApp = app;
    for (LoadedPlugin p : LOADED) {
      try {
        p.instance.onInstall(contextFor(p, app));
      } catch (Exception e) {
        throw new IllegalStateException("Plugin " + p.id + " onInstall failed", e);
      }
    }
  }

  /** Called after {@code Application.onCreate()} and before the first {@code Activity}. */
  static void onAppCreated(Application app) {
    if (!ACTIVE) return;
    currentApp = app;
    for (LoadedPlugin p : LOADED) {
      try {
        p.instance.onAppCreated(contextFor(p, app));
      } catch (Exception e) {
        throw new IllegalStateException("Plugin " + p.id + " onAppCreated failed", e);
      }
    }
  }

  /** Called on each Host main-loop cycle. */
  static void onCycle(long wallNowMs, long elapsedNowMs) {
    if (!ACTIVE || LOADED.isEmpty()) return;
    for (LoadedPlugin p : LOADED) {
      try {
        p.instance.onCycle(wallNowMs, elapsedNowMs);
      } catch (RuntimeException e) {
        System.err.println("[apksim] plugin " + p.id + " onCycle failed: " + e);
      }
    }
  }

  /** Called between {@code --instrument} tests. */
  static void onReset() {
    if (!ACTIVE) return;
    for (LoadedPlugin p : LOADED) {
      try {
        p.instance.onReset();
      } catch (RuntimeException e) {
        System.err.println("[apksim] plugin " + p.id + " onReset failed: " + e);
      }
    }
    SYSTEM_SERVICES.clear();
    START_SERVICE_HANDLERS.clear();
    BROADCAST_INTERCEPTORS.clear();
    ACTIVITY_RESULT_HANDLERS.clear();
    COMMANDS.clear();
    LOCATION_OBSERVERS.clear();
    EXTRA_ACTIVITIES.clear();
    EXTRA_SERVICES.clear();
    ExternalBinders.resetPlugins();
    currentApp = null;
  }

  /** Called on clean shutdown. */
  static void onShutdown() {
    if (!ACTIVE || shutdownCalled) return;
    shutdownCalled = true;
    for (int i = LOADED.size() - 1; i >= 0; i--) {
      LoadedPlugin p = LOADED.get(i);
      try {
        p.instance.onShutdown();
      } catch (RuntimeException e) {
        System.err.println("[apksim] plugin " + p.id + " onShutdown failed: " + e);
      }
    }
  }

  /** Lazy system Binder lookup from {@link LazyBinderServices#onMiss(String)}. */
  static IBinder systemService(String name) {
    if (!ACTIVE || name == null) return null;
    Supplier<IBinder> s = SYSTEM_SERVICES.get(name);
    return s == null ? null : s.get();
  }

  /** External {@code startService} hook from {@link BackgroundWork}. */
  static ComponentName startService(Intent intent) {
    if (!ACTIVE || intent == null || START_SERVICE_HANDLERS.isEmpty()) return null;
    for (Function<Intent, ComponentName> h : START_SERVICE_HANDLERS) {
      ComponentName cn = h.apply(intent);
      if (cn != null) return cn;
    }
    return null;
  }

  /** Broadcast interceptor hook; returns {@code true} if a plugin consumed the broadcast. */
  static boolean interceptBroadcast(Intent intent) {
    if (!ACTIVE || intent == null || BROADCAST_INTERCEPTORS.isEmpty()) return false;
    for (Predicate<Intent> interceptor : BROADCAST_INTERCEPTORS) {
      try {
        if (interceptor.test(intent)) return true;
      } catch (RuntimeException e) {
        System.err.println("[apksim] plugin broadcast interceptor failed: " + e);
      }
    }
    return false;
  }

  /** External {@code startActivityForResult} hook from {@link ActivityResults}. */
  static boolean handleActivityResult(
      Activity requester, Intent intent, ActivityResultHandler.ResultCallback callback) {
    if (!ACTIVE || intent == null || ACTIVITY_RESULT_HANDLERS.isEmpty()) return false;
    for (ActivityResultHandler h : ACTIVITY_RESULT_HANDLERS) {
      try {
        if (h.handle(requester, intent, callback)) return true;
      } catch (RuntimeException e) {
        System.err.println("[apksim] plugin activity result handler failed: " + e);
      }
    }
    return false;
  }

  /** Dispatches a control command if a plugin registered {@code args[0]}; returns null otherwise. */
  static String runCommand(String[] args) throws Exception {
    if (!ACTIVE || args == null || args.length == 0) return null;
    if ("plugins".equals(args[0])) {
      List<String> ids = new ArrayList<>();
      for (LoadedPlugin p : LOADED) ids.add(p.id);
      List<String> cmds = new ArrayList<>(COMMANDS.keySet());
      Collections.sort(cmds);
      return "plugins=" + String.join(",", ids) + " commands=" + String.join(",", cmds);
    }
    if (COMMANDS.isEmpty()) return null;
    CommandHandler handler = COMMANDS.get(args[0]);
    if (handler == null) return null;
    return handler.handle(args);
  }

  /** Notifies registered location observers when {@link LocationSim} emits a fix. */
  static void onLocation(Location location) {
    if (!ACTIVE || location == null || LOCATION_OBSERVERS.isEmpty()) return;
    for (Consumer<Location> observer : LOCATION_OBSERVERS) {
      try {
        observer.accept(new Location(location));
      } catch (RuntimeException e) {
        System.err.println("[apksim] plugin location observer failed: " + e);
      }
    }
  }

  /** Returns synthetic {@link ResolveInfo} services added via {@link PluginContext#addPackage}. */
  public static List<ResolveInfo> extraServices(Intent intent) {
    if (!ACTIVE || EXTRA_SERVICES.isEmpty() || intent == null) return List.of();
    List<ResolveInfo> out = null;
    String targetPkg = intent.getPackage();
    ComponentName cn = intent.getComponent();
    for (ResolveInfo ri : EXTRA_SERVICES) {
      if (ri.serviceInfo == null) continue;
      if (cn != null) {
        if (!cn.getPackageName().equals(ri.serviceInfo.packageName)
            || !cn.getClassName().equals(ri.serviceInfo.name)) continue;
      } else if (targetPkg != null && !targetPkg.equals(ri.serviceInfo.packageName)) {
        continue;
      }
      if (ri.filter != null && ri.filter.match(null, intent, false, "apksim") < 0) continue;
      if (out == null) out = new ArrayList<>(2);
      out.add(ri);
    }
    return out == null ? List.of() : out;
  }

  private static Map<String, String> optionsFor(String id) {
    String prefix = "apksim.pluginOpt." + id + ".";
    Map<String, String> out = new LinkedHashMap<>();
    for (String key : System.getProperties().stringPropertyNames()) {
      if (key.startsWith(prefix)) {
        out.put(key.substring(prefix.length()), System.getProperty(key));
      }
    }
    return Collections.unmodifiableMap(out);
  }

  private static Path stateDirFor(String id) {
    String state = System.getProperty("apksim.state");
    if (state == null || state.isEmpty()) state = System.getProperty("apksim.cacheRoot", ".");
    Path dir = Path.of(state, "plugin-state", id);
    try {
      Files.createDirectories(dir);
    } catch (IOException ignored) {
    }
    return dir;
  }

  private static PluginContext contextFor(LoadedPlugin p, Application app) {
    Map<String, String> opts = optionsFor(p.id);
    Path stateDir = stateDirFor(p.id);
    return new PluginContext() {
      @Override
      public void addSystemService(String name, Supplier<IBinder> supplier) {
        if (name == null || supplier == null) throw new IllegalArgumentException("name and supplier required");
        SYSTEM_SERVICES.put(name, supplier);
      }

      @Override
      public void addBoundService(Predicate<Intent> matcher, BoundServiceHandler handler) {
        ExternalBinders.register(null, matcher, handler, true);
      }

      @Override
      public void addBoundService(ComponentName component, Predicate<Intent> matcher, BoundServiceHandler handler) {
        ExternalBinders.register(component, matcher, handler, true);
      }

      @Override
      public void addStartServiceHandler(Function<Intent, ComponentName> handler) {
        if (handler != null) START_SERVICE_HANDLERS.add(handler);
      }

      @Override
      public void addBroadcastInterceptor(Predicate<Intent> interceptor) {
        if (interceptor != null) BROADCAST_INTERCEPTORS.add(interceptor);
      }

      @Override
      public void addContentProvider(String authority, ContentProvider provider) {
        if (authority == null || provider == null) throw new IllegalArgumentException("authority and provider required");
        ProviderInfo info = new ProviderInfo();
        info.authority = authority;
        info.name = provider.getClass().getName();
        info.packageName = app.getPackageName();
        info.exported = true;
        info.enabled = true;
        provider.attachInfo(app, info);
        ShadowContentResolver.registerProviderInternal(authority, provider);
      }

      @Override
      public void addActivityResultHandler(ActivityResultHandler handler) {
        if (handler != null) ACTIVITY_RESULT_HANDLERS.add(handler);
      }

      @Override
      public void addPackage(PackageInfo info, List<ResolveInfo> activities, List<ResolveInfo> services) {
        ShadowPackageManager spm = shadowOf(app.getPackageManager());
        if (info != null && info.packageName != null) {
          PackageInfo existing = INSTALLED_PACKAGES.putIfAbsent(info.packageName, info);
          if (existing == null) {
            spm.installPackage(info);
          } else {
            // Merge signatures and higher version code without clobbering services registered by earlier plugins.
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
          EXTRA_ACTIVITIES.addAll(activities);
          for (ResolveInfo ri : activities) {
            if (ri.activityInfo != null && ri.filter != null) {
              ComponentName cn = new ComponentName(ri.activityInfo.packageName, ri.activityInfo.name);
              spm.addOrUpdateActivity(ri.activityInfo);
              spm.addIntentFilterForActivity(cn, ri.filter);
            }
          }
        }
        if (services != null) {
          EXTRA_SERVICES.addAll(services);
          for (ResolveInfo ri : services) {
            if (ri.serviceInfo != null) {
              ComponentName cn = new ComponentName(ri.serviceInfo.packageName, ri.serviceInfo.name);
              spm.addOrUpdateService(ri.serviceInfo);
              if (ri.filter != null) spm.addIntentFilterForService(cn, ri.filter);
            }
          }
        }
      }

      @Override
      public void addSystemFeature(String feature, int version) {
        if (feature == null || feature.isEmpty()) return;
        ShadowPackageManager spm = shadowOf(app.getPackageManager());
        spm.setSystemFeature(feature, true);
      }

      @Override
      public void addCommand(String name, CommandHandler handler) {
        if (name == null || handler == null) throw new IllegalArgumentException("name and handler required");
        COMMANDS.put(name, handler);
      }

      @Override
      public void addLocationObserver(Consumer<Location> observer) {
        if (observer != null) LOCATION_OBSERVERS.add(observer);
      }

      @Override
      public String deviceRole() {
        String role = System.getProperty("apksim.sceneRole");
        if (role != null && !role.isEmpty()) return role;
        try {
          return Device.current().kind();
        } catch (RuntimeException e) {
          return "phone";
        }
      }

      @Override
      public String scenePeerSocket() {
        return System.getProperty("apksim.scenePeerSocket");
      }

      @Override
      public Application application() {
        return app;
      }

      @Override
      public Path stateDir() {
        return stateDir;
      }

      @Override
      public Map<String, String> options() {
        return opts;
      }

      @Override
      public long currentTimeMillis() {
        return SimClock.currentTimeMillis();
      }
    };
  }
}

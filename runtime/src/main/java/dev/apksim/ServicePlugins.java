package dev.apksim;

import android.app.Application;
import android.content.ComponentName;
import android.content.Intent;
import android.content.pm.PackageInfo;
import android.content.pm.ResolveInfo;
import dev.apksim.plugin.ApksimPlugin;
import dev.apksim.plugin.BoundServiceHandler;
import dev.apksim.plugin.PluginContext;
import dev.apksim.plugin.TileRenderer;
import java.io.IOException;
import java.net.URL;
import java.net.URLClassLoader;
import java.nio.file.Path;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.HashSet;
import java.util.List;
import java.util.Map;
import java.util.Objects;
import java.util.Properties;
import java.util.Set;
import java.util.function.Predicate;
import java.util.jar.JarFile;

/** Explicit local service JARs. No class path changes, scanning or plugin code on an ordinary launch. */
final class ServicePlugins {
  private static final String DESCRIPTOR = "META-INF/apksim-plugin.properties";
  private record Spec(String id, String entry, URL jar, boolean lasting) {}
  private static final List<Spec> specs = new ArrayList<>();
  private static final List<AutoCloseable> active = new ArrayList<>();
  /** The loaders of the plugins with lasting=true, by id. Open until the process ends, as the app may call into them at any time. */
  private static final Map<String, Loader> lasting = new HashMap<>();
  /** The services each of those registered for the test before. */
  private static final Map<String, Set<ComponentName>> lastingServices = new HashMap<>();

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
        specs.add(new Spec(id, entry, path.toUri().toURL(), lasts.equals("true")));
      } catch (IOException | IllegalArgumentException e) {
        throw new IOException("--plugin " + file + ": " + e.getMessage(), e);
      }
    }
    Standby.onHalt(ServicePlugins::closeAll);
  }

  // Share Android and the API by identity. Resolve private dependencies inside this JAR, never from
  // the app's DEX or a sibling. This is dependency isolation, not a security boundary.
  private static final class Loader extends URLClassLoader {
    Loader(URL jar) {
      super(new URL[] {jar}, ClassLoader.getPlatformClassLoader());
    }

    @Override protected Class<?> loadClass(String name, boolean resolve) throws ClassNotFoundException {
      if (name.startsWith("dev.apksim.plugin.") || platform(name)) {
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

  static synchronized void install(Application app) {
    if (!active.isEmpty()) throw new IllegalStateException("service plugins already installed");
    Set<ComponentName> components = new HashSet<>();
    for (Spec spec : specs) {
      try {
        Loader loader;
        if (spec.lasting) {
          loader = lasting.computeIfAbsent(spec.id, id -> new Loader(spec.jar));
        } else {
          loader = new Loader(spec.jar);
          active.add(loader);
        }
        Class<?> type = loader.loadClass(spec.entry);
        if (type.getClassLoader() != loader) throw new IllegalArgumentException("reserved plugin class");
        ApksimPlugin plugin = type.asSubclass(ApksimPlugin.class).getConstructor().newInstance();
        active.add(plugin);
        Context context = new Context(app, components, spec.lasting, active);
        try {
          plugin.onInstall(context);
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
  }

  static synchronized void closeAll() {
    if (!active.isEmpty()) TileRenderers.clear();
    while (!active.isEmpty()) {
      try {
        active.removeLast().close();
      } catch (Throwable e) {
        System.err.println("[apksim] service plugin cleanup failed: " + e);
      }
    }
  }

  static final class Context implements PluginContext {
    private final Application app;
    private final Set<ComponentName> components;
    private final Set<ComponentName> own = new HashSet<>();
    private final boolean lasting;
    private final List<AutoCloseable> cleanup;
    private final Thread owner = Thread.currentThread();
    private boolean installing = true;
    private PortableRuntimeRegistry portable;

    Context(Application app, Set<ComponentName> components, boolean lasting, List<AutoCloseable> cleanup) {
      this.app = app;
      this.components = components;
      this.lasting = lasting;
      this.cleanup = cleanup;
    }

    @Override public Application application() { return app; }

    void checkInstall() {
      if (Thread.currentThread() != owner || !installing) {
        throw new IllegalStateException("register services only during onInstall");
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

    @Override public void addPackage(PackageInfo info, List<ResolveInfo> services) {
      checkInstall();
      Objects.requireNonNull(info.packageName);
      ExternalBinders.registerPackage(app, info, List.of(), services);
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
  }
}

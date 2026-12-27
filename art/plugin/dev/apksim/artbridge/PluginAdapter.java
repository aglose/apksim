package dev.apksim.artbridge;

import android.app.Application;
import android.content.ComponentName;
import android.content.Intent;
import android.content.ServiceConnection;
import android.content.pm.ApplicationInfo;
import android.content.pm.PackageInfo;
import android.content.pm.PackageManager;
import android.content.pm.ResolveInfo;
import android.content.pm.ServiceInfo;
import android.content.pm.Signature;
import android.os.IBinder;
import android.os.Looper;
import android.os.Parcel;
import android.os.RemoteException;
import dev.apksim.art.ServicePlugins;
import dev.apksim.art.ServicePlugins.Binding;
import dev.apksim.art.ServicePlugins.Name;
import dev.apksim.art.ServicePlugins.Request;
import dev.apksim.art.ServicePlugins.Service;
import dev.apksim.plugin.ActivityHandler;
import dev.apksim.plugin.ApksimPlugin;
import dev.apksim.plugin.BoundServiceHandler;
import dev.apksim.plugin.CommandHandler;
import dev.apksim.plugin.PluginContext;
import dev.apksim.plugin.PortablePlugin;
import dev.apksim.plugin.TileRenderer;
import dev.apksim.plugin.internal.EndpointBindings;
import java.io.IOException;
import java.net.URL;
import java.net.URLClassLoader;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.HashSet;
import java.util.IdentityHashMap;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.Objects;
import java.util.Properties;
import java.util.Set;
import java.util.concurrent.Executor;
import java.util.function.Function;
import java.util.function.Predicate;
import java.util.jar.JarFile;

/**
 * The optional Java side of ART's service plugin boundary. Java and DEX clients share one registry.
 * Registration finishes before application startup. Each plugin owns its private dependencies.
 */
public final class PluginAdapter implements ServicePlugins.Adapter {
  private static final String DESCRIPTOR = "META-INF/apksim-plugin.properties";
  private record Spec(String id, String entry, URL jar, boolean lasting) {}
  record Entry(
      String owner,
      ComponentName name,
      String permission,
      Predicate<Intent> matches,
      BoundServiceHandler handler,
      Function<Request, ServicePlugins.Endpoint> portableHandler,
      boolean lasting) {}

  private ServicePlugins host;
  private final List<Spec> specs = new ArrayList<>();
  private final Map<String, Loader> lasting = new HashMap<>();
  private final List<AutoCloseable> active = new ArrayList<>();
  private final Map<String, PackageInfo> packages = new LinkedHashMap<>();
  private final Map<ComponentName, ServiceInfo> services = new LinkedHashMap<>();
  // Disabled and non-exported services reserve their component too, but cannot answer a bind.
  private final Set<ComponentName> components = new HashSet<>();
  private final Map<ComponentName, Entry> entries = new LinkedHashMap<>();
  private final Manager manager = new Manager();

  @Override public void configure(ServicePlugins host, List<Path> paths) throws IOException {
    this.host = host;
    Set<String> ids = new HashSet<>();
    for (Path path : paths) {
      if (!Files.isRegularFile(path) || !Files.isReadable(path)) throw new IOException("--plugin cannot read " + path);
      try (JarFile jar = new JarFile(path.toFile())) {
        var descriptor = jar.getJarEntry(DESCRIPTOR);
        if (descriptor == null) throw new IOException("missing " + DESCRIPTOR);
        var manifest = jar.getManifest();
        if (manifest != null && manifest.getMainAttributes().getValue("Class-Path") != null)
          throw new IOException("bundle dependencies in the JAR, manifest Class-Path is unsupported");
        Properties p = new Properties();
        try (var in = jar.getInputStream(descriptor)) { p.load(in); }
        String id = p.getProperty("id", ""), entry = p.getProperty("class", ""), lasts = p.getProperty("lasting", "false");
        if (!"1".equals(p.getProperty("api"))) throw new IOException("expected api=1");
        if (!lasts.equals("true") && !lasts.equals("false")) throw new IOException("lasting is true or false");
        if (!id.matches("[a-z][a-z0-9.-]*")) throw new IOException("invalid plugin id: " + id);
        if (!ids.add(id)) throw new IOException("duplicate plugin id: " + id);
        if (entry.isEmpty() || jar.getJarEntry(entry.replace('.', '/') + ".class") == null)
          throw new IOException("missing plugin class: " + entry);
        specs.add(new Spec(id, entry, path.toUri().toURL(), Boolean.parseBoolean(lasts)));
      } catch (IOException | IllegalArgumentException e) {
        throw new IOException("--plugin " + path + ": " + e.getMessage(), e);
      }
    }
    Looper.attach(host);
  }

  private static final class Loader extends URLClassLoader {
    Loader(URL jar) { super(new URL[]{jar}, ClassLoader.getPlatformClassLoader()); }

    @Override protected Class<?> loadClass(String name, boolean resolve) throws ClassNotFoundException {
      if (name.startsWith("android.") || name.startsWith("dev.apksim.plugin."))
        return ApksimPlugin.class.getClassLoader().loadClass(name);
      return super.loadClass(name, resolve);
    }
  }

  @Override public void install(String packageName) {
    if (!active.isEmpty()) throw new IllegalStateException("service plugins already installed");
    App application = new App(packageName);
    for (Spec spec : specs) {
      try {
        Loader loader = spec.lasting ? lasting.computeIfAbsent(spec.id, id -> new Loader(spec.jar)) : new Loader(spec.jar);
        if (!spec.lasting) active.add(loader);
        Class<?> type = loader.loadClass(spec.entry);
        if (type.getClassLoader() != loader) throw new IllegalArgumentException("reserved plugin class");
        ApksimPlugin plugin = type.asSubclass(ApksimPlugin.class).getConstructor().newInstance();
        active.add(plugin);
        Registration registration = new Registration(application, spec);
        try {
          plugin.onInstall(registration);
        } finally {
          registration.installing = false;
          synchronized (clients) {
            previous.values().removeIf(entry -> entry.owner.equals(spec.id));
          }
        }
      } catch (Throwable e) {
        reset();
        throw new IllegalStateException("cannot install service plugin " + spec.id, e);
      }
    }
    synchronized (clients) {
      previous.clear();
      waiting.removeIf(call -> !entries.containsKey(call.name));
    }
  }

  private static void cleanup(AutoCloseable resource) {
    try { resource.close(); }
    catch (Throwable e) { System.err.println("[apksim] service plugin cleanup failed: " + e); }
  }

  @Override public void reset() {
    if (active.isEmpty()) return;
    synchronized (clients) {
      previous.clear();
      for (Entry entry : entries.values()) if (entry.lasting) previous.put(entry.name, entry);
      clients.clear();
      waiting.clear();
      waiting.addAll(queued);
      queued.clear();
      components.clear();
      entries.clear();
      services.clear();
      packages.clear();
    }
    while (!active.isEmpty()) cleanup(active.remove(active.size() - 1));
  }

  @Override public void close() {
    reset();
    lasting.values().forEach(PluginAdapter::cleanup);
    lasting.clear();
    Looper.attach(null);
  }

  final class Registration implements PluginContext {
    private final Application app;
    private final Spec spec;
    private final Thread thread = Thread.currentThread();
    private boolean installing = true;
    private PortableArtRegistry portable;

    final EndpointBindings bindings = new EndpointBindings();
    Registration(Application app, Spec spec) {
      this.app = app;
      this.spec = spec;
      active.add(bindings);
    }
    @Override public Application application() { return app; }

    void check() {
      if (Thread.currentThread() != thread || !installing)
        throw new IllegalStateException("register services only during onInstall");
    }

    @Override public void addPackage(PackageInfo info, List<ResolveInfo> list) {
      check();
      Objects.requireNonNull(info.packageName);
      if (info.applicationInfo == null) info.applicationInfo = applicationInfo(info.packageName);
      PackageInfo old = packages.putIfAbsent(info.packageName, info);
      if (old != null) {
        if ((old.signatures == null || old.signatures.length == 0)
            && info.signatures != null && info.signatures.length > 0) {
          old.signatures = info.signatures;
        }
        if (info.getLongVersionCode() > old.getLongVersionCode()) {
          old.setLongVersionCode(info.getLongVersionCode());
          if (info.versionName != null) old.versionName = info.versionName;
        }
        if (old.applicationInfo.uid == 0 && info.applicationInfo.uid != 0) {
          old.applicationInfo.uid = info.applicationInfo.uid;
        }
        old.applicationInfo.flags |= info.applicationInfo.flags;
      }
      if (info.services != null) for (ServiceInfo s : info.services) add(s);
      if (list != null) for (ResolveInfo r : list) if (r != null && r.serviceInfo != null) add(r.serviceInfo);
    }

    private void add(ServiceInfo service) {
      if (service.applicationInfo == null) service.applicationInfo = applicationInfo(service.packageName);
      services.put(new ComponentName(service.packageName, service.name), service);
    }

    void reserve(ComponentName name) {
      check();
      if (!components.add(Objects.requireNonNull(name)))
        throw new IllegalArgumentException("duplicate plugin service " + name);
    }

    @Override public void addBoundService(ComponentName name, Predicate<Intent> matches, BoundServiceHandler handler) {
      addBoundServiceEntry(name, null, matches, Objects.requireNonNull(handler), null);
    }

    void addPortableService(ComponentName name, String permission, Predicate<Intent> matches,
        Function<Request, ServicePlugins.Endpoint> portableHandler, BoundServiceHandler javaHandler) {
      addBoundServiceEntry(name, permission, matches, javaHandler, Objects.requireNonNull(portableHandler));
    }

    private void addBoundServiceEntry(ComponentName name, String permission, Predicate<Intent> matches,
        BoundServiceHandler handler, Function<Request, ServicePlugins.Endpoint> portableHandler) {
      Objects.requireNonNull(matches);
      reserve(name);
      var entry = new Entry(spec.id, name, permission, matches,
          handler, portableHandler, spec.lasting);
      List<Call> reconnect = new ArrayList<>();
      synchronized (clients) {
        entries.put(name, entry);
        if (spec.lasting) {
          waiting.removeIf(call -> {
            if (!name.equals(call.name)) return false;
            reconnect.add(call);
            return true;
          });
        }
      }
      if (permission != null) {
        ServiceInfo si = serviceInfo(name);
        if (si != null && si.permission == null) si.permission = permission;
      }
      for (Call c : reconnect) bindClient(c.intent, c.executor, c.client);
    }

    @Override public PortablePlugin.Registry portable() {
      check();
      if (portable == null) portable = new PortableArtRegistry(host, this);
      return portable;
    }

    @Override public void addTileRenderer(TileRenderer renderer) {
      throw new UnsupportedOperationException("the standalone interpreter shows no tiles, so no plugin can draw them");
    }

    @Override public void addActivity(Predicate<Intent> matcher, ActivityHandler handler) {
      throw new UnsupportedOperationException("addActivity needs the default engine");
    }

    @Override public void addCommand(CommandHandler handler) {
      throw new UnsupportedOperationException("addCommand needs the default engine");
    }
  }

  private ApplicationInfo applicationInfo(String pkg) {
    PackageInfo info = packages.get(pkg);
    if (info != null) return info.applicationInfo;
    ApplicationInfo app = new ApplicationInfo();
    app.packageName = pkg;
    return app;
  }

  private ServiceInfo serviceInfo(ComponentName n) {
    ServiceInfo info = services.get(n);
    Entry entry = entries.get(n);
    if (info == null && entry != null) {
      info = new ServiceInfo();
      info.name = n.getClassName();
      info.packageName = n.getPackageName();
      info.permission = entry.permission;
      info.applicationInfo = applicationInfo(info.packageName);
      info.exported = true;
    }
    return info;
  }

  private final class Manager extends PackageManager {
    @Override public PackageInfo getPackageInfo(String pkg, int flags) throws NameNotFoundException {
      PackageInfo info = packages.get(pkg);
      if (info == null) throw new NameNotFoundException(pkg);
      return info;
    }
    @Override public ServiceInfo getServiceInfo(ComponentName name, int flags) throws NameNotFoundException {
      ServiceInfo info = serviceInfo(name);
      if (info == null) throw new NameNotFoundException(name.toString());
      return info;
    }
    @Override public List<ResolveInfo> queryIntentServices(Intent intent, int flags) {
      List<ResolveInfo> result = new ArrayList<>();
      for (Entry entry : entries.values()) if (entry.matches.test(intent)) {
        ResolveInfo match = new ResolveInfo();
        match.serviceInfo = serviceInfo(entry.name);
        result.add(match);
      }
      if (services.containsKey(intent.getComponent()) && !entries.containsKey(intent.getComponent())) {
        ResolveInfo match = new ResolveInfo();
        match.serviceInfo = services.get(intent.getComponent());
        result.add(match);
      }
      return result;
    }
  }

  private final class App extends Application {
    private final String pkg;
    App(String pkg) { this.pkg = pkg; }
    @Override public String getPackageName() { return pkg; }
    @Override public PackageManager getPackageManager() { return manager; }
    @Override public boolean bindService(Intent i, int flags, Executor executor, ServiceConnection client) {
      return bindClient(i, Objects.requireNonNull(executor), Objects.requireNonNull(client));
    }
    @Override public void unbindService(ServiceConnection client) {
      List<Runnable> releases;
      synchronized (clients) {
        queued.removeIf(c -> c.client == client);
        boolean pending = waiting.removeIf(c -> c.client == client);
        releases = clients.remove(client);
        if (releases == null && !pending)
          throw new IllegalArgumentException("Service not registered: " + client);
      }
      if (releases != null) releases.forEach(Runnable::run);
    }
  }

  private record Call(ComponentName name, Intent intent, Executor executor, ServiceConnection client) {}
  private final Map<ServiceConnection, List<Runnable>> clients = new IdentityHashMap<>();
  private final Map<ComponentName, Entry> previous = new LinkedHashMap<>();
  private final List<Call> waiting = new ArrayList<>(), queued = new ArrayList<>();

  private boolean bindClient(Intent intent, Executor executor, ServiceConnection client) {
    Entry entry;
    synchronized (clients) {
      entry = match(entries, intent);
      if (entry == null) {
        Entry before = match(previous, intent);
        if (before == null) return false;
        waiting.add(new Call(before.name, new Intent(intent), executor, client));
        return true;
      }
    }
    if (entry.permission != null && !host.checkPermission(entry.permission)) {
      throw new SecurityException("Not allowed to bind to service " + entry.name + ": requires " + entry.permission);
    }
    IBinder binder = entry.handler != null ? entry.handler.onBind(intent) : null;
    if (binder == null) return false;
    Call call = new Call(entry.name, new Intent(intent), executor, client);
    List<Runnable> token;
    synchronized (clients) {
      token = clients.computeIfAbsent(client, key -> new ArrayList<>());
      if (binder instanceof EndpointBindings.BoundBinder b) token.add(b.release);
      if (entry.lasting) queued.add(call);
    }
    executor.execute(() -> {
      synchronized (clients) {
        if (clients.get(client) != token) return;
        if (entry.lasting) queued.remove(call);
      }
      client.onServiceConnected(entry.name, binder);
    });
    return true;
  }

  private static Entry match(Map<ComponentName, Entry> all, Intent intent) {
    for (Entry entry : all.values()) if (entry.matches.test(intent)) return entry;
    return null;
  }

  // Only transport data and Binder transactions cross back to the DEX engine.
  @Override public List<ServicePlugins.Package> packages() {
    return packages.keySet().stream().map(this::packageInfo).toList();
  }

  @Override public ServicePlugins.Package packageInfo(String pkg) {
    PackageInfo p = packages.get(pkg);
    if (p == null) return null;
    ApplicationInfo a = p.applicationInfo;
    List<byte[]> certs = List.of();
    if (p.signatures != null && p.signatures.length > 0) {
      certs = new ArrayList<>(p.signatures.length);
      for (Signature s : p.signatures) if (s != null) certs.add(s.toByteArray());
    }
    return new ServicePlugins.Package(pkg, p.getLongVersionCode(), p.versionName, a.uid, a.targetSdkVersion,
        a.enabled, a.flags, certs);
  }

  @Override public List<Service> services(String pkg) {
    return services.values().stream().filter(s -> pkg.equals(s.packageName)).map(PluginAdapter::describe).toList();
  }

  @Override public Service serviceInfo(Name name) {
    return name == null ? null : describe(serviceInfo(new ComponentName(name.pkg(), name.name())));
  }

  private static Service describe(ServiceInfo s) {
    return s == null ? null : new Service(new Name(s.packageName, s.name), s.permission, s.exported, s.enabled);
  }

  @Override public List<Service> query(Request request) {
    return manager.queryIntentServices(Intent.fromGuest(request), 0).stream().map(r -> describe(r.serviceInfo)).toList();
  }

  @Override public Binding bind(Request request) {
    Intent intent = Intent.fromGuest(request);
    Entry entry = match(entries, intent);
    if (entry == null) return null;
    Name name = new Name(entry.name.getPackageName(), entry.name.getClassName());
    if (entry.permission != null && !host.checkPermission(entry.permission)) {
      return new Binding(name, null, entry.permission);
    }
    ServicePlugins.Endpoint endpoint;
    if (entry.portableHandler != null) {
      endpoint = entry.portableHandler.apply(request);
    } else {
      IBinder binder = entry.handler.onBind(intent);
      endpoint = binder == null ? null : new Endpoint(binder);
    }
    return new Binding(name, endpoint, entry.permission);
  }

  private record Endpoint(IBinder binder) implements ServicePlugins.Endpoint {
    @Override public String descriptor() {
      try { return binder.getInterfaceDescriptor(); } catch (RemoteException e) { return null; }
    }
    @Override public boolean transact(int code, ServicePlugins.Parcel data, ServicePlugins.Parcel reply, int flags) throws RemoteException {
      return binder.transact(code, Parcel.wrap(data), Parcel.wrap(reply), flags);
    }
  }
}

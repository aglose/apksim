package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import dev.apksim.ArtManifest.Kind;
import dev.apksim.dex.DexFile;
import java.io.IOException;
import java.nio.ByteBuffer;
import java.nio.file.Path;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.Properties;
import java.util.jar.JarFile;

/**
 * Plugins with {@code art=dex}: they run as the app's code does, in the guest, each in a class loader of its own beside the app's. ServicePlugins
 * has the others, which run on the host's JVM. This half only asks the guest's, dev.apksim.artguest.Plugins in plugin.dex.
 * A plugin reaches what the app reaches and no more: no host class, file or connection.
 */
final class GuestPlugins {
  private record Spec(String id, String entry, List<byte[]> code, Map<String, List<String>> services, List<String> shares, List<String> calls) {}
  private static final String DESCRIPTOR = "META-INF/apksim-plugin.properties";
  private static final String S = "Ljava/lang/String;", INTENT = Intents.TYPE, INFO = "Landroid/content/pm/PackageInfo;",
      IN_MEMORY = "Ldalvik/system/InMemoryDexClassLoader;", LOADER = "Ljava/lang/ClassLoader;";

  private final List<Spec> specs;

  private GuestPlugins(List<Spec> specs) { this.specs = specs; }

  /** Takes the plugins that run in the guest out of PATHS. Null if there are none. */
  static GuestPlugins take(List<Path> paths) throws IOException {
    List<Spec> specs = new ArrayList<>();
    java.util.Set<String> ids = new java.util.HashSet<>(); // of both kinds
    for (Path path : List.copyOf(paths)) {
      if (!java.nio.file.Files.isReadable(path)) continue; // ServicePlugins says so, and what else is wrong with a host plugin
      Spec spec;
      try (JarFile jar = new JarFile(path.toFile())) {
        var descriptor = jar.getJarEntry(DESCRIPTOR);
        if (descriptor == null) continue;
        Properties p = new Properties();
        try (var in = jar.getInputStream(descriptor)) { p.load(in); }
        String how = p.getProperty("art", "host");
        String id = p.getProperty("id", "");
        if (how.equals("host")) {
          if (!dev.apksim.PluginCalls.read(p).isEmpty()) throw new IOException("calls needs art=dex on this engine");
          ids.add(id);
          continue;
        }
        if (!how.equals("dex")) throw new IOException("art is host or dex");
        var manifest = jar.getManifest();
        if (manifest != null && manifest.getMainAttributes().getValue("Class-Path") != null)
          throw new IOException("bundle dependencies in the JAR, manifest Class-Path is unsupported");
        String entry = p.getProperty("class", "");
        List<String> calls = dev.apksim.PluginCalls.read(p);
        if (!"1".equals(p.getProperty("api"))) throw new IOException("expected api=1");
        if (!id.matches("[a-z][a-z0-9.-]*")) throw new IOException("invalid plugin id: " + id);
        if (entry.isEmpty()) throw new IOException("missing plugin class");
        List<byte[]> code = new ArrayList<>();
        for (int n = 1; ; n++) {
          var dex = jar.getJarEntry(n == 1 ? "classes.dex" : "classes" + n + ".dex");
          if (dex == null) break;
          try (var in = jar.getInputStream(dex)) { code.add(in.readAllBytes()); }
        }
        if (code.isEmpty()) throw new IOException("art=dex needs classes.dex in the JAR (D8 makes it)");
        Map<String, List<String>> services = new HashMap<>();
        for (var e : java.util.Collections.list(jar.entries())) if (e.getName().startsWith("META-INF/services/") && !e.isDirectory())
          try (var in = jar.getInputStream(e)) { services.put(e.getName(), GuestLoaders.providers(in)); }
        spec = new Spec(id, entry, code, services, dev.apksim.PluginShares.read(p), calls);
      } catch (java.util.zip.ZipException e) {
        continue;
      } catch (IOException | IllegalArgumentException e) {
        throw new IOException("--plugin " + path + ": " + e.getMessage(), e);
      }
      specs.add(spec);
      paths.remove(path);
    }
    for (Spec spec : specs) if (!ids.add(spec.id)) throw new IOException("duplicate plugin id: " + spec.id);
    return specs.isEmpty() ? null : new GuestPlugins(List.copyOf(specs));
  }

  /** The plugins of one guest. */
  void attach(Vm vm) {
    Installed here = vm.framework.guestPlugins = new Installed(vm);
    for (Spec spec : specs) if (!spec.shares.isEmpty()) here.share(spec); // the app's own code may name them in attachBaseContext
  }

  final class Installed {
    private final Vm vm;
    private String plugins; // the type of the guest's half, once it is loaded
    private final Map<Obj, Spec> loaders = new java.util.concurrent.ConcurrentHashMap<>();

    /** What plugins listen to (calls=): by the type and then the method, each plugin's id with the class as it wrote it. */
    private final Map<String, Map<String, List<String[]>>> listeners = new HashMap<>();
    private final Map<String, Map<String, List<String[]>>> heard = new java.util.concurrent.ConcurrentHashMap<>();

    /** Calls of those from before the plugins are there, or null when they are, and the thread that installs them. */
    private volatile List<Runnable> early = new ArrayList<>();
    private volatile Thread installer;

    private Installed(Vm vm) {
      this.vm = vm;
      for (Spec spec : specs) for (String call : spec.calls) {
        int dot = call.lastIndexOf('.');
        String name = call.substring(0, dot);
        // Android's own subclasses, which the package manager and the contexts here are not.
        String type = switch (name) {
          case "android.app.ApplicationPackageManager" -> "Landroid/content/pm/PackageManager;";
          case "android.app.ContextImpl" -> "Landroid/content/Context;";
          default -> "L" + name.replace('.', '/') + ";";
        };
        listeners.computeIfAbsent(type, k -> new HashMap<>()).computeIfAbsent(call.substring(dot + 1), k -> new ArrayList<>()).add(new String[] {spec.id, name});
      }
    }

    boolean hear(String owner, MethodKey key) { return !listeners.isEmpty() && !of(owner, key.name).isEmpty(); }

    /** Who listens to the method NAME of OWNER, which may have it from one of its superclasses. */
    private List<String[]> of(String owner, String name) {
      return heard.computeIfAbsent(owner, k -> new java.util.concurrent.ConcurrentHashMap<>()).computeIfAbsent(name, k -> {
        List<String[]> found = new ArrayList<>();
        for (String type = owner; type != null; type = vm.superType(type)) {
          for (String[] one : listeners.getOrDefault(type, Map.of()).getOrDefault(name, List.of())) {
            if (found.stream().noneMatch(f -> f[0].equals(one[0]))) found.add(one); // a plugin hears of a call once, whatever it named
          }
        }
        return List.copyOf(found);
      });
    }

    /** Tells the plugins that listen to it of a call with the values ARGS, which is about to run. */
    void called(String owner, MethodKey key, Object[] args) {
      if (Thread.currentThread() == installer) return;
      Obj at = vm.construct("Ljava/lang/Throwable;", "()V");
      List<Runnable> before = early;
      if (before != null) {
        synchronized (before) {
          if (early != null) {
            before.add(() -> called(owner, key, args, at));
            return;
          }
        }
      }
      called(owner, key, args, at);
    }

    private void called(String owner, MethodKey key, Object[] args, Obj at) {
      for (String[] one : of(owner, key.name)) {
        Object[] own = new Object[args.length];
        for (int i = 0; i < args.length; i++) {
          own[i] = GuestMember.box(args[i], key.params[i]);
          if (own[i] instanceof Obj o) own[i] = Bridge.value(o);
        }
        ask("called", "(" + S + S + S + "[Ljava/lang/Object;Ljava/lang/Throwable;)V", one[0], one[1], key.name, own, at);
      }
    }

    private Object ask(String name, String descriptor, Object... args) {
      return plugins == null ? null : vm.callStatic(plugins, name, descriptor, args);
    }

    void install() {
      installer = Thread.currentThread(); // what a plugin calls in onInstall is told to nobody
      installAll();
      List<Runnable> before = early;
      synchronized (before) {
        early = null;
        installer = null;
      }
      before.forEach(Runnable::run);
    }

    private void installAll() {
      Obj loader = vm.construct(IN_MEMORY, "(Ljava/nio/ByteBuffer;" + LOADER + ")V", JarFiles.plugin(), vm.loaders.boot());
      plugins = ((Vm.Type) vm.call(loader, "loadClass", "(" + S + ")Ljava/lang/Class;", "dev.apksim.artguest.Plugins")).descriptor();
      for (Spec spec : specs) {
        try {
          Object code = Interpreter.newArray(vm, "[Ljava/nio/ByteBuffer;", spec.code.size());
          for (int i = 0; i < spec.code.size(); i++) Interpreter.arrayPut(vm, code, i, ByteBuffer.wrap(spec.code.get(i)));
          Obj own = vm.construct(IN_MEMORY, "([Ljava/nio/ByteBuffer;" + LOADER + ")V", code, loader);
          loaders.put(own, spec);
          ask("install", "(Landroid/app/Application;" + S + S + LOADER + "Ljava/util/function/Function;)V", vm.framework.app, spec.id, spec.entry, own,
              (java.util.function.Function<Object, Object>) this::control);
        } catch (RuntimeException e) {
          close();
          throw new IllegalStateException("cannot install service plugin " + spec.id, e);
        }
      }
    }

    /** A control command of a plugin's (PluginContext.command), and its answer. */
    private Object control(Object line) {
      if (!vm.threads.isMain()) return "error: command: only on the main thread";
      if (vm.framework.stack.isEmpty() && !vm.framework.launcher.isShown()) return "error: the app is still starting";
      try {
        return vm.framework.pluginCommand((String) line);
      } catch (IOException e) {
        return "error: " + e;
      }
    }

    /** Puts the classes that SPEC shares behind the app's own. The rest of its DEX gets names that nobody asks for. */
    private void share(Spec spec) {
      List<DexFile> files = new ArrayList<>();
      for (byte[] code : spec.code) {
        DexFile file = new DexFile(ByteBuffer.wrap(code).order(java.nio.ByteOrder.LITTLE_ENDIAN));
        java.util.Set<String> own = new java.util.HashSet<>();
        for (int i = 0; i < file.classDefsSize; i++) own.add(file.className(i));
        files.add(file.withTypeNames(type -> own.contains(type) && !shares(spec, type) ? "L\2" + type.substring(1) : type));
      }
      vm.appendPath(files);
    }

    private boolean shares(Spec spec, String type) {
      return dev.apksim.PluginShares.has(spec.shares, type.substring(1, type.length() - 1).replace('/', '.'));
    }

    /** Whether TYPE is a class that the app has from a plugin, whose own loader then takes it from there. */
    boolean shared(String type) {
      if (!type.startsWith("L")) return false;
      for (Spec spec : specs) if (!spec.shares.isEmpty() && shares(spec, type) && vm.inApk(type)) return true;
      return false;
    }

    Object wearManager(Obj context, Object type) {
      return ask("wearManager", "(Landroid/content/Context;Ljava/lang/Class;)Ljava/lang/Object;", context, type);
    }

    void close() {
      try {
        ask("close", "()V");
      } finally {
        plugins = null;
      }
    }

    // ---- PackageManager ----

    Obj packageInfo(String name, int flags) {
      Obj info = (Obj) ask("find", "(" + S + "J)" + INFO, name, (long) flags);
      if (info != null && (flags & 0x08000000) != 0) { // GET_SIGNING_CERTIFICATES
        List<byte[]> certificates = certificates(name);
        if (!certificates.isEmpty()) {
          Obj signing = vm.allocate("Landroid/content/pm/SigningInfo;");
          signing.data = certificates;
          Beans.set(info, "signingInfo", signing);
        }
      }
      return info;
    }

    Obj applicationInfo(String name) {
      Obj info = packageInfo(name, 0);
      return info == null ? null : (Obj) Beans.value(info, "applicationInfo", "Landroid/content/pm/ApplicationInfo;");
    }

    String[] names() {
      Object[] names = (Object[]) ask("names", "()[" + S);
      return names == null ? new String[0] : java.util.Arrays.copyOf(names, names.length, String[].class);
    }

    void installed(List<Object> result, boolean app, int flags) {
      ServicePlugins host = vm.framework.plugins;
      for (String name : names()) if (host == null || host.packageCertificates(name) == null) result.add(app ? applicationInfo(name) : packageInfo(name, flags));
    }

    /** Null for a package that no plugin has. */
    Integer uid(String name) {
      Obj app = applicationInfo(name);
      return app == null ? null : (Integer) Beans.value(app, "uid", "I");
    }

    String[] packagesForUid(int uid) {
      if (uid == 0) return null;
      List<String> found = new ArrayList<>();
      for (String name : names()) if (uid(name) == uid) found.add(name);
      return found.isEmpty() ? null : found.toArray(String[]::new);
    }

    List<byte[]> certificates(String name) {
      Object[] all = (Object[]) ask("certificates", "(" + S + ")[Ljava/lang/Object;", name);
      List<byte[]> found = new ArrayList<>();
      if (all != null) for (Object one : all) found.add((byte[]) one);
      return found;
    }

    Obj serviceInfo(Obj component) {
      return (Obj) ask("service", "(" + Component.TYPE + ")Landroid/content/pm/ServiceInfo;", component);
    }

    Obj activityInfo(Obj component) {
      return (Obj) ask("activity", "(" + Component.TYPE + ")Landroid/content/pm/ActivityInfo;", component);
    }

    Obj providerInfo(Obj component) {
      return (Obj) ask("provider", "(" + Component.TYPE + ")Landroid/content/pm/ProviderInfo;", component);
    }

    Obj providerInfo(String authority) {
      return (Obj) ask("provider", "(" + S + ")Landroid/content/pm/ProviderInfo;", authority);
    }

    void resolve(Obj intent, Kind kind, int flags, List<Object> out) {
      if (kind != Kind.SERVICE && kind != Kind.ACTIVITY) return;
      Object[] found = (Object[]) ask("resolve", "(" + INTENT + "ZJ)[Landroid/content/pm/ResolveInfo;", intent, kind == Kind.SERVICE ? 1 : 0, (long) flags);
      if (found == null) return;
      for (Object one : found) {
        if (kind == Kind.SERVICE && vm.framework.plugins != null) { // a service of both kinds of plugin is the host's
          Obj service = (Obj) Beans.value((Obj) one, "serviceInfo", "Landroid/content/pm/ServiceInfo;");
          if (vm.framework.plugins.serviceInfo(new Component((String) Beans.value(service, "packageName", S), (String) Beans.value(service, "name", S))) != null) continue;
        }
        out.add(one);
      }
    }

    Obj loader(String name) { return (Obj) ask("loader", "(" + S + ")" + LOADER, name); }

    /** The loader of the code that is calling: a plugin's or the app's. */
    Obj side() {
      for (GuestStack.Frame f : vm.stack.walk()) {
        String type = f.method() == null ? null : f.method().owner.type;
        if (type != null && !Kit.has(type)) return vm.loaders.defining(type);
      }
      return vm.loaders.app();
    }

    /**
     * BUNDLE for READER's side, where the two hand it over without a Parcel. Another side gets a copy, as its setClassLoader must not
     * reach a Bundle that the sender has kept. Within one side it stays the same Bundle, as in one process on a phone.
     */
    Obj crossing(Obj bundle, Obj reader) { return bundle == null || side() == reader ? bundle : (Obj) Extras.copy(bundle); }

    /** The plugins' loaders that LOADER stands for, when it is that of a package which several of them added. */
    List<Obj> parts(Obj loader) {
      if (!loader.type.startsWith(GuestDex.PREFIX)) return List.of(); // the guest half's own class
      Object[] parts = (Object[]) ask("parts", "(" + LOADER + ")[" + LOADER, loader);
      return parts == null ? List.of() : java.util.Arrays.stream(parts).map(Obj.class::cast).toList();
    }

    /** What ServiceLoader finds at PATH by LOADER, or null where it is not a plugin's. */
    List<String> providers(Obj loader, String path) {
      Spec spec = loaders.get(loader);
      if (spec != null) return spec.services.getOrDefault(path, List.of());
      List<Obj> parts = parts(loader);
      return parts.isEmpty() ? null : parts.stream().flatMap(part -> providers(part, path).stream()).distinct().toList();
    }

    // ---- The rest ----

    /** Null when no plugin's service takes the intent. The binder is null for a refused bind. */
    Object[] bind(Obj intent) { return (Object[]) ask("bind", "(" + INTENT + ")[Ljava/lang/Object;", intent); }

    Obj systemService(String name) { return name == null ? null : (Obj) ask("system", "(" + S + ")Landroid/os/IBinder;", name); }

    /** Whether a plugin answers this start of an activity that is not the app's. */
    boolean activity(Screen from, Obj intent, int request) {
      java.util.function.Consumer<Object[]> answer = a -> {
        if (from != null && request >= 0)
          vm.framework.postAnswer(from, new Framework.Result(request, ((Number) a[0]).intValue(), (Obj) a[1]));
      };
      Object taken = ask("start", "(Landroid/app/Activity;" + INTENT + "ZLjava/util/function/Consumer;)Z",
          from == null ? null : from.activity, intent, from != null && request >= 0 ? 1 : 0, answer);
      return taken instanceof Integer yes && yes != 0;
    }

    String command(String verb, String arg) { return (String) ask("command", "(" + S + S + ")" + S, verb, arg); }
  }
}

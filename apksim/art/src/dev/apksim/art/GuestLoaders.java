package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import java.io.*;
import java.net.URL;
import java.nio.charset.StandardCharsets;
import java.util.*;

/**
 * Class loaders as a phone has them: the app's PathClassLoader above the BootClassLoader. Both only name
 * classes of this VM. ServiceLoader reads the APK's META-INF/services entries.
 */
final class GuestLoaders {
  static final String BASE = "Ldalvik/system/BaseDexClassLoader;";
  private static final String LOADER = "Ljava/lang/ClassLoader;",
      PATH = "Ldalvik/system/PathClassLoader;", BOOT = "Ljava/lang/BootClassLoader;", SERVICES = "Ljava/util/ServiceLoader;",
      SECURE = "Ljava/security/SecureClassLoader;";
  private final Vm vm;
  private final Obj app = new Obj(PATH), boot = new Obj(BOOT), system = new Obj(PATH);
  private volatile GuestPathList appPath;
  private Map<Obj, Obj> paths;

  synchronized Obj pathList(Obj loader) {
    if (paths == null) paths = new IdentityHashMap<>();
    return paths.computeIfAbsent(loader, l -> {
      Obj out = new Obj(GuestPathList.TYPE);
      GuestPathList list = new GuestPathList(vm, l == app, ((Own) l.data).dex, ((Own) l.data).libraries);
      if (l == app) appPath = list;
      out.data = list;
      return out;
    });
  }

  private record Own(Object parent, Object[] urls, GuestDex dex, String libraries) implements Bridge.Internal {
    Own(Object parent) { this(parent, null, null, null); }
  }

  GuestLoaders(Vm vm) {
    this.vm = vm;
    app.data = new Own(boot);
    boot.data = new Own(null);
    system.data = new Own(boot);
  }

  Obj app() { return app; }
  Obj boot() { return boot; }

  static boolean handles(String type) {
    return switch (type) {
      case GuestPathList.TYPE, GuestPathList.ELEMENT, GuestDexFile.TYPE, LOADER, BASE, PATH, BOOT, SERVICES, SECURE, "Ldalvik/system/DelegateLastClassLoader;", "Ldalvik/system/DexClassLoader;",
          "Ldalvik/system/InMemoryDexClassLoader;", "Ljava/net/URLClassLoader;" -> true;
      default -> false;
    };
  }

  static String parent(String type) {
    return switch (type) {
      case GuestPathList.TYPE, GuestPathList.ELEMENT, GuestDexFile.TYPE, LOADER, SERVICES -> "Ljava/lang/Object;";
      case BASE, BOOT, SECURE -> LOADER;
      case "Ljava/net/URLClassLoader;" -> SECURE;
      case PATH, "Ldalvik/system/DexClassLoader;", "Ldalvik/system/InMemoryDexClassLoader;" -> BASE;
      default -> PATH;
    };
  }

  static boolean assignable(String actual, String target) {
    if (actual.equals(GuestDexFile.TYPE)) return target.equals("Ljava/io/Closeable;") || target.equals("Ljava/lang/AutoCloseable;");
    if (actual.equals(SERVICES)) return target.equals("Ljava/lang/Iterable;");
    for (String t = actual; !t.equals("Ljava/lang/Object;"); t = parent(t)) if (t.equals(target)) return true;
    return false;
  }

  private static final class Spaces {
    final java.util.concurrent.atomic.AtomicInteger ids = new java.util.concurrent.atomic.AtomicInteger();
    final Map<String, GuestDex> byPrefix = new java.util.concurrent.ConcurrentHashMap<>();
    Spaces(Vm vm) {}
  }

  private GuestDex space(String type) {
    int slash = type.indexOf('/');
    if (!type.startsWith(GuestDex.PREFIX) || slash < 0) return null;
    return vm.state(Spaces.class, Spaces::new).byPrefix.get(type.substring(0, slash));
  }

  DexLinks source(String type) {
    GuestDex dex = space(type);
    return dex == null ? null : dex.source(type);
  }

  Obj defining(String type) {
    GuestDex dex = space(type);
    return dex == null ? app : dex.loader;
  }

  String inherited(Object loader, String type) {
    if (loader == app) return vm.inApk(type) ? type : null;
    if (loader == boot || !(loader instanceof Obj o) || !(o.data instanceof Own own)) return null;
    String local = own.dex == null ? null : own.dex.local(type);
    if (local == null && own.dex == null && vm.framework.guestPlugins != null)
      for (Obj part : vm.framework.guestPlugins.parts(o)) if (local == null) local = inherited(part, type);
    return local != null ? local : inherited(own.parent, type);
  }

  private void resources(Obj loader, String path, boolean local, List<URL> out) throws IOException {
    if (loader == boot || loader == null) return;
    if (loader == app && appPath != null) {
      appPath.resources(vm, path, out);
      return;
    }
    if (loader == app) {
      apkResources(path, out);
      return;
    }
    Own own = (Own) loader.data;
    if (own.dex != null && own.dex.delegateLast) own.dex.resources(vm, path, out);
    if (!local && own.parent instanceof Obj parent) resources(parent, path, false, out);
    if (own.dex != null && !own.dex.delegateLast) own.dex.resources(vm, path, out);
  }

  /** The test APK of a test run, which shares the app's class loader. Null when the app tests itself. */
  private Resources testApk() {
    Resources test = vm.instrumentation == null ? null : vm.instrumentation.test;
    return test == null || test.path.equals(vm.framework.context.sourceDir()) ? null : test;
  }

  /** A Java resource of the test APK, which is first on a test process's class path, or of the app. */
  private InputStream apkResource(String path) {
    Resources test = testApk();
    InputStream in = test == null ? null : test.classResource(path);
    return in == null ? vm.resources.classResource(path) : in;
  }

  void apkResources(String path, List<URL> out) throws IOException {
    Resources test = testApk();
    if (test != null) try (InputStream in = test.classResource(path)) {
      if (in != null) out.add(GuestNet.apkUrl(vm, test.path, path));
    }
    for (Resources.Source source : vm.resources.installed()) try (InputStream in = vm.resources.file(source, path)) {
      if (in != null) out.add(GuestNet.apkUrl(vm, source.path(), path));
    }
  }

  private URL resource(Obj loader, String path, boolean local) throws IOException {
    List<URL> found = new ArrayList<>();
    resources(loader, path, local, found);
    return found.isEmpty() ? null : found.get(0);
  }

  Object invoke(String owner, String name, String key, Object receiver, Object[] a) throws IOException {
    if (owner.equals(GuestPathList.TYPE) || owner.equals(GuestPathList.ELEMENT)) {
      if (key.equals("toString()Ljava/lang/String;")) return receiver.toString();
      throw Framework.unsupported(owner, key);
    }
    if (owner.equals(GuestDexFile.TYPE)) return GuestDexFile.invoke(vm, (Obj) receiver, key, a);
    if (owner.equals(SERVICES)) return services(key, receiver, a);
    if (name.equals("<init>")) {
      if (owner.equals(LOADER) || owner.equals(SECURE) || owner.equals("Ljava/net/URLClassLoader;")) {
        Object parent = app;
        for (Object arg : a) if (arg instanceof Obj o && vm.isInstance(o, LOADER)) parent = o;
        if (key.contains("Ljava/lang/ClassLoader;") && a[a.length - 1] == null) parent = null;
        ((Obj) receiver).data = new Own(parent, a.length > 0 && a[0] instanceof Object[] places ? places.clone() : null, null, null);
        return null;
      }
      return dexLoader((Obj) receiver, owner, key, a);
    }
    Obj self = (Obj) receiver;
    Own own = self == null ? null : (Own) self.data;
    switch (key) {
      case "equals(Ljava/lang/Object;)Z": return self == a[0] ? 1 : 0;
      case "hashCode()I": return System.identityHashCode(self);
      case "toString()Ljava/lang/String;":
        return self != app ? vm.binaryName(self.type) + "@" + Integer.toHexString(System.identityHashCode(self))
            : "dalvik.system.PathClassLoader[DexPathList[[zip file \"" + vm.framework.context.sourceDir()
                + "\"],nativeLibraryDirectories=[" + vm.framework.context.sourceDir() + "!/lib/" + vm.natives.abi() + ", /system/lib64, /system_ext/lib64]]]";
      case "getLdLibraryPath()Ljava/lang/String;":
        String path = self == app ? String.join(":", vm.resources.installed().stream()
            .map(s -> s.path() + "!/lib/" + vm.natives.abi()).toList()) : own.libraries;
        return (path == null || path.isEmpty() ? "" : path + ":") + "/system/lib64:/system_ext/lib64";
      case "getSystemClassLoader()Ljava/lang/ClassLoader;": return system;
      case "getPlatformClassLoader()Ljava/lang/ClassLoader;": return boot;
      case "getParent()Ljava/lang/ClassLoader;": return own.parent;
      case "loadClass(Ljava/lang/String;)Ljava/lang/Class;":
        if (self != app && self != boot && vm.hasMethod(self, "loadClass", "(Ljava/lang/String;Z)Ljava/lang/Class;"))
          return vm.call(self, "loadClass", "(Ljava/lang/String;Z)Ljava/lang/Class;", a[0], 0);
        // fall through
      case "loadClass(Ljava/lang/String;Z)Ljava/lang/Class;": return load(self, own, (String) Objects.requireNonNull(a[0]));
      case "findClass(Ljava/lang/String;)Ljava/lang/Class;":
        return find(self, own, (String) a[0]);
      case "findLoadedClass(Ljava/lang/String;)Ljava/lang/Class;": return null;
      case "getSystemResourceAsStream(Ljava/lang/String;)Ljava/io/InputStream;":
      case "getResourceAsStream(Ljava/lang/String;)Ljava/io/InputStream;":
        if (self == app && appPath == null) return apkResource((String) a[0]);
        URL stream = resource(self, (String) a[0], false);
        return stream == null ? null : stream.openStream();
      case "getResources(Ljava/lang/String;)Ljava/util/Enumeration;":
      case "getSystemResources(Ljava/lang/String;)Ljava/util/Enumeration;":
      case "findResources(Ljava/lang/String;)Ljava/util/Enumeration;":
        List<URL> found = new ArrayList<>();
        resources(self, (String) a[0], name.equals("findResources"), found);
        return Collections.enumeration(found);
      case "findSystemClass(Ljava/lang/String;)Ljava/lang/Class;": return load(boot, (Own) boot.data, (String) a[0]);
      case "setClassAssertionStatus(Ljava/lang/String;Z)V": return null;
      case "findResource(Ljava/lang/String;)Ljava/net/URL;": return resource(self, (String) a[0], true);
      case "getSystemResource(Ljava/lang/String;)Ljava/net/URL;":
      case "getResource(Ljava/lang/String;)Ljava/net/URL;": return resource(self, (String) a[0], false);
      case "getURLs()[Ljava/net/URL;":
        // Like Android's, it finds no classes in them.
        Object[] urls = own.urls == null ? new Object[0] : own.urls.clone();
        vm.registerArray(urls, "[Ljava/net/URL;");
        return urls;
      case "close()V": return null; // it opened nothing
      case "registerAsParallelCapable()Z": return 1;
      case "defineClass([BII)Ljava/lang/Class;", "defineClass(Ljava/lang/String;[BII)Ljava/lang/Class;",
          "defineClass(Ljava/lang/String;[BIILjava/security/ProtectionDomain;)Ljava/lang/Class;",
          "defineClass(Ljava/lang/String;Ljava/nio/ByteBuffer;Ljava/security/ProtectionDomain;)Ljava/lang/Class;":
        throw new Vm.Thrown(new UnsupportedOperationException("can't load this type of class file")); // what Android answers
      case "setDefaultAssertionStatus(Z)V", "setPackageAssertionStatus(Ljava/lang/String;Z)V", "clearAssertionStatus()V": return null;
      case "findLibrary(Ljava/lang/String;)Ljava/lang/String;":
        // As with extractNativeLibs="false": a library is a path inside the APK.
        String file = "lib" + a[0] + ".so";
        if (self == app) {
          String lib = "lib/" + vm.natives.abi() + "/" + file;
          for (Resources.Source source : vm.resources.installed())
            if (source.files != null && source.files.entry(lib) != null) return source.path() + "!/" + lib;
          Resources test = testApk();
          if (test != null) try (InputStream in = test.classResource(lib)) {
            if (in != null) return test.path + "!/" + lib;
          }
          if (ArmElf.systemLibrary(file)) return "/system/lib64/" + file;
          return null;
        }
        return childLibrary(self, file);
      default: throw new UnsupportedOperationException(owner + "." + key);
    }
  }

  /** Linker dependencies use the configured search path without re-entering guest Java. */
  String childLibrary(Obj loader, String file) {
    if (!(loader.data instanceof Own own)) return null;
    if (own.libraries != null) for (String dir : own.libraries.split(":")) {
      if (dir.isEmpty()) continue;
      String candidate = dir + (dir.endsWith("/") ? "" : "/") + file;
      int zip = candidate.indexOf("!/");
      if (zip >= 0) {
        if (own.dex != null && own.dex.input.resources.getOrDefault(candidate.substring(zip + 2), List.of())
            .contains(candidate.substring(0, zip))) return candidate;
        if (GuestDexNative.hasMember(vm.storage, candidate)) return candidate;
      } else {
        GuestFiles.Info info = vm.storage.info(candidate);
        if (info != null && !info.folder()) return candidate;
      }
    }
    return null;
  }

  private Object find(Obj self, Own own, String name) {
    try {
      if (self == app) return vm.findClass(name, false);
      String type = own.dex == null ? null : own.dex.local("L" + name.replace('.', '/') + ";");
      if (type != null) {
        vm.definition(type).requireLoadable();
        return vm.classObject(type);
      }
    } catch (Vm.Thrown t) {
      if (!(t.value instanceof NoClassDefFoundError why)) throw t;
      // A loader reports a class that cannot be loaded as not found, and why as a suppressed exception.
      ClassNotFoundException none = new ClassNotFoundException(name);
      none.addSuppressed(why);
      throw new Vm.Thrown(none);
    }
    throw new Vm.Thrown(new ClassNotFoundException(own.dex == null ? name : "Didn't find class " + name + " on path: " + own.dex));
  }

  private Object load(Obj self, Own own, String name) {
    if (self == app) return find(self, own, name);
    if (self == boot) {
      Vm.Type found = (Vm.Type) find(app, own, name);
      String type = found.descriptor().replace("[", "");
      if (Kit.has(type) || vm.declaringDex(type) == null) return found;
      throw new Vm.Thrown(new ClassNotFoundException(name));
    }
    if (own.dex != null && own.dex.delegateLast && own.dex.local("L" + name.replace('.', '/') + ";") != null)
      return find(self, own, name);
    try {
      return vm.call(own.parent == null ? boot : own.parent, "loadClass", "(Ljava/lang/String;)Ljava/lang/Class;", name);
    } catch (Vm.Thrown t) {
      if (!vm.isInstance(t.value, "Ljava/lang/ClassNotFoundException;")) throw t;
    }
    return vm.call(self, "findClass", "(Ljava/lang/String;)Ljava/lang/Class;", name);
  }

  private Object dexLoader(Obj self, String owner, String key, Object[] a) throws IOException {
    String source = vm.framework.context.sourceDir();
    int at = key.endsWith("Ljava/lang/ClassLoader;Z)V") ? a.length - 2 : a.length - 1;
    Object parent = a[at];
    String libraries = at > 1 ? (String) a[at - 1] : null;
    if (a[0] instanceof String path && (path.isEmpty() || Arrays.stream(path.split(":")).allMatch(source::equals))) {
      self.data = new Own(parent == null ? boot : parent == boot && !path.isEmpty() ? app : parent, null, null, libraries);
      return null;
    }
    GuestDex dex = attach(self, parent, new GuestDex.Input(vm, a[0], false), owner.equals("Ldalvik/system/DelegateLastClassLoader;"));
    self.data = new Own(parent, null, dex, libraries);
    return null;
  }

  /**
   * Classes a program made and defines in the app's own loader (Mockito's mocks) are the app's from then on. False when
   * one of them has a name the APK has too: those stay apart.
   */
  boolean define(GuestDex.Input input) {
    for (var file : input.files) for (int i = 0; i < file.classDefsSize; i++) if (vm.inApk(file.className(i))) return false;
    vm.appendPath(input.files);
    return true;
  }

  GuestDex attach(Obj loader, GuestDex.Input input) {
    Own own = (Own) loader.data;
    return attach(loader, loader == app ? app : own.parent, input, false);
  }

  private GuestDex attach(Obj loader, Object parent, GuestDex.Input input, boolean last) {
    Spaces spaces = vm.state(Spaces.class, Spaces::new);
    int id = spaces.ids.incrementAndGet();
    GuestDex dex = new GuestDex(vm, loader, parent, input, last, id);
    spaces.byPrefix.put(GuestDex.PREFIX + id, dex);
    return dex;
  }

  private static final class Providers implements Bridge.Internal {
    final Object service;
    final Obj loader; // null for the one of the thread
    List<Object> found;
    Providers(Object service, Obj loader) { this.service = service; this.loader = loader; }
  }

  private Object services(String key, Object receiver, Object[] a) throws IOException {
    switch (key) {
      case "load(Ljava/lang/Class;Ljava/lang/ClassLoader;)Ljava/util/ServiceLoader;":
      case "loadInstalled(Ljava/lang/Class;)Ljava/util/ServiceLoader;":
      case "load(Ljava/lang/Class;)Ljava/util/ServiceLoader;":
        Obj result = new Obj(SERVICES);
        result.data = new Providers(Objects.requireNonNull(a[0], "Service interface cannot be null"), a.length > 1 ? (Obj) Vm.ref(a[1]) : null);
        return result;
    }
    Providers p = (Providers) ((Obj) receiver).data;
    switch (key) {
      case "reload()V": p.found = null; return null;
      case "iterator()Ljava/util/Iterator;": return providers(p).iterator();
      case "spliterator()Ljava/util/Spliterator;": return providers(p).spliterator();
      case "forEach(Ljava/util/function/Consumer;)V":
        for (Object provider : providers(p)) vm.call(a[0], "accept", "(Ljava/lang/Object;)V", provider);
        return null;
      case "findFirst()Ljava/util/Optional;":
        return providers(p).stream().findFirst();
      case "toString()Ljava/lang/String;": return "java.util.ServiceLoader[" + ((Vm.Type) p.service).getTypeName() + "]";
      default: throw new UnsupportedOperationException(SERVICES + "." + key);
    }
  }

  private List<Object> providers(Providers p) throws IOException {
    if (p.found != null) return p.found;
    List<Object> found = new ArrayList<>();
    String type = ((Vm.Type) p.service).descriptor();
    // A test APK can contribute providers for a service defined by the app. Class lookup
    // uses app DEX first, then test DEX. Enumerate both descriptors in the same order.
    String path = "META-INF/services/" + vm.binaryName(type);
    var names = new LinkedHashSet<String>();
    // A plugin in the guest has its own JAR's, also when it asks with the thread's loader: that is the app's, whose would not fit its interface.
    Obj loader = p.loader == null || space(type) != null && !type.equals(inherited(p.loader, GuestDex.original(type))) ? defining(type) : p.loader;
    List<String> plugin = vm.framework.guestPlugins == null ? null : vm.framework.guestPlugins.providers(loader, path);
    if (plugin != null) names.addAll(plugin);
    else {
      providers(vm.resources, path, names);
      if (vm.instrumentation != null) providers(vm.instrumentation.test, path, names);
    }
    for (String name : names) {
      String candidate;
      try { candidate = ((Vm.Type) (plugin == null ? vm.findClass(name, false) : load(loader, (Own) loader.data, name))).descriptor(); }
      catch (Vm.Thrown missing) { throw new ServiceConfigurationError(vm.binaryName(type) + ": Provider " + name + " not found"); }
      if (!vm.assignable(candidate, type)) throw new ServiceConfigurationError(vm.binaryName(type) + ": Provider " + name + " not a subtype");
      found.add(vm.construct(candidate));
    }
    return p.found = Collections.unmodifiableList(found);
  }

  private static void providers(Resources resources, String path, Set<String> names) throws IOException {
    for (Resources.Source source : resources.installed()) {
      try (InputStream in = resources.file(source, path)) {
        if (in != null) names.addAll(providers(in));
      }
    }
  }

  /** The classes that a file of META-INF/services names. */
  static List<String> providers(InputStream in) {
    return new BufferedReader(new InputStreamReader(in, StandardCharsets.UTF_8)).lines()
        .map(line -> line.split("#", 2)[0].trim()).filter(line -> !line.isEmpty()).toList();
  }
}

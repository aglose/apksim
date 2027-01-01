package dev.apksim.art;

import java.io.*;
import java.lang.invoke.*;
import java.lang.reflect.Modifier;
import java.nio.file.*;
import java.util.*;
import java.util.concurrent.ConcurrentHashMap;
import java.util.function.Function;
import java.util.zip.ZipEntry;
import java.util.zip.ZipFile;

/**
 * JNI. ArmRuntime handles ARM64 libraries, interpreted or, on a Mac, run natively
 * (HostArm). On the host path
 * the JVM owns JNI conversion, JNI_OnLoad, RegisterNatives
 * and symbol mangling. JNI peers and reverse calls belong to a loader private to this VM.
 * Host JNI builds load only with --allow-native, with the simulator's host access. The guest cannot give the JVM an arbitrary load path.
 */
final class GuestNatives {
  private static final String ASSET_MANAGER = "Landroid/content/res/AssetManager;";
  private final Vm vm;
  private volatile Libraries libraries;
  private volatile Path translated; // the APK whose ARM64 code is interpreted
  private volatile ArmRuntime arm;
  private boolean childArm, forced;
  /** --move-shared-data. */
  boolean moveSharedData;
  private volatile List<String> skipped = List.of();
  private final Map<Vm.Obj, GuestDexNative> children = new IdentityHashMap<>();

  void skipLibraries(List<String> specs) {
    if (specs == null || specs.isEmpty()) { skipped = List.of(); return; }
    List<String> out = new ArrayList<>();
    for (String spec : specs) {
      if (spec == null) continue;
      for (String part : spec.split(",")) {
        String name = part.trim();
        if (!name.isEmpty()) out.add(name);
      }
    }
    skipped = List.copyOf(out);
  }

  /** Matches Robolectric's ElfLoader.skipped: "foo" -> libfoo.so, or exact file name with or without ".so". */
  boolean skipped(String soName) {
    if (soName == null || skipped.isEmpty()) return false;
    int slash = soName.lastIndexOf('/');
    String base = slash >= 0 ? soName.substring(slash + 1) : soName;
    for (String n : skipped) {
      if (base.equals("lib" + n + ".so") || base.equals(n) || base.equals(n + ".so") || ("lib" + base + ".so").equals(n)) return true;
    }
    return false;
  }

  synchronized GuestDexNative child(String owner) {
    if (!childArm || vm.networkAllowed || !translates()) throw failure("child JNI requires --translate-arm64 --no-network");
    Vm.Obj loader = vm.loaders.defining(owner);
    if (loader == vm.loaders.app()) throw failure("unknown child class loader");
    return children.computeIfAbsent(loader, l -> new GuestDexNative(vm, l));
  }

  void loadChild(String owner, String value, boolean absolute) {
    if (value != null) {
      String soName = absolute ? value.substring(value.lastIndexOf('/') + 1) : "lib" + value + ".so";
      if (skipped(soName)) throw failure((absolute ? value : "lib/" + abi() + "/" + soName) + " is skipped (--skip-library)");
    }
    GuestDexNative scope = child(owner);
    try {
      if (!absolute && !value.matches("[a-zA-Z0-9_+-][a-zA-Z0-9._+-]{0,199}"))
        throw new UnsatisfiedLinkError("invalid child library name");
      String path = absolute ? value : (String) vm.call(scope.loader, "findLibrary", "(Ljava/lang/String;)Ljava/lang/String;", value);
      if (path == null) throw new UnsatisfiedLinkError("ClassLoader couldn't find \"lib" + value + ".so\"");
      armRuntime().loadChild(scope, scope.entry(path));
    } catch (LinkageError e) { throw new Vm.Thrown(e); }
  }

  String abi() {
    if (translates()) return "arm64-v8a";
    return switch (System.getProperty("os.arch")) {
      case "aarch64", "arm64" -> "arm64-v8a";
      default -> "x86_64";
    };
  }

  boolean translates() { return translated != null; }

  /** What has run native code so far, or null. */
  ArmRuntime started() { return arm; }

  /**
   * The ARM64 runtime, or null without translation. It is made at its first use: an address space has megabytes of
   * tables, and many apps contain a library that they never load.
   */
  ArmRuntime armRuntime() {
    ArmRuntime made = arm;
    if (made != null || translated == null) return made;
    synchronized (this) {
      if (arm == null) {
        // Natively where the Mac can. Only now, as many apps never load what they contain.
        HostArm host = forced || !HostArm.possible() ? null : HostArm.prepare(this, translated, moveSharedData);
        arm = new ArmRuntime(vm, translated, host);
      }
      return arm;
    }
  }
  String stats() {
    ArmRuntime made = arm;
    return made != null ? made.stats() : translates() ? " arm64Calls=0 arm64Instructions=0 arm64Bytes=0" : "";
  }
  void detach() { if (arm != null) arm.detach(); }

  GuestNatives(Vm vm) { this.vm = vm; }

  enum Mode { OFF, ARM64, INTERPRET, ALLOW_HOST }

  // Choose a single ABI for the entire VM. Only --allow-native may prefer a host build to Android ARM64.
  void enable(Path apk, Mode mode) throws IOException {
    if (mode == Mode.OFF) return;
    String os = System.getProperty("os.name");
    boolean translate = mode != Mode.ALLOW_HOST;
    if (!translate && (os.equals("Mac OS X") || abi().equals("x86_64") && (os.equals("Linux") || os.startsWith("Windows")))) {
      String host = hostEntry("probe");
      String prefix = host.substring(0, host.lastIndexOf('/') + 1);
      String suffix = host.substring(host.lastIndexOf('.'));
      try (ZipFile zip = new ZipFile(apk.toFile())) {
        boolean arm64 = false, local = false;
        for (var entries = zip.entries(); entries.hasMoreElements();) {
          String path = entries.nextElement().getName();
          if (path.startsWith("lib/arm64-v8a/lib") && path.endsWith(".so")) arm64 = true;
          if (path.startsWith(prefix) && path.endsWith(suffix)
              || os.equals("Linux") && path.startsWith("lib/x86_64/lib") && path.endsWith(".so")) local = true;
        }
        translate = arm64 && !local;
      }
    }
    if (translate) {
      forced = mode == Mode.INTERPRET;
      childArm = forced && !vm.networkAllowed;
      translated = apk;
      if (forced || !HostArm.possible()) System.err.println("[apksim] art: interpreting ARM64 Android libraries");
    } else libraries = new Libraries(vm, apk);
  }

  private Libraries enabled() {
    Libraries l = libraries;
    if (l == null) throw failure("no ARM64 library to load: the APK has none, or --no-native keeps them out");
    return l;
  }

  private static Vm.Thrown failure(String message) {
    return new Vm.Thrown(new UnsatisfiedLinkError(message));
  }

  // System.load on an APK member is a request for a translated module only.
  // The actual filename is always resolved by ArmElf inside the selected APK.
  void loadApkEntry(String path) {
    Objects.requireNonNull(path);
    int slash = path.lastIndexOf('/');
    String soName = slash >= 0 ? path.substring(slash + 1) : path;
    if (skipped(soName)) throw failure(path + " is skipped (--skip-library)");
    if (translates() && path.startsWith("/system/lib64/") && ArmElf.systemLibrary(soName)) {
      armRuntime().load(soName);
      return;
    }
    // Also by its place in nativeLibraryDir, which is where the system extracts a compressed library to.
    String prefix = vm.framework.context.sourceDir().replaceFirst("/[^/]*$", "/lib/arm64/lib");
    if (path.contains("!")) {
      String apk = path.substring(0, path.indexOf('!'));
      if (!apk.equals(vm.framework.context.sourceDir()) && vm.resources.archive(apk) == null)
        throw failure("expected an ARM64 library inside the installed APK");
      prefix = apk + "!/lib/arm64-v8a/lib";
    }
    if (!translates() || !path.startsWith(prefix) || !path.endsWith(".so") || path.length() <= prefix.length() + 3)
      throw failure("expected an ARM64 library inside the installed APK");
    load(path.substring(prefix.length(), path.length() - 3));
  }

  void load(String name) {
    try {
      Objects.requireNonNull(name);
      String soName = "lib" + name + ".so";
      if (skipped(soName)) throw failure("lib/" + abi() + "/" + soName + " is skipped (--skip-library)");
      if (translates()) armRuntime().load(name);
      else enabled().load(name);
    } catch (IOException e) {
      throw failure(name + ": " + e.getMessage());
    } catch (LinkageError e) {
      throw new Vm.Thrown(e);
    }
  }

  Object invoke(String owner, String key, int flags, Object[] words) {
    try {
      if (owner.startsWith(GuestDex.PREFIX)) child(owner); // no fallback to host JNI
      if (translates()) return armRuntime().invoke(owner, key, flags, words);
      Libraries l = enabled();
      return l.target(owner, key, flags).call(l, words);
    } catch (ReflectiveOperationException | TypeNotPresentException e) {
      throw failure(owner + "." + key + ": " + e);
    } catch (LinkageError e) {
      throw new Vm.Thrown(e);
    }
  }

  // Defined again in each app's loader. System.load is caller-sensitive and the loading class
  // determines the loader that sees that library and resolves JNI_OnLoad's FindClass requests.
  public static final class Load {
    public static void from(String path) { System.load(path); }
  }

  static String hostEntry(String name) {
    String os = System.getProperty("os.name");
    String arch = switch (System.getProperty("os.arch")) {
      case "aarch64", "arm64" -> "arm64";
      case "amd64", "x86_64" -> "x86_64";
      default -> throw failure("unsupported JNI architecture");
    };
    String platform = os.startsWith("Windows") ? "windows" : os.equals("Mac OS X") ? "macos" :
        os.equals("Linux") ? "linux" : null;
    if (platform == null) throw failure("unsupported JNI host");
    return "assets/apksim/jni/" + platform + "-" + arch + "/" + System.mapLibraryName(name);
  }

  private static final class Libraries extends ClassLoader {
    private final Vm vm;
    private final Path apk;
    // Created on the app looper, even when a worker makes the first load request.
    private final int mainTid = GuestThreads.kernelTid();
    private final MethodHandle load;
    private MethodHandle elf;
    private Path elfDirectory;
    private final Set<String> loaded = new HashSet<>();
    private final Map<String, Target> targets = new ConcurrentHashMap<>();
    private final Set<String> loading = new HashSet<>();
    private static final String VALUE = "\\[*(?:[ZBCSIJFD]|Ljava/lang/String;)";
    private static final java.util.regex.Pattern CALLBACK =
        java.util.regex.Pattern.compile("\\((?:" + VALUE + ")*+\\)(?:V|" + VALUE + ")");

    Libraries(Vm vm, Path apk) throws IOException {
      super(ClassLoader.getPlatformClassLoader());
      this.vm = vm;
      this.apk = apk;
      try {
        Class<?> helper = helper(Load.class.getName());
        load = MethodHandles.publicLookup().findStatic(helper, "from", MethodType.methodType(void.class, String.class));
      } catch (ReflectiveOperationException e) {
        throw new IOException(e);
      }
    }

    private Class<?> helper(String name) throws IOException {
      try (InputStream in = GuestNatives.class.getResourceAsStream("/" + name.replace('.', '/') + ".class")) {
        if (in == null) throw new IOException("missing JNI helper " + name);
        byte[] code = in.readAllBytes();
        return defineClass(name, code, 0, code.length);
      }
    }

    // Optional Linux support. Only take the companion built next to this jar, never a library
    // from the working directory, java.library.path or an APK-supplied search path.
    private Path bridge() throws IOException {
      try {
        var source = GuestNatives.class.getProtectionDomain().getCodeSource();
        if (source == null) return null;
        Path jar = Path.of(source.getLocation().toURI());
        Path path = jar.resolveSibling("art-elf.so");
        return Files.isRegularFile(jar) && Files.isRegularFile(path) ? path : null;
      } catch (java.net.URISyntaxException e) {
        throw new IOException(e);
      }
    }

    private static void extract(ZipFile zip, ZipEntry entry, Path file) throws IOException {
      file.toFile().deleteOnExit();
      long size = entry.getSize();
      if (size < 1 || size > 256L << 20) throw failure("invalid JNI size for " + entry.getName());
      try (InputStream in = zip.getInputStream(entry); OutputStream out = Files.newOutputStream(file)) {
        byte[] buffer = new byte[65536];
        for (long left = size; left > 0;) {
          int n = in.read(buffer, 0, (int) Math.min(left, buffer.length));
          if (n == -1) throw new EOFException("truncated JNI library");
          out.write(buffer, 0, n);
          left -= n;
        }
      }
    }

    private static boolean elfInitHookInstalled;

    private void initElf(Path bridge, ZipFile zip, String prefix) throws Throwable {
      Path dir = Files.createTempDirectory("apksim-art-elf-").toAbsolutePath();
      dir.toFile().deleteOnExit();
      // The loader resolves DT_NEEDED by file name beside the requested module.
      long total = 0;
      for (var entries = zip.entries(); entries.hasMoreElements();) {
        ZipEntry e = entries.nextElement();
        if (!e.getName().startsWith(prefix)) continue;
        String name = e.getName().substring(prefix.length());
        if (!name.matches("lib[a-zA-Z0-9._+-]+\\.so")) continue;
        if ((total += e.getSize()) > 1L << 30) throw failure("APK native libraries exceed 1 GiB");
        extract(zip, e, Files.createFile(dir.resolve(name)));
      }
      Path copy = Files.copy(bridge, dir.resolve("art-elf.so"));
      copy.toFile().deleteOnExit();
      load.invokeExact(copy.toString());
      Class<?> helper = helper("dev.apksim.ElfLoader");
      synchronized (GuestNatives.class) {
        if (!elfInitHookInstalled) {
          MethodHandles.publicLookup().findStatic(helper, "nativeInstallInitHook", MethodType.methodType(void.class))
              .invokeExact();
          elfInitHookInstalled = true;
        }
      }
      MethodHandles.publicLookup().findStatic(helper, "nativeMainTid", MethodType.methodType(void.class, int.class))
          .invokeExact(mainTid);
      elf = MethodHandles.publicLookup().findStatic(helper, "open",
          MethodType.methodType(void.class, String.class, String.class, Function.class));
      elfDirectory = dir;
    }

    synchronized void load(String name) throws IOException {
      if (!name.matches("[a-zA-Z0-9_+-][a-zA-Z0-9._+-]{0,199}")) throw failure("invalid JNI library name");
      if (loaded.contains(name) || !loading.add(name)) return;
      try {
        loadFromApk(name);
        loaded.add(name);
      } finally {
        loading.remove(name);
      }
    }

    private void loadFromApk(String name) throws IOException {
      String path = hostEntry(name);
      try (ZipFile zip = new ZipFile(apk.toFile())) {
        ZipEntry entry = zip.getEntry(path);
        if (entry == null && System.getProperty("os.name").equals("Linux")) {
          String prefix = path.contains("-arm64/") ? "lib/arm64-v8a/" : "lib/x86_64/";
          String file = "lib" + name + ".so";
          entry = zip.getEntry(prefix + file);
          Path bridge = entry == null ? null : bridge();
          if (bridge != null) {
            if (elf == null) initElf(bridge, zip, prefix);
            Function<String, Map<String, Integer>> methods = vm::nativeMethods;
            elf.invokeExact(elfDirectory.resolve(file).toString(), elfDirectory.toString(), methods);
            return;
          }
        }
        if (entry == null) throw failure("no host-compatible JNI library in APK for " + name + " (expected " + path + ")");
        Path file = Files.createTempFile("apksim-art-jni-", path.substring(path.lastIndexOf('.')));
        extract(zip, entry, file);
        try {
          load.invokeExact(file.toAbsolutePath().toString());
        } catch (UnsatisfiedLinkError e) {
          if (!entry.getName().startsWith("lib/")) throw e;
          throw failure(entry.getName() + " needs a compatible host build or scripts/build-art-elf.sh: " + e);
        }
      } catch (IOException e) {
        throw e;
      } catch (Throwable t) {
        throw ended(vm, t);
      }
    }

    @Override protected Class<?> findClass(String name) throws ClassNotFoundException {
      String internal = name.replace('.', '/');
      String owner = "L" + internal + ";";
      // Only the Linux ELF shim needs this platform peer. It holds the guest object and provides
      // the current configuration to native/assets.c, even from an attached native thread.
      Map<String, Integer> methods = elf != null && owner.equals(ASSET_MANAGER)
          ? Map.of("$apksim$configuration()[I", 0) : vm.bridgeMethods(owner);
      if (methods == null) throw new ClassNotFoundException(name);
      Map<String, MethodType> signatures = new LinkedHashMap<>();
      List<MethodHandle> callbacks = new ArrayList<>();
      // Never resolve arbitrary guest classes while generating the peer, nor attach a guest
      // finalizer to a JVM object. Native declarations keep their original descriptors.
      for (var it = methods.entrySet().iterator(); it.hasNext();) {
        var method = it.next();
        String key = method.getKey();
        int at = key.indexOf('(');
        String descriptor = key.substring(at);
        int flags = method.getValue();
        if (key.equals("finalize()V")) { it.remove(); continue; }
        if (key.startsWith("<")) {
          if (!NativeClass.isNativeInitializer(key, flags)) it.remove();
          continue;
        }
        if (Modifier.isNative(flags)) continue;
        if (!CALLBACK.matcher(descriptor).matches()) { it.remove(); continue; }
        MethodType type = MethodType.fromMethodDescriptorString(descriptor, this);
        int slots = 0;
        for (Class<?> param : type.parameterArray()) slots += param == long.class || param == double.class ? 2 : 1;
        if (slots > 252) { it.remove(); continue; }
        signatures.put(key, type);
        callbacks.add(new Callback(vm, owner, key.substring(0, at), descriptor, type,
            Modifier.isStatic(flags)).handle());
      }
      byte[] bytes = NativeClass.emit(internal, methods, signatures);
      Class<?> peer = defineClass(name, bytes, 0, bytes.length);
      try {
        MethodHandles.privateLookupIn(peer, MethodHandles.lookup())
            .findStaticVarHandle(peer, "$apksim$callbacks", MethodHandle[].class).set(callbacks.toArray(MethodHandle[]::new));
      } catch (ReflectiveOperationException e) {
        throw new ClassNotFoundException(name, e);
      }
      return peer;
    }

    Target target(String owner, String key, int flags) throws ReflectiveOperationException {
      String id = owner + key;
      Target existing = targets.get(id);
      if (existing != null) return existing;
      Class<?> type = loadClass(owner.substring(1, owner.length() - 1).replace('/', '.'));
      if (type.getClassLoader() != this) throw failure("unexpected JNI owner " + owner);
      int start = key.indexOf('(');
      boolean isStatic = Modifier.isStatic(flags);
      String name = NativeClass.peerMethodName(key.substring(0, start), isStatic);
      MethodType signature = MethodType.fromMethodDescriptorString(key.substring(start), this);
      for (Class<?> param : signature.parameterArray()) {
        if (elf != null && param.getClassLoader() == this && param.descriptorString().equals(ASSET_MANAGER)) continue;
        supported(param);
      }
      supported(signature.returnType());
      MethodHandles.Lookup lookup = MethodHandles.publicLookup();
      MethodHandle handle = isStatic ? lookup.findStatic(type, name, signature) : lookup.findVirtual(type, name, signature);
      Target target = new Target(handle, isStatic ? null : type, signature);
      targets.put(id, target);
      return target;
    }

    private static void supported(Class<?> type) {
      while (type.isArray()) type = type.getComponentType();
      if (!type.isPrimitive() && type != String.class)
        throw failure("unsupported JNI parameter or return type " + type.getTypeName());
    }

    private Object peer(Vm.Obj object, Class<?> type) throws ReflectiveOperationException {
      // Keep both halves alive together, even for a JNI global reference. Using guest objects as
      // keys in a WeakHashMap could itself call the app's hashCode or conflate equal receivers.
      String key = "@jni:" + type.getName();
      synchronized (object) {
        if (object.fields == null) object.fields = Collections.synchronizedMap(new HashMap<>());
        Object peer = object.fields.get(key);
        if (peer == null) {
          peer = type.getConstructor(Object.class).newInstance(object);
          object.fields.put(key, peer);
        }
        return peer;
      }
    }
  }

  /** All that native code ends with is the app's, whoever made it, but for the engine's own failure in a call that it made. */
  private static RuntimeException ended(Vm vm, Throwable t) {
    if (!Boolean.TRUE.equals(vm.stack.failure(t))) return vm.bridge.app(t);
    if (t instanceof Error own) throw own;
    return (RuntimeException) t;
  }

  private record Callback(Vm vm, String owner, String name, String descriptor, MethodType type, boolean isStatic) {
    MethodHandle handle() {
      try {
        return MethodHandles.lookup().findVirtual(Callback.class, "call",
            MethodType.methodType(Object.class, Object.class, Object[].class)).bindTo(this)
            .asCollector(Object[].class, type.parameterCount()).asType(type.insertParameterTypes(0, Object.class));
      } catch (ReflectiveOperationException e) {
        throw new AssertionError(e);
      }
    }

    private Object call(Object receiver, Object[] args) throws Throwable {
      for (int i = 0; i < args.length; i++)
        args[i] = Core.guest(vm, args[i], type.parameterType(i).descriptorString());
      try {
        if (owner.equals(ASSET_MANAGER) && name.equals("$apksim$configuration") && receiver instanceof Vm.Obj manager)
          return ArtConfiguration.snapshot(vm, manager);
        Object result;
        if (isStatic) result = vm.callStatic(owner, name, descriptor, args);
        else if (receiver instanceof Vm.Obj peer) result = vm.call(peer, name, descriptor, args);
        else throw failure("JNI receiver was not created by the interpreter");
        String ret = type.returnType().descriptorString();
        return Vm.reference(ret) ? Vm.ref(result) : ret.equals("V") ? null : Core.host(result, ret);
      } catch (Vm.Thrown thrown) {
        // Native code sees the actual platform exception and can use ExceptionCheck and clear it.
        if (thrown.value instanceof Throwable error) throw error;
        throw thrown;
      } catch (RuntimeException | Error own) {
        vm.stack.failed(own);
        throw own;
      }
    }
  }

  private record Target(MethodHandle handle, Class<?> owner, MethodType signature) {
    Object call(Libraries l, Object[] words) throws ReflectiveOperationException {
      Object[] args = new Object[handle.type().parameterCount()];
      int index = 0, word = 0;
      if (owner != null) args[index++] = l.peer((Vm.Obj) words[word++], owner);
      for (int i = 0; i < signature.parameterCount(); i++) {
        String desc = signature.parameterType(i).descriptorString();
        Object value = words[word];
        if (desc.equals(ASSET_MANAGER) && Vm.ref(value) != null) {
          if (!(value instanceof Vm.Obj manager) || !manager.type.equals(ASSET_MANAGER)) throw failure("expected AssetManager");
          args[index++] = l.peer(manager, signature.parameterType(i));
        } else args[index++] = Vm.reference(desc) ? Vm.ref(value) : Core.host(value, desc);
        word += Vm.wide(desc) ? 2 : 1;
      }
      Object result;
      try {
        result = handle.invokeWithArguments(args);
      } catch (Throwable t) {
        throw ended(l.vm, t);
      }
      return Core.guest(l.vm, result, signature.returnType().descriptorString());
    }
  }
}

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

  String splitLibrary(String file) { return vm.resources.installed().size() > 1 ? vm.storage.splitLibrary(file) : null; }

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
    if (translates() && path.contains("!") && soName.startsWith("lib") && soName.length() > 6) {
      String split = splitLibrary(soName);
      if (split != null) {
        if (!split.equals(path)) throw failure("wrong split for " + soName);
        load(soName.substring(3, soName.length() - 3));
        return;
      }
    }
    String prefix = path.contains("!") ? vm.framework.context.sourceDir() + "!/lib/arm64-v8a/lib"
        : vm.framework.context.sourceDir().replaceFirst("/[^/]*$", "/lib/arm64/lib");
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

  /** Token for the peer wrapper constructor, defined in each app's JNI loader. */
  public static final class Mark {}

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
    private final Class<?> mark;
    private MethodHandle elf;
    private Path elfDirectory;
    private final Set<String> loaded = new HashSet<>();
    private final Map<String, Target> targets = new ConcurrentHashMap<>();
    private final Set<String> loading = new HashSet<>();

    Libraries(Vm vm, Path apk) throws IOException {
      super(ClassLoader.getPlatformClassLoader());
      this.vm = vm;
      this.apk = apk;
      try {
        Class<?> helper = helper(Load.class.getName());
        mark = helper(Mark.class.getName());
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
      DexClass defined = vm.definition(owner);
      boolean isInterface = defined != null && defined.isInterface;
      // HotSpot rejects ACC_NATIVE on an interface method, including a native <clinit>.
      boolean jvmInterface = isInterface && methods.values().stream().noneMatch(Modifier::isNative);
      String superclass = jvmInterface ? "java/lang/Object" : hostSuper(defined);
      String[] interfaces = jvmInterface ? new String[0] : peerInterfaces(defined);
      Map<String, MethodType> signatures = new LinkedHashMap<>();
      List<String> pending = new ArrayList<>();
      // Native declarations keep their original descriptors. Guest constructors allocate the
      // interpreter object so NewObject and Throw can use the peer. Skip the class initializer.
      // Emit from erased types first: resolving a self-typed signature would re-enter findClass.
      for (var it = methods.entrySet().iterator(); it.hasNext();) {
        var method = it.next();
        String key = method.getKey();
        String descriptor = key.substring(key.indexOf('('));
        if (key.equals("finalize()V")) { it.remove(); continue; }
        boolean nativeInitializer = NativeClass.isNativeInitializer(key, method.getValue());
        if (key.equals("<clinit>()V") && !nativeInitializer) { it.remove(); continue; }
        if (isInterface && key.startsWith("<init>")) { it.remove(); continue; }
        if (isInterface && !Modifier.isAbstract(method.getValue()) && !nativeInitializer) { it.remove(); continue; }
        if (Modifier.isNative(method.getValue())) continue;
        if (!peerDescriptor(descriptor) || !peerSignature(descriptor)) { it.remove(); continue; }
        // Only an interface peer keeps a method abstract. A class peer forwards it, so the peer can be constructed.
        if (jvmInterface && Modifier.isAbstract(method.getValue())) continue;
        MethodType erased = erasedType(descriptor);
        signatures.put(key, key.startsWith("<init>") ? erased.changeReturnType(Object.class) : erased);
        pending.add(key);
      }
      byte[] bytes = NativeClass.emit(internal, superclass, interfaces, jvmInterface, methods, signatures);
      Class<?> peer = defineClass(name, bytes, 0, bytes.length);
      if (pending.isEmpty()) return peer;
      List<MethodHandle> callbacks = new ArrayList<>();
      for (String key : pending) {
        int at = key.indexOf('(');
        String descriptor = key.substring(at);
        MethodType type = signatures.get(key);
        int flags = methods.get(key);
        if (key.startsWith("<init>")) callbacks.add(new Constructor(this, owner, descriptor, type.changeReturnType(void.class)).handle());
        else callbacks.add(new Callback(this, owner, key.substring(0, at), descriptor, type,
            Modifier.isStatic(flags)).handle());
      }
      try {
        MethodHandles.privateLookupIn(peer, MethodHandles.lookup())
            .findStaticVarHandle(peer, "$apksim$callbacks", MethodHandle[].class).set(callbacks.toArray(MethodHandle[]::new));
      } catch (ReflectiveOperationException e) {
        throw new ClassNotFoundException(name, e);
      }
      return peer;
    }

    private static MethodType erasedType(String descriptor) {
      int end = descriptor.indexOf(')');
      List<Class<?>> params = new ArrayList<>();
      for (int i = 1; i < end;) {
        int start = i;
        while (descriptor.charAt(i) == '[') i++;
        if (descriptor.charAt(i) == 'L') i = descriptor.indexOf(';', i) + 1;
        else i++;
        String part = descriptor.substring(start, i);
        params.add(switch (part) {
          case "Z" -> boolean.class;
          case "B" -> byte.class;
          case "S" -> short.class;
          case "C" -> char.class;
          case "I" -> int.class;
          case "J" -> long.class;
          case "F" -> float.class;
          case "D" -> double.class;
          default -> part.equals("Ljava/lang/String;") ? String.class : Object.class;
        });
      }
      String ret = descriptor.substring(end + 1);
      Class<?> returns = switch (ret) {
        case "V" -> void.class;
        case "Z" -> boolean.class;
        case "B" -> byte.class;
        case "S" -> short.class;
        case "C" -> char.class;
        case "I" -> int.class;
        case "J" -> long.class;
        case "F" -> float.class;
        case "D" -> double.class;
        default -> ret.equals("Ljava/lang/String;") ? String.class : Object.class;
      };
      return MethodType.methodType(returns, params);
    }

    private static boolean peerDescriptor(String descriptor) {
      int end = descriptor.indexOf(')');
      if (end < 1) return false;
      int slots = 0;
      for (int i = 1; i < end;) {
        char c = descriptor.charAt(i);
        if (c == 'J' || c == 'D') slots += 2;
        else slots++;
        if (c == '[') { while (descriptor.charAt(i) == '[') i++; }
        if (descriptor.charAt(i) == 'L') i = descriptor.indexOf(';', i) + 1;
        else i++;
        if (slots > 252) return false;
      }
      return true;
    }

    private String[] peerInterfaces(DexClass defined) throws ClassNotFoundException {
      if (defined == null) return new String[0];
      List<String> out = new ArrayList<>();
      for (String iface : defined.interfaces) {
        if (vm.definition(iface) != null) {
          Class<?> peer = loadClass(iface.substring(1, iface.length() - 1).replace('/', '.'));
          if (peer.isInterface()) out.add(iface.substring(1, iface.length() - 1));
        } else {
          Class<?> host = HostApi.type(iface);
          if (host != null && host.isInterface()) out.add(host.getName().replace('.', '/'));
        }
      }
      return out.toArray(String[]::new);
    }

    private String hostSuper(DexClass defined) {
      // Only a Throwable peer needs the host superclass, so IsInstanceOf and Throw see the app's type.
      // An app class that extends ArrayList stays an Object peer: an empty ArrayList would be a wrong answer.
      for (String parent = defined == null ? null : defined.parent; parent != null; parent = vm.superType(parent)) {
        if (vm.definition(parent) != null) continue;
        Class<?> host = HostApi.type(parent);
        if (host == null || !Throwable.class.isAssignableFrom(host)) continue;
        try {
          host.getConstructor();
          return host.getName().replace('.', '/');
        } catch (NoSuchMethodException ignored) {}
      }
      return "java/lang/Object";
    }

    private boolean peerFieldType(String type) {
      while (type.startsWith("[")) type = type.substring(1);
      if (type.length() == 1) return true;
      if (type.equals("Ljava/lang/String;") || type.equals("Ljava/lang/Object;")) return true;
      if (HostApi.boot(type)) return HostApi.type(type) != null;
      // Arrays of app classes stay off the peer, as on main.
      return false;
    }

    private boolean peerSignature(String descriptor) {
      int end = descriptor.indexOf(')');
      for (int i = 1; i < end;) {
        int start = i;
        while (descriptor.charAt(i) == '[') i++;
        if (descriptor.charAt(i) == 'L') i = descriptor.indexOf(';', i) + 1;
        else i++;
        if (!peerArgType(descriptor.substring(start, i))) return false;
      }
      return peerArgType(descriptor.substring(end + 1));
    }

    private boolean peerArgType(String type) {
      if (type.startsWith("[")) return peerFieldType(type);
      if (type.length() == 1) return true;
      if (type.equals("Ljava/lang/String;") || type.equals("Ljava/lang/Object;")) return true;
      if (HostApi.boot(type)) return HostApi.type(type) != null;
      return vm.definition(type) != null;
    }

    Target target(String owner, String key, int flags) throws ReflectiveOperationException {
      String id = owner + key;
      Target existing = targets.get(id);
      if (existing != null) return existing;
      Class<?> type = loadClass(owner.substring(1, owner.length() - 1).replace('/', '.'));
      if (type.getClassLoader() != this) throw failure("unexpected JNI owner " + owner);
      int start = key.indexOf('(');
      boolean isStatic = Modifier.isStatic(flags);
      String name = NativeClass.peerMethodName(key.substring(0, start), isStatic, Modifier.isNative(flags));
      MethodType signature = MethodType.fromMethodDescriptorString(key.substring(start), this);
      for (Class<?> param : signature.parameterArray()) {
        if (elf != null && param.getClassLoader() == this && param.descriptorString().equals(ASSET_MANAGER)) continue;
        supported(param);
      }
      supported(signature.returnType());
      MethodHandle handle;
      if (isStatic) handle = MethodHandles.publicLookup().findStatic(type, name, signature);
      else {
        // Bind the declaring class, including a private native method, so a subclass peer cannot steal the call.
        MethodHandles.Lookup lookup = MethodHandles.privateLookupIn(type, MethodHandles.lookup());
        handle = lookup.findSpecial(type, name, signature, type);
      }
      Target target = new Target(handle, isStatic ? null : type, signature);
      targets.put(id, target);
      return target;
    }

    private static void supported(Class<?> type) {
      if (!type.isArray()) return;
      Class<?> element = type;
      while (element.isArray()) element = element.getComponentType();
      if (!element.isPrimitive() && element != String.class)
        throw failure("unsupported JNI parameter or return type " + type.getTypeName());
    }

    Object host(Object value, String descriptor) throws ReflectiveOperationException {
      value = Vm.ref(value);
      if (value == null || !Vm.reference(descriptor)) return value == null ? null : Core.host(value, descriptor);
      if (descriptor.equals("Ljava/lang/String;") || descriptor.startsWith("[")) return value;
      if (value instanceof Vm.Obj object) {
        String type = descriptor;
        DexClass defined = descriptor.startsWith("L") ? vm.definition(descriptor) : null;
        // An interface peer cannot be constructed. The object's own class implements it.
        if (defined != null && defined.isInterface && object.type != null) type = object.type;
        if (type.startsWith("L")) {
          Class<?> peer = loadClass(type.substring(1, type.length() - 1).replace('/', '.'));
          if (peer.getClassLoader() == this) return peer(object, peer);
        }
      }
      return vm.bridge.toHost(value, Object.class);
    }

    Object guest(Object value, String descriptor) {
      if (value == null) return null;
      if (!Vm.reference(descriptor) || descriptor.equals("Ljava/lang/String;") || descriptor.startsWith("["))
        return Core.guest(vm, value, descriptor);
      Object unwrapped = unwrap(value);
      return unwrapped != null ? unwrapped : Core.guest(vm, value, descriptor);
    }

    Object unwrap(Object value) {
      if (value == null || value instanceof Vm.Obj || value instanceof String) return value;
      if (value.getClass().getClassLoader() != this) return vm.bridge.toGuest(value);
      try {
        java.lang.reflect.Field receiver = value.getClass().getDeclaredField("$apksim$receiver");
        receiver.setAccessible(true);
        return receiver.get(value);
      } catch (ReflectiveOperationException e) {
        return vm.bridge.toGuest(value);
      }
    }

    private Object peer(Vm.Obj object, Class<?> type) throws ReflectiveOperationException {
      // Keep both halves alive together, even for a JNI global reference. Using guest objects as
      // keys in a WeakHashMap could itself call the app's hashCode or conflate equal receivers.
      String key = "@jni:" + type.getName();
      synchronized (object) {
        if (object.fields == null) object.fields = Collections.synchronizedMap(new HashMap<>());
        Object peer = object.fields.get(key);
        if (peer == null) {
          peer = type.getConstructor(Object.class, mark).newInstance(object, null);
          object.fields.put(key, peer);
        }
        return peer;
      }
    }
  }

  private static String[] parameterDescriptors(String descriptor) {
    int end = descriptor.indexOf(')');
    List<String> params = new ArrayList<>();
    for (int i = 1; i < end;) {
      int start = i;
      while (descriptor.charAt(i) == '[') i++;
      if (descriptor.charAt(i) == 'L') i = descriptor.indexOf(';', i) + 1;
      else i++;
      params.add(descriptor.substring(start, i));
    }
    return params.toArray(String[]::new);
  }

  /** All that native code ends with is the app's, whoever made it, but for the engine's own failure in a call that it made. */
  private static RuntimeException ended(Vm vm, Throwable t) {
    if (t != null && t.getClass().getClassLoader() instanceof Libraries libraries) {
      Object guest = libraries.unwrap(t);
      if (guest instanceof Vm.Obj obj && obj.data instanceof Throwable host) t = host;
      else if (guest instanceof Throwable host) t = host;
    }
    if (!Boolean.TRUE.equals(vm.stack.failure(t))) return vm.bridge.app(t);
    if (t instanceof Error own) throw own;
    return (RuntimeException) t;
  }

  private record Callback(Libraries libraries, String owner, String name, String descriptor, MethodType type, boolean isStatic) {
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
      Vm vm = libraries.vm;
      String[] params = parameterDescriptors(descriptor);
      for (int i = 0; i < args.length; i++)
        args[i] = libraries.guest(args[i], params[i]);
      try {
        if (owner.equals(ASSET_MANAGER) && name.equals("$apksim$configuration") && receiver instanceof Vm.Obj manager)
          return ArtConfiguration.snapshot(vm, manager);
        Object result;
        if (isStatic) result = vm.callStatic(owner, name, descriptor, args);
        else if (receiver instanceof Vm.Obj peer) result = vm.call(peer, name, descriptor, args);
        else throw failure("JNI receiver was not created by the interpreter");
        String ret = descriptor.substring(descriptor.indexOf(')') + 1);
        if (ret.equals("V")) return null;
        return Vm.reference(ret) ? libraries.host(result, ret) : Core.host(result, ret);
      } catch (Vm.Thrown thrown) {
        // Native code sees the actual platform exception and can use ExceptionCheck and clear it.
        if (thrown.value instanceof Throwable error) throw error;
        throw thrown;
      } catch (RuntimeException | Error own) {
        vm.stack.failed(own);
        throw own;
      } catch (ReflectiveOperationException e) {
        throw new ClassCastException(e.toString());
      }
    }
  }

  private record Constructor(Libraries libraries, String owner, String descriptor, MethodType type) {
    MethodHandle handle() {
      try {
        return MethodHandles.lookup().findVirtual(Constructor.class, "call",
            MethodType.methodType(Object.class, Object[].class)).bindTo(this)
            .asCollector(Object[].class, type.parameterCount()).asType(type.changeReturnType(Object.class));
      } catch (ReflectiveOperationException e) {
        throw new AssertionError(e);
      }
    }

    private Object call(Object[] args) throws Throwable {
      Vm vm = libraries.vm;
      String[] params = parameterDescriptors(descriptor);
      for (int i = 0; i < args.length; i++)
        args[i] = libraries.guest(args[i], params[i]);
      try {
        return vm.construct(owner, descriptor, args);
      } catch (Vm.Thrown thrown) {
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
        } else args[index++] = Vm.reference(desc) ? l.host(value, desc) : Core.host(value, desc);
        word += Vm.wide(desc) ? 2 : 1;
      }
      Object result;
      try {
        result = handle.invokeWithArguments(args);
      } catch (Throwable t) {
        throw ended(l.vm, t);
      }
      String ret = signature.returnType().descriptorString();
      return Vm.reference(ret) ? l.guest(result, ret) : Core.guest(l.vm, result, ret);
    }
  }
}

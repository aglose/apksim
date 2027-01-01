package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import java.io.*;
import java.nio.charset.StandardCharsets;
import java.util.*;

/** System, Runtime and process calls. The guest sees an Android process, never this one's environment. */
final class GuestSystem {
  private static final String SYSTEM = "Ljava/lang/System;", RUNTIME = "Ljava/lang/Runtime;", BUILDER = "Ljava/lang/ProcessBuilder;";
  static final Map<String, String> ENV = Map.of("ANDROID_ROOT", "/system", "ANDROID_DATA", "/data",
      "ANDROID_STORAGE", "/storage", "EXTERNAL_STORAGE", "/storage/emulated/0", "ANDROID_ASSETS", "/system/app",
      "ANDROID_BOOTLOGO", "1", "PATH", "/product/bin:/apex/com.android.runtime/bin:/apex/com.android.art/bin:/system_ext/bin:"
          + "/system/bin:/system/xbin:/odm/bin:/vendor/bin:/vendor/xbin");
  private final Vm vm;
  private Properties properties;
  private final Map<String, String> variables = new TreeMap<>(ENV);

  String variable(String name) { synchronized (variables) { return variables.get(name); } }
  Map<String, String> variables() { synchronized (variables) { return new TreeMap<>(variables); } }
  /** Sets or, with null, removes a variable of the process, which native code sees too. */
  void variable(String name, String value) {
    changed(name, value); // first: a runtime made meanwhile starts with it
    ArmRuntime arm = vm.natives.started();
    if (arm != null) {
      arm.mem.idle.enter();
      try { arm.libc.variable(name, value); }
      finally { arm.mem.idle.leave(); }
    }
  }
  void changed(String name, String value) { synchronized (variables) { if (value == null) variables.remove(name); else variables.put(name, value); } }
  private final Set<Object> hooks = Collections.newSetFromMap(new IdentityHashMap<>());
  volatile PrintStream out = stream(System.out), err = stream(System.err);
  volatile Object urls; // the app's URLStreamHandlerFactory
  volatile Object cookies; // the app's default CookieHandler
  volatile InputStream in = InputStream.nullInputStream();

  /** Ends the app's process. Tests replace it. */
  volatile java.util.function.IntConsumer exit = status -> {
    System.out.flush();
    System.err.println("[apksim] the app called System.exit(" + status + ")");
    Standby.exit(status);
  };

  // Null until the app chooses one, then independent of the resource configuration.
  private volatile Locale locale;

  GuestSystem(Vm vm) { this.vm = vm; }

  Locale locale() { return locale == null ? vm.resources.locale() : locale; }
  /** One process runs one app, so the library's own default follows it (formatting, calendars). */
  void locale(Locale chosen) { Locale.setDefault(locale = chosen); }

  /** Prints to the host stream but cannot close it. */
  private static PrintStream stream(PrintStream target) {
    return new PrintStream(new OutputStream() {
      @Override public void write(int b) { target.write(b); }
      @Override public void write(byte[] b, int off, int len) { target.write(b, off, len); }
      @Override public void flush() { target.flush(); }
    }, true, StandardCharsets.UTF_8);
  }

  private synchronized Properties properties() {
    if (properties != null) return properties;
    Properties p = new Properties();
    String release = String.valueOf(vm.callField("Landroid/os/Build$VERSION;", "RELEASE", "Ljava/lang/String;"));
    String model = String.valueOf(vm.callField("Landroid/os/Build;", "MODEL", "Ljava/lang/String;"));
    String[] values = {
        "java.vm.name", "Dalvik", "java.vm.vendor", "The Android Project", "java.vm.version", "2.1.0",
        "java.vm.specification.name", "Dalvik Virtual Machine Specification", "java.vm.specification.vendor", "The Android Project",
        "java.vm.specification.version", "0.9", "java.specification.name", "Dalvik Core Library",
        "java.specification.vendor", "The Android Project", "java.specification.version", "0.9",
        "java.vendor", "The Android Project", "java.vendor.url", "http://www.android.com/", "java.version", "0",
        "java.class.version", "50.0", "java.class.path", ".", "java.home", "/apex/com.android.art", "java.ext.dirs", "",
        "java.library.path", "/system/lib64:/system_ext/lib64", "java.boot.class.path",
        // What a device names. Objenesis tells the OpenJDK library by its core-oj.jar.
        "/apex/com.android.art/javalib/core-oj.jar:/apex/com.android.art/javalib/core-libart.jar:/apex/com.android.art/javalib/okhttp.jar"
            + ":/apex/com.android.art/javalib/bouncycastle.jar:/apex/com.android.art/javalib/apache-xml.jar:/system/framework/framework.jar"
            + ":/system/framework/framework-graphics.jar:/system/framework/ext.jar:/system/framework/telephony-common.jar"
            + ":/system/framework/voip-common.jar:/system/framework/ims-common.jar",
        "java.runtime.name", "Android Runtime", "java.runtime.version", "0.9", "java.net.preferIPv6Addresses", "false",
        "file.separator", "/", "path.separator", ":", "line.separator", "\n", "file.encoding", "UTF-8",
        "os.name", "Linux", "os.version", "6.6.0-android", "os.arch", vm.natives.abi().equals("arm64-v8a") ? "aarch64" : "x86_64",
        "user.dir", "/", "user.home", "", "user.name", "", "user.language", vm.resources.locale().getLanguage(),
        "user.region", vm.resources.locale().getCountry(), "http.agent",
        "Dalvik/2.1.0 (Linux; U; Android " + release + "; " + model + ")"};
    for (int i = 0; i < values.length; i += 2) p.setProperty(values[i], values[i + 1]);
    // Dexmaker reads the app's folder out of an install path with a device's random parts, which this engine's has not.
    if (vm.instrumentation != null) p.setProperty("dexmaker.dexcache", vm.storage.tempDir());
    return properties = p;
  }

  String property(Object key) {
    String name = (String) Objects.requireNonNull(key, "key == null");
    if (name.isEmpty()) throw new IllegalArgumentException("key is empty");
    Properties p = properties();
    // The library's zone and the temporary folder can change after launch.
    if (name.equals("user.timezone") && !p.containsKey(name)) return TimeZone.getDefault().getID();
    if (name.equals("java.io.tmpdir") && !p.containsKey(name)) return vm.storage.tempDir();
    return p.getProperty(name);
  }

  void shutdown(int status) {
    List<Object> pending;
    synchronized (hooks) { pending = List.copyOf(hooks); hooks.clear(); }
    for (Object hook : pending) {
      try {
        vm.call(hook, "start", "()V");
        vm.call(hook, "join", "(J)V", 2000L);
      } catch (Vm.Thrown t) { System.err.println("[apksim] shutdown hook: " + t.getMessage()); }
    }
    exit.accept(status);
  }

  private Obj exec(Object[] args) throws IOException {
    if ("".equals(args[0])) throw new IllegalArgumentException("Empty command");
    List<?> line = args[0] instanceof Object[] parts ? Arrays.asList(parts) : List.of(((String) args[0]).trim().split("\\s+"));
    Map<String, String> env = null;
    if (args.length > 1 && args[1] != null) {
      env = new LinkedHashMap<>();
      for (Object entry : (Object[]) args[1]) {
        String pair = (String) Interpreter.identity(entry);
        int equal = pair.indexOf('=');
        if (equal > 0) env.put(pair.substring(0, equal), pair.substring(equal + 1));
      }
    }
    return GuestProgram.start(vm, line, env, args.length > 2 ? args[2] : null);
  }

  static void install(HostHooks.Table t) {
    t.on(SYSTEM, "getSecurityManager()Ljava/lang/SecurityManager;", (vm, self, a) -> null);
    t.on(SYSTEM, "setSecurityManager(Ljava/lang/SecurityManager;)V", (vm, self, a) -> {
      if (a[0] != null) throw new SecurityException("setSecurityManager");
      return null;
    });
    t.on(SYSTEM, "getenv(Ljava/lang/String;)Ljava/lang/String;", (vm, self, a) -> vm.system.variable((String) Objects.requireNonNull(a[0])));
    t.on(SYSTEM, "getenv()Ljava/util/Map;", (vm, self, a) -> Collections.unmodifiableMap(vm.system.variables()));
    t.on(SYSTEM, "getProperty(Ljava/lang/String;)Ljava/lang/String;", (vm, self, a) -> vm.system.property(a[0]));
    t.on(SYSTEM, "getProperty(Ljava/lang/String;Ljava/lang/String;)Ljava/lang/String;", (vm, self, a) -> {
      String value = vm.system.property(a[0]);
      return value == null ? a[1] : value;
    });
    t.on(SYSTEM, "getProperties()Ljava/util/Properties;", (vm, self, a) -> {
      Properties p = vm.system.properties();
      for (String live : List.of("user.timezone", "java.io.tmpdir")) if (!p.containsKey(live)) {
        p = (Properties) p.clone();
        p.setProperty(live, vm.system.property(live));
      }
      return p;
    });
    t.on(SYSTEM, "setProperties(Ljava/util/Properties;)V", (vm, self, a) -> {
      synchronized (vm.system) { vm.system.properties = a[0] == null ? null : (Properties) vm.bridge.toHost(a[0], Properties.class); }
      return null;
    });
    t.on(SYSTEM, "setProperty(Ljava/lang/String;Ljava/lang/String;)Ljava/lang/String;", (vm, self, a) -> {
      String old = vm.system.property(a[0]);
      vm.system.properties().setProperty((String) a[0], (String) Objects.requireNonNull(a[1]));
      return old;
    });
    t.on(SYSTEM, "clearProperty(Ljava/lang/String;)Ljava/lang/String;", (vm, self, a) -> {
      String old = vm.system.property(a[0]);
      vm.system.properties().remove(a[0]);
      return old;
    });
    t.on(SYSTEM, "lineSeparator()Ljava/lang/String;", (vm, self, a) -> "\n");
    t.on(SYSTEM, "load(Ljava/lang/String;)V", (vm, self, a) -> { vm.natives.loadApkEntry((String) a[0]); return null; });
    t.on(SYSTEM, "loadLibrary(Ljava/lang/String;)V", (vm, self, a) -> { vm.natives.load((String) a[0]); return null; });
    t.on(SYSTEM, "mapLibraryName(Ljava/lang/String;)Ljava/lang/String;",
        (vm, self, a) -> "lib" + Objects.requireNonNull((String) a[0]) + ".so");
    t.on(SYSTEM, "nanoTime()J", (vm, self, a) -> System.nanoTime());
    t.on(SYSTEM, "currentTimeMillis()J", (vm, self, a) -> vm.currentTimeMillis());
    t.on(SYSTEM, "identityHashCode(Ljava/lang/Object;)I", (vm, self, a) -> Header.hash(Interpreter.identity(a[0])));
    t.on(SYSTEM, "arraycopy(Ljava/lang/Object;ILjava/lang/Object;II)V", (vm, self, a) -> {
      Interpreter.arrayCopy(vm, a[0], (int) a[1], a[2], (int) a[3], (int) a[4]);
      return null;
    });
    t.on(SYSTEM, "exit(I)V", (vm, self, a) -> { vm.system.shutdown((int) a[0]); return null; });
    t.on(SYSTEM, "gc()V", (vm, self, a) -> { System.gc(); return null; });
    t.on(SYSTEM, "runFinalization()V", (vm, self, a) -> { System.gc(); return null; });
    t.on(SYSTEM, "console()Ljava/io/Console;", (vm, self, a) -> null);
    t.on(SYSTEM, "setOut(Ljava/io/PrintStream;)V", (vm, self, a) -> { vm.system.out = (PrintStream) vm.bridge.toHost(a[0], PrintStream.class); return null; });
    t.on(SYSTEM, "setErr(Ljava/io/PrintStream;)V", (vm, self, a) -> { vm.system.err = (PrintStream) vm.bridge.toHost(a[0], PrintStream.class); return null; });
    t.on(SYSTEM, "setIn(Ljava/io/InputStream;)V", (vm, self, a) -> { vm.system.in = (InputStream) vm.bridge.toHost(a[0], InputStream.class); return null; });

    t.on(RUNTIME, "getRuntime()Ljava/lang/Runtime;", (vm, self, a) -> vm.runtime);
    t.on(RUNTIME, "availableProcessors()I", (vm, self, a) -> Runtime.getRuntime().availableProcessors());
    t.on(RUNTIME, "freeMemory()J", (vm, self, a) -> Runtime.getRuntime().freeMemory());
    t.on(RUNTIME, "totalMemory()J", (vm, self, a) -> Runtime.getRuntime().totalMemory());
    t.on(RUNTIME, "maxMemory()J", (vm, self, a) -> Runtime.getRuntime().maxMemory());
    t.on(RUNTIME, "gc()V", (vm, self, a) -> { System.gc(); return null; });
    t.on(RUNTIME, "runFinalization()V", (vm, self, a) -> { System.gc(); return null; });
    t.on(RUNTIME, "exit(I)V", (vm, self, a) -> { vm.system.shutdown((int) a[0]); return null; });
    t.on(RUNTIME, "halt(I)V", (vm, self, a) -> { vm.system.exit.accept((int) a[0]); return null; });
    t.on(RUNTIME, "load(Ljava/lang/String;)V", (vm, self, a) -> { vm.natives.loadApkEntry((String) a[0]); return null; });
    t.on(RUNTIME, "loadLibrary(Ljava/lang/String;)V", (vm, self, a) -> { vm.natives.load((String) a[0]); return null; });
    t.on(RUNTIME, "addShutdownHook(Ljava/lang/Thread;)V", (vm, self, a) -> {
      synchronized (vm.system.hooks) {
        if (!vm.system.hooks.add(Objects.requireNonNull(a[0]))) throw new IllegalArgumentException("Hook previously registered");
      }
      return null;
    });
    t.on(RUNTIME, "removeShutdownHook(Ljava/lang/Thread;)Z", (vm, self, a) -> {
      synchronized (vm.system.hooks) { return vm.system.hooks.remove(Objects.requireNonNull(a[0])) ? 1 : 0; }
    });
    for (String args : new String[]{"Ljava/lang/String;", "[Ljava/lang/String;"})
      for (String more : new String[]{"", "[Ljava/lang/String;", "[Ljava/lang/String;Ljava/io/File;"})
        t.on(RUNTIME, "exec(" + args + more + ")Ljava/lang/Process;", (vm, self, a) -> vm.system.exec(a));
    GuestProgram.install(t);

    // The builder is plain data until start().
    t.on(BUILDER, "<init>([Ljava/lang/String;)V", (vm, self, a) -> {
      ((Obj) self).data = new Command(new ArrayList<>(Arrays.asList((Object[]) a[0]))); return null; });
    t.on(BUILDER, "<init>(Ljava/util/List;)V", (vm, self, a) -> {
      ((Obj) self).data = new Command((List<?>) vm.bridge.toHost(a[0], List.class)); return null; });
    t.on(BUILDER, "command()Ljava/util/List;", (vm, self, a) -> ((Command) ((Obj) self).data).line);
    t.on(BUILDER, "command([Ljava/lang/String;)Ljava/lang/ProcessBuilder;", (vm, self, a) -> {
      ((Command) ((Obj) self).data).line = new ArrayList<>(Arrays.asList((Object[]) a[0])); return self; });
    t.on(BUILDER, "command(Ljava/util/List;)Ljava/lang/ProcessBuilder;", (vm, self, a) -> {
      ((Command) ((Obj) self).data).line = (List<?>) vm.bridge.toHost(a[0], List.class); return self; });
    t.on(BUILDER, "environment()Ljava/util/Map;", (vm, self, a) -> {
      Command command = (Command) ((Obj) self).data;
      if (command.environment == null) command.environment = vm.system.variables();
      return command.environment;
    });
    t.on(BUILDER, "directory()Ljava/io/File;", (vm, self, a) -> ((Command) ((Obj) self).data).directory);
    t.on(BUILDER, "directory(Ljava/io/File;)Ljava/lang/ProcessBuilder;", (vm, self, a) -> {
      ((Command) ((Obj) self).data).directory = a[0]; return self; });
    t.on(BUILDER, "redirectErrorStream(Z)Ljava/lang/ProcessBuilder;", (vm, self, a) -> {
      ((Command) ((Obj) self).data).merged = (int) a[0]; return self; });
    t.on(BUILDER, "redirectErrorStream()Z", (vm, self, a) -> ((Command) ((Obj) self).data).merged);
    t.on(BUILDER, "start()Ljava/lang/Process;", (vm, self, a) -> {
      Command command = (Command) ((Obj) self).data;
      return GuestProgram.start(vm, command.line, command.environment, command.directory);
    });
  }

  private static final class Command implements Bridge.Internal {
    List<?> line;
    Map<String, String> environment; // inherit at start until the app asks for its own copy
    Object directory;
    int merged;
    Command(List<?> line) { this.line = line; }
  }
}

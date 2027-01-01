package dev.apksim.art;

import java.io.*;
import java.nio.file.*;
import java.util.Arrays;
import java.util.Objects;
import java.util.zip.*;

/** Loaded by scripts/art-jni-check.py. APK startup and the library request run as guest DEX. */
public final class NativeTest {
  private static final String GAPS = "Ldev/apksim/gapsfixture/Main$Native;";

  private static Vm fixture(Path original, Path lib, String entry, boolean enabled) throws Exception {
    Path apk = Files.createTempFile(lib.getParent(), "native test ", ".apk");
    try (ZipFile source = new ZipFile(original.toFile());
         ZipOutputStream zip = new ZipOutputStream(Files.newOutputStream(apk))) {
      for (var item : source.stream().filter(it -> it.getName().matches("AndroidManifest.xml|classes[0-9]*\\.dex")).toList()) {
        zip.putNextEntry(new ZipEntry(item.getName()));
        try (var in = source.getInputStream(item)) { in.transferTo(zip); }
      }
      // A host build can ship alongside Android libraries. Only explicit host selection may use it.
      if (entry.startsWith("assets/")) {
        zip.putNextEntry(new ZipEntry("lib/arm64-v8a/libother.so"));
        zip.write(0);
      }
      zip.putNextEntry(new ZipEntry(entry));
      Files.copy(lib, zip);
    }
    Apk data = Apk.read(apk);
    Vm vm = new Vm(data.files(), data.manifest().packageName());
    if (entry.startsWith("assets/")) {
      var automatic = new GuestNatives(vm);
      automatic.enable(apk, GuestNatives.Mode.ARM64);
      expect(true, automatic.translates());
    }
    if (enabled) vm.natives.enable(apk, GuestNatives.Mode.ALLOW_HOST);
    return vm;
  }

  private static void expect(Object expected, Object actual) {
    if (!Objects.equals(expected, actual)) throw new AssertionError("expected " + expected + ", got " + actual);
  }

  private static void fails(Class<?> type, Runnable test) {
    try {
      test.run();
      throw new AssertionError("expected " + type);
    } catch (Vm.Thrown e) {
      if (!type.isInstance(e.value)) throw e;
    }
  }

  private static PrintStream console(RuntimeException end) {
    return new PrintStream(OutputStream.nullOutputStream()) {
      @Override public void println(String line) { throw end; }
    };
  }

  /** The engine's own failure, in a call that native code makes, is no exception for the app to catch. */
  private static void unanswered(Vm vm, String name, String descriptor) {
    var gap = new UnsupportedOperationException("no console");
    vm.system.err = console(gap);
    try {
      vm.callStatic(GAPS, name, descriptor);
      throw new AssertionError("answered without a console");
    } catch (UnsupportedOperationException e) { expect(gap, e); }
  }

  /** What JNI_OnLoad leaves is the app's, whoever made it: the platform in a call (as Uri does), or the library. */
  private static void onLoad(Path gaps, Path lib, String entry) throws Exception {
    unanswered(fixture(gaps, lib, entry, true), "missing", "()I");
    for (RuntimeException end : new RuntimeException[]{new UnsupportedOperationException(), new IllegalStateException()}) {
      Vm vm = fixture(gaps, lib, entry, true);
      vm.system.err = console(new Vm.Thrown(end));
      fails(UnsupportedOperationException.class, () -> vm.natives.load("gapsfixture"));
    }
  }

  private static void calls(Vm vm) {
    // DEX <clinit> calls System.loadLibrary. JNI_OnLoad registers one method by name and signature.
    expect(42, vm.callStatic(GAPS, "missing", "()I"));
    expect(1, vm.callStatic(GAPS, "syscall", "()I"));
    vm.natives.load("gapsfixture");
    expect(2, vm.callStatic(GAPS, "syscall", "()I"));
    Object holder = vm.slot("Ldev/apksim/gapsfixture/PeerHolder;", "INSTANCE",
        "Ldev/apksim/gapsfixture/PeerHolder;", null).get();
    Object sink = vm.construct("Ldev/apksim/gapsfixture/PeerSink;");
    expect(1, vm.call(holder, "call", "(Ldev/apksim/gapsfixture/PeerCallback;)I", sink));
    expect("from peer", vm.slot("Ldev/apksim/gapsfixture/PeerSink;", "last", "Ljava/lang/String;", null).get());
    expect(1, vm.callStatic("Ldev/apksim/gapsfixture/PeerHolder;", "probe", "()I"));
    expect("from probe", vm.slot("Ldev/apksim/gapsfixture/PeerSink;", "last", "Ljava/lang/String;", null).get());
    fails(IllegalArgumentException.class, () -> vm.callStatic(GAPS, "lookup", "()V"));
    fails(UnsatisfiedLinkError.class, () -> vm.callStatic(GAPS, "abort", "()V"));
    // An exception is the app's where native code made it, whatever its type is.
    fails(InternalError.class, () -> vm.callStatic(GAPS, "crash", "()V"));
    // Also one that a call back into the app ended with, if a platform method threw it as Android's does (GuestUri).
    PrintStream err = vm.system.err;
    vm.system.err = console(new Vm.Thrown(new UnsupportedOperationException()));
    fails(UnsupportedOperationException.class, () -> vm.callStatic(GAPS, "crash", "()V"));
    unanswered(vm, "crash", "()V");
    vm.system.err = err;
    fails(UnsatisfiedLinkError.class, () -> vm.natives.load("../gapsfixture"));
    fails(UnsatisfiedLinkError.class, () -> vm.natives.load("java")); // never java.library.path
  }

  private static void original(Path apk, Path scratch) throws Exception {
    // Explicitly requested local ComposeApp build only. Check each shared object against the
    // repository fixture before loading the unmodified APK's Android libraries.
    String abi = GuestNatives.hostEntry("x").contains("-arm64/") ? "arm64-v8a" : "x86_64";
    boolean results = true;
    try (ZipFile zip = new ZipFile(apk.toFile())) {
      for (String name : new String[]{"fdfixture", "aconfigfixture", "depjavareg", "depjavareguser",
          "onloaddepnear", "onloaddepdeep", "onloaddepmid", "onloaddeproot", "onloaddepown",
          "onloadresulterr", "onloadresultversion", "onloadparent", "onloadchild", "onloadgrand"}) {
        String lib = "lib" + name + ".so";
        Path checkedIn = Path.of("testapks/composeapp/app/src/main/jniLibs", abi, lib);
        ZipEntry entry = zip.getEntry("lib/" + abi + "/" + lib);
        if (entry == null && name.startsWith("onloadresult")) { results = false; continue; }
        if (entry == null || zip.getEntry(GuestNatives.hostEntry(name)) != null) throw new AssertionError(lib);
        try (InputStream in = zip.getInputStream(entry)) {
          if (!Arrays.equals(in.readAllBytes(), Files.readAllBytes(checkedIn))) throw new AssertionError(lib);
        }
      }
    }
    Apk data = Apk.read(apk);
    Vm vm = new Vm(data.files(), data.manifest().packageName());
    vm.natives.enable(apk, GuestNatives.Mode.ALLOW_HOST);
    expect(false, vm.natives.translates());
    String configType = "Ldev/apksim/composeapp/AconfigFixture;";
    Object config = vm.slot(configType, "INSTANCE", configType, null).get();
    for (String name : new String[]{"checkRoundTrip", "checkDiff", "checkMatchAndIsBetterThan"})
      expect("ok", vm.call(config, name, "()Ljava/lang/String;"));
    Vm.Obj manager = vm.allocate("Landroid/content/res/AssetManager;");
    for (int dpi : new int[]{320, 480}) {
      Configs.of(vm).shared().fields.put("densityDpi", dpi);
      for (int worker : new int[]{0, 1}) {
        int[] snapshot = (int[]) vm.call(config, "snapshotFromAssetManager",
            "(Landroid/content/res/AssetManager;Z)[I", manager, worker);
        expect(dpi, snapshot[6]);
      }
    }
    Object file = vm.construct("Ldev/apksim/composeapp/FdFixture;");
    Path path = Files.writeString(scratch.resolve("test file"), "reading");
    int fd = (int) vm.call(file, "open", "(Ljava/lang/String;)I", path.toAbsolutePath().toString());
    if (fd < 0) throw new AssertionError("open: " + fd);
    try {
      expect(Files.getAttribute(path, "unix:ino"), vm.call(file, "inode", "(I)J", fd));
      expect("reading", new String((byte[]) vm.call(file, "read", "(II)[B", fd, 7)));
      expect(1, vm.call(file, "write", "(I[B)I", fd, new byte[]{33}));
    } finally {
      expect(0, vm.call(file, "close", "(I)I", fd));
    }
    expect("reading!", Files.readString(path));
    String type = "Ldev/apksim/composeapp/DepJavaFixture;";
    Object dep = vm.construct(type);
    vm.call(dep, "loadReg", "()V");
    expect(200, vm.callStatic(type, "registeredOverride", "()I"));
    vm.call(dep, "loadRegUser", "()V");
    expect(201, vm.callStatic(type, "regUserValue", "()I"));
    expect(200, vm.callStatic(type, "registeredOverride", "()I"));
    callbacks(vm, results);
    System.out.println("Unmodified ComposeApp APK Android ELF checks passed (" + abi + ")");
  }

  static void callbacks(Vm vm, boolean results) {
    // Every load enters unmodified Kotlin from JNI_OnLoad. A root with no function of its
    // own resolves the first one breadth first in its dependency group.
    Object deps = vm.construct("Ldev/apksim/composeapp/OnLoadDepsFixture;");
    for (String pair : new String[]{"root:near", "mid:deep", "own:own", "near:near", "deep:deep"}) {
      String[] names = pair.split(":");
      Object recorded = vm.call(deps, "load", "(Ljava/lang/String;)Ljava/util/List;", names[0]);
      expect(1, vm.call(recorded, "size", "()I"));
      expect(names[1], vm.call(recorded, "get", "(I)Ljava/lang/Object;", 0));
      Object again = vm.call(deps, "load", "(Ljava/lang/String;)Ljava/util/List;", names[0]);
      expect(0, vm.call(again, "size", "()I"));
    }
    // Older builds predate these optional failure cases.
    if (results) {
      String resultType = "Ldev/apksim/composeapp/OnLoadResultFixture;";
      var count = vm.slot(resultType, "runs", "I", null);
      for (int i = 0; i < 10; i++) {
        fails(UnsatisfiedLinkError.class, () -> vm.natives.load("onloadresulterr"));
        fails(UnsatisfiedLinkError.class, () -> vm.natives.load("onloadresultversion"));
        expect(2, count.get());
      }
    }
    String type = "Ldev/apksim/composeapp/OnLoadFixture;";
    vm.call(vm.construct(type), "loadParentThenChild", "()V");
    var probe = vm.slot(type, "probeInitialized", "Z", null);
    expect(0, probe.get());
    expect(42, vm.callStatic(type, "childValue", "()I"));
    expect(43, vm.callStatic(type, "parentValue", "()I"));
    // The native method finds LateMiddle, calls the app's ordinary betweenLookups method
    // and registers LateLeaf.value while its superclass initializer is still running.
    var hook = vm.slot(type, "onBetweenLookups", "Ljava/lang/Runnable;", null);
    int[] counter = {0};
    Vm.Obj task = vm.allocate("Ljava/lang/Runnable;");
    task.data = new Dynamic.Target() {
      public boolean matches(String key) { return key.equals("run()V"); }
      public Object call(Vm guest, String key, Object[] words) { counter[0]++; return null; }
    };
    hook.set(task);
    Object leaf = vm.construct("Ldev/apksim/composeapp/LateLeaf;");
    expect(1, counter[0]);
    for (int i = 2; i <= 128; i++) {
      vm.callStatic(type, "registerLate", "()V");
      expect(i, counter[0]);
      expect(77, vm.call(leaf, "value", "()I"));
    }
  }

  private static Vm extraDexFixture(Path scratch, Path base, Path extraDex, Path lib, String entry) throws Exception {
    Path apk = Files.createTempFile(scratch, "native init ", ".apk");
    try (ZipFile source = new ZipFile(base.toFile());
         ZipOutputStream zip = new ZipOutputStream(Files.newOutputStream(apk))) {
      for (var item : source.stream().filter(it -> it.getName().matches("AndroidManifest.xml|classes[0-9]*\\.dex")).toList()) {
        zip.putNextEntry(new ZipEntry(item.getName()));
        try (var in = source.getInputStream(item)) { in.transferTo(zip); }
      }
      zip.putNextEntry(new ZipEntry("classes2.dex"));
      Files.copy(extraDex, zip);
      zip.putNextEntry(new ZipEntry(entry));
      Files.copy(lib, zip);
    }
    Apk data = Apk.read(apk);
    Vm vm = new Vm(data.files(), data.manifest().packageName());
    vm.natives.enable(apk, GuestNatives.Mode.ALLOW_HOST);
    return vm;
  }

  private static void nativeInitializers(Path gaps, Path lib, String host) throws Exception {
    Path scratch = lib.getParent();
    Path noCode = Path.of("testapks/translator-fixture/no-code.dex");
    // Unbound native <clinit>, interface <clinit> and native <init> throw UnsatisfiedLinkError from HotSpot
    // (not NoSuchMethodException from GuestNatives.target).
    Vm unbound = extraDexFixture(scratch, gaps, noCode, lib, host);
    try {
      unbound.slot("Lfixture/Checks$NativeInit;", "held", "Ljava/lang/Object;", null).get();
      throw new AssertionError("expected UnsatisfiedLinkError");
    } catch (Vm.Thrown e) {
      if (!(e.value instanceof UnsatisfiedLinkError ule) || String.valueOf(ule.getMessage()).contains("NoSuchMethodException"))
        throw new AssertionError("unexpected unbound native <clinit> error: " + e.value);
    }
    expect("", extraDexFixture(scratch, gaps, noCode, lib, host).callStatic("Lfixture/Checks;", "run", "()Ljava/lang/String;"));

    if (!System.getProperty("os.name").equals("Linux")) return;
    Path bridge = Path.of(GuestNatives.class.getProtectionDomain().getCodeSource().getLocation().toURI()).resolveSibling("art-elf.so");
    if (!Files.isRegularFile(bridge)) return;

    String abi = host.contains("-arm64/") ? "arm64-v8a" : "x86_64";
    Path nativeInit = Path.of("testapks/composeapp/app/src/androidTest/assets/native-init.dex");

    // 1. Registered <clinit> (class + interface) and exported <clinit> + <init> via art-elf.so.
    Vm vm = extraDexFixture(scratch, gaps, nativeInit, lib, "lib/" + abi + "/libinitfixture.so");
    var log = new ByteArrayOutputStream();
    vm.system.err = new PrintStream(log, true);
    expect("0 0 null 0", vm.callStatic("Lfixture/NativeInit;", "run", "()Ljava/lang/String;"));
    expect(java.util.List.of(
        "gapsfixture: registered <clinit>",
        "gapsfixture: exported <clinit>",
        "gapsfixture: face <clinit>",
        "gapsfixture: exported <init>"),
        log.toString().lines().toList());

    // 2. Overloaded exported <clinit> (__), overloaded exported <init> (__I), interface <clinit> via
    // RegisterNatives, exception from native <init>, late RegisterNatives for <init>, and engine failure propagation.
    Vm checks = extraDexFixture(scratch, gaps, noCode, lib, "lib/" + abi + "/libgapsfixture.so");
    var checksLog = new ByteArrayOutputStream();
    checks.system.err = new PrintStream(checksLog, true);
    checks.natives.load("gapsfixture");
    checks.slot("Lfixture/Checks$NativeInit;", "held", "Ljava/lang/Object;", null).get();
    checks.slot("Lfixture/Checks$NativeFace;", "HELD", "Ljava/lang/Object;", null).get();
    checks.construct("Lfixture/Checks$NativeNew;", "(I)V", 3);
    fails(IllegalArgumentException.class, () -> checks.construct("Lfixture/Checks$NativeNew;", "(I)V", -1));
    expect(1, checks.callStatic(GAPS, "missing", "()I"));
    checks.construct("Lfixture/Checks$NativeNew;", "(I)V", 9);
    expect(java.util.List.of(
        "gapsfixture: overloaded <clinit>",
        "gapsfixture: checks face <clinit>",
        "gapsfixture: overloaded <init>",
        "gapsfixture: registered <init>"),
        checksLog.toString().lines().toList());
    var gap = new UnsupportedOperationException("no console in native <init>");
    checks.system.err = console(gap);
    try {
      checks.construct("Lfixture/Checks$NativeNew;", "(I)V", 9);
      throw new AssertionError("expected engine failure");
    } catch (UnsupportedOperationException e) { expect(gap, e); }

    // 3. Real checked-in Android libinitfixture.so loads and binds both exports and JNI_OnLoad RegisterNatives
    // (its bodies access guest fields without null-checking jfieldID, which host JNI does not support).
    Path checkedIn = Path.of("testapks/composeapp/app/src/main/jniLibs", abi, "libinitfixture.so");
    if (Files.isRegularFile(checkedIn)) {
      Vm real = extraDexFixture(scratch, gaps, nativeInit, checkedIn, "lib/" + abi + "/libinitfixture.so");
      real.natives.load("initfixture");
    }
  }

  public static void main(String[] args) throws Exception {
    Path lib = Path.of(args[0]), gaps = Path.of("testapks/gaps-fixture/gaps-fixture.apk");
    String host = GuestNatives.hostEntry("gapsfixture");
    Vm disabled = fixture(gaps, lib, host, false);
    fails(UnsatisfiedLinkError.class, () -> disabled.callStatic(GAPS, "missing", "()I"));
    onLoad(gaps, lib, host);
    // The native counter starts from zero in each VM even while both are alive.
    Vm first = fixture(gaps, lib, host, true);
    calls(first);
    calls(fixture(gaps, lib, host, true));
    for (int i = 3; i <= 1024; i++) expect(i, first.callStatic(GAPS, "syscall", "()I"));
    if (System.getProperty("os.name").equals("Linux")) {
      String abi = host.contains("-arm64/") ? "arm64-v8a" : "x86_64";
      String elf = "lib/" + abi + "/libgapsfixture.so";
      calls(fixture(gaps, lib, elf, true));
      onLoad(gaps, lib, elf);
    }
    nativeInitializers(gaps, lib, host);
    Path app = Path.of("testapks/composeapp/app/build/outputs/apk/debug/app-debug.apk");
    if (args.length > 1) original(app, lib.getParent());
    if (Files.exists(app)) {
      Vm vm = fixture(app, lib, GuestNatives.hostEntry("fdfixture"), true);
      Object fd = vm.construct("Ldev/apksim/composeapp/FdFixture;");
      expect(6, vm.call(fd, "open", "(Ljava/lang/String;)I", "native"));
      Object other = vm.construct("Ldev/apksim/composeapp/FdFixture;");
      expect(-1L, vm.call(other, "inode", "(I)J", 3));
      expect(3L << 32 | 7, vm.call(fd, "inode", "(I)J", 3));
      byte[] result = (byte[]) vm.call(fd, "read", "(II)[B", 9, 4);
      expect(4, result.length);
      expect(9, (int) result[0]);
      expect(0, vm.call(fd, "close", "(I)I", 3));
    }
    System.out.println("ART JNI checks passed");
  }
}

package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import java.nio.file.Path;
import java.util.List;
import java.util.Map;
import java.util.Objects;

/** Unit tests for --skip-library, GuestLog, GuestFiles symlinks/fifos, GuestMemory/SharedMemory, and API 37 service parity. */
public final class NativeParityTest {
  private static final String S = "Ljava/lang/String;";

  private static void expect(Object want, Object got) {
    if (!Objects.equals(want, got)) throw new AssertionError("expected " + want + ", got " + got);
  }

  private static void check(boolean ok, String why) {
    if (!ok) throw new AssertionError(why);
  }

  // Automatic ARM64 selection must never turn into a host JNI grant on a fresh guest or a child.
  private static void nativeOptions() throws Exception {
    String app = "testapks/arm64-fixture/arm64-fixture.apk";
    for (boolean instrument : new boolean[]{false, true}) {
      for (String option : List.of("", "--no-native", "--translate-arm64", "--allow-native")) {
        var args = new java.util.ArrayList<String>(List.of("--headless", "--processes", "declared"));
        if (instrument) args.addAll(List.of("--instrument", "testapks/manifest-fixture/manifest-fixture-test.apk"));
        if (!option.isEmpty()) args.add(option);
        args.add(app);
        Main main = new Main();
        main.parse(args.toArray(String[]::new));
        var mode = main.chooseNative();
        expect(switch (option) {
          case "--allow-native" -> GuestNatives.Mode.ALLOW_HOST;
          case "--no-native" -> GuestNatives.Mode.OFF;
          case "--translate-arm64" -> GuestNatives.Mode.INTERPRET;
          default -> HostArm.possible() && Boolean.getBoolean("apksim.sandbox")
              ? GuestNatives.Mode.ARM64 : GuestNatives.Mode.INTERPRET;
        }, mode);
        var flags = main.childBaseFlags();
        for (String flag : List.of("--allow-native", "--no-native", "--translate-arm64"))
          expect(option.equals(flag), flags.contains(flag));
        flags.add(app);
        Main child = new Main();
        child.parse(flags.toArray(String[]::new));
        expect(mode, child.chooseNative());
      }
    }
  }

  private static void skipLibrary(Vm vm) {
    vm.natives.skipLibraries(List.of("foo", "libbar.so", "alpha,libbeta"));
    check(vm.natives.skipped("foo"), "bare name");
    check(vm.natives.skipped("libfoo.so"), "so name");
    check(vm.natives.skipped("/data/app/x/lib/arm64/libfoo.so"), "full path");
    check(vm.natives.skipped("bar"), "bar bare");
    check(vm.natives.skipped("libbar.so"), "bar so");
    check(vm.natives.skipped("libalpha.so"), "comma first");
    check(vm.natives.skipped("libbeta.so"), "comma second");
    check(!vm.natives.skipped("libother.so"), "non-skipped");
    try {
      vm.natives.load("foo");
      throw new AssertionError("expected UnsatisfiedLinkError for skipped library");
    } catch (Vm.Thrown t) {
      check(t.value instanceof UnsatisfiedLinkError, "wrong exception: " + t.value);
      String msg = ((Throwable) t.value).getMessage();
      check(msg != null && msg.contains("libfoo.so") && msg.contains("--skip-library"), "unexpected message: " + msg);
    }
    vm.natives.skipLibraries(List.of());
    check(!vm.natives.skipped("libfoo.so"), "cleared");
  }

  private static void guestLog(Vm vm) throws java.io.IOException {
    GuestLog log = GuestLog.of(vm);
    log.clear();
    log.add('I', "TagA", "hello\nworld", 42);
    log.add('E', "TagB", "boom", 43);
    String brief = log.shell(List.of("-d", "-v", "tag", "-s", "TagA:I"));
    check(brief.contains("I/TagA: hello") && brief.contains("I/TagA: world"), "multiline tag output: " + brief);
    check(!brief.contains("TagB"), "filter excluded TagB: " + brief);
    String raw = log.shell(List.of("-d", "-v", "raw", "-t", "1"));
    expect("boom\n", raw);
    log.shell(List.of("-c"));
    expect("", log.shell(List.of("-d", "-v", "raw")));
  }

  private static void osFilesAndMemory(Vm vm) {
    String base = "/data/user/0/" + vm.framework.context.pkg + "/cache";
    vm.storage.directory(base);
    String target = base + "/real.txt";
    vm.storage.create(target, false);
    expect(0, vm.storage.symlink(target, base + "/sym"));
    expect(target, vm.storage.readlink(base + "/sym"));
    expect(-17, vm.storage.symlink(target, base + "/sym")); // EEXIST
    expect(0, vm.storage.symlink("selfloop", base + "/selfloop"));
    expect(40, vm.storage.resolvePath(base + "/selfloop", true).errno()); // ELOOP
    expect(20, vm.storage.resolvePath(target + "/child", true).errno()); // ENOTDIR
    expect(36, vm.storage.resolvePath(base + "/" + "a".repeat(260), true).errno()); // ENAMETOOLONG
    expect(0, vm.storage.mkfifo(base + "/pipe", 0600));
    expect(0010000, vm.storage.info(base + "/pipe").kind());
    check(vm.storage.info("/proc/self/stat") != null, "/proc/self/stat present");
    check(vm.storage.info("/proc/self/fd") != null && vm.storage.info("/proc/self/fd").folder(), "/proc/self/fd is dir");
    check(vm.storage.info("/sys/devices/system/cpu/online") != null, "cpu online present");

    // GuestMemory anonymous mapping + Unsafe read/write + SharedMemory seals.
    long addr = (long) vm.callStatic("Landroid/system/Os;", "mmap", "(JJIILjava/io/FileDescriptor;J)J",
        0L, 4096L, 3, 2 | 32, null, 0L);
    check(addr > 0 && addr % 4096 == 0, "aligned addr: " + addr);
    GuestMemory gm = GuestMemory.of(vm);
    gm.putByte(addr, (byte) 0x5a);
    expect((byte) 0x5a, gm.getByte(addr));
    byte[] vec = new byte[1];
    vm.callStatic("Landroid/system/Os;", "mincore", "(JJ[B)V", addr, 4096L, vec);
    expect((byte) 1, vec[0]);
    vm.callStatic("Landroid/system/Os;", "munmap", "(JJ)V", addr, 4096L);

    Obj shm = (Obj) vm.callStatic("Landroid/os/SharedMemory;", "create", "(" + S + "I)Landroid/os/SharedMemory;", "t", 4096);
    Obj dup = (Obj) vm.call(shm, "getFdDup", "()Landroid/os/ParcelFileDescriptor;");
    Obj fd = (Obj) vm.call(dup, "getFileDescriptor", "()Ljava/io/FileDescriptor;");
    expect(0x06, vm.callStatic("Landroid/system/Os;", "fcntlInt", "(Ljava/io/FileDescriptor;II)I", fd, 1034, 0));
    expect(1, vm.call(shm, "setProtect", "(I)Z", 1));
    expect(0x16, vm.callStatic("Landroid/system/Os;", "fcntlInt", "(Ljava/io/FileDescriptor;II)I", fd, 1034, 0));
    Obj fromFd = (Obj) vm.callStatic("Landroid/os/SharedMemory;", "fromFileDescriptor", "(Landroid/os/ParcelFileDescriptor;)Landroid/os/SharedMemory;", dup);
    expect(4096, vm.call(fromFd, "getSize", "()I"));
    vm.call(fromFd, "close", "()V");
    vm.call(shm, "close", "()V");
  }

  private static void probeServices(Vm vm) {
    Object ctx = vm.framework.app;
    Obj pm = (Obj) vm.call(ctx, "getPackageManager", "()Landroid/content/pm/PackageManager;");
    for (String f : List.of("android.software.device_admin", "android.software.picture_in_picture", "android.software.print")) {
      expect(1, vm.call(pm, "hasSystemFeature", "(" + S + ")Z", f));
    }
    check(vm.call(ctx, "getSystemService", "(" + S + ")Ljava/lang/Object;", "app_function") != null, "app_function service");

    Obj nm = (Obj) vm.call(ctx, "getSystemService", "(" + S + ")Ljava/lang/Object;", "notification");
    expect(1, vm.call(nm, "areBubblesEnabled", "()Z"));
    try {
      vm.call(nm, "shouldHideSilentStatusBarIcons", "()Z");
      throw new AssertionError("expected SecurityException for shouldHideSilentStatusBarIcons");
    } catch (Vm.Thrown t) {
      check(vm.isInstance(t.value, "Ljava/lang/SecurityException;"), "expected SecurityException");
    }

    Obj sm = (Obj) vm.call(ctx, "getSystemService", "(" + S + ")Ljava/lang/Object;", "storage");
    expect(1, vm.call(sm, "isCheckpointSupported", "()Z"));
    try {
      vm.call(sm, "getStorageVolumesIncludingSharedProfiles", "()Ljava/util/List;");
      throw new AssertionError("expected SecurityException for getStorageVolumesIncludingSharedProfiles");
    } catch (Vm.Thrown t) {
      check(vm.isInstance(t.value, "Ljava/lang/SecurityException;"), "expected SecurityException");
    }

    Obj dm = (Obj) vm.call(ctx, "getSystemService", "(" + S + ")Ljava/lang/Object;", "display");
    check(vm.call(dm, "getDisplayTopology", "()Landroid/hardware/display/DisplayTopology;") != null, "DisplayTopology");
    Obj wm = (Obj) vm.call(ctx, "getSystemService", "(" + S + ")Ljava/lang/Object;", "window");
    expect(1, vm.call(wm, "isCrossWindowBlurEnabled", "()Z"));

    Obj audio = (Obj) vm.call(ctx, "getSystemService", "(" + S + ")Ljava/lang/Object;", "audio");
    expect(1, vm.call(audio, "isBluetoothScoAvailableOffCall", "()Z"));
    check(!Beans.list(vm, vm.call(audio, "getMicrophones", "()Ljava/util/List;")).isEmpty(), "microphones non-empty");

    Obj loc = (Obj) vm.call(ctx, "getSystemService", "(" + S + ")Ljava/lang/Object;", "location");
    check(vm.call(loc, "getGnssHardwareModelName", "()" + S) != null, "GNSS model");
    check((int) vm.call(loc, "getGnssYearOfHardware", "()I") > 0, "GNSS year");
    Obj gpsProps = (Obj) vm.call(loc, "getProviderProperties", "(" + S + ")Landroid/location/provider/ProviderProperties;", "gps");
    expect(0, vm.call(gpsProps, "hasNetworkRequirement", "()Z"));
    Obj netProps = (Obj) vm.call(loc, "getProviderProperties", "(" + S + ")Landroid/location/provider/ProviderProperties;", "network");
    expect(1, vm.call(netProps, "hasNetworkRequirement", "()Z"));
    expect(0, vm.call(netProps, "hasBearingSupport", "()Z"));
    expect(0, vm.call(netProps, "hasSpeedSupport", "()Z"));
    expect(1, vm.call(netProps, "hasAltitudeSupport", "()Z"));

    Obj am = (Obj) vm.call(ctx, "getSystemService", "(" + S + ")Ljava/lang/Object;", "activity");
    expect(1, vm.call(am, "isLowMemoryKillReportSupported", "()Z"));
    Obj cfg = (Obj) vm.call(am, "getDeviceConfigurationInfo", "()Landroid/content/pm/ConfigurationInfo;");
    check((int) Beans.value(cfg, "reqInputFeatures", "I") > 0, "reqInputFeatures > 0");

    expect(1, vm.callStatic("Landroid/os/UserManager;", "supportsMultipleUsers", "()Z"));
    check(!Beans.list(vm, vm.callStatic("Landroid/os/Build;", "getFingerprintedPartitions", "()Ljava/util/List;")).isEmpty(), "partitions");
    check((int) vm.callStatic("Landroid/os/Debug;", "getBinderProxyObjectCount", "()I") > 0, "binder proxies");

    Obj wifi = (Obj) vm.call(ctx, "getSystemService", "(" + S + ")Ljava/lang/Object;", "wifi");
    expect(1, vm.call(wifi, "isP2pSupported", "()Z"));
    Obj p2p = (Obj) vm.call(ctx, "getSystemService", "(" + S + ")Ljava/lang/Object;", "wifip2p");
    expect(1, vm.call(p2p, "isChannelConstrainedDiscoverySupported", "()Z"));
  }

  public static void main(String[] args) throws Exception {
    nativeOptions();
    var apk = Apk.read(Path.of("testapks/manifest-fixture/manifest-fixture.apk"));
    Vm vm = new Vm(apk.files(), apk.manifest().packageName());
    vm.networkAllowed = vm.network = false;
    vm.framework.manifest = apk.manifest();
    vm.framework.launch("Landroid/app/Activity;");
    try (Database db = vm.framework.database; GuestThreads threads = vm.threads) {
      skipLibrary(vm);
      guestLog(vm);
      osFilesAndMemory(vm);
      probeServices(vm);
    }
    System.out.println("NativeParityTest: passed");
  }
}

package dev.apksim;

import java.io.File;
import java.nio.file.Files;
import java.nio.file.Path;

/**
 * External storage at a device's path: the app is told /storage/emulated/0 (Environment, the app's external folders),
 * and native/devicepaths.c, in front of libc in an instance's JVM (the launcher's DYLD_INSERT_LIBRARIES or LD_PRELOAD),
 * sends every file call on that path, or /sdcard, to the data slot's sdcard folder on the host. Before, the app was
 * told that host folder (/Users/NAME/.apksim/cache/data/PKG/crawl-0.device/sdcard), and showed it: a "data folder"
 * setting differed between instances and named the host's user.
 *
 * <p>Only when the library is in the process and a marker written to the slot's folder is found at the mapped path:
 * otherwise (an older launcher, another way of starting the JVM, {@code APKSIM_DEVICE_PATHS=0}, which launches cold,
 * {@code -Dapksim.devicePaths=false}) the app is told the host folder, as before, with a line on stderr unless it was
 * asked for. apksim's own code (adb sync, a tab's file pushes, seeds) keeps using host paths.
 */
public final class DevicePaths {
  /** What the app sees as its external storage. */
  public static final String ROOT = "/storage/emulated/0";

  private DevicePaths() {}

  private static native boolean nativePreloaded();

  private static native boolean nativeMap(String folder, String skeleton);

  private static native void nativeProcess(String folder, String name, int uid, boolean starts, long startMs, long memTotal, long memAvailable, long memFree, int cpus);

  private static native int nativeThreadId();

  private static native void nativeFolders(String data, String made, String tmp, String[] apks);

  /** The process as the library knows it, or null. */
  private static volatile String process;
  private static int processUid;

  /**
   * Names the app's process to the library, before the app's first code runs (its Application's static initializer): from
   * then on an app that reads {@code /proc/self/stat}, {@code status} and the like is told of itself, whatever it opens them with (devicepaths.c).
   * A Mac has no /proc, and in the Linux image it is the JVM's. Without the library (APKSIM_DEVICE_PATHS=0) they are the
   * host's, as before, but for {@code cmdline} ({@link SysFiles}).
   */
  static void processStarts(String name) {
    process(name, true);
  }

  /**
   * Before the first code of the app's runs (Robolectric attaches the system's Application, just after it made this
   * test's or instance's folder): what the app opens from its static initializer on is in there or in java.io.tmpdir.
   */
  static void foldersAreMade() {
    if (servesProc()) folders(null, java.util.List.of());
  }

  /** The Application is about to be attached: puts right what its manifest did not say at the start, and names its folders. */
  static void processIs(String name, android.content.pm.ApplicationInfo app) {
    if (!name.equals(process) || android.os.Process.myUid() != processUid) process(name, false);
    if (!servesProc()) return;
    java.util.ArrayList<String> apks = new java.util.ArrayList<>();
    if (app.sourceDir != null) apks.add(app.sourceDir);
    if (app.splitSourceDirs != null) apks.addAll(java.util.Arrays.asList(app.splitSourceDirs));
    folders(app.dataDir, apks);
  }

  private static void folders(String data, java.util.List<String> apks) {
    try {
      nativeFolders(data, org.robolectric.RuntimeEnvironment.getTempDirectory().getBasePath().toString(),
          System.getProperty("java.io.tmpdir"), apks.toArray(new String[0]));
    } catch (UnsatisfiedLinkError e) {
      // a library from before this: /proc has no fd
    }
  }

  private static volatile boolean threadIds;

  /**
   * The calling thread's id as native code's gettid and /proc/self/task have it: the host's own, and on a Mac the
   * process's for the Android main thread, as on a device. In the Linux image that thread is not the process's first,
   * and has the kernel's id. 0 before the library is loaded, or without one.
   */
  static int threadId() {
    if (!threadIds) return 0;
    return nativeThreadId();
  }

  private static void process(String name, boolean starts) {
    try {
      System.load(HostOs.runtimeLib("libdevicepaths").toString());
      threadIds = nativeThreadId() != 0;
      if (!nativePreloaded()) return;
      long[] memory = ShadowSimActivityManager.memory();
      int uid = android.os.Process.myUid();
      nativeProcess(Storage.scratch().toAbsolutePath() + "/device-proc", name, uid, starts,
          android.os.Process.getStartElapsedRealtime(), memory[0], memory[1], memory[2], Runtime.getRuntime().availableProcessors());
      processUid = uid;
      process = name;
    } catch (Throwable e) {
      // no library, or one from before this: /proc is the host's
    }
  }

  /** Whether the app's own /proc files, cmdline among them, are served to every file call (a Mac's; Linux has its own). */
  static boolean servesProc() {
    return process != null && HostOs.MAC;
  }

  /**
   * Maps the device prefixes to [sdcard] (the slot's sdcard folder, which exists) for this process, and the rest of
   * /storage to a skeleton in the scratch folder (storage/emulated/0 and storage/self/primary, empty), so its ancestors
   * exist as on a device. True when the app may be told {@link #ROOT}: file calls on it now reach [sdcard]. When the
   * mapping was wanted and does not come up, one stderr line says why: the app then sees the host folder.
   */
  static synchronized boolean map(Path sdcard) {
    if ("false".equals(System.getProperty("apksim.devicePaths")) || "0".equals(System.getenv("APKSIM_DEVICE_PATHS"))) {
      return false;
    }
    String skeleton = null;
    try {
      Path root = Storage.scratch().resolve("device-root");
      Files.createDirectories(root.resolve("storage/emulated/0"));
      Files.createDirectories(root.resolve("storage/self/primary"));
      skeleton = root.toAbsolutePath().toString();
    } catch (Exception e) {
      // no ancestors: /storage and /storage/emulated do not exist, the rest works
    }
    try {
      System.load(HostOs.runtimeLib("libdevicepaths").toString());
      if (!nativePreloaded()) return off("the launcher did not put libdevicepaths in front of libc");
      if (!nativeMap(sdcard.toAbsolutePath().toString(), skeleton)) return off("the slot's folder could not be named");
    } catch (Throwable e) {
      return off("no libdevicepaths (" + e.getMessage() + "): run scripts/build-native.sh");
    }
    // The library rewrites calls only if the process started with it: a probe through the JDK's own file calls, with
    // a marker written through the host path, so a /storage/emulated/0 that happens to exist on the host is not taken.
    Path marker = sdcard.resolve(".apksim-device-paths-" + ProcessHandle.current().pid());
    try {
      Files.writeString(marker, "");
      boolean seen = new File(ROOT, marker.getFileName().toString()).exists();
      Files.deleteIfExists(marker);
      if (seen) return true;
    } catch (Exception e) {
      // not seen
    }
    try {
      nativeMap(null, null);
    } catch (Throwable ignored) {
      // nothing mapped either way
    }
    return off("file calls on " + ROOT + " did not reach the slot (dyld or ld.so ignored the library?)");
  }

  private static native boolean nativeFonts(String folder);

  private static boolean fontsDone;

  /**
   * Puts the runtime's fonts where every device has the system's, {@code /system/fonts} and their list
   * {@code /system/etc/fonts.xml}, for every file call of this process. Skia's Android font manager, in a Flutter
   * engine, reads the list and then each file under {@code $ANDROID_ROOT/fonts} (bionic_common.c answers that
   * variable): without them it drew no text. Called once a process, before an app's first native library is loaded
   * (ElfLoader), so an app without one is left as it was. Nothing is said when the library is not in the process or
   * {@code -Dapksim.devicePaths=false} turned it off: the paths are then missing, as before.
   */
  static synchronized void fonts() {
    if (fontsDone) return;
    fontsDone = true;
    String runtime = System.getProperty("apksim.runtime");
    if (runtime == null || "false".equals(System.getProperty("apksim.devicePaths"))) return;
    Path fonts = Path.of(runtime, "fonts").toAbsolutePath();
    if (!Files.isRegularFile(fonts.resolve("fonts.xml"))) return;
    try {
      System.load(HostOs.runtimeLib("libdevicepaths").toString());
      if (nativePreloaded()) nativeFonts(fonts.toString());
    } catch (Throwable e) {
      // no library, or one from before this
    }
  }

  /**
   * The folder behind {@code /apex/com.android.conscrypt/cacerts} and {@code /system/etc/security/cacerts}, where native
   * TLS code finds the certificate authorities a device trusts: dart:io's (every request of a Flutter app failed with
   * "Failed to find root cert cache"), curl's, Go's. A PEM file for each the JVM trusts, which Java's TLS here goes by
   * too, and for each of --network-trust's. Called by devicepaths.c at the first call on either path, on the app's own
   * thread; null leaves the paths missing. Made once for an APK and a JVM's list (about 60 ms), but with
   * --network-trust, or where the APK's cache cannot be written (beam), for this process.
   */
  private static String cacerts() {
    try {
      Path roots = Path.of(System.getProperty("java.home"), "lib", "security", "cacerts").toRealPath();
      java.util.List<java.security.cert.X509Certificate> trusted = dev.apksim.net.Net.trustedCertificates();
      String name = "cacerts-1-" + Long.toHexString(Files.size(roots)) + "-" + Long.toHexString(Files.getLastModifiedTime(roots).toMillis());
      if (trusted.isEmpty()) {
        Path kept = Path.of(System.getProperty("apksim.cache"), name);
        if (Files.isDirectory(kept)) return kept.toAbsolutePath().toString();
        try {
          return writeCacerts(roots, trusted, kept);
        } catch (java.nio.file.FileSystemException e) {
          // the scratch folder then
        }
      }
      return writeCacerts(roots, trusted, Storage.scratch().resolve(name));
    } catch (Exception | LinkageError e) {
      System.err.println("[apksim] no certificate authorities for native code: " + e);
      return null;
    }
  }

  private static String writeCacerts(Path roots, java.util.List<java.security.cert.X509Certificate> more, Path folder) throws Exception {
    java.util.Set<java.security.cert.Certificate> all = new java.util.LinkedHashSet<>(more);
    // SUN's "JKS" reads a PKCS12 file too; by name, as an app may have put a provider of its own first.
    java.security.KeyStore ks = java.security.KeyStore.getInstance("JKS", "SUN");
    try (java.io.InputStream in = Files.newInputStream(roots)) {
      ks.load(in, null);
    }
    for (String alias : java.util.Collections.list(ks.aliases())) if (ks.isCertificateEntry(alias)) all.add(ks.getCertificate(alias));
    Path tmp = folder.resolveSibling(folder.getFileName() + Storage.tmpTag());
    Files.createDirectories(tmp);
    for (java.security.cert.Certificate c : all) {
      if (!(c instanceof java.security.cert.X509Certificate x)) continue;
      String hash = dev.apksim.net.DeviceCa.subjectHashOld(x);
      int n = 0;
      while (Files.exists(tmp.resolve(hash + "." + n))) n++;  // two of one name: .0, .1
      Files.writeString(tmp.resolve(hash + "." + n), dev.apksim.net.DeviceCa.pem(x.getEncoded()));
    }
    try {
      Files.move(tmp, folder, java.nio.file.StandardCopyOption.ATOMIC_MOVE);
    } catch (java.nio.file.FileSystemException e) {
      if (!Files.isDirectory(folder)) throw e;  // else another instance of the APK was first
      try (java.util.stream.Stream<Path> left = Files.list(tmp)) {
        for (Path f : left.toList()) Files.delete(f);
      }
      Files.delete(tmp);
    }
    return folder.toAbsolutePath().toString();
  }

  /**
   * The file behind {@code /apex/com.android.tzdata/etc/tz/tzdata} and {@code /system/usr/share/zoneinfo/tzdata}, where
   * native code with time zone code of its own (Swift's Foundation, Rust's chrono, on a Mac Go's time) finds every zone of a
   * device: those of the host's {@code /usr/share/zoneinfo}, which a Mac and the Linux image have, in Android's one file.
   * Without it Swift's Foundation ended the app at the first date formatter given a time zone. Called by devicepaths.c at
   * the first call on either path, on the app's own thread; null leaves the paths missing, as a host without zones does.
   * Made once for an APK and the host's zones, or where the APK's cache cannot be written (beam) for this process.
   */
  private static String tzdata() {
    try {
      Path zones = Path.of("/usr/share/zoneinfo").toRealPath();
      Path said = zones.resolve("+VERSION");  // a Mac's; else the first line of tzdata.zi, "# version 2025b"
      if (!Files.isRegularFile(said)) said = zones.resolve("tzdata.zi");
      String version = "";
      long time = Files.getLastModifiedTime(zones).toMillis();
      if (Files.isRegularFile(said)) {
        time = Files.getLastModifiedTime(said).toMillis();
        try (java.io.BufferedReader in = Files.newBufferedReader(said, java.nio.charset.StandardCharsets.ISO_8859_1)) {
          String line = in.readLine();
          if (line != null) version = line.replace("# version", "").strip();
        }
      }
      // The header has room for just this; a host that does not say has the zones of about the JVM's version.
      if (!version.matches("[0-9]{4}[a-z]")) version = java.time.zone.ZoneRulesProvider.getVersions("UTC").lastKey();
      if (!version.matches("[0-9]{4}[a-z]")) version = "2000a";
      String name = "tzdata-1-" + version + "-" + Long.toHexString(time);
      Path kept = Path.of(System.getProperty("apksim.cache"), name);
      if (Files.isRegularFile(kept)) return kept.toAbsolutePath().toString();
      byte[] all = tzdata(zones, version);
      if (all == null) return null;
      try {
        return writeTzdata(all, kept);
      } catch (java.nio.file.FileSystemException e) {
        return writeTzdata(all, Storage.scratch().resolve(name));
      }
    } catch (Exception | LinkageError e) {
      System.err.println("[apksim] no time zones for native code: " + e);
      return null;
    }
  }

  /**
   * The zone files under [zones] as Android's tzdata (bionic's libc/tzcode/bionic.cpp): "tzdata2025b" and a NUL, where the
   * index, the data and the end are, then for each zone, by name, its name in 40 bytes, where its data starts in the
   * data, its length and a 0, then the data. Numbers are big-endian. Null when there are no zones.
   */
  private static byte[] tzdata(Path zones, String version) throws java.io.IOException {
    java.util.TreeMap<String, byte[]> files = new java.util.TreeMap<>();
    try (java.util.stream.Stream<Path> walk = Files.walk(zones)) {
      for (Path f : (Iterable<Path>) walk::iterator) {
        String id = zones.relativize(f).toString();
        // Links to the host's own zone, and the zones once more, in POSIX's time and with leap seconds, in a folder each.
        if (id.equals("localtime") || id.equals("posixrules") || id.startsWith("posix/") || id.startsWith("right/")) continue;
        if (id.length() >= 40 || !Files.isRegularFile(f)) continue;
        byte[] b = Files.readAllBytes(f);
        if (b.length > 44 && b[0] == 'T' && b[1] == 'Z' && b[2] == 'i' && b[3] == 'f') files.put(id, b);
      }
    }
    if (files.isEmpty()) return null;
    int index = 24, data = index + 52 * files.size(), end = data;
    for (byte[] b : files.values()) end += b.length;
    java.nio.ByteBuffer out = java.nio.ByteBuffer.allocate(end);
    out.put(("tzdata" + version + "\0").getBytes(java.nio.charset.StandardCharsets.US_ASCII)).putInt(index).putInt(data).putInt(end);
    int at = 0;
    for (java.util.Map.Entry<String, byte[]> e : files.entrySet()) {
      out.put(java.util.Arrays.copyOf(e.getKey().getBytes(java.nio.charset.StandardCharsets.US_ASCII), 40)).putInt(at).putInt(e.getValue().length).putInt(0);
      at += e.getValue().length;
    }
    for (byte[] b : files.values()) out.put(b);
    return out.array();
  }

  private static String writeTzdata(byte[] all, Path file) throws java.io.IOException {
    Path tmp = file.resolveSibling(file.getFileName() + Storage.tmpTag());
    Files.write(tmp, all);
    Files.move(tmp, file, java.nio.file.StandardCopyOption.ATOMIC_MOVE);  // over another instance's, which is the same
    return file.toAbsolutePath().toString();
  }

  private static boolean off(String why) {
    System.err.println("[apksim] device paths off: " + why + "; the app sees its external storage at the host folder");
    return false;
  }
}

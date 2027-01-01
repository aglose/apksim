package dev.apksim.art;

import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.io.PrintStream;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.ArrayList;
import java.util.List;

/**
 * A JVM that has started this engine before anybody asks for it. The launcher starts one in the background
 * ({@code apksim --spawn-standby a...}). It runs a small app of apksim's own to its first frame, which loads and links
 * the classes every launch needs, and then waits. The next launch hands it its arguments, terminal and APK
 * (native/apksim-client.c, {@code launch-art}), and this process is that launch from then on. An instrumentation run
 * hands over its test APK too. Whether a launch has a window is fixed when the JVM starts, so each kind has its own.
 *
 * <p>It runs in the sandbox of an ordinary launch with no options, which is fixed when it starts. So it owns nothing
 * outside its scratch folder: the client listens on the socket before the sandbox begins, opens the APK for it, removes
 * the socket, and starts the next standby. Only launches that need no more from the sandbox come here (the launcher).
 */
final class Standby {
  /** Descriptor of the listening socket ({@code apksim-client listen}). */
  private static final int LISTEN = 3;
  private static final String WARM_UP = "warm-up.apk";
  /** The option that the launcher names an instrumentation run's test APK with (apksim-client reads it too). */
  private static final String TEST_APK = "-Dapksim.art.test=";
  private static Path stagedTest;
  private static volatile boolean adopted;
  /** What the client exits with. Something else than {@link #exit} or the end of main() means a signal: SIGTERM's. */
  private static volatile int status = 143;

  private Standby() {}

  /** windowed: this one waits for a launch with a window. */
  static String[] await(boolean windowed) throws Exception {
    String sock = System.getProperty("apksim.art.standby");
    if (sock == null) throw new IllegalArgumentException("--standby is the launcher's own");
    Path claim = Path.of(sock + ".pid"), scratch = Path.of(System.getProperty("java.io.tmpdir"));
    String engine = stamp(jar());
    String claimed = stamp(claim);
    System.load(library().toString());
    // A Mac app with neither a Dock icon nor a menu bar, until a launch takes it.
    if (windowed) System.setProperty("apple.awt.UIElement", "true");
    else System.setProperty("java.awt.headless", "true");
    warmUp(scratch);
    if (windowed) Display.warmUp();
    System.gc();
    Thread.sleep(20); // what the first one queued: the app's compiled classes go with the second
    HeapPages.collect();
    roomForLaunch();
    long ready = System.nanoTime(), idle = Long.getLong("apksim.standbyIdle", 3600);
    System.err.println("[apksim] standby: ready");
    for (;;) {
      byte[] message = nativeAccept(LISTEN, 2000);
      long unused = (System.nanoTime() - ready) / 1_000_000_000L;
      // Another engine, a slot that is no longer this one's, or a state folder that is gone.
      boolean stale = !engine.equals(stamp(jar())) || !claimed.equals(stamp(claim)) || !Files.isDirectory(scratch);
      // A standby is a cache. It gives way at the system's memory warning, and before it when nobody has used it.
      if (message == null) {
        if (stale || unused > idle || nativeMemoryShort(unused > 600 ? 25 : 0)) {
          System.err.println("[apksim] standby: " + (stale ? "out of date" : unused > idle ? "unused" : "the system is short of memory") + ", quitting");
          System.exit(0);
        }
        continue;
      }
      List<String> parts = new ArrayList<>(List.of(new String(message, StandardCharsets.UTF_8).split("\0", -1)));
      parts.remove(parts.size() - 1); // each ends with a NUL
      // A window goes where this JVM connects to: another display needs another JVM.
      if (stale || parts.size() < 3 || windowed && !parts.contains("-Dapksim.art.display=" + display())) {
        nativeDecline();
        if (stale) System.exit(0);
        continue;
      }
      String cwd = parts.get(1);
      Path original = Path.of(cwd).resolve(parts.get(parts.size() - 1)), apk = original;
      if (Boolean.getBoolean("apksim.sandbox")) {
        // This sandbox cannot read an APK by name. Each descriptor becomes a file of the scratch folder.
        apk = stage(scratch, "apk", original, 0);
        String test = parts.stream().filter(p -> p.startsWith(TEST_APK)).findFirst().orElse(null);
        if (test != null) stagedTest = stage(scratch, "test", Path.of(test.substring(TEST_APK.length())), 1);
      }
      nativeDropHanded();
      if (windowed) nativeForeground();
      nativeClose(LISTEN); // one launch, and nothing of the app's may answer another
      if (!nativeAdopt()) Runtime.getRuntime().halt(1); // the client went away
      adopted = true;
      // Then the process is left at once. HotSpot would wait 300 ms more for threads in native code, and AWT keeps one there.
      LastHook.register(() -> {
        nativeSendExit(status);
        nativeLeave(status);
      });
      Thread hangup = new Thread(() -> {
        nativeAwaitHangup();
        exit(130); // Ctrl-C, a closed terminal, or a kill took the client. An ending instance ignores this
      }, "apksim-art-client");
      hangup.setDaemon(true);
      hangup.start();
      System.setProperty("user.dir", cwd);
      System.setProperty("apksim.art.t0", parts.get(0));
      System.setProperty("apksim.art.apk", original.toString());
      List<String> args = new ArrayList<>(parts.subList(2, parts.size() - 1));
      while (!args.isEmpty() && args.get(0).startsWith("-D")) {
        String option = args.remove(0);
        int eq = option.indexOf('=');
        System.setProperty(option.substring(2, eq), option.substring(eq + 1));
      }
      args.add(apk.toString());
      return args.toArray(new String[0]);
    }
  }

  /** The launch's APK number {@code index} under its own name, which messages show, in a folder of the scratch folder. */
  private static Path stage(Path scratch, String kind, Path original, int index) throws IOException {
    Path folder = Files.createDirectory(scratch.resolve(kind));
    folder.toFile().deleteOnExit();
    Path apk = folder.resolve(original.getFileName().toString());
    int error = nativeStageApk(index, apk.toString());
    apk.toFile().deleteOnExit();
    if (error != 0) {
      System.err.println("[apksim] standby: cannot take " + original.getFileName() + " (errno " + error + ")");
      nativeDecline();
      System.exit(1);
    }
    return apk;
  }

  /** The X display of a Linux desktop. The launcher names its own in the same way. */
  private static String display() {
    String name = System.getenv("DISPLAY");
    return name == null ? "" : name;
  }

  /** One launch of an app that is in art.jar. Whatever it leaves behind, a restarted app's next guest finds too. */
  private static void warmUp(Path scratch) throws Exception {
    Path apk = scratch.resolve(WARM_UP);
    try (InputStream in = Standby.class.getResourceAsStream(WARM_UP)) {
      if (in == null) throw new IOException("art.jar has no " + WARM_UP);
      Files.copy(in, apk);
    }
    // What this app prints is nobody's. A failure is an exception, and main() prints that.
    PrintStream out = System.out, err = System.err, none = new PrintStream(OutputStream.nullOutputStream());
    System.setOut(none);
    System.setErr(none);
    CallShapes.lasting = false;
    try {
      // On a thread of its own, whose thread locals would keep the app and its engine in memory.
      Throwable[] failure = new Throwable[1];
      Thread app = new Thread(() -> {
        try { Main.warmUp(apk); }
        catch (Throwable t) { failure[0] = t; }
      }, "apksim-art-warm-up");
      app.start();
      app.join();
      Thread.setDefaultUncaughtExceptionHandler(null); // the app's
      if (failure[0] != null) throw new IOException("the warm-up app failed: " + failure[0], failure[0]);
    }
    finally {
      System.setOut(out);
      System.setErr(err);
      exercise();
      CallShapes.lasting = true;
      Files.deleteIfExists(apk);
    }
  }

  /**
   * The collections above left a heap of what is in it, with 6 MB for new objects: a launch filled that 33 times, for 90 ms of
   * collections. Memory that is only set aside costs nothing, and the first collection at rest gives back what is not needed.
   */
  static void roomForLaunch() {
    try {
      var flags = java.lang.management.ManagementFactory.getPlatformMXBean(com.sun.management.HotSpotDiagnosticMXBean.class);
      String least = flags.getVMOption("MinHeapFreeRatio").getValue(), most = flags.getVMOption("MaxHeapFreeRatio").getValue();
      flags.setVMOption("MaxHeapFreeRatio", "97");
      flags.setVMOption("MinHeapFreeRatio", "95");
      System.gc();
      flags.setVMOption("MinHeapFreeRatio", least);
      flags.setVMOption("MaxHeapFreeRatio", most);
    } catch (RuntimeException | LinkageError e) {
      // Another JVM than HotSpot: a slower launch.
    }
  }

  /**
   * What most apps make the JVM set up during their launch and the small one above does not: the 280 classes with which the JDK
   * calls SQLite, and compiled code for the outlines of icons.
   */
  static void exercise() {
    try (Database.Connection sql = Database.connect()) {
      sql.run("CREATE TABLE t (id INTEGER PRIMARY KEY, name TEXT, size REAL, data BLOB)");
      for (int i = 0; i < 4; i++) sql.run("INSERT INTO t VALUES (?, ?, ?, ?)", (long) i, "name", 1.5, new byte[8]);
      sql.run("SELECT * FROM t WHERE id > ? ORDER BY name", 1L);
    } catch (RuntimeException | LinkageError e) {
      // A JDK or a system without it. The app is told when it asks.
    }
    var image = new java.awt.image.BufferedImage(96, 96, java.awt.image.BufferedImage.TYPE_INT_ARGB_PRE);
    var g = image.createGraphics();
    g.setRenderingHint(java.awt.RenderingHints.KEY_ANTIALIASING, java.awt.RenderingHints.VALUE_ANTIALIAS_ON);
    g.setRenderingHint(java.awt.RenderingHints.KEY_STROKE_CONTROL, java.awt.RenderingHints.VALUE_STROKE_PURE);
    for (int i = 0; i < 400; i++) {
      var path = new java.awt.geom.Path2D.Float(i % 2);
      path.moveTo(12, 2 + i % 7);
      path.curveTo(6.5f, 2, 2, 6.5f, 2, 12);
      path.quadTo(2, 22, 12, 22);
      path.lineTo(22, 12 + i % 5);
      path.closePath();
      path.append(new java.awt.geom.Ellipse2D.Float(6, 6, 9, 9), false);
      g.setTransform(new java.awt.geom.AffineTransform(1 + i % 3, 0, 0, 1 + i % 3, i % 11 * .5, 0));
      g.fill(path);
    }
    g.dispose();
  }

  /** The end of the process, as {@link System#exit}: a warm launch's client is told the status. */
  static void exit(int code) {
    status = code;
    System.exit(code);
  }

  /** As {@link Runtime#halt}. */
  static void halt(int code) {
    if (adopted) {
      nativeSendExit(code);
      nativeLeave(code);
    }
    Runtime.getRuntime().halt(code);
  }

  /** main() has returned: the process ends with 0 when its last thread does. */
  static void returned() { status = 0; }

  /** A path that a person or a command named. A standby's JVM started in another folder than the launch it became. */
  static Path path(String name) {
    Path p = Path.of(name);
    return p.isAbsolute() ? p : Path.of(System.getProperty("user.dir")).resolve(p);
  }

  /** The file for {@code --instrument}: the launch's own, or the copy that a sandboxed standby made of it. */
  static Path testApk(String name) { return stagedTest != null ? stagedTest : path(name).toAbsolutePath(); }

  /** The APK's path as the launch named it. */
  static Path original(Path apk) {
    String name = System.getProperty("apksim.art.apk");
    return name == null ? apk.toAbsolutePath() : Path.of(name);
  }

  private static Path jar() throws Exception {
    return Path.of(Standby.class.getProtectionDomain().getCodeSource().getLocation().toURI());
  }

  private static Path library() throws Exception {
    return jar().resolveSibling("runtime").resolve(System.mapLibraryName("standby")).toRealPath();
  }

  private static String stamp(Path file) {
    try { return Files.size(file) + " " + Files.getLastModifiedTime(file); }
    catch (IOException e) { return "none"; }
  }

  private static native byte[] nativeAccept(int listen, int timeoutMs);
  private static native void nativeClose(int fd);
  private static native boolean nativeAdopt();
  private static native void nativeDecline();
  private static native void nativeAwaitHangup();
  private static native void nativeSendExit(int code);
  private static native void nativeLeave(int code);
  private static native int nativeStageApk(int index, String path);
  private static native void nativeDropHanded();
  private static native void nativeForeground();
  private static native boolean nativeMemoryShort(int percent);
}

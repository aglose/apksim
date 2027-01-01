package dev.apksim;

import java.nio.file.Files;
import java.nio.file.Path;

/**
 * One line after the end of an app that died with a failure that can be apksim's own rather than the app's: a class or
 * method that is missing or does not verify (the translator, the framework's shadows, the class path), apksim's own code
 * going wrong, or a native library that does not load. It names another engine: `--engine art` (docs/art.md), which comes
 * with apksim. For a library that does not load, which ART loads the same way, or where there is no ART, it is `--engine
 * droidsim` (docs/droidsim-engine.md), and only before the first frame. Another engine has other data and timings, so none
 * is started without a person saying so (the launcher's `--after-crash`, CrashReport).
 *
 * <p>A native crash is not seen here. Its summary (the launcher's {@code --crash-summary}) and the abort handler
 * (native/crashnotes.c) print the same line when native code had called a function nobody implements; the
 * {@value #MARKER} file in the scratch folder tells them the first frame was drawn.
 * Where that code wanted OpenGL ES and this Mac has no library for it, they say {@code apksim gles install} instead.
 */
final class EngineHint {
  private EngineHint() {}

  /** The same text is in the launcher and in native/crashnotes.c; scripts/droidsim-engine-check.py --offline compares them. */
  static final String LINE = "[apksim] another engine may run this app: apksim --engine droidsim APP.apk (Google's Android"
      + " CLI, which you install; docs/droidsim-engine.md)";

  static final String ART = "[apksim] another engine may run this app: apksim --engine art APP.apk (docs/art.md)";
  static final String REPORT = "[apksim] tell apksim about it: apksim report (shows what it would send, and asks first)";

  /** In the scratch folder once the first frame is drawn. */
  static final String MARKER = "first-frame";

  /** A property, not a static: Main and Host have a copy of this class each (KnownGaps does the same). */
  private static final String DRAWN = "apksim.firstFrameDrawn";

  private static final String SILENT = "apksim.engineHint.silent";

  /** No line from here on, from Java or from a native crash. */
  static void silence() {
    System.setProperty(SILENT, "true");
    firstFrame();
  }

  /** Called by Host with the first frame. The file is written off the main thread. */
  static void firstFrame() {
    System.setProperty(DRAWN, "true");
    Thread t = new Thread(() -> {
      try {
        Files.write(Path.of(System.getProperty("java.io.tmpdir"), MARKER), new byte[0]);
      } catch (java.io.IOException | RuntimeException e) {
        // A later native crash then gets the line too.
      }
    }, "apksim-first-frame");
    t.setDaemon(true);
    t.start();
  }

  /** The line for an app that ended with {@code t}, or null. */
  static String of(Throwable t) {
    return switch (other(t)) { case "art" -> ART; case "droidsim" -> LINE; default -> null; };
  }

  /** The engine to try after {@code t}: art, droidsim or none. */
  static String other(Throwable t) {
    if (Boolean.getBoolean(SILENT) || !enginesOwn(t)) return "none";
    if (!library(t) && hasArt()) return "art";
    return !Boolean.getBoolean(DRAWN) && hostHasOne() ? "droidsim" : "none";
  }

  /** ART loads native libraries with the same loader. */
  private static boolean library(Throwable t) {
    int depth = 0;
    for (Throwable x = t; x != null && depth++ < 20; x = x.getCause()) if (x instanceof UnsatisfiedLinkError) return true;
    return false;
  }

  private static boolean hasArt() {
    String root = System.getProperty("apksim.root");
    return root != null && Files.isReadable(Path.of(root, "work/art.jar")) && Files.isReadable(Path.of(root, "art/jvm.options"));
  }

  /** droidsim runs on macOS arm64 and Linux x86_64 (`android --help`). */
  private static boolean hostHasOne() {
    return System.getProperty("os.name", "").startsWith("Mac") || "amd64".equals(System.getProperty("os.arch"));
  }

  /** Whether a failure is of a kind another engine would not have: in its cause chain, as frameworks wrap them. */
  static boolean enginesOwn(Throwable t) {
    int depth = 0;
    for (Throwable x = t; x != null && depth++ < 20; x = x.getCause()) {
      // The APK has its libraries for another CPU only: the app's build lacks them, not apksim.
      if (x.getMessage() != null && x.getMessage().contains(ElfLoader.OTHER_ABI)) return false;
    }
    depth = 0;
    for (Throwable x = t; x != null && depth++ < 20; x = x.getCause()) {
      if (x instanceof ClassNotFoundException) return true;
      if (!(x instanceof LinkageError) || x instanceof ExceptionInInitializerError) continue;
      // "Could not initialize class X": X is there, and its initializer threw. Its cause says what.
      if (x instanceof NoClassDefFoundError && String.valueOf(x.getMessage()).startsWith("Could not initialize class")) continue;
      return true;  // NoClassDefFoundError, NoSuchMethodError, NoSuchFieldError, AbstractMethodError, VerifyError, UnsatisfiedLinkError...
    }
    Throwable root = t;
    for (depth = 0; root != null && root.getCause() != null && depth < 20; depth++) root = root.getCause();
    return root != null && broken(root);
  }

  /**
   * Whether the framework's stand-ins themselves went wrong. What they throw on purpose, as a device does
   * (SecurityException, IllegalStateException...), is the app's to handle.
   */
  private static boolean broken(Throwable t) {
    if (!(t instanceof NullPointerException || t instanceof ClassCastException || t instanceof IndexOutOfBoundsException
        || t instanceof UnsupportedOperationException)) return false;
    for (StackTraceElement f : t.getStackTrace()) {
      String c = f.getClassName();
      if (c.startsWith("java.") || c.startsWith("jdk.")) continue;
      return c.startsWith("org.robolectric.") || c.matches("dev\\.apksim\\.[A-Z].*");  // dev.apksim.composeapp is an app
    }
    return false;
  }
}

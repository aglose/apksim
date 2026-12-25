package dev.apksim;

import java.nio.file.Files;
import java.nio.file.Path;

/**
 * One line after the end of an app that died before its first frame with a failure that can be apksim's own rather than
 * the app's: a class or method that is missing or does not verify (the translator, the framework's shadows, the class
 * path), or a native library that does not load. It names the other engine, `--engine droidsim`
 * (docs/droidsim-engine.md), and nothing more: another engine has other data and timings and may start a download, so
 * none is ever started for the user.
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

  /** In the scratch folder once the first frame is drawn. */
  static final String MARKER = "first-frame";

  /** A property, not a static: Main and Host have a copy of this class each (KnownGaps does the same). */
  private static final String DRAWN = "apksim.firstFrameDrawn";

  /** Called by Host with the first frame. */
  static void firstFrame() {
    silence();
  }

  /** No line from here on, from Java or from a native crash. The file is written off the main thread. */
  static void silence() {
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
    return !Boolean.getBoolean(DRAWN) && hostHasOne() && enginesOwn(t) ? LINE : null;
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
    return false;
  }
}

package dev.apksim;

import java.io.PrintWriter;
import java.io.StringWriter;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;

/**
 * What {@code apksim report} (CrashReport) and the questions after a crash read: the last crash of a running instance, in
 * one file of the state folder. A few {@code name: value} lines, an empty one, then the stack trace. It stays on this
 * computer, as it is: CrashReport takes out what may be private before it shows or offers anything. The ART engine and the
 * launcher's {@code --crash-summary} write files of the same form beside it (art.txt, native.txt).
 */
final class CrashRecord {
  private CrashRecord() {}

  /** Not a test run, and not a serve or beam session: that crash is somebody else's, in their browser. */
  static boolean wanted() {
    return !TestActivities.testRun() && !"session".equals(System.getProperty("apksim.relaunch"));
  }

  /** Best-effort: the process is ending, perhaps out of memory. */
  static void write(int exit, Throwable t) {
    try {
      if (t == null || !wanted()) return;
      StringWriter trace = new StringWriter();
      t.printStackTrace(new PrintWriter(trace, true));
      String s = trace.toString();
      String text = "engine: default\nexit: " + exit + "\npackage: " + System.getProperty("apksim.package", "")
          + "\nlikely: " + (EngineHint.enginesOwn(t) && !ElfLoader.notApksims(t) ? "apksim" : "app") + "\nother: " + (ElfLoader.notApksims(t) ? "none" : EngineHint.other(t)) + "\n\n"
          + s.substring(0, Math.min(s.length(), 60_000));
      Path to = Path.of(System.getProperty("apksim.cacheRoot"), "crashes", "default.txt");
      Files.createDirectories(to.getParent());
      Files.write(to, text.getBytes(StandardCharsets.UTF_8));
    } catch (Throwable ignored) {
      // The crash is in the log either way.
    }
  }
}

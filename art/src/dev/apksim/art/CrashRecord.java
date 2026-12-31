package dev.apksim.art;

import java.io.PrintWriter;
import java.io.StringWriter;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.regex.Pattern;

/**
 * The last crash under this engine, for `apksim report` and the questions after it: the same form as the default
 * engine's record (dev.apksim.CrashRecord), in a file of its own, the only one there that the sandbox lets this engine write.
 */
final class CrashRecord {
  private CrashRecord() {}

  private static final Pattern OWN = Pattern.compile("(?m)^(?:Caused by: )?java\\.lang\\.(?:NoClassDefFoundError(?!: Could not initialize class)"
      + "|NoSuchMethodError|NoSuchFieldError|AbstractMethodError|VerifyError|IllegalAccessError|IncompatibleClassChangeError|ClassFormatError|ClassNotFoundException)\\b");
  /** The default engine loads an app's native libraries without being asked to (`--allow-native`). */
  private static final Pattern LIBRARY = Pattern.compile("(?m)^(?:Caused by: )?java\\.lang\\.UnsatisfiedLinkError\\b");

  /** Whether an app's exception is of a kind that is likely the engine's fault. */
  static boolean enginesOwn(String trace) { return OWN.matcher(trace).find(); }

  static void write(int exit, Vm vm, Throwable t, boolean own) {
    StringWriter trace = new StringWriter();
    t.printStackTrace(new PrintWriter(trace, true));
    write(exit, vm, trace.toString(), own);
  }

  /** Says which engine to try, and leaves the record. Best-effort: the process is ending. */
  static void write(int exit, Vm vm, String trace, boolean own) {
    try {
      if (vm != null && vm.instrumentation != null) return;
      if (System.getProperty("os.name", "").startsWith("Windows")) return;  // no launcher to report with, and no other engine
      boolean other = own || LIBRARY.matcher(trace).find();
      if (own) System.err.println("[apksim] tell apksim about it: apksim report (shows what it would send, and asks first)");
      if (other) System.err.println("[apksim] another engine may run this app: apksim APP.apk (the default engine)");
      String state = System.getProperty("apksim.state");
      if (state == null) return;
      String pkg = vm == null ? "" : vm.framework.context.packageName();
      Path to = Path.of(state, "cache", "crashes", "art.txt");
      if (!Files.isDirectory(to.getParent())) Files.createDirectories(to.getParent());
      Files.write(to, ("engine: art\nexit: " + exit + "\npackage: " + pkg + "\nlikely: " + (own ? "apksim" : "app")
          + "\nother: " + (other ? "default" : "none") + "\n\n" + trace.substring(0, Math.min(trace.length(), 60_000))).getBytes(StandardCharsets.UTF_8));
    } catch (Throwable ignored) {
      // The crash is in the log either way.
    }
  }
}

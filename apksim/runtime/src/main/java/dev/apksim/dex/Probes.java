package dev.apksim.dex;

import dev.apksim.Answers;
import java.util.ArrayList;
import java.util.HashSet;
import java.util.List;
import java.util.Set;

/**
 * Which classes run code, per test: test-impact recording (`instrument.py --record-deps`, docs/affected-tests.md).
 * Off unless {@code -Dapksim.deps=true}; then the translator gives every class of the chosen packages a probe at the
 * start of each method ({@link ClassTranslator}), and the classes it reports since the last {@link #mark} are the ones
 * whose code ran in that span.
 *
 * <p>A class's probe compares its own static {@code $apksimDeps} with {@link #epoch} and calls {@link #hit} only when they
 * differ, which stores the current epoch in it: one call per class per span, two static reads otherwise. {@link #mark}
 * moves the epoch on, so every class reports again in the next span, however long ago it was loaded or initialized
 * (classes load once per process; their code runs in every test that uses them). Interfaces cannot have a static field
 * of their own that is not final, so their methods (default and static ones) call {@link #hitInterface}, which keeps
 * the epoch in a ClassValue.
 */
public final class Probes {
  /**
   * -Dapksim.deps=true: Instrument reports what each test reached, on stdout (see Instrument.DepsListener). Not final:
   * a warm launch (Standby) sets the property after the JVM booted, and {@link #reload} reads it again before any app
   * class is translated (nothing translates a class while a standby waits).
   */
  public static volatile boolean ON = Boolean.getBoolean("apksim.deps");

  /** Read -Dapksim.deps again: a standby taking a launch that asked for the probes (crawl.py --record-deps --standby). */
  public static void reload() {
    ON = Boolean.getBoolean("apksim.deps");
    dev.apksim.ResourceHits.reload();
  }

  /**
   * Read by every probed method. Moved on by {@link #mark}, on the main thread, between tests. Volatile so a worker
   * thread's probes see a new test begin (a plain read could be kept in a register or hoisted out of a loop by the JIT);
   * on arm64 that is a load-acquire, and costs nothing measurable here (docs/affected-tests.md).
   */
  public static volatile int epoch = 1;

  private static final Object LOCK = new Object();
  private static Set<String> current = new HashSet<>();
  private static final ClassValue<int[]> INTERFACE_EPOCH = new ClassValue<>() {
    @Override
    protected int[] computeValue(Class<?> type) {
      return new int[1];
    }
  };

  private Probes() {}

  /** Called by a class's probe the first time its code runs in a span; returns the epoch for it to keep. */
  public static int hit(Class<?> c) {
    int e = epoch;
    synchronized (LOCK) {
      current.add(c.getName());
    }
    return e;
  }

  /** An interface's probe (it has no field of its own to keep the epoch in). */
  public static void hitInterface(Class<?> c) {
    int[] seen = INTERFACE_EPOCH.get(c);
    if (seen[0] != epoch) seen[0] = hit(c);
  }

  /** The classes reached since the last mark, sorted; and starts a new span. */
  public static List<String> mark() {
    Set<String> got;
    synchronized (LOCK) {
      got = current;
      current = new HashSet<>();
      epoch++;
    }
    List<String> out = new ArrayList<>(got);
    out.sort(null);
    return out;
  }

  /** The classes reached since the last mark, sorted, without starting a new span (the `deps read` command). */
  public static List<String> peek() {
    List<String> out;
    synchronized (LOCK) {
      out = new ArrayList<>(current);
    }
    out.sort(null);
    return out;
  }

  /** The app-start span (launch to the first activity), kept by {@link #endStartSpan}; null until then. */
  private static volatile List<String> startClasses;
  private static volatile int[] startResources;

  /** Host, just before the first activity: the span so far is the app's start; keeps it and begins a new one. */
  public static void endStartSpan() {
    startResources = dev.apksim.ResourceHits.ids(true);
    startClasses = mark();
  }

  /**
   * The `deps` control command (running instances, -Dapksim.deps=true; docs/crawl-deps-spike.md): `deps reset` starts a
   * new span, `deps read` answers the classes reached since, `deps mark` both at once; alone, whether recording is on.
   * Answers `deps N: a.B,a.C` (one line, as every control answer).
   */
  public static String command(String[] a) {
    if (!ON) return Answers.failed("error: deps: off (launch with --jvm -Dapksim.deps=true)");
    String sub = a.length > 1 ? a[1] : "";
    return switch (sub) {
      case "" -> "deps on, packages " + packages() + ", epoch " + epoch;
      case "reset" -> {
        mark();
        dev.apksim.ResourceHits.ids(true);
        yield "ok";
      }
      case "read" -> list(peek());
      case "mark" -> list(mark());
      case "resources" -> {
        // deps resources [all]: resources resolved since the last reset, `type/name` (app's own; all adds android:...)
        boolean all = a.length > 2 && a[2].equals("all");
        yield "deps resources " + names(all).size() + ": " + String.join(",", names(all));
      }
      case "start" -> {
        // deps start [resources]: the app-start span (launch to the first activity), kept once per process.
        if (startClasses == null) {
          yield Answers.failed("error: deps: no start span (a replay, or the first activity not started yet)");
        }
        if (a.length > 2 && a[2].equals("resources")) {
          List<String> n = dev.apksim.ResourceHits.names(startResources, false);
          yield "deps start resources " + n.size() + ": " + String.join(",", n);
        }
        yield "deps start " + startClasses.size() + ": " + String.join(",", startClasses);
      }
      default -> Answers.failed("usage: deps [reset|read|mark|resources [all]|start [resources]]");
    };
  }

  private static List<String> names(boolean all) {
    return dev.apksim.ResourceHits.names(dev.apksim.ResourceHits.ids(false), all);
  }

  private static String list(List<String> l) {
    return "deps " + l.size() + ": " + String.join(",", l);
  }

  /**
   * Whether classes of this package get probes: -Dapksim.deps.packages (comma-separated prefixes, `com.example`), else
   * the app package's first two parts (`com.example` for `com.example.app`), which takes in its modules and its test
   * APK. Library code outside them gets none: a change there is a dependency change, which selects every test anyway.
   */
  static boolean probed(String internalName) {
    for (String p : Packages.LIST) {
      if (internalName.startsWith(p)) return true;
    }
    return false;
  }

  /** {@link #probed} for coverage's report, which reaches it from another package. */
  public static boolean probedName(String internalName) {
    return probed(internalName);
  }

  /** Read on first use: the app package is known only once the APK's manifest is read. */
  private static final class Packages {
    static final String[] LIST = list();

    private static String[] list() {
      String given = System.getProperty("apksim.deps.packages");
      if (given == null || given.isBlank()) {
        String pkg = System.getProperty("apksim.package", "");
        String[] parts = pkg.split("\\.");
        given = parts.length > 2 ? parts[0] + "." + parts[1] : pkg;
      }
      List<String> out = new ArrayList<>();
      for (String p : given.split(",")) {
        if (!p.isBlank()) out.add(p.trim().replace('.', '/') + "/");
      }
      return out.toArray(new String[0]);
    }
  }

  /** The probed packages, as internal-name prefixes (`com/example/`), comma-separated. */
  public static String packages() {
    return String.join(",", Packages.LIST);
  }

  /** The class cache's key part for probed classes, so they are never used for an ordinary run, or the reverse. */
  public static String cacheKey() {
    return !ON ? "" : "-deps" + Integer.toHexString(String.join(",", Packages.LIST).hashCode());
  }
}

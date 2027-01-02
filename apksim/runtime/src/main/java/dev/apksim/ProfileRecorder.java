package dev.apksim;

import dev.apksim.dex.DexFile;
import dev.apksim.dex.MethodCounts;
import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.StandardCopyOption;
import java.util.ArrayList;
import java.util.HashSet;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.TreeMap;

/**
 * Writes a Baseline Profile of what the app ran (`--record-profile FILE`, `--record-startup-profile FILE`,
 * docs/baseline-profile.md) in ART's human-readable form: {@code HSPLcom/example/Foo;->bar(I)V} for a method,
 * {@code Lcom/example/Foo;} for a class. {@link MethodCounts} counts; this class names what was counted, from the APK's
 * DEX files by method index, so a rule can only name what a DEX file defines.
 *
 * <p>Flags: {@code S} ran in the app's start (launch to reportFullyDrawn, or to the first frame when the app never calls
 * it), {@code P} ran after it, {@code H} ran in the start at all, or at least {@link #hot} times in the run. A class has
 * a rule only when the start loaded it: ART's profile saver lists no others, and a class rule is what puts a class in the
 * app's image, which every start maps.
 */
final class ProfileRecorder {
  /**
   * `--profile-hot N`: how many runs make a method hot that the start does not use. ART's own count is the JIT's samples
   * of calls and loops; of the values tried against an emulator's profile of a large app, 1000 calls came nearest to the
   * number of methods it calls hot (docs/baseline-profile.md).
   */
  static final int DEFAULT_HOT = 1000;

  private ProfileRecorder() {}

  private static final Object LOCK = new Object();
  /** The rules of this app's process before it restarted itself (Restarts): the files as this launch found them. */
  private static Map<String, String> earlier, earlierStartup;

  private static int hot() {
    return Math.max(1, Integer.getInteger("apksim.profileHot", DEFAULT_HOT));
  }

  private static Path file(String property) {
    String f = System.getProperty(property);
    return f == null ? null : Path.of(f);
  }

  /**
   * Main, before the app's first class: an app that restarts its process goes on with the same files. False when they
   * cannot be written.
   */
  static boolean launch() {
    if (!MethodCounts.ON) return true;
    // The launcher tried these as well, but outside the sandbox.
    for (String p : new String[] {"apksim.recordProfile", "apksim.recordStartupProfile"}) {
      Path f = file(p);
      try {
        if (f != null) {
          Files.writeString(temporary(f), "");
          Files.delete(temporary(f));
        }
      } catch (IOException e) {
        System.err.println("[apksim] cannot write " + f + ": " + e);
        saved = true;  // nothing to save on the way out
        return false;
      }
    }
    if (Restarts.restarted()) {
      earlier = read(file("apksim.recordProfile"));
      earlierStartup = read(file("apksim.recordStartupProfile"));
    }
    // An exit through the JVM's shutdown (the app's System.exit) passes none of apksim's own ways out.
    Runtime.getRuntime().addShutdownHook(new Thread(() -> {
      if (!saved) flush();
    }, "apksim-profile-save"));
    return true;
  }

  /** Host, at the first frame. */
  static void firstFrame() {
    if (MethodCounts.ON) MethodCounts.mark(MethodCounts.TO_FULLY_DRAWN);
  }

  private static volatile boolean reported, byHand;

  /**
   * Activity.reportFullyDrawn: the first one ends the app's start, or the first frame when that comes later. After
   * {@code profile startup} it changes nothing.
   */
  static void fullyDrawn() {
    if (!MethodCounts.ON || reported) return;
    reported = true;
    if (MethodCounts.startup() != null) MethodCounts.mark(MethodCounts.AFTER);
  }

  /** Writes the files, best effort. False when they were not written: those of a recording before this one are still there. */
  static boolean flush() {
    if (!MethodCounts.ON) return true;
    if (AppClasses.active() == null) {
      System.err.println("[apksim] profile not written: the app did not start");
      return false;
    }
    try {
      System.err.println("[apksim] " + save());
      return true;
    } catch (Throwable t) {
      System.err.println("[apksim] profile not written: " + t);
      return false;
    }
  }

  private static volatile boolean saved;

  /** The last save, on every way out of the process. Returns the status to end with: 1 in place of 0 if it failed. */
  static int exiting(int code) {
    if (saved) return code;
    boolean ok = flush();
    saved = true;
    return ok || code != 0 ? code : 1;
  }

  /**
   * {@code profile}: what is recorded so far. {@code profile save}: writes the files now (they are written at the exit
   * too). {@code profile startup}: the app's start ends here, for an app that never calls reportFullyDrawn or calls it too
   * soon. {@code profile counts FILE}: every method that ran, with its runs in the start and in all.
   */
  static String command(String[] a) {
    if (!MethodCounts.ON) return Answers.failed("error: profile: off (launch with --record-profile FILE)");
    try {
      return run(a);
    } catch (IOException e) {
      return Answers.failed("error: profile: " + e);
    }
  }

  private static String run(String[] a) throws IOException {
    String sub = a.length > 1 ? a[1] : "";
    switch (sub) {
      case "" -> {
        return "profile " + new Rules().summary();
      }
      case "save" -> {
        return "ok " + save();
      }
      case "startup" -> {
        reported = byHand = true;
        MethodCounts.mark(MethodCounts.AFTER);
        return "ok";
      }
      case "counts" -> {
        if (a.length < 3) return Answers.failed("usage: profile counts FILE");
        Path out = Storage.absolute(a[2]);
        StringBuilder b = new StringBuilder("# runs in the start\truns in all\tmethod\n");
        Rules r = new Rules();
        for (Map.Entry<String, int[]> m : r.methods.entrySet()) {
          b.append(m.getValue()[0]).append('\t').append(m.getValue()[1]).append('\t').append(m.getKey()).append('\n');
        }
        Files.writeString(out, b);
        return "ok " + r.methods.size() + " methods in " + out;
      }
      default -> {
        return Answers.failed("usage: profile [save|startup|counts FILE]");
      }
    }
  }

  private static String save() throws IOException {
    synchronized (LOCK) {
      Rules r = new Rules();
      Path all = file("apksim.recordProfile"), startup = file("apksim.recordStartupProfile");
      write(all, r.rules(false), earlier);
      if (startup != null) write(startup, r.rules(true), earlierStartup);
      return "profile " + r.summary() + ", written to " + all + (startup == null ? "" : " and " + startup);
    }
  }

  /** The app's methods and classes that ran, named from the DEX files. */
  private static final class Rules {
    /** Method rule without its flags to {runs in the start, runs in all}. */
    final Map<String, int[]> methods = new TreeMap<>();
    /** The classes loaded in the start, by descriptor. */
    final List<String> classes = new ArrayList<>();
    final String start;
    private final int hot = hot();

    Rules() {
      int[] now = MethodCounts.counts.clone();
      int[] then = MethodCounts.startup();
      start = then == null ? "no first frame yet" : byHand ? "the start ended at `profile startup`" : MethodCounts.fullyDrawn() ? "the start ended fully drawn" : "the start ended at the first frame";
      Map<String, Integer> loaded = MethodCounts.loaded();
      AppClasses app = AppClasses.active();
      if (app == null) return;
      Set<String> seen = new HashSet<>();
      for (DexFile shared : app.dexFiles()) {
        DexFile d = shared.view();
        if (d.countBase < 0 || d.countBase + d.methodIdsSize > now.length) continue;
        for (int c = 0; c < d.classDefsSize; c++) {
          String type = d.className(c);
          if (!seen.add(type)) continue;  // a class in two DEX files is the first's
          boolean ranInStart = false;
          for (int m : d.methodsWithCode(c)) {
            int total = now[d.countBase + m];
            if (total == 0) continue;
            int before = then == null ? total : Math.min(total, then[d.countBase + m]);
            DexFile.MethodRef ref = d.method(m);
            methods.put(type + "->" + ref.name() + ref.descriptor(), new int[] {before, total});
            ranInStart |= before > 0;
          }
          Integer in = loaded.get(type.substring(1, type.length() - 1));
          if (ranInStart || in != null && MethodCounts.inStartup(in)) classes.add(type);
        }
      }
    }

    private String flags(int[] m) {
      boolean s = m[0] > 0;
      return (s || m[1] >= hot ? "H" : "") + (s ? "S" : "") + (m[1] > m[0] ? "P" : "");
    }

    Map<String, String> rules(boolean startupOnly) {
      Map<String, String> out = new TreeMap<>();
      for (String c : classes) out.put(c, "");
      for (Map.Entry<String, int[]> m : methods.entrySet()) {
        if (m.getValue()[0] > 0 || !startupOnly) out.put(m.getKey(), flags(m.getValue()));
      }
      return out;
    }

    String summary() {
      int s = 0, h = 0, p = 0;
      for (int[] m : methods.values()) {
        String f = flags(m);
        if (f.indexOf('S') >= 0) s++;
        if (f.indexOf('H') >= 0) h++;
        if (f.indexOf('P') >= 0) p++;
      }
      return methods.size() + " methods (" + h + " H, " + s + " S, " + p + " P) and " + classes.size() + " classes; " + start;
    }
  }

  /** The sandbox opens the file and this name beside it, nothing else there (the launcher). */
  private static Path temporary(Path file) {
    return file.resolveSibling(file.getFileName() + ".apksim-tmp");
  }

  private static void write(Path file, Map<String, String> rules, Map<String, String> before) throws IOException {
    if (before != null) {
      for (Map.Entry<String, String> e : before.entrySet()) rules.merge(e.getKey(), e.getValue(), ProfileRecorder::union);
    }
    StringBuilder b = new StringBuilder();
    for (Map.Entry<String, String> e : rules.entrySet()) b.append(e.getValue()).append(e.getKey()).append('\n');
    Path tmp = temporary(file);
    Files.writeString(tmp, b, StandardCharsets.UTF_8);
    Files.move(tmp, file, StandardCopyOption.ATOMIC_MOVE, StandardCopyOption.REPLACE_EXISTING);
  }

  private static String union(String a, String b) {
    StringBuilder out = new StringBuilder();
    for (char f : new char[] {'H', 'S', 'P'}) if (a.indexOf(f) >= 0 || b.indexOf(f) >= 0) out.append(f);
    return out.toString();
  }

  private static Map<String, String> read(Path file) {
    Map<String, String> out = new TreeMap<>();
    List<String> lines = new ArrayList<>();
    try {
      if (file != null && Files.isRegularFile(file)) lines = Files.readAllLines(file);
    } catch (IOException e) {
      System.err.println("[apksim] the profile before the restart is lost: " + e);
    }
    for (String l : lines) {
      int at = l.indexOf('L');
      if (at >= 0) out.put(l.substring(at), l.substring(0, at));
    }
    return out;
  }
}

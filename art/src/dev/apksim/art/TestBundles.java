package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import java.awt.image.BufferedImage;
import java.io.IOException;
import java.io.PrintWriter;
import java.io.StringWriter;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import static java.nio.file.LinkOption.NOFOLLOW_LINKS;
import static java.nio.file.StandardOpenOption.*;
import java.security.MessageDigest;
import java.time.Instant;
import java.util.ArrayDeque;
import java.util.ArrayList;
import java.util.Collections;
import java.util.HexFormat;
import java.util.IdentityHashMap;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.Set;
import java.util.TimeZone;
import java.util.TreeMap;
import java.util.WeakHashMap;
import java.util.concurrent.locks.ReentrantLock;
import java.util.regex.Pattern;

/**
 * Failure bundles (--bundles DIR) for ART instrumentation runs.
 * Writes failure.txt, screen.png, windows.txt, nodes.txt, looper.txt, logcat.txt, threads.txt
 * and repro.sh into DIR/<class>/<method>-<sha256[:8]>/ matching the default engine's layout.
 */
final class TestBundles {
  private static final int LOG_LINES = 5000;

  record Config(Path dir, boolean all, int max, List<Pattern> redact, List<String> rawArgs) {}

  private final Config config;
  private final ReentrantLock lock = new ReentrantLock();
  private final Map<Object, Object> wraps = Collections.synchronizedMap(new WeakHashMap<>());

  private volatile String currentClass, currentMethod, currentOwner, currentBaseMethod;
  private volatile String expectedException;
  private volatile Path written;
  private boolean writtenFull, writtenPassed;
  private Object writtenFor, writtenAlias;
  private volatile boolean nodesPending;
  private boolean nodesStarted;
  private final List<Win> pendingWins = new ArrayList<>();
  private int fullCount;
  private int testsBefore = -1;

  // Per-test log capture: first LOG_LINES/2 lines + rolling tail of LOG_LINES/2 lines.
  private final Object logLock = new Object();
  private final List<String> logHead = new ArrayList<>();
  private final ArrayDeque<String> logTail = new ArrayDeque<>();
  private long logTotal;

  TestBundles(Config config) {
    this.config = config;
  }

  void testStarted(String className, String methodName, String ownerType, String baseMethod, String expected) {
    lock.lock();
    try {
      currentClass = className;
      currentMethod = methodName;
      currentOwner = ownerType;
      currentBaseMethod = baseMethod;
      expectedException = expected;
      written = null;
      writtenFull = false;
      writtenPassed = false;
      writtenFor = null;
      writtenAlias = null;
      nodesPending = false;
      nodesStarted = false;
      pendingWins.clear();
      testsBefore++;
      synchronized (logLock) {
        logHead.clear();
        logTail.clear();
        logTotal = 0;
      }
    } finally {
      lock.unlock();
    }
  }

  void log(String level, String tag, String message, String stack) {
    StringBuilder line = new StringBuilder().append(level).append('/').append(tag).append(": ").append(message);
    if (stack != null && !stack.isEmpty()) line.append('\n').append(stack.stripTrailing());
    String text = line.toString();
    synchronized (logLock) {
      logTotal++;
      if (logHead.size() < LOG_LINES / 2) {
        logHead.add(text);
      } else {
        if (logTail.size() >= LOG_LINES / 2) logTail.removeFirst();
        logTail.addLast(text);
      }
    }
  }

  boolean isBody(String owner, String name, String descriptor) {
    return currentOwner != null && owner.equals(currentOwner)
        && name.equals(currentBaseMethod) && descriptor.equals("()V");
  }

  void beforeBody(Vm vm) {
    installEspressoHandler(vm);
  }

  void bodyFailed(Vm vm, Throwable t) {
    Object guest = unwrap(t);
    if (isAssumption(vm, t)) return;
    if (expectedException != null && !config.all && guest != null && vm.isInstance(guest, expectedException)) return;
    lock.lock();
    try {
      if (written == null) {
        capture(vm, "test body", t, true, true, true);
        writtenPassed = false;
      } else if (!sameFailure(vm, guest, writtenFor) && !sameFailure(vm, guest, writtenAlias)) {
        capture(vm, "test body (an earlier failure was handled)", t, true, false, true);
        writtenPassed = false;
      } else {
        pendingNodes(vm, "as the failure left the test body", null);
      }
    } finally {
      lock.unlock();
    }
  }

  void bodyPassed(Vm vm) {
    if (!config.all) return;
    lock.lock();
    try {
      if (written == null) {
        capture(vm, "test body (passed)", null, true, true, true);
        writtenPassed = true;
      } else {
        capture(vm, "test body (passed; an earlier failure was handled)", null, true, false, true);
        writtenPassed = true;
      }
    } finally {
      lock.unlock();
    }
  }

  void listenerFailure(Vm vm, Throwable t) {
    lock.lock();
    try {
      Object guest = unwrap(t);
      if (written != null) {
        if (writtenPassed || !sameFailure(vm, guest, writtenFor) && !sameFailure(vm, guest, writtenAlias)) {
          capture(vm, "listener (after the test's teardown; screen and tree from the earlier capture)", t, false, false, true);
          writtenPassed = false;
        }
        pendingNodes(vm, "after the test's teardown", null);
        return;
      }
      capture(vm, "listener (after the test's teardown)", t, true, true, true);
      writtenPassed = false;
    } finally {
      lock.unlock();
    }
  }

  void testFinished(Vm vm, boolean passed, boolean failed) {
    if (failed) return;
    lock.lock();
    try {
      Path w = written;
      if (!config.all || !passed) {
        if (w == null) return;
        written = null;
        writtenFor = null;
        writtenAlias = null;
        nodesPending = false;
        pendingWins.clear();
        if (writtenFull) fullCount--;
        writtenFull = false;
        try {
          delete(directory(false), true);
        } catch (IOException e) {
          System.err.println("[apksim] could not remove the failure bundle of " + currentClass + "#" + currentMethod + ": " + e);
        }
        return;
      }
      if (w == null) {
        capture(vm, "listener (passed; after the test's teardown)", null, true, true, true);
        writtenPassed = true;
      } else if (!writtenPassed) {
        capture(vm, "listener (passed: what the body threw was expected or handled; screen and tree from then)", null, false, false, true);
        writtenPassed = true;
      }
      pendingNodes(vm, "after the test's teardown", null);
    } finally {
      lock.unlock();
    }
  }

  void watchdog(Vm vm, String why) {
    try {
      if (!lock.tryLock(2, java.util.concurrent.TimeUnit.SECONDS)) return;
      try {
        if (currentClass == null) return;
        capture(vm, "timeout watchdog, before ending the process", new Exception(why), false, written == null, true);
      } finally {
        lock.unlock();
      }
    } catch (Throwable ignored) {}
  }

  void finishing(Vm vm, Screen screen) {
    if (!nodesPending) return;
    String full = screen.name();
    String simple = full.substring(full.lastIndexOf('.') + 1);
    pendingNodes(vm, "as " + simple + " finished", screen);
  }

  private void installEspressoHandler(Vm vm) {
    String espresso = "Landroidx/test/espresso/Espresso;";
    String handlerType = "Landroidx/test/espresso/FailureHandler;";
    if (vm.definition(espresso) == null || vm.definition(handlerType) == null) return;
    try {
      Object base = vm.callField(espresso, "BASE", "Landroidx/test/espresso/BaseLayerComponent;");
      if (base == null) return;
      Object holder = vm.call(base, "failureHolder", "()Landroidx/test/espresso/base/BaseLayerModule$FailureHandlerHolder;");
      if (holder == null) return;
      Object installed = vm.call(holder, "get", "()" + handlerType);
      Object inner = wraps.getOrDefault(installed, installed);
      if (inner == null) return;
      Obj proxy = new Obj(handlerType);
      proxy.data = new Dynamic.Target() {
        @Override public boolean matches(String key) {
          return key.equals("handle(Ljava/lang/Throwable;Lorg/hamcrest/Matcher;)V")
              || key.equals("toString()Ljava/lang/String;");
        }

        @Override public Object call(Vm guest, String key, Object[] words) {
          if (key.equals("toString()Ljava/lang/String;")) return "apksim failure bundles around " + inner;
          boolean captured = false;
          Object error = words[1];
          if (error != null && written == null) {
            lock.lock();
            try {
              if (written == null) {
                capture(guest, "Espresso failure handler", new Vm.Thrown(error), true, true, false);
                writtenPassed = false;
                captured = true;
              }
            } finally {
              lock.unlock();
            }
          }
          try {
            return guest.call(inner, "handle", "(Ljava/lang/Throwable;Lorg/hamcrest/Matcher;)V", words[1], words[2]);
          } catch (Vm.Thrown e) {
            if (captured) writtenAlias = e.value;
            throw e;
          }
        }
      };
      wraps.put(proxy, inner);
      vm.call(holder, "update", "(" + handlerType + ")V", proxy);
    } catch (Throwable ignored) {
      // Test APK without Espresso or a minified FailureHandlerHolder.
    }
  }

  private Path directory(boolean create) throws IOException {
    // A custom runner supplies the reported class. It must be a single directory name.
    if (currentClass.isBlank() || currentClass.equals(".") || currentClass.equals("..")
        || currentClass.indexOf('/') >= 0 || currentClass.indexOf('\\') >= 0 || currentClass.indexOf(':') >= 0)
      throw new IOException("invalid bundle class name");
    return TestFiles.directory(config.dir, Path.of(currentClass, folder(currentClass, currentMethod)), create);
  }

  private void capture(Vm vm, String point, Throwable t, boolean screen, boolean fresh, boolean tree) {
    if (currentClass == null) return;
    long t0 = System.nanoTime();
    StringBuilder parts = new StringBuilder();
    try {
      Path dir = directory(fresh);
      boolean whole;
      if (fresh) {
        delete(dir, false);
        written = dir;
        writtenPassed = false;
        whole = fullCount < config.max;
        writtenFull = whole;
        if (whole) fullCount++;
      } else {
        whole = writtenFull;
      }
      writtenFor = unwrap(t);
      writtenAlias = null;
      String head = failureText(vm, point, t);
      write(dir.resolve("failure.txt"), redact(head + "parts: (capturing)\n"));
      if (!whole) {
        parts.append("  the rest skipped: ").append(config.max).append(" full bundles already written by this process (--bundles-max)\n");
      } else {
        if (screen) {
          List<Win> shown = safeShown(vm);
          if (!fresh && shown.isEmpty()) {
            parts.append("  screen.png, windows.txt, nodes.txt, looper.txt: kept from the earlier capture (no windows now)\n");
          } else {
            if (!shown.isEmpty()) {
              part(parts, "screen.png", () -> captureScreen(vm, dir.resolve("screen.png")));
            }
            part(parts, "windows.txt", () -> write(dir.resolve("windows.txt"), redact(captureWindows(vm))));
            if (tree) {
              nodesPending = false;
              pendingWins.clear();
              part(parts, "nodes.txt", () -> write(dir.resolve("nodes.txt"), redact(captureNodes(vm, safeReported(vm)))));
            } else {
              pendingWins.clear();
              pendingWins.addAll(safeReported(vm));
              nodesPending = true;
              nodesStarted = false;
              String later = "read later: when the failure leaves the test body, as an activity finishes, or after the test's"
                  + " teardown (reading the tree changes a Compose screen, and the test may handle this failure and go on)";
              part(parts, "nodes.txt", () -> write(dir.resolve("nodes.txt"), "not read yet: " + later + "\n"));
              parts.append("  (nodes.txt is a placeholder, ").append(later).append(")\n");
            }
            part(parts, "looper.txt", () -> write(dir.resolve("looper.txt"), redact(captureLooper(vm))));
          }
        }
        part(parts, "logcat.txt", () -> write(dir.resolve("logcat.txt"), redact(captureLogcat())));
        part(parts, "threads.txt", () -> write(dir.resolve("threads.txt"), redact(captureThreads(vm))));
        part(parts, "repro.sh", () -> writeRepro(dir.resolve("repro.sh"), currentClass, currentMethod));
      }
      parts.append("  total ").append((System.nanoTime() - t0) / 1_000_000).append(" ms\n");
      write(dir.resolve("failure.txt"), redact(head + "parts:\n" + parts));
    } catch (Throwable e) {
      System.err.println("[apksim] failure bundle for " + currentClass + "#" + currentMethod + " not written: " + e);
    }
  }

  private void pendingNodes(Vm vm, String when, Screen finishing) {
    if (!nodesPending) return;
    // Activity.finish runs on main. The Espresso failure thread may hold this lock while
    // waiting for main to capture a window. Leave the read pending for the body or teardown.
    if (finishing != null) {
      if (!lock.tryLock()) return;
    } else lock.lock();
    try {
      if (!nodesPending || written == null) return;
      Path dir = directory(false);
      List<Win> currentlyReported = finishing == null ? safeReported(vm) : List.of();
      Set<Win> shownSet = Collections.newSetFromMap(new IdentityHashMap<>());
      shownSet.addAll(currentlyReported);
      List<Win> mine = new ArrayList<>();
      for (Win w : pendingWins) if (finishing == null || w.owner == finishing) mine.add(w);
      List<Win> toRead = new ArrayList<>();
      for (Win w : mine) if (finishing != null ? !w.removed : shownSet.contains(w)) toRead.add(w);
      if (finishing != null && toRead.isEmpty()) return;
      pendingWins.removeAll(mine);
      nodesPending = !pendingWins.isEmpty();
      String what = finishing == null ? (nodesStarted ? "the other windows" : "every window")
          : finishing.name() + "'s windows";
      Path file = dir.resolve("nodes.txt");
      boolean append = nodesStarted;
      nodesStarted = true;
      if (toRead.isEmpty()) {
        String note = "not read: none of the " + (append ? "other " : "") + "captured windows was left " + when + "\n";
        if (append) Files.writeString(file, "\n" + note, StandardCharsets.UTF_8, APPEND, NOFOLLOW_LINKS);
        else write(file, note);
        return;
      }
      StringBuilder parts = new StringBuilder();
      part(parts, "nodes.txt", () -> {
        String text = redact("read " + when + ", after the capture (Espresso's failure handler), from " + what + "\n"
            + captureNodes(vm, toRead));
        if (append) Files.writeString(file, "\n" + text, StandardCharsets.UTF_8, APPEND, NOFOLLOW_LINKS);
        else write(file, text);
      });
      Files.writeString(dir.resolve("failure.txt"), redact("  (read " + when + ")\n" + parts),
          StandardCharsets.UTF_8, APPEND, NOFOLLOW_LINKS);
    } catch (Throwable e) {
      System.err.println("[apksim] failure bundle: nodes.txt not written: " + e);
    } finally {
      lock.unlock();
    }
  }

  private interface Part { void run() throws Exception; }

  private static void part(StringBuilder parts, String name, Part p) {
    long t0 = System.nanoTime();
    try {
      p.run();
      parts.append("  ").append(name).append(' ').append((System.nanoTime() - t0) / 1_000_000).append(" ms\n");
    } catch (Throwable e) {
      parts.append("  ").append(name).append(" failed: ").append(e).append('\n');
    }
  }

  private static List<Win> safeShown(Vm vm) {
    try {
      return (List<Win>) InstrumentationApi.main(vm, () -> new ArrayList<>(vm.framework.windows.shown()));
    } catch (Throwable e) {
      return List.of();
    }
  }

  private static List<Win> safeReported(Vm vm) {
    try {
      return (List<Win>) InstrumentationApi.main(vm, () -> new ArrayList<>(vm.framework.windows.read()));
    } catch (Throwable e) {
      return List.of();
    }
  }

  private static void captureScreen(Vm vm, Path file) throws Exception {
    BufferedImage image = (BufferedImage) InstrumentationApi.main(vm, () -> vm.framework.render());
    try {
      try (var out = Files.newOutputStream(file, CREATE, WRITE, TRUNCATE_EXISTING, NOFOLLOW_LINKS);
           var ios = new javax.imageio.stream.MemoryCacheImageOutputStream(out)) {
        if (!javax.imageio.ImageIO.write(image, "png", ios)) throw new IOException("No PNG writer");
      }
    } finally {
      Scratch.done(image);
    }
  }

  private static String captureWindows(Vm vm) {
    return (String) InstrumentationApi.main(vm, () -> {
      List<Win> shown = vm.framework.windows.shown();
      if (shown.isEmpty()) return "no visible windows\n";
      Set<Win> reported = Collections.newSetFromMap(new IdentityHashMap<>());
      reported.addAll(vm.framework.windows.read());
      StringBuilder b = new StringBuilder();
      for (Win w : shown) {
        String title = w.params.title == null ? "" : w.params.title.toString();
        String owner = w.owner == null ? "(no activity)" : w.owner.name() + (w.owner.finishing ? " finishing" : "");
        b.append("type ").append(w.params.type).append(" \"").append(title).append("\" ")
            .append(owner)
            .append(" [").append(w.x).append(',').append(w.y).append(',').append(w.x + w.width).append(',').append(w.y + w.height).append(']')
            .append(w.focused ? " focused" : "")
            .append(reported.contains(w) ? "" : " covered (not reported to accessibility)")
            .append('\n');
      }
      return b.toString();
    });
  }

  private static String captureNodes(Vm vm, List<Win> wins) {
    return (String) InstrumentationApi.main(vm, () -> {
      StringBuilder out = new StringBuilder();
      for (Win w : wins) {
        if (w.removed) continue;
        for (AccessNodes.Node n : Nodes.read(w.root)) View.node(out, n);
      }
      String text = out.toString().replace("; ", "\n");
      return text.isEmpty() ? "no nodes with text, a description or an action\n" : text + (text.endsWith("\n") ? "" : "\n");
    });
  }

  private static String captureLooper(Vm vm) {
    return (String) InstrumentationApi.main(vm, () -> {
      Framework fw = vm.framework;
      StringBuilder b = new StringBuilder("simulated uptime ").append(fw.now()).append(" ms\n\nactivity stack:\n");
      if (fw.stack.isEmpty()) {
        b.append("  none\n");
      } else {
        for (Screen s : fw.stack) {
          b.append("  ").append(s.name())
              .append(s.resumed ? " RESUMED" : s.started ? " PAUSED" : " STOPPED")
              .append(s.finishing ? " finishing" : "").append('\n');
        }
      }
      return b.toString();
    });
  }

  private String captureLogcat() {
    synchronized (logLock) {
      if (logTotal == 0) return "no log lines during this test\n";
      StringBuilder b = new StringBuilder();
      for (String line : logHead) b.append(line).append('\n');
      long dropped = logTotal - logHead.size() - logTail.size();
      if (dropped > 0) b.append("... ").append(dropped).append(" lines cut ...\n");
      for (String line : logTail) b.append(line).append('\n');
      return b.toString();
    }
  }

  private static String captureThreads(Vm vm) {
    StringBuilder b = new StringBuilder();
    try {
      java.io.ByteArrayOutputStream bytes = new java.io.ByteArrayOutputStream();
      vm.threads.dump(new java.io.PrintStream(bytes, true, StandardCharsets.UTF_8));
      String guest = bytes.toString(StandardCharsets.UTF_8);
      if (!guest.isBlank()) b.append(guest).append('\n');
    } catch (Throwable ignored) {}
    Map<Thread, StackTraceElement[]> all = Thread.getAllStackTraces();
    List<Thread> order = new ArrayList<>(all.keySet());
    order.sort(java.util.Comparator.comparing(Thread::getName));
    for (Thread t : order) {
      b.append('"').append(t.getName()).append("\" ").append(t.getState()).append(t.isDaemon() ? " daemon" : "").append('\n');
      StackTraceElement[] st = all.get(t);
      for (int i = 0; i < st.length && i < 200; i++) b.append("\tat ").append(st[i]).append('\n');
      b.append('\n');
    }
    return b.toString();
  }

  private String failureText(Vm vm, String point, Throwable t) {
    Framework fw = vm.framework;
    StringBuilder b = new StringBuilder();
    b.append("test: ").append(currentClass).append('#').append(currentMethod == null ? "(class)" : currentMethod).append('\n');
    b.append("status: ").append(t == null ? "passed" : "failed").append('\n');
    b.append("captured by: ").append(point).append('\n');
    b.append("tests before this one in this process: ").append(Math.max(testsBefore, 0)).append('\n');
    b.append("simulated uptime: ").append(fw.now()).append(" ms\n");
    b.append("wall time: ").append(Instant.now()).append('\n');
    b.append("time zone: ").append(TimeZone.getDefault().getID()).append('\n');
    b.append("device: ").append(fw.width).append('x').append(fw.height).append(" px, density ").append(fw.dpi).append(" dpi, ")
        .append(fw.context.nightMode == 2 ? "dark" : "light").append(", font scale ").append(fw.fontScale)
        .append(", locale ").append(vm.resources.locale().toLanguageTag()).append('\n');
    b.append("runtime: art\n");
    b.append("arguments:");
    if (vm.instrumentation != null) {
      new TreeMap<>(vm.instrumentation.argumentMap()).forEach((k, v) -> b.append(" -e ").append(k).append(' ').append(v));
    }
    b.append('\n');
    if (t != null) {
      StringWriter w = new StringWriter();
      PrintWriter out = new PrintWriter(w);
      if (t instanceof Vm.Thrown e) vm.stack.print(vm, e.value, out);
      else t.printStackTrace(out);
      b.append('\n').append(w).append('\n');
    }
    return b.toString();
  }

  private void writeRepro(Path file, String cls, String method) throws IOException {
    List<String> args = new ArrayList<>();
    List<String> raw = config.rawArgs;
    for (int i = 0; i < raw.size(); i++) {
      String s = raw.get(i);
      if (s.equals("--pooled") || s.equals("--test-worker") || s.equals("--prepare")) {
        continue;
      } else if (s.startsWith("--bundles") || List.of("--coverage", "--record", "--record-dir", "--record-size", "--record-fps", "--record-format").contains(s)) {
        i++;
      } else if (s.equals("-e") && i + 2 < raw.size()) {
        if (!List.of("class", "notClass", "package", "notPackage", "numShards", "shardIndex", "log").contains(raw.get(i + 1)))
          args.addAll(raw.subList(i, i + 3));
        i += 2;
      } else {
        args.add(s);
      }
    }
    if (!args.contains("--engine")) {
      args.add(0, "art");
      args.add(0, "--engine");
    }
    String sel = cls + (method == null ? "" : "#" + method.replace("\\", "\\\\").replace(",", "\\,"));
    args.addAll(Math.max(args.size() - 1, 0), List.of("-e", "class", sel));
    String shown = sel.replace("\r", "\\r").replace("\n", "\\n");
    String cwd = System.getProperty("apksim.cwd", System.getProperty("user.dir"));
    String launcher = launcherScript();
    StringBuilder b = new StringBuilder("#!/bin/sh\n# Runs ").append(shown).append(" alone, as the run that wrote this bundle ran it.\n");
    b.append("cd ").append(quote(cwd)).append(" || exit 1\nexec ").append(quote(launcher));
    for (String s : args) b.append(' ').append(quote(s));
    b.append('\n');
    String script = b.toString();
    String filtered = redact(script);
    // A regex can remove shell quoting. Never execute a partially redacted command.
    if (filtered.equals(script) && args.stream().allMatch(arg -> redact(arg).equals(arg))) {
      write(file, script);
      file.toFile().setExecutable(true);
    } else write(file, "#!/bin/sh\n# [redacted] The command matched --bundles-redact.\nexit 1\n");
  }

  private static String launcherScript() {
    String prop = System.getProperty("apksim.launcherScript");
    if (prop != null && !prop.isBlank()) return prop;
    try {
      Path jar = Path.of(TestBundles.class.getProtectionDomain().getCodeSource().getLocation().toURI());
      Path candidate = jar.getParent().getParent().resolve("apksim");
      if (Files.isExecutable(candidate)) return candidate.toString();
    } catch (Exception ignored) {}
    return "./apksim";
  }

  private static String quote(String s) {
    return s.matches("[A-Za-z0-9_./=:@%+,-]+") ? s : "'" + s.replace("'", "'\\''") + "'";
  }

  private String redact(String s) {
    for (Pattern p : config.redact) s = p.matcher(s).replaceAll("[redacted]");
    return s;
  }

  private static Object unwrap(Throwable t) {
    return t instanceof Vm.Thrown e ? e.value : t;
  }

  private static boolean isAssumption(Vm vm, Throwable t) {
    return t instanceof InstrumentationApi.Assumption
        || t instanceof Vm.Thrown e && vm.isInstance(e.value, "Lorg/junit/internal/AssumptionViolatedException;");
  }

  private static boolean sameFailure(Vm vm, Object a, Object b) {
    if (a == null || b == null) return a == b;
    if (a == b) return true;
    Set<Object> seen = Collections.newSetFromMap(new IdentityHashMap<>());
    for (Object x = a; x != null && seen.add(x); x = causeOf(vm, x)) if (x == b) return true;
    seen.clear();
    for (Object x = b; x != null && seen.add(x); x = causeOf(vm, x)) if (x == a) return true;
    return false;
  }

  private static Object causeOf(Vm vm, Object x) {
    if (x instanceof Throwable t) return t.getCause() == t ? null : t.getCause();
    if (x instanceof Obj o && vm.isInstance(o, "Ljava/lang/Throwable;")) {
      try {
        Object c = vm.call(o, "getCause", "()Ljava/lang/Throwable;");
        return c == x ? null : c;
      } catch (Throwable ignored) {}
    }
    return null;
  }

  static String folder(String cls, String method) {
    String m = method == null ? "class" : method;
    String safe = m.replaceAll("[^A-Za-z0-9._-]", "_");
    if (safe.length() > 60) safe = safe.substring(0, 60);
    try {
      byte[] h = MessageDigest.getInstance("SHA-256").digest((cls + "#" + (method == null ? "" : method)).getBytes(StandardCharsets.UTF_8));
      return safe + "-" + HexFormat.of().formatHex(h, 0, 4);
    } catch (java.security.NoSuchAlgorithmException e) {
      throw new IllegalStateException(e);
    }
  }

  private static void write(Path p, String s) throws IOException {
    Files.writeString(p, s, StandardCharsets.UTF_8, CREATE, WRITE, TRUNCATE_EXISTING, NOFOLLOW_LINKS);
  }

  private static final Set<String> PARTS = Set.of("failure.txt", "screen.png", "windows.txt", "nodes.txt",
      "looper.txt", "logcat.txt", "threads.txt", "repro.sh", "process.txt", "worker.txt");

  private static void delete(Path dir, boolean self) throws IOException {
    // Never recursively remove a directory chosen by a guest runner.
    try (var files = Files.list(dir)) {
      List<Path> parts = files.toList();
      for (Path f : parts)
        if (!PARTS.contains(f.getFileName().toString()) || !Files.isRegularFile(f, NOFOLLOW_LINKS))
          throw new IOException("unexpected bundle entry " + f);
      for (Path f : parts) Files.delete(f);
    }
    if (self) Files.delete(dir);
  }
}

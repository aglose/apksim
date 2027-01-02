package dev.apksim;

import java.io.BufferedInputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.PrintStream;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import org.junit.runner.Description;
import org.junit.runner.Runner;
import org.junit.runner.manipulation.Filter;
import org.junit.runner.manipulation.NoTestsRemainException;
import org.junit.runner.notification.Failure;
import org.junit.runner.notification.RunNotifier;

/**
 * A long-lived test process ({@code --test-worker}, which instrument.py --workers starts: docs/workers.md). It boots as
 * a pooled process does ({@link TestPool#boot}), then runs one unit of the suite (a class, or a slice of one) after
 * another, each handed to it on stdin when it has finished the last, until stdin ends.
 *
 * <p>One JUnit run spans the process's life: the units arrive as children of its one runner. So the run's listeners
 * hear testRunStarted once, before the first unit, and testRunFinished once, after the last, the runner's onCreate and
 * newApplication are asked once, and a unit's class runs as the next class of a one-process run would. A JUnit run per
 * unit would instead have ended and started every listener's run (a report library writes its files there) between any
 * two classes, which no device and no shard does. The run's Description grows as units arrive: at testRunStarted it
 * holds the first one only, since nobody knows yet what this process will be given.
 *
 * <p>stdin is a row of frames: a line {@code UNIT <nonce> <number> <length>}, then that many bytes of {@code
 * KEY\0VALUE\0} pairs, the unit's {@code -e} arguments. The end of stdin ends the run (a frame cut short counts as the
 * end: instrument.py is gone). {@code log true} lists what the arguments select instead of running it. After each unit stdout gets a
 * line of its own, {@code APKSIM_UNIT: <nonce> <number> <CPU ms at its start> <CPU ms at its end>} (this process's, all it
 * used so far; -1 when the system does not say), written in one write. The nonce is
 * instrument.py's, new for each process and never given to app code, so nothing a test prints can be taken for the line.
 */
final class TestWorker {
  private static final int MAX_FRAME = 64 << 20;

  private TestWorker() {}

  static boolean requested() {
    return Boolean.getBoolean("apksim.testWorker");
  }

  /** One unit: the line that ends it, and its arguments. */
  private record Unit(String nonce, String number, Map<String, String> args) {}

  static int run(String instrumentation, AppClasses app, AppClasses tests) throws IOException {
    // As TestPool: until the first unit, only this process's stderr is sure to be read.
    PrintStream appOut = System.out;
    System.setOut(System.err);
    InputStream in = new BufferedInputStream(System.in);
    System.setIn(InputStream.nullInputStream());  // the frames are not the app's to read (a pooled process's stdin is at its end)
    TestPool.boot();
    SuiteRunner.named(instrumentation);
    Unit first = read(in);
    System.setOut(appOut);
    PrintStream out = new PrintStream(new java.io.FileOutputStream(java.io.FileDescriptor.out), true, StandardCharsets.UTF_8);
    Instrument.RawListener raw = new Instrument.RawListener(out, instrumentation);
    while (first != null && Boolean.parseBoolean(first.args.get("log"))) {
      // The suite's listing, which every other process of the run waits for: no process of its own. It makes every
      // class's runner, as a one-process run does before its first test.
      Map<String, String> args = new HashMap<>(Instrument.arguments());
      args.putAll(first.args);
      Description all = Description.createSuiteDescription("listing");
      List<Description> found = args.get("class") == null ? null : new ArrayList<>();
      for (Runner r : runners(tests, args, found)) all.addChild(r.getDescription());
      List<Instrument.Unmatched> unmatched = found == null ? List.of()
          : Instrument.unmatched(args, found, c -> Instrument.isTestClass(tests, c.replace('.', '/'), true));
      if (!all.getChildren().isEmpty() || !unmatched.isEmpty()) {
        Instrument.list(all, unmatched, raw, Boolean.parseBoolean(args.get("apksimListIgnored")));
      }
      try {
        Prepare.await();  // (with --prepare: the units the other processes get after this need the caches)
      } catch (InterruptedException e) {
        throw new IOException("interrupted");
      }
      done(out, first, cpuMillis());
      first = read(in);
    }
    if (first == null) TestPool.endUnused();
    set(first);
    RunnerApplication.probe(instrumentation);  // (now: the runner's newApplication may read the arguments)
    return Instrument.run(new Queue(in, first, tests, raw, out), raw, out, instrumentation, app, tests);
  }

  /** The run's one runner: its children are the units, each read once the one before it has finished. */
  private static final class Queue extends Runner {
    private final InputStream in;
    private final AppClasses tests;
    private final Instrument.RawListener raw;
    private final PrintStream out;
    private final Description all = Description.createSuiteDescription("apksim test worker");
    private Unit unit;
    private List<Runner> runners;

    Queue(InputStream in, Unit first, AppClasses tests, Instrument.RawListener raw, PrintStream out) {
      this.in = in;
      this.tests = tests;
      this.raw = raw;
      this.out = out;
      take(first);
    }

    /** Makes [next] the unit to run: its arguments set, its runners made and added to the run's description. */
    private void take(Unit next) {
      unit = next;
      if (next == null) return;
      set(next);
      runners = runners(tests, Instrument.arguments(), new ArrayList<>());
      for (Runner r : runners) all.addChild(r.getDescription());
    }

    @Override
    public Description getDescription() {
      return all;
    }

    @Override
    public void run(RunNotifier notifier) {
      notifier.fireTestSuiteStarted(all);
      long from = cpuMillis();  // (what came before, the boot and the app's start, is no unit's)
      while (unit != null) {
        raw.expect(runners.stream().mapToInt(Runner::testCount).sum());
        for (Runner r : runners) {
          try {
            r.run(notifier);
          } catch (org.junit.runner.notification.StoppedByUserException e) {
            throw e;
          } catch (Throwable t) {
            notifier.fireTestFailure(new Failure(r.getDescription(), t));  // (as Suite reports it; the next unit still runs)
          }
        }
        from = done(out, unit, from);
        take(read(in));
      }
      notifier.fireTestSuiteFinished(all);
    }
  }

  /**
   * The runners of what [args] select, narrowed to it as a Suite of them is ({@code -e class}, notClass, annotation,
   * notAnnotation, a shard); [found], when not null, gets what {@code -e class} can name in their classes before that.
   */
  private static List<Runner> runners(AppClasses tests, Map<String, String> args, List<Description> found) {
    List<Filter> filters = new ArrayList<>();
    Filter methods = Instrument.methodFilter(args.get("class"), args.get("notClass"));
    if (methods != null) filters.add(methods);
    Filter annotations = Instrument.selectionFilter(args);
    if (annotations != null) filters.add(annotations);
    Filter shard = Instrument.shardFilter(args.get("numShards"), args.get("shardIndex"));
    if (shard != null) filters.add(shard);
    List<Runner> out = new ArrayList<>();
    for (Class<?> c : Instrument.testClasses(tests, args)) {
      Runner r = Instrument.runners(List.of(c)).get(0);  // (one that fails by itself, for a class that has none)
      if (found != null) Instrument.found(List.of(r), found);
      boolean keep = true;
      for (Filter f : filters) {
        try {
          if (!f.shouldRun(r.getDescription())) throw new NoTestsRemainException();
          f.apply(r);
        } catch (NoTestsRemainException e) {
          keep = false;
          break;
        }
      }
      if (keep) out.add(r);
    }
    return out;
  }

  private static void set(Unit u) {
    u.args.forEach((k, v) -> System.setProperty("apksim.instrument." + k, v));
  }

  private static long cpuMillis() {
    return ProcessHandle.current().info().totalCpuDuration().map(java.time.Duration::toMillis).orElse(-1L);
  }

  /** Ends a unit that began at [from] CPU ms: one write, after a line break, so that it is a line of its own whatever the
   *  app printed. The CPU ms now, where the next one begins. */
  private static long done(PrintStream out, Unit u, long from) {
    long cpu = cpuMillis();
    byte[] line = ("\nAPKSIM_UNIT: " + u.nonce + " " + u.number + " " + from + " " + cpu + "\n").getBytes(StandardCharsets.UTF_8);
    System.out.flush();
    out.flush();
    out.write(line, 0, line.length);
    out.flush();
    return cpu;
  }

  /** The next frame, or null at the end of stdin. */
  private static Unit read(InputStream in) {
    try {
      StringBuilder line = new StringBuilder();
      for (int b; (b = in.read()) != '\n'; ) {
        if (b < 0 || line.length() > 200) return null;
        line.append((char) b);
      }
      String[] head = line.toString().split(" ");
      int length = head.length == 4 && head[0].equals("UNIT") ? Integer.parseInt(head[3]) : -1;
      if (length < 0 || length > MAX_FRAME) {
        System.err.println("[apksim] worker: not a unit: " + line);
        return null;
      }
      byte[] body = in.readNBytes(length);
      if (body.length < length) return null;
      List<String> pairs = TestPool.pairs(body);
      Map<String, String> args = new java.util.LinkedHashMap<>();
      for (int i = 0; i + 1 < pairs.size(); i += 2) args.put(pairs.get(i), pairs.get(i + 1));
      return new Unit(head[1], head[2], args);
    } catch (IOException | NumberFormatException e) {
      System.err.println("[apksim] worker: reading the next unit failed: " + e);
      return null;
    }
  }
}

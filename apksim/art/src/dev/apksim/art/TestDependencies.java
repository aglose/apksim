package dev.apksim.art;

import java.io.PrintStream;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.TreeSet;

/** The default runner's affected-test protocol. Only executing a method counts, never resolving it. */
final class TestDependencies {
  private static final String PREFIX = "INSTRUMENTATION_APKSIM_DEPS: ";
  private final List<String> packages;
  private final PrintStream out;
  private final Map<String, Integer> ids = new HashMap<>();
  private final TreeSet<String> reached = new TreeSet<>();
  private volatile int epoch = 1;

  TestDependencies(String pkg, PrintStream out) {
    packages = TestCoverage.selectedPackages(pkg);
    this.out = out;
    out.println("\n" + PREFIX + "P\t" + String.join(",", packages));
  }

  Probe probe(String descriptor) {
    descriptor = GuestDex.original(descriptor);
    String name = descriptor.substring(1, descriptor.length() - 1);
    for (String prefix : packages) if (name.startsWith(prefix)) return new Probe(name.replace('/', '.'));
    return null;
  }

  final class Probe {
    private final String name;
    private volatile int seen;
    Probe(String name) { this.name = name; }
    void hit() {
      if (seen == epoch) return;
      synchronized (TestDependencies.this) {
        reached.add(name);
        seen = epoch;
      }
    }
  }

  /** A private copy of the code with just its first instruction marked. Each frame switches
   * back to the unmarked code on entry, including for methods that throw or never return. */
  static final class Probed extends DexMethod.Observed {
    private volatile char[] body;
    Probed(DexClass owner, MethodKey key, int access, int code) { super(owner, key, access, code); }
    @Override synchronized char[] insns() {
      if (insns != null) return insns;
      body = read();
      char[] marked = body.clone();
      marked[0] = TestCoverage.MARK;
      return insns = marked;
    }
    @Override char[] line(char[] frame, int previous, int pc) {
      if (pc != 0 || previous >= 0 || frame != insns || (body[0] & 255) == TestCoverage.MARK)
        throw new IllegalArgumentException("unexpected dependency marker at " + pc);
      owner.probe.hit();
      return body;
    }
  }

  private static String escape(String s) {
    return s.replace("\\", "\\\\").replace("\t", "\\t").replace("\n", "\\n").replace("\r", "\\n");
  }

  // Any method of a shared guest can depend on its @AfterClass. Publish the group first so
  // even a process killed partway through the output cannot leave an incomplete test mapped.
  private record Pending(String cls, String method, List<String> names) {}
  private final List<Pending> pending = new java.util.ArrayList<>();

  synchronized void defer(String cls, String method) {
    pending.add(new Pending(cls, method, List.copyOf(reached)));
    reached.clear();
    epoch++;
  }

  /** A null method marks shared discovery or class fixture code. */
  synchronized void finish(String cls, String method) {
    if (method != null || !reached.isEmpty()) emit(cls, method, reached);
    for (Pending test : pending) emit(test.cls, test.method, test.names);
    pending.clear();
    reached.clear();
    epoch++;
  }

  private void emit(String cls, String method, Iterable<String> names) {
    // One write, including the initial line break in case a guest left a partial line.
    StringBuilder batch = new StringBuilder("\n");
    StringBuilder refs = new StringBuilder();
    for (String name : names) {
      Integer id = ids.get(name);
      if (id == null) {
        id = ids.size();
        ids.put(name, id);
        batch.append(PREFIX).append("C\t").append(id).append('\t').append(escape(name)).append('\n');
      }
      if (refs.length() != 0) refs.append(' ');
      refs.append(id);
    }
    String key = method == null ? "G\t" + escape(cls) : "T\t" + escape(cls) + "\t" + escape(method);
    out.println(batch.append(PREFIX).append(key).append('\t').append(refs));
  }
}

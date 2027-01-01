package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import java.util.*;

/** Uses the JUnit included in the test APK. Description names and parameter values are the runner's own. */
final class GuestJUnit {
  static final String BLOCK = "Lorg/junit/runners/BlockJUnit4ClassRunner;";
  private static final String CLASS = "Ljava/lang/Class;", DESCRIPTION = "Lorg/junit/runner/Description;";
  private static final String NOTIFIER = "Lorg/junit/runner/notification/RunNotifier;", FILTER = "Lorg/junit/runner/manipulation/Filter;";
  private final Vm vm;
  private final Object runner;

  GuestJUnit(Vm vm, String kind, String test) {
    this.vm = vm;
    if (kind.equals("Lorg/junit/runners/Suite;")) {
      Object builder = vm.construct("Lorg/junit/internal/builders/AllDefaultPossibilitiesBuilder;");
      runner = vm.construct(kind, "(" + CLASS + "Lorg/junit/runners/model/RunnerBuilder;)V", vm.classObject(test), builder);
    } else runner = vm.construct(kind, "(" + CLASS + ")V", vm.classObject(test));
  }

  record Test(String owner, String name, Object description) {}

  List<Test> tests() {
    List<Test> out = new ArrayList<>();
    collect(vm.call(runner, "getDescription", "()" + DESCRIPTION), out);
    return out;
  }

  private void collect(Object description, List<Test> out) {
    List<?> children = (List<?>) vm.bridge.toHost(vm.call(description, "getChildren", "()Ljava/util/ArrayList;"), List.class);
    if (!children.isEmpty()) {
      for (Object child : children) collect(child, out);
      return;
    }
    String name = (String) vm.call(description, "getMethodName", "()Ljava/lang/String;");
    String owner = (String) vm.call(description, "getClassName", "()Ljava/lang/String;");
    if (name == null || owner == null) throw new IllegalArgumentException("runner has no test name for " + description);
    out.add(new Test(owner, name, description));
  }

  /** The JUnit filter descends through Suite and Parameterized children. A runner without filtering is
   * safe to call here only when it has exactly one leaf, or unselected tests would run as a side effect. */
  void run(String owner, String name) {
    List<Test> tests = tests();
    Test target = tests.stream().filter(t -> name.equals(t.name) && owner.equals(t.owner)).findFirst()
        .orElseThrow(() -> new IllegalArgumentException("runner no longer lists " + owner + "#" + name));
    if (tests.size() != 1) {
      if (!vm.hasMethod(runner, "filter", "(" + FILTER + ")V")) throw new UnsupportedOperationException("runner cannot select " + name);
      Object filter = vm.callStatic(FILTER, "matchMethodDescription", "(" + DESCRIPTION + ")" + FILTER, target.description);
      vm.call(runner, "filter", "(" + FILTER + ")V", filter);
    }
    Events events = new Events();
    Obj notifier = new Obj(NOTIFIER);
    notifier.data = events;
    vm.call(runner, "run", "(" + NOTIFIER + ")V", notifier);
    if (events.failure != null) throw new Vm.Thrown(events.failure);
    if (events.assumption != null) throw new Vm.Thrown(events.assumption);
    if (events.ignored) throw new Ignored();
    if (events.finished != 1 || events.started != 1) throw new AssertionError("runner did not execute exactly one test: " + name);
  }

  static final class Ignored extends RuntimeException {}

  private static final class Events implements Dynamic.Target {
    int started, finished;
    boolean ignored;
    Object failure, assumption;

    public boolean matches(String key) { return key.startsWith("fireTest"); }
    public Object call(Vm vm, String key, Object[] words) {
      switch (key.substring(0, key.indexOf('('))) {
        case "fireTestStarted" -> started++;
        case "fireTestFinished" -> finished++;
        case "fireTestFailure" -> failure = vm.call(words[1], "getException", "()Ljava/lang/Throwable;");
        case "fireTestAssumptionFailed" -> assumption = vm.call(words[1], "getException", "()Ljava/lang/Throwable;");
        case "fireTestIgnored" -> ignored = true;
        case "fireTestSuiteStarted", "fireTestSuiteFinished" -> {}
        default -> throw new UnsupportedOperationException(key);
      }
      return null;
    }
  }
}

package dev.apksim.art;

import java.util.List;
import java.util.concurrent.CopyOnWriteArrayList;

/**
 * The JUnit RunListeners of a test run: those the runner's "listener" argument names, after its onCreate had the
 * arguments. They run in the test's guest, on its instrumentation thread. A guest usually lives for one test, so its
 * listeners hear a run of that test, as under Android Test Orchestrator. A listener that throws stops hearing the run
 * and fails it.
 */
final class TestListeners {
  private static final String S = "Ljava/lang/String;", DESC = "Lorg/junit/runner/Description;";
  private static final String FAILURE = "Lorg/junit/runner/notification/Failure;", RESULT = "Lorg/junit/runner/Result;";
  private static final String LISTENER = "Lorg/junit/runner/notification/RunListener;";
  private static final String INSTRUMENTED = "Landroidx/test/internal/runner/listener/InstrumentationRunListener;";
  private static final String ANNOTATIONS = "[Ljava/lang/annotation/Annotation;";
  private static final String METHOD = "Ljava/lang/reflect/Method;";

  /** A test as its Description says it: the method's own name has no parameter suffix. */
  record Test(String owner, String name, String method) {}

  private final Vm vm;
  private Object result, suite;
  private final List<Object> active = new CopyOnWriteArrayList<>();
  /** Listeners that could not be made or threw. */
  int failures;

  private TestListeners(Vm vm) { this.vm = vm; }

  /** Null when the run names none. */
  static TestListeners create(Vm vm) {
    if (!(vm.instrumentation.argumentMap().get("listener") instanceof CharSequence names) || names.toString().isBlank()) return null;
    TestListeners all = new TestListeners(vm);
    for (String part : names.toString().split(",")) {
      String name = part.trim();
      if (name.isEmpty()) continue;
      try {
        String type = "L" + name.replace('.', '/') + ";";
        if (vm.definition(type) == null) throw new ClassNotFoundException(name);
        if (!vm.assignable(type, LISTENER)) throw new ClassCastException(name + " is not a JUnit RunListener");
        all.active.add(vm.construct(type));
      } catch (RuntimeException | ReflectiveOperationException | AssertionError e) {
        all.fail("listener " + name, e);
      }
    }
    // Let this APK's JUnit count failures, assumptions, ignored tests and elapsed time.
    // It must see testRunFinished before the report listeners read the Result.
    if (!all.active.isEmpty()) try {
      all.result = vm.construct(RESULT);
      all.active.add(0, vm.call(all.result, "createListener", "()" + LISTENER));
    } catch (RuntimeException | AssertionError e) {
      all.fail("JUnit Result", e);
    }
    System.err.println("[apksim] listeners: " + names);
    return all;
  }

  private void fail(String what, Throwable e) {
    failures++;
    java.io.StringWriter text = new java.io.StringWriter();
    java.io.PrintWriter out = new java.io.PrintWriter(text);
    if (e instanceof Vm.Thrown t) vm.stack.print(vm, t.value, out);
    else e.printStackTrace(out);
    System.err.println("[apksim] " + what + " failed: " + text.toString().stripTrailing());
  }

  /** The runner's own descriptions carry the method's annotations, which report libraries read. */
  private Object describe(Test test) {
    Object none = Interpreter.newArray(vm, ANNOTATIONS, 0);
    String type = "L" + test.owner.replace('.', '/') + ";";
    if (vm.definition(type) == null)
      return vm.callStatic(DESC, "createTestDescription", "(" + S + S + ANNOTATIONS + ")" + DESC, test.owner, test.name, none);
    Object owner = vm.classObject(type), annotations = none;
    if (test.method != null) try {
      Object method = vm.call(owner, "getMethod", "(" + S + "[Ljava/lang/Class;)" + METHOD, test.method,
          Interpreter.newArray(vm, "[Ljava/lang/Class;", 0));
      annotations = vm.call(method, "getAnnotations", "()" + ANNOTATIONS);
    } catch (Vm.Thrown e) {
      if (!vm.isInstance(e.value, "Ljava/lang/NoSuchMethodException;")) throw e; // a runner may name its tests itself
    }
    return vm.callStatic(DESC, "createTestDescription", "(Ljava/lang/Class;" + S + ANNOTATIONS + ")" + DESC, owner, test.name, annotations);
  }

  private interface Event { Object make(); }

  private void each(String method, String type, Event event) {
    if (active.isEmpty()) return;
    Object said;
    try { said = event.make(); }
    catch (RuntimeException | AssertionError e) { fail("telling the listeners of " + method, e); return; }
    for (Object listener : active) {
      try {
        if (vm.definition(INSTRUMENTED) != null && vm.assignable(vm.type(listener), INSTRUMENTED))
          vm.call(listener, "setInstrumentation", "(Landroid/app/Instrumentation;)V", vm.instrumentation.peer());
        vm.call(listener, method, "(" + type + ")V", said);
      } catch (RuntimeException | AssertionError e) {
        active.remove(listener);
        fail("listener " + vm.binaryName(vm.type(listener)), e);
      }
    }
  }

  void runStarted(String runner, List<Test> tests) {
    each("testRunStarted", DESC, () -> {
      suite = vm.callStatic(DESC, "createSuiteDescription", "(" + S + ANNOTATIONS + ")" + DESC, runner, Interpreter.newArray(vm, ANNOTATIONS, 0));
      for (Test test : tests) vm.call(suite, "addChild", "(" + DESC + ")V", describe(test));
      return suite;
    });
    suiteEvent("testSuiteStarted");
  }

  private void suiteEvent(String method) {
    // JUnit before 4.13 does not have suite callbacks.
    if (suite != null && !active.isEmpty() && vm.hasMethod(active.get(0), method, "(" + DESC + ")V"))
      each(method, DESC, () -> suite);
  }

  void runFinished() {
    suiteEvent("testSuiteFinished");
    each("testRunFinished", RESULT, () -> result);
  }
  void started(Test test) { each("testStarted", DESC, () -> describe(test)); }
  void ignored(Test test) { each("testIgnored", DESC, () -> describe(test)); }
  void finished(Test test) { each("testFinished", DESC, () -> describe(test)); }

  void failed(Test test, Throwable failure, boolean assumption) {
    each(assumption ? "testAssumptionFailure" : "testFailure", FAILURE,
        () -> vm.construct(FAILURE, "(" + DESC + "Ljava/lang/Throwable;)V", describe(test), throwable(failure)));
  }

  private Object throwable(Throwable t) {
    if (t instanceof Vm.Thrown e) return e.value;
    // A failure of the engine or of a check made outside the guest.
    return vm.construct("Ljava/lang/AssertionError;", "(Ljava/lang/Object;)V", String.valueOf(t));
  }
}

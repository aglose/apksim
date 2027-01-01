package dev.apksim;

import android.app.IInstrumentationWatcher;
import android.app.Instrumentation;
import android.content.ComponentName;
import android.os.Bundle;
import androidx.test.platform.app.InstrumentationRegistry;
import java.lang.reflect.InvocationTargetException;
import java.lang.reflect.Method;
import java.util.ArrayList;
import java.util.List;
import java.util.Map;
import java.util.concurrent.CopyOnWriteArrayList;
import org.junit.runner.Description;
import org.junit.runner.Result;
import org.junit.runner.notification.Failure;
import org.junit.runner.notification.RunListener;

/**
 * What a suite's instrumentation runner sets up before its tests, in a test run. The tests run under SimRunner, not in
 * the runner's onStart, but a runner's onCreate often prepares the run: allure-kotlin's sets the Allure lifecycle and
 * adds its JUnit listener to the "listener" argument, then calls AndroidJUnitRunner.onCreate, which starts the tests on a
 * thread of its own. So, once per process at the first test's setup (which comes ahead of its class's fixtures, if it
 * has any: {@link #wantedByFixtures}), onCreate of the run's runner ({@link SuiteRunner}) runs with the run's arguments,
 * and AndroidJUnitRunner's only keeps the arguments it was given ({@link #superOnCreate}), and then its onStart up to
 * AndroidJUnitRunner's ({@link SuiteRunner#superOnStart}), in which a device runs the tests. The listeners those arguments
 * name, and any `-e listener`, then hear the run through {@link #LISTENERS}, and the arguments the runner passed on are
 * the run's from then on ({@link #registerArguments}), both as AndroidJUnitRunner registers them. A suite whose every test
 * is ignored reaches no test setup, so its runner and listeners are not set up.
 */
public final class TestRunnerSetup {
  static final String ANDROID_JUNIT_RUNNER = "androidx.test.runner.AndroidJUnitRunner";

  /** Registered with JUnitCore by Instrument before the run; the runner's listeners join it at the first test. */
  static final Deferred LISTENERS = new Deferred();

  /** Only during the JUnit run, never while probing the runner or warming up a worker. */
  static volatile Instrument.RawListener reporter;

  static IInstrumentationWatcher watcher() {
    if (reporter == null) return null;
    return new IInstrumentationWatcher.Default() {
      @Override
      public void instrumentationStatus(ComponentName name, int code, Bundle results) {
        Instrument.RawListener raw = reporter;
        if (raw != null) raw.report(LiveInstrumentation.rawStatus(code, results));
      }
    };
  }

  private static final ThreadLocal<Bundle[]> CAPTURE = new ThreadLocal<>();
  /** The runner's onCreate has run; the first test is set up. */
  private static boolean created, done;
  private static volatile Bundle effective;

  private TestRunnerSetup() {}

  /**
   * At the start of AndroidJUnitRunner.onCreate (MethodTranslator), and of MonitoringInstrumentation's for a runner that
   * extends that one. While apksim runs the runner's own onCreate, whose super call it is, it records the arguments and the
   * method returns; otherwise (false: an instrumentation started over adb) it goes on.
   */
  public static boolean superOnCreate(Bundle arguments) {
    Bundle[] capture = CAPTURE.get();
    if (capture != null) capture[0] = arguments;
    return capture != null;
  }

  /**
   * Gives InstrumentationRegistry the run's arguments: am instrument's -e ones, or those the runner passed on once its
   * onCreate has run. The instrumentation there stays (none before the first test's setup).
   */
  static void registerArguments() {
    Bundle arguments = effective;
    if (arguments == null) {
      arguments = new Bundle();
      for (Map.Entry<String, String> e : Instrument.arguments().entrySet()) arguments.putString(e.getKey(), e.getValue());
    }
    Instrumentation instrumentation = null;
    try {
      instrumentation = InstrumentationRegistry.getInstrumentation();
    } catch (IllegalStateException none) {
      // not registered yet
    }
    InstrumentationRegistry.registerInstance(instrumentation, new Bundle(arguments));
  }

  /**
   * Whether a class's @ClassRule and @BeforeClass need the runner's onCreate to have run, for the arguments it passes on:
   * they run ahead of the first test's setup, so in the first class of a process it has not. SimRunner then sets that
   * test up ahead of them (its setUpAhead).
   */
  static boolean wantedByFixtures(Class<?> c) {
    if (done || !TestActivities.testRun() || RunnerApplication.probing || !SimRunnerBuilder.hasClassFixtures(c)) return false;
    String runner = System.getProperty("apksim.runner");
    if (runner == null || runner.equals(ANDROID_JUNIT_RUNNER)) return false;
    try {
      Class<?> own = Class.forName(runner, false, ClassLoader.getSystemClassLoader());
      return !own.getMethod("onCreate", Bundle.class).getDeclaringClass().getName().startsWith("androidx.test.runner.")
          || !own.getMethod("onStart").getDeclaringClass().getName().startsWith("androidx.test.runner.");
    } catch (ReflectiveOperationException | LinkageError e) {
      return true;  // beforeFirstTest reports it
    }
  }

  /**
   * As the first test's app starts in a process, after its providers and before its onCreate ({@link
   * SuiteRunner#startApplication}): the runner's onCreate.
   */
  static synchronized void createRunner() {
    if (created) return;
    created = true;
    if (!SuiteRunner.overrides("onCreate", Bundle.class)) return;
    SimTestStorage.ensureInstalled();
    Bundle arguments = new Bundle(InstrumentationRegistry.getArguments());
    Bundle given = new Bundle(arguments);
    Bundle[] capture = new Bundle[1];
    CAPTURE.set(capture);
    try {
      SuiteRunner.instance().onCreate(arguments);
    } catch (Throwable e) {
      LISTENERS.fail(SuiteRunner.named() + ".onCreate", e);  // on a device the instrumentation crashes
    } finally {
      CAPTURE.remove();
    }
    if (capture[0] == null) return;
    effective = new Bundle(capture[0]);
    registerArguments();
    for (String key : Instrument.SELECTORS) {
      if (java.util.Objects.equals(effective.getString(key), given.getString(key))) continue;
      System.err.println("[apksim] " + SuiteRunner.named() + ".onCreate set the argument " + key
          + ", after the tests were selected: it selects nothing (give it with -e)");
    }
  }

  /** Whether a test has been set up in this process, and the runner with it. */
  static boolean ready() {
    return done;
  }

  /**
   * At the first test's setup in a process, in the test environment: the runner's onStart, then its listeners. Not in
   * RunnerApplication's probe, which runs before the suite (and before Instrument names the runner).
   */
  static synchronized void beforeFirstTest() {
    if (done || !TestActivities.testRun() || RunnerApplication.probing) return;
    done = true;
    Bundle arguments = InstrumentationRegistry.getArguments();
    SuiteRunner.start();
    List<RunListener> listeners = new ArrayList<>();
    CharSequence names = arguments.getCharSequence("listener");
    if (names != null) {
      for (String name : names.toString().split(",")) {
        name = name.trim();
        if (name.isEmpty()) continue;
        try {
          listeners.add((RunListener) Class.forName(name, true, ClassLoader.getSystemClassLoader()).getDeclaredConstructor().newInstance());
        } catch (InvocationTargetException e) {
          LISTENERS.fail("listener " + name, e.getCause());
        } catch (ReflectiveOperationException | LinkageError | ClassCastException e) {
          LISTENERS.fail("listener " + name, e);
        }
      }
    }
    if (!listeners.isEmpty()) System.err.println("[apksim] listeners: " + names);
    LISTENERS.install(listeners);
  }

  /** Forwards the run to listeners that join late, replaying the run's start and the current test's start to them. */
  static final class Deferred extends RunListener {
    private final List<RunListener> active = new CopyOnWriteArrayList<>();
    /**
     * Listeners that threw (as JUnit does, each stops hearing the run) and setup failures: either fails the run
     * (Instrument's exit status).
     */
    final List<Throwable> failures = new CopyOnWriteArrayList<>();
    private final List<Description> ignoredBefore = new ArrayList<>();
    private final java.util.ArrayDeque<Description> openSuites = new java.util.ArrayDeque<>();
    private boolean installed;
    private Description run;
    private Description current;
    /** A test's start, held until its environment is set up (environmentReady): JUnit reports it before that. */
    private Description pendingStart;

    synchronized void install(List<RunListener> listeners) {
      installed = true;
      if (!listeners.isEmpty()) SimTestStorage.ensureInstalled();
      for (RunListener l : listeners) {
        active.add(l);
        safely(l, () -> {
          withInstrumentation(l);
          if (run != null) l.testRunStarted(run);
          for (java.util.Iterator<Description> i = openSuites.descendingIterator(); i.hasNext(); ) {
            l.testSuiteStarted(i.next());  // outermost first
          }
          for (Description d : ignoredBefore) l.testIgnored(d);
          if (current != null && pendingStart == null) l.testStarted(current);  // a held start goes out at environmentReady
        });
      }
      ignoredBefore.clear();
    }

    private interface Call {
      void run() throws Exception;
    }

    /**
     * Once a test's environment is set up (SimRunner, after the instrumentation and the test APK's context): its held
     * start goes to the listeners, so an InstrumentationRunListener reading its context there sees this test's.
     */
    synchronized void environmentReady() {
      Description d = pendingStart;
      if (d == null) return;
      pendingStart = null;
      each(l -> l.testStarted(d));
    }

    /** A held start goes out before anything else about its test, if the test ends before its environment is ready. */
    private void flushStart() {
      if (pendingStart != null) environmentReady();
    }

    private void each(ListenerCall c) {
      // Robolectric resets providers between tests and before JUnit reports a test's end: every call, a held start
      // included, goes out with Test Storage registered.
      if (!active.isEmpty()) SimTestStorage.ensureInstalled();
      for (RunListener l : active) {
        safely(l, () -> {
          withInstrumentation(l);
          c.run(l);
        });
      }
    }

    /** A setup failure (the runner's, or a listener that could not be made): the run fails, as on a device. */
    void fail(String what, Throwable e) {
      failures.add(e);
      System.err.println("[apksim] " + what + " failed: " + e);
      e.printStackTrace();
    }

    /**
     * AndroidJUnitRunner gives each InstrumentationRunListener the instrumentation (TestExecutor); here it is given
     * before every call, since Robolectric makes a new one for each test.
     */
    private static void withInstrumentation(RunListener l) throws ReflectiveOperationException {
      for (Class<?> c = l.getClass(); c != null && c != RunListener.class; c = c.getSuperclass()) {
        if (!"androidx.test.internal.runner.listener.InstrumentationRunListener".equals(c.getName())) continue;
        Method set = c.getMethod("setInstrumentation", Instrumentation.class);
        set.invoke(l, InstrumentationRegistry.getInstrumentation());
        return;
      }
    }

    private interface ListenerCall {
      void run(RunListener l) throws Exception;
    }

    private void safely(RunListener l, Call c) {
      try {
        c.run();
      } catch (Exception | LinkageError e) {
        active.remove(l);
        failures.add(e);
        System.err.println("[apksim] listener " + l.getClass().getName() + " failed and stops hearing the run: " + e);
        e.printStackTrace();
      }
    }

    @Override
    public synchronized void testRunStarted(Description d) {
      run = d;
      each(l -> l.testRunStarted(d));
    }

    @Override
    public synchronized void testRunFinished(Result r) {
      flushStart();
      each(l -> l.testRunFinished(r));
    }

    @Override
    public synchronized void testSuiteStarted(Description d) {
      openSuites.push(d);
      each(l -> l.testSuiteStarted(d));
    }

    @Override
    public synchronized void testSuiteFinished(Description d) {
      openSuites.remove(d);
      each(l -> l.testSuiteFinished(d));
    }

    @Override
    public synchronized void testStarted(Description d) {
      flushStart();
      current = d;
      pendingStart = d;
    }

    @Override
    public synchronized void testFinished(Description d) {
      flushStart();
      each(l -> l.testFinished(d));
      current = null;
    }

    @Override
    public synchronized void testFailure(Failure f) {
      flushStart();
      each(l -> l.testFailure(f));
    }

    @Override
    public synchronized void testAssumptionFailure(Failure f) {
      flushStart();
      each(l -> l.testAssumptionFailure(f));
    }

    @Override
    public synchronized void testIgnored(Description d) {
      if (!installed) {
        ignoredBefore.add(d);  // before the first test's setup: replayed when the listeners join
        return;
      }
      each(l -> l.testIgnored(d));
    }
  }
}

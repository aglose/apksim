package dev.apksim;

import java.util.List;
import org.junit.Test;
import org.junit.runner.Description;
import org.junit.runner.JUnitCore;
import org.junit.runner.Runner;
import org.junit.runner.manipulation.Filter;
import org.junit.runner.manipulation.Filterable;
import org.junit.runner.manipulation.NoTestsRemainException;
import org.junit.runner.manipulation.Sortable;
import org.junit.runner.manipulation.Sorter;
import org.junit.runner.notification.Failure;
import org.junit.runner.notification.RunListener;
import org.junit.runner.notification.RunNotifier;
import org.junit.runners.BlockJUnit4ClassRunner;
import org.junit.runners.model.FrameworkMethod;
import org.junit.runners.model.InitializationError;
import org.robolectric.RobolectricTestRunner;
import org.robolectric.internal.SandboxTestRunner;

/**
 * A test class whose {@code @RunWith} names a runner apksim does not know (TestParameterInjector, MockitoJUnitRunner,
 * Theories, a suite's own), or a plain one whose class has fixtures of its own (SimRunnerBuilder), run whole inside
 * one test environment: the runner's Application, the instrumentation and its arguments, on the main thread, as
 * SimRunner's tests are. Which tests there are and how they run stays the runner's business, so the environment
 * cannot be renewed between them as SimRunner does: the class's tests share one Application and its data, as all
 * tests of a device's run do. The activities a test leaves open are finished after it.
 */
final class SimForeignRunner extends Runner implements Filterable, Sortable {
  /** The runner whose tests are running in the environment made for them, or null. */
  private static volatile SimForeignRunner running;

  private final Class<?> testClass;
  private final Runner own;
  private final Environment environment;
  private RunNotifier notifier;
  private boolean entered;

  SimForeignRunner(Class<?> testClass, Runner own) throws InitializationError {
    this.testClass = testClass;
    this.own = own;
    this.environment = new Environment();
  }

  /** Whether the tests of a runner of this kind are running now: a SimRunner run by them must not set up another. */
  static boolean inside() {
    return running != null;
  }

  @Override
  public Description getDescription() {
    return own.getDescription();
  }

  @Override
  public int testCount() {
    return own.testCount();
  }

  /** Whether the runner drops tests when asked; one that does not runs as a whole. */
  boolean filters() {
    return own instanceof org.junit.runner.manipulation.Filterable;
  }

  @Override
  public void filter(Filter filter) throws NoTestsRemainException {
    filter.apply(own);
  }

  @Override
  public void sort(Sorter sorter) {
    sorter.apply(own);
  }

  @Override
  public void run(RunNotifier notifier) {
    if (inside()) {  // (a runner within such a runner)
      own.run(notifier);
      return;
    }
    this.notifier = notifier;
    entered = false;
    JUnitCore core = new JUnitCore();
    environment.of = this;
    for (Failure f : core.run(environment).getFailures()) {
      if (f.getException() instanceof org.junit.runner.notification.StoppedByUserException stop) throw stop;
      if (entered) {
        notifier.fireTestFailure(new Failure(getDescription(), f.getException()));  // its teardown, or the runner itself
      } else {
        SimParameterized.eachTest(this, notifier, f.getException(), false);  // no environment (Application.onCreate threw)
      }
    }
  }

  /** In the environment, on the main thread: the class's own runner. */
  private void runInside() {
    entered = true;
    // First and last to hear, so around every other listener: what SimRunner does at a test's start and end.
    RunListener atStart = new RunListener() {
      @Override
      public void testStarted(Description d) {
        TestRunnerSetup.LISTENERS.environmentReady();  // it is: the run's listeners need not wait for this test's
        Class<?> c = d.getTestClass() != null ? d.getTestClass() : testClass;  // (a suite of the runner's own has other classes)
        SystemLimits.testRunning(d.getMethodName() == null ? d.getDisplayName()
            : c.getSimpleName() + "_" + d.getMethodName());  // as Robolectric names a SimRunner's
      }
    };
    RunListener atEnd = new RunListener() {
      @Override
      public void testFinished(Description d) {
        TestActivities.finishLeftOpen();
      }
    };
    notifier.addListener(atStart);
    notifier.addFirstListener(atEnd);
    running = this;
    SystemLimits.testRunning(testClass.getSimpleName());  // until its first test: @BeforeClass
    try {
      own.run(notifier);
    } finally {
      running = null;
      notifier.removeListener(atStart);
      notifier.removeListener(atEnd);
    }
  }

  /**
   * A SimRunner made only once such a runner runs (one that delegates to AndroidJUnit4 in its run method): its tests, in
   * the environment there is. A second one cannot be set up from inside the first, whose main thread this is.
   */
  static void runHere(SimRunner r, RunNotifier notifier) {
    try {
      BlockJUnit4ClassRunner plain = new BlockJUnit4ClassRunner(r.getTestClass().getJavaClass());
      List<Description> keep = r.getDescription().getChildren();
      plain.filter(new Filter() {
        @Override
        public boolean shouldRun(Description d) {
          return !d.isTest() || keep.contains(d);
        }

        @Override
        public String describe() {
          return "the tests of " + r.getDescription();
        }
      });
      plain.run(notifier);
    } catch (InitializationError | NoTestsRemainException e) {
      notifier.fireTestFailure(new Failure(r.getDescription(), e));
    }
  }

  /** The environment: a SimRunner with one test, which runs the class's runner. */
  private static final class Environment extends SimRunner {
    private SimForeignRunner of;

    Environment() throws InitializationError {
      super(Body.class);
    }

    @Override
    Class<?> testedClass() {
      return of.testClass;
    }

    /** Not SimRunner's, whose failure bundles are about a test's own body. */
    @Override
    protected SandboxTestRunner.HelperTestRunner getHelperTestRunner(Class<?> bootstrapped) throws InitializationError {
      return new RobolectricTestRunner.HelperTestRunner(bootstrapped) {
        @Override
        protected org.junit.runners.model.Statement methodInvoker(FrameworkMethod method, Object test) {
          ((Body) test).of = of;
          return super.methodInvoker(method, test);
        }
      };
    }
  }

  /** Public, as JUnit asks of a test class. */
  public static final class Body {
    private SimForeignRunner of;

    @Test
    public void tests() {
      of.runInside();
    }
  }
}

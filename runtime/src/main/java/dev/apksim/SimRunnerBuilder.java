package dev.apksim;

import java.util.Set;
import org.junit.Test;
import org.junit.internal.builders.AnnotatedBuilder;
import org.junit.internal.builders.IgnoredClassRunner;
import org.junit.internal.builders.SuiteMethodBuilder;
import org.junit.internal.runners.JUnit38ClassRunner;
import org.junit.runner.RunWith;
import org.junit.runner.Runner;
import org.junit.runners.BlockJUnit4ClassRunner;
import org.junit.runners.JUnit4;
import org.junit.runners.Parameterized;
import org.junit.runners.model.RunnerBuilder;
import org.junit.runners.model.TestClass;

/**
 * Which JUnit runner a test class gets in a test run (what AndroidJUnitRunner's AndroidRunnerBuilder decides on a
 * device). On a device every runner runs inside the instrumentation. Here only {@link SimRunner} sets a test environment
 * up, so a class left to JUnit's own runner saw what the test before it had left: after RunnerApplication's probe, a
 * plain android.app.Application instead of the one the suite's runner asks for (issue 1206: Hilt tests under
 * {@code @RunWith(JUnit4.class)}). So JUnit's plain runners become a SimRunner, and any other runs in an environment
 * made for it ({@link SimForeignRunner}).
 *
 * <p>A suite's classes ({@code @RunWith(Suite.class)}, Enclosed) are asked for here too, so they get the same.
 */
final class SimRunnerBuilder extends RunnerBuilder {
  /**
   * Runners that do no more than SimRunner does for a class. The last is androidx.test's, which a class can name itself;
   * its two AndroidJUnit4 ask android.junit.runner (Instrument) and so make a SimRunner by themselves.
   */
  private static final Set<String> PLAIN = Set.of(JUnit4.class.getName(), BlockJUnit4ClassRunner.class.getName(),
      "androidx.test.internal.runner.junit4.AndroidJUnit4ClassRunner");

  @Override
  public Runner runnerForClass(Class<?> c) throws Throwable {
    // Reported ignored without building it or its parameters, whatever its runner.
    if (c.isAnnotationPresent(org.junit.Ignore.class)) return new IgnoredClassRunner(c);
    RunWith with = c.getAnnotation(RunWith.class);
    if (with == null) return withoutRunWith(c);
    if (PLAIN.contains(with.value().getName())) return new SimRunner(c);
    if (with.value() == Parameterized.class) {
      try {
        return new SimParameterized(c);
      } catch (org.junit.internal.AssumptionViolatedException a) {
        // An assumption in @Parameters skips the class, as JUnit's Parameterized reports it, rather than failing it.
        return SimParameterized.assumptionFailed(c, a);
      }
    }
    int before = SimRunner.made();
    Runner own = new AnnotatedBuilder(this).runnerForClass(c);
    // One that made SimRunners (androidx.test.ext.junit's AndroidJUnit4, a suite of our runners) has its environments.
    return own == null || SimRunner.made() != before ? own : new SimForeignRunner(c, own);
  }

  /** An Android runner, as AndroidJUnitRunner gives it; a suite may also name JUnit 3 classes and suite() methods. */
  private static Runner withoutRunWith(Class<?> c) throws Throwable {
    boolean junit3 = junit.framework.TestCase.class.isAssignableFrom(c);
    SuiteMethodBuilder suites = new SuiteMethodBuilder();
    if ((junit3 || suites.hasSuiteMethod(c)) && new TestClass(c).getAnnotatedMethods(Test.class).isEmpty()) {
      return new SimForeignRunner(c, suites.hasSuiteMethod(c) ? suites.runnerForClass(c) : new JUnit38ClassRunner(c));
    }
    return new SimRunner(c);
  }
}

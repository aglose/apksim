package dev.apksim;

import java.io.ByteArrayOutputStream;
import java.io.PrintStream;
import java.nio.charset.StandardCharsets;
import java.util.List;
import org.junit.AfterClass;
import org.junit.BeforeClass;
import org.junit.Ignore;
import org.junit.Test;
import org.junit.internal.builders.IgnoredClassRunner;
import org.junit.runner.Description;
import org.junit.runner.JUnitCore;
import org.junit.runner.Result;
import org.junit.runner.RunWith;
import org.junit.runner.Runner;
import org.junit.runner.manipulation.Filter;
import org.junit.runners.BlockJUnit4ClassRunner;
import org.junit.runners.Parameterized;

/**
 * Checks {@link Instrument#runners(List)} for class-level {@link Ignore} handling on a plain JVM: an ignored class
 * without {@code @RunWith} must stay on JUnit's {@link IgnoredClassRunner} path instead of entering {@link SimRunner},
 * alongside ignored {@code @RunWith} and {@code @RunWith(Parameterized.class)} classes, while non-ignored classes
 * without {@code @RunWith} still select {@link SimRunner}. Exits 1 on any failure.
 */
public final class InstrumentRunnersCheck {
  private InstrumentRunnersCheck() {}

  private static int failed;

  private static void check(boolean ok, String what) {
    System.out.println((ok ? "  ok    " : "  FAIL  ") + what);
    if (!ok) failed++;
  }

  private static int statusCount(String out, int code) {
    String needle = "INSTRUMENTATION_STATUS_CODE: " + code;
    int count = 0;
    for (String line : out.split("\n")) {
      if (line.equals(needle)) count++;
    }
    return count;
  }

  private static String runWithRaw(Runner runner, Result[] outResult) {
    ByteArrayOutputStream bytes = new ByteArrayOutputStream();
    PrintStream ps = new PrintStream(bytes, true, StandardCharsets.UTF_8);
    Instrument.RawListener raw = new Instrument.RawListener(ps, "androidx.test.runner.AndroidJUnitRunner");
    JUnitCore core = new JUnitCore();
    core.addListener(raw);
    Result r = core.run(runner);
    raw.finish(r, r.getRunTime());
    outResult[0] = r;
    return bytes.toString(StandardCharsets.UTF_8);
  }

  private static String listWithRaw(Description description, boolean includeIgnored) {
    ByteArrayOutputStream bytes = new ByteArrayOutputStream();
    PrintStream ps = new PrintStream(bytes, true, StandardCharsets.UTF_8);
    Instrument.RawListener raw = new Instrument.RawListener(ps, "androidx.test.runner.AndroidJUnitRunner");
    Instrument.list(description, raw, includeIgnored);
    raw.finish(new Result(), 0);
    return bytes.toString(StandardCharsets.UTF_8);
  }

  @Ignore("ignored on purpose")
  public static class IgnoredPlainClassTest {
    @BeforeClass
    public static void beforeClass() {
      throw new AssertionError("@BeforeClass ran on an @Ignore'd class");
    }

    @Test
    public void wouldFail() {
      throw new AssertionError("@Test ran on an @Ignore'd class");
    }

    @AfterClass
    public static void afterClass() {
      throw new AssertionError("@AfterClass ran on an @Ignore'd class");
    }
  }

  @Ignore("ignored on purpose")
  @RunWith(BlockJUnit4ClassRunner.class)
  public static class IgnoredRunWithClassTest {
    @Test
    public void wouldFail() {
      throw new AssertionError("@Test ran on an @Ignore'd @RunWith class");
    }
  }

  @Ignore("ignored on purpose")
  @RunWith(Parameterized.class)
  public static class IgnoredParameterizedClassTest {
    @Parameterized.Parameters
    public static List<Object[]> params() {
      throw new AssertionError("@Parameters ran on an @Ignore'd Parameterized class");
    }

    @Test
    public void wouldFail() {
      throw new AssertionError("@Test ran on an @Ignore'd Parameterized class");
    }
  }

  public static class PlainNonIgnoredClassTest {
    @Test
    public void passes() {}
  }

  private static void checkIgnoredRunner(Class<?> cls, String label) throws Exception {
    Runner runner = Instrument.runners(List.of(cls)).get(0);
    check(runner instanceof IgnoredClassRunner, label + ": uses IgnoredClassRunner (got " + runner.getClass().getName() + ")");
    if (!(runner instanceof IgnoredClassRunner)) return;

    Result[] holder = new Result[1];
    String out = runWithRaw(runner, holder);
    Result r = holder[0];
    check(r.getIgnoreCount() == 1 && r.getRunCount() == 0 && r.getFailureCount() == 0,
        label + ": 1 ignored, 0 run, 0 failed (got ignore=" + r.getIgnoreCount()
            + " run=" + r.getRunCount() + " fail=" + r.getFailureCount() + ")");
    check(statusCount(out, -3) == 1 && statusCount(out, 0) == 0 && statusCount(out, -2) == 0,
        label + ": RawListener emits status -3 once");

    String listedIgnored = listWithRaw(runner.getDescription(), true);
    check(statusCount(listedIgnored, -3) == 1 && statusCount(listedIgnored, 0) == 0,
        label + ": listing with apksimListIgnored=true emits -3");
    String listedDefault = listWithRaw(runner.getDescription(), false);
    check(statusCount(listedDefault, 0) == 1 && statusCount(listedDefault, -3) == 0,
        label + ": listing with apksimListIgnored=false emits 0");

    String name = cls.getName();
    Filter only = Instrument.methodFilter(name, null);
    Filter drop = Instrument.methodFilter(null, name);
    check(only.shouldRun(runner.getDescription()) && !drop.shouldRun(runner.getDescription()),
        label + ": class/notClass filter selects and excludes it");
  }

  public static void main(String[] args) throws Exception {
    System.out.println("== class-level @Ignore without @RunWith");
    checkIgnoredRunner(IgnoredPlainClassTest.class, "IgnoredPlainClassTest");

    System.out.println("== class-level @Ignore with @RunWith");
    checkIgnoredRunner(IgnoredRunWithClassTest.class, "IgnoredRunWithClassTest");

    System.out.println("== class-level @Ignore with @RunWith(Parameterized.class)");
    checkIgnoredRunner(IgnoredParameterizedClassTest.class, "IgnoredParameterizedClassTest");

    System.out.println("== non-ignored class without @RunWith");
    Runner plain = Instrument.runners(List.of(PlainNonIgnoredClassTest.class)).get(0);
    check(plain instanceof SimRunner, "PlainNonIgnoredClassTest: uses SimRunner (got " + plain.getClass().getName() + ")");

    if (failed != 0) {
      System.err.println("InstrumentRunnersCheck: " + failed + " check(s) failed");
      System.exit(1);
    }
    System.out.println("InstrumentRunnersCheck: all checks passed");
  }
}

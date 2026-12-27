package dev.apksim;

import java.io.ByteArrayOutputStream;
import java.io.PrintStream;
import java.lang.annotation.Inherited;
import java.lang.annotation.Retention;
import java.lang.annotation.RetentionPolicy;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.List;
import java.util.Map;
import java.util.stream.Collectors;
import org.junit.AfterClass;
import org.junit.BeforeClass;
import org.junit.Ignore;
import org.junit.Test;
import org.junit.internal.builders.IgnoredClassRunner;
import org.junit.runner.Description;
import org.junit.runner.JUnitCore;
import org.junit.runner.Request;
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
 * without {@code @RunWith} still select {@link SimRunner}. And that no runner is left outside a test environment
 * (issue 1206): JUnit's plain ones become a SimRunner, also in a suite, any other gets a {@link SimForeignRunner}, which
 * filters as its own runner does. And that {@code -e annotation} and {@code notAnnotation} keep the tests
 * AndroidJUnitRunner would (issue 1308). Exits 1 on any failure.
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

  @RunWith(org.junit.runners.JUnit4.class)
  public static class JUnit4ClassTest {
    @Test
    public void passes() {}
  }

  /** @RunWith is inherited. */
  public static class InheritedJUnit4ClassTest extends JUnit4ClassTest {}

  /** One environment for its fixtures and its tests: a SimRunner makes the tests' after @BeforeClass ran. */
  @RunWith(org.junit.runners.JUnit4.class)
  public static class JUnit4BeforeClassTest {
    @BeforeClass
    public static void beforeClass() {}

    @Test
    public void passes() {}
  }

  @RunWith(BlockJUnit4ClassRunner.class)
  public static class BlockClassRuleTest {
    @org.junit.ClassRule
    public static final org.junit.rules.TestRule RULE = (base, d) -> base;

    @Test
    public void passes() {}
  }

  /** As above, but its fixture is the base class's. */
  public static class InheritedBeforeClassTest extends JUnit4BeforeClassTest {}

  public static class OwnRunner extends BlockJUnit4ClassRunner {
    public OwnRunner(Class<?> c) throws org.junit.runners.model.InitializationError {
      super(c);
    }
  }

  @RunWith(OwnRunner.class)
  public static class OwnRunnerClassTest {
    @Test
    public void passes() {}

    @Test
    public void passesToo() {}
  }

  public static class JUnit3ClassTest extends junit.framework.TestCase {
    public void testPasses() {}
  }

  @RunWith(org.junit.runners.Suite.class)
  @org.junit.runners.Suite.SuiteClasses({
    PlainNonIgnoredClassTest.class, JUnit4ClassTest.class, OwnRunnerClassTest.class, JUnit3ClassTest.class, IgnoredPlainClassTest.class
  })
  public static class SuiteClassTest {}

  /** A class no runner can be made for. */
  public static class TwoConstructorsTest {
    public TwoConstructorsTest() {}

    public TwoConstructorsTest(int unused) {}

    @Test
    public void wouldPass() {}
  }

  private static void checkRunner(Runner r, Class<? extends Runner> want, String label) {
    check(r.getClass() == want, label + ": " + want.getSimpleName() + " (got " + r.getClass().getName() + ")");
  }

  /** A suite's runners, which it keeps to itself. */
  private static final class Children extends org.junit.runners.Suite {
    Children() throws org.junit.runners.model.InitializationError {
      super(SuiteClassTest.class, new SimRunnerBuilder());
    }

    List<Runner> all() {
      return getChildren();
    }
  }

  private static void checkOtherRunners() throws Exception {
    List<Runner> r = Instrument.runners(List.of(JUnit4ClassTest.class, InheritedJUnit4ClassTest.class,
        OwnRunnerClassTest.class, SuiteClassTest.class, TwoConstructorsTest.class, JUnit4BeforeClassTest.class,
        BlockClassRuleTest.class, InheritedBeforeClassTest.class));
    checkRunner(r.get(0), SimRunner.class, "@RunWith(JUnit4.class)");
    checkRunner(r.get(1), SimRunner.class, "an inherited @RunWith(JUnit4.class)");
    checkRunner(r.get(2), SimForeignRunner.class, "a runner of the suite's own");
    checkRunner(r.get(3), org.junit.runners.Suite.class, "@RunWith(Suite.class)");
    checkRunner(r.get(4), org.junit.internal.runners.ErrorReportingRunner.class, "a class without a runner fails by itself");
    checkRunner(r.get(5), SimForeignRunner.class, "@RunWith(JUnit4.class) with @BeforeClass");
    checkRunner(r.get(6), SimForeignRunner.class, "@RunWith(BlockJUnit4ClassRunner.class) with @ClassRule");
    checkRunner(r.get(7), SimForeignRunner.class, "@RunWith(JUnit4.class) with an inherited @BeforeClass");
    List<Runner> children = new Children().all();
    checkRunner(children.get(0), SimRunner.class, "in a suite, a class without @RunWith");
    checkRunner(children.get(1), SimRunner.class, "in a suite, @RunWith(JUnit4.class)");
    checkRunner(children.get(2), SimForeignRunner.class, "in a suite, a runner of the suite's own");
    checkRunner(children.get(3), SimForeignRunner.class, "in a suite, a JUnit 3 class");
    checkRunner(children.get(4), IgnoredClassRunner.class, "in a suite, an ignored class");

    Runner own = r.get(2);
    check(own.testCount() == 2, "a runner of the suite's own: 2 tests (got " + own.testCount() + ")");
    Instrument.methodFilter(OwnRunnerClassTest.class.getName() + "#passes", null).apply(own);
    check(own.testCount() == 1 && own.getDescription().getChildren().get(0).getMethodName().equals("passes"),
        "a runner of the suite's own: -e class A#m leaves that one (got " + own.getDescription().getChildren() + ")");
  }

  @Retention(RetentionPolicy.RUNTIME)
  public @interface Slow {}

  @Inherited
  @Retention(RetentionPolicy.RUNTIME)
  public @interface Device {}

  @Device
  public static class DeviceBaseTest {}

  public static class AnnotatedTest extends DeviceBaseTest {
    @Test
    public void quick() {}

    @Slow
    @Test
    public void slow() {}
  }

  @Slow
  public static class SlowClassTest {
    @Test
    public void passes() {}
  }

  /** The tests of the three classes above that {@code -e annotation} and {@code notAnnotation} keep, by name. */
  private static String kept(String annotation, String notAnnotation) {
    Filter filter = Instrument.annotationFilter(annotation, notAnnotation);
    List<String> out = new ArrayList<>();
    List<Class<?>> classes = List.of(AnnotatedTest.class, SlowClassTest.class, PlainNonIgnoredClassTest.class);
    for (Runner r : Instrument.runners(classes)) {
      for (Description d : r.getDescription().getChildren()) {
        if (filter == null || filter.shouldRun(d)) out.add(d.getTestClass().getSimpleName() + "#" + d.getMethodName());
      }
    }
    out.sort(null);
    return String.join(" ", out);
  }

  private static void checkKept(String annotation, String notAnnotation, String want) {
    String got = kept(annotation, notAnnotation);
    check(got.equals(want), "-e annotation " + annotation + " -e notAnnotation " + notAnnotation + ": " + got);
  }

  private static void checkAnnotations() {
    String slow = Slow.class.getName();
    String device = Device.class.getName();
    String all = "AnnotatedTest#quick AnnotatedTest#slow PlainNonIgnoredClassTest#passes SlowClassTest#passes";
    checkKept(null, null, all);
    checkKept(slow, null, "AnnotatedTest#slow SlowClassTest#passes");
    checkKept(null, slow, "AnnotatedTest#quick PlainNonIgnoredClassTest#passes");
    checkKept(device, null, "AnnotatedTest#quick AnnotatedTest#slow");  // (@Inherited, from the superclass)
    checkKept(slow + "," + device, null, "AnnotatedTest#slow");  // every one of them
    checkKept(null, slow + "," + device, "PlainNonIgnoredClassTest#passes");  // none of them
    checkKept(slow, device, "SlowClassTest#passes");
    checkKept("no.such.Annotation", null, all);  // AndroidJUnitRunner logs it and adds no filter
    checkKept("no.such.Annotation," + slow, null, "AnnotatedTest#slow SlowClassTest#passes");
    checkKept("java.lang.String", null, "");  // a class that is no annotation: nothing carries it
  }

  @RunWith(DelegatingRunner.class)
  public static class DelegatingTest {}

  /** A non-Filterable runner may report a child under a different class from its own. */
  public static class DelegatingRunner extends Runner {
    public DelegatingRunner(Class<?> ignored) {}

    @Override
    public Description getDescription() {
      Description suite = Description.createSuiteDescription(DelegatingTest.class);
      suite.addChild(Description.createTestDescription("example.Delegated", "canFail"));
      return suite;
    }

    @Override
    public void run(org.junit.runner.notification.RunNotifier notifier) {
      throw new AssertionError("listing should not run tests");
    }
  }

  private static void checkDelegatedSelection() throws Exception {
    String own = DelegatingTest.class.getName();
    String good = PlainNonIgnoredClassTest.class.getName();
    List<Class<?>> both = List.of(DelegatingTest.class, PlainNonIgnoredClassTest.class);
    checkSelected(List.of(DelegatingTest.class), Map.of("class", own), "Delegated#canFail");
    checkSelected(both, Map.of("class", own + "," + good), "Delegated#canFail PlainNonIgnoredClassTest#passes");
    checkSelected(both, Map.of("class", good), "PlainNonIgnoredClassTest#passes");
    checkSelected(both, Map.of("notClass", own), "PlainNonIgnoredClassTest#passes");
    checkSelected(List.of(DelegatingTest.class), Map.of("class", own, "annotation", Slow.class.getName()), "");
  }

  /** An annotated class that no runner can be made for: its one test is JUnit's initializationError. */
  @Slow
  public static class SlowBrokenTest {
    public SlowBrokenTest() {}

    public SlowBrokenTest(int unused) {}

    @Test
    public void wouldPass() {}
  }

  /** The tests {@link Instrument#select} leaves of [classes] for these arguments (listed: a SimRunner needs Android). */
  private static void checkSelected(List<Class<?>> classes, Map<String, String> args, String want) throws Exception {
    Request request = Instrument.select(Instrument.runners(classes), args);
    String got = request == null ? "" : leafNames(request.getRunner().getDescription(), new ArrayList<>()).stream()
        .sorted().collect(Collectors.joining(" "));
    check(got.equals(want), "-e " + args + " on " + classes.stream().map(Class::getSimpleName).toList() + ": " + got);
  }

  private static List<String> leafNames(Description d, List<String> out) {
    if (d.isTest()) {
      out.add(d.getClassName().replaceAll(".*[.$]", "") + "#" + d.getMethodName());
    } else {
      for (Description c : d.getChildren()) leafNames(c, out);
    }
    return out;
  }

  /** A class that cannot run is dropped by the filters as its tests would be (AndroidX's AbstractFilter). */
  private static void checkExcludedErrors() throws Exception {
    String slow = Slow.class.getName();
    List<Class<?>> broken = List.of(SlowBrokenTest.class, PlainNonIgnoredClassTest.class);
    String plain = "PlainNonIgnoredClassTest#passes";
    String error = "SlowBrokenTest#initializationError";
    checkSelected(broken, Map.of("notAnnotation", slow), plain);
    checkSelected(broken, Map.of("annotation", Device.class.getName()), "");
    checkSelected(broken, Map.of("annotation", slow), error);
    checkSelected(broken, Map.of("notClass", SlowBrokenTest.class.getName()), plain);
    // A method asked for keeps its class's error, as AndroidX's method filter does; the others still drop it.
    String method = SlowBrokenTest.class.getName() + "#wouldPass";
    String both = method + "," + PlainNonIgnoredClassTest.class.getName();
    checkSelected(broken, Map.of("class", method), error);
    checkSelected(broken, Map.of("class", both), plain + " " + error);
    checkSelected(broken, Map.of("class", both, "notClass", SlowBrokenTest.class.getName()), plain);
    checkSelected(broken, Map.of("class", both, "notAnnotation", slow), plain);
    checkSelected(broken, Map.of("class", method, "annotation", Device.class.getName()), "");
  }

  /** No class found (-e package no.such): a run of no tests whichever filter comes with it, as on a device. */
  private static void checkNoClasses() throws Exception {
    String slow = Slow.class.getName();
    checkSelected(List.of(), Map.of(), "");
    checkSelected(List.of(), Map.of("annotation", slow), "");
    checkSelected(List.of(), Map.of("notAnnotation", slow), "");
  }

  /** An -e class that matches nothing still fails beside -e annotation; one that matches leaves no test, and no error. */
  private static void checkUnmatchedSelection() throws Exception {
    String slow = Slow.class.getName();
    String plain = PlainNonIgnoredClassTest.class.getName();
    String none = "Filter#initializationError";  // (JUnit's "No tests found matching ...")
    // (no class of that name is found, so there is no runner for it)
    checkSelected(List.of(), Map.of("class", "no.such.Typo", "annotation", slow), none);
    checkSelected(List.of(PlainNonIgnoredClassTest.class), Map.of("class", plain + "#typo", "annotation", slow), none);
    checkSelected(List.of(PlainNonIgnoredClassTest.class), Map.of("class", plain, "annotation", slow), "");
  }

  private static void checkUnsupportedSelectors() {
    PrintStream err = System.err;
    ByteArrayOutputStream bytes = new ByteArrayOutputStream();
    System.setErr(new PrintStream(bytes, true, StandardCharsets.UTF_8));
    Filter filter;
    try {
      filter = Instrument.selectionFilter(Map.of("size", "small", "filter", "a.F", "tests_regex", "x", "testFile", "f",
          "notTestFile", "g", "runnerBuilder", "a.B", "class", "a.C", "debug", "false"));
    } finally {
      System.setErr(err);
    }
    String said = bytes.toString(StandardCharsets.UTF_8);
    for (String key : List.of("size", "filter", "tests_regex", "testFile", "notTestFile", "runnerBuilder")) {
      String line = "[apksim] -e " + key + " is not supported and filters nothing";
      check(said.contains(line), "-e " + key + " is named on stderr");
    }
    long lines = said.lines().count();
    check(filter == null && lines == 6, "no filter, and no line for another argument (got " + lines + ")");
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
    ByteArrayOutputStream bytes = new ByteArrayOutputStream();
    PrintStream ps = new PrintStream(bytes, true, StandardCharsets.UTF_8);
    Instrument.RawListener raw = new Instrument.RawListener(ps, "androidx.test.runner.AndroidJUnitRunner");
    ps.print("partial-line");
    raw.ahead(" p.C\tm");
    ps.print("partial-line");
    raw.ahead("");
    ps.print("partial-line");
    Instrument.list(Description.createTestDescription("p.C", "m"), raw, false);
    String lines = bytes.toString(StandardCharsets.UTF_8);
    check(lines.contains("partial-line\nINSTRUMENTATION_APKSIM_AHEAD: p.C\tm\n")
        && lines.contains("partial-line\nINSTRUMENTATION_APKSIM_AHEAD:\n")
        && lines.contains("partial-line\nINSTRUMENTATION_STATUS: class=p.C\n"),
        "partial lines do not hide either setup marker or the first listed test");

    System.out.println("== class-level @Ignore without @RunWith");
    checkIgnoredRunner(IgnoredPlainClassTest.class, "IgnoredPlainClassTest");

    System.out.println("== class-level @Ignore with @RunWith");
    checkIgnoredRunner(IgnoredRunWithClassTest.class, "IgnoredRunWithClassTest");

    System.out.println("== class-level @Ignore with @RunWith(Parameterized.class)");
    checkIgnoredRunner(IgnoredParameterizedClassTest.class, "IgnoredParameterizedClassTest");

    System.out.println("== non-ignored class without @RunWith");
    Runner plain = Instrument.runners(List.of(PlainNonIgnoredClassTest.class)).get(0);
    check(plain instanceof SimRunner, "PlainNonIgnoredClassTest: uses SimRunner (got " + plain.getClass().getName() + ")");

    System.out.println("== other runners");
    checkOtherRunners();

    System.out.println("== -e annotation and notAnnotation");
    checkAnnotations();
    checkExcludedErrors();
    checkDelegatedSelection();
    checkUnmatchedSelection();
    checkNoClasses();

    System.out.println("== selection arguments that are not supported");
    checkUnsupportedSelectors();

    if (failed != 0) {
      System.err.println("InstrumentRunnersCheck: " + failed + " check(s) failed");
      System.exit(1);
    }
    System.out.println("InstrumentRunnersCheck: all checks passed");
  }
}

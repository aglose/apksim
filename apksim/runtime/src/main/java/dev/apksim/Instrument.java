package dev.apksim;

import java.io.ByteArrayInputStream;
import java.io.InputStream;
import java.io.PrintStream;
import java.io.PrintWriter;
import java.io.StringWriter;
import java.lang.annotation.Annotation;
import java.lang.reflect.Method;
import java.nio.charset.StandardCharsets;
import java.nio.file.Path;
import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.zip.ZipFile;
import javax.xml.parsers.DocumentBuilderFactory;
import org.junit.Test;
import org.junit.runner.Description;
import org.junit.runner.JUnitCore;
import org.junit.runner.Request;
import org.junit.runner.Result;
import org.junit.runner.Runner;
import org.junit.runner.manipulation.Filter;
import org.junit.runner.notification.Failure;
import org.junit.runner.notification.RunListener;
import org.w3c.dom.Element;
import org.w3c.dom.NodeList;

/**
 * Runs a test APK (an app's androidTest build) against the app, as {@code am instrument -w -r} does on a device:
 * the test APK's classes join the app's in this one process and its JUnit tests run, reported in am instrument's raw
 * format on stdout.
 *
 * <p>Tests run the way Robolectric runs androidx.test tests: the test body on the Android main thread, with Espresso
 * and ActivityScenario served by Robolectric's in-process implementations, and a simulated clock that jumps ahead
 * whenever the main thread is idle. So nothing is drawn in a window and no test waits for real time. The test APK's
 * instrumentation class (AndroidJUnitRunner or a subclass) is the tests' instrumentation ({@link SuiteRunner}), but does
 * not run them; each test class runs under {@link SimRunner}. Arguments are am instrument's {@code -e} ones: class,
 * notClass, package, notPackage, annotation, notAnnotation and log (list the tests without running them), and numShards/shardIndex
 * (AndroidJUnitRunner's sharding: a test runs in shard {@code abs(description.hashCode() % numShards)}, so N processes
 * given 0..N-1 run every test exactly once).
 * A name of {@code -e class} that matches no test is one failed test of its own ({@link Unmatched}).
 */
final class Instrument {
  /** Library code a test APK carries, never searched for tests (AndroidJUnitRunner skips most of these too). */
  private static final String[] LIBRARIES = {
    "android.", "androidx.", "kotlin.", "kotlinx.", "junit.", "org.junit.", "org.hamcrest.", "com.google.", "org.jetbrains.",
    "org.intellij.", "javax.", "dagger.", "hilt_aggregated_deps.", "org.mockito.", "io.mockk.", "net.bytebuddy.", "org.objenesis.",
    "okhttp3.", "okio.", "com.squareup.", "org.jacoco.", "org.checkerframework.", "_COROUTINE.",
  };

  /** AndroidJUnitRunner's other arguments that select tests, none of which apksim reads. */
  private static final String[] UNSUPPORTED_SELECTORS = {
    "size", "filter", "tests_regex", "testFile", "notTestFile", "runnerBuilder",
  };

  /** Every argument of AndroidJUnitRunner that selects tests (TestRunnerSetup names those a runner's onCreate sets). */
  static final String[] SELECTORS = {
    "class", "notClass", "package", "notPackage", "annotation", "notAnnotation", "numShards", "shardIndex",
    "size", "filter", "tests_regex", "testFile", "notTestFile", "runnerBuilder",
  };

  private Instrument() {}

  static int run(Path testApk, AppClasses app) throws Exception {
    String[] instr = instrumentation(testApk);
    String pkg = System.getProperty("apksim.package");
    if (!pkg.equals(instr[1])) {
      System.err.printf("[apksim] %s targets %s, not %s%n", testApk.getFileName(), instr[1], pkg);
      return 2;
    }
    AppClasses tests = AppClasses.installTest(testApk, app);
    if (Prepare.requested()) Prepare.beside(app, tests);  // (a listing, -e log true or a worker's: Main ran any other --prepare itself)
    // For each test's InstrumentationRegistry.getInstrumentation().getContext(): the test APK's own (SimRunner).
    System.setProperty("apksim.testApk", testApk.toAbsolutePath().toString());
    System.setProperty("apksim.testPackage", testPackage(testApk));
    // @RunWith(AndroidJUnit4.class) hands each class to the runner this names (it would pick Robolectric's own).
    System.setProperty("android.junit.runner", SimRunner.class.getName());
    // What Host's annotations ask for, for test classes that carry none.
    System.setProperty("robolectric.graphicsMode", "NATIVE");
    System.setProperty("robolectric.sqliteMode", "NATIVE");
    System.setProperty("robolectric.conscryptMode", "OFF");
    System.setProperty("robolectric.looperMode", System.getProperty("apksim.looperMode", "PAUSED"));
    // A window gets the size it asks for, as from a device's window manager, not the whole display: a Compose Dialog
    // (WRAP_CONTENT) was measured at its own width and then again at the display's on every traversal, so Compose
    // never settled its layout and its tests never got idle.
    System.setProperty("robolectric.windowManager.useRequestedSize", "true");
    // A startup cache recorded without a test (ApkAot): what every test process boots, then its class list (TestAot).
    if (Boolean.getBoolean("apksim.aotBoot")) {
      RunnerApplication.warm();
      return 0;
    }
    // A long-lived worker (instrument.py --workers): boots the same way, then is handed one part of the suite after another.
    if (TestWorker.requested()) return TestWorker.run(instr[0], app, tests);
    // A pooled process (instrument.py --isolate's pool): boots what does not depend on the test, then is handed it.
    if (TestPool.requested()) TestPool.await();
    SuiteRunner.named(instr[0]);
    Map<String, String> args = arguments();

    long t0 = System.nanoTime();
    List<Class<?>> classes = testClasses(tests, args);
    System.err.printf("[apksim] instrumentation %s: %d test classes found in %d ms%n", instr[0], classes.size(),
        (System.nanoTime() - t0) / 1_000_000);
    // The Application the instrumentation's newApplication asks for, which every test then gets. Not when only listing
    // the tests (-e log true, as instrument.py --isolate does to find them): nothing runs, so it would be wasted.
    if (!Boolean.parseBoolean(args.get("log"))) RunnerApplication.probe(instr[0]);
    List<Runner> runners = runners(classes);
    // Looked up before anything is filtered: a test that notClass, an annotation or the shard drops is still a test.
    List<Unmatched> unmatched = args.get("class") == null ? List.of()
        : unmatched(args, found(runners, new ArrayList<>()), c -> isTestClass(tests, c.replace('.', '/'), true));
    Request request = select(runners, args, !unmatched.isEmpty());
    boolean empty = request == null;
    // -e apksimOrder A#m,B#n,... (scripts/flake-hunt.py): the tests in that order, as far as JUnit runs them (a class's
    // tests together, classes in the order of their first listed test). Tests it does not name go last, as before.
    java.util.Comparator<Description> order = orderComparator(args.get("apksimOrder"));
    if (order != null && !empty) request = request.sortWith(order);

    PrintStream out = new PrintStream(new java.io.FileOutputStream(java.io.FileDescriptor.out), true, StandardCharsets.UTF_8);
    RawListener raw = new RawListener(out, instr[0]);
    if (empty && unmatched.isEmpty()) {
      // A run, or a listing, of no tests (a shard can be empty: more shards than tests), not JUnit's "No tests found"
      // (and not an empty suite either, whose childless description JUnit counts as one test).
      Prepare.await();
      raw.finish(new Result(), 0);
      return 0;
    }
    if (Boolean.parseBoolean(args.get("log"))) {
      // "-e log true": report every test as passed without running it (how tools list a suite). With "-e
      // apksimListIgnored true" (instrument.py --isolate), a test @Ignore'd on its method or class is reported ignored
      // instead, as running it would: such a test needs no process of its own (issue 205). One that skips only at run
      // time (an assumption) is still listed as passed. Off by default, as a device's runner lists none as ignored.
      Description all = empty ? Description.createSuiteDescription("listing") : request.getRunner().getDescription();
      list(all, unmatched, raw, Boolean.parseBoolean(args.get("apksimListIgnored")));
      Prepare.await();  // (a caller that takes the listing's end for the process's would start tests on half-filled caches)
      raw.finish(new Result(), 0);
      return unmatched.isEmpty() ? 0 : 1;
    }
    if (unmatched.isEmpty()) return run(request.getRunner(), raw, out, instr[0], app, tests);
    // First, so that a crash in a later test does not lose them.
    List<Runner> all = new ArrayList<>(unmatched);
    if (!empty) all.add(request.getRunner());
    return run(suite(all), raw, out, instr[0], app, tests);
  }

  /**
   * The run of [runners] narrowed by the {@code -e} arguments, or null where annotation, notAnnotation or the shard leave
   * no test (a device reports "OK (0 tests)" for both). A class or notClass that leaves none fails, as JUnit does; with
   * [unmatched] names of -e class it is null too: their failures are then the run, without JUnit's on top.
   */
  static Request select(List<Runner> runners, Map<String, String> args, boolean unmatched) throws Exception {
    Filter filter = methodFilter(args.get("class"), args.get("notClass"));
    // No class at all (-e package no.such) is no test, whatever else is asked: an empty Suite counts as one.
    if (runners.isEmpty() && filter == null) return null;
    Request request = Request.runner(suite(runners));
    // Nothing matched: what is left is JUnit's "No tests found" error, which no annotation filter may take out.
    boolean nothing = false;
    if (filter != null) {
      // Ask JUnit for the result once. A runner selected as a whole can name its leaves after another class.
      Runner selected = request.filterWith(filter).getRunner();
      nothing = selected instanceof org.junit.internal.runners.ErrorReportingRunner;
      if (nothing && unmatched) return null;
      request = Request.runner(selected);
    }
    Filter annotations = selectionFilter(args);
    for (Filter f : new Filter[] {nothing ? null : annotations,
        shardFilter(args.get("numShards"), args.get("shardIndex"))}) {
      if (f == null) continue;
      if (leaves(request.getRunner().getDescription(), new ArrayList<>()).stream().noneMatch(f::shouldRun)) return null;
      request = request.filterWith(f);
    }
    return request;
  }

  /**
   * Reports every test of [all] as passed, or [ignored] as asked and @Ignore'd, without running it; the [unmatched]
   * names of -e class first, as failed.
   */
  static void list(Description all, List<Unmatched> unmatched, RawListener raw, boolean ignored) {
    // A suite without children is itself a leaf; beside unmatched names that means nothing else was selected.
    List<Description> tests = all.getChildren().isEmpty() && !unmatched.isEmpty() ? List.of() : leaves(all, new ArrayList<>());
    raw.expect(tests.size() + unmatched.size());
    for (Unmatched u : unmatched) raw.unmatched(u.description, u.failure());
    for (Description d : tests) raw.listed(d, ignored && isIgnored(d));
  }

  private static Runner suite(List<Runner> runners) throws org.junit.runners.model.InitializationError {
    return new org.junit.runners.Suite((Class<?>) null, runners) {};
  }

  /** A name of {@code -e class} that matches no test: one failed test which says so. */
  static final class Unmatched extends Runner {
    final Description description;
    private final String name;

    Unmatched(String name) {
      this.name = name;
      int hash = name.indexOf('#');
      description = hash < 0 ? Description.createTestDescription(name, "initializationError")
          : Description.createTestDescription(name.substring(0, hash), name.substring(hash + 1));
    }

    /** The message is what instrument.py knows these by (UNMATCHED there). No stack: nothing of the test's ran. */
    Exception failure() {
      Exception e = new Exception("No test matches -e class " + name);
      e.setStackTrace(new StackTraceElement[0]);
      return e;
    }

    @Override
    public Description getDescription() {
      return description;
    }

    @Override
    public void run(org.junit.runner.notification.RunNotifier notifier) {
      notifier.fireTestStarted(description);
      notifier.fireTestFailure(new Failure(description, failure()));
      notifier.fireTestFinished(description);
    }
  }

  /**
   * Adds to [out] what {@code -e class} can name in [runners]: their tests, and the class of a runner that filters nothing
   * itself, which runs as a whole and may name its tests after another class.
   */
  static List<Description> found(List<Runner> runners, List<Description> out) {
    for (Runner r : runners) {
      leaves(r.getDescription(), out);
      if (r instanceof SimForeignRunner f ? !f.filters() : !(r instanceof org.junit.runner.manipulation.Filterable)) out.add(r.getDescription());
    }
    return out;
  }

  /**
   * The names of {@code -e class} that select none of [all], each said on stderr too. A test that package or notPackage
   * leaves out is not missing: a name whose class is a test class ([isTest]) outside them is not reported.
   */
  static List<Unmatched> unmatched(Map<String, String> args, List<Description> all, java.util.function.Predicate<String> isTest) {
    List<String> packages = split(args.get("package"));
    List<String> notPackages = split(args.get("notPackage"));
    List<Unmatched> out = new ArrayList<>();
    for (String name : unmatched(args.get("class"), all)) {
      String cls = name.split("#")[0];
      if (!inPackages(cls, packages, notPackages) && isTest.test(cls)) continue;
      System.err.println("[apksim] -e class " + name + " matches no test");
      out.add(new Unmatched(name));
    }
    return out;
  }

  /** The names of -e class [only] that select none of the tests [all], in the order given, each once. */
  static List<String> unmatched(String only, List<Description> all) {
    List<String> out = new ArrayList<>(new java.util.LinkedHashSet<>(selectors(only)));
    if (out.isEmpty()) return out;
    java.util.Set<String> selecting = new java.util.HashSet<>();  // every name that would select one of them
    // Classes that list no methods: an error of their own, or (a test without a method) @Ignore'd as a whole.
    java.util.Set<String> unlisted = new java.util.HashSet<>();
    for (Description d : all) {
      selecting.addAll(namesOf(d));
      if (isIgnored(d) && d.getMethodName() == null || "initializationError".equals(d.getMethodName())) unlisted.add(d.getClassName());
    }
    out.removeIf(name -> selecting.contains(name) || unlisted.contains(name.split("#")[0]));
    return out;
  }

  /** The names of -e class and notClass that select the test [d]: its class, its method, and that without a parameter. */
  private static List<String> namesOf(Description d) {
    String c = d.getClassName();
    return List.of(c, c + "#" + d.getMethodName(), c + "#" + stripParameter(d.getMethodName()));
  }

  /** The run under way: its raw output. */
  private static volatile RawListener running;

  /**
   * Runs [setup], the environment of [test] made ahead of its class's fixtures, before JUnit reports a test. The raw output names
   * the test first ({@code INSTRUMENTATION_APKSIM_AHEAD: <class>\t<method>}, escaped as DepsListener's) and says when the setup is
   * over (the same without a name), so that instrument.py can tell whose setup a process died or hung in. Other parsers
   * of am instrument's output skip it: it is never inside a status block.
   */
  static void setUpAhead(Description test, Runnable setup) {
    RawListener raw = running;
    if (raw != null) raw.ahead(" " + DepsListener.escape(test.getClassName()) + "\t" + DepsListener.escape(test.getMethodName()));
    try {
      setup.run();
    } finally {
      if (raw != null) raw.ahead("");
    }
  }

  /** The run proper: [runner] under JUnitCore, heard by the raw output and the runner's listeners, then its exit status. */
  static int run(Runner runner, RawListener raw, PrintStream out, String instrumentation, AppClasses app, AppClasses tests) {
    Bundles.runStarted();
    JUnitCore core = new JUnitCore();
    core.addListener(raw);
    if (dev.apksim.dex.Probes.ON) core.addListener(new DepsListener(out));  // after raw: its lines go between blocks
    // The runner's listeners (its "listener" argument, -e listener), joined at the first test (TestRunnerSetup).
    System.setProperty("apksim.runner", instrumentation);
    core.addListener(TestRunnerSetup.LISTENERS);
    Result r;
    if (!Boolean.getBoolean("apksim.runnerStatusOnly")) TestRunnerSetup.reporter = raw;
    running = raw;
    try {
      r = core.run(runner);
    } finally {
      TestRunnerSetup.reporter = null;
      running = null;
    }
    SystemLimits.runEnded();
    if (dev.apksim.dex.Coverage.ON && System.getProperty("apksim.coverage.dir") != null) {
      CoverageDump.write(Path.of(System.getProperty("apksim.coverage.dir")), app, tests);
    }
    raw.finish(r, r.getRunTime());
    SuiteRunner.finish();  // last: one that hangs or ends the process loses no result
    if (!TestRunnerSetup.LISTENERS.failures.isEmpty()) {
      System.err.println("[apksim] " + TestRunnerSetup.LISTENERS.failures.size() + " runner or listener failure(s): the run fails");
    }
    return r.wasSuccessful() && raw.networkFailures.isEmpty() && TestRunnerSetup.LISTENERS.failures.isEmpty() ? 0 : 1;
  }

  /** Each test class's JUnit runner, in order; a class none can be made for fails by itself, as on a device. */
  static List<Runner> runners(List<Class<?>> classes) {
    List<Runner> runners = new ArrayList<>();
    SuiteRunner.makingRunners = true;
    try {
      for (Class<?> c : classes) runners.add(new SimRunnerBuilder().safeRunnerForClass(c));
    } finally {
      SuiteRunner.makingRunners = false;
    }
    return runners;
  }

  /** The test APK's own package. */
  private static String testPackage(Path testApk) throws Exception {
    String xml;
    try (ZipFile zip = new ZipFile(testApk.toFile()); InputStream in = zip.getInputStream(zip.getEntry("AndroidManifest.xml"))) {
      xml = Axml.decode(in.readAllBytes());
    }
    return DocumentBuilderFactory.newInstance().newDocumentBuilder()
        .parse(new ByteArrayInputStream(xml.getBytes(StandardCharsets.UTF_8))).getDocumentElement().getAttribute("package");
  }

  /** The test APK's {@code <instrumentation>}: its class and the package it targets. */
  private static String[] instrumentation(Path testApk) throws Exception {
    String xml;
    try (ZipFile zip = new ZipFile(testApk.toFile()); InputStream in = zip.getInputStream(zip.getEntry("AndroidManifest.xml"))) {
      xml = Axml.decode(in.readAllBytes());
    }
    Element root = DocumentBuilderFactory.newInstance().newDocumentBuilder()
        .parse(new ByteArrayInputStream(xml.getBytes(StandardCharsets.UTF_8))).getDocumentElement();
    NodeList list = root.getElementsByTagName("instrumentation");
    if (list.getLength() == 0) throw new IllegalArgumentException(testApk + " has no <instrumentation>: not a test APK");
    Element e = (Element) list.item(0);
    String name = e.getAttribute("android:name");
    if (name.startsWith(".")) name = root.getAttribute("package") + name;
    return new String[] {name, e.getAttribute("android:targetPackage")};
  }

  /** {@code -e KEY VALUE} arguments, passed by the launcher as apksim.instrument.KEY properties. */
  static Map<String, String> arguments() {
    Map<String, String> out = new LinkedHashMap<>();
    String prefix = "apksim.instrument.";
    for (String k : System.getProperties().stringPropertyNames()) {
      if (k.startsWith(prefix)) out.put(k.substring(prefix.length()), System.getProperty(k));
    }
    return out;
  }

  /**
   * The test APK's test classes: public, concrete, and annotated @RunWith or with a public @Test method. Library
   * packages are not searched, so only the suite's own classes are translated to look at them.
   */
  static List<Class<?>> testClasses(AppClasses tests, Map<String, String> args) {
    List<String> onlyClasses = new ArrayList<>();
    String cls = args.get("class");
    if (cls != null) {
      for (String c : selectorParts(cls)) onlyClasses.add(c.split("#")[0].trim());
    }
    List<String> packages = split(args.get("package"));
    List<String> notPackages = split(args.get("notPackage"));
    List<Class<?>> out = new ArrayList<>();
    List<String> names = sortedNames(tests);
    ClassLoader loader = ClassLoader.getSystemClassLoader();
    for (String name : names) {
      if (!onlyClasses.isEmpty() ? !onlyClasses.contains(name) : (isLibrary(name) || name.contains("$"))) continue;
      if (!inPackages(name, packages, notPackages)) continue;
      if (!isTestClass(tests, name.replace('.', '/'), true)) continue;
      try {
        out.add(Class.forName(name, false, loader));
      } catch (ClassNotFoundException | LinkageError e) {
        // not loadable: as AndroidJUnitRunner, skip it
      }
    }
    return out;
  }

  private static List<String> sortedNames;

  /** The test APK's class names in order, read once (a worker asks for each part of the suite). */
  private static synchronized List<String> sortedNames(AppClasses tests) {
    if (sortedNames == null) {
      List<String> names = tests.classNames();
      names.sort(null);
      sortedNames = names;
    }
    return sortedNames;
  }

  private static List<String> split(String s) {
    List<String> out = new ArrayList<>();
    if (s != null) {
      for (String p : s.split(",")) {
        if (!p.isBlank()) out.add(p.trim());
      }
    }
    return out;
  }

  /** Whether -e package and notPackage leave the class [name] in. */
  private static boolean inPackages(String name, List<String> packages, List<String> notPackages) {
    return (packages.isEmpty() || packages.stream().anyMatch(p -> name.startsWith(p + ".")))
        && notPackages.stream().noneMatch(p -> name.startsWith(p + "."));
  }

  private static boolean isLibrary(String name) {
    for (String p : LIBRARIES) {
      if (name.startsWith(p)) return true;
    }
    return name.endsWith(".R") || name.endsWith(".BuildConfig");
  }

  /**
   * Public, concrete, and annotated @RunWith or with a public @Test method (its own or inherited). Read from the class
   * bytes, not by reflection: this runs before Robolectric's sandbox is set up, and reflection parses every
   * annotation on a method, so an annotation whose default is a framework enum (android.annotation.SystemApi's
   * Client, in a KMP app's shared-module suite) initialized that framework class without the sandbox, which broke it for the
   * whole run (every test then failed with NoClassDefFoundError).
   */
  static boolean isTestClass(AppClasses tests, String internalName, boolean top) {
    byte[] bytes = tests.translate(internalName);
    if (bytes == null) return false;  // a library or framework superclass: no tests of the suite's own there
    org.objectweb.asm.ClassReader r = new org.objectweb.asm.ClassReader(bytes);
    int access = r.getAccess();
    if (top && ((access & org.objectweb.asm.Opcodes.ACC_PUBLIC) == 0
        || (access & (org.objectweb.asm.Opcodes.ACC_ABSTRACT | org.objectweb.asm.Opcodes.ACC_INTERFACE)) != 0)) {
      return false;
    }
    boolean[] found = {false};
    r.accept(new org.objectweb.asm.ClassVisitor(org.objectweb.asm.Opcodes.ASM9) {
      @Override
      public org.objectweb.asm.AnnotationVisitor visitAnnotation(String desc, boolean visible) {
        if (desc.equals("Lorg/junit/runner/RunWith;")) found[0] = true;
        return null;
      }

      @Override
      public org.objectweb.asm.MethodVisitor visitMethod(int acc, String name, String desc, String sig, String[] ex) {
        if ((acc & org.objectweb.asm.Opcodes.ACC_PUBLIC) == 0 || found[0]) return null;
        return new org.objectweb.asm.MethodVisitor(org.objectweb.asm.Opcodes.ASM9) {
          @Override
          public org.objectweb.asm.AnnotationVisitor visitAnnotation(String d, boolean visible) {
            if (d.equals("Lorg/junit/Test;")) found[0] = true;
            return null;
          }
        };
      }
    }, org.objectweb.asm.ClassReader.SKIP_CODE | org.objectweb.asm.ClassReader.SKIP_DEBUG | org.objectweb.asm.ClassReader.SKIP_FRAMES);
    if (found[0]) return true;
    String sup = r.getSuperName();
    return sup != null && !sup.equals("java/lang/Object") && isTestClass(tests, sup, false);
  }

  /**
   * -e class or notClass split on its commas as {@code String.split(",")} would, except that {@code \,} is a comma and
   * {@code \\} a backslash inside a name: an apksim extension (AndroidJUnitRunner has no escape), for names such as
   * Parameterized's {@code test[0: x, y]}, which instrument.py passes when it reruns tests. Any other backslash stays
   * as it is, so input without one parses as before.
   */
  static List<String> selectorParts(String s) {
    List<String> out = new ArrayList<>();
    StringBuilder part = new StringBuilder();
    for (int i = 0; i < s.length(); i++) {
      char ch = s.charAt(i);
      if (ch == '\\' && i + 1 < s.length() && (s.charAt(i + 1) == ',' || s.charAt(i + 1) == '\\')) {
        part.append(s.charAt(++i));
      } else if (ch == ',') {
        out.add(part.toString());
        part.setLength(0);
      } else {
        part.append(ch);
      }
    }
    out.add(part.toString());
    if (out.size() > 1) {  // as String.split: trailing empty parts go (a lone empty string stays)
      while (!out.isEmpty() && out.get(out.size() - 1).isEmpty()) out.remove(out.size() - 1);
    }
    return out;
  }

  /**
   * -e apksimOrder: a test's rank is its place in the list, a class's the place of its first test there (so JUnit's
   * class-by-class run follows the list); anything unnamed ranks after, in its old order (the sort is stable).
   */
  static java.util.Comparator<Description> orderComparator(String list) {
    if (list == null || list.isBlank()) return null;
    Map<String, Integer> rank = new java.util.HashMap<>();
    int i = 0;
    for (String part : selectorParts(list)) {
      String name = part.trim();
      if (name.isEmpty()) continue;
      rank.putIfAbsent(name, i);
      int hash = name.indexOf('#');
      if (hash > 0) rank.putIfAbsent(name.substring(0, hash), i);
      i++;
    }
    // A container that is not a named class (a Parameterized set, "[phone]") ranks by its earliest ranked test.
    java.util.function.ToIntFunction<Description>[] of = new java.util.function.ToIntFunction[1];
    of[0] = d -> {
      String c = d.getClassName();
      Integer r = d.getMethodName() != null ? rank.get(c + "#" + d.getMethodName()) : c == null ? null : rank.get(c);
      if (r != null) return r;
      int min = Integer.MAX_VALUE;
      for (Description child : d.getChildren()) min = Math.min(min, of[0].applyAsInt(child));
      return min;
    };
    return java.util.Comparator.comparingInt(of[0]);
  }

  /** {@link #selectorParts}, trimmed, without blank parts. */
  private static List<String> selectors(String s) {
    List<String> out = new ArrayList<>();
    if (s != null) {
      for (String p : selectorParts(s)) {
        if (!p.isBlank()) out.add(p.trim());
      }
    }
    return out;
  }

  /**
   * A parameterized test's method name without its trailing {@code [...]}, as androidx.test's
   * {@code TestRequestBuilder.MethodFilter} compares it: {@code Class#bar} selects {@code bar[A]} and {@code bar[B]},
   * while an exact {@code Class#bar[A]} still selects that one alone.
   */
  static String stripParameter(String method) {
    if (method == null) return null;
    int i = method.indexOf('[');
    return i > 0 && method.endsWith("]") ? method.substring(0, i) : method;
  }

  /** -e class a.B,a.C#m and -e notClass, as tests to keep. */
  static Filter methodFilter(String only, String not) {
    List<String> keep = selectors(only);
    List<String> drop = selectors(not);
    if (keep.isEmpty() && drop.isEmpty()) return null;
    return new Filter() {
      @Override
      public boolean shouldRun(Description d) {
        String c = d.getClassName();
        if (!d.isTest()) {
          if (drop.contains(c)) return false;
          return keep.contains(c) || d.getChildren().stream().anyMatch(this::shouldRun);
        }
        List<String> names = namesOf(d);
        if (names.stream().anyMatch(drop::contains)) return false;
        if (keep.isEmpty() || names.stream().anyMatch(keep::contains)) return true;
        // Naming a method of a class that lists none gives what the class has instead: the error of one that cannot be
        // built (as AndroidX's method filter), or the skip of an @Ignore'd one, which is one test without a method.
        return ("initializationError".equals(d.getMethodName()) || d.getMethodName() == null && isIgnored(d))
            && keep.stream().anyMatch(k -> k.startsWith(c + "#"));
      }

      @Override
      public String describe() {
        return "class " + keep + " notClass " + drop;
      }
    };
  }

  /**
   * The filter of -e annotation and notAnnotation, or null. Each other selection argument given is named on stderr: it
   * filters nothing, and a run of the whole suite would otherwise look like the selection passing.
   */
  static Filter selectionFilter(Map<String, String> args) {
    for (String key : UNSUPPORTED_SELECTORS) {
      if (args.containsKey(key)) System.err.println("[apksim] -e " + key + " is not supported and filters nothing");
    }
    return annotationFilter(args.get("annotation"), args.get("notAnnotation"));
  }

  /**
   * -e annotation and -e notAnnotation, as androidx.test's {@code TestRequestBuilder} filters: comma lists of
   * annotation class names, each on the test's method or its class (an {@code @Inherited} one on a superclass counts).
   * A test must carry every {@code annotation} and no {@code notAnnotation}. A name that is no loadable class is logged
   * and ignored, as there, so {@code -e annotation} with only such names runs everything.
   */
  static Filter annotationFilter(String annotation, String notAnnotation) {
    List<Class<? extends Annotation>> keep = annotationClasses("annotation", annotation);
    List<Class<? extends Annotation>> drop = annotationClasses("notAnnotation", notAnnotation);
    if (keep.isEmpty() && drop.isEmpty()) return null;
    return new Filter() {
      @Override
      public boolean shouldRun(Description d) {
        if (!d.isTest()) return d.getChildren().stream().anyMatch(this::shouldRun);  // a suite (or an error runner)
        return keep.stream().allMatch(a -> carries(d, a)) && drop.stream().noneMatch(a -> carries(d, a));
      }

      @Override
      public String describe() {
        return "annotation " + keep + " notAnnotation " + drop;
      }
    };
  }

  private static boolean carries(Description d, Class<? extends Annotation> annotation) {
    Class<?> c = d.getTestClass();
    return d.getAnnotation(annotation) != null || (c != null && c.isAnnotationPresent(annotation));
  }

  @SuppressWarnings("unchecked")  // (a class that is no annotation matches no test, as on a device)
  private static List<Class<? extends Annotation>> annotationClasses(String key, String names) {
    List<Class<? extends Annotation>> out = new ArrayList<>();
    for (String name : split(names)) {
      try {
        out.add((Class<? extends Annotation>) Class.forName(name, false, ClassLoader.getSystemClassLoader()));
      } catch (ClassNotFoundException | LinkageError e) {
        System.err.println("[apksim] -e " + key + ": could not find annotation class " + name
            + "; ignored, as AndroidJUnitRunner does");
      }
    }
    return out;
  }

  /**
   * -e numShards N -e shardIndex I, as AndroidJUnitRunner's ShardingFilter: a test belongs to the shard its
   * description's hash picks, so shards split classes but every test lands in exactly one, whatever else is filtered.
   */
  static Filter shardFilter(String numShards, String shardIndex) {
    if (numShards == null && shardIndex == null) return null;
    int n = Integer.parseInt(numShards == null ? "1" : numShards.trim());
    int i = Integer.parseInt(shardIndex == null ? "0" : shardIndex.trim());
    if (n < 1 || i < 0 || i >= n) {
      throw new IllegalArgumentException("-e numShards " + numShards + " -e shardIndex " + shardIndex
          + ": the index must be at least 0 and less than the number of shards");
    }
    if (n == 1) return null;
    return new Filter() {
      @Override
      public boolean shouldRun(Description d) {
        // abs(hash % n), not AndroidJUnitRunner's abs(hash) % n: the same shard for every hash but Integer.MIN_VALUE,
        // whose abs is negative, so that test would have matched no shard and run nowhere.
        if (d.isTest()) return Math.abs(d.hashCode() % n) == i;
        for (Description child : d.getChildren()) {
          if (shouldRun(child)) return true;
        }
        return false;
      }

      @Override
      public String describe() {
        return "shard " + i + " of " + n;
      }
    };
  }

  /** Whether JUnit would report this test ignored without running anything: @Ignore on its method or its class. */
  private static boolean isIgnored(Description d) {
    if (d.getAnnotation(org.junit.Ignore.class) != null) return true;
    Class<?> c = d.getTestClass();
    return c != null && c.isAnnotationPresent(org.junit.Ignore.class);
  }

  static List<Description> leaves(Description d, List<Description> out) {
    if (d.isTest()) {
      out.add(d);
    } else {
      for (Description c : d.getChildren()) leaves(c, out);
    }
    return out;
  }

  /**
   * Test-impact recording (-Dapksim.deps=true, `instrument.py --record-deps`): which classes' code ran in each test, as
   * lines on stdout between am instrument's status blocks, which instrument.py takes out of the output:
   * {@code INSTRUMENTATION_APKSIM_DEPS: P <packages>} lists the probed packages, {@code ... C <id> <class>} names a class the first time it appears,
   * {@code ... T <class> <method> <ids>} lists a finished test's classes, and {@code ... G <class> <ids>} classes that ran
   * between tests (@BeforeClass/@AfterClass), which count for every test of the class before and after them; the class
   * {@code *} stands for every test (what ran before the first: the runners' construction, the runner's setup). Fields are tab-separated, with tab, newline and backslash escaped. A test that never finishes (the
   * process died) has no line, and instrument.py selects such tests always.
   */
  private static final class DepsListener extends RunListener {
    private static final String PREFIX = "INSTRUMENTATION_APKSIM_DEPS: ";
    private final PrintStream out;
    private final Map<String, Integer> ids = new java.util.HashMap<>();
    private String lastClass;

    DepsListener(PrintStream out) {
      this.out = out;
    }

    @Override
    public void testRunStarted(Description d) {
      out.println(PREFIX + "P\t" + dev.apksim.dex.Probes.packages());
      // Before the first test: building the runners (a Parameterized class's @Parameters), the runner's
      // newApplication probe. Any class's tests may depend on that, so "*" puts it on every test.
      line("G", "*", null, dev.apksim.dex.Probes.mark());
    }

    @Override
    public void testStarted(Description d) {
      List<String> gap = dev.apksim.dex.Probes.mark();
      String c = d.getClassName();
      if (lastClass != null && !lastClass.equals(c)) line("G", lastClass, null, gap);
      line("G", c, null, gap);
      lastClass = c;
    }

    @Override
    public void testFinished(Description d) {
      line("T", d.getClassName(), d.getMethodName(), dev.apksim.dex.Probes.mark());
    }

    @Override
    public void testRunFinished(Result r) {
      if (lastClass != null) line("G", lastClass, null, dev.apksim.dex.Probes.mark());
    }

    private void line(String kind, String cls, String method, List<String> classes) {
      if (classes.isEmpty() && kind.equals("G")) return;
      StringBuilder ref = new StringBuilder();
      StringBuilder names = new StringBuilder();
      for (String name : classes) {
        Integer id = ids.get(name);
        if (id == null) {
          id = ids.size();
          ids.put(name, id);
          names.append(PREFIX).append("C\t").append(id).append('\t').append(escape(name)).append('\n');
        }
        if (ref.length() > 0) ref.append(' ');
        ref.append(id);
      }
      StringBuilder s = new StringBuilder(names).append(PREFIX).append(kind).append('\t').append(escape(cls));
      if (method != null) s.append('\t').append(escape(method));
      s.append('\t').append(ref);
      out.println(s);
    }

    private static String escape(String s) {
      return s == null ? "" : s.replace("\\", "\\\\").replace("\t", "\\t").replace("\n", "\\n");
    }
  }

  /** am instrument -r output, as AndroidJUnitRunner's InstrumentationResultPrinter writes it. */
  static final class RawListener extends RunListener {
    private static final int START = 1, OK = 0, FAILURE = -2, IGNORED = -3, ASSUMPTION = -4;
    private final PrintStream out;
    private final String id;
    private int total;
    private int current;
    private int code;
    private Failure failure;
    private String lastClass;
    private final List<Failure> listedFailures = new ArrayList<>();  // (a listing has no Result that knows them)
    /** Tests that passed but made replay requests the recording had no answer for (docs/network.md). */
    final List<Failure> networkFailures = new ArrayList<>();

    RawListener(PrintStream out, String instrumentation) {
      this.out = out;
      this.id = instrumentation.substring(instrumentation.lastIndexOf('.') + 1);
    }

    @Override
    public void testRunStarted(Description d) {
      total = d.testCount();
    }

    /** The next [tests] tests are counted by themselves: a listing, or a worker's next part of the suite. */
    void expect(int tests) {
      total = tests;
      current = 0;
    }

    /** A name of -e class that matches no test, in a listing: failed, as its run would report it. */
    void unmatched(Description d, Exception why) {
      current++;
      status(d, START, classHeading(d), null);
      Failure f = new Failure(d, why);
      listedFailures.add(f);
      String trace = trace(f);
      status(d, FAILURE, "\nError in " + d.getMethodName() + "(" + d.getClassName() + "):\n" + trace, trace);
    }

    /** A test that is listed and not run: passed, or ignored. No bundle, movie or network bookkeeping hears of it. */
    void listed(Description d, boolean ignored) {
      current++;
      status(d, START, classHeading(d), null);
      status(d, ignored ? IGNORED : OK, ".", null);
    }

    @Override
    public void testStarted(Description d) {
      current++;
      code = OK;
      failure = null;
      if (UiaAdaptive.ON) UiaAdaptive.begin(d.getDisplayName());
      dev.apksim.net.Net.testStarted();
      Bundles.testStarted(d);
      TestRecorder.testStarted(d);
      status(d, START, classHeading(d), null);
    }

    /** What am instrument streams before a class's first test: its name. */
    private String classHeading(Description d) {
      if (d.getClassName().equals(lastClass)) return "";
      lastClass = d.getClassName();
      return "\n" + lastClass + ":";
    }

    @Override
    public void testFailure(Failure f) {
      // Before the listeners after this one (the run's, TestRunnerSetup.LISTENERS) hear it: as a device's trace reads.
      StackTraces.clean(f.getException());
      if (f.getDescription().isTest() && failure == null) {
        code = FAILURE;
        failure = f;
        Bundles.listenerFailure(f.getDescription(), f.getException());
      } else if (!f.getDescription().isTest()) {
        // A class that could not run at all (initializationError): report it as one failed test, as the runner does.
        testStarted(f.getDescription());
        code = FAILURE;
        failure = f;
        Bundles.listenerFailure(f.getDescription(), f.getException());
        testFinished(f.getDescription());
      }
    }

    @Override
    public void testAssumptionFailure(Failure f) {
      StackTraces.clean(f.getException());
      code = ASSUMPTION;
      failure = f;
    }

    @Override
    public void testIgnored(Description d) {
      testStarted(d);
      code = IGNORED;
      testFinished(d);
    }

    @Override
    public void testFinished(Description d) {
      List<String> unmatched = dev.apksim.net.Net.takeUnmatchedFailures();
      if (!unmatched.isEmpty() && code == OK) {
        code = FAILURE;
        failure = new Failure(d, new AssertionError(unmatched.size() + " request" + (unmatched.size() == 1 ? "" : "s")
            + " the network recording has no answer for (apksim --network replay):\n  " + String.join("\n  ", unmatched)));
        networkFailures.add(failure);
        Bundles.listenerFailure(d, failure.getException());
      }
      if (UiaAdaptive.ON) UiaAdaptive.finish(code == OK);
      Bundles.testFinished(d, code == OK, code == FAILURE);
      TestRecorder.testFinished(d, code == FAILURE);
      String stream = code == FAILURE ? "\nError in " + d.getMethodName() + "(" + d.getClassName() + "):\n" + trace(failure) : ".";
      status(d, code, stream, code == FAILURE || code == ASSUMPTION ? trace(failure) : null);
    }

    /** A test can send a status from another thread. Keep each block together through its status code. */
    synchronized void report(String block) {
      if (TestRunnerSetup.reporter == this) out.print(block);  // the run can end while formatting a Bundle
    }

    synchronized void ahead(String test) {
      // A runner can leave a partial line on stdout while being constructed or setting up.
      System.out.flush();
      out.println("\nINSTRUMENTATION_APKSIM_AHEAD:" + test);
      out.flush();  // (the process may end in the setup)
    }

    private synchronized void status(Description d, int statusCode, String stream, String stack) {
      // Listing for recovery can follow that same runner output, without an ahead marker.
      if (current == 1 && statusCode == START) {
        System.out.flush();
        out.println();
      }
      // Where this test's failure bundle is (--bundles): an extra key, which am instrument parsers keep or ignore.
      String bundle = statusCode == START ? null : Bundles.bundleOf(d);
      if (bundle != null) out.println("INSTRUMENTATION_STATUS: apksim_bundle=" + bundle);
      String recording = statusCode == START ? null : TestRecorder.recordingOf(d);
      if (recording != null) out.println("INSTRUMENTATION_STATUS: apksim_recording=" + recording);
      out.println("INSTRUMENTATION_STATUS: class=" + d.getClassName());
      out.println("INSTRUMENTATION_STATUS: current=" + current);
      out.println("INSTRUMENTATION_STATUS: id=" + id);
      out.println("INSTRUMENTATION_STATUS: numtests=" + total);
      if (stack != null) out.println("INSTRUMENTATION_STATUS: stack=" + stack);
      out.println("INSTRUMENTATION_STATUS: stream=" + stream);
      out.println("INSTRUMENTATION_STATUS: test=" + d.getMethodName());
      out.println("INSTRUMENTATION_STATUS_CODE: " + statusCode);
    }

    private static String trace(Failure f) {
      if (f == null) return "";
      StringWriter w = new StringWriter();
      StackTraces.clean(f.getException()).printStackTrace(new PrintWriter(w));
      return w.toString();
    }

    synchronized void finish(Result r, long ms) {
      StringBuilder s = new StringBuilder("\n\nTime: ").append(ms / 1000.0).append("\n");
      List<Failure> failures = new ArrayList<>(r.getFailures());
      failures.addAll(networkFailures);
      failures.addAll(listedFailures);
      if (failures.isEmpty()) {
        s.append("\nOK (").append(r.getRunCount()).append(" test").append(r.getRunCount() == 1 ? "" : "s").append(")\n");
      } else {
        s.append("There ").append(failures.size() == 1 ? "was 1 failure:" : "were " + failures.size() + " failures:");
        int i = 1;
        for (Failure f : failures) s.append("\n").append(i++).append(") ").append(f.getTestHeader()).append("\n").append(trace(f));
        s.append("\nFAILURES!!!\nTests run: ").append(r.getRunCount()).append(",  Failures: ").append(failures.size()).append("\n");
      }
      out.println("INSTRUMENTATION_RESULT: stream=" + s);
      out.println("INSTRUMENTATION_CODE: -1");
    }
  }
}

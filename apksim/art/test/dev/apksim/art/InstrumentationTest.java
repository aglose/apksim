package dev.apksim.art;

import java.io.*;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.*;

/** The checked-in test APKs exercise real guest calls, including framework callbacks from a test-launched activity. */
public final class InstrumentationTest {
  private static final String CLASS = "dev.apksim.manifestfixture.InstallFactsTest";
  private static final String METHOD = "theApplicationNamesItsProcess";
  private static final Path APP = apk("manifest", ""), TEST = apk("manifest", "-test");

  private static Path apk(String fixture, String variant) {
    String stem = fixture + "-fixture";
    return Path.of("testapks", stem, stem + variant + ".apk");
  }

  private static String run(int expected, Path app, Path tests, Map<String, String> args) throws Exception {
    return run(expected, app, tests, args, InstrumentationRun.Options.NONE);
  }

  private static String run(int expected, Path app, Path tests, Map<String, String> args, InstrumentationRun.Options options) throws Exception {
    return run(expected, app, tests, args, options, -1);
  }

  private static String run(int expected, Path app, Path tests, Map<String, String> args, InstrumentationRun.Options options,
      int instrumentationCode) throws Exception {
    return run(expected, app, tests, args, options, instrumentationCode, null);
  }

  private static String run(int expected, Path app, Path tests, Map<String, String> args, InstrumentationRun.Options options,
      int instrumentationCode, HarReplay replay) throws Exception {
    PrintStream original = System.out;
    ByteArrayOutputStream bytes = new ByteArrayOutputStream();
    int code;
    try (PrintStream out = new PrintStream(bytes, true, StandardCharsets.UTF_8)) {
      System.setOut(out);
      var profile = replay == null && !args.containsKey("ownTests") ? Connectivity.Profile.BLOCKED : Connectivity.Profile.ONLINE;
      code = InstrumentationRun.run(app, tests, args, "en-US", "phone", "ask", profile, GuestNatives.Mode.OFF, List.of(),
          new Main.Environment(false, 1, 1, null, List.of(), List.of(), List.of(), true, List.of(), List.of(), replay, null, null, 1, List.of(), 120, DeviceIdentity.DEFAULT, List.of(), false, false), options);
    } finally {
      System.setOut(original);
    }
    String output = bytes.toString(StandardCharsets.UTF_8);
    if (code != expected || !output.stripTrailing().endsWith("INSTRUMENTATION_CODE: " + instrumentationCode)) throw new AssertionError(code + "\n" + output);
    return output;
  }

  private static void invalid(Path app, Path tests, Map<String, String> args, String error) throws Exception {
    try { run(0, app, tests, args); }
    catch (IllegalArgumentException e) {
      if (!e.getMessage().contains(error)) throw e;
      return;
    }
    throw new AssertionError("expected " + error);
  }

  private static List<String> results(String output, int code, int expected) {
    List<String> tests = new ArrayList<>();
    String method = null;
    for (String line : output.lines().toList()) {
      if (line.startsWith("INSTRUMENTATION_STATUS: test=")) method = line.substring(line.indexOf('=') + 1);
      else if (line.equals("INSTRUMENTATION_STATUS_CODE: " + code)) tests.add(Objects.requireNonNull(method));
    }
    if (tests.size() != expected) throw new AssertionError(output);
    return tests;
  }

  /** IDs in both APKs start at 0x7f. The test resources and an existing theme follow device changes. */
  private static void packageResources(Vm vm) {
    var runner = vm.construct("Landroid/app/Instrumentation;");
    Object context = vm.call(runner, "getContext", "()" + Contexts.TYPE);
    Object resources = vm.call(context, "getResources", "()Landroid/content/res/Resources;");
    Object theme = vm.call(resources, "newTheme", "()" + Themes.THEME);
    String string = "Ljava/lang/String;";
    Object id = vm.call(resources, "getIdentifier", "(" + string + string + string + ")I",
        "upg_rendering_vector", "drawable", vm.call(context, "getPackageName", "()" + string));
    int original = vm.framework.dpi;
    for (int dpi : new int[] {original, 160, original}) {
      vm.framework.dpi = dpi;
      Configs.of(vm).refresh();
      Object vector = vm.call(resources, "getDrawable", "(I" + Themes.THEME + ")" + Drawables.BASE, id, theme);
      if (!vm.isInstance(vector, "Landroid/graphics/drawable/VectorDrawable;")
          || (int) vm.call(vector, "getIntrinsicWidth", "()I") != Math.round(50 * dpi / 160f))
        throw new AssertionError("test APK's 50dp vector at density " + dpi);
    }
  }

  private static void compose(Path app, Path tests) throws Exception {
    // The app and the test APK each contribute one handler. Missing the second prevents
    // kotlinx.coroutines.test from entering a TestScope, before the test gets to its body.
    Apk target = Apk.read(app), test = Apk.read(tests);
    var files = new ArrayList<>(target.files());
    files.addAll(test.files());
    Vm vm = new Vm(files, target.manifest().packageName());
    try (Database databases = vm.framework.database; GuestThreads threads = vm.threads) {
      vm.networkAllowed = vm.network = false;
      vm.framework.manifest = target.manifest();
      vm.resources.configure(app, "en-US");
      vm.instrumentation = new InstrumentationApi(vm, tests, "en-US", test.manifest(), Map.of());
      packageResources(vm);
      Object service = vm.findClass("kotlinx.coroutines.CoroutineExceptionHandler", false);
      Object loader = vm.callStatic("Ljava/util/ServiceLoader;", "load",
          "(Ljava/lang/Class;Ljava/lang/ClassLoader;)Ljava/util/ServiceLoader;", service, vm.loaders.app());
      var it = (Iterator<?>) vm.call(loader, "iterator", "()Ljava/util/Iterator;");
      var types = new ArrayList<String>();
      it.forEachRemaining(item -> types.add(vm.type(item)));
      if (!types.equals(List.of("Lkotlinx/coroutines/android/AndroidExceptionPreHandler;",
          "Lkotlinx/coroutines/test/internal/ExceptionCollectorAsService;"))) throw new AssertionError(types);
    }
    String pkg = "dev.apksim.composeapp.";
    // The test APK supplies the parameter names and the custom runner's repeated test methods.
    String listing = run(0, app, tests, Map.of("log", "true", "class",
        pkg + "SuiteRunnerTest," + pkg + "OwnRunnerTest," + pkg + "FailureBundleParameterizedTest#sameNumbers[0: 1\\, 1]"));
    List<String> names = results(listing, 0, 7);
    if (!names.contains("sameNumbers[0: 1, 1]") || !names.contains("b_itWasFinishedAfterItsTest[second]")
        || !listing.contains("class=" + pkg + "SuiteRunnerTest$Named") || !listing.contains("class=" + pkg + "SuiteRunnerTest$Unnamed"))
      throw new AssertionError(listing);
    // A real ActivityScenario needs a physical instrumentation thread, the main looper and lifecycle callbacks.
    String executed = run(0, app, tests, Map.of("class", pkg + "RunnerApplicationTest," + pkg +
        "ParameterizedSkipTest," + pkg + "ParameterizedTest#eachParameterSetRunsInTheTestEnvironment[phone]"));
    // The tests, a @Parameters method among them, get the runner the manifest names, and it hears what it overrides.
    results(run(0, app, tests, Map.of("class", pkg + "RunnerInstanceTest," + pkg + "RunnerParametersTest")), 0, 5);
    results(run(1, app, tests, Map.of("class", pkg + "RunnerApplicationTest", "failRunner", "onStart")), -2, 1);
    run(1, app, tests, Map.of("class", pkg + "RunnerApplicationTest", "failRunner", "finish"), InstrumentationRun.Options.NONE, 0);
    // The app starts while the tests are listed and gives their names (issue 1886). Each test starts it again on the same port,
    // which the app before never let go of. The classes around it share a guest, as ever.
    String port;
    try (var free = new java.net.ServerSocket(0)) { port = String.valueOf(free.getLocalPort()); }
    List<String> own = List.of("theAppRunsIt[first]", "theAppRunsIt[second]", "theAppRunsIt[third]");
    String asked = pkg + "OwnTestsActivityTest", around = pkg + "HomeScreenTest#searchNarrowsTheList," + asked + "," + pkg + "RunnerApplicationTest";
    if (!results(run(0, app, tests, Map.of("class", asked, "ownTests", port, "log", "true")), 0, 3).equals(own)) throw new AssertionError("list");
    if (!results(run(0, app, tests, Map.of("class", around, "ownTests", port)), 0, 5).containsAll(own)) throw new AssertionError("own tests");
    // Run through Espresso's managed queue and UiAutomator's accessible virtual nodes,
    // with the actual app and AndroidX runner shipped in the two APKs.
    String ui = run(0, app, tests, Map.of("class", pkg + "HomeScreenTest#searchNarrowsTheList," + pkg +
        "InstrumentationInputTest#backKeyPassesOverAHiddenDialog," + pkg +
        "UiAutomatorTest#findsByTextAndClicksByDescription," + pkg + "UiAutomatorTest#rotationTurnsTheDisplayAndTheApp"));
    results(ui, 0, 4);
    results(executed, 1, 4);
    results(executed, 0, 3);
    if (!results(executed, -4, 1).equals(List.of("runsOnlyForTheSetsBeforeParamAccepted[assumed away]")))
      throw new AssertionError(executed);
  }

  /** Bundles and coverage leave a run's results alone, and hold what the default engine's do. */
  private static void observed(Map<String, String> only) throws Exception {
    Path dir = java.nio.file.Files.createTempDirectory("art-observed"), bundles = dir.resolve("bundles"), coverage = dir.resolve("coverage");
    try {
      var options = new InstrumentationRun.Options(new TestBundles.Config(bundles, false, 50, List.of(java.util.regex.Pattern.compile("AssertionError|capture complete")), List.of("-e", "marker", "AssertionError", "APP.apk")),
          coverage, null, false, false, null);
      String output = run(1, apk("manifest", "-process"), TEST, only, options);
      results(output, -2, 1);
      Path bundle = bundles.resolve(CLASS).resolve(TestBundles.folder(CLASS, METHOD));
      try (var files = java.nio.file.Files.list(bundle)) {
        var names = files.map(f -> f.getFileName().toString()).collect(java.util.stream.Collectors.toSet());
        if (!names.containsAll(Set.of("failure.txt", "logcat.txt", "looper.txt", "nodes.txt", "repro.sh", "threads.txt", "windows.txt")))
          throw new AssertionError(names);
      }
      String failure = java.nio.file.Files.readString(bundle.resolve("failure.txt"));
      if (!failure.endsWith("\n  capture complete\n")) throw new AssertionError("missing complete capture marker");
      if (!failure.contains("test: " + CLASS + "#" + METHOD) || !failure.contains("[redacted]") || failure.contains("AssertionError")) throw new AssertionError(failure);
      String repro = Files.readString(bundle.resolve("repro.sh"));
      if (repro.contains("AssertionError") || !repro.contains("[redacted]") || repro.contains("exec ")) throw new AssertionError(repro);
      String hits = null, universe = null;
      try (var files = java.nio.file.Files.list(coverage)) {
        for (Path f : files.toList()) {
          if (f.getFileName().toString().startsWith("cov-")) hits = java.nio.file.Files.readString(f);
          else universe = java.nio.file.Files.readString(f);
        }
      }
      String method = "M\t" + METHOD + "\t()V\t";
      if (hits == null || !hits.contains(method + "1\nL\t") || universe == null || !universe.contains(method + "0\nL\t"))
        throw new AssertionError(hits + "\n" + universe);
      run(0, APP, TEST, Map.of("fixture", "given"), options);
      try (var left = java.nio.file.Files.list(bundles.resolve(CLASS))) {
        if (left.count() != 1) throw new AssertionError("a passing test left a bundle");
      }
    } finally {
      try (var files = java.nio.file.Files.walk(dir)) {
        for (Path f : files.sorted(Comparator.reverseOrder()).toList()) java.nio.file.Files.delete(f);
      }
    }
  }

  private static Descriptors.Fd open(Vm vm, String name, String mode) {
    String authority = "androidx.test.services.storage.outputfiles";
    Vm.Obj provider = TestStorageProvider.provider(vm, authority);
    Vm.Obj uri = GuestUri.parse("content://" + authority + "/" + name);
    Vm.Obj parcel = (Vm.Obj) ((Dynamic.Target) provider.data).call(vm, "openFile(", new Object[] {provider, uri, mode});
    return (Descriptors.Fd) parcel.data;
  }

  private static void denied(Vm vm, String name) {
    for (String mode : List.of("r", "w")) {
      try { open(vm, name, mode); }
      catch (Vm.Thrown e) {
        if (e.value instanceof FileNotFoundException) continue;
        throw e;
      }
      throw new AssertionError("unexpected " + mode + " access to " + name);
    }
  }

  private static void refusedBundle(Vm vm, Path root, String cls) throws Exception {
    var bundles = new TestBundles(new TestBundles.Config(root, false, 1, List.of(), List.of()));
    bundles.testStarted(cls, METHOD, null, METHOD, null);
    PrintStream original = System.err;
    ByteArrayOutputStream bytes = new ByteArrayOutputStream();
    try (PrintStream out = new PrintStream(bytes, true, StandardCharsets.UTF_8)) {
      System.setErr(out);
      bundles.listenerFailure(vm, new AssertionError("fixture"));
    } finally {
      System.setErr(original);
    }
    if (!bytes.toString(StandardCharsets.UTF_8).contains("not written: java.io.IOException"))
      throw new AssertionError("unsafe bundle path " + cls + ": " + bytes);
  }

  private static void storage() throws Exception {
    Path dir = Files.createTempDirectory("art-storage");
    Path outputs = dir.resolve("outputs"), files = outputs.resolve("googletest/test_outputfiles");
    Vm vm = new Vm(List.of(), "fixture");
    Descriptors.Fd leaked;
    try {
      try {
        vm.instrumentation = new InstrumentationApi(vm, TEST, "en-US", Apk.read(TEST).manifest(), Map.of(), outputs);
        denied(vm, "%2e%2e/escape");
        denied(vm, "nested/%2e%2e/escape");
        denied(vm, "nested%5cescape");
        denied(vm, "nested/%2e%2e");
        denied(vm, "started%3A0/%2e%2e/escape");
        String parameterized = "started/ExampleTest%23adds%5B0%3A%201%2C%202%5D.txt";
        try (OutputStream out = (OutputStream) Descriptors.hostStream(vm, open(vm, parameterized, "w"), true)) {
          out.write(42);
        }
        String literal = parameterized.replace("%3A", "%253A");
        ((OutputStream) Descriptors.hostStream(vm, open(vm, literal, "w"), true)).close();
        try (InputStream in = (InputStream) Descriptors.hostStream(vm, open(vm, parameterized, "r"), false)) {
          if (in.read() != 42) throw new AssertionError("colon and literal %3A collided");
        }
        String colon = java.io.File.separatorChar == '/' ? ":" : "%3A";
        if (!Files.exists(files.resolve("started/ExampleTest#adds[0" + colon + " 1, 2].txt")))
          throw new AssertionError("a parameterized test's file");
        try (OutputStream stream = (OutputStream) Descriptors.hostStream(vm, open(vm, "nested/out", "w"), true)) {
          stream.write(65);
        }
        try (OutputStream stream = (OutputStream) Descriptors.hostStream(vm, open(vm, "nested/out", "wa"), true)) {
          stream.write(66);
        }
        Descriptors.Fd original = open(vm, "nested/out", "r");
        Vm.Obj in = new Vm.Obj("Ljava/io/FileInputStream;");
        in.data = Descriptors.hostStream(vm, original, false);
        Object handle = vm.call(in, "getFD", "()Ljava/io/FileDescriptor;");
        Vm.Obj copy = (Vm.Obj) vm.callStatic(Descriptors.PFD, "dup", "(Ljava/io/FileDescriptor;)" + Descriptors.PFD, handle);
        leaked = (Descriptors.Fd) copy.data;
        if ((int) vm.call(in, "read", "()I") != 65) throw new AssertionError("test storage read");
        vm.call(in, "close", "()V");
        if ((int) vm.call(handle, "valid", "()Z") != 0 || !leaked.host.isOpen()
            || !Arrays.equals(((InputStream) Descriptors.hostStream(vm, leaked, false)).readAllBytes(), new byte[] {66}))
          throw new AssertionError("test storage append or duplicate descriptor");
        Path bundles = Files.createDirectory(dir.resolve("bundles"));
        refusedBundle(vm, bundles, "../escape");
        refusedBundle(vm, bundles, "nested/class");
        if (Files.exists(dir.resolve("escape")) || Files.exists(bundles.resolve("nested")))
          throw new AssertionError("class created an unexpected directory");
        Path unrelated = Files.createDirectories(bundles.resolve("other").resolve(TestBundles.folder("other", METHOD)));
        Path note = Files.writeString(unrelated.resolve("notes"), "keep");
        refusedBundle(vm, bundles, "other");
        if (!Files.readString(note).equals("keep")) throw new AssertionError("removed unrelated file");
        Path outside = Files.writeString(dir.resolve("outside"), "original");
        if (dir.getFileSystem().supportedFileAttributeViews().contains("unix")) {
          Files.createLink(files.resolve("hardlink"), outside);
          denied(vm, "hardlink");
        }
        try {
          Files.createSymbolicLink(files.resolve("link"), dir);
          Files.createSymbolicLink(files.resolve("leaf"), outside);
        } catch (java.nio.file.FileSystemException | UnsupportedOperationException e) {
          if (!System.getProperty("os.name").startsWith("Windows")) throw e;
        }
        if (Files.isSymbolicLink(files.resolve("leaf"))) {
          Files.createSymbolicLink(bundles.resolve("linked"), dir);
          refusedBundle(vm, bundles, "linked");
          Path bundle = Files.createDirectories(bundles.resolve(CLASS).resolve(TestBundles.folder(CLASS, METHOD)));
          Files.createSymbolicLink(bundle.resolve("failure.txt"), outside);
          refusedBundle(vm, bundles, CLASS);
          if (!Files.isSymbolicLink(bundle.resolve("failure.txt"))) throw new AssertionError("removed unrelated link");
          denied(vm, "link/outside");
          denied(vm, "leaf");
          if (!Files.readString(outside).equals("original")) throw new AssertionError("overwrote link target");
        }
      } finally {
        vm.threads.close();
      }
      if (leaked.host.isOpen()) throw new AssertionError("descriptor survived its guest");
    } finally {
      try (var all = Files.walk(dir)) {
        for (Path file : all.sorted(Comparator.reverseOrder()).toList()) Files.delete(file);
      }
    }
  }

  /** A blocked start counts, but has no activity. A reported activity can be consumed exactly once. */
  private static void monitors() throws Exception {
    String monitor = "Landroid/app/Instrumentation$ActivityMonitor;", result = "Landroid/app/Instrumentation$ActivityResult;";
    String activity = "Landroid/app/Activity;", byFilter = "(" + IntentFilters.TYPE + result + "Z)";
    Vm vm = new Vm(List.of(), "fixture");
    try (Database databases = vm.framework.database; GuestThreads threads = vm.threads) {
      InstrumentationApi api = vm.instrumentation = new InstrumentationApi(vm, TEST, "en-US", Apk.read(TEST).manifest(), Map.of());
      var runner = vm.construct("Landroid/app/Instrumentation;");
      var filter = vm.construct(IntentFilters.TYPE, "(Ljava/lang/String;Ljava/lang/String;)V", "pick", "image/*");
      var intent = vm.construct(Intents.TYPE, "(Ljava/lang/String;)V", "pick");
      var block = vm.call(runner, "addMonitor", byFilter + monitor, filter, null, 1);
      if (api.intercept(vm, null, intent, -1)) throw new AssertionError("matched without the requested MIME type");
      Intents.of(intent).mimeType = "image/png";
      if (!api.intercept(vm, null, intent, -1) || vm.call(block, "getLastActivity", "()" + activity) != null
          || (int) vm.call(runner, "checkMonitorHit", "(" + monitor + "I)Z", block, 2) != 0
          || !api.intercept(vm, null, intent, -1) || (int) vm.call(runner, "checkMonitorHit", "(" + monitor + "I)Z", block, 2) != 1
          || api.intercept(vm, null, intent, -1)) throw new AssertionError("blocking or hit count");

      var watch = vm.construct(monitor, byFilter + "V", filter, null, 0);
      vm.call(runner, "addMonitor", "(" + monitor + ")V", watch);
      Screen screen = new Screen(vm.framework, new Vm.Obj(activity), intent);
      if (api.intercept(vm, null, intent, -1)) throw new AssertionError("blocked a nonblocking launch");
      api.activity(vm, screen.activity, "Created");
      if (vm.call(watch, "waitForActivityWithTimeout", "(J)" + activity, 50L) != screen.activity
          || vm.call(watch, "getLastActivity", "()" + activity) != null) throw new AssertionError("monitor did not consume activity");
      api.activity(vm, screen.activity, "Resumed");
      if (vm.call(watch, "waitForActivityWithTimeout", "(J)" + activity, 50L) != screen.activity
          || (int) vm.call(watch, "getHits", "()I") != 1) throw new AssertionError("lifecycle callback changed launch count");
      if (vm.call(runner, "waitForMonitorWithTimeout", "(" + monitor + "J)" + activity, watch, 1L) != null)
        throw new AssertionError("timed-out monitor returned an activity");
      api.activity(vm, screen.activity, "Resumed");
      if (vm.call(watch, "getLastActivity", "()" + activity) != null) throw new AssertionError("timed-out monitor still installed");
    }
  }

  /** Main must be free to service the capture waiting for it on the instrumentation thread. */
  private static void finishDuringCapture() throws Exception {
    Vm vm = new Vm(List.of(), "fixture");
    try (GuestThreads threads = vm.threads) {
      TestBundles bundles = vm.bundles = new TestBundles(null);
      Screen screen = new Screen(vm.framework, new Vm.Obj("Landroid/app/Activity;"), null);
      var pending = TestBundles.class.getDeclaredField("nodesPending");
      pending.setAccessible(true);
      pending.setBoolean(bundles, true);
      var field = TestBundles.class.getDeclaredField("lock");
      field.setAccessible(true);
      var lock = (java.util.concurrent.locks.ReentrantLock) field.get(bundles);
      lock.lock();
      try {
        var finish = new java.util.concurrent.FutureTask<Void>(screen::finish, null);
        Thread main = new Thread(finish, "apksim-test-finishing");
        main.setDaemon(true);
        main.start();
        finish.get(2, java.util.concurrent.TimeUnit.SECONDS);
        if (!screen.finishing || !pending.getBoolean(bundles)) throw new AssertionError("lost pending tree");
      } finally {
        lock.unlock();
      }
    }
  }

  private static String unit(int n, String extra) {
    String body = "class\0" + CLASS + "#" + METHOD + "\0" + extra;
    return "UNIT fixture " + n + " " + body.length() + "\n" + body;
  }

  /** A later successful unit must not hide the earlier listener failure at worker retirement. */
  private static void workerListenerFailure() throws Exception {
    InputStream original = System.in;
    try {
      String input = unit(1, "listener\0no.such.Listener\0") + unit(2, "");
      System.setIn(new ByteArrayInputStream(input.getBytes(StandardCharsets.UTF_8)));
      var worker = new InstrumentationRun.Options(null, null, null, true, false, null);
      String output = run(1, APP, TEST, Map.of(), worker, 0);
      results(output, 0, 2);
      if (!output.contains("APKSIM_UNIT: fixture 2 ") || !output.contains("INSTRUMENTATION_RESULT: shortMsg=1 runner or listener failure"))
        throw new AssertionError(output);
    } finally {
      System.setIn(original);
    }
  }

  /** The runner's listeners and Test Storage, and what the listeners hear of tests that never start. */
  private static void listeners(Path app, Path tests) throws Exception {
    String pkg = "dev.apksim.composeapp.";
    Path outputs = java.nio.file.Files.createTempDirectory("art-outputs"), files = outputs.resolve("googletest/test_outputfiles");
    var options = new InstrumentationRun.Options(null, null, outputs, false, false, null);
    try {
      results(run(0, app, tests, Map.of("class", pkg + "RunnerListenersTest"), options), 0, 8); // one is a test's own status
      for (String heard : List.of("listener", "listener-started")) {
        Path file = files.resolve(heard).resolve(pkg + "RunnerListenersTest#theRunnersListenerHearsTheTest.txt");
        if (java.nio.file.Files.size(file) == 0) throw new AssertionError(file);
      }
      if (java.nio.file.Files.exists(files.resolve("never-written"))) throw new AssertionError("a read made a folder");
      results(run(0, app, tests, Map.of("class", pkg + "ClassFixtureArgumentsTest", "runnerState", "given"), options), 0, 2);
      try (var runs = java.nio.file.Files.list(files.resolve("listener-runs"))) {
        for (Path file : runs.toList())
          if (!java.nio.file.Files.readString(file).equals("started\nfinished\n")) throw new AssertionError(file);
      }

      // The body accepts the 599. Only the runner can tell JUnit this request failed the test.
      String method = "z_anUnmatchedRequestLeftUnclearedFailsItsTest";
      String missed = "no recorded response for POST https://api.apksim.test/v1/elsewhere";
      HarReplay replay = HarReplay.load(Path.of("testapks/composeapp/app/src/androidTest/network/greeting.har"));
      String output = run(1, app, tests, Map.of("class", pkg + "NetworkReplayTest#" + method, "networkReplay", "true",
          "unmatchedOnPurpose", "true", "listener", pkg + "ReplayListener"), options, -1, replay);
      if (!results(output, -2, 1).equals(List.of(method)) || !output.contains(missed)) throw new AssertionError(output);
      String events = Files.readString(files.resolve("replay-listener.txt"));
      if (!events.startsWith("failure " + method + " ") || !events.endsWith(missed + "\nfinished " + method + "\nrun 1 failed 1\n"))
        throw new AssertionError(events);

      // @BeforeClass keeps both tests in one guest. A miss in the first testFinished must not fail the second.
      for (String callback : List.of("testFinished", "testRunFinished")) {
        output = run(1, app, tests, Map.of("class", pkg + "FlakyClassOrderTest", "flakyOnPurpose", "true",
            "listener", pkg + "ReplayListener", "replayMissIn", callback), options, 0, replay);
        results(output, 0, 2);
        if (output.contains("OK (") || !output.contains("INSTRUMENTATION_RESULT: shortMsg=1 runner or listener failure"))
          throw new AssertionError(output);
        events = Files.readString(files.resolve("replay-listener.txt"));
        if (!events.contains(callback + " 599\n") || !events.endsWith("run 2 failed 0\n"))
          throw new AssertionError(events);
      }
    } finally {
      try (var all = java.nio.file.Files.walk(outputs)) {
        for (Path file : all.sorted(Comparator.reverseOrder()).toList()) java.nio.file.Files.delete(file);
      }
    }
    // A failure that others or skipped time may have caused is tried again. This one fails then too, and is told once.
    String twice = run(1, app, tests, Map.of("class", pkg + "LeftBehindTest", "failsOnPurpose", "true"));
    if (!new HashSet<>(results(twice, -2, 3)).equals(Set.of("failsOnPurpose", "aCrashDuringASleepFailsTheTest", "aCrashDuringASleepIsNotTheTestsToCatch")) || !twice.contains("Tests run: 8,  Failures: 3")) throw new AssertionError(twice);

    // What one test was granted is not the next one's, which would skip itself.
    results(run(0, app, tests, Map.of("class", pkg + "LeftBehindGrantTest")), 0, 2);
    // Without a second run there is no skipped time that a worker may have needed.
    results(run(0, app, tests, Map.of("class", pkg + "LeftBehindFixtureTest")), 0, 1);
    // A crash that a test leaves behind ends no run, at an ignored test either. The listeners finish what they are doing.
    String left = run(0, app, tests, Map.of("class", pkg + "LeftBehindIgnoredTest", "listener", pkg + "LeftBehindListener," + pkg + "ReplayListener"));
    results(left, 0, 2);
    results(left, -3, 1);

    // A listener that cannot be made fails the run, and no test.
    PrintStream err = System.err;
    ByteArrayOutputStream said = new ByteArrayOutputStream();
    String missing;
    try (PrintStream out = new PrintStream(said, true, StandardCharsets.UTF_8)) {
      System.setErr(out);
      missing = run(1, app, tests, Map.of("class", pkg + "RunnerListenersTest#theRunnersListenerHearsTheTest", "listener", "no.such.Listener"), InstrumentationRun.Options.NONE, 0);
    } finally {
      System.setErr(err);
    }
    results(missing, 0, 1);
    if (missing.contains("OK (") || !missing.contains("INSTRUMENTATION_RESULT: shortMsg=1 runner or listener failure"))
      throw new AssertionError(missing);
    if (!said.toString(StandardCharsets.UTF_8).contains("1 runner or listener failure(s): the run fails")) throw new AssertionError(said);
  }

  private static void failedTeardown() throws Exception {
    var listener = new AssertionError("listener failed");
    InstrumentationRun.checkTeardown(listener);
    try (Closeable guest = () -> { throw new IOException("Binder callback still running"); }) {
      throw listener;
    } catch (AssertionError e) {
      try {
        InstrumentationRun.checkTeardown(e);
        throw new AssertionError("worker reused after failed shutdown");
      } catch (IOException shutdown) {
        if (shutdown.getCause() != listener) throw shutdown;
      }
    }
  }

  private static void dependencyRecords(String suite, String test) throws Exception {
    String prefix = "INSTRUMENTATION_APKSIM_DEPS: ";
    ByteArrayOutputStream bytes = new ByteArrayOutputStream();
    try (PrintStream out = new PrintStream(bytes, true, StandardCharsets.UTF_8)) {
      out.print("progress");
      TestDependencies deps = new TestDependencies("fixture", out);
      deps.probe("Lfixture/Body;").hit();
      deps.defer(suite, test);
      deps.probe("L\1loader/fixture/Other;").hit();
      deps.defer(suite, "other");
      if (bytes.toString(StandardCharsets.UTF_8).contains(prefix + "T\t")) throw new AssertionError("early result");
      deps.probe("Lfixture/Teardown;").hit();
      out.print("progress");
      deps.finish(suite, null);
      List<String> lines = bytes.toString(StandardCharsets.UTF_8).lines().filter(l -> l.startsWith(prefix))
          .map(l -> l.substring(prefix.length())).toList();
      if (!lines.equals(List.of("P\tfixture/", "C\t0\tfixture.Teardown", "G\t" + suite + "\t0",
          "C\t1\tfixture.Body", "T\t" + suite + "\t" + test + "\t1",
          "C\t2\tfixture.Other", "T\t" + suite + "\tother\t2"))) throw new AssertionError(lines);

      Vm vm = VmTest.vm();
      try (var threads = vm.threads) {
        vm.dependencies = deps;
        var method = (TestDependencies.Probed) vm.definition("Lfixture/Semantics;").declared(
            vm.key("once", "()Ljava/lang/String;"));
        char[] frame = method.insns();
        char[] original = method.line(frame, -1, 0);
        original[0] = TestCoverage.MARK;
        try {
          method.line(frame, -1, 0);
          throw new AssertionError("original marker accepted");
        } catch (IllegalArgumentException expected) {}
        try {
          method.line(original, 0, 0);
          throw new AssertionError("marker accepted twice");
        } catch (IllegalArgumentException expected) {}
      }
    }
    String old = System.setProperty("apksim.deps", "true");
    try {
      String result = run(0, APP, TEST, Map.of("class", suite, "fixture", "given"));
      if (result.indexOf(prefix + "T\t" + suite + "\t" + test) <= result.indexOf("INSTRUMENTATION_STATUS_CODE: 0"))
        throw new AssertionError(result);
    } finally {
      if (old == null) System.clearProperty("apksim.deps");
      else System.setProperty("apksim.deps", old);
    }
  }

  public static void main(String[] args) throws Exception {
    failedTeardown();
    String ruleClass = "dev.apksim.manifestfixture.ClassRuleArgumentsTest";
    String ruleTest = "theClassesFixturesHadTheRunsArguments";
    dependencyRecords(ruleClass, ruleTest);
    String all = run(0, APP, TEST, Map.of("fixture", "given"));
    List<String> methods = results(all, 0, 5);
    if (!methods.equals(results(all, 1, 5)) || !methods.contains(METHOD) || !methods.contains(ruleTest) || !all.contains("OK (5 tests)"))
      throw new AssertionError(all);

    String wrong = run(1, APP, TEST, Map.of("class", ruleClass, "fixture", "wrong"));
    if (!results(wrong, -2, 1).equals(List.of(ruleTest)) || !wrong.contains("the @ClassRule expected")
        || !wrong.contains("@AfterClass expected") || !wrong.contains("the @ClassRule's end expected")) throw new AssertionError(wrong);

    Path self = apk("manifest", "-self-test");
    if (!results(run(0, self, self, Map.of()), 0, 1).equals(List.of("theAppIsTheTest"))) throw new AssertionError("an APK that tests itself");

    Map<String, String> only = Map.of("class", CLASS + "#" + METHOD);
    String failed = run(1, apk("manifest", "-process"), TEST, only);
    if (!results(failed, -2, 1).equals(List.of(METHOD)) || !failed.contains("stack=java.lang.AssertionError")
        || !failed.contains(CLASS + "." + METHOD)) throw new AssertionError(failed);
    observed(only);
    storage();
    monitors();
    finishDuringCapture();
    workerListenerFailure();
    // The process variant fails if a listing ever executes the test.
    String listed = run(0, apk("manifest", "-process"), TEST, Map.of("log", "true", "class", CLASS + "#" + METHOD));
    if (!results(listed, 0, 1).equals(List.of(METHOD))) throw new AssertionError(listed);

    Set<String> together = new HashSet<>();
    for (int i = 0; i < 3; i++) {
      int shard = i;
      List<String> expected = methods.stream().filter(m -> Math.abs((m + "(" + (m.equals(ruleTest) ? ruleClass : CLASS) + ")").hashCode() % 3) == shard).toList();
      String output = run(0, APP, TEST, Map.of("log", "true", "numShards", "3", "shardIndex", String.valueOf(i)));
      List<String> names = results(output, 0, expected.size());
      if (!names.equals(expected) || !Collections.disjoint(together, names)) throw new AssertionError(output);
      together.addAll(names);
    }
    if (!together.equals(new HashSet<>(methods))) throw new AssertionError(together);
    String filtered = run(0, APP, TEST, Map.of("package", "dev.apksim.manifestfixture", "notClass", CLASS + "#" + METHOD,
        "annotation", "org.junit.Test", "log", "true"));
    if (results(filtered, 0, 4).contains(METHOD)) throw new AssertionError(filtered);
    invalid(APP, TEST, Map.of("class", CLASS + "#missing"), "no matching test");
    invalid(APP, TEST, Map.of("numShards", "0"), "numShards");
    invalid(APP, APP, Map.of(), "no <instrumentation>");
    invalid(apk("replaced-class", ""), TEST, Map.of(), "targets");

    String ui = run(0, apk("replaced-class", ""), apk("replaced-class", "-test"), Map.of());
    if (!results(ui, 0, 5).equals(results(ui, 1, 5))) throw new AssertionError(ui);
    Path sample = args.length == 0 ? Path.of("testapks/composeapp/app/build/outputs/apk") : Path.of(args[0]);
    Path app = sample.resolve("debug/app-debug.apk"), tests = sample.resolve("androidTest/debug/app-debug-androidTest.apk");
    if (args.length > 0 || java.nio.file.Files.isRegularFile(app) && java.nio.file.Files.isRegularFile(tests)) {
      compose(app, tests);
      listeners(app, tests);
    }
    System.out.println("ART instrumentation: both fixture suites, selectors, listing, sharding and failure reporting passed");
  }
}

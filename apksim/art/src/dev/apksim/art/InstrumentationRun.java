package dev.apksim.art;

import dev.apksim.ArtManifest;
import dev.apksim.art.GuestReflection.Annotation;
import dev.apksim.dex.DexFile;
import java.io.*;
import java.lang.reflect.Modifier;
import java.nio.file.Path;
import java.util.*;

/** Headless JUnit 4 test bodies executed in the guest. Discovery reads metadata only, even for -e log true. */
final class InstrumentationRun {
  static void haltStuckTest(Vm guest) {
    // halt skips shutdown hooks. Stop child writers and retire temporary files
    // without waiting for a SQLite lock held by the stuck test.
    try { guest.framework.database.shutdown(guest.processes); }
    finally { Standby.halt(1); }
  }

  private static final String JUNIT = "Lorg/junit/", TEST = JUNIT + "Test;", IGNORE = JUNIT + "Ignore;";
  private static final String BEFORE = JUNIT + "Before;", AFTER = JUNIT + "After;";
  private static final String BEFORE_CLASS = JUNIT + "BeforeClass;", AFTER_CLASS = JUNIT + "AfterClass;";
  private static final Set<String> HOOKS = Set.of(BEFORE, AFTER, BEFORE_CLASS, AFTER_CLASS);
  private static final Set<String> RUNNERS = Set.of("Landroidx/test/ext/junit/runners/AndroidJUnit4;",
      "Landroidx/test/internal/runner/junit4/AndroidJUnit4ClassRunner;", "Landroidx/test/runner/AndroidJUnit4;", "Lorg/junit/runners/JUnit4;", "Lorg/junit/runners/BlockJUnit4ClassRunner;");

  private record Method(String owner, String name, Map<String, Annotation> annotations, String reportClass) {
    Method(String owner, String name, Map<String, Annotation> annotations) { this(owner, name, annotations, null); }
    String reported(Suite suite) { return reportClass == null ? suite.name : reportClass; }
    TestListeners.Test described(Suite suite) {
      return new TestListeners.Test(reported(suite), name, annotations.isEmpty() ? null : baseName(name));
    }
    void run(Vm vm, Object instance) {
      if (instance == null) vm.callStatic(owner, name, "()V");
      else vm.call(instance, name, "()V");
    }
  }

  private static final class Suite {
    final String type, name;
    final List<Method> methods = new ArrayList<>();
    final Set<String> annotations = new HashSet<>();
    final Map<String, List<Method>> hooks = new HashMap<>();
    String error, custom;
    boolean rules, classRule, shareClass, nameOrder, startsApp;
    DexFile.FieldRef resource;
    Object activeResource;

    Suite(String type, String name) { this.type = type; this.name = name; }

    boolean ignores(Method m) { return annotations.contains(IGNORE) || m.annotations.containsKey(IGNORE); }

    boolean shared() { return custom == null && (shareClass || classRule || hooks.containsKey(BEFORE_CLASS) || hooks.containsKey(AFTER_CLASS)); }

    void expand(Vm vm) {
      // JUnit's IgnoredClassRunner reports one class description with a null method name.
      if (annotations.contains(IGNORE) && (!methods.isEmpty() || custom != null)) {
        methods.clear();
        methods.add(new Method(type, "null", Map.of()));
        return;
      }
      if (classRule && custom == null && vm.definition(GuestJUnit.BLOCK) != null) custom = GuestJUnit.BLOCK;
      if (custom == null) return;
      Map<String, Method> byName = new HashMap<>();
      for (Method method : methods) byName.put(method.name, method);
      methods.clear();
      for (GuestJUnit.Test test : new GuestJUnit(vm, custom, type).tests()) {
        Method method = byName.get(baseName(test.name()));
        methods.add(new Method(type, test.name(), method == null ? Map.of() : method.annotations, test.owner()));
      }
    }

    void inspect(Vm vm, DexFile file, int index, Set<String> seen) {
      int offset = file.classDefOffset(index), directory = file.i32(offset + 20);
      if (directory != 0) {
        var tags = vm.reflection.annotations(file, file.i32(directory), 1, null);
        annotations.addAll(tags.keySet());
        Annotation order = tags.get(JUNIT + "FixMethodOrder;");
        if (order != null && order.values().get("value") instanceof DexFile.FieldRef sorter)
          nameOrder = sorter.name().equals("NAME_ASCENDING");
        Annotation runWith = tags.get("Lorg/junit/runner/RunWith;");
        if (runWith != null && runWith.values().get("value") instanceof Vm.Type runner && !RUNNERS.contains(runner.descriptor()))
          custom = runner.descriptor();
        int fields = file.i32(directory + 4), count = fields + file.i32(directory + 8);
        for (int i = 0; i < count; i++) {
          int entry = directory + 16 + 8 * i;
          var marks = vm.reflection.annotations(file, file.i32(entry + 4), 1, null);
          if (marks.containsKey(JUNIT + "Rule;")) rules = true;
          if (marks.containsKey(JUNIT + "ClassRule;")) {
            // Without a bundled JUnit we can wrap the class in one ExternalResource field.
            // Leave rule ordering, factory methods and arbitrary TestRules to the guest runner.
            if (!classRule && i < fields) {
              var ref = file.field(file.i32(entry));
              if (ref.type().equals(InstrumentationApi.RESOURCE)) {
                var field = vm.definition(ref.owner()).field(ref.name(), ref.type(), true);
                if (field != null && Modifier.isPublic(field.access())) resource = ref;
              }
            } else resource = null;
            classRule = true;
          }
          if (i < fields || !marks.containsKey(TEST) && Collections.disjoint(marks.keySet(), HOOKS)) continue;
          var ref = file.method(file.i32(entry));
          if (!seen.add(ref.name() + ref.descriptor())) continue;
          Method method = new Method(ref.owner(), ref.name(), marks);
          int access = file.methodAccess(index, ref.name(), ref.descriptor());
          boolean classHook = marks.containsKey(BEFORE_CLASS) || marks.containsKey(AFTER_CLASS);
          if (!Modifier.isPublic(access) || Modifier.isStatic(access) != classHook || !ref.descriptor().equals("()V"))
            error = "invalid JUnit method " + ref.name() + ref.descriptor();
          if (marks.containsKey(TEST)) methods.add(method);
          for (String mark : marks.keySet()) if (HOOKS.contains(mark)) {
            var list = hooks.computeIfAbsent(mark, k -> new ArrayList<>());
            if (mark.equals(BEFORE) || mark.equals(BEFORE_CLASS)) list.add(0, method);
            else list.add(method);
          }
        }
      }
      int parent = file.i32(offset + 8);
      if (parent == -1) return;
      String base = file.type(parent);
      DexFile next = vm.declaringDex(base);
      if (next != null) inspect(vm, next, next.classDefIndex(base.substring(1, base.length() - 1)), seen);
    }

    void startClass(Vm vm) {
      if (classRule) {
        if (resource == null) throw new UnsupportedOperationException("this @ClassRule needs JUnit 4 in the test APK");
        Object value = Objects.requireNonNull(vm.callField(resource.owner(), resource.name(), resource.type()), "null @ClassRule");
        vm.call(value, "before", "()V");
        activeResource = value;
      }
    }

    void finishClass(Vm vm) {
      try { after(vm, null); }
      catch (RuntimeException | AssertionError failure) {
        try { if (activeResource != null) vm.call(activeResource, "after", "()V"); }
        catch (RuntimeException | AssertionError cleanup) { failure.addSuppressed(cleanup); }
        throw failure;
      }
      if (activeResource != null) vm.call(activeResource, "after", "()V");
    }

    void before(Vm vm, Object instance) {
      if (custom != null) return;
      for (Method hook : hooks.getOrDefault(instance == null ? BEFORE_CLASS : BEFORE, List.of())) hook.run(vm, instance);
    }

    void after(Vm vm, Object instance) {
      if (custom != null) return;
      RuntimeException failure = null;
      for (Method hook : hooks.getOrDefault(instance == null ? AFTER_CLASS : AFTER, List.of())) {
        try { hook.run(vm, instance); }
        catch (RuntimeException e) {
          if (failure == null) failure = e;
          else failure.addSuppressed(e);
        }
      }
      if (failure != null) throw failure;
    }

    private void guestJUnit(Vm vm, String runner, String name) {
      Object block = vm.construct(runner, "(Ljava/lang/Class;)V", vm.classObject(type));
      List<?> tests = (List<?>) vm.bridge.toHost(vm.call(block, "computeTestMethods", "()Ljava/util/List;"), List.class);
      for (Object test : tests) {
        if (!name.equals(vm.call(test, "getName", "()Ljava/lang/String;"))) continue;
        Object statement = vm.call(block, "methodBlock", "(Lorg/junit/runners/model/FrameworkMethod;)Lorg/junit/runners/model/Statement;", test);
        vm.call(statement, "evaluate", "()V");
        return;
      }
      throw new IllegalArgumentException("no JUnit test " + name);
    }

    void test(Vm vm, Method m) {
      // An Android test APK normally has JUnit in its own DEX. Its own runner applies @Rules, test fixtures,
      // timeouts and expected exceptions. Keep discovery and reporting on the host for APKs without JUnit too.
      if (custom != null) {
        new GuestJUnit(vm, custom, type).run(m.reported(this), m.name);
        vm.threads.checkFailure();
        return;
      }
      String runner = GuestJUnit.BLOCK;
      if (vm.definition(runner) != null) {
        guestJUnit(vm, runner, m.name);
        vm.threads.checkFailure();
        return;
      }
      if (rules) throw new UnsupportedOperationException("@Rule needs JUnit 4 in the test APK");
      Object instance = vm.construct(type);
      try {
        before(vm, instance);
        var attrs = m.annotations.get(TEST).values();
        Vm.Type expected = (Vm.Type) attrs.get("expected");
        if (expected != null && expected.descriptor().equals(JUNIT + "Test$None;")) expected = null;
        long start = System.nanoTime();
        try {
          m.run(vm, instance);
          if (expected != null) throw new AssertionError("Expected exception: " + expected.getTypeName());
        } catch (Vm.Thrown e) {
          if (expected == null || !vm.isInstance(e.value, expected.descriptor())) throw e;
        }
        if (attrs.get("timeout") instanceof Number timeout && timeout.longValue() > 0 &&
            (System.nanoTime() - start) / 1_000_000 >= timeout.longValue())
          throw new AssertionError("test timed out after " + timeout + " milliseconds");
      } finally {
        after(vm, instance);
      }
      vm.threads.checkFailure();
    }
  }

  private static String baseName(String method) {
    int at = method.indexOf('[');
    return at < 0 ? method : method.substring(0, at);
  }

  private static List<String> selectors(String arg) {
    if (arg == null) return List.of();
    List<String> result = new ArrayList<>();
    StringBuilder part = new StringBuilder();
    for (int i = 0; i < arg.length(); i++) {
      char ch = arg.charAt(i);
      if (ch == '\\' && i + 1 < arg.length() && (arg.charAt(i + 1) == ',' || arg.charAt(i + 1) == '\\')) part.append(arg.charAt(++i));
      else if (ch != ',') part.append(ch);
      else {
        if (!part.toString().isBlank()) result.add(part.toString().trim());
        part.setLength(0);
      }
    }
    if (!part.toString().isBlank()) result.add(part.toString().trim());
    return result;
  }

  private static boolean in(String name, List<String> packages) {
    return packages.stream().anyMatch(p -> name.startsWith(p + "."));
  }

  private static boolean annotated(Suite suite, Method method, String name) {
    String type = "L" + name.replace('.', '/') + ";";
    return suite.annotations.contains(type) || method.annotations.containsKey(type);
  }

  private static List<Suite> discover(Vm vm, Apk tests, Map<String, String> args) {
    int shards = Integer.parseInt(args.getOrDefault("numShards", "1").trim());
    int shard = Integer.parseInt(args.getOrDefault("shardIndex", "0").trim());
    if (shards < 1 || shard < 0 || shard >= shards) throw new IllegalArgumentException("invalid numShards/shardIndex");
    var only = selectors(args.get("class"));
    var exclude = selectors(args.get("notClass"));
    var packages = selectors(args.get("package"));
    var skip = selectors(args.get("notPackage"));
    var includeTags = selectors(args.get("annotation"));
    var excludeTags = selectors(args.get("notAnnotation"));
    Set<String> missing = new LinkedHashSet<>(only);
    var suites = new ArrayList<Suite>();
    int selected = 0;
    for (DexFile file : tests.files()) for (int i = 0; i < file.classDefsSize; i++) {
      int flags = file.classAccess(i);
      if (!Modifier.isPublic(flags) || Modifier.isAbstract(flags)) continue;
      String type = file.className(i), name = vm.binaryName(type);
      if (!only.isEmpty() ? only.stream().noneMatch(c -> c.equals(name) || c.startsWith(name + "#"))
          : name.contains("$") || in(name, List.of("android", "androidx", "kotlin", "kotlinx", "org.junit", "org.hamcrest", "junit"))) continue;
      if (exclude.contains(name) || !packages.isEmpty() && !in(name, packages) || in(name, skip)) continue;
      Suite suite = new Suite(type, name);
      suite.inspect(vm, file, i, new HashSet<>());
      suite.shareClass = Boolean.parseBoolean(args.get("apksimShareClass"));
      int starts = vm.instrumentation.starts;
      suite.expand(vm);
      // JUnit asks for the list again in front of each test: with one guest for all, the second would find the first's app.
      suite.startsApp = vm.instrumentation.starts != starts;
      if (!suite.methods.isEmpty() && vm.declaringDex(type) != file)
        throw new IllegalArgumentException("test class shadowed by the app: " + name);
      suite.methods.removeIf(method -> {
        String selector = name + "#" + method.name;
        String group = name + "#" + baseName(method.name);
        missing.remove(name);
        missing.remove(selector);
        missing.remove(group);
        return !only.isEmpty() && !only.contains(name) && !only.contains(selector) && !only.contains(group)
            || exclude.contains(selector) || exclude.contains(group) || exclude.contains(method.reported(suite))
            || !includeTags.stream().allMatch(t -> annotated(suite, method, t))
            || excludeTags.stream().anyMatch(t -> annotated(suite, method, t));
      });
      selected += suite.methods.size();
      suite.methods.removeIf(m -> Math.abs((m.name + "(" + m.reported(suite) + ")").hashCode() % shards) != shard);
      // JUnit 4's default MethodSorters.DEFAULT orders by the signed name hash, with the name for collisions.
      if (suite.custom == null) suite.methods.sort(suite.nameOrder ? Comparator.comparing(Method::name) : Comparator.comparingInt((Method m) -> m.name.hashCode()).thenComparing(Method::name));
      if (!suite.methods.isEmpty()) suites.add(suite);
    }
    if (!missing.isEmpty()) throw new IllegalArgumentException("no matching test: " + missing);
    if (selected == 0) throw new IllegalArgumentException("no tests matched");
    suites.sort(Comparator.comparing(s -> s.name));
    return suites;
  }

  // Null flags keep the default single process. An empty list still requests declared processes.
  record Options(TestBundles.Config bundles, Path coverage, Path testOutputs, boolean testWorker, boolean pooled,
                 Vm[] activeVm, boolean nativeWebView, boolean moveSharedData, List<String> childFlags,
                 TestMovies.Config movies) {
    Options(TestBundles.Config bundles, Path coverage, Path testOutputs, boolean testWorker, boolean pooled, Vm[] activeVm) {
      this(bundles, coverage, testOutputs, testWorker, pooled, activeVm, false, false, null, null);
    }
    static final Options NONE = new Options(null, null, null, false, false, null);
  }

  private final String id;
  private final int total;
  private final PrintStream out;
  private int current, failures, executed;
  private String last;

  private InstrumentationRun(String runner, List<Suite> suites, PrintStream out) {
    id = runner.substring(runner.lastIndexOf('.') + 1);
    total = suites.stream().mapToInt(s -> s.methods.size()).sum();
    this.out = out;
  }

  private void status(Suite suite, Method method, int code, String trace) {
    String className = method.reported(suite);
    String heading = code == 1 ? className.equals(last) ? "" : "\n" + className + ":" : ".";
    last = className;
    synchronized (out) {
      out.println("INSTRUMENTATION_STATUS: class=" + className);
      out.println("INSTRUMENTATION_STATUS: current=" + current);
      out.println("INSTRUMENTATION_STATUS: id=" + id);
      out.println("INSTRUMENTATION_STATUS: numtests=" + total);
      if (trace != null) out.println("INSTRUMENTATION_STATUS: stack=" + trace);
      out.println("INSTRUMENTATION_STATUS: stream=" + (code == -2 ? "\nError in " + method.name + "(" + className + "):\n" + trace : heading));
      out.println("INSTRUMENTATION_STATUS: test=" + method.name);
      out.println("INSTRUMENTATION_STATUS_CODE: " + code);
    }
  }

  static String trace(Vm vm, Throwable failure) {
    StringWriter text = new StringWriter();
    PrintWriter out = new PrintWriter(text);
    if (failure instanceof Vm.Thrown e) {
      vm.stack.report(vm, e, out);
      // The VM wrapper owns suppressed hook failures, separate from the guest exception.
      for (Throwable other : e.getSuppressed()) {
        out.print("Suppressed: ");
        if (other instanceof Vm.Thrown hook) vm.stack.report(vm, hook, out);
        else other.printStackTrace(out);
      }
    } else failure.printStackTrace(out);
    return text.toString();
  }

  static int run(Path apk, Path testApk, Map<String, String> args, String locale, String device, String permissions,
      Connectivity.Profile profile, GuestNatives.Mode nativeMode, List<Path> plugins, Main.Environment environment) throws Exception {
    return run(apk, testApk, args, locale, device, permissions, profile, nativeMode, plugins, environment, Options.NONE);
  }

  private record WorkerUnit(String nonce, String number, Map<String, String> args) {}

  private static List<String> nullSeparated(byte[] body) {
    List<String> out = new ArrayList<>();
    int start = 0;
    for (int i = 0; i < body.length; i++) {
      if (body[i] == 0) {
        out.add(new String(body, start, i - start, java.nio.charset.StandardCharsets.UTF_8));
        start = i + 1;
      }
    }
    return out;
  }

  private static WorkerUnit readUnit(InputStream in) {
    try {
      StringBuilder line = new StringBuilder();
      for (int b; (b = in.read()) != '\n'; ) {
        if (b < 0 || line.length() > 200) return null;
        line.append((char) b);
      }
      String[] head = line.toString().split(" ");
      int length = head.length == 4 && head[0].equals("UNIT") ? Integer.parseInt(head[3]) : -1;
      if (length < 0 || length > (64 << 20)) return null;
      byte[] body = in.readNBytes(length);
      if (body.length < length) return null;
      List<String> pairs = nullSeparated(body);
      Map<String, String> map = new LinkedHashMap<>();
      for (int i = 0; i + 1 < pairs.size(); i += 2) map.put(pairs.get(i), pairs.get(i + 1));
      return new WorkerUnit(head[1], head[2], map);
    } catch (IOException | NumberFormatException e) {
      return null;
    }
  }

  private static long cpuMillis() {
    return ProcessHandle.current().info().totalCpuDuration().map(java.time.Duration::toMillis).orElse(-1L);
  }

  private static String expectedOf(Method m) {
    Annotation ann = m.annotations.get(TEST);
    if (ann != null && ann.values().get("expected") instanceof Vm.Type exp
        && !exp.descriptor().equals(JUNIT + "Test$None;")) return exp.descriptor();
    return null;
  }

  static int run(Path apk, Path testApk, Map<String, String> args, String locale, String device, String permissions,
      Connectivity.Profile profile, GuestNatives.Mode nativeMode, List<Path> plugins, Main.Environment environment,
      Options options) throws Exception {
    return run(Apk.read(apk), apk, testApk, args, locale, device, permissions, profile, nativeMode, plugins, environment, options);
  }

  static int run(Apk archive, Path apk, Path testApk, Map<String, String> args, String locale, String device, String permissions,
      Connectivity.Profile profile, GuestNatives.Mode nativeMode, List<Path> plugins, Main.Environment environment,
      Options options) throws Exception {
    // A library's test APK tests itself: it is the app too.
    boolean self = java.nio.file.Files.isSameFile(apk, testApk) || java.nio.file.Files.isRegularFile(apk) && java.nio.file.Files.size(apk) == java.nio.file.Files.size(testApk) && java.nio.file.Files.mismatch(apk, testApk) == -1;
    Apk tests = self ? archive : Apk.read(testApk);
    ArtManifest manifest = archive.manifest();
    if (Boolean.getBoolean("apksim.deps") && (options.coverage != null ||
        options.childFlags != null && manifest.hasSecondaryProcesses()))
      throw new IllegalArgumentException("ART dependency recording requires one process without --coverage");
    // Child VMs don't contribute coverage or report replay misses to the runner.
    if (options.childFlags != null && manifest.hasSecondaryProcesses() &&
        (options.coverage != null || environment.replay() != null))
      throw new IllegalArgumentException("ART multi-process instrumentation cannot combine --processes declared with --coverage or --network replay");
    String runner = tests.manifest().instrumentation();
    if (runner == null) throw new IllegalArgumentException(testApk.getFileName() + " has no <instrumentation>");
    if (!manifest.packageName().equals(tests.manifest().instrumentationTarget()))
      throw new IllegalArgumentException(testApk.getFileName() + " targets " + tests.manifest().instrumentationTarget() + ", not " + manifest.packageName());
    var files = new ArrayList<>(archive.files());
    if (!self) files.addAll(tests.files());

    PrintStream out = System.out;
    CallShapes.lasting = false; // what a guest compiled goes with it
    InputStream protocolIn = null;
    if (options.pooled || options.testWorker) {
      protocolIn = new BufferedInputStream(System.in);
      System.setIn(InputStream.nullInputStream());
      System.err.println("[apksim] pool: ready");
      System.err.flush();
    }

    if (options.pooled) {
      byte[] body = protocolIn.readAllBytes();
      List<String> pairs = nullSeparated(body);
      if (pairs.isEmpty()) return 0;
      Map<String, String> merged = new LinkedHashMap<>(args);
      for (int i = 0; i + 1 < pairs.size(); i += 2) merged.put(pairs.get(i), pairs.get(i + 1));
      args = merged;
    }

    List<Path> hostPlugins = new ArrayList<>(plugins);
    GuestPlugins guests = plugins.isEmpty() ? null : GuestPlugins.take(hostPlugins);

    if (options.testWorker) {
      TestCoverage coverage = options.coverage == null ? null
          : new TestCoverage(options.coverage, manifest.packageName(), apk, testApk, archive.files(), tests.files());
      TestBundles bundles = options.bundles == null ? null : new TestBundles(options.bundles);
      int totalFailures = 0, brokenListeners = 0;
      try (ServicePlugins manager = hostPlugins.isEmpty() ? null : ServicePlugins.open(null, hostPlugins)) {
        long fromCpu = cpuMillis();
        WorkerUnit unit;
        while ((unit = readUnit(protocolIn)) != null) {
          Map<String, String> unitArgs = new LinkedHashMap<>(args);
          unitArgs.putAll(unit.args);
          boolean list = Boolean.parseBoolean(unitArgs.get("log"));
          Outcome result = runOnce(apk, testApk, archive, tests, manifest, runner, files, unitArgs, locale, device,
              permissions, profile, nativeMode, manager, guests, environment, options,
              list ? null : bundles, list ? null : coverage, out, false);
          totalFailures += result.failures;
          brokenListeners += result.brokenListeners;
          long toCpu = cpuMillis();
          synchronized (out) {
            out.print("\nAPKSIM_UNIT: " + unit.nonce + " " + unit.number + " " + fromCpu + " " + toCpu + "\n");
            out.flush();
          }
          fromCpu = toCpu;
        }
      } finally {
        if (coverage != null) coverage.write();
      }
      // UNIT ends each request. EOF retires the process, which workers.py checks separately.
      finish(out, brokenListeners);
      return totalFailures == 0 && brokenListeners == 0 ? 0 : 1;
    }

    boolean list = Boolean.parseBoolean(args.get("log"));
    TestCoverage coverage = options.coverage == null || list ? null
        : new TestCoverage(options.coverage, manifest.packageName(), apk, testApk, archive.files(), tests.files());
    TestBundles bundles = options.bundles == null || list ? null : new TestBundles(options.bundles);
    Outcome result;
    try (ServicePlugins manager = hostPlugins.isEmpty() || list ? null : ServicePlugins.open(null, hostPlugins)) {
      result = runOnce(apk, testApk, archive, tests, manifest, runner, files, args, locale, device, permissions,
          profile, nativeMode, manager, list ? null : guests, environment, options, bundles, coverage, out, true);
    } finally {
      if (coverage != null) coverage.write();
    }
    return result.failures == 0 && result.brokenListeners == 0 ? 0 : 1;
  }

  private record Outcome(int failures, int brokenListeners) {}

  /** Assertion failures still complete an instrumentation. A broken runner cancels it,
   * including when the caller sees only stdout (am instrument) or the worker's last frame. */
  private static void finish(PrintStream out, int broken) {
    if (broken != 0) out.println("INSTRUMENTATION_RESULT: shortMsg=" + broken + " runner or listener failure(s)");
    out.println("INSTRUMENTATION_CODE: " + (broken == 0 ? -1 : 0));
    out.flush();
  }

  // A failed last listener may be the primary exception from try-with-resources.
  // Never turn a simultaneous failure to drain the guest into a recoverable test result.
  static void checkTeardown(Throwable failure) throws IOException {
    for (Throwable close : failure.getSuppressed()) {
      if (close instanceof IOException)
        throw new IOException("cannot reuse ART worker after guest shutdown failed", failure);
    }
  }

  /** The app may fail on its own thread as its listeners are told something: the seconds they have to finish, or one half way through would fail too. */
  private static final int LISTENERS = 10;

  private static void finishCallbacks(Vm guest, TestListeners listeners, Runnable callbacks) {
    try {
      InstrumentationApi.test(guest, callbacks, LISTENERS);
    } finally {
      // JUnit already has this test's outcome. Drain new misses before a shared guest starts its next test.
      String missed = HarReplay.takeUnmatched(guest);
      if (missed != null) {
        listeners.failures++;
        System.err.println("[apksim] listener failed during network replay: " + missed);
      }
    }
  }

  /** Closes what a test left open. False when this guest should not run another: it could not, or the heap is filling up. */
  private static boolean leave(Vm guest) {
    try {
      if (!guest.framework.finished()) guest.framework.closeAll();
      for (int i = 0; i < 64 && guest.framework.loopers.dispatch(guest.framework.now()); i++) {} // what closing posted is this test's
      guest.threads.checkFailure();
      guest.instrumentation.grants.run(); // a test that asks whether it has a permission would skip itself
    } catch (RuntimeException | AssertionError e) {
      System.err.println("[apksim] closing the app after a test: " + trace(guest, e));
      return false;
    }
    for (var pool : java.lang.management.ManagementFactory.getMemoryPoolMXBeans()) {
      var left = pool.getType() == java.lang.management.MemoryType.HEAP ? pool.getCollectionUsage() : null;
      if (left != null && left.getMax() > 0 && left.getUsed() > left.getMax() / 2) return false;
    }
    return true;
  }

  /** Ends a guest between two tests. How many listeners of its run broke. */
  private static int retire(Vm guest, TestListeners listeners) {
    int broken = 0;
    try (Database databases = guest.framework.database; GuestThreads threads = guest.threads) {
      if (listeners != null) finishCallbacks(guest, listeners, listeners::runFinished);
      broken = guest.instrumentation.finished(guest);
    } catch (RuntimeException | AssertionError e) {
      System.err.println("[apksim] after the last test of an app: " + trace(guest, e));
    }
    guest.net.flush();
    if (guest.nativeWebView) dev.apksim.webview.Mac.reset();
    return broken + (listeners == null ? 0 : listeners.failures);
  }

  /** Makes the device around a guest and starts the app there, up to its first idle moment. */
  private interface AppStart { void startIn(Vm vm) throws IOException; }

  private static Outcome runOnce(Path apk, Path testApk, Apk archive, Apk tests, ArtManifest manifest, String runner,
      List<DexFile> files, Map<String, String> args, String locale, String device, String permissions,
      Connectivity.Profile profile, GuestNatives.Mode nativeMode, ServicePlugins manager, GuestPlugins guests,
      Main.Environment environment, Options options, TestBundles bundles, TestCoverage coverage,
      PrintStream out, boolean emitFooter) throws Exception {
    long start = System.nanoTime();
    TestDependencies deps = Boolean.getBoolean("apksim.deps") && !Boolean.parseBoolean(args.get("log"))
        ? new TestDependencies(manifest.packageName(), out) : null;
    AppStart world = vm -> {
      vm.nativeWebView = options.nativeWebView;
      vm.resources.install(archive.installed(), locale);
      Locale.setDefault(vm.resources.locale());
      Framework app = vm.framework;
      // A hub lives exactly as long as this guest, including any class fixtures. Give each child
      // only the target APK, never the tests.
      if (options.childFlags != null && manifest.hasSecondaryProcesses())
        vm.processes = ArtProcesses.createHub(vm, apk, options.childFlags);
      Resources resources = vm.resources;
      manifest.resources = id -> {
        var value = resources.resolve(id, 0);
        return value == null ? 0 : value.data();
      };
      DisplayControls.device(app, device, environment.deviceKind());
      ArtSkin.of(vm).launch(app, environment.skin(), environment.explicitDevice(), environment.deviceKind());
      app.prompts.policy(permissions);
      environment.apply(vm);
      if (manager != null) manager.attach(vm);
      if (guests != null) guests.attach(vm);
      vm.natives.moveSharedData = options.moveSharedData;
      if (nativeMode != GuestNatives.Mode.OFF) vm.natives.enable(archive.installed().libraries(), nativeMode);
      vm.instrumentation.start(vm, runner, manifest.application());
      vm.instrumentation.grants = app.context.permissions.keep();
      for (String b : environment.broadcasts()) Broadcasts.sendShell(vm, b);
      InstrumentationApi.idle(vm);
    };
    Vm scanner = new Vm(files, manifest.packageName());
    scanner.dependencies = deps;
    List<Suite> suites = new ArrayList<>();
    int brokenListeners = 0;
    try (Database databases = scanner.framework.database; GuestThreads threads = scanner.threads;
         java.io.Closeable processes = () -> { if (scanner.processes != null) scanner.processes.finishGuest(); };
         java.io.Closeable own = () -> { if (scanner.framework.guestPlugins != null) scanner.framework.guestPlugins.close(); }) {
      scanner.instrumentation = new InstrumentationApi(scanner, testApk, locale, tests.manifest(), args, options.testOutputs);
      environment.initialize(scanner, profile);
      scanner.framework.manifest = manifest;
      // A @Parameters method may ask the runner for its tests. One that cannot be made fails each test below.
      try { scanner.instrumentation.make(scanner, runner); }
      catch (RuntimeException | AssertionError e) {
        System.err.println("[apksim] making " + runner + " failed: " + trace(scanner, e));
        scanner.instrumentation.publish(scanner);
      }
      scanner.instrumentation.app = () -> {
        try { world.startIn(scanner); }
        catch (IOException e) { throw new UncheckedIOException(e); }
      };
      InstrumentationApi.test(scanner, () -> suites.addAll(discover(scanner, tests, args)));
      if (scanner.instrumentation.app == null) {
        brokenListeners += scanner.instrumentation.finished(scanner);
        scanner.net.flush();
      }
    }
    if (scanner.instrumentation.app == null) {
      if (scanner.nativeWebView) dev.apksim.webview.Mac.reset();
      if (manager != null) manager.reset();
    }
    if (deps != null) deps.finish("*", null);
    InstrumentationRun report = new InstrumentationRun(runner, suites, out);
    boolean list = Boolean.parseBoolean(args.get("log"));
    boolean listIgnored = Boolean.parseBoolean(args.get("apksimListIgnored"));
    System.err.printf("[apksim] instrumentation %s: %d tests%n", runner, report.total);
    // Listeners live in a guest, and an ignored test starts none: the next guest's hear of it, or the last one's.
    List<TestListeners.Test> unheard = new ArrayList<>(), trailing = new ArrayList<>();
    Method lastRun = null;
    for (Suite suite : suites) for (Method m : suite.methods) {
      if (suite.ignores(m)) trailing.add(m.described(suite));
      else { lastRun = m; trailing.clear(); }
    }
    Method end = lastRun;
    // As on a phone, the tests of a process share the app: starting it for each took most of a run. What an earlier test left
    // behind fails no test, and neither does time that was skipped while a worker needed it: one that fails after others or after
    // a skip runs once more, in an app of its own and in real time, and only that counts. Records of what one test alone did
    // need a guest for each.
    boolean keep = !Boolean.parseBoolean(args.get("apksimFreshApp")) && deps == null && manager == null && guests == null
        && environment.replay() == null && options.childFlags == null;
    Vm kept = null;
    TestListeners keptListeners = null;
    for (Suite suite : suites) {
      // Class fixtures need static state that starts and ends with the class.
      if ((suite.shared() || suite.startsApp) && kept != null) {
        brokenListeners += retire(kept, keptListeners);
        if (options.activeVm != null) options.activeVm[0] = null;
        kept = null;
        keptListeners = null;
      }
      boolean lasting = keep && !suite.shared() && !suite.startsApp;
      // Not for a class with fixtures, whose tests belong together, nor for what records or replays a run.
      boolean rerun = !suite.shared() && deps == null && manager == null && guests == null && environment.replay() == null && options.childFlags == null;
      List<Method> runnable = suite.methods.stream().filter(m -> !suite.ignores(m)).toList();
      Vm vm = kept;
      TestListeners listeners = keptListeners;
      String setupFailure = null;
      boolean setupAssumption = false;
      boolean again = false;
      for (int i = 0; i < suite.methods.size(); i++) {
        Method method = suite.methods.get(i);
        if (!again) {
          report.current++;
          report.status(suite, method, 1, null);
        }
        if (list || !runnable.contains(method)) {
          if (listeners == null) unheard.add(method.described(suite));
          else {
            TestListeners told = listeners;
            try { finishCallbacks(vm, told, () -> told.ignored(method.described(suite))); }
            catch (RuntimeException | AssertionError e) { // of what an earlier test left behind: no reason to end the run
              System.err.println("[apksim] at an ignored test: " + trace(vm, e));
              if (lasting) {
                brokenListeners += retire(vm, told);
                if (options.activeVm != null) options.activeVm[0] = null;
                kept = vm = null;
                keptListeners = listeners = null;
              }
            }
          }
          report.status(suite, method, (!list || listIgnored) && !runnable.contains(method) ? -3 : 0, null);
          continue;
        }
        if (setupFailure != null) {
          if (!setupAssumption) report.failures++;
          report.status(suite, method, setupAssumption ? -4 : -2, setupFailure);
          continue;
        }
        if (!again) report.executed++;
        boolean first = vm == null, used = !first, retried = again;
        boolean last = lasting ? method == end : !suite.shared() || runnable.get(runnable.size() - 1) == method;
        if (first) vm = new Vm(files, manifest.packageName());
        Vm guest = vm;
        if (options.activeVm != null) options.activeVm[0] = guest;
        // Only where a test that needed the time can have it in a second run. Processes of one app also share their uptime,
        // which one of them cannot move.
        guest.framework.skipsIdle = rerun && !retried && !environment.realtimeClock();
        guest.bundles = bundles;
        guest.dependencies = deps;
        guest.coverage = coverage;
        if (options.movies != null) guest.movies = new TestMovies(options.movies, method.reported(suite), method.name);
        int code = 0;
        boolean ready = !first, classStarted = !first;
        String trace = null;
        Throwable failure = null;
        TestListeners.Test described = method.described(suite);
        boolean started = false;
        if (bundles != null) {
          bundles.testStarted(method.reported(suite), method.name, method.owner, baseName(method.name), expectedOf(method));
        }
        try {
          if (suite.error != null) throw new UnsupportedOperationException(suite.error);
          if (first) {
            vm.instrumentation = new InstrumentationApi(vm, testApk, locale, tests.manifest(), args, options.testOutputs);
            environment.initialize(vm, profile);
            vm.framework.manifest = manifest;
            world.startIn(vm);
            vm.instrumentation.started(vm);
            TestListeners[] made = new TestListeners[1];
            InstrumentationApi.test(guest, () -> made[0] = TestListeners.create(guest));
            listeners = made[0];
            if (listeners != null) {
              TestListeners told = listeners;
              InstrumentationApi.test(guest, () -> {
                told.runStarted(runner, suite.shared() ? suite.methods.stream().map(m -> m.described(suite)).toList() : List.of(described));
                unheard.forEach(told::ignored);
              }, LISTENERS);
              unheard.clear();
            }
            if (suite.shared()) {
              InstrumentationApi.test(guest, () -> suite.startClass(guest));
              classStarted = true;
              InstrumentationApi.test(guest, () -> suite.before(guest, null));
              if (deps != null) deps.finish(suite.name, null);
            }
            ready = true;
          }
          if (listeners != null) {
            TestListeners told = listeners;
            started = true;
            InstrumentationApi.test(guest, () -> told.started(described), LISTENERS); // a crash that the test before left behind
          }
          InstrumentationApi.test(guest, () -> {
            try { suite.test(guest, method); }
            finally {
              if (Camera.enabled(guest)) Camera.of(guest).reset();
              Bluetooth.forget(guest);
            }
          });
        } catch (GuestJUnit.Ignored ignored) {
          code = -3;
        } catch (RuntimeException | AssertionError e) {
          boolean assumption = e instanceof InstrumentationApi.Assumption || e instanceof Vm.Thrown t &&
              vm.isInstance(t.value, "Lorg/junit/internal/AssumptionViolatedException;");
          code = assumption ? -4 : -2;
          trace = trace(vm, e);
          if (!assumption) {
            if (e instanceof Vm.Thrown t && vm.isInstance(t.value, "Lorg/junit/runners/model/TestTimedOutException;")) {
              String stuck = guest.threads.stuckTimeoutThread();
              if (stuck != null) {
                if (bundles != null) bundles.watchdog(guest, stuck);
                System.err.print(stuck);
                System.err.flush();
                out.flush();
                haltStuckTest(guest);
              }
            }
            if (bundles != null) bundles.listenerFailure(guest, e);
          }
          failure = e;
          if (!ready && suite.shared()) {
            setupFailure = trace;
            setupAssumption = assumption;
            last = true;
          }
        } finally {
          last |= lasting && code == -2; // what runs next starts afresh
          boolean repeats = false;
          if (deps != null && suite.shared() && last && ready) deps.defer(method.reported(suite), method.name);
          // Teardown can still fail or leave an unmatched request. Settle the outcome while the
          // guest can still deliver testFailure before testFinished and JUnit's final Result.
          try (Database databases = last ? guest.framework.database : null;
               GuestThreads threads = last ? guest.threads : null;
               java.io.Closeable processes = last && guest.processes != null ? guest.processes::finishGuest : null;
               java.io.Closeable own = last && guest.framework.guestPlugins != null ? guest.framework.guestPlugins::close : null) { // the first to go: they run in the guest
            if (last) {
              try {
                if (classStarted) InstrumentationApi.test(guest, () -> suite.finishClass(guest));
                threads.checkFailure();
              } catch (RuntimeException | AssertionError e) {
                if (code != -2) failure = e;
                code = -2;
                trace = (trace == null ? "" : trace) + trace(guest, e);
                if (bundles != null) bundles.listenerFailure(guest, e);
              }
            }
            String missed = HarReplay.takeUnmatched(guest);
            if (missed != null) {
              if (code != -2) {
                failure = new AssertionError(missed);
                if (bundles != null) bundles.listenerFailure(guest, failure);
              }
              code = -2;
              trace = (trace == null ? "" : trace + "\n") + missed;
            }
            repeats = rerun && !retried && code == -2 && (used || guest.framework.skipped());
            if (listeners != null) {
              TestListeners told = listeners;
              Throwable cause = failure;
              // A test that runs again: a report must not have it failed.
              boolean ignored = code == -3, assumption = code == -4 || repeats, finish = started, close = last, ended = method == end && !repeats;
              finishCallbacks(guest, told, () -> {
                if (ignored) told.ignored(described);
                else {
                  if (cause != null) told.failed(described, cause, assumption);
                  if (finish) told.finished(described);
                }
                if (close) {
                  if (ended) trailing.forEach(told::ignored);
                  told.runFinished();
                }
              });
            }
            if (last && ready) brokenListeners += guest.instrumentation.finished(guest);
          } catch (RuntimeException | AssertionError e) {
            if (last && guest.processes != null) checkTeardown(e);
            code = -2;
            trace = (trace == null ? "" : trace) + trace(guest, e);
            if (bundles != null) bundles.listenerFailure(guest, e);
          } finally {
            if (last) {
              guest.net.flush();
              if (options.activeVm != null && options.activeVm[0] == guest) options.activeVm[0] = null;
              if (guest.nativeWebView) dev.apksim.webview.Mac.reset();
              if (manager != null) manager.reset();
              vm = null;
              if (listeners != null) brokenListeners += listeners.failures;
              listeners = null;
            }
          }
          guest.framework.windows.flushMovie();
          // What failed only as the listeners were told is no reason either: they hear of the test twice.
          again = repeats || rerun && !retried && code == -2 && (used || guest.framework.skipped());
          TestMovies movies = guest.movies;
          guest.movies = null;
          if (movies != null) movies.finish(code == -2 && !again);
          if (code == -3) report.executed--;
          if (bundles != null) bundles.testFinished(guest, code == 0, code == -2 && !again);
        }
        if (lasting && vm != null && (code == -2 || !leave(vm))) {
          brokenListeners += retire(vm, listeners);
          if (options.activeVm != null) options.activeVm[0] = null;
          vm = null;
          listeners = null;
        }
        kept = lasting ? vm : null;
        keptListeners = lasting ? listeners : null;
        if (again) {
          System.err.println("[apksim] " + method.reported(suite) + "#" + method.name + " failed after other tests or skipped time: again in an app of its own, in real time");
          i--;
          continue;
        }
        if (code == -2) report.failures++;
        report.status(suite, method, code, trace);
        if (deps != null) {
          if (!suite.shared()) deps.finish(method.reported(suite), method.name);
          else if (last) deps.finish(suite.name, null);
          else deps.defer(method.reported(suite), method.name);
        }
      }
    }
    if (emitFooter) {
      synchronized (out) {
        out.println("INSTRUMENTATION_RESULT: stream=\n\nTime: " + (System.nanoTime() - start) / 1_000_000_000.0);
        if (report.failures == 0 && brokenListeners == 0) out.println("\nOK (" + report.executed + (report.executed == 1 ? " test)" : " tests)"));
        else out.println("\nFAILURES!!!\nTests run: " + report.executed + ",  Failures: " + report.failures
            + (brokenListeners == 0 ? "" : ",  Runner or listener failures: " + brokenListeners));
        finish(out, brokenListeners);
      }
    }
    if (brokenListeners > 0) System.err.println("[apksim] " + brokenListeners + " runner or listener failure(s): the run fails");
    return new Outcome(report.failures, brokenListeners);
  }
}

package dev.apksim.art;

import dev.apksim.ArtManifest;
import dev.apksim.art.Vm.Obj;
import java.util.*;
import java.util.concurrent.*;
import java.util.concurrent.atomic.AtomicInteger;
import java.util.function.Supplier;

/** The test APK and the app share one registry, installed before either can initialize a class. */
final class InstrumentationApi {
  private static final String INSTRUMENTATION = "Landroid/app/Instrumentation;";
  private static final String RUNNER = "Landroidx/test/runner/AndroidJUnitRunner;";
  private static final String NEW_APP = "(Ljava/lang/ClassLoader;Ljava/lang/String;Landroid/content/Context;)Landroid/app/Application;";
  private static final String LIFECYCLE = "Landroidx/test/runner/lifecycle/";
  private Obj instrumentation = new Obj(INSTRUMENTATION);
  private static final String MONITOR = "Landroid/app/Instrumentation$ActivityMonitor;";
  private static final String RESULT = "Landroid/app/Instrumentation$ActivityResult;";
  private static final String ACTIVITY = "Landroid/app/Activity;";
  private static final String BY_NAME = "(Ljava/lang/String;" + RESULT + "Z)";
  private static final String BY_FILTER = "(" + IntentFilters.TYPE + RESULT + "Z)";
  private static final String INTENTS = "Landroidx/test/runner/intent/";
  private final List<Obj> monitors = new CopyOnWriteArrayList<>();
  private Obj activityMonitor, applicationMonitor, intentMonitor;
  private Obj testContext;
  private Obj arguments;
  private volatile Thread tester;
  static boolean isTester(Vm vm) { return vm.instrumentation != null && vm.instrumentation.tester == Thread.currentThread(); }
  private final BlockingQueue<FutureTask<Object>> requests = new LinkedBlockingQueue<>();
  /** Puts the permissions back that the run started with (Permissions.keep). */
  Runnable grants;
  private ExecutorService tests;
  final ArtManifest manifest;
  final Resources test;
  final java.nio.file.Path testOutputs;
  UiAutomation automation;

  InstrumentationApi(Vm guest, java.nio.file.Path apk, String locale, ArtManifest manifest, Map<String, String> args) {
    this(guest, apk, locale, manifest, args, null);
  }

  InstrumentationApi(Vm guest, java.nio.file.Path apk, String locale, ArtManifest manifest, Map<String, String> args, java.nio.file.Path testOutputs) {
    this.manifest = manifest;
    this.testOutputs = testOutputs;
    String testPackage = manifest.packageName();
    // The test application's assets and resource IDs are independent of the target's, even
    // when both packages use 0x7f. The archive is the launcher's test APK, never a guest path.
    test = new Resources(guest);
    test.configure(apk, locale);
    test.path = "/data/app/" + testPackage + "/base.apk";
    manifest.resources = id -> {
      var value = test.resolve(id, 0);
      return value == null ? 0 : value.data();
    };
    Extras extras = new Extras();
    extras.values.putAll(args);
    arguments = Extras.peer(extras);
  }

  // Install the package after the target and its device configuration are ready. Both APKs
  // may use the same IDs, including inside the drawable or style returned to app code.
  private synchronized Obj testContext(Vm guest) {
    if (testContext != null) return testContext;
    Obj context = new Obj(Contexts.TYPE);
    Contexts.keep(context, guest.resources.packageScope(test.path));
    context.data = new Dynamic.Target() {
      public boolean matches(String key) {
        return key.equals("getPackageName()Ljava/lang/String;") || key.equals("getPackageCodePath()Ljava/lang/String;")
            || key.equals("getPackageResourcePath()Ljava/lang/String;");
      }
      public Object call(Vm vm, String key, Object[] words) {
        return key.equals("getPackageName()Ljava/lang/String;") ? manifest.packageName() : test.path;
      }
    };
    return testContext = context;
  }

  // Supply only the runner base. A subclass in the test APK keeps its DEX, including newApplication
  // and onCreate. Its super call must not start a second suite inside this one.
  static boolean isRunner(String owner) {
    return owner.equals(RUNNER) || owner.equals("Landroid/support/test/runner/AndroidJUnitRunner;");
  }

  /** What AndroidJUnitRunner extends in its library, for a test that casts to it. */
  static boolean aboveRunner(String type) {
    return type.equals("Landroidx/test/runner/MonitoringInstrumentation;")
        || type.equals("Landroidx/test/internal/runner/hidden/ExposedInstrumentationApi;");
  }

  /** The runner's super.onStart(), in which the tests run on a device: unwinds its onStart. */
  private static final class Started extends RuntimeException {
    Started() { super(null, null, false, false); }
  }

  /**
   * Starts the app in the guest that lists the tests, which has none until a @Parameters method asks for it. Null in a
   * test's guest, and from then on.
   */
  Runnable app;

  /** How often the app or a test has started an activity. Of a class that does it to list its tests, each has a guest of its own. */
  volatile int starts;

  /** The app's context. The list may need the app itself: on a device it runs before any test class is looked at. */
  private Object target(Vm vm) {
    Runnable start = app;
    if (start != null && isTester(vm)) {
      app = null;
      main(vm, () -> { start.run(); return null; });
      started(vm);
    }
    return vm.framework.app;
  }

  /** The runner is the suite's own class: what an instrumentation does goes through it, as it may override it. */
  private boolean own, made;

  /** An instance of the manifest's runner, which the tests get from InstrumentationRegistry and may cast to its class. */
  void make(Vm vm, String runner) {
    String type = "L" + runner.replace('.', '/') + ";";
    if (!isRunner(type)) {
      if (!vm.assignable(type, INSTRUMENTATION)) throw new UnsupportedOperationException("unsupported instrumentation " + runner);
      instrumentation = vm.construct(type);
      own = true;
    } else instrumentation = new Obj(type);
    made = true;
    publish(vm);
  }

  private static final List<String> REGISTRIES = List.of("Landroidx/test/platform/app/InstrumentationRegistry;", "Landroidx/test/InstrumentationRegistry;",
      "Landroid/support/test/InstrumentationRegistry;");
  private static final String REGISTER = "(Landroid/app/Instrumentation;Landroid/os/Bundle;)V";

  /** Registries of the test APK that a shrinker took registerInstance from: the engine answers for them, as nothing can fill them in. */
  private final Set<String> stripped = java.util.concurrent.ConcurrentHashMap.newKeySet();

  boolean answersFor(String type) { return stripped.contains(type); }
  /** Whether an APK's class is such a registry. */
  boolean stripped(Vm vm, DexClass c) {
    if (!REGISTRIES.contains(c.type) || c.declared(vm.key("registerInstance", REGISTER)) != null) return false;
    stripped.add(c.type);
    return true;
  }

  /** The test APK's own registries, which libraries also ask by reflection, get what the runner's onCreate gives them. */
  void publish(Vm vm) {
    for (String registry : REGISTRIES) {
      DexClass c = vm.definition(registry);
      if (c != null && c.declared(vm.key("registerInstance", REGISTER)) != null)
        vm.callStatic(registry, "registerInstance", REGISTER, instrumentation, arguments);
    }
  }

  Obj peer() { return instrumentation; }
  Map<String, Object> argumentMap() { return Extras.values(arguments); }

  // ActivityScenario asks a helper to finish to uncover a stopped activity. Launcher Back
  // stopped the task without a helper. Only the invoker's resume request should revive it,
  // never the identical cleanup broadcast sent when launching or closing a scenario.
  void scenarioBroadcast(Vm vm, Intents intent) {
    String invoker = "androidx.test.core.app.InstrumentationActivityInvoker";
    if (!(invoker + ".FINISH_EMPTY_ACTIVITIES").equals(intent.action) || intent.component != null
        || intent.packageName != null || activityMonitor == null
        || manifest.component(ArtManifest.Kind.ACTIVITY, invoker + "$EmptyActivity") == null) return;
    for (StackTraceElement frame : vm.stack.trace(Thread.currentThread())) {
      if (invoker.equals(frame.getClassName()) && "resumeActivity".equals(frame.getMethodName())) {
        vm.framework.loopers.postMain(vm.framework.behind::resumeScenario);
        return;
      }
    }
  }

  void start(Vm vm, String runner, String application) {
    activityMonitor = register(vm, "Activity");
    applicationMonitor = register(vm, "Application");
    String monitor = "Landroidx/test/internal/runner/intent/IntentMonitorImpl;";
    if (vm.definition(monitor) != null) {
      intentMonitor = vm.construct(monitor);
      vm.callStatic(INTENTS + "IntentMonitorRegistry;", "registerInstance", "(" + INTENTS + "IntentMonitor;)V", intentMonitor);
    }
    if (!made) make(vm, runner);
    if (!own) {
      vm.framework.application(application);
      return;
    }
    String name = application == null ? "android.app.Application" : vm.binaryName(application);
    Object app = vm.call(instrumentation, "newApplication", NEW_APP, vm.loaders.app(), name, vm.allocate("Landroid/content/Context;"));
    if (app == null || app != vm.framework.app) throw new UnsupportedOperationException("runner must delegate newApplication to Instrumentation");
    vm.framework.startApplication();
  }

  /** The app's providers are made and its onCreate is next: the onCreate of the suite's own runner. */
  void created(Vm vm) {
    if (!own) return;
    Map<String, Object> given = new HashMap<>(argumentMap());
    vm.call(instrumentation, "onCreate", "(Landroid/os/Bundle;)V", arguments);
    for (String key : SELECTORS) {
      if (Objects.equals(argumentMap().get(key), given.get(key)) || !late.add(key)) continue;
      System.err.println("[apksim] " + vm.binaryName(instrumentation.type) + ".onCreate set the argument " + key
          + ", after the tests were selected: it selects nothing (give it with -e)");
    }
  }

  /** AndroidJUnitRunner's arguments that select tests, and those a runner's onCreate set too late, each said once. */
  private static final List<String> SELECTORS = List.of("class", "notClass", "package", "notPackage", "annotation",
      "notAnnotation", "numShards", "shardIndex", "size", "filter", "tests_regex", "testFile", "notTestFile", "runnerBuilder");
  private static final Set<String> late = ConcurrentHashMap.newKeySet();

  /** The suite's runner's own onStart, on the instrumentation's thread, up to its super.onStart(). */
  void started(Vm vm) {
    if (!own) return;
    Runnable onStart = () -> {
      try { vm.call(instrumentation, "onStart", "()V"); }
      catch (Started reached) {} // the tests run now
    };
    if (isTester(vm)) onStart.run();
    else test(vm, onStart);
  }

  /** Its own finish, once the last test of this app is over. How many runners that broke. */
  int finished(Vm vm) {
    if (!own) return 0;
    try {
      test(vm, () -> vm.call(instrumentation, "finish", "(ILandroid/os/Bundle;)V", -1, Extras.peer(new Extras())), 10);
      return 0;
    } catch (RuntimeException | AssertionError e) {
      System.err.println("[apksim] " + vm.binaryName(instrumentation.type) + ".finish failed: " + InstrumentationRun.trace(vm, e));
      return 1;
    }
  }

  boolean own() { return own; }

  private static final String NEW_ACTIVITY = "(Ljava/lang/ClassLoader;Ljava/lang/String;" + Intents.TYPE + ")" + ACTIVITY;

  Obj newActivity(Vm vm, String name, Obj intent) {
    return (Obj) Objects.requireNonNull(vm.call(instrumentation, "newActivity", NEW_ACTIVITY, vm.loaders.app(), name, intent));
  }

  /** Application.onCreate, or an activity's callback, as the instrumentation makes it. False: the runner has none of its own. */
  boolean calls(Vm vm, String method, String signature, Object... args) {
    if (!own) return false;
    vm.call(instrumentation, method, signature, args);
    return true;
  }

  /** A start counts as a hit even when blocked. Only a real creation or resume can wake a waiter. */
  private static final class Monitor {
    final boolean custom, block;
    final Obj filter, result;
    final String name;
    final AtomicInteger hits = new AtomicInteger();
    volatile Obj last;

    Monitor(Object[] args) {
      custom = args.length == 0;
      filter = !custom && args[0] instanceof Obj obj ? obj : null;
      name = !custom && args[0] instanceof String cls ? cls : null;
      result = custom ? null : (Obj) args[1];
      block = !custom && (int) args[2] != 0;
    }

    boolean matches(Vm vm, Obj activity, Obj intent) {
      if (custom) return false;
      if (filter != null) {
        if (intent == null) return false;
        Intents i = Intents.of(intent);
        return IntentFilters.of(filter).match(i.action, i.resolveType(vm), i.data == null ? null : i.data.scheme(),
            Packages.address(i.data), i.categories) >= 0;
      }
      if (name == null) return true;
      if (activity != null) return name.equals(vm.binaryName(activity.type));
      Component component = Intents.of(intent).component;
      return component != null && name.equals(component.name());
    }

    synchronized void report(Obj activity) {
      last = activity;
      notifyAll();
    }

    Obj take(Vm vm, long timeout) {
      if (timeout < 0) throw new Vm.Thrown(new IllegalArgumentException("negative timeout"));
      long start = System.nanoTime();
      // Only small fixtures run the test on the UI thread. Dispatch their pending launches outside the lock.
      boolean shared = vm.threads.isMain() && vm.instrumentation.tests == null;
      for (;;) {
        if (shared && last == null && !Thread.currentThread().isInterrupted()) idle(vm);
        synchronized (this) {
          if (last != null) {
            Obj activity = last;
            last = null;
            return activity;
          }
          long left = timeout == 0 ? Long.MAX_VALUE : TimeUnit.MILLISECONDS.toNanos(timeout) - (System.nanoTime() - start);
          if (left <= 0) return null;
          try {
            TimeUnit.NANOSECONDS.timedWait(this, shared ? Math.min(left, 1_000_000) : left);
          } catch (InterruptedException e) {
            // A JUnit timeout interrupts its worker. Never leave it waiting after the test ends.
            Thread.currentThread().interrupt();
            return null;
          }
        }
      }
    }
  }

  private static Monitor monitor(Object obj) { return (Monitor) ((Obj) obj).data; }

  /** Consult the guest runner and any ActivityMonitors before resolving a start, even for external intents. */
  boolean intercept(Vm vm, Screen from, Obj intent, int request) {
    starts++;
    Obj result = null;
    if (intentMonitor != null) {
      vm.call(intentMonitor, "signalIntent", "(Landroid/content/Intent;)V", intent);
      String registry = INTENTS + "IntentStubberRegistry;";
      if (vm.definition(registry) != null && (int) vm.callStatic(registry, "isLoaded", "()Z") != 0)
        result = (Obj) main(vm, () -> {
          Object stubber = vm.callStatic(registry, "getInstance", "()" + INTENTS + "IntentStubber;");
          return vm.call(stubber, "getActivityResultForIntent", "(Landroid/content/Intent;)" + RESULT, intent);
        });
    }
    if (result == null) for (Obj peer : monitors) {
      Monitor watch = monitor(peer);
      if (watch.custom) {
        result = (Obj) vm.call(peer, "onStartActivity", "(Landroid/content/Intent;)" + RESULT, intent);
        if (result == null) continue;
      } else {
        if (!watch.matches(vm, null, intent)) continue;
        result = watch.result;
      }
      watch.hits.incrementAndGet();
      if (!watch.custom && !watch.block) return false;
      if (result == null) return true;
      break;
    }
    if (result == null) return false;
    if (request >= 0 && from != null) {
      int code = (int) vm.call(result, "getResultCode", "()I");
      Obj data = (Obj) vm.call(result, "getResultData", "()Landroid/content/Intent;");
      Framework.Result reply = new Framework.Result(request, code, Intents.copy(data));
      vm.framework.postAnswer(from, reply);
    }
    return true;
  }

  private Obj register(Vm vm, String subject) {
    String name = subject + "LifecycleMonitor";
    String implementation = "Landroidx/test/internal/runner/lifecycle/" + name + "Impl;";
    if (vm.definition(implementation) == null) return null;
    Obj monitor = vm.construct(implementation);
    vm.callStatic(LIFECYCLE + name + "Registry;", "registerInstance", "(" + LIFECYCLE + name + ";)V", monitor);
    return monitor;
  }

  void activity(Vm vm, Obj activity, String event) {
    if (!monitors.isEmpty() && (event.equals("Created") || event.equals("Resumed"))) {
      Obj intent = Launches.screen(activity).intent;
      for (Obj peer : monitors) {
        Monitor watch = monitor(peer);
        if (watch.matches(vm, activity, intent)) watch.report(activity);
      }
    }
    if (activityMonitor == null) return;
    String stage = LIFECYCLE + "Stage;";
    Object value = vm.callField(stage, event.toUpperCase(Locale.ROOT), stage);
    vm.call(activityMonitor, "signalLifecycleChange", "(" + stage + "Landroid/app/Activity;)V", value, activity);
  }

  void application(Vm vm, Object app, String event) {
    if (applicationMonitor == null) return;
    String stage = LIFECYCLE + "ApplicationStage;";
    Object value = vm.callField(stage, event, stage);
    vm.call(applicationMonitor, "signalLifecycleChange", "(Landroid/app/Application;" + stage + ")V", app, value);
  }

  static final String RESOURCE = "Lorg/junit/rules/ExternalResource;";

  /** Asked where no APK has the class: a test APK without a registry is answered here. */
  static boolean handles(String owner) {
    return isRunner(owner) || REGISTRIES.contains(owner) || owner.equals(MONITOR) || owner.equals(RESOURCE) || owner.equals(INSTRUMENTATION) || owner.equals("Landroidx/test/core/app/ApplicationProvider;")
        || owner.equals("Lorg/junit/Assert;") || owner.equals("Lorg/junit/Assume;");
  }

  Object invoke(Vm vm, String owner, MethodKey k, Object receiver, Object[] args) {
    Framework app = vm.framework;
    // ExternalResource has an empty constructor and empty default hooks. Guest overrides run in the VM.
    if (owner.equals(RESOURCE) && (k.text().equals("before()V") || k.text().equals("after()V"))) return null;
    if (owner.equals("Lorg/junit/Assert;") || owner.equals("Lorg/junit/Assume;")) return assertion(vm, k, args);
    switch (k.text()) {
      case "<init>()V", "<init>" + BY_NAME + "V", "<init>" + BY_FILTER + "V" -> {
        if (owner.equals(MONITOR)) ((Obj) receiver).data = new Monitor(args);
        return null;
      }
      case "equals(Ljava/lang/Object;)Z" -> { return receiver == args[0] ? 1 : 0; }
      case "hashCode()I" -> { return Header.hash(receiver); }
      case "addMonitor" + BY_NAME + MONITOR, "addMonitor" + BY_FILTER + MONITOR -> {
        Obj peer = new Obj(MONITOR);
        peer.data = new Monitor(args);
        monitors.add(peer);
        return peer;
      }
      case "checkMonitorHit(" + MONITOR + "I)Z" -> {
        main(vm, () -> { idle(vm); return null; });
        if (monitor(args[0]).hits.get() < (int) args[1]) return 0;
        monitors.remove(args[0]);
        return 1;
      }
      case "waitForMonitor(" + MONITOR + ")" + ACTIVITY, "waitForMonitorWithTimeout(" + MONITOR + "J)" + ACTIVITY -> {
        Obj activity = monitor(args[0]).take(vm, args.length == 1 ? 0 : (long) args[1]);
        monitors.remove(args[0]);
        return activity;
      }
      case "getFilter()" + IntentFilters.TYPE -> { return monitor(receiver).filter; }
      case "getResult()" + RESULT -> { return monitor(receiver).result; }
      case "isBlocking()Z" -> { return monitor(receiver).block ? 1 : 0; }
      case "getHits()I" -> { return monitor(receiver).hits.get(); }
      case "getLastActivity()" + ACTIVITY -> { return monitor(receiver).last; }
      case "waitForActivity()" + ACTIVITY, "waitForActivityWithTimeout(J)" + ACTIVITY -> {
        return monitor(receiver).take(vm, args.length == 0 ? 0 : (long) args[0]);
      }
      case "addMonitor(" + MONITOR + ")V" -> { monitors.add((Obj) args[0]); return null; }
      case "removeMonitor(" + MONITOR + ")V" -> { monitors.remove(args[0]); return null; }
      case "onStartActivity(Landroid/content/Intent;)" + RESULT -> { return null; } // no interception by default
      case "newApplication" + NEW_APP -> {
        String name = (String) args[1];
        app.create(name.equals("android.app.Application") ? null : "L" + name.replace('.', '/') + ";");
        return app.app;
      }
      case "newActivity" + NEW_ACTIVITY -> {
        return Factory.byFactory(vm, ArtManifest.Kind.ACTIVITY, (String) args[1], (Obj) args[2]);
      }
      case "onCreate(Landroid/os/Bundle;)V" -> { arguments = (Obj) args[0]; publish(vm); return null; }
      case "onStart()V" -> throw new Started();
      case "start()V", "finish(ILandroid/os/Bundle;)V", "useDefaultInterceptingActivityFactory()V" -> { return null; } // the run is the engine's
      case "callApplicationOnCreate(Landroid/app/Application;)V" -> { return vm.call(args[0], "onCreate", "()V"); }
      case "callActivityOnCreate(Landroid/app/Activity;Landroid/os/Bundle;)V",
           "callActivityOnPostCreate(Landroid/app/Activity;Landroid/os/Bundle;)V",
           "callActivityOnRestoreInstanceState(Landroid/app/Activity;Landroid/os/Bundle;)V",
           "callActivityOnSaveInstanceState(Landroid/app/Activity;Landroid/os/Bundle;)V" -> {
        return vm.call(args[0], "on" + k.name.substring("callActivityOn".length()), "(Landroid/os/Bundle;)V", args[1]);
      }
      case "callActivityOnStart(Landroid/app/Activity;)V", "callActivityOnRestart(Landroid/app/Activity;)V",
           "callActivityOnResume(Landroid/app/Activity;)V", "callActivityOnPause(Landroid/app/Activity;)V",
           "callActivityOnStop(Landroid/app/Activity;)V", "callActivityOnDestroy(Landroid/app/Activity;)V",
           "callActivityOnUserLeaving(Landroid/app/Activity;)V" -> {
        return vm.call(args[0], Lifecycle.callback(k.name.substring("callActivityOn".length())), "()V");
      }
      case "interceptActivityUsing(Landroidx/test/runner/intercepting/InterceptingActivityFactory;)V" -> {
        System.err.println("[apksim] MonitoringInstrumentation.interceptActivityUsing is not supported: activities are the app's own");
        return null;
      }
      case "getInstrumentation()Landroid/app/Instrumentation;" -> { return instrumentation; }
      case "getArguments()Landroid/os/Bundle;" -> { return Extras.peer(Extras.of(arguments).copy()); }
      case "getTargetContext()Landroid/content/Context;", "getApplicationContext()Landroid/content/Context;" -> { return target(vm); }
      case "getUiAutomation()Landroid/app/UiAutomation;", "getUiAutomation(I)Landroid/app/UiAutomation;" -> { return UiAutomation.of(vm); }
      case "getContext()Landroid/content/Context;" -> { return testContext(vm); }
      case "getComponentName()Landroid/content/ComponentName;" -> {
        return Component.peer(new Component(manifest.packageName(), manifest.instrumentation()));
      }
      case "acquireLooperManager(Landroid/os/Looper;)Landroid/os/TestLooperManager;" -> {
        return main(vm, () -> app.loopers.acquire((Obj) args[0]));
      }
      case "setInTouchMode(Z)V" -> {
        return main(vm, () -> { app.windows.touchMode((int) args[0] != 0); return null; });
      }
      case "sendKeySync(Landroid/view/KeyEvent;)V", "sendKeyDownUpSync(I)V", "sendCharacterSync(I)V",
           "sendStringSync(Ljava/lang/String;)V", "sendPointerSync(Landroid/view/MotionEvent;)V",
           "sendTrackballEventSync(Landroid/view/MotionEvent;)V" -> { return TestInput.send(vm, k.name, args[0]); }
      case "runOnMainSync(Ljava/lang/Runnable;)V" -> {
        // A message like any other: what was posted before it runs first. Compose's test clock steps in one, and the
        // state that the test wrote just before is told in the message ahead of it.
        if (vm.threads.isMain() || app.loopers.held()) return main(vm, () -> vm.call(args[0], "run", "()V"));
        FutureTask<Object> task = new FutureTask<>(() -> vm.call(args[0], "run", "()V"));
        app.loopers.postMain(task);
        return await(task);
      }
      case "waitForIdleSync()V" -> {
        return main(vm, () -> { idle(vm, true); return null; });
      }
      case "startActivitySync(Landroid/content/Intent;)Landroid/app/Activity;",
           "startActivitySync(Landroid/content/Intent;Landroid/os/Bundle;)Landroid/app/Activity;" -> {
        return main(vm, () -> {
          // This launch has no caller for Launches.start to consult the monitors on behalf of.
          Obj intent = Intents.copy((Obj) args[0]);
          if (intercept(vm, null, intent, -1))
            throw new Vm.Thrown(new IllegalStateException("startActivitySync blocked by instrumentation"));
          app.lastStarted = null;
          Launches.start(vm, null, intent, -1);
          idle(vm);
          if (!app.stack.isEmpty()) return app.stack.element().activity;
          if (app.lastStarted != null) return app.lastStarted.activity;
          throw new Vm.Thrown(new IllegalStateException("activity finished before startActivitySync returned"));
        });
      }
      case "sendStatus(ILandroid/os/Bundle;)V" -> {
        if (!Boolean.getBoolean("apksim.runnerStatusOnly")) synchronized (System.out) {
          Extras.values((Obj) args[1]).forEach((key, value) -> System.out.println("INSTRUMENTATION_STATUS: " + key + "=" + value));
          System.out.println("INSTRUMENTATION_STATUS_CODE: " + args[0]);
        }
        return null;
      }
      default -> throw new UnsupportedOperationException(owner + "." + k.text());
    }
  }

  /** The app, its lifecycle and its UI queue stay on the VM's primary thread. Unlike the app, the
   * instrumentation thread has no Looper. It may block waiting for an activity, binder or view callback. */
  static void test(Vm vm, Runnable body) { test(vm, body, 0); }

  private static final FutureTask<Object> WAKE = new FutureTask<>(() -> null);

  /** {@code finishSeconds}: how long the body may still run after a failure on the app's thread. */
  static void test(Vm vm, Runnable body, int finishSeconds) {
    // Standalone fixtures linked against the simulator's small assertion API share the UI thread,
    // as on the default runtime. AndroidX and a packaged JUnit have a separate instrumentation thread.
    if (vm.definition(GuestJUnit.BLOCK) == null) { body.run(); return; }
    InstrumentationApi api = vm.instrumentation;
    if (api.tests == null) {
      api.tests = Executors.newSingleThreadExecutor(r -> {
        Thread t = new Thread(r, "apksim-art-instrumentation");
        t.setDaemon(true);
        api.tester = t;
        return t;
      });
      vm.threads.track(api.tests);
    }
    // What another thread posts to the main queue ends the wait below, as a request does.
    Runnable before = vm.wakeup;
    vm.wakeup = () -> {
      before.run();
      if (api.requests.isEmpty()) api.requests.add(WAKE);
    };
    Future<?> completion = api.tests.submit(body);
    try {
      Framework app = vm.framework;
      while (!completion.isDone()) {
        vm.threads.checkFailure();
        boolean worked = false;
        if (!app.finished()) app.turn();
        else if (!app.pending.isEmpty()) {
          Launches.run(app, app.pending.remove());
          worked = true;
        } else {
          // A ValueAnimator belongs to its Looper even before any activity has launched.
          worked = app.loopers.dispatch(app.now());
          app.animators.animateNanos(app.nowNanos());
        }
        // No wait after a message: a page that posts one each millisecond would fill the queue faster than it empties.
        long wait = !app.finished() ? Math.min(2, app.nextDelay()) : worked ? 0 : 1;
        FutureTask<Object> task = api.requests.poll(wait, TimeUnit.MILLISECONDS);
        if (task != null) task.run();
      }
      await(completion);
      vm.threads.checkFailure(); // of what the test did not wait for
    } catch (InterruptedException e) {
      Thread.currentThread().interrupt();
      throw new IllegalStateException("interrupted during instrumentation", e);
    } finally {
      vm.wakeup = before;
      if (finishSeconds != 0 && !completion.isDone()) try {
        completion.get(finishSeconds, TimeUnit.SECONDS);
      } catch (ExecutionException | java.util.concurrent.TimeoutException e) {
        // The failure on the app's thread is the one to tell.
      } catch (InterruptedException e) {
        Thread.currentThread().interrupt();
      }
      if (!completion.isDone()) completion.cancel(true);
    }
  }

  static Object main(Vm vm, Supplier<Object> action) {
    if (vm.threads.isMain()) return action.get();
    FutureTask<Object> task = new FutureTask<>(action::get);
    vm.instrumentation.requests.add(task);
    return await(task);
  }

  /**
   * As main, but null when the main thread has not finished it within this time. What it has not begun by then does not run;
   * what it is in the middle of goes on. An exception from there is the app's failure, and the answer null. An interrupt is kept for afterwards.
   */
  static Object main(Vm vm, Supplier<Object> action, long nanos) {
    var stage = new java.util.concurrent.atomic.AtomicReference<>(Stage.WAITS);
    FutureTask<Object> task = new FutureTask<>(() -> {
      if (!stage.compareAndSet(Stage.WAITS, Stage.RUNS)) return null;
      try {
        Object result = action.get();
        stage.compareAndSet(Stage.RUNS, Stage.OVER);
        return result;
      } catch (RuntimeException | Error e) {
        // The app's failure on its own thread, which a test must not catch.
        vm.threads.fail(e);
        stage.compareAndSet(Stage.RUNS, Stage.OVER);
        return null;
      }
    });
    vm.instrumentation.requests.add(task);
    long end = System.nanoTime() + Math.max(0, nanos);
    boolean interrupted = false;
    try {
      while (true) try {
        task.get(Math.max(0, end - System.nanoTime()), TimeUnit.NANOSECONDS);
        break;
      } catch (InterruptedException e) {
        interrupted = true;
      } catch (java.util.concurrent.TimeoutException e) {
        if (stage.compareAndSet(Stage.WAITS, Stage.LEFT) || stage.compareAndSet(Stage.RUNS, Stage.LEFT)) return null;
        break; // it has just ended
      } catch (ExecutionException e) {
        break;
      }
      return await(task);
    } finally {
      if (interrupted) Thread.currentThread().interrupt();
    }
  }
  private enum Stage { WAITS, RUNS, OVER, LEFT }

  static Object await(Future<?> task) {
    try { return task.get(); }
    catch (ExecutionException e) {
      if (e.getCause() instanceof Error error) throw error;
      if (e.getCause() instanceof RuntimeException error) throw error;
      throw new IllegalStateException(e.getCause());
    } catch (InterruptedException e) {
      task.cancel(false);
      Thread.currentThread().interrupt();
      throw new Vm.Thrown(e);
    }
  }

  static void idle(Vm vm) { idle(vm, false); }

  private static void idle(Vm vm, boolean waitForLayouts) {
    Framework app = vm.framework;
    // The ordinary launcher's loop ends with the last activity. A test can start its first one from an empty stack.
    for (int turn = 0; turn < 64 && app.finished(); turn++) {
      if (!app.pending.isEmpty()) Launches.run(app, app.pending.remove());
      else if (!app.loopers.dispatch(app.now())) break;
    }
    if (!app.finished()) {
      boolean shared = vm.instrumentation == null || vm.instrumentation.tests == null;
      // A layout can post the request for the next one. waitForIdleSync follows those
      // requests on either test clock, bounded in case the view never stops.
      if (app.realtimeClock || waitForLayouts && app.usesWallClock()) {
        long deadline = System.nanoTime() + 5_000_000_000L;
        for (int pass = 0; pass < 64 && !app.finished(); pass++) {
          app.idleTurn(shared);
          for (int j = 0; j < 64 && !app.finished() && app.loopers.dispatch(app.now()); j++) {}
          boolean more = !app.pending.isEmpty() || !app.closing.isEmpty() || app.awaitsTraversal();
          if (!more || System.nanoTime() >= deadline) break;
        }
      } else {
        app.idleTurn(shared);
      }
    }
    vm.threads.checkFailure();
  }

  static final class Assumption extends RuntimeException {
    Assumption(String message) { super(message); }
  }

  /** Small fixture APKs link against the runtime's JUnit. A test APK carrying its own JUnit runs its actual DEX. */
  private static Object assertion(Vm vm, MethodKey k, Object[] a) {
    boolean message = a.length > 0 && k.params[0].equals("Ljava/lang/String;");
    int at = message ? 1 : 0;
    String why = message && a[0] != null ? a[0] + " " : "";
    Object first = at < a.length ? a[at] : null;
    Object second = at + 1 < a.length ? a[at + 1] : null;
    boolean ok;
    switch (k.name) {
      case "fail" -> ok = false;
      case "assertTrue", "assumeTrue" -> ok = (int) first != 0;
      case "assertFalse", "assumeFalse" -> ok = (int) first == 0;
      case "assertNull" -> ok = first == null;
      case "assertNotNull" -> ok = first != null;
      case "assumeNotNull" -> ok = Arrays.stream((Object[]) first).noneMatch(Objects::isNull);
      case "assertSame", "assertNotSame" -> ok = (Interpreter.identity(first) == Interpreter.identity(second)) == k.name.equals("assertSame");
      case "assertEquals", "assertNotEquals" -> {
        boolean equal;
        if (k.params[at].equals("D") || k.params[at].equals("F")) {
          if (a.length != at + 3) throw new Vm.Thrown(new AssertionError("Use a delta for floating-point comparisons"));
          double left = number(first), right = number(second);
          equal = Double.compare(left, right) == 0 || Math.abs(left - right) <= number(a[at + 2]);
          first = left;
          second = right;
        } else if (first instanceof Obj) equal = (int) vm.call(first, "equals", "(Ljava/lang/Object;)Z", second) != 0;
        else equal = Objects.equals(first, second);
        ok = equal == k.name.equals("assertEquals");
      }
      case "assertArrayEquals" -> {
        if (a.length != at + 2) throw new UnsupportedOperationException(k.text());
        ok = Objects.deepEquals(first, second);
      }
      default -> throw new UnsupportedOperationException(k.text());
    }
    if (!ok) {
      if (k.name.startsWith("assume")) throw new Assumption(why + "assumption failed");
      String detail = a.length - at >= 2 ? "expected:<" + first + "> but was:<" + second + ">" : k.name + " failed";
      throw new Vm.Thrown(new AssertionError(why + detail));
    }
    return null;
  }

  private static double number(Object bits) {
    return bits instanceof Long l ? Double.longBitsToDouble(l) : Float.intBitsToFloat((int) bits);
  }
}

package dev.apksim;

import android.app.Activity;
import android.app.ActivityThread;
import android.app.AppComponentFactory;
import android.app.Application;
import android.app.Instrumentation;
import android.app.LoadedApk;
import android.app.Service;
import android.content.BroadcastReceiver;
import android.content.ComponentName;
import android.content.ContentProvider;
import android.content.Context;
import android.content.Intent;
import android.hardware.display.DisplayManager;
import android.os.Bundle;
import androidx.test.internal.runner.lifecycle.ApplicationLifecycleMonitorImpl;
import androidx.test.platform.app.InstrumentationRegistry;
import androidx.test.runner.MonitoringInstrumentation;
import java.lang.reflect.Field;
import java.lang.reflect.InvocationTargetException;
import java.lang.reflect.Modifier;
import java.util.Map;
import org.junit.Test;
import org.junit.runner.JUnitCore;
import org.junit.runner.RunWith;
import org.junit.runner.notification.Failure;
import org.robolectric.RuntimeEnvironment;
import org.robolectric.android.internal.RoboMonitoringInstrumentation;
import org.robolectric.annotation.Config;
import org.robolectric.annotation.RealObject;
import org.robolectric.shadow.api.Shadow;
import org.robolectric.util.ReflectionHelpers;

/**
 * The instance of the runner that the test APK's manifest names (AndroidJUnitRunner, or a suite's own subclass of it),
 * as the instrumentation of a test run: a device makes one per process, and InstrumentationRegistry, the activities and
 * the Application's onCreate all go through it. A suite casts it to its own class and calls what it added (Patrol's
 * PatrolJUnitRunner, from a @Parameters method; issue 1869).
 *
 * <p>Robolectric makes an instrumentation of its own for every test. Each time, before the test's Application is made,
 * the runner takes that one's place ({@link #take}) with all of its state, so that it starts each test as Robolectric's
 * would and behaves as it does: {@link MonitoringInstrumentation} extends Robolectric's. A runner that is no such
 * class, or cannot be made, leaves Robolectric's in place, and the run says so. Its newApplication is asked by
 * RunnerApplication, its onCreate comes between the app's providers and the app's onCreate ({@link #startApplication}),
 * its onStart at the first test (TestRunnerSetup), its finish at the run's end ({@link #finish}).
 */
public final class SuiteRunner {
  /** The manifest's class; null in a pooled process's warm-up, and in a running instance. */
  private static volatile String name;

  /** Set while the test classes' runners are made, before any test: a @Parameters method may ask for the runner. */
  static volatile boolean makingRunners;

  private static boolean made;
  private static Throwable failure;
  private static volatile MonitoringInstrumentation instance;
  /** Robolectric's own for the current test, whose state the instance has; null in RunnerApplication's probe. */
  private static Instrumentation replaced;

  /** Ends the runner's onStart where the library's would run the tests. */
  private static final class Started extends Error {
    Started() {
      super("apksim runs the tests", null, false, false);
    }
  }

  private static boolean starting;

  private SuiteRunner() {}

  static void named(String instrumentation) {
    name = instrumentation;
  }

  static String named() {
    return name;
  }

  static boolean made() {
    return made;
  }

  /** Why the instance could not be made, or null. */
  static Throwable failure() {
    return failure;
  }

  /** The run's instance, or null: not made yet, or not to be made. */
  static MonitoringInstrumentation instance() {
    return instance;
  }

  /** InstrumentationRegistry.getInstrumentation, first: the runner for a @Parameters method, if nothing has made it yet. */
  public static void wanted() {
    if (!makingRunners || made || name == null) return;
    makingRunners = false;
    try {
      RunnerApplication.environment();
    } finally {
      makingRunners = true;
    }
  }

  /**
   * A test class starts an activity (null: waits for the app) while its tests are listed, as Patrol's @Parameters does to ask
   * the app for them (issue 1886). No app runs here yet, and the test thread is the app's main thread, so a wait for the
   * activity's answer would never end. A start that nothing waits for fails as well: the two look the same here.
   */
  public static void noAppYet(Intent intent) {
    if (!makingRunners) return;
    throw new UnsupportedOperationException("The test class " + (intent == null ? "waits for the app" : "starts an activity ("
        + intent + ")") + " to list its tests, in its @Parameters method or its runner. On apksim's default engine no app "
        + "runs while the tests are listed. Run these tests with --engine art, which starts the app for the list.");
  }

  private static void make() {
    made = true;
    try {
      Class<?> c = Class.forName(name, true, ClassLoader.getSystemClassLoader());
      if (MonitoringInstrumentation.class.isAssignableFrom(c)) {
        instance = (MonitoringInstrumentation) c.getDeclaredConstructor().newInstance();
      } else {
        System.err.println("[apksim] " + name + " does not extend androidx.test's runner: InstrumentationRegistry gives "
            + "the tests apksim's own instrumentation");
      }
    } catch (ReflectiveOperationException | LinkageError e) {
      // A small test APK may name the library's runner and not pack the library: Robolectric's will do.
      if (e instanceof ClassNotFoundException && name.equals(TestRunnerSetup.ANDROID_JUNIT_RUNNER)) return;
      failure = e instanceof InvocationTargetException && e.getCause() != null ? e.getCause() : e;
      TestRunnerSetup.LISTENERS.fail("making " + name, failure);  // on a device the instrumentation crashes
    }
  }

  /**
   * Before the test's Application is made (ShadowSimActivityThread): the runner takes the place of Robolectric's
   * instrumentation for the test being set up. In RunnerApplication's probe it only gets its state and is registered: the
   * plain Application there is no device's, so no method of the runner's is to hear of it.
   */
  static void take() {
    if (name == null) return;
    if (!made) make();
    MonitoringInstrumentation runner = instance;
    if (runner == null) return;
    Instrumentation own = ((ActivityThread) RuntimeEnvironment.getActivityThread()).getInstrumentation();
    try {
      copy(RoboMonitoringInstrumentation.class, own, runner);
      copy(Instrumentation.class, own, runner);
      Object from = Shadow.extract(own), to = Shadow.extract(runner);
      for (Class<?> c = from.getClass(); c != Object.class; c = c.getSuperclass()) copy(c, from, to);
    } catch (ReflectiveOperationException e) {
      throw new IllegalStateException("the suite's runner", e);
    }
    ReflectionHelpers.setField(Instrumentation.class, runner, "mComponent",
        new ComponentName(System.getProperty("apksim.testPackage"), name));
    InstrumentationRegistry.registerInstance(runner, InstrumentationRegistry.getArguments());
    TestRunnerSetup.registerArguments();
    if (RunnerApplication.probing) return;
    replaced = own;
    install(runner);
    // Robolectric still starts the Application with its own (startApplication): only the runner is to tell the monitor.
    ReflectionHelpers.setField(RoboMonitoringInstrumentation.class, own, "applicationMonitor", new ApplicationLifecycleMonitorImpl());
  }

  /**
   * Instrumentation.callApplicationOnCreate of Robolectric's own (TestActivities), once the app's providers are made: as
   * ActivityThread.handleBindApplication has it (Android 17), the runner's onCreate, in a process's first test, and then
   * its callApplicationOnCreate. False when no runner stands in for [own].
   */
  static boolean startApplication(Instrumentation own, Application app) {
    if (replaced != own) return false;
    SimRunner.SimTestEnvironment.useTestApkContext();
    TestRunnerSetup.createRunner();
    if (overrides("newActivity", ClassLoader.class, String.class, Intent.class)) makeActivities(app);
    instance.callApplicationOnCreate(app);
    return true;
  }

  /** Whether [i] is the runner, in Robolectric's place. */
  static boolean standsIn(Instrumentation i) {
    return replaced != null && i == instance;
  }

  /**
   * The runner's own newActivity makes the activities. Robolectric and apksim's ActivityController ask the package's
   * AppComponentFactory for them, if it has one, where a device asks the instrumentation, which asks the factory.
   */
  private static void makeActivities(Application app) {
    LoadedApk apk = ((ActivityThread) RuntimeEnvironment.getActivityThread())
        .getPackageInfo(app.getApplicationInfo(), null, Context.CONTEXT_INCLUDE_CODE);
    AppComponentFactory factory = apk.getAppFactory();
    if (factory instanceof Activities) return;
    ReflectionHelpers.setField(LoadedApk.class, apk, "mAppComponentFactory", new Activities(factory));
    if (apk.getApplicationInfo().appComponentFactory == null) {
      apk.getApplicationInfo().appComponentFactory = AppComponentFactory.class.getName();
    }
  }

  /** The app's factory, which has the runner make the activities; the runner's super.newActivity comes back to it. */
  private static final class Activities extends AppComponentFactory {
    private final AppComponentFactory app;
    private boolean asked;

    Activities(AppComponentFactory app) {
      this.app = app;
    }

    @Override
    public Activity instantiateActivity(ClassLoader loader, String name, Intent intent)
        throws InstantiationException, IllegalAccessException, ClassNotFoundException {
      if (asked) return app.instantiateActivity(loader, name, intent);
      asked = true;
      try {
        return instance.newActivity(loader, name, intent);
      } finally {
        asked = false;
      }
    }

    @Override
    public ClassLoader instantiateClassLoader(ClassLoader loader, android.content.pm.ApplicationInfo info) {
      return app.instantiateClassLoader(loader, info);
    }

    @Override
    public Application instantiateApplication(ClassLoader loader, String name)
        throws InstantiationException, IllegalAccessException, ClassNotFoundException {
      return app.instantiateApplication(loader, name);
    }

    @Override
    public BroadcastReceiver instantiateReceiver(ClassLoader loader, String name, Intent intent)
        throws InstantiationException, IllegalAccessException, ClassNotFoundException {
      return app.instantiateReceiver(loader, name, intent);
    }

    @Override
    public Service instantiateService(ClassLoader loader, String name, Intent intent)
        throws InstantiationException, IllegalAccessException, ClassNotFoundException {
      return app.instantiateService(loader, name, intent);
    }

    @Override
    public ContentProvider instantiateProvider(ClassLoader loader, String name)
        throws InstantiationException, IllegalAccessException, ClassNotFoundException {
      return app.instantiateProvider(loader, name);
    }
  }

  /**
   * UiAutomator keeps one UiDevice for as long as the instrumentation is the same object, with the display manager and the
   * contexts of the test that made it. Those last as long as the process on a device, but not here. So at each test's setup
   * the one there gets this test's, and Robolectric's instrumentation for the runner: UiDevice.getInstance(instrumentation)
   * then makes a new one, and a suite that did so once still has one for UiObject, UiScrollable and getInstance(). A new one
   * for every test would turn accessibility on in tests that do not use UiAutomator.
   */
  static void refreshDevice(Context app) {
    if (replaced == null) return;
    ClassLoader loader = ClassLoader.getSystemClassLoader();
    for (String name : new String[] {"androidx.test.uiautomator.UiDevice", "android.support.test.uiautomator.UiDevice"}) {
      if (!SimRunner.SimTestEnvironment.isLoaded(loader, name)) continue;
      try {
        Class<?> type = Class.forName(name, false, loader);
        Object device = null;
        for (Field f : type.getDeclaredFields()) {
          f.setAccessible(true);
          if (Modifier.isStatic(f.getModifiers()) && f.getType() == type) device = f.get(null);
        }
        if (device == null) continue;
        for (Field f : type.getDeclaredFields()) {
          f.setAccessible(true);
          if (f.getType() == Instrumentation.class) f.set(device, replaced);
          else if (f.getType() == DisplayManager.class) f.set(device, app.getSystemService(DisplayManager.class));
          else if (f.getName().equals("mUiContexts") && f.get(device) instanceof Map<?, ?> contexts) contexts.clear();
        }
      } catch (ReflectiveOperationException e) {
        throw new IllegalStateException("UiAutomator's UiDevice", e);
      }
    }
  }

  /** The instance fields [type] declares, except what ties a shadow and its object together. */
  private static void copy(Class<?> type, Object from, Object to) throws ReflectiveOperationException {
    for (Field f : type.getDeclaredFields()) {
      if (Modifier.isStatic(f.getModifiers()) || f.getName().equals("__robo_data__") || f.isAnnotationPresent(RealObject.class)) continue;
      f.setAccessible(true);
      f.set(to, f.get(from));
    }
  }

  private static void install(Instrumentation i) {
    ReflectionHelpers.setField(ActivityThread.class, RuntimeEnvironment.getActivityThread(), "mInstrumentation", i);
  }

  /** At a test's teardown, which calls the instrumentation's finish: Robolectric's own, as the run goes on. */
  static void release() {
    if (replaced != null) install(replaced);
    replaced = null;
  }

  /** At the start of AndroidJUnitRunner.onStart (MethodTranslator: its own try would catch this), and of MonitoringInstrumentation's. */
  public static void superOnStart() {
    if (starting) throw new Started();
  }

  /**
   * The runner's own onStart, up to AndroidJUnitRunner's, which would run the tests.
   * {@code -Dapksim.runnerOnStart=false} leaves it out.
   */
  static void start() {
    if (!overrides("onStart") || !Boolean.parseBoolean(System.getProperty("apksim.runnerOnStart", "true"))) return;
    starting = true;
    try {
      instance.onStart();
    } catch (Started reached) {
      // the tests run now
    } catch (Throwable t) {
      TestRunnerSetup.LISTENERS.fail(name + ".onStart", t);  // on a device the instrumentation crashes
    } finally {
      starting = false;
    }
  }

  private static boolean finishing;

  /**
   * Once the run is over and its results are out, before the process ends: the runner's own finish. Like a test, it runs
   * on the main thread in an environment of its own, as it may use the app and runOnMainSync, and the last test's is gone.
   * An app that does not start once more in the process is not the runner's failure: that is only said.
   * Not in a run whose every test was ignored, which reached no onCreate either. {@code -Dapksim.runnerFinish=false} leaves
   * it out.
   */
  static void finish() {
    if (!TestRunnerSetup.ready() || !overrides("finish", int.class, Bundle.class)
        || !Boolean.parseBoolean(System.getProperty("apksim.runnerFinish", "true"))) return;
    for (Failure f : new JUnitCore().run(Finish.class).getFailures()) {
      if (finishing) TestRunnerSetup.LISTENERS.fail(name + ".finish", f.getException());
      else System.err.println("[apksim] " + name + ".finish was not called: the app did not start once more: " + f.getTrace());
    }
  }

  /** Not a test: see {@link #finish}. */
  @RunWith(SimRunner.class)
  @Config(sdk = 37)
  public static class Finish {
    @Test
    public void finish() {
      finishing = true;
      instance.finish(Activity.RESULT_OK, new Bundle());
    }
  }

  /** Whether the suite's runner has [method] of its own, not AndroidJUnitRunner's. */
  static boolean overrides(String method, Class<?>... types) {
    MonitoringInstrumentation runner = instance;
    if (runner == null) return false;
    try {
      Class<?> c = runner.getClass().getMethod(method, types).getDeclaringClass();
      return c != MonitoringInstrumentation.class && !c.getName().equals(TestRunnerSetup.ANDROID_JUNIT_RUNNER)
          && MonitoringInstrumentation.class.isAssignableFrom(c);
    } catch (NoSuchMethodException | LinkageError e) {
      return false;
    }
  }

  /** The test APK's context once it is made, else [app]. */
  public static Context context(Context app) {
    Context c = TestActivities.testApkContext;
    return c != null ? c : app;
  }
}

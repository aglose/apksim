package androidx.test.runner;

import android.app.Activity;
import android.content.Context;
import android.content.Intent;
import android.os.Bundle;
import android.util.Log;
import androidx.test.internal.runner.hidden.ExposedInstrumentationApi;
import androidx.test.platform.app.InstrumentationRegistry;
import androidx.test.runner.intercepting.InterceptingActivityFactory;
import dev.apksim.SuiteRunner;
import dev.apksim.TestRunnerSetup;
import java.lang.reflect.InvocationTargetException;
import org.robolectric.android.controller.ActivityController;

/**
 * androidx.test's MonitoringInstrumentation (monitor 1.8) for a test run on apksim: what AndroidJUnitRunner and a suite's
 * own runner extend, ahead of the library's on the class path. It is Robolectric's instrumentation with the library's
 * public and protected methods, so that an instance of the suite's runner can be the run's instrumentation
 * ({@link SuiteRunner}) while activities, monitors, idling and the main thread stay as Robolectric and apksim do them.
 * The library's own waits on a looper that another thread runs and ends the process when the main thread throws. An
 * instrumentation started over adb (LiveInstrumentation) loads the library's from its own APK.
 */
public class MonitoringInstrumentation extends ExposedInstrumentationApi {
  private static final String TAG = "MonitoringInstr";

  /** The end of a runner's super.onCreate: apksim has registered the instrumentation, and only keeps the arguments. */
  @Override
  public void onCreate(Bundle arguments) {
    TestRunnerSetup.superOnCreate(arguments);
  }

  /** apksim runs the tests: no thread of the runner's own, which would call onStart. */
  @Override
  public void start() {}

  /** The end of onStart for a runner that extends this class itself (AndroidJUnitRunner's comes to the same). */
  @Override
  public void onStart() {
    SuiteRunner.superOnStart();
  }

  /**
   * The test APK's context, as on a device. Robolectric's own code (LocalActivityInvoker) wants the app's, which its
   * instrumentation returns.
   */
  @Override
  public Context getContext() {
    Class<?> caller = StackWalker.getInstance(StackWalker.Option.RETAIN_CLASS_REFERENCE).getCallerClass();
    return caller.getName().startsWith("org.robolectric.") ? super.getContext() : SuiteRunner.context(super.getContext());
  }

  /** Also the first thing that ActivityScenario.launch does. */
  @Override
  public void waitForIdleSync() {
    SuiteRunner.noAppYet(null);
    super.waitForIdleSync();
  }

  @Override
  public ActivityController<? extends Activity> startActivitySyncInternal(Intent intent, Bundle options, String name) {
    SuiteRunner.noAppYet(intent);
    return super.startActivitySyncInternal(intent, options, name);
  }

  protected void installMultidex() {}

  protected void installOldMultiDex(Class<?> multidex)
      throws NoSuchMethodException, InvocationTargetException, IllegalAccessException {}

  protected void specifyDexMakerCacheProperty() {
    System.getProperties().put("dexmaker.dexcache", getTargetContext().getDir("dxmaker_cache", 0).getAbsolutePath());
  }

  protected final void setJsBridgeClassName(String className) {
    if (className == null) throw new NullPointerException("JsBridge class name cannot be null!");
  }

  protected void restoreUncaughtExceptionHandler() {}

  protected boolean shouldWaitForActivitiesToComplete() {
    return Boolean.parseBoolean(InstrumentationRegistry.getArguments().getString("waitForActivitiesToComplete", "true"));
  }

  protected void waitForActivitiesToComplete() {}

  protected void dumpThreadStateToOutputs(String outputFileName) {
    Log.e("THREAD_STATE", getThreadState());
  }

  protected boolean isPrimaryInstrProcess(String targetProcess) {
    return true;
  }

  protected final boolean isPrimaryInstrProcess() {
    return true;
  }

  /** ActivityTestRule's SingleActivityFactory, which Robolectric's launch does not ask. */
  public void interceptActivityUsing(InterceptingActivityFactory factory) {
    System.err.println("[apksim] MonitoringInstrumentation.interceptActivityUsing is not supported: activities are the app's own");
  }

  public void useDefaultInterceptingActivityFactory() {}

  protected Throwable unwrapException(Throwable t) {
    Throwable cause = t.getCause();
    return cause == null ? t : t.getClass().equals(RuntimeException.class) ? unwrapException(cause) : t;
  }

  /** Finishes the run's activities, which apksim does after each test. */
  public class ActivityFinisher implements Runnable {
    @Override
    public void run() {}
  }
}

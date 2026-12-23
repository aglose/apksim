package dev.apksim;

import android.app.Activity;
import org.junit.Test;
import org.junit.runner.RunWith;
import org.robolectric.Robolectric;
import org.robolectric.RuntimeEnvironment;
import org.robolectric.android.controller.ActivityController;
import org.robolectric.annotation.Config;
import org.robolectric.annotation.ConscryptMode;
import org.robolectric.annotation.GraphicsMode;
import org.robolectric.annotation.LooperMode;
import org.robolectric.annotation.SQLiteMode;
import org.robolectric.shadows.ShadowLooper;

/**
 * What a {@link Standby} runs before it waits: one test with no APK (Robolectric's default application). It builds the
 * sandbox {@link Host} will reuse, loads the native runtime, sets up an application, and runs a minimal NoActionBar
 * activity lifecycle so the framework's Activity/PhoneWindow/ViewRootImpl/Resources paths are warm without inflating
 * ActionBar widgets, View widgets, or RenderThread/HWUI native caches into waiting standbys. Robolectric then resets
 * its state, as between any two tests. No app code is involved. The annotations must match Host's, or Host gets a
 * sandbox of its own.
 */
@RunWith(SimRunner.class)
@Config(sdk = 37)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@LooperMode(LooperMode.Mode.PAUSED)
@SQLiteMode(SQLiteMode.Mode.NATIVE)
@ConscryptMode(ConscryptMode.Mode.OFF)
public class StandbyWarmup {
  private static final int ROUNDS = Integer.getInteger("apksim.standbyWarmRounds", 1);

  @Test
  public void warm() throws ReflectiveOperationException {
    try {
      warmUp();
    } finally {
      LazySystemServices.forgetLoaded();
    }
  }

  private static void warmUp() {
    android.app.Application app = RuntimeEnvironment.getApplication();
    Timing.detail("warm-app");
    try {
      // What Host sets up for every app (registrations are reset after this test; classes and libraries stay).
      SimKeyStore.install();
      ClassCache.runtimeHash();
      InstallState.warm(app);
      AppLoader.warm();
      conscrypt();
    } catch (Exception e) {
      System.err.println("[apksim] standby: warm-up step failed: " + e);
    }
    for (int round = 0; round < ROUNDS; round++) {
      try {
        activityRound(round);
      } catch (Throwable t) {
        // A warm-up that cannot run fully only makes the launch less warm.
        System.err.println("[apksim] standby: warm-up round " + round + " stopped: " + t);
        t.printStackTrace();
        return;
      } finally {
        AppTasks.reset();  // the launch's first activity starts task 1, as in a cold launch
      }
      Timing.detail("warm-round-" + round);
    }
  }

  /**
   * Conscrypt's native library (Robolectric's conscrypt-openjdk), loaded once per process: OkHttp's Android platform
   * asks Conscrypt.isAvailable() when it starts, which extracts the library from its jar and loads it (~125 ms). Since
   * running instances create the app's content providers before Application.onCreate, as a device does, that is AndroidX
   * Startup's OkHttp initializer in a launch's first 0.3 s. Only checked: no security provider is installed.
   */
  private static void conscrypt() {
    try {
      Class.forName("org.conscrypt.Conscrypt", true, StandbyWarmup.class.getClassLoader()).getMethod("isAvailable").invoke(null);
    } catch (ReflectiveOperationException | LinkageError e) {
      System.err.println("[apksim] standby: conscrypt: " + e);
    }
  }

  private static void activityRound(int round) {
    // Minimal NoActionBar activity lifecycle without HwRenderer/RenderThread or View widgets: warms
    // Activity/PhoneWindow/ViewRootImpl/Resources for fast warm first frame while keeping waiting standbys lean.
    ActivityController<Activity> controller = Robolectric.buildActivity(Activity.class);
    controller.get().setTheme(android.R.style.Theme_DeviceDefault_NoActionBar);
    controller.setup().pause().stop().destroy();
    ShadowLooper.idleMainLooper();
    if (round == 0) Timing.detail("warm-first-activity");
  }
}

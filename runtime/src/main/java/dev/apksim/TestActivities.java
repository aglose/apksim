package dev.apksim;

import android.app.Activity;
import android.app.ActivityClient;
import android.app.IRequestFinishCallback;
import android.app.Instrumentation;
import android.content.Context;
import android.content.ContextWrapper;
import android.content.Intent;
import android.content.pm.ActivityInfo;
import android.os.Bundle;
import android.os.Handler;
import android.os.IBinder;
import android.os.Looper;
import android.view.View;
import java.time.Duration;
import java.util.ArrayList;
import java.util.List;
import java.util.concurrent.TimeUnit;
import org.robolectric.RuntimeEnvironment;
import org.robolectric.android.controller.ActivityController;
import org.robolectric.annotation.Implementation;
import org.robolectric.annotation.Implements;
import org.robolectric.shadow.api.Shadow;
import org.robolectric.shadows.ShadowInstrumentation;
import org.robolectric.util.ReflectionHelpers;

/**
 * In an instrumented test run (Instrument) there is no Host activity stack, so what the system server does for an
 * activity is otherwise left undone. Two things that end-to-end suites check (those of a large app), done as
 * Android 12+ does them:
 *
 * <ul>
 *   <li>Back on a task's root activity (predictive back's default callback, Activity.navigateBack): an activity
 *       launched from the launcher (MAIN/LAUNCHER, as ActivityScenario launches) has its task moved to the
 *       background, paused and stopped; any other root is finished.
 *   <li>startActivity for an activity that is already running as singleTask/singleInstance (or singleTop, or
 *       FLAG_ACTIVITY_SINGLE_TOP, while it is on top): the running instance gets onNewIntent and comes to the front.
 *       Robolectric only records such a start; it still does for anything else, which a test reads with
 *       ShadowApplication.getNextStartedActivity as before.
 * </ul>
 *
 * Host runs its own stack and does neither: these act only when apksim.instrument is set.
 */
public final class TestActivities {
  private TestActivities() {}

  static boolean testRun() {
    return System.getProperty("apksim.instrument") != null;
  }

  /**
   * Build.FINGERPRINT as Compose's lazy layouts read it, once, to pick their prefetch scheduler (the translator calls
   * this for that read in PrefetchScheduler_androidKt). Compose turns prefetch off when it is "robolectric", which a
   * test run's is and stays (Compose's test idling reads it too). On a device the item past the viewport in the
   * direction of a scroll is composed and measured in idle time after the frame, and suites count it; so in a test
   * run this read sees a device's and Compose's own AndroidPrefetchScheduler runs (LazyPrefetchTest).
   */
  public static String prefetchFingerprint() {
    return testRun() ? "apksim/device" : android.os.Build.FINGERPRINT;
  }

  /** Build.FINGERPRINT on a headset outside a test run: any but "robolectric", which Jetpack XR takes for no headset at all. */
  static final String HEADSET = "apksim/headset";

  /**
   * Build.FINGERPRINT as Jetpack XR reads it (the translator calls this for a read in its packages). In a test run the
   * field itself stays "robolectric", for Compose's test idling; an app whose copy of the library has other names then
   * gets no session.
   */
  public static String xrFingerprint() {
    return Device.headset() ? HEADSET : android.os.Build.FINGERPRINT;
  }

  /** What app code makes a WeakReference for (the translator calls this before the constructor): held for a while on a headset. */
  public static Object weakly(Object o) {
    return Device.headset() ? dev.apksim.xr.XrNatives.hold(o) : o;
  }

  /** The activities that have a window, bottom to top. */
  static List<Activity> withWindows() {
    return withWindows(null);
  }

  /** The same, with {@code caller} also while it finishes, and in its onDestroy. */
  static List<Activity> withWindows(Activity caller) {
    List<View> views = ReflectionHelpers.getField(android.view.WindowManagerGlobal.getInstance(), "mViews");
    List<Activity> out = new ArrayList<>();
    for (View v : new ArrayList<>(views)) {
      Activity a = v == null ? null : activityOf(v);  // null: the main thread removed a window during the copy
      if (a != null && (a == caller || !a.isFinishing() && !a.isDestroyed()) && !out.contains(a)) out.add(a);
    }
    return out;
  }

  /** The activity whose window a root view is: a DecorView's own context is a DecorContext, not the activity. */
  static Activity activityOf(View root) {
    Context c = root instanceof com.android.internal.policy.DecorView d ? ReflectionHelpers.<android.view.Window>getField(d, "mWindow").getContext() : root.getContext();
    while (c instanceof ContextWrapper && !(c instanceof Activity)) c = ((ContextWrapper) c).getBaseContext();
    return c instanceof Activity a ? a : null;
  }

  /**
   * Compose's test clock and runOnIdle hand their work to runOnUiThread. From a test thread on a device that is a
   * post to the main thread, which first runs what was queued before it: GlobalSnapshotManager's apply of a state
   * just written, so the recomposer hears of it before the clock steps. Here the test is on the main thread (Robolectric's
   * PAUSED looper) and the work would run at once, ahead of the queue: with autoAdvance off a state set in runOnIdle
   * never reached the composition, and an animation it started never moved. So the queue runs first (due messages
   * only; the clock does not move). The translator calls this before each runOnUiThread call in Compose's test library.
   */
  public static void beforeUiThreadAction() {
    if (!testRun() || Looper.myLooper() != Looper.getMainLooper()) return;
    org.robolectric.shadows.ShadowLooper main = Shadow.extract(Looper.getMainLooper());
    RealTimeClock.noBarrierWait++;
    try {
      main.idle();
    } finally {
      RealTimeClock.noBarrierWait--;
    }
  }

  /**
   * Thread.sleep in app and test code (the translator calls this instead). On a device a test sleeping in a polling
   * loop (waiting for a request to reach a fake server, say) runs on its own thread, and the app's main thread goes on
   * meanwhile: a coroutine on Dispatchers.Main resumes, a Handler post runs. Here the test is on the main thread and a
   * plain sleep would hold all of that back until the test next idles the looper, so work that needs one more turn
   * of the main thread never got there and the poll timed out. So, in a test run, on the main thread and outside any
   * message being dispatched or Compose test work handed to the UI thread (where a device's main thread would be the
   * one sleeping; see inDispatch), the sleep runs the queue's due messages as it goes (the clock does not move, as in
   * beforeUiThreadAction).
   */
  public static void sleep(long millis) throws InterruptedException {
    if (millis <= 0 || !pumpsWhileSleeping()) {
      Thread.sleep(millis);  // also its checks: a negative value throws, an interrupt throws
      return;
    }
    if (UiaAdaptive.ON) millis = UiaAdaptive.pollInterval(millis);
    pumpFor(TimeUnit.MILLISECONDS.toNanos(millis));
  }

  public static void sleep(long millis, int nanos) throws InterruptedException {
    if (millis < 0) throw new IllegalArgumentException("timeout value is negative");
    if (nanos < 0 || nanos > 999_999) throw new IllegalArgumentException("nanosecond timeout value out of range");
    if ((millis == 0 && nanos == 0) || !pumpsWhileSleeping()) {
      Thread.sleep(millis, nanos);
      return;
    }
    long total = TimeUnit.MILLISECONDS.toNanos(millis);
    pumpFor(total > Long.MAX_VALUE - nanos ? Long.MAX_VALUE : total + nanos);
  }

  /** Thread.sleep(Duration) in app and test code, as above. */
  public static void sleep(Duration duration) throws InterruptedException {
    long nanos = TimeUnit.NANOSECONDS.convert(duration);  // saturates
    if (nanos <= 0 || !pumpsWhileSleeping()) {
      Thread.sleep(duration);
      return;
    }
    pumpFor(nanos);
  }

  /** TimeUnit.sleep in app and test code, as above; the unit's own sleep where nothing is to be run meanwhile. */
  public static void sleep(TimeUnit unit, long duration) throws InterruptedException {
    if (duration <= 0 || !pumpsWhileSleeping()) {
      unit.sleep(duration);
      return;
    }
    pumpFor(unit.toNanos(duration));
  }

  /**
   * LockSupport.parkNanos from app or test code (MethodTranslator). kotlinx.coroutines' runBlocking parks its thread
   * this way between events, so a suite's polling helper, runBlocking { while (!done) delay(poll) } on the main
   * thread, held it while the app's main-thread work (a Dispatchers.Main continuation, a postDelayed callback) waited
   * behind it, and the poll timed out. As with sleep: in a test run on the main thread, outside a dispatch, the main
   * queue runs, and the clock moves on by the real time the park took, as a device's would while its test thread
   * waits. A park may return early, so this parks one short step and lets the caller check again.
   */
  public static void parkNanos(Object blocker, long nanos) {
    if (nanos > 0 && pumpsWhileSleeping()) {
      parkStep(nanos);
      return;
    }
    java.util.concurrent.locks.LockSupport.parkNanos(blocker, nanos);
  }

  public static void parkNanos(long nanos) {
    if (nanos > 0 && pumpsWhileSleeping()) {
      parkStep(nanos);
      return;
    }
    java.util.concurrent.locks.LockSupport.parkNanos(nanos);
  }

  /**
   * UiAutomator's wait for the next frame (InteractionController.waitForNextFrame, after every step of UiDevice.swipe
   * and drag, UiObject.swipe*, UiScrollable and multi-pointer gestures; the translator calls this for its
   * CountDownLatch.await). It posts to the main looper a Runnable that asks the Choreographer for a frame callback
   * counting the latch down, then waits for it. On a device the test thread waits while the main thread draws the
   * frame; here the test is on the main thread, so the post never ran and every step waited out its 5 s ("Timed out
   * waiting for VSync frame."): a 20-step swipe took 100 s. So, where a sleep would pump (a test run, the main thread,
   * outside a dispatch), the main queue runs until that frame has been drawn: Robolectric's unpaused Choreographer
   * moves the clock a frame and runs it at once; with --realtime-clock the frame comes on the next real vsync.
   * Tasks run one at a time, with the latch, an interrupt and the timeout checked between them, not main.idle(): an
   * endless frame loop (a Compose Popup polls its anchor every frame, an infinite animation) never lets idle() return
   * with the Choreographer unpaused, nor with --realtime-clock, where the next frame is always due. Without
   * --realtime-clock the clock moves on only to a task due within a frame; anything later, and the wait gives up
   * (UiAutomator logs it and goes on), rather than jumping the clock as a 5 s real wait would not.
   */
  public static boolean awaitFrame(java.util.concurrent.CountDownLatch latch, long timeout, TimeUnit unit)
      throws InterruptedException {
    if (!pumpsWhileSleeping()) return latch.await(timeout, unit);
    if (Uia.active() && RealTimeClock.requested()) return Uia.awaitFrame(latch, unit.toNanos(timeout));  // --uia engine
    org.robolectric.shadows.ShadowLooper main = Shadow.extract(Looper.getMainLooper());
    long frameMs = org.robolectric.shadows.ShadowChoreographer.getFrameDelay().toMillis() + 1;
    long end = System.nanoTime() + unit.toNanos(timeout);
    while (latch.getCount() > 0) {
      if (Thread.interrupted()) throw new InterruptedException();
      if (System.nanoTime() - end >= 0) return false;
      if (!main.isIdle()) {
        main.runOneTask();  // what is due, first
      } else if (RealTimeClock.requested()) {
        Thread.sleep(1);  // the clock follows real time: the next vsync comes due
      } else {
        long next = main.getNextScheduledTaskTime().toMillis();
        if (next == 0 || next > android.os.SystemClock.uptimeMillis() + frameMs) return false;
        main.runOneTask();  // moves the clock to it
      }
    }
    return true;
  }

  /**
   * CountDownLatch.await in app and test code (MethodTranslator; UiAutomator's frame wait is awaitFrame). A device test
   * posts work to the main thread, or starts something that ends on it (a FullyDrawnReporter listener, a callback), and
   * waits on a latch on its own thread while the main thread runs. Here the body is on the main thread, so the wait held
   * the queue the latch was waiting on and timed out (traced: the test's await on the main looper's thread, the posted
   * countDown run only at teardown). Where a sleep would pump (a test run, the main thread, outside a dispatch), the main
   * queue runs while the latch is awaited in short steps, and the clock moves on by the real time waited, as parkNanos
   * does, so a delayed post comes due about when it would on a device. Elsewhere it is the latch's own await. An
   * interrupt ends it with InterruptedException, the flag cleared, as the latch would.
   */
  public static void await(java.util.concurrent.CountDownLatch latch) throws InterruptedException {
    if (!pumpsWhileSleeping()) {
      latch.await();
      return;
    }
    pumpUntil(latch, Long.MAX_VALUE);
  }

  public static boolean await(java.util.concurrent.CountDownLatch latch, long timeout, TimeUnit unit)
      throws InterruptedException {
    if (timeout <= 0 || !pumpsWhileSleeping()) return latch.await(timeout, unit);
    return pumpUntil(latch, unit.toNanos(timeout));
  }

  /** Runs the main queue until the latch opens or {@code nanos} pass (Long.MAX_VALUE: no limit). */
  private static boolean pumpUntil(java.util.concurrent.CountDownLatch latch, long nanos) throws InterruptedException {
    org.robolectric.shadows.ShadowLooper main = Shadow.extract(Looper.getMainLooper());
    long start = System.nanoTime();
    while (true) {
      if (Thread.interrupted()) throw new InterruptedException();
      runDue(main, () -> latch.getCount() == 0, deadline(start, nanos));
      if (latch.getCount() == 0) return true;
      if (Thread.interrupted()) throw new InterruptedException();
      long left = nanos == Long.MAX_VALUE ? Long.MAX_VALUE : nanos - (System.nanoTime() - start);
      if (left <= 0) return false;
      long stepStart = System.nanoTime();
      boolean open = latch.await(Math.min(left, 2_000_000L), TimeUnit.NANOSECONDS);  // a worker's countDown ends it at once
      advanceClock(System.nanoTime() - stepStart);
      if (open) return true;
    }
  }

  /**
   * Parked time not yet given to the clock: the looper moves it in whole milliseconds and drops the rest, so parks of
   * under a millisecond each would never move it. Carried over between parks; reset between tests (beforeReset).
   */
  private static long parkCarryNanos;

  private static void parkStep(long nanos) {
    org.robolectric.shadows.ShadowLooper main = Shadow.extract(Looper.getMainLooper());
    long step = Math.min(nanos, 2_000_000L);
    runDue(main, () -> false, System.nanoTime() + step);
    long start = System.nanoTime();
    java.util.concurrent.locks.LockSupport.parkNanos(step);
    advanceClock(System.nanoTime() - start);
  }

  /**
   * Moves the main clock on by real time a main-thread wait took (parkStep, await), carrying what is under 1 ms. Only
   * the clock: what comes due runs at the caller's next runDue, which is bounded (idleFor would drain the queue).
   */
  private static void advanceClock(long elapsed) {
    // With --realtime-clock the clock already follows real time (the next idle's clock read catches it up).
    if (elapsed <= 0 || RealTimeClock.requested()) return;
    long total = parkCarryNanos + elapsed;
    long ms = total / 1_000_000L;
    parkCarryNanos = total - ms * 1_000_000L;
    if (ms > 0) org.robolectric.shadows.ShadowSystemClock.advanceBy(java.time.Duration.ofMillis(ms));
  }

  /** start + nanos as runDue's end; Long.MAX_VALUE (none) for a wait too long to add without overflowing. */
  private static long deadline(long start, long nanos) {
    return nanos >= Long.MAX_VALUE / 4 ? Long.MAX_VALUE : start + nanos;
  }

  /**
   * Runs the main queue's due tasks, one at a time, until it is idle, {@code stop} holds, the thread is interrupted or
   * System.nanoTime() reaches {@code end}: the main-thread waits above (await, parkNanos, sleep). Not main.idle(): an
   * endless frame loop (a Compose Popup polling its anchor, an animation that never ends) never lets it return with
   * Robolectric's unpaused Choreographer, which moves the clock a frame and runs it at once, so the wait never checked
   * its latch or deadline again (as for awaitFrame). With --realtime-clock too: a Runnable that posts itself again
   * kept idle() draining there (ShadowSimUiAutomation.settle steps the same way; the clock shadow catches the clock
   * up and waits out a traversal's barrier as the looper looks for its next message).
   */
  private static void runDue(org.robolectric.shadows.ShadowLooper main, java.util.function.BooleanSupplier stop,
      long end) {
    while (!main.isIdle() && !stop.getAsBoolean() && !Thread.currentThread().isInterrupted()
        && (end == Long.MAX_VALUE || System.nanoTime() - end < 0)) {
      main.runOneTask();
    }
  }

  /** The test APK's own context in a test run (SimRunner.useTestApkContext); null elsewhere. */
  static volatile Context testApkContext;

  /** Instrumentation.getContext() from translated code: the test APK's context, as on a device. */
  public static Context instrumentationContext(Instrumentation instrumentation) {
    Context c = testApkContext;
    return c != null && testRun() ? c : instrumentation.getContext();
  }

  private static boolean pumpsWhileSleeping() {
    return testRun() && Looper.myLooper() == Looper.getMainLooper() && !inDispatch();
  }

  /** Sleeps {@code nanos} (> 0), running the main queue's due messages meanwhile; throws on interrupt, as a sleep would. */
  private static void pumpFor(long nanos) throws InterruptedException {
    org.robolectric.shadows.ShadowLooper main = Shadow.extract(Looper.getMainLooper());
    long start = System.nanoTime();
    while (true) {
      if (Thread.interrupted()) throw new InterruptedException("sleep interrupted");
      runDue(main, () -> false, deadline(start, nanos));
      long left = nanos - (System.nanoTime() - start);  // no deadline sum to overflow for a long sleep
      if (Thread.interrupted()) throw new InterruptedException("sleep interrupted");
      if (left <= 0) return;
      long step = Math.min(left, 2_000_000L);  // a short step, then the queue again
      if (RealTimeClock.requested() && RealTimeClock.spinMargin() > 0) {  // sleeps overshoot on some VMs (issue 201)
        RealTimeClock.waitUntil(System.nanoTime() + step);
        continue;
      }
      Thread.sleep(step / 1_000_000L, (int) (step % 1_000_000L));  // throws if interrupted meanwhile, clearing the flag
    }
  }

  /** Whether this is the main thread outside any message's dispatch, where its queue can be run (runMainQueueUntil). */
  static boolean canRunMainQueue() {
    return Looper.myLooper() == Looper.getMainLooper() && !inDispatch();
  }

  /** Stands for the instrumentation thread a device runs a test body on. Never started. */
  private static final Thread TEST_BODY_THREAD = new Thread("apksim-test-body");

  /**
   * Room's main-thread check ({@code Looper.getMainLooper().getThread() == Thread.currentThread()} in
   * RoomDatabase, which the translator sends here): in a test run, the main thread running the test body itself is
   * not the main thread, as on a device, where the body runs on the instrumentation thread. A device test calling a
   * blocking DAO method from its body threw "Cannot access database on the main thread" here
   * (RoomConformanceTest). Inside a message's dispatch, runOnMainSync (onActivity, onFragment) or a lifecycle call
   * (the app's startup, an activity's onCreate) it is the main thread, and Room refuses as on a device. Main-thread work an Espresso action runs inline from the body is let
   * through, where a device would refuse.
   */
  public static Thread roomMainThread(Looper looper) {
    Thread main = looper.getThread();
    return main == Thread.currentThread() && inTestBody() ? TEST_BODY_THREAD : main;
  }

  /** As {@link #roomMainThread}, for Room before 2.6 (ArchTaskExecutor.isMainThread). */
  public static boolean roomIsMainThread(Object archTaskExecutor) {
    boolean main;
    try {  // the app's class, so by reflection; its delegate decides (InstantTaskExecutorRule's says always)
      main = (Boolean) archTaskExecutor.getClass().getMethod("isMainThread").invoke(archTaskExecutor);
    } catch (ReflectiveOperationException e) {
      throw new IllegalStateException(e);
    }
    return main && !(Looper.getMainLooper().isCurrentThread() && inTestBody());
  }

  /**
   * The main thread running a test's own code (the test method, @Before, @After: under JUnit's
   * FrameworkMethod.runReflectiveCall), outside any dispatch, runOnMainSync, ActivityScenario.onActivity (which runs
   * its block at once when called on the main thread, onFragment's too), Activity.runOnUiThread (the same), or
   * lifecycle call the framework makes
   * (Instrumentation.callApplicationOnCreate, callActivityOnCreate and the rest, a provider's attachInfo), which a
   * device runs on the main thread. So the app's startup, which runs before the test method, and an activity or
   * fragment a test launches from its body still count as the main thread. Off with -Dapksim.roomTestBody=false.
   */
  private static boolean inTestBody() {
    if (!testRun() || "false".equals(System.getProperty("apksim.roomTestBody")) || !canRunMainQueue()) return false;
    return StackWalker.getInstance().walk(s -> {
      boolean junit = false;
      for (StackWalker.StackFrame f : (Iterable<StackWalker.StackFrame>) s::iterator) {
        if (mainThreadWork(f)) return false;
        if (f.getClassName().equals("org.junit.runners.model.FrameworkMethod$1")
            && f.getMethodName().equals("runReflectiveCall")) {
          junit = true;
        }
      }
      return junit;
    });
  }

  /**
   * A frame of work a device runs on the main thread although the test body called it: runOnMainSync,
   * ActivityScenario.onActivity (which runs its block at once when called on the main thread, onFragment's too),
   * Activity.runOnUiThread (the same), a lifecycle call the framework makes (Instrumentation.callApplicationOnCreate,
   * callActivityOnCreate and the rest), a provider's attachInfo.
   */
  private static boolean mainThreadWork(StackWalker.StackFrame f) {
    String c = f.getClassName();
    String m = f.getMethodName();
    return m.equals("runOnMainSync")
        || (c.equals("androidx.test.core.app.ActivityScenario") && m.equals("onActivity"))
        || (c.equals("android.app.Activity") && m.equals("runOnUiThread"))
        || (c.equals("android.app.Instrumentation") && m.startsWith("call"))
        || (c.equals("android.content.ContentProvider") && m.equals("attachInfo"));
  }

  /**
   * Whether this is the main thread standing in for the instrumentation thread a device runs a test on: a test run,
   * outside any message's dispatch and any work a device runs on the main thread ({@link #mainThreadWork}). The test
   * body, its rules and helpers are; the app's callbacks, runOnMainSync and onActivity blocks are not. Unlike Room's
   * {@link #inTestBody}, it does not ask for JUnit's frame: a rule's code after its statement runs on the
   * instrumentation thread too. Instrumentation.send*Sync deliver input here where the framework would refuse it.
   */
  static boolean onInstrumentationThread() {
    if (!testRun() || !canRunMainQueue()) return false;
    return StackWalker.getInstance().walk(s -> s.noneMatch(TestActivities::mainThreadWork));
  }

  /**
   * Runs the main queue until {@code done} holds, the thread is interrupted, or {@code nanos} pass (Long.MAX_VALUE: no
   * limit), the clock moving on by the real time waited, as {@link #await} does for a latch: for a wait whose end the
   * main thread brings (an activity monitor's hit). True when {@code done} holds; on interrupt it returns false with
   * the interrupt flag kept, so JUnit's FailOnTimeout fails an untimed wait cleanly instead of hitting its halt
   * watchdog.
   */
  static boolean pumpUntil(java.util.function.BooleanSupplier done, long nanos) {
    org.robolectric.shadows.ShadowLooper main = Shadow.extract(Looper.getMainLooper());
    long start = System.nanoTime();
    while (true) {
      if (done.getAsBoolean()) return true;
      if (Thread.currentThread().isInterrupted()) return false;
      runDue(main, done, deadline(start, nanos));
      if (done.getAsBoolean()) return true;
      if (Thread.currentThread().isInterrupted()) return false;
      long left = nanos == Long.MAX_VALUE ? Long.MAX_VALUE : nanos - (System.nanoTime() - start);
      if (left <= 0) return false;
      long stepStart = System.nanoTime();
      java.util.concurrent.locks.LockSupport.parkNanos(Math.min(left, 2_000_000L));
      advanceClock(System.nanoTime() - stepStart);
    }
  }

  /**
   * Instrumentation.waitForMonitor and waitForMonitorWithTimeout (and ActivityMonitor's own waits) from a test body:
   * on a device the body waits on the instrumentation thread while the main thread starts the activity the monitor
   * looks for. Here the body is on the main thread, so the wait held the queue that would start it: waitForMonitor
   * never returned and the timed one gave null (ActivityMonitorWaitTest, with --start-activities). On the body's
   * stand-in for the instrumentation thread ({@link #onInstrumentationThread}) the main queue runs while it waits.
   */
  @Implements(value = Instrumentation.ActivityMonitor.class)
  public static class ShadowSimActivityMonitor {
    @org.robolectric.annotation.RealObject private Instrumentation.ActivityMonitor self;

    @Implementation
    protected Activity waitForActivity() {
      if (!onInstrumentationThread()) {
        return org.robolectric.util.reflector.Reflector.reflector(ActivityMonitorReflector.class, self)
            .waitForActivity();
      }
      return take(Long.MAX_VALUE);
    }

    @Implementation
    protected Activity waitForActivityWithTimeout(long timeOut) {
      if (!onInstrumentationThread()) {
        return org.robolectric.util.reflector.Reflector.reflector(ActivityMonitorReflector.class, self)
            .waitForActivityWithTimeout(timeOut);
      }
      return take(TimeUnit.MILLISECONDS.toNanos(Math.max(0, timeOut)));
    }

    /** As the framework's waits: the activity last seen, which the monitor then forgets; null when none came. */
    private Activity take(long nanos) {
      pumpUntil(() -> last() != null, nanos);
      synchronized (self) {
        Activity a = last();
        ReflectionHelpers.setField(self, "mLastActivity", null);
        return a;
      }
    }

    private Activity last() {
      synchronized (self) {
        return ReflectionHelpers.getField(self, "mLastActivity");
      }
    }

    @org.robolectric.util.reflector.ForType(Instrumentation.ActivityMonitor.class)
    interface ActivityMonitorReflector {
      @org.robolectric.util.reflector.Direct
      Activity waitForActivity();

      @org.robolectric.util.reflector.Direct
      Activity waitForActivityWithTimeout(long timeOut);
    }
  }

  /**
   * After input the test body delivered on the main thread (Instrumentation.send*Sync): runs what handling it queued
   * on the main thread for now, up to a marker posted after it (a click a view posts on its up, a dialog's dismissal),
   * as a device's main thread does while its test thread goes on. Bounded by the marker: work posted for later, a
   * frame loop, stays queued, and the clock does not move. With --realtime-clock a traversal waits for the next vsync
   * and its sync barrier holds the marker (a new dialog's first one, a layout asked for before a click), while the
   * looper counts as idle: so there it waits for that frame, in real time.
   */
  static void runInputWork() {
    org.robolectric.shadows.ShadowLooper main = Shadow.extract(Looper.getMainLooper());
    boolean[] reached = {false};
    new Handler(Looper.getMainLooper()).post(() -> reached[0] = true);
    if (RealTimeClock.requested()) pumpUntil(() -> reached[0], TimeUnit.SECONDS.toNanos(5));
    else runDue(main, () -> reached[0], System.nanoTime() + TimeUnit.SECONDS.toNanos(5));
  }

  /**
   * On the main thread outside a dispatch ({@link #canRunMainQueue}): runs the main queue's due messages until
   * {@code done} or {@code nanos} have passed, for work that waits on its own thread's queue (an ordered broadcast's
   * result from a shell command). The clock does not move, as in sleep.
   */
  static void runMainQueueUntil(java.util.function.BooleanSupplier done, long nanos) throws InterruptedException {
    org.robolectric.shadows.ShadowLooper main = Shadow.extract(Looper.getMainLooper());
    long start = System.nanoTime();
    while (true) {
      main.idle();
      if (done.getAsBoolean() || System.nanoTime() - start >= nanos) return;
      Thread.sleep(2);
    }
  }

  /**
   * Whether the main thread is inside a message's dispatch (or a looper's own loop), not in the test body itself.
   * Compose's test library hands its clock's frames and runOnIdle to runOnUiThread, which on a device is a message on
   * the main thread, so that counts too. Its frames compose and measure outside any Handler message here, and a park
   * there (a composable's runBlocking, as Compose Multiplatform's stringResource does) ran the main queue: a window
   * frame then drew the Compose view, whose measureAndLayout ran again inside the measure already in progress
   * ("performMeasureAndLayout called during measure layout"). On a device that park just blocks the main thread.
   */
  private static boolean inDispatch() {
    return StackWalker.getInstance().walk(s -> s.anyMatch(f -> {
      String c = f.getClassName();
      return (c.equals("android.os.Handler") && f.getMethodName().equals("dispatchMessage")) || c.equals("android.os.Looper")
          || c.equals("android.view.Choreographer$FrameDisplayEventReceiver")
          || (c.equals("androidx.compose.ui.test.AndroidSynchronization_androidKt") && f.getMethodName().equals("runOnUiThread"));
    }));
  }

  static ActivityController<?> controller(Activity a) {
    Object shadow = Shadow.extract(a);
    if (shadow instanceof ShadowSimActivity s && s.place != null) return s.place[0];
    return ReflectionHelpers.getField(shadow, "controller");
  }

  /** Delivers a permission request's answer as Activity.dispatchRequestPermissionsResult does: the next one may be made. */
  static void permissionsResult(Activity a, int requestCode, String[] permissions, int[] results, int deviceId) {
    ReflectionHelpers.setField(Activity.class, a, "mHasCurrentPermissionsRequest", false);
    a.onRequestPermissionsResult(requestCode, permissions, results, deviceId);
  }

  /** {@code old} has been made again. When it finished meanwhile, in its onDestroy for one, the new one goes: to the system both are one activity. */
  public static void madeAgain(Activity old) {
    if (old.isFinishing()) ((ShadowSimActivity) Shadow.extract(old)).finish();
  }

  private static void post(Runnable r) {
    new Handler(Looper.getMainLooper()).post(r);
  }

  /**
   * Robolectric injects keys (Espresso's pressBack, UiAutomation) straight into the root view, past ViewRootImpl. With
   * back callbacks enabled (API 33+ opt-in, the default from 36) ViewRootImpl gives BACK to the window's top
   * OnBackInvokedCallback before the views see it, and Activity.onKeyUp then leaves BACK alone, so the key did
   * nothing. As ViewRootImpl: the up goes to the top callback (an app's, else the activity's own, which ends in
   * ActivityClient.onBackPressed below); the down is consumed. In a test run keys and touches switch touch mode first,
   * as ViewRootImpl's early input stage does ({@link TouchMode#atWindow}). A running instance's input has switched it in
   * Host's dispatch, so there an app that calls its decor view's dispatchKeyEvent itself switches nothing, as on a device.
   */
  @Implements(className = "com.android.internal.policy.DecorView", isInAndroidSdk = false)
  public static class ShadowSimDecorView extends org.robolectric.shadows.ShadowViewGroup {
    @org.robolectric.annotation.RealObject private View realDecor;

    @Implementation
    protected boolean dispatchTouchEvent(android.view.MotionEvent e) {
      if (testRun()) TouchMode.atWindow(realDecor, e);
      return org.robolectric.util.reflector.Reflector.reflector(DecorViewReflector.class, realDecor).dispatchTouchEvent(e);
    }

    @Implementation
    protected boolean dispatchKeyEvent(android.view.KeyEvent e) {
      if (testRun() && TouchMode.atWindow(realDecor, e)) return true;  // a navigation key used up by leaving touch mode
      if (testRun() && e.getKeyCode() == android.view.KeyEvent.KEYCODE_BACK) {
        Activity a = activityOf(realDecor);
        if (a != null && android.window.WindowOnBackInvokedDispatcher.isOnBackInvokedCallbackEnabled(a)) {
          if (e.getAction() == android.view.KeyEvent.ACTION_UP && !e.isCanceled()) {
            android.view.ViewRootImpl root = realDecor.getViewRootImpl();
            Object d = root == null ? null : root.getOnBackInvokedDispatcher();
            android.window.OnBackInvokedCallback top =
                d instanceof android.window.WindowOnBackInvokedDispatcher w ? w.getTopCallback() : null;
            // ViewRootImpl's own compat callback only re-sends the key; under Robolectric the window's dispatcher
            // can take the app for one without callbacks while the activity has them (Activity.onKeyUp then
            // ignores BACK), so that one stands for "no app callback": the activity's back, which runs androidx's
            // OnBackPressedDispatcher and ends in Activity.onBackInvoked (ActivityClient.onBackPressed below).
            if (top != null && !top.getClass().getName().startsWith("android.view.ViewRootImpl")) Host.backInvoked(top);
            else a.onBackPressed();
          }
          return true;
        }
      }
      return org.robolectric.util.reflector.Reflector.reflector(DecorViewReflector.class, realDecor).dispatchKeyEvent(e);
    }

    @org.robolectric.util.reflector.ForType(className = "com.android.internal.policy.DecorView")
    interface DecorViewReflector {
      @org.robolectric.util.reflector.Direct
      boolean dispatchKeyEvent(android.view.KeyEvent e);

      @org.robolectric.util.reflector.Direct
      boolean dispatchTouchEvent(android.view.MotionEvent e);
    }
  }

  /** A PopupWindow's root (a Spinner's list, a menu, a dropdown): input reaching it switches touch mode as a DecorView's. */
  @Implements(className = "android.widget.PopupWindow$PopupDecorView", isInAndroidSdk = false)
  public static class ShadowSimPopupDecorView extends org.robolectric.shadows.ShadowViewGroup {
    @org.robolectric.annotation.RealObject private View realDecor;

    @Implementation
    protected boolean dispatchTouchEvent(android.view.MotionEvent e) {
      if (testRun()) TouchMode.atWindow(realDecor, e);
      return org.robolectric.util.reflector.Reflector.reflector(PopupDecorViewReflector.class, realDecor).dispatchTouchEvent(e);
    }

    @Implementation
    protected boolean dispatchKeyEvent(android.view.KeyEvent e) {
      if (testRun() && TouchMode.atWindow(realDecor, e)) return true;
      return org.robolectric.util.reflector.Reflector.reflector(PopupDecorViewReflector.class, realDecor).dispatchKeyEvent(e);
    }

    @org.robolectric.util.reflector.ForType(className = "android.widget.PopupWindow$PopupDecorView")
    interface PopupDecorViewReflector {
      @org.robolectric.util.reflector.Direct
      boolean dispatchKeyEvent(android.view.KeyEvent e);

      @org.robolectric.util.reflector.Direct
      boolean dispatchTouchEvent(android.view.MotionEvent e);
    }
  }

  /**
   * The deprecated ActivityGroup and TabActivity run their own code over {@link ShadowSimActivity}: Robolectric's shadows of
   * them extend its ShadowActivity, not apksim's, so the first finish() or back of one threw ClassCastException (issue 898),
   * and its getTabHost() is a TabHost outside the window.
   */
  @SuppressWarnings("deprecation")
  @Implements(android.app.ActivityGroup.class)
  public static class ShadowSimActivityGroup extends ShadowSimActivity {
    /**
     * What an app starts activities inside this one with (a tab's Intent). It launches them through ActivityThread
     * itself, which reads its system context; Robolectric keeps that one apart (RuntimeEnvironment.systemContext).
     */
    @Implementation
    protected android.app.LocalActivityManager getLocalActivityManager() {
      Object thread = org.robolectric.RuntimeEnvironment.getActivityThread();
      if (org.robolectric.util.ReflectionHelpers.getField(thread, "mSystemContext") == null) {
        org.robolectric.util.ReflectionHelpers.setField(thread, "mSystemContext", org.robolectric.RuntimeEnvironment.systemContext);
      }
      return org.robolectric.util.reflector.Reflector.reflector(ActivityGroupReflector.class, realActivity).getLocalActivityManager();
    }
  }

  @SuppressWarnings("deprecation")
  @org.robolectric.util.reflector.ForType(android.app.ActivityGroup.class)
  interface ActivityGroupReflector {
    @org.robolectric.util.reflector.Direct
    android.app.LocalActivityManager getLocalActivityManager();
  }

  @SuppressWarnings("deprecation")
  @Implements(android.app.TabActivity.class)
  public static class ShadowSimTabActivity extends ShadowSimActivityGroup {}

  /**
   * The activity's side of back and finish. Robolectric's onBackPressed only calls finish(), where Android 16 runs
   * Activity.onBackInvoked: ActivityClient.onBackPressed, which moves a launcher task's root to the background (see
   * below). And its finish() only marks the activity finishing; the system would then pause, stop and destroy it and
   * resume the one below, which Host does in its own stack and is done here for a test run (finished).
   * ActivityScenario's close calls finish() and then pauses, stops and destroys the activity itself, so that post
   * finds it destroyed.
   */
  @Implements(Activity.class)
  public static class ShadowSimActivity extends org.robolectric.shadows.ShadowActivity {
    // A request before startActivity or in onUserLeaveHint is for the Settings start on this loop turn.
    // Only a pinned window remains in PiP after Host has drained the starts.
    private android.app.PictureInPictureParams picture;
    private android.view.WindowManager.LayoutParams fullSize;
    private boolean repin;
    /**
     * Of a guest's window on the desktop that was made again with another controller: the live one, for all its instances,
     * so that an old one that an app keeps holds none of those between.
     */
    private volatile ActivityController<?>[] place;

    static void place(Activity old, ActivityController<?> made) {
      ShadowSimActivity was = Shadow.extract(old), now = Shadow.extract((Activity) made.get());
      ActivityController<?>[] place = was.place == null ? new ActivityController<?>[1] : was.place;
      place[0] = made;
      now.place = was.place = place;
    }

    @Implementation
    @Override protected void enterPictureInPictureMode() {
      if (testRun()) super.enterPictureInPictureMode();
      else enterPictureInPictureMode(null);
    }

    @Implementation
    @Override protected boolean enterPictureInPictureMode(android.app.PictureInPictureParams params) {
      if (testRun()) return super.enterPictureInPictureMode(params);
      if (!realActivity.getActivityInfo().supportsPictureInPicture()
          || !realActivity.getPackageManager().hasSystemFeature(android.content.pm.PackageManager.FEATURE_PICTURE_IN_PICTURE)) {
        return false;
      }
      picture = params;
      return Host.requestGuide(realActivity);
    }

    @Implementation
    @Override protected boolean isInPictureInPictureMode() {
      return testRun() ? super.isInPictureInPictureMode() : fullSize != null || repin || Host.requestedGuide(realActivity);
    }

    /** What was said of it in place of the manifest's words, or null: {@link LockScreen}. */
    private Boolean showWhenLocked, inheritShowWhenLocked;

    @Implementation
    @Override protected void setShowWhenLocked(boolean on) {
      super.setShowWhenLocked(on);
      showWhenLocked = on;
    }

    @Implementation protected void setInheritShowWhenLocked(boolean on) { inheritShowWhenLocked = on; }

    boolean shows(android.content.pm.ActivityInfo info) {
      return showWhenLocked != null ? showWhenLocked : (info.flags & android.content.pm.ActivityInfo.FLAG_SHOW_WHEN_LOCKED) != 0;
    }

    boolean inherits(android.content.pm.ActivityInfo info) {
      return inheritShowWhenLocked != null ? inheritShowWhenLocked
          : (info.privateFlags & android.content.pm.ActivityInfo.FLAG_INHERIT_SHOW_WHEN_LOCKED) != 0;
    }

    /** Carry the request to the new activity, which has its own full-size window attributes, and what it said of the lock screen. */
    static void replaced(Activity old, Activity replacement) {
      if (old == replacement || !(Shadow.extract(old) instanceof ShadowSimActivity was)) return;
      ShadowSimActivity now = Shadow.extract(replacement);
      if (now.showWhenLocked == null) now.showWhenLocked = was.showWhenLocked;
      if (now.inheritShowWhenLocked == null) now.inheritShowWhenLocked = was.inheritShowWhenLocked;
      if (was.fullSize == null) return;
      now.picture = was.picture;
      now.repin = true;
    }

    /** A guide is the caller's live window, paused and drawn above Settings without taking its focus or input. */
    boolean guide(boolean overSettings) {
      boolean pin = overSettings && isInPictureInPictureMode();
      repin = false;
      if (pin) {
        boolean entering = fullSize == null;
        if (entering) {
          fullSize = new android.view.WindowManager.LayoutParams();
          fullSize.copyFrom(realActivity.getWindow().getAttributes());
        }
        SpecialAccessActivity.pin(realActivity, picture);
        if (entering) realActivity.onPictureInPictureModeChanged(true, realActivity.getResources().getConfiguration());
      } else if (fullSize != null) {
        realActivity.getWindow().setAttributes(fullSize);
        fullSize = null;
        realActivity.onPictureInPictureModeChanged(false, realActivity.getResources().getConfiguration());
      }
      return pin;
    }

    @Implementation
    @Override
    protected void onBackPressed() {
      if (!testRun()) {
        if (!Host.moveRootToBack(realActivity)) super.onBackPressed();
        return;
      }
      org.robolectric.util.reflector.Reflector.reflector(ActivityReflector.class, realActivity).onBackPressed();
    }

    /**
     * The focused view of the activity's window, as Activity has it. Robolectric's is a field only a test sets, so it was
     * always null: React Native reloaded a dev build at a second "r" typed into a text field, as with no field focused.
     */
    @Implementation
    @Override
    protected View getCurrentFocus() {
      View set = super.getCurrentFocus();
      if (set != null) return set;
      android.view.Window window = realActivity.getWindow();
      return window != null ? window.getCurrentFocus() : null;
    }

    /** The app says its screen is complete, which ends the start of a Baseline Profile being recorded. */
    @Implementation
    @Override
    protected void reportFullyDrawn() {
      super.reportFullyDrawn();
      ProfileRecorder.fullyDrawn();
    }

    // On a device finish sends the result through Binder before returning. Host drains finishes later,
    // when the sender may already have changed the result or an object inside its extras.
    private boolean sentResult;
    private int sentCode;
    private Intent sentData;

    @Override public int getResultCode() { return sentResult ? sentCode : super.getResultCode(); }
    @Override public Intent getResultIntent() { return sentResult ? sentData : super.getResultIntent(); }

    private void snapshotResult() {
      sentCode = super.getResultCode();
      Intent data = super.getResultIntent();
      if (data != null) {
        android.os.Parcel parcel = android.os.Parcel.obtain();
        try {
          data.writeToParcel(parcel, 0);
          parcel.setDataPosition(0);
          sentData = Intent.CREATOR.createFromParcel(parcel);
          sentData.setExtrasClassLoader(realActivity.getClassLoader());
        } finally {
          parcel.recycle();
        }
      }
      sentResult = true;
    }

    @Implementation
    @Override
    protected void finish() {
      Activity now = ending(realActivity);
      if (now != realActivity) {
        ((ShadowSimActivity) Shadow.extract(now)).finish();  // not by an override of the app's finish()
        return;
      }
      if (!testRun() && !sentResult) snapshotResult();
      Exits.finishing(realActivity, "finish");  // who, for the exit line if it was the last activity
      Bundles.finishing(realActivity);  // a failure bundle's tree, while this activity's windows are still there
      super.finish();
      Intent intent = realActivity.getIntent();
      if (intent != null && "android.appwidget.action.APPWIDGET_CONFIGURE".equals(intent.getAction()) && getResultCode() == Activity.RESULT_OK) {
        AppWidgets.configured(intent);
      }
      if (testRun()) {
        Activity a = realActivity;
        post(() -> finished(a));
      }
    }

    /** {@code a}, or for a call that ends it the one in its place since it was made again, as on a device. The result is the one that {@code a} has set. */
    static Activity ending(Activity a) {
      Activity now = AppTasks.now(a);
      if (now == a) return a;
      ShadowSimActivity old = Shadow.extract(a);
      if (!now.isFinishing()) now.setResult(old.getResultCode(), old.getResultIntent());
      ReflectionHelpers.setField(Activity.class, a, "mFinished", true);
      return now;
    }

    /**
     * recreate() as a device has it: calls while one is pending for this activity are one relaunch, and a relaunch never
     * runs inside another. The relaunch is a configuration change of this activity (Host.recreate), as the `recreate`
     * command: Robolectric's ActivityController.recreate() left the new window detached and threw an NPE in
     * windowFocusChanged waiting for its focus, which ended the app (issue 410: an in-app theme switch). Running
     * instances only; test runs keep Robolectric's posted ActivityController.recreate, held while another lifecycle
     * transition runs and dropped once the activity is destroyed.
     */
    private volatile boolean recreatePending;

    @Implementation
    @Override
    protected void recreate() {
      if (realActivity.isFinishing()) return;  // as ActivityThread.scheduleRelaunchActivityIfPossible
      if (testRun()) {
        ActivityController<?> c = controller(realActivity);
        if (c == null) {
          super.recreate();  // Robolectric's exception for an activity no controller manages
          return;
        }
        // Robolectric's: a message that recreates the controller's activity. Not inside another lifecycle transition,
        // and not once that activity is destroyed (ActivityThread drops a relaunch whose record is gone, where
        // Robolectric threw "destroyed already").
        post(() -> ActivityController.whenSettled(() -> {
          if (!over(c.get())) c.recreate();
        }));
        return;
      }
      if (recreatePending) return;
      ActivityController<?> c = controller(realActivity);
      if (c == null) {
        super.recreate();
        return;
      }
      recreatePending = true;
      new android.os.Handler(Looper.getMainLooper()).post(() -> runRecreate(c, realActivity, () -> recreatePending = false));
    }

    /** Here and not in the Instrumentation: androidx.test's starts each of them by itself. */
    @Implementation
    protected void startActivities(Intent[] intents, Bundle options) {
      AppTasks.several(() -> org.robolectric.util.reflector.Reflector.reflector(ActivityReflector.class, realActivity).startActivities(intents, options));
    }

    @Implementation
    @Override
    protected void finishAffinity() {
      // As the framework has them, where Robolectric only marks this one finishing.
      if (realActivity.getParent() != null) throw new IllegalStateException("Can not be called from an embedded activity");
      if (super.getResultCode() != Activity.RESULT_CANCELED || super.getResultIntent() != null) {
        throw new IllegalStateException("Can not be called to deliver a result");
      }
      AppTasks.finishAffinity(realActivity);
    }

    /** As the framework's, whose call to the system answers nothing here. */
    @Implementation
    protected boolean navigateUpTo(Intent asked) {
      if (realActivity.getParent() != null) return realActivity.getParent().navigateUpToFromChild(realActivity, asked);
      Intent up = ShadowSimInstrumentation.copyOf(asked);
      if (up.getComponent() == null) up.setComponent(up.resolveActivity(realActivity.getPackageManager()));
      if (up.getComponent() == null) return false;
      if (!testRun() && !sentResult) snapshotResult();
      return AppTasks.navigateUpTo(realActivity, up);
    }

    /** What this one started for the result REQUESTCODE ends. In a test run such a start is only recorded, and another process does not know what its own ones started. */
    @Implementation
    protected void finishActivity(int requestCode) {
      if (!testRun() && !(AppProcesses.on && AppProcesses.other())) Host.finishChild(realActivity, requestCode);
    }

    /** It finishes without a call to the app's finish(). Unless it asked for that itself, a result it has set is not sent. */
    void ended(Throwable by, boolean asked) {
      if (!asked) sentResult = true;  // RESULT_CANCELED, no data, if it had not finished before
      Exits.finishing(realActivity, by);
      Bundles.finishing(realActivity);
      ReflectionHelpers.setField(Activity.class, realActivity, "mFinished", true);
    }

    /**
     * The task it started in ({@link AppTasks}), also while it finishes; -1 once it has finished and gone, as on a device
     * (a recreated one's record lives on).
     */
    @Implementation
    @Override
    protected int getTaskId() {
      return realActivity.isDestroyed() && realActivity.isFinishing() ? -1 : AppTasks.of(realActivity);
    }

    /** Every activity record is attached to its controller before onCreate: it joins the task then, or starts a new one. */
    @Override
    @SuppressWarnings("rawtypes")
    public <T extends Activity> void attachController(ActivityController controller) {
      super.attachController(controller);
      if (realActivity instanceof AwayActivity a) a.unseen();
      AppTasks.attached(realActivity, controller);
    }

    @Implementation
    @Override
    protected void finishAndRemoveTask() {
      if (!testRun() && !sentResult) snapshotResult();
      AppTasks.finishAndRemoveTask(realActivity);
    }

    /**
     * A permission request that needs nobody to answer it is answered, as the framework does (Activity.requestPermissions'
     * "No requestable permission"): the permissions it has already (all of them under --permissions grant, an install
     * with -g) as granted, ones its manifest does not ask for as denied, and under --permissions deny the rest as denied
     * too. In a test run only: there a request was recorded and never answered; a running instance's are Permissions'.
     * One that would show the system's dialog still waits, as on a device with nobody to tap it.
     */
    @Implementation(minSdk = 35)
    @Override
    protected void requestPermissions(String[] permissions, int requestCode, int deviceId) {
      boolean busy = ReflectionHelpers.getField(realActivity, "mHasCurrentPermissionsRequest");
      super.requestPermissions(permissions, requestCode, deviceId);
      if (!testRun() || busy) return;  // busy: the framework has cancelled this one
      int[] results = InstallState.answerWithoutDialog(realActivity, permissions);
      if (results == null) return;
      Activity a = realActivity;
      post(() -> permissionsResult(a, requestCode, permissions, results, deviceId));
    }

    /**
     * With the sender's fill-in intent, which Robolectric keeps for a test to read and does not send: a widget's or a
     * notification's list row says with it which row was tapped. As there, the flags to set and clear are not applied.
     * A device asks for no result when the sender starts several activities in one go (getActivities), and for one when it is of one.
     */
    @Implementation
    @Override
    public void startIntentSenderForResult(android.content.IntentSender sender, int requestCode, Intent fillIn, int flagsMask, int flagsValues,
        int extraFlags, Bundle options) throws android.content.IntentSender.SendIntentException {
      int request = starts(sender) > 1 ? -1 : requestCode;
      if (!Main.HAS_PLUGINS) {
        AppTasks.sent(realActivity, () -> sendForResult(sender, request, fillIn, flagsMask, flagsValues, extraFlags, options));
        return;
      }
      Activity before = ServicePlugins.SENDING.get();
      ServicePlugins.SENDING.set(realActivity);
      try {
        AppTasks.sent(realActivity, () -> sendForResult(sender, request, fillIn, flagsMask, flagsValues, extraFlags, options));
      } finally {
        ServicePlugins.SENDING.set(before);
      }
    }

    /** How many intents SENDER has, 0 for one that Robolectric did not make. */
    private static int starts(android.content.IntentSender sender) {
      return sender instanceof org.robolectric.fakes.RoboIntentSender robo
          ? ((org.robolectric.shadows.ShadowPendingIntent) Shadow.extract(robo.getPendingIntent())).getSavedIntents().length : 0;
    }

    private void sendForResult(android.content.IntentSender sender, int requestCode, Intent fillIn, int flagsMask, int flagsValues,
        int extraFlags, Bundle options) throws android.content.IntentSender.SendIntentException {
      try {
        if (fillIn == null || !(sender instanceof org.robolectric.fakes.RoboIntentSender robo)) {
          super.startIntentSenderForResult(sender, requestCode, fillIn, flagsMask, flagsValues, extraFlags, options);
          return;
        }
        sendFilledIn(realActivity, robo, fillIn, requestCode, options);
      } catch (RuntimeException e) {
        if (e.getCause() instanceof android.app.PendingIntent.CanceledException c) throw new android.content.IntentSender.SendIntentException(c);
        throw e;
      }
    }

    /**
     * As ActivityStarter does with START_FLAG_ONLY_IF_NEEDED: nothing starts, and the caller keeps the intent, when it
     * is for the caller's own class and makes no new task, whatever its launch mode; any other start is an ordinary one. Activity's own asks ActivityTaskManager, not Instrumentation, so the start was lost and the app was told it
     * had happened.
     */
    @Implementation
    protected boolean startActivityIfNeeded(Intent intent, int requestCode, Bundle options) {
      if (realActivity.getParent() != null) {
        throw new UnsupportedOperationException("startActivityIfNeeded can only be called from a top-level activity");
      }
      if (wouldGetItself(intent)) return false;
      android.net.Uri referrer = realActivity.onProvideReferrer();
      if (referrer != null) intent.putExtra(Intent.EXTRA_REFERRER, referrer);
      realActivity.startActivityForResult(intent, requestCode, options);
      return true;
    }

    private boolean wouldGetItself(Intent intent) {
      int task = Intent.FLAG_ACTIVITY_NEW_TASK | Intent.FLAG_ACTIVITY_MULTIPLE_TASK;
      if ((intent.getFlags() & task) == task || (intent.getFlags() & Intent.FLAG_ACTIVITY_NEW_DOCUMENT) != 0) return false;
      ActivityInfo info = intent.resolveActivityInfo(realActivity.getPackageManager(), 0);
      if (info == null || !info.packageName.equals(realActivity.getPackageName())) return false;
      String name = info.targetActivity != null ? info.targetActivity : info.name;
      return name.equals(realActivity.getClass().getName());
    }

    /**
     * As ActivityTaskManagerService does: the activity after this one of those that take INTENT with this one's data is
     * started, for whoever this one answers; false where there is none. Activity's own asks its stand-in, which says so always.
     */
    @Implementation
    protected boolean startNextMatchingActivity(Intent intent, Bundle options) {
      if (realActivity.getParent() != null) {
        throw new UnsupportedOperationException("startNextMatchingActivity can only be called from a top-level activity");
      }
      Intent next = new Intent(intent);
      next.setDataAndType(realActivity.getIntent().getData(), realActivity.getIntent().getType());
      next.setComponent(null);
      boolean past = false;
      for (android.content.pm.ResolveInfo r : realActivity.getPackageManager().queryIntentActivities(next, android.content.pm.PackageManager.MATCH_DEFAULT_ONLY)) {
        ActivityInfo info = r.activityInfo;
        if (past) {
          next.setClassName(info.packageName, info.name);
          next.setFlags(next.getFlags() & ~(Intent.FLAG_ACTIVITY_CLEAR_TOP | Intent.FLAG_ACTIVITY_MULTIPLE_TASK | Intent.FLAG_ACTIVITY_NEW_TASK)
              | (realActivity.getCallingActivity() != null ? Intent.FLAG_ACTIVITY_FORWARD_RESULT : 0));
          realActivity.startActivityForResult(next, -1, options);
          return true;
        }
        past = new android.content.ComponentName(info.packageName, info.name).equals(realActivity.getComponentName());
      }
      return false;
    }

    @org.robolectric.util.reflector.ForType(Activity.class)
    interface ActivityReflector {
      @org.robolectric.util.reflector.Direct
      void onBackPressed();

      @org.robolectric.util.reflector.Direct
      void startActivities(Intent[] intents, Bundle options);
    }
  }

  /** Whether no relaunch comes for {@code a}: it is destroyed, or has finished while stopped or before its onStart. */
  private static boolean over(Activity a) {
    return a.isDestroyed() || a.isFinishing() && Host.isStopped(a);
  }

  private static void sendFilledIn(Context caller, org.robolectric.fakes.RoboIntentSender sender, Intent fillIn, int requestCode, Bundle options) {
    ReflectionHelpers.callInstanceMethod(org.robolectric.shadows.ShadowPendingIntent.class, Shadow.extract(sender.getPendingIntent()), "send",
        ReflectionHelpers.ClassParameter.from(Context.class, caller), ReflectionHelpers.ClassParameter.from(int.class, 0),
        ReflectionHelpers.ClassParameter.from(Intent.class, fillIn), ReflectionHelpers.ClassParameter.from(android.app.PendingIntent.OnFinished.class, null),
        ReflectionHelpers.ClassParameter.from(android.os.Handler.class, null), ReflectionHelpers.ClassParameter.from(String.class, null),
        ReflectionHelpers.ClassParameter.from(Bundle.class, options), ReflectionHelpers.ClassParameter.from(int.class, requestCode));
  }

  private static boolean recreating;
  private static final java.util.ArrayDeque<Runnable> DEFERRED_RECREATES = new java.util.ArrayDeque<>();

  /** Runs one recreate at a time on the main thread; one asked for meanwhile (another activity's) waits its turn. */
  private static void runRecreate(ActivityController<?> c, Activity asker, Runnable done) {
    if (recreating) {
      DEFERRED_RECREATES.add(() -> runRecreate(c, asker, done));
      return;
    }
    recreating = true;
    try {
      done.run();  // a recreate() during this relaunch (the old activity's teardown) is a new request
      // Nothing to relaunch when the activity that asked is gone: finished and destroyed (Robolectric's recreate
      // throws there), or already relaunched by something else (a configuration change), as a device merges them.
      if (c.get() == asker && !over(asker) && !Host.recreate(c)) {
        System.err.println("[apksim] recreate: " + asker.getClass().getName()
            + " is not in the activity stack; Robolectric's recreate");
        c.recreate();
      }
    } finally {
      recreating = false;
      // In the finally: with -Dapksim.crashes=log the app runs on after a recreate that threw, and what waited
      // behind it must still get its turn.
      Runnable next = DEFERRED_RECREATES.poll();
      if (next != null) new android.os.Handler(Looper.getMainLooper()).post(next);
    }
  }

  /** AppTask.moveToFront (AppTasks): a task Back moved to the background comes up again; nothing goes down for it. */
  static void taskToFront() {
    Host.arrange(controllers(withWindows()), false, true);
  }

  /**
   * The system's side of finishing {@code a}: paused, stopped and destroyed, then what it covered comes back. Never
   * inside another lifecycle transition (ActivityController.whenSettled): a main-thread park in onStop runs the main
   * queue here, and ActivityScenario.close's own finish() posted this, which then ran between the controller's stop
   * and its destroy, so the activity was destroyed before it was stopped and then once more. Once a controller (a
   * scenario's close, moveToState(DESTROYED)) has destroyed it, nothing is left to do.
   */
  static void finished(Activity a) {
    ActivityController.whenSettled(() -> finishedNow(a));
  }

  private static void finishedNow(Activity a) {
    ActivityController<?> c = controller(a);
    if (c == null || a.isDestroyed()) return;
    // One that finished while stopped (below the top, or with its task in the background) uncovers nothing; one in
    // the foreground does, even if the app had hidden its window itself (setVisible(false)).
    boolean shown = !Host.isStopped(a);
    if (a.isResumed()) c.pause();
    if (!(boolean) ReflectionHelpers.getField(a, "mStopped")) c.stop();
    Host.destroyActivity(c);
    // The new top is resumed, and what a see-through chain from it shows is paused and visible again (stopped ones
    // with their windows shown, Host.arrange); nothing is stopped here.
    if (shown) Host.arrange(controllers(withWindows()), false, true);
  }

  /** The controllers of {@code activities} (bottom to top), top first. */
  private static List<ActivityController<?>> controllers(List<Activity> activities) {
    List<ActivityController<?>> out = new ArrayList<>();
    for (int i = activities.size() - 1; i >= 0; i--) {
      ActivityController<?> c = controller(activities.get(i));
      if (c != null) out.add(c);
    }
    return out;
  }

  /** Receivers still registered when a test ended, which Robolectric's reset dropped (see ShadowSimContextImpl). */
  static final java.util.Set<android.content.BroadcastReceiver> REGISTERED_BEFORE_RESET =
      java.util.Collections.newSetFromMap(new java.util.WeakHashMap<>());

  /** Called by SimTestEnvironment before Robolectric resets the framework between two tests. */
  private static volatile java.lang.ref.WeakReference<Object> composeIdling;
  private static volatile java.lang.reflect.Method composeIdleNow;
  private static volatile java.lang.reflect.Method loopUntilIdle;
  /** The longest one Espresso check waits for Compose here, in real time. */
  private static final long COMPOSE_WAIT_MS = 50;

  /**
   * A Compose test rule was set up in its Robolectric mode (MethodTranslator, at RobolectricIdlingStrategy's
   * constructor): its idling resource, whose isIdleNow moves the rule's frame clock on a frame when something waits for
   * one. On a device the rule registers that resource with Espresso, so every Espresso check waits for Compose to be
   * idle and a Compose animation (an animated scroll to a section) runs to its end while a check polls for its result.
   * In Robolectric mode only the rule's own calls move the clock, and the animation stood still.
   */
  public static void composeIdling(Object resource) {
    composeIdling = new java.lang.ref.WeakReference<>(resource);
    composeRealBase = System.nanoTime();
    composeClockBase = -1;
  }

  /** Compose ui-test 1.12's RobolectricIdlingStrategy(rootRegistry, resource, idlingResourceRegistry). */
  public static void composeIdling(Object resource, Object registry) {
    composeIdling(resource);
  }

  private static volatile java.lang.reflect.Method composeShouldPump;
  private static volatile long composeRealBase;
  private static volatile long composeClockBase = -1;

  /**
   * Whether the Compose rule's clock is already ahead of real time since the rule was made: Espresso on a device polls
   * in real time, so the frames it pumps keep that clock near real time. Pumped back to back on every check, an app
   * that always has a frame waiting got the clock far ahead (an in-class screen's timer then stalled).
   */
  private static boolean composeAhead(Object resource) throws ReflectiveOperationException {
    java.lang.reflect.Field f = resource.getClass().getDeclaredField("clock");
    f.setAccessible(true);
    Object clock = f.get(resource);
    long now = (Long) clock.getClass().getMethod("getCurrentTime").invoke(clock);
    if (composeClockBase < 0) {  // both clocks from the first check: the rule's has not moved before it
      composeClockBase = now;
      composeRealBase = System.nanoTime();
    }
    return now - composeClockBase > (System.nanoTime() - composeRealBase) / 1_000_000L;
  }

  /**
   * Whether this wait is the Compose rule's own (its Robolectric idling strategy runs the main queue through Espresso's
   * UiController): the rule drives its clock there itself, and a second pump from here ran it twice over, which threw an
   * in-class screen's Compose effects off for good (a list that never filled, a timer that stopped). Only an Espresso
   * check of the app's views needs Compose waited for here.
   */
  private static boolean inComposeSync() {
    return StackWalker.getInstance().walk(f -> f.anyMatch(x ->
        x.getClassName().startsWith("androidx.compose.ui.test.RobolectricIdlingStrategy")));
  }

  /** Compose's own test for "the rule's clock has frames to give", without isIdleNow's side effects. */
  private static boolean shouldPump(Object resource) throws ReflectiveOperationException {
    java.lang.reflect.Method m = composeShouldPump;
    if (m == null || m.getDeclaringClass() != resource.getClass()) {
      m = resource.getClass().getDeclaredMethod("_get_isIdleNow_$shouldPumpTime", resource.getClass());
      m.setAccessible(true);
      composeShouldPump = m;
    }
    return (Boolean) m.invoke(null, resource);
  }

  /**
   * UiController.loopMainThreadUntilIdle from Espresso (MethodTranslator): Robolectric's, then, as Espresso on a device
   * waits for the idling resources too, until the Compose rule's resource (composeIdling) is idle. Only while Compose
   * has frames to pump (an animation waiting on its clock), outside the rule's own sync, and with its clock not ahead of
   * real time; paced about a frame of real time apart, as Espresso polls on a device, for at most COMPOSE_WAIT_MS.
   * isIdleNow also applies snapshot changes and runs the rule's test dispatcher: called on every check, back to back,
   * a screen that is never quite idle (a running in-class timer) got its Compose clock run tens of seconds ahead.
   */
  public static void espressoLoopMainThreadUntilIdle(Object controller) throws Throwable {
    java.lang.reflect.Method loop = loopUntilIdle;
    if (loop == null || loop.getDeclaringClass() != controller.getClass()) {
      loop = controller.getClass().getMethod("loopMainThreadUntilIdle");
      loop.setAccessible(true);
      loopUntilIdle = loop;
    }
    try {
      loop.invoke(controller);
      java.lang.ref.WeakReference<Object> ref = composeIdling;
      Object resource = ref == null ? null : ref.get();
      if (resource == null || !testRun() || Looper.myLooper() != Looper.getMainLooper()) return;
      if (!shouldPump(resource) || inComposeSync() || composeAhead(resource)) return;
      java.lang.reflect.Method idleNow = composeIdleNow;
      if (idleNow == null || idleNow.getDeclaringClass() != resource.getClass()) {
        idleNow = resource.getClass().getMethod("isIdleNow");
        idleNow.setAccessible(true);
        composeIdleNow = idleNow;
      }
      long until = System.nanoTime() + COMPOSE_WAIT_MS * 1_000_000L;
      while (!composeAhead(resource) && !(Boolean) idleNow.invoke(resource) && System.nanoTime() < until) {
        long next = System.nanoTime() + 16_000_000L;
        loop.invoke(controller);
        long left = next - System.nanoTime();
        if (left > 0) java.util.concurrent.locks.LockSupport.parkNanos(left);
      }
    } catch (java.lang.reflect.InvocationTargetException e) {
      throw e.getCause();
    }
  }

  private static final boolean FINISH_LEFT_OPEN =
      Boolean.parseBoolean(System.getProperty("apksim.finishLeftOpenActivities", "true"));

  /**
   * A test ended: the activities it left alive (one it started with startActivity and nothing finished, a scenario it
   * did not close) are finished, paused, stopped and destroyed, top first, and their windows (leaked dialogs and
   * popups too) removed, as AndroidJUnitRunner's ActivityFinisherRunListener and ActivityThread do on a device
   * (issue 735). Robolectric's reset only forgets them: never destroyed, their lifecycle scopes, ViewModels and
   * observers lived on into the next test of the same process. The main queue's due tasks then run, so that what the
   * teardown posted is not dropped by the reset. App code that throws here (a lifecycle callback, a posted task) is
   * logged, and the test's outcome stands. {@code -Dapksim.finishLeftOpenActivities=false} leaves them alive.
   */
  static void finishLeftOpen() {
    if (!FINISH_LEFT_OPEN || !canRunMainQueue() || RuntimeEnvironment.getApplication() == null) return;
    try {
      finishLeftOpenNow();
    } catch (Throwable e) {  // app code the teardown ran (a posted task): logged, the test's outcome stands
      System.err.println("[apksim] after finishing the activities the test left open: " + e);
      e.printStackTrace();
    }
  }

  private static void finishLeftOpenNow() {
    List<Activity> left = new ArrayList<>(alive());
    List<Activity> shown = withWindows();  // bottom to top
    left.sort(java.util.Comparator.comparingInt((Activity a) -> shown.indexOf(a)).reversed());
    for (Activity a : left) {
      try {
        ActivityController<?> c = controller(a);
        if (c == null || a.isDestroyed()) continue;
        Bundles.finishing(a);
        ReflectionHelpers.setField(Activity.class, a, "mFinished", true);
        if (a.isResumed()) c.pause();
        if (!(boolean) ReflectionHelpers.getField(a, "mStopped")) c.stop();
        c.destroy();
      } catch (Throwable e) {
        System.err.println("[apksim] finishing " + a.getClass().getName() + ", left open by the test: " + e);
        e.printStackTrace();
      }
    }
    if (left.isEmpty()) return;  // nothing was torn down: the queue stays as the test left it, as before
    android.view.WindowManagerGlobal wm = android.view.WindowManagerGlobal.getInstance();
    List<View> roots = ReflectionHelpers.getField(wm, "mViews");
    for (View root : new ArrayList<>(roots)) {
      try {
        Activity owner = activityOf(root);
        if (owner != null && left.contains(owner)) Host.removeActivityWindow(wm, root);
      } catch (Throwable e) {
        System.err.println("[apksim] removing a window left open by the test: " + e);
      }
    }
    // What the teardown posted (a detached Compose view's recomposer and dispatcher work) runs before Robolectric's
    // reset empties the queue: dropped, it left Compose's process-wide main dispatcher waiting for a message that
    // never came, and later tests' Compose screens stood still. Due tasks only, for at most 500 ms (an endless loop
    // the app left running), and said when that cap is hit.
    org.robolectric.shadows.ShadowLooper main = Shadow.extract(Looper.getMainLooper());
    runDue(main, () -> false, System.nanoTime() + 500_000_000L);
    if (!main.isIdle()) {
      System.err.println("[apksim] the main queue was still busy 500 ms after finishing the activities the test left"
          + " open; the reset drops the rest");
    }
  }

  /**
   * The activities not yet destroyed, as the device's runner finds them: those with a window, and those androidx.test's
   * lifecycle monitor (in the test APK, when it has androidx.test.runner) has in any stage but DESTROYED.
   */
  static java.util.Collection<Activity> alive() {
    java.util.Set<Activity> out = new java.util.LinkedHashSet<>(withWindows());
    try {
      ClassLoader l = ClassLoader.getSystemClassLoader();
      Class<?> registry = Class.forName("androidx.test.runner.lifecycle.ActivityLifecycleMonitorRegistry", true, l);
      Class<?> stage = Class.forName("androidx.test.runner.lifecycle.Stage", true, l);
      Object monitor = registry.getMethod("getInstance").invoke(null);
      java.lang.reflect.Method in = Class.forName("androidx.test.runner.lifecycle.ActivityLifecycleMonitor", true, l)
          .getMethod("getActivitiesInStage", stage);
      for (Object s : stage.getEnumConstants()) {
        if (((Enum<?>) s).name().equals("DESTROYED")) continue;
        for (Object a : (java.util.Collection<?>) in.invoke(monitor, s)) out.add((Activity) a);
      }
    } catch (ClassNotFoundException e) {
      // no androidx.test.runner in this test APK
    } catch (Exception e) {
      System.err.println("[apksim] activities left open by the test: " + e);
    }
    return out;
  }

  /** The process's first ActivityLifecycleMonitor (androidx.test's, in a test APK: kept by its type's name). */
  private static Object lifecycleMonitor;

  /**
   * A device has one ActivityLifecycleMonitor for the whole test process (one MonitoringInstrumentation). Robolectric
   * makes a new instrumentation, with a new monitor, for every test, so what held the first test's monitor (a
   * ViewInteraction kept in a page object or a companion: its RootViewPicker holds it) saw none of the later tests'
   * activities. It went unnoticed while activities left open stayed RESUMED in that old monitor; destroyed after their
   * test (finishLeftOpen), every such check failed with "No activities found" (issue 758). So each later test's
   * instrumentation signals the first one's monitor, which is registered again; what an earlier test's teardown could
   * not destroy is marked destroyed there first, as the reset forgot it. Before the Application is made, so what the
   * app reads from its first line on is this monitor too. With {@code -Dapksim.finishLeftOpenActivities=false} each test keeps a
   * monitor of its own.
   */
  static void oneLifecycleMonitor(Instrumentation instrumentation) {
    if (!FINISH_LEFT_OPEN) return;
    try {
      java.lang.reflect.Field field = null;
      for (Class<?> c = instrumentation.getClass(); c != null && field == null; c = c.getSuperclass()) {
        for (java.lang.reflect.Field f : c.getDeclaredFields()) {
          if (f.getName().equals("lifecycleMonitor")) field = f;
        }
      }
      if (field == null) return;  // not Robolectric's monitoring instrumentation
      field.setAccessible(true);
      Object own = field.get(instrumentation);
      if (lifecycleMonitor == null) lifecycleMonitor = own;
      if (own == null || own == lifecycleMonitor) return;
      ClassLoader l = instrumentation.getClass().getClassLoader();
      Class<?> type = Class.forName("androidx.test.runner.lifecycle.ActivityLifecycleMonitor", true, l);
      Class<?> stage = Class.forName("androidx.test.runner.lifecycle.Stage", true, l);
      field.set(instrumentation, lifecycleMonitor);
      Class.forName("androidx.test.runner.lifecycle.ActivityLifecycleMonitorRegistry", true, l)
          .getMethod("registerInstance", type).invoke(null, lifecycleMonitor);
      destroyStale(type, stage);
    } catch (ReflectiveOperationException | RuntimeException e) {
      System.err.println("[apksim] one activity lifecycle monitor for the run: " + e);
      e.printStackTrace();  // an InvocationTargetException's cause
    }
  }

  /** Marks destroyed what the kept monitor still has in another stage: activities of earlier tests. */
  private static void destroyStale(Class<?> type, Class<?> stage) throws ReflectiveOperationException {
    java.lang.reflect.Method in = type.getMethod("getActivitiesInStage", stage);
    Object destroyed = null;
    for (Object s : stage.getEnumConstants()) if (((Enum<?>) s).name().equals("DESTROYED")) destroyed = s;
    java.lang.reflect.Method signal = lifecycleMonitor.getClass().getMethod("signalLifecycleChange", stage, Activity.class);
    for (Object s : stage.getEnumConstants()) {
      if (s == destroyed) continue;
      for (Object a : new ArrayList<>((java.util.Collection<?>) in.invoke(lifecycleMonitor, s))) {
        signal.invoke(lifecycleMonitor, destroyed, a);
      }
    }
  }

  static void beforeReset() {
    composeIdling = null;
    parkCarryNanos = 0;
    // Until the next test publishes its own (SimRunner.useTestApkContext, after its Application starts), calls fall
    // back to the current instrumentation rather than a context over the previous test's Application.
    testApkContext = null;
    try {
      REGISTERED_BEFORE_RESET.addAll(registeredReceivers());
    } catch (RuntimeException e) {
      // nothing registered, or no instrumentation yet
    }
  }

  /** The receivers registered now. */
  private static List<android.content.BroadcastReceiver> registeredReceivers() {
    Object si = Shadow.extract(ShadowInstrumentation.getInstrumentation());
    List<?> wrappers = ReflectionHelpers.callInstanceMethod(si, "getRegisteredReceivers");
    List<android.content.BroadcastReceiver> out = new ArrayList<>();
    for (Object w : wrappers) out.add(((org.robolectric.shadows.ShadowApplication.Wrapper) w).broadcastReceiver);
    return out;
  }

  /**
   * Each test gets a fresh Application, but app statics live on, so a singleton can unregister a receiver it
   * registered during an earlier test. Robolectric's reset forgot that registration and throws "Receiver not
   * registered"; on a device (one process, one Application) the registration would still be there. WebRTC's
   * NetworkMonitorAutoDetect does this at teardown, from native code, which then aborts the process.
   */
  @Implements(className = "android.app.ContextImpl", isInAndroidSdk = false)
  public static class ShadowSimContextImpl extends org.robolectric.shadows.ShadowContextImpl {
    private static final java.lang.reflect.Field BINDER_CALLING_IDS = binderField("callingIdsByThread");
    private static final java.lang.reflect.Field BINDER_CALLING_UID = binderField("callingUid");
    private static final java.lang.reflect.Field BINDER_CALLING_PID = binderField("callingPid");

    private static java.lang.reflect.Field binderField(String name) {
      try {
        java.lang.reflect.Field f = org.robolectric.shadows.ShadowBinder.class.getDeclaredField(name);
        f.setAccessible(true);
        return f;
      } catch (NoSuchFieldException e) {
        return null;
      }
    }

    private static boolean hasCallingIdentity() {
      try {
        if (BINDER_CALLING_IDS != null) {
          java.util.Map<?, ?> byThread = (java.util.Map<?, ?>) BINDER_CALLING_IDS.get(null);
          if (byThread != null && byThread.get(Thread.currentThread()) != null) return true;
        }
        if (BINDER_CALLING_UID != null && BINDER_CALLING_UID.get(null) != null) return true;
        if (BINDER_CALLING_PID != null && BINDER_CALLING_PID.get(null) != null) return true;
      } catch (IllegalAccessException ignored) {
        // Fall back to default behaviour.
      }
      return false;
    }

    private int ownUid() {
      android.content.pm.ApplicationInfo ai = self.getApplicationInfo();
      return ai != null ? ai.uid : android.os.Process.myUid();
    }

    @Implementation
    protected int checkSelfPermission(String permission) {
      if (permission == null) throw new IllegalArgumentException("permission is null");
      if (DesktopIpc.active) {
        return self.checkPermission(permission, android.os.Process.myPid(), ownUid());
      }
      return org.robolectric.util.reflector.Reflector.reflector(ContextImplReflector.class, self)
          .checkSelfPermission(permission);
    }

    @Implementation
    @Override
    protected int checkCallingPermission(String permission) {
      if (permission == null) throw new IllegalArgumentException("permission is null");
      boolean explicit = hasCallingIdentity();
      if (!DesktopIpc.active && !explicit) return super.checkCallingPermission(permission);
      if (!explicit) return android.content.pm.PackageManager.PERMISSION_DENIED;
      int pid = android.os.Binder.getCallingPid();
      int uid = android.os.Binder.getCallingUid();
      if (pid == android.os.Process.myPid() && uid == ownUid()) {
        return android.content.pm.PackageManager.PERMISSION_DENIED;
      }
      return self.checkPermission(permission, pid, uid);
    }

    @Implementation
    @Override
    protected int checkCallingOrSelfPermission(String permission) {
      if (permission == null) throw new IllegalArgumentException("permission is null");
      boolean explicit = hasCallingIdentity();
      if (!DesktopIpc.active && !explicit) return super.checkCallingOrSelfPermission(permission);
      int pid = explicit ? android.os.Binder.getCallingPid() : android.os.Process.myPid();
      int uid = explicit ? android.os.Binder.getCallingUid() : ownUid();
      return self.checkPermission(permission, pid, uid);
    }

    /** A device's .../Android/data/PKG/files[/type]; Robolectric leaves out "files" and puts a type elsewhere. */
    @Implementation
    @Override
    protected java.io.File getExternalFilesDir(String type) {
      java.io.File files = ShadowSimEnvironment.appDir(self.getPackageName(), "files");
      java.io.File dir = type == null ? files : new java.io.File(files, type);
      dir.mkdirs();
      return dir;
    }

    /** Recorded as Robolectric does; a running instance then runs it (BackgroundWork), a test run does not. */
    @Implementation
    @Override
    protected android.content.ComponentName startService(Intent service) {
      if (DesktopIpc.active) return DesktopServices.startService(self, service);
      android.content.ComponentName c = super.startService(service);
      if (AppProcesses.on && AppProcesses.startService(service)) return c;
      if (!testRun()) BackgroundWork.startService(service);
      return c;
    }

    @Implementation
    @Override
    protected android.content.ComponentName startServiceAsUser(Intent service, android.os.UserHandle user) {
      if (DesktopIpc.active) return DesktopServices.startService(self, service);
      return super.startServiceAsUser(service, user);
    }

    @Implementation
    @Override
    protected boolean stopService(Intent service) {
      if (DesktopIpc.active) return DesktopServices.stopService(self, service);
      boolean recorded = super.stopService(service);
      Boolean elsewhere = AppProcesses.on ? AppProcesses.stopService(service) : null;
      if (elsewhere != null) return elsewhere;
      return testRun() ? recorded : BackgroundWork.stopService(service);
    }

    @Implementation
    @Override
    protected boolean bindService(Intent intent, android.content.ServiceConnection connection, int flags) {
      if (DesktopServices.handles(intent)) return DesktopServices.bindService(self, intent, connection, flags, null);
      return super.bindService(intent, connection, flags);
    }

    @Implementation
    @Override
    protected boolean bindService(Intent intent, int flags, java.util.concurrent.Executor executor,
        android.content.ServiceConnection connection) {
      if (DesktopServices.handles(intent)) return DesktopServices.bindService(self, intent, connection, flags, executor);
      return super.bindService(intent, flags, executor, connection);
    }

    @Implementation
    @Override
    protected boolean bindServiceAsUser(Intent intent, android.content.ServiceConnection connection, int flags,
        android.os.UserHandle user) {
      if (DesktopServices.handles(intent)) return DesktopServices.bindService(self, intent, connection, flags, null);
      return super.bindServiceAsUser(intent, connection, flags, user);
    }

    @Implementation
    @Override
    protected void unbindService(android.content.ServiceConnection connection) {
      if (DesktopIpc.active && DesktopServices.unbindService(connection)) return;
      super.unbindService(connection);
    }

    // Android 14's forms, with the flags in a BindServiceFlags. Robolectric has only those with an int, so these ran
    // the framework's code, which asks the activity manager: false, and the service was never made.
    @Implementation(minSdk = 34)  // UPSIDE_DOWN_CAKE
    protected boolean bindService(Intent intent, android.content.ServiceConnection connection, Context.BindServiceFlags flags) {
      return bindService(intent, connection, (int) flags.getValue());
    }

    @Implementation(minSdk = 34)
    protected boolean bindService(Intent intent, Context.BindServiceFlags flags, java.util.concurrent.Executor executor,
        android.content.ServiceConnection connection) {
      return bindService(intent, (int) flags.getValue(), executor, connection);
    }

    @Implementation(minSdk = 34)
    protected boolean bindServiceAsUser(Intent intent, android.content.ServiceConnection connection, Context.BindServiceFlags flags,
        android.os.UserHandle user) {
      return bindServiceAsUser(intent, connection, (int) flags.getValue(), user);
    }

    @org.robolectric.annotation.RealObject private Context self;

    /** As an activity's ({@link ShadowSimActivity#startActivities}). */
    @Implementation
    protected void startActivities(Intent[] intents, Bundle options) {
      AppTasks.several(() -> org.robolectric.util.reflector.Reflector.reflector(ContextImplReflector.class, self).startActivities(intents, options));
    }

    /** As an activity's: a widget its app hosts from another context starts what its rows open this way. */
    @Implementation
    protected void startIntentSender(android.content.IntentSender sender, Intent fillIn, int flagsMask, int flagsValues, int extraFlags, Bundle options)
        throws android.content.IntentSender.SendIntentException {
      if (fillIn == null || !(sender instanceof org.robolectric.fakes.RoboIntentSender robo)) {
        sender.sendIntent(self, 0, fillIn, null, null);
        return;
      }
      try {
        sendFilledIn(self, robo, fillIn, -1, options);
      } catch (RuntimeException e) {
        if (e.getCause() instanceof android.app.PendingIntent.CanceledException c) throw new android.content.IntentSender.SendIntentException(c);
        throw e;
      }
    }

    /** The package's loader, as on a device: for the app's own, a PathClassLoader (AppLoader). */
    @Implementation
    @Override
    protected ClassLoader getClassLoader() {
      android.app.LoadedApk apk = org.robolectric.util.reflector.Reflector.reflector(ContextImplReflector.class, self).getPackageInfo();
      return apk == null ? super.getClassLoader() : apk.getClassLoader();
    }

    // Under `apksim os`, a broadcast also goes to the other apps (RemoteBroadcasts), after this app's own receivers
    // have it queued. In shared-JVM desktop mode, DesktopBroadcasts handles all delivery directly to bypass
    // Robolectric's process-wide receiver matcher.
    @Implementation
    @Override
    protected void sendBroadcast(Intent intent) {
      if (DesktopIpc.active) {
        DesktopBroadcasts.send(self, intent, null);
        return;
      }
      super.sendBroadcast(intent);
      RemoteBroadcasts.sent(self, intent, null);
    }

    @Implementation
    @Override
    protected void sendBroadcast(Intent intent, String receiverPermission) {
      if (DesktopIpc.active) {
        DesktopBroadcasts.send(self, intent, receiverPermission);
        return;
      }
      super.sendBroadcast(intent, receiverPermission);
      RemoteBroadcasts.sent(self, intent, receiverPermission);
    }

    @Implementation(minSdk = 33)  // TIRAMISU (not a constant in the instrumented jar)
    @Override
    protected void sendBroadcast(Intent intent, String receiverPermission, Bundle options) {
      if (DesktopIpc.active) {
        DesktopBroadcasts.send(self, intent, receiverPermission);
        return;
      }
      super.sendBroadcast(intent, receiverPermission, options);
      RemoteBroadcasts.sent(self, intent, receiverPermission);
    }

    @Implementation
    @Override
    protected void sendBroadcastAsUser(Intent intent, android.os.UserHandle user) {
      if (DesktopIpc.active) {
        DesktopBroadcasts.send(self, intent, null);
        return;
      }
      super.sendBroadcastAsUser(intent, user);
      RemoteBroadcasts.sent(self, intent, null);
    }

    @Implementation
    @Override
    protected void sendBroadcastAsUser(Intent intent, android.os.UserHandle user, String receiverPermission) {
      if (DesktopIpc.active) {
        DesktopBroadcasts.send(self, intent, receiverPermission);
        return;
      }
      super.sendBroadcastAsUser(intent, user, receiverPermission);
      RemoteBroadcasts.sent(self, intent, receiverPermission);
    }

    @Implementation
    @Override
    protected void sendBroadcastAsUser(Intent intent, android.os.UserHandle user, String receiverPermission, Bundle options) {
      if (DesktopIpc.active) {
        DesktopBroadcasts.send(self, intent, receiverPermission);
        return;
      }
      super.sendBroadcastAsUser(intent, user, receiverPermission, options);
      RemoteBroadcasts.sent(self, intent, receiverPermission);
    }

    @Implementation
    @Override
    protected void sendOrderedBroadcast(Intent intent, String receiverPermission) {
      if (DesktopIpc.active) {
        DesktopBroadcasts.sendOrdered(self, intent, receiverPermission, null, null, 0, null, null);
        return;
      }
      super.sendOrderedBroadcast(intent, receiverPermission);
      RemoteBroadcasts.sent(self, intent, receiverPermission);
    }

    @Implementation
    @Override
    protected void sendOrderedBroadcast(Intent intent, String receiverPermission, android.content.BroadcastReceiver resultReceiver,
        android.os.Handler scheduler, int initialCode, String initialData, Bundle initialExtras) {
      if (DesktopIpc.active) {
        DesktopBroadcasts.sendOrdered(self, intent, receiverPermission, resultReceiver, scheduler, initialCode, initialData, initialExtras);
        return;
      }
      super.sendOrderedBroadcast(intent, receiverPermission, resultReceiver, scheduler, initialCode, initialData, initialExtras);
      RemoteBroadcasts.sent(self, intent, receiverPermission);
    }

    @Implementation
    @Override
    protected void sendOrderedBroadcastAsUser(Intent intent, android.os.UserHandle user, String receiverPermission,
        android.content.BroadcastReceiver resultReceiver, android.os.Handler scheduler, int initialCode,
        String initialData, Bundle initialExtras) {
      if (DesktopIpc.active) {
        DesktopBroadcasts.sendOrdered(self, intent, receiverPermission, resultReceiver, scheduler, initialCode, initialData, initialExtras);
        return;
      }
      super.sendOrderedBroadcastAsUser(intent, user, receiverPermission, resultReceiver, scheduler, initialCode, initialData, initialExtras);
      RemoteBroadcasts.sent(self, intent, receiverPermission);
    }

    // URI grants to another app (DesktopProviders in shared-JVM desktop mode, RemoteProviders under `apksim os`).
    @Implementation
    protected void grantUriPermission(String toPackage, android.net.Uri uri, int modeFlags) {
      if (DesktopIpc.active) {
        DesktopProviders.grantUriPermission(self, toPackage, uri, modeFlags);
        return;
      }
      RemoteProviders.grant(self, toPackage, uri, modeFlags);
    }

    @Implementation
    protected void revokeUriPermission(android.net.Uri uri, int modeFlags) {
      if (DesktopIpc.active) {
        DesktopProviders.revokeUriPermission(self, uri, modeFlags);
        return;
      }
      RemoteProviders.revoke(self, null, uri, modeFlags);
    }

    @Implementation
    protected void revokeUriPermission(String targetPackage, android.net.Uri uri, int modeFlags) {
      if (DesktopIpc.active) {
        DesktopProviders.revokeUriPermission(self, uri, modeFlags);
        return;
      }
      RemoteProviders.revoke(self, targetPackage, uri, modeFlags);
    }

    // At most 1000 receivers a process (SystemLimits): the next registration throws, as the activity manager does.
    @Implementation
    @Override
    protected Intent registerReceiver(android.content.BroadcastReceiver r, android.content.IntentFilter f) {
      return counted(r, () -> super.registerReceiver(r, f));
    }

    @Implementation
    @Override
    protected Intent registerReceiver(android.content.BroadcastReceiver r, android.content.IntentFilter f, int flags) {
      return counted(r, () -> super.registerReceiver(r, f, flags));
    }

    @Implementation
    @Override
    protected Intent registerReceiver(android.content.BroadcastReceiver r, android.content.IntentFilter f, String permission,
        android.os.Handler scheduler) {
      return counted(r, () -> super.registerReceiver(r, f, permission, scheduler));
    }

    @Implementation
    @Override
    protected Intent registerReceiver(android.content.BroadcastReceiver r, android.content.IntentFilter f, String permission,
        android.os.Handler scheduler, int flags) {
      return counted(r, () -> super.registerReceiver(r, f, permission, scheduler, flags));
    }

    @Implementation
    @Override
    protected Intent registerReceiverAsUser(android.content.BroadcastReceiver r, android.os.UserHandle user,
        android.content.IntentFilter f, String permission, android.os.Handler scheduler) {
      return counted(r, () -> super.registerReceiverAsUser(r, user, f, permission, scheduler));
    }

    private Intent counted(android.content.BroadcastReceiver receiver, java.util.function.Supplier<Intent> register) {
      Context owner = org.robolectric.shadows.ShadowContextWrapper.registering();
      if (owner == null) {
        // Called on a ContextImpl: the base every activity and service shares tells nothing of whose it is.
        android.app.Application app = org.robolectric.RuntimeEnvironment.getApplication();
        if (app == null || self == app.getBaseContext()) return register.get();
        owner = self;
      }
      SystemLimits.check(SystemLimits.Kind.RECEIVERS, receiver, TestActivities::registeredReceivers, count -> new IllegalStateException(
          "Too many receivers, total of " + count + ", registered for pid: " + android.os.Process.myPid()
              + ", callerPackage: " + self.getPackageName()));
      Intent sticky = register.get();
      SystemLimits.add(SystemLimits.Kind.RECEIVERS, receiver, owner);
      return sticky;
    }

    @Implementation
    @Override
    protected void unregisterReceiver(android.content.BroadcastReceiver receiver) {
      SystemLimits.remove(SystemLimits.Kind.RECEIVERS, receiver);
      try {
        super.unregisterReceiver(receiver);
      } catch (IllegalArgumentException e) {
        if (!REGISTERED_BEFORE_RESET.remove(receiver)) throw e;
      }
    }

    @org.robolectric.util.reflector.ForType(className = "android.app.ContextImpl")
    interface ContextImplReflector {
      @org.robolectric.util.reflector.Accessor("mPackageInfo")
      android.app.LoadedApk getPackageInfo();

      @org.robolectric.util.reflector.Direct
      int checkSelfPermission(String permission);

      @org.robolectric.util.reflector.Direct
      void startActivities(Intent[] intents, Bundle options);
    }
  }

  /**
   * A device's Activity is a UI context: ContextWrapper.isUiContext()/isConfigurationContext() ask the base, an
   * activity-type ContextImpl, so Views made with the activity (or a ContextThemeWrapper or DecorContext over it)
   * never trip StrictMode's incorrect-context check. Robolectric hands an activity the application's ContextImpl as
   * its base, so every View did (issue 341; a penaltyDeath policy would end the app). The check is made for a context
   * whose wrapper chain holds an Activity or a DecorContext; the Application and anything else stay non-UI, as on a
   * device. (Shadowing ContextWrapper.isUiContext itself cannot work: a shadow of a superclass must be the base of
   * every subclass's shadow, and ShadowActivity's is Robolectric's.)
   */
  @Implements(value = android.os.StrictMode.class, isInAndroidSdk = false)
  public static class ShadowSimStrictMode {
    @Implementation
    protected static void assertConfigurationContext(Context context, String methodName) {
      if (android.os.StrictMode.vmIncorrectContextUseEnabled() && !activityBacked(context)) {
        org.robolectric.shadow.api.Shadow.directlyOn(android.os.StrictMode.class, "assertConfigurationContext",
            org.robolectric.util.ReflectionHelpers.ClassParameter.from(Context.class, context),
            org.robolectric.util.ReflectionHelpers.ClassParameter.from(String.class, methodName));
      }
    }

    @Implementation
    protected static void assertUiContext(Context context, String methodName) {
      if (android.os.StrictMode.vmIncorrectContextUseEnabled() && !activityBacked(context)) {
        org.robolectric.shadow.api.Shadow.directlyOn(android.os.StrictMode.class, "assertUiContext",
            org.robolectric.util.ReflectionHelpers.ClassParameter.from(Context.class, context),
            org.robolectric.util.ReflectionHelpers.ClassParameter.from(String.class, methodName));
      }
    }

    private static boolean activityBacked(Context c) {
      for (int i = 0; i < 32 && c instanceof android.content.ContextWrapper; i++) {
        if (c instanceof Activity || c.getClass().getName().endsWith(".DecorContext")) return true;
        c = ((android.content.ContextWrapper) c).getBaseContext();
      }
      return false;
    }
  }

  @Implements(ActivityClient.class)
  public static class ShadowSimActivityClient {
    @Implementation
    protected void onBackPressed(IBinder token, IRequestFinishCallback callback) {
      Activity target = null;
      for (Activity a : withWindows()) if (a.getActivityToken() == token) target = a;
      if (target == null) return;
      // Not a test run: the same as ShadowSimActivity.onBackPressed there (a launcher's root goes to the back, else
      // finish). Platform back reaches here through Activity.onBackInvoked, so this must not call onBackPressed again.
      if (!testRun()) {
        if (!Host.moveRootToBack(target)) target.finish();
        return;
      }
      Intent in = target.getIntent();
      boolean fromLauncher = in != null && Intent.ACTION_MAIN.equals(in.getAction()) && in.hasCategory(Intent.CATEGORY_LAUNCHER);
      Activity a = target;
      if (fromLauncher) {
        post(() -> ActivityController.whenSettled(() -> {
          ActivityController<?> c = controller(a);
          if (c == null || a.isFinishing() || a.isDestroyed()) return;
          a.moveTaskToBack(true);
          Host.arrange(controllers(withWindows()), true);  // the task's activities stopped, their windows hidden
        }));
      } else {
        try {
          callback.requestFinish();
        } catch (android.os.RemoteException e) {
          throw new IllegalStateException(e);
        }
      }
    }
  }

  @Implements(Instrumentation.class)
  public static class ShadowSimInstrumentation extends ShadowInstrumentation {
    @org.robolectric.annotation.RealObject private Instrumentation self;

    /**
     * The display's touch mode, as the window manager sets it for Instrumentation.setInTouchMode (and resetInTouchMode,
     * ActivityTestRule's initialTouchMode): the windows already open switch too, as on an API 36 device. Robolectric's
     * only set the answer for windows added later.
     */
    @Implementation
    protected void setInTouchMode(boolean inTouch) {
      if (!TouchMode.on()) {
        super.setInTouchMode(inTouch);
      } else if (Looper.myLooper() == Looper.getMainLooper()) {
        TouchMode.set(inTouch);
      } else {
        post(() -> TouchMode.set(inTouch));  // the window manager tells the windows later, on their thread
      }
    }

    /**
     * Instrumentation.sendKeySync, and through it sendKeyDownUpSync, sendCharacterSync and sendStringSync: the key
     * goes to the focused window and the call returns once the app has handled it, as a device's input manager injects
     * it (INJECT_INPUT_EVENT_MODE_WAIT_FOR_FINISH). A device runs the test body on the instrumentation thread; here it
     * is on the main thread, where the framework's validateNotAppThread threw ("This method can not be called from the
     * main application thread"), and Robolectric's input manager drops what reaches it from any other thread. The
     * event is the framework's own copy (its source, times and FLAG_FROM_SYSTEM), and it switches touch mode as a
     * device's input stages do ({@link ShadowSimUiAutomation#deliver}). From the main thread's own work (runOnMainSync,
     * an app callback) it still throws, as on a device.
     */
    @Implementation
    protected void sendKeySync(android.view.KeyEvent event) {
      if (!injectsHere()) {
        org.robolectric.util.reflector.Reflector.reflector(InstrumentationReflector.class, self).sendKeySync(event);
        return;
      }
      long eventTime = event.getEventTime() == 0 ? android.os.SystemClock.uptimeMillis() : event.getEventTime();
      long downTime = event.getDownTime() == 0 ? eventTime : event.getDownTime();
      int source = event.getSource() == android.view.InputDevice.SOURCE_UNKNOWN
          ? android.view.InputDevice.SOURCE_KEYBOARD : event.getSource();
      android.view.KeyEvent e = new android.view.KeyEvent(event);
      e.setTime(downTime, eventTime);
      e.setSource(source);
      e.setFlags(event.getFlags() | android.view.KeyEvent.FLAG_FROM_SYSTEM);
      inject(e);
    }

    /** As {@link #sendKeySync}, for a touch at screen coordinates: to the window under it; a down enters touch mode. */
    @Implementation
    protected void sendPointerSync(android.view.MotionEvent event) {
      if (!injectsHere()) {
        org.robolectric.util.reflector.Reflector.reflector(InstrumentationReflector.class, self).sendPointerSync(event);
        return;
      }
      if ((event.getSource() & android.view.InputDevice.SOURCE_CLASS_POINTER) == 0) {
        event.setSource(android.view.InputDevice.SOURCE_TOUCHSCREEN);  // the framework sets the caller's event so too
      }
      inject(event);
    }

    /** As {@link #sendKeySync}, for a trackball move: to the focused window's views (View.onTrackballEvent). */
    @Implementation
    protected void sendTrackballEventSync(android.view.MotionEvent event) {
      if (!injectsHere()) {
        org.robolectric.util.reflector.Reflector.reflector(InstrumentationReflector.class, self)
            .sendTrackballEventSync(event);
        return;
      }
      if (!event.isFromSource(android.view.InputDevice.SOURCE_CLASS_TRACKBALL)) {
        event.setSource(android.view.InputDevice.SOURCE_TRACKBALL);
      }
      inject(event);
    }

    /**
     * Off the main thread (a test's own thread; a live instrumentation's, in a running instance) or on it as the test
     * body's stand-in for the instrumentation thread. Elsewhere on the main thread the framework's check throws.
     */
    private static boolean injectsHere() {
      return Looper.myLooper() != Looper.getMainLooper() || TestActivities.onInstrumentationThread();
    }

    private void inject(android.view.InputEvent event) {
      ShadowSimUiAutomation.deliver(event, true, self);
      if (Looper.myLooper() == Looper.getMainLooper()) TestActivities.runInputWork();
    }

    /**
     * RoboMonitoringInstrumentation.onCreate registers its monitor and then calls this, before the test's Application is
     * made: from here on the process's monitor takes its place ({@link #oneLifecycleMonitor}).
     */
    @Implementation
    protected void onCreate(Bundle arguments) {
      if (self.getClass().getName().equals("org.robolectric.android.internal.RoboMonitoringInstrumentation")) {
        // The device's configuration, about to be given to the new process: a device says 0 (no bold text), Robolectric's
        // qualifiers leave FONT_WEIGHT_ADJUSTMENT_UNDEFINED (Integer.MAX_VALUE). Later ones leave it, so it stays 0.
        org.robolectric.android.Bootstrap.getConfiguration().fontWeightAdjustment = 0;
        if (testRun()) {
          oneLifecycleMonitor(self);
          // Robolectric initialized this test's instrumentation without the watcher that am instrument supplies.
          if (TestRunnerSetup.reporter != null) {
            ReflectionHelpers.setField(Instrumentation.class, self, "mWatcher", TestRunnerSetup.watcher());
          }
        }
      }
      org.robolectric.util.reflector.Reflector.reflector(InstrumentationReflector.class, self).onCreate(arguments);
    }

    /**
     * An activity resumed shows its window, as ActivityThread.handleResumeActivity does (updateVisibility), whoever
     * resumes it: here also ActivityScenario.moveToState, which restarts an activity whose window apksim hid when it
     * stopped (back on a launcher root, a rotation while stopped). The visible top then has the focus.
     */
    @Implementation
    protected void callActivityOnResume(Activity activity) {
      org.robolectric.util.reflector.Reflector.reflector(InstrumentationReflector.class, self).callActivityOnResume(activity);
      Restarts.resumed();  // a start that has landed is not pending: an exit after it is not a restart (issue 658)
      if (!testRun() || activity.getWindow() == null) return;
      View decor = activity.getWindow().peekDecorView();
      if (decor == null || decor.getVisibility() == View.VISIBLE) return;
      Host.setWindowVisible(activity, true);  // unless the app hid it (setVisible(false))
      if (decor.getVisibility() == View.VISIBLE) ShadowSimWindowManagerImpl.focusTop();
    }

    /**
     * Only a resumed activity is paused, as ActivityThread's performPauseActivityIfNeeded does (it returns when the
     * record is already paused). Robolectric's configuration change (a rotation, setQualifiers) calls onPause on the
     * activity whatever its state, so a stopped one was paused twice: every ActivityLifecycleCallbacks heard a second
     * onActivityPaused, and AndroidX ProcessLifecycleOwner's resumed count went to -1 for the rest of the process,
     * after which it never moved the process to CREATED again (traced: ActivityController's configurationChange,
     * callActivityOnPause on a stopped MainActivity; docs/conformance.md). {@code -Dapksim.pauseOnlyResumed=false}
     * restores it.
     */
    @Implementation
    protected void callActivityOnPause(Activity activity) {
      if (PAUSE_ONLY_RESUMED && !(Boolean) ReflectionHelpers.getField(activity, "mResumed")) return;
      // A test movie or the --window viewer takes the frame the window's last draw still owes it before the activity
      // goes on to stop and be destroyed, which drop its views' display lists (TestRecorder.windowGoing).
      if (testRun()) TestRecorder.windowGoing();
      org.robolectric.util.reflector.Reflector.reflector(InstrumentationReflector.class, self).callActivityOnPause(activity);
    }

    private static final boolean PAUSE_ONLY_RESUMED =
        Boolean.parseBoolean(System.getProperty("apksim.pauseOnlyResumed", "true"));

    @org.robolectric.util.reflector.ForType(Instrumentation.class)
    interface InstrumentationReflector {
      @org.robolectric.util.reflector.Direct
      void onCreate(Bundle arguments);

      @org.robolectric.util.reflector.Direct
      void sendKeySync(android.view.KeyEvent event);

      @org.robolectric.util.reflector.Direct
      void sendPointerSync(android.view.MotionEvent event);

      @org.robolectric.util.reflector.Direct
      void sendTrackballEventSync(android.view.MotionEvent event);

      @org.robolectric.util.reflector.Direct
      void callActivityOnResume(Activity activity);

      @org.robolectric.util.reflector.Direct
      void callActivityOnPause(Activity activity);

      @org.robolectric.util.reflector.Direct
      void waitForIdleSync();

      @org.robolectric.util.reflector.Direct
      void waitForIdle(Runnable recipient);
    }

    private static boolean jniConstantsAttempted;

    /**
     * The framework's natives cache java.io/java.nio classes (JniConstants) on first use, in a pthread_once. Run from
     * a worker, the lookup has failed and the process aborted: a coroutine worker in a test run (ImageDecoder.nCreateFd
     * under Coil, "Class not found: java/nio/ShortBuffer"), and a running instance under `apksim serve` as its first
     * frame was sent ("java/nio/LongBuffer", issue 945; rare, why the lookup fails is not known). So every run does it
     * here, once a process, on the main thread: in a standby before any launch, else before providers and
     * Application.onCreate. The classes are loaded first, in case loading them is what fails.
     */
    private static void initJniConstants() {
      if (jniConstantsAttempted) return;
      jniConstantsAttempted = true;
      try {
        for (String c : new String[] {"Buffer", "ByteBuffer", "CharBuffer", "DoubleBuffer", "FloatBuffer", "IntBuffer",
            "LongBuffer", "ShortBuffer"}) {
          Class.forName("java.nio." + c, true, android.graphics.BitmapFactory.class.getClassLoader());
        }
        java.io.File f = java.io.File.createTempFile("jniconstants", ".bin");
        try (java.io.FileInputStream in = new java.io.FileInputStream(f)) {
          android.graphics.BitmapFactory.decodeFileDescriptor(in.getFD());  // empty file: null, after the cache is filled
        } finally {
          f.delete();
        }
      } catch (java.io.IOException | ReflectiveOperationException | RuntimeException | LinkageError e) {
        // Only a precaution: a launch goes on without it.
        System.err.println("[apksim] JniConstants warm-up failed: " + e);
      }
    }

    /**
     * Who the device is (DeviceIdentity: serial, features, --build) and what a device has before the app starts
     * (InstallState), in running instances and test runs alike.
     */
    private static void prepare(android.app.Application app) {
      initJniConstants();
      // A running instance takes its data slot first (not a standby's warm-up, which has no APK yet), and with
      // APKSIM_LOGCAT the app's log reaches stderr from onCreate on, not from Host.run (after it).
      if (testRun()) AppCallbacks.adopt(app);  // the process's Application callbacks, before its providers and onCreate
      boolean instance = !testRun() && System.getProperty("apksim.package") != null;
      if (instance) {
        if (Boolean.getBoolean("apksim.logcat")) AdbLog.showOn(System.err);
        try {
          Host.usePersistentDataDir(app);
        } catch (Exception e) {
          throw new IllegalStateException("app data slot", e);
        }
      }
      // A standby's warm-up has no APK and Robolectric resets everything right after: skip device/broadcast setup there.
      if (testRun() || instance) {
        DeviceIdentity.beforeApplicationOnCreate(app);
        DeviceControls.applyAnimScaleOption(app);  // --anim-scale, so the app's startup code sees it too
        // Battery, Wi-Fi and network stickies: before the providers InstallState creates, which may read them (its
        // HostNetworks install brings the network ones up to date, before the providers).
        SystemBroadcasts.beforeApplicationOnCreate(app);
      }
      // Not for the runner probe's plain Application (RunnerApplication): providers' startup work would keep it. Nor for
      // a standby's warm-up, which has no APK.
      if (testRun() ? !RunnerApplication.probing : instance) {
        Timing.detail("device-identity");
        if (Main.HAS_PLUGINS) ServicePlugins.install(app);
        if (Boolean.getBoolean("apksim.experimental.gmsLocation")) {
          SimRunner.installExperimentalPilot("dev.apksim.FusedLocationPilot", app);
        }
        if (Boolean.getBoolean("apksim.experimental.gmsWearable")) {
          SimRunner.installExperimentalPilot("dev.apksim.WearablePilot", app);
        }
        try {
          if (NativeUptime.enabled()) NativeUptime.catchUp(0);
          InstallState.beforeApplicationOnCreate(app);
        } catch (Throwable crash) {
          // A content provider that failed with -Dapksim.providerFailures=fail (running instances log and go on by
          // default): a crash of the app's start, as on a device (Crashes). Returns only with -Dapksim.crashes=log.
          if (Crashes.installed()) Crashes.mainThreadDied(crash);
          throw crash;
        }
        Timing.detail("install-state");
      }
    }

    /** The above, then the app's onCreate: in a test run through the suite's runner, whose super call comes back here. */
    @Implementation
    protected void callApplicationOnCreate(android.app.Application app) {
      if (!SuiteRunner.standsIn(self)) {
        prepare(app);
        if (SuiteRunner.startApplication(self, app)) return;
      }
      try {
        java.lang.reflect.Method m = Instrumentation.class.getDeclaredMethod(
            "$$robo$$android_app_Instrumentation$callApplicationOnCreate", android.app.Application.class);
        m.setAccessible(true);
        // Deadlines posted here must start after the time spent preparing the process.
        if (NativeUptime.enabled()) NativeUptime.catchUp(0);
        m.invoke(self, app);
      } catch (java.lang.reflect.InvocationTargetException e) {
        // A running instance's Application.onCreate threw: on a device the main thread dies with it (Crashes). Returns
        // only with -Dapksim.crashes=log; the launch then fails as before.
        if (Crashes.installed()) Crashes.mainThreadDied(e.getCause());
        if (e.getCause() instanceof RuntimeException r) throw r;
        if (e.getCause() instanceof Error r) throw r;
        throw new IllegalStateException(e.getCause());
      } catch (ReflectiveOperationException e) {
        throw new IllegalStateException(e);
      }
    }

    /*
     * On a device bindService returns false, and never calls back, when no installed service matches the intent.
     * Robolectric returns true and calls onServiceConnected(null, null), which a Kotlin connection (non-null
     * parameters) throws on: one app's bind to a service in a companion app that isn't installed failed every test,
     * and ended a running instance of it on its first idle. Other apps do not exist here, so a bind that BoundServices
     * does not take (not one of the app's own services) and that no installed service resolves is a bind to nothing,
     * in test runs and running instances alike; what a test set up through ShadowApplication stays Robolectric's.
     */
    private boolean resolves(Intent intent, android.content.ServiceConnection connection) {
      Context app = org.robolectric.RuntimeEnvironment.getApplication();
      if (app.getPackageManager().resolveService(intent, 0) != null) return true;
      System.err.println("[apksim] bindService: no installed service matches " + intent + "; false, as on a device");
      refused.add(connection);
      return false;
    }

    /*
     * Connections a bind to nothing refused. A device registers the connection's dispatcher before it asks for the
     * service and keeps it when the answer is no, so unbinding one is allowed and calls nothing back; Robolectric's
     * unbindService would call onServiceDisconnected(null), which a Kotlin connection throws on as well. Weak: an app
     * need not unbind a refused connection.
     */
    private final java.util.Set<android.content.ServiceConnection> refused =
        java.util.Collections.synchronizedSet(java.util.Collections.newSetFromMap(new java.util.WeakHashMap<>()));

    /** An instrumentation started over adb (LiveInstrumentation) reports to that `am instrument`, not a watcher. */
    @Implementation
    protected void sendStatus(int resultCode, Bundle results) {
      LiveInstrumentation live = LiveInstrumentation.of(self);
      if (live != null) live.status(resultCode, results);
      else original("sendStatus", resultCode, results);
    }

    @Implementation
    protected void finish(int resultCode, Bundle results) {
      LiveInstrumentation live = LiveInstrumentation.of(self);
      if (live != null) live.finished(resultCode, results);
      else original("finish", resultCode, results);
    }

    /**
     * An instrumentation started over adb (LiveInstrumentation) runs in its own process on a device, with an empty
     * main looper of its own; here it shares the app's main looper, where a continuous animation (such as an
     * indeterminate ProgressBar: issue 1272) keeps a traversal sync barrier at the head of the queue so IdleHandlers
     * never fire. Running a posted Runnable on the main thread waits for what was posted before it, as onCreate's
     * posts, and not for the app's frame loop to go quiet. Nor for what those posts post themselves, as a device does.
     */
    @Implementation
    protected void waitForIdleSync() {
      if (LiveInstrumentation.of(self) != null) {
        self.runOnMainSync(() -> {});
      } else {
        org.robolectric.util.reflector.Reflector.reflector(InstrumentationReflector.class, self).waitForIdleSync();
      }
    }

    /** As {@link #waitForIdleSync}, for the asynchronous form. */
    @Implementation
    protected void waitForIdle(Runnable recipient) {
      if (LiveInstrumentation.of(self) != null) {
        if (recipient != null) new android.os.Handler(Looper.getMainLooper()).post(recipient);
      } else {
        org.robolectric.util.reflector.Reflector.reflector(InstrumentationReflector.class, self).waitForIdle(recipient);
      }
    }

    /**
     * While RunnerApplication probes the test APK's runner: records the class its newApplication asks for and stops
     * there, so no Application is made. Otherwise Instrumentation's own.
     */
    @Implementation
    protected android.app.Application newApplication(ClassLoader cl, String className, Context context)
        throws InstantiationException, IllegalAccessException, ClassNotFoundException {
      if (RunnerApplication.recording) throw new RunnerApplication.Recorded(className);
      return (android.app.Application) originalNewApplication(self, new Class<?>[] {ClassLoader.class, String.class, Context.class},
          cl, className, context);
    }

    /** The static form a runner may call with a class instead of a name; recorded the same way. */
    @Implementation
    protected static android.app.Application newApplication(Class<?> clazz, Context context)
        throws InstantiationException, IllegalAccessException, ClassNotFoundException {
      if (RunnerApplication.recording) throw new RunnerApplication.Recorded(clazz.getName());
      return (android.app.Application) originalNewApplication(null, new Class<?>[] {Class.class, Context.class}, clazz, context);
    }

    private static Object originalNewApplication(Instrumentation self, Class<?>[] types, Object... args)
        throws InstantiationException, IllegalAccessException, ClassNotFoundException {
      try {
        java.lang.reflect.Method m = Instrumentation.class.getDeclaredMethod("$$robo$$android_app_Instrumentation$newApplication", types);
        m.setAccessible(true);
        return m.invoke(self, args);
      } catch (java.lang.reflect.InvocationTargetException e) {
        if (e.getCause() instanceof InstantiationException x) throw x;
        if (e.getCause() instanceof IllegalAccessException x) throw x;
        if (e.getCause() instanceof ClassNotFoundException x) throw x;
        if (e.getCause() instanceof RuntimeException r) throw r;
        throw new IllegalStateException(e.getCause());
      } catch (NoSuchMethodException e) {
        throw new IllegalStateException(e);
      }
    }

    private void original(String name, int code, Bundle results) {
      try {
        java.lang.reflect.Method m = Instrumentation.class.getDeclaredMethod("$$robo$$android_app_Instrumentation$" + name, int.class, Bundle.class);
        m.setAccessible(true);
        m.invoke(self, code, results);
      } catch (java.lang.reflect.InvocationTargetException e) {
        if (e.getCause() instanceof RuntimeException r) throw r;
        throw new IllegalStateException(e.getCause());
      } catch (ReflectiveOperationException e) {
        throw new IllegalStateException(e);
      }
    }

    // ShadowContextImpl's bindService and unbindService come here: the app's own services are bound as on a device
    // (BoundServices), anything else as Robolectric does.
    @Override
    protected boolean bindService(Intent intent, android.content.ServiceConnection connection, int flags) {
      int here = bindHere(intent, flags, null, connection);
      if (here != ExternalBinders.NOT_HANDLED) return here == ExternalBinders.BOUND;
      if (!setUpByTest(intent) && !resolves(intent, connection)) return false;
      refused.remove(connection);
      return super.bindService(intent, connection, flags);
    }

    @Override
    protected boolean bindService(Intent intent, int flags, java.util.concurrent.Executor executor, android.content.ServiceConnection connection) {
      int here = bindHere(intent, flags, executor, connection);
      if (here != ExternalBinders.NOT_HANDLED) return here == ExternalBinders.BOUND;
      if (!setUpByTest(intent) && !resolves(intent, connection)) return false;
      refused.remove(connection);
      return super.bindService(intent, flags, executor, connection);
    }

    // The WebView package's sandbox service for androidx.javascriptengine. Its class is loaded at the first bind of it, and
    // it is no ExternalBinders entry: hasEntries() stays false for every app.
    private static final String JS_SANDBOX = "org.chromium.android_webview.js_sandbox.service.JsSandboxService0";
    private static volatile boolean jsSandboxAsked;

    static void teardownJsSandbox(String pkg) {
      if (!jsSandboxAsked) return;
      ShadowSimInstrumentation instrumentation = Shadow.extract(ShadowInstrumentation.getInstrumentation());
      for (android.content.ServiceConnection c : dev.apksim.webview.JsSandbox.teardown(pkg)) {
        instrumentation.getBoundServiceConnections().removeIf(bound -> bound == c);
        instrumentation.getUnboundServiceConnections().removeIf(unbound -> unbound == c);
      }
    }

    @Override
    protected void unbindService(android.content.ServiceConnection connection) {
      // A refused connection may also hold a binding that succeeded (the same connection bound before or after); that
      // one is unbound as usual. Only a connection whose every bind was refused has nothing to call back.
      boolean wasRefused = refused.remove(connection);
      if (DesktopIpc.active) DesktopServices.unbindService(connection);
      // (Both: one connection may be bound to a service here and to another app's.)
      boolean remote = RemoteServices.unbind(connection) | (AppProcesses.on && AppProcesses.unbind(connection));
      boolean external = ExternalBinders.unbind(connection);
      boolean jsSandbox = jsSandboxAsked && dev.apksim.webview.JsSandbox.unbind(connection);
      if (!BoundServices.of(RuntimeEnvironment.getApplication()).unbind(connection) && !remote && !external && !jsSandbox) {
        List<android.content.ServiceConnection> robolectric = ReflectionHelpers.getField(this, "boundServiceConnections");
        if (wasRefused && !robolectric.contains(connection)) return;  // its binds returned false: nothing to call back
        super.unbindService(connection);
        return;
      }
      List<android.content.ServiceConnection> bound = ReflectionHelpers.getField(this, "boundServiceConnections");
      List<android.content.ServiceConnection> unbound = ReflectionHelpers.getField(this, "unboundServiceConnections");
      unbound.add(connection);
      // bindHere listed the connection once per bind; a device's unbindService ends all of its bindings at once.
      bound.removeIf(c -> c == connection);
    }

    /** What a test set up through ShadowApplication (a binder for the intent, a default one, unbindable intents, a bind that throws). */
    private boolean setUpByTest(Intent intent) {
      ServiceConnectionDataWrapper data = getServiceConnectionDataWrapper(intent);
      List<android.content.ComponentName> unbindable = ReflectionHelpers.getField(this, "unbindableComponents");
      return data.componentNameForBindService != null || data.binderForBindService != null
          || ReflectionHelpers.getField(this, "exceptionForBindService") != null
          || getUnbindableActions().contains(intent.getAction()) || unbindable.contains(intent.getComponent());
    }

    private static boolean isJsSandbox(android.content.ComponentName c) {
      return c != null && JS_SANDBOX.equals(c.getClassName()) && InstallState.WEBVIEW.equals(c.getPackageName());
    }

    private int bindHere(Intent intent, int flags, java.util.concurrent.Executor executor, android.content.ServiceConnection connection) {
      // What a test set up through ShadowApplication stays Robolectric's.
      if (setUpByTest(intent)) return ExternalBinders.NOT_HANDLED;
      if (DesktopIpc.active) {
        Context caller = RuntimeEnvironment.getApplication();
        String curPkg = DesktopIpc.currentPackage();
        if (curPkg != null) {
          android.app.Application curApp = DesktopIpc.appOf(curPkg);
          if (curApp != null) caller = curApp;
        }
        if (DesktopServices.bindService(caller, intent, connection, flags, executor)) {
          refused.remove(connection);
          List<android.content.ServiceConnection> bound = ReflectionHelpers.getField(this, "boundServiceConnections");
          List<android.content.ServiceConnection> unbound = ReflectionHelpers.getField(this, "unboundServiceConnections");
          bound.add(connection);
          unbound.remove(connection);
          return ExternalBinders.BOUND;
        }
      }
      if (!(AppProcesses.on && AppProcesses.bind(intent, flags, executor, connection))
          && !BoundServices.of(RuntimeEnvironment.getApplication()).bind(intent, flags, executor, connection)
          && !RemoteServices.bind(intent, flags, executor, connection)) {
        int ext = ExternalBinders.bind(intent, executor, connection);
        if (ext == ExternalBinders.NOT_HANDLED && isJsSandbox(intent.getComponent())) {
          jsSandboxAsked = true;
          // Outside a desktop dispatch (e.g. a library worker), the guest owns its copy of the connection class.
          String owner = DesktopIpc.currentPackage();
          if (owner == null && DesktopIpc.active) owner = DesktopIpc.packageOfLoader(connection.getClass().getClassLoader());
          if (owner == null) owner = DesktopIpc.primaryPackage();
          ext = dev.apksim.webview.JsSandbox.bind(owner, intent.getComponent(), executor, connection)
              ? ExternalBinders.BOUND : ExternalBinders.REFUSED;
        }
        if (ext == ExternalBinders.REFUSED) {
          refused.add(connection);
          return ExternalBinders.REFUSED;
        }
        if (ext == ExternalBinders.NOT_HANDLED) return ExternalBinders.NOT_HANDLED;
      }
      refused.remove(connection);
      List<android.content.ServiceConnection> bound = ReflectionHelpers.getField(this, "boundServiceConnections");
      List<android.content.ServiceConnection> unbound = ReflectionHelpers.getField(this, "unboundServiceConnections");
      bound.add(connection);
      unbound.remove(connection);
      return ExternalBinders.BOUND;
    }

    /**
     * INTENT as the app sends it: a device writes it to a parcel inside the call, so what the app does to its object
     * afterwards (starts another activity with it, clears a list among its extras) changes nothing. The host reads the
     * start later, and Robolectric keeps the app's own object. The containers are copied; a Parcelable or Serializable
     * inside them is still the app's own, as it was: only a parcel would make a new one, and it would have to be able to
     * write every extra an app has. In a test run the start is only recorded, and stays the object the test may look for.
     */
    private static Intent sent(Intent intent) {
      if (intent == null || testRun()) return intent;
      return copyOf(intent);
    }

    private static Intent copyOf(Intent intent) {
      Intent copy = new Intent(intent);  // its categories, ClipData and selector too
      Bundle extras = copy.getExtras();
      return extras == null ? copy : copy.replaceExtras(extras.deepCopy());
    }

    @Implementation
    @Override
    protected Instrumentation.ActivityResult execStartActivity(Context who, IBinder contextThread, IBinder token,
        Activity target, Intent asked, int requestCode, Bundle options) {
      SuiteRunner.noAppYet(asked);
      Intent intent = sent(asked);
      Activity from = target != null ? target : Main.HAS_PLUGINS ? ServicePlugins.SENDING.get() : null;
      // Robolectric sends a PendingIntent with the request 0, which the activity that it was made with then hears of.
      int request = !testRun() && AppTasks.sentByNone() ? -1 : requestCode;
      if (Main.HAS_PLUGINS && !testRun()) {
        Cameras.checkCapturePermission(who, intent);
        if (ServicePlugins.startActivity(who, from, null, intent, request)) return null;
      }
      // Host shows a notice for general Settings. Wi-Fi and package-scoped requests have no stand-in, so
      // callers can catch ActivityNotFoundException (issue 504). Tests keep recorded starts.
      if (!testRun() && requestCode < 0 && intent.getComponent() == null
          && (android.provider.Settings.ACTION_WIFI_SETTINGS.equals(intent.getAction())
              || (intent.getPackage() != null && android.provider.Settings.ACTION_SETTINGS.equals(intent.getAction())))
          && RuntimeEnvironment.getApplication().getPackageManager().resolveActivity(intent, 0) == null) {
        throw new android.content.ActivityNotFoundException("No Activity found to handle " + intent);
      }
      if (Device.glassesConnected) Glasses.asked(intent, who);  // before Host can take the start
      Cameras.checkCapturePermission(who, intent);
      Instrumentation.ActivityResult r = Main.HAS_PLUGINS && testRun()
          ? ServicePlugins.afterMonitors(self, () -> super.execStartActivity(who, contextThread, token, target, intent, requestCode, options),
              () -> ServicePlugins.startActivity(who, from, null, intent, requestCode))
          : super.execStartActivity(who, contextThread, token, target, intent, request, options);
      Restarts.started(intent);  // running instances: a start just before an exit is the app restarting (issue 658)
      AppTasks.requested(intent, who, request);
      if (testRun() && requestCode < 0) {
        Intent copy = copyOf(intent);
        AppTasks.copied(intent, copy);
        post(() -> ActivityController.whenSettled(() -> deliverToRunning(copy)));  // not inside a pause or stop
      }
      return r;
    }

    /** The String-target start (Activity.startActivityForResult(String who, ...), platform fragments): recorded too. */
    @Implementation
    @Override
    protected Instrumentation.ActivityResult execStartActivity(Context who, IBinder contextThread, IBinder token,
        String target, Intent asked, int requestCode, Bundle options) {
      SuiteRunner.noAppYet(asked);
      Intent intent = sent(asked);
      if (Device.glassesConnected) Glasses.asked(intent, who);  // before Host can take the start
      Cameras.checkCapturePermission(who, intent);
      Activity from = who instanceof Activity a ? a : null;
      if (Main.HAS_PLUGINS && !testRun() && ServicePlugins.startActivity(who, from, target, intent, requestCode)) return null;
      Instrumentation.ActivityResult r = Main.HAS_PLUGINS && testRun()
          ? ServicePlugins.afterMonitors(self, () -> super.execStartActivity(who, contextThread, token, target, intent, requestCode, options),
              () -> ServicePlugins.startActivity(who, from, target, intent, requestCode))
          : super.execStartActivity(who, contextThread, token, target, intent, requestCode, options);
      Restarts.started(intent);
      AppTasks.requested(intent, who, requestCode);
      Permissions.asked(who, target, intent, requestCode);
      return r;
    }

    /**
   * --start-activities: a start of one of the app's activities that no running one takes (a new instance) launches it,
   * as ActivityThread does: the activity on top is paused, the new one created, started and resumed, then the one
   * below stopped (unless it is finishing, which finish() already ends). Robolectric only records such a start
   * (getNextStartedActivity), so a suite whose flow goes through a second activity (it starts one, and that one does the
   * next step) waited for a step that never came. Off by default: suites written for Robolectric check the recorded
   * start instead.
   */
  private static void launch(Intent intent, ActivityInfo info, List<Activity> running) {
    Context app = RuntimeEnvironment.getApplication();
    try {
      // An activity-alias's name is the alias; the class to make is its targetActivity (the intent keeps the alias).
      String className = info.targetActivity != null ? info.targetActivity : info.name;
      Class<? extends Activity> cls = Class.forName(className, true, app.getClassLoader()).asSubclass(Activity.class);
      Activity top = running.isEmpty() ? null : running.get(running.size() - 1);
      ActivityController<?> below = top == null ? null : controller(top);
      if (below != null && top.isResumed()) below.pause();
      Intent start = new Intent(intent);
      if (start.getComponent() == null) start.setComponent(new android.content.ComponentName(info.packageName, info.name));
      AppTasks.start(intent, () -> org.robolectric.Robolectric.buildActivity(cls, start)).setup();
      // Those below are stopped and hidden, as ActivityThread hides a stopped activity's window (UiAutomator found the
      // views of every activity below, and screenshots and failure bundles drew them under the top one), unless the
      // new one is see-through (a dialog-themed activity): then they stay visible, paused.
      Host.arrange(controllers(withWindows()), false);
    } catch (ReflectiveOperationException | LinkageError e) {
      // No such class: on a device the start fails in the app's own call.
      throw new IllegalStateException("starting " + info.name + ": " + e, e);
    }
    // An exception from the new activity's onCreate/onStart/onResume propagates to the app's startActivity call, as a
    // device's crash would end the test; a clear-task start then stops before destroying the old task (below).
  }

  /**
   * NEW_TASK | CLEAR_TASK, as an app restarts itself (a profile switch): on a device the task's activities are
   * finished and a new instance of the target comes up, whatever its launch mode, so its onCreate runs again. Here: the
   * new one is launched over the top one (paused), then every earlier one is finished and stopped and destroyed.
   */
  private static void clearTaskAndLaunch(Intent intent, ActivityInfo info, List<Activity> running) {
    launch(intent, info, running);
    for (int i = running.size() - 1; i >= 0; i--) {
      Activity old = running.get(i);
      ActivityController<?> c = controller(old);
      if (c == null || old.isDestroyed()) continue;
      ReflectionHelpers.setField(Activity.class, old, "mFinished", true);
      try {
        if (old.isResumed()) c.pause();
        if (!(boolean) ReflectionHelpers.getField(old, "mStopped")) c.stop();
        Host.destroyActivity(c);
      } catch (RuntimeException e) {
        System.err.println("[apksim] clearing " + old.getClass().getName() + ": " + e);
      }
    }
  }

  /** An activity that is already running and whose launch mode takes the intent itself. */
    private static void deliverToRunning(Intent intent) {
      Context app = RuntimeEnvironment.getApplication();
      android.content.pm.ResolveInfo ri = app.getPackageManager().resolveActivity(intent, 0);
      ActivityInfo info = ri == null ? null : ri.activityInfo;
      if (info == null || !info.packageName.equals(app.getPackageName())) return;
      List<Activity> running = withWindows();
      if (Boolean.getBoolean("apksim.startActivities") && Host.clearsTask(intent)) {
        clearTaskAndLaunch(intent, info, running);
        return;
      }
      Activity existing = null;
      // Started through an activity-alias, the running instance's class is the alias's targetActivity.
      String className = info.targetActivity != null ? info.targetActivity : info.name;
      for (Activity a : running) if (a.getClass().getName().equals(className)) existing = a;
      boolean onTop = existing != null && running.get(running.size() - 1) == existing;
      boolean reuse = existing != null && (info.launchMode == ActivityInfo.LAUNCH_SINGLE_TASK
          || info.launchMode == ActivityInfo.LAUNCH_SINGLE_INSTANCE
          || ((info.launchMode == ActivityInfo.LAUNCH_SINGLE_TOP || (intent.getFlags() & Intent.FLAG_ACTIVITY_SINGLE_TOP) != 0) && onTop));
      if (!reuse) {
        if (Boolean.getBoolean("apksim.startActivities")) launch(intent, info, running);
        return;
      }
      renew(existing, intent);
      // Activities that were above it in a singleTask's task are finished on a device (CLEAR_TOP): not done here.
    }

    private static void renew(Activity existing, Intent intent) {
      ActivityController<?> c = controller(existing);
      if (c == null) return;
      // As ActivityThread: a resumed activity is paused around onNewIntent; a stopped one restarts first. The start
      // stays in Robolectric's list of started activities, as every start does.
      if (existing.isResumed()) {
        c.pause();
        c.newIntent(intent);
        c.resume();
      } else {
        if ((boolean) ReflectionHelpers.getField(existing, "mStopped")) {
          c.restart();
          Host.setWindowVisible(existing, true);
          ShadowSimWindowManagerImpl.focusTop();
        }
        c.newIntent(intent);
        c.resume();
      }
    }

    /** The start of navigateUpTo in a test run ({@link AppTasks.Up}), and then {@code ended}, top first, go. */
    static void up(AppTasks.Up start, Intent intent, ActivityInfo info, List<Activity> ended) {
      List<Activity> gone = new ArrayList<>(ended), over = new ArrayList<>();
      for (Activity a : ended) {
        ActivityController<?> c = controller(a);
        if (c != null && a.isResumed()) c.pause();
      }
      String name = info == null ? null : info.targetActivity != null ? info.targetActivity : info.name;
      Activity target = null;
      boolean all = Host.clearsTask(intent);  // nothing of the task stays
      List<Activity> shown = withWindows();
      for (int i = shown.size() - 1; i >= 0 && target == null; i--) {
        Activity a = shown.get(i);
        if (a.isFinishing() || !start.with(a)) continue;
        if (!all && a.getClass().getName().equals(name)) target = a; else over.add(a);
      }
      boolean takes = start.takes && target != null && (start.clears || over.isEmpty());
      boolean makes = !takes && info != null && Boolean.getBoolean("apksim.startActivities");  // else no activity is made, and the parent stays
      if (all || start.clears && target != null) {
        if (makes && target != null) over.add(target);
        if (!makes) over.remove(start.parent());
        for (Activity a : over) AppTasks.endOther(a, start.by);
        gone.addAll(0, over);
      }
      if (takes) {
        renew(target, intent);
      } else if (makes) {
        launch(intent, info, withWindows());
        Activity parent = start.parent();
        if (parent != null && !parent.isFinishing()) {
          AppTasks.endOther(parent, start.by);
          gone.add(parent);
        }
      }
      gone.forEach(TestActivities::finished);
    }
  }
}

package dev.apksim;

import static org.robolectric.Shadows.shadowOf;

import android.app.Activity;
import android.app.ActivityManager;
import android.app.Application;
import android.content.ComponentName;
import android.content.Context;
import android.content.Intent;
import android.content.pm.ActivityInfo;
import android.content.res.Configuration;
import android.graphics.Bitmap;
import android.os.Looper;
import android.os.SystemClock;
import android.view.Gravity;
import android.view.InputDevice;
import android.view.KeyCharacterMap;
import android.view.KeyEvent;
import android.view.MotionEvent;
import android.view.View;
import android.view.ViewGroup;
import android.view.ViewRootImpl;
import android.view.WindowInsets;
import android.view.WindowManager;
import android.view.WindowManagerGlobal;
import android.window.OnBackInvokedCallback;
import dev.apksim.gpu.GpuFallbacks;
import dev.apksim.gpu.TrackedRuntimeShader;
import java.io.FileOutputStream;
import java.io.IOException;
import java.lang.ref.WeakReference;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.nio.file.Files;
import java.nio.file.Path;
import java.time.Duration;
import java.util.ArrayDeque;
import java.util.ArrayList;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.locks.LockSupport;
import java.util.function.BiConsumer;
import java.util.function.BiFunction;
import java.util.function.IntSupplier;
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
import org.robolectric.shadows.ApksimResults;
import org.robolectric.shadows.ShadowActivity;
import org.robolectric.shadows.ShadowChoreographer;
import org.robolectric.shadows.ShadowLooper;
import org.robolectric.shadows.ShadowSimDisplayManagerGlobal;
import org.robolectric.util.ReflectionHelpers;

/** The Android "main thread": launches the APK's start activity (launcher or --activity) and pumps looper, input and frames. */
@RunWith(SimRunner.class)
@Config(sdk = 37) // Fixed, whatever the APK targets: it is the framework this runtime ships.
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@LooperMode(LooperMode.Mode.PAUSED)
@SQLiteMode(SQLiteMode.Mode.NATIVE)
@ConscryptMode(ConscryptMode.Mode.OFF)
public class Host {
  private static final long IDLE_POLL_NANOS = 2_000_000L;
  /**
   * The longest the loop sleeps when nothing is happening (idleWait). The loop's catch-up cap honors time slept
   * cleanly in idleWait so the clock keeps full accuracy while cutting idle wakes from 25/s to 4/s.
   */
  private static final long IDLE_SLEEP_MAX_MS = Long.getLong("apksim.idleSleepMaxMs", 250);
  /** Actual ms slept in the previous turn's idleWait (0 if not idle-slept), so the stall clamp does not drop it. */
  private long lastIdleSleepMs;
  /** Input more recent than this keeps the loop polling: a gesture's events come a few ms apart. */
  private static final long IDLE_AFTER_INPUT_NANOS = 100_000_000L;
  private static final long FRAME_NANOS = 1_000_000_000L / 120;
  /** The frame grid's rate: 120 Hz, or what --max-fps / the maxfps command cap it at (Features). */
  private static long gridHz() {
    return Features.maxFps();
  }
  static final long MAX_CATCH_UP_MS = 50;
  private static final long VSYNC_SLACK_NANOS = 300_000L;
  /**
   * Each animation frame starts just after the display's own vsync (CADisplayLink), as Choreographer does on a device,
   * rather than on this process's 120 Hz grid. Falls back to the grid whenever the window gets no vsyncs (hidden, the
   * display asleep, headless). {@code -Dapksim.vsync=grid} keeps the grid. On a 120 Hz display (2026-11-03, 5
   * interleaved runs each) the grid drifted against the display's vsync: on the Shader tab a new frame reached 99-100%
   * of vsyncs in some runs and 69% in others (frames shown twice, others never shown); flings drew ~140 fps of which
   * 100-180 frames were replaced before being shown, 84-97% new. Following the display gave 98-99% and 97% in every run.
   */
  private static final boolean FOLLOW_DISPLAY = !"grid".equals(System.getProperty("apksim.vsync"));
  /** When display pacing is on: the System.nanoTime() of the vsync the next frame is for, or 0 to use the grid. */
  private long frameAtNanos;
  /** The System.nanoTime() this turn's clock step was decided at: what it is before or after, frameAtNanos above all. */
  private long turnNanos;

  private final ArrayDeque<ActivityController<? extends Activity>> stack = new ArrayDeque<>();
  private volatile DesktopTasks desktop;
  private final Set<String> crashingPackages = ConcurrentHashMap.newKeySet();
  private Throwable lastThrown;
  private String lastThrownPkg;

  static DesktopTasks desktop() {
    Host h = current;
    return h == null ? null : h.desktop;
  }

  static boolean desktopActive() {
    return desktop() != null;
  }

  static int desktopTaskId(int slotId) {
    DesktopTasks d = desktop();
    if (d == null) return -1;
    DesktopTasks.TaskSlot s = d.slots.get(slotId);
    return s == null ? -1 : s.taskId;
  }

  static boolean desktopIsDynamic(int slotId) {
    DesktopTasks d = desktop();
    if (d == null) return false;
    DesktopTasks.TaskSlot s = d.slots.get(slotId);
    return s != null && s.dynamic;
  }

  static void focusDesktopTask(int taskId) {
    Host h = current;
    if (h == null || h.desktop == null) return;
    DesktopTasks.TaskSlot slot = h.desktop.slotByTaskId(taskId);
    if (slot == null || slot.stack.isEmpty()) return;
    h.desktop.raise(slot);
    if (h.controls != null && h.controls.away()) h.controls.taskToFront();
    h.desktop.publish();
  }

  /** Called from a background thread's UEH ({@link Crashes.KillApplication}) to tear down one desktop package on main. */
  static void crashDesktopPackage(String pkg, Thread t, Throwable e) {
    Host h = current;
    if (h == null || h.desktop == null || pkg == null) return;
    if (!h.crashingPackages.add(pkg)) return;
    android.os.Handler async = android.os.Handler.createAsync(Looper.getMainLooper());
    async.post(() -> h.containDesktopCrash(pkg, t, e, true));
    wake();
  }

  // Called by the source-checkout desktop plugin after its guest launcher activities are attached.
  static void installDesktop(List<ActivityController<?>> guests, BiFunction<String, Intent, ActivityInfo> resolve,
      BiFunction<ActivityInfo, Intent, ActivityController<?>> create, BiConsumer<Map<Integer, Activity>, Integer> update,
      IntSupplier focus, Runnable reset) {
    Host h = current;
    h.desktop = new DesktopTasks(h.stack, guests, resolve, create, update, focus, reset);
    h.controls.desktop = h.desktop;
    h.desktop.publish();
  }

  /** Whether INTENT is for an activity of an app that runs here or beside this one: on the shared desktop, or by the system (SystemLink). */
  static boolean appStarts(String callerPkg, Intent intent) {
    ComponentName c = intent.getComponent();
    if (DesktopIpc.hasPackage(c != null ? c.getPackageName() : intent.getPackage())) return true;  // which answers for what it has not, too
    Host h = current;
    // The app's PackageManager doesn't know, as it may not see the other app (package visibility).
    DesktopTasks d = h == null ? null : h.desktop;  // read once: any thread asks, and a restart clears it
    if (d != null && d.resolve.apply(callerPkg, intent) != null) return true;
    return c != null ? SystemLink.startable(c) : SystemLink.resolve(intent) != null;
  }

  /** Orders all visible windows across desktop slots (bottom slot first, focused slot last), keeping translucent children over their paused parents. */
  static void desktopWindowsInOrder(List<Integer> slotOrder) {
    Host h = current;
    if (h == null || h.desktop == null) return;
    h.desktop.lastOrder = List.copyOf(slotOrder);
    List<Activity> bottomFirst = new ArrayList<>();
    for (int slotId : slotOrder) {
      DesktopTasks.TaskSlot slot = h.desktop.slots.get(slotId);
      if (slot == null) continue;
      for (var it = slot.stack.descendingIterator(); it.hasNext(); ) {
        Activity a = it.next().get();
        if (a != null && !isStopped(a) && !a.isFinishing() && !a.isDestroyed()) bottomFirst.add(a);
      }
    }
    windowsInOrder(bottomFirst);
    h.desktop.notifyShellTasks();
  }

  static void recordDesktopCaller(Intent intent, Context who) {
    if (Main.HAS_PLUGINS) DesktopTasks.requested(intent, who);
  }

  static String packageOfView(View v) {
    if (v == null || !DesktopIpc.active) return null;  // asked for each frame and input event
    Activity a = TestActivities.activityOf(v);
    if (a != null) return a.getPackageName();
    Context c = v.getContext();
    return c == null ? null : c.getPackageName();
  }

  private static Throwable unwrapCrash(Throwable t) {
    return t instanceof Crashes.AppCrash && t.getCause() != null ? t.getCause() : t;
  }

  private static void recordThrown(String pkg, Throwable t) {
    Host h = current;
    if (h == null || !Looper.getMainLooper().isCurrentThread()) return;
    Throwable u = unwrapCrash(t);
    if (h.lastThrown != u) {
      h.lastThrown = u;
      h.lastThrownPkg = pkg;
    }
  }

  private <T> T withPkgCall(String pkg, DesktopIpc.ThrowingSupplier<T> action) throws Exception {
    if (desktop == null || pkg == null) return action.get();
    try {
      return DesktopIpc.withPackage(pkg, action);
    } catch (Throwable t) {
      recordThrown(pkg, t);
      throw t;
    }
  }

  private void withPkg(String pkg, Runnable action) {
    if (desktop == null || pkg == null) {
      action.run();
      return;
    }
    try {
      DesktopIpc.withPackage(pkg, action);
    } catch (Throwable t) {
      recordThrown(pkg, t);
      throw t;
    }
  }

  private static void withPkgStatic(String pkg, Runnable action) {
    Host h = current;
    if (h == null || h.desktop == null || pkg == null) {
      action.run();
      return;
    }
    h.withPkg(pkg, action);
  }

  /**
   * Isolates and tears down a single crashed package in shared-JVM desktop mode so sibling apps and
   * tasks stay alive. Falls back to {@link Crashes#mainThreadDied} only when zero live activities remain.
   */
  private void containDesktopCrash(String pkg, Thread t, Throwable e, boolean alreadyLogged) {
    if (desktop == null) {
      Crashes.mainThreadDied(e);
      return;
    }
    try {
      if (!alreadyLogged) Crashes.logForPackage(t, e, pkg);
      System.err.println("[apksim] desktop app crashed: " + pkg + " (" + e + "): isolating and tearing down package");

      ActivityResults results = controls.results();
      try {
        controls.permissions().cancelFor(pkg);
      } catch (Throwable ignored) {}

      List<DesktopTasks.TaskSlot> toRearrange = new ArrayList<>();
      List<ActivityController<? extends Activity>> calleesToCancel = new ArrayList<>();
      List<Activity> destroyedActivities = new ArrayList<>();
      for (DesktopTasks.TaskSlot slot : new ArrayList<>(desktop.slots.values())) {
        ActivityController<? extends Activity> oldTop = slot.stack.peek();
        List<ActivityController<? extends Activity>> removedFromSlot = new ArrayList<>();
        for (var it = slot.stack.iterator(); it.hasNext(); ) {
          ActivityController<? extends Activity> c = it.next();
          Activity a = c.get();
          if (a != null && pkg.equals(a.getPackageName())) {
            it.remove();
            removedFromSlot.add(c);
            destroyedActivities.add(a);
          }
        }
        if (removedFromSlot.isEmpty()) continue;
        desktop.changed = true;
        for (ActivityController<? extends Activity> c : removedFromSlot) {
          try {
            results.cancelRequester(c);
          } catch (Throwable ignored) {}
          calleesToCancel.add(c);
          try {
            DesktopIpc.withPackage(pkg, () -> {
              moveTo(c, 0);
            });
          } catch (Throwable ignored) {}
          try {
            DesktopIpc.withPackage(pkg, () -> {
              destroyActivity(c);
            });
          } catch (Throwable ignored) {}
        }
        if (slot.dynamic && slot.stack.isEmpty()) {
          desktop.removeSlot(slot.slotId);
        } else if (!slot.stack.isEmpty() && slot.stack.peek() != oldTop) {
          toRearrange.add(slot);
        }
      }

      for (View v : rootViews()) {
        Activity owner = TestActivities.activityOf(v);
        String vPkg = packageOfView(v);
        if (pkg.equals(vPkg) || (owner != null && destroyedActivities.contains(owner))) {
          try {
            DesktopCrash.forceDetachWindow(v);
          } catch (Throwable ignored) {}
          try {
            hw.dropWindow(v);
          } catch (Throwable ignored) {}
        }
      }

      if (touchTarget != null && pkg.equals(packageOfView(touchTarget))) forgetTouch();
      if ((backGestureCallback != null || backGestureDispatcher != null) && pkg.equals(backGesturePkg)) {
        backGestureCallback = null;
        backGestureDispatcher = null;
        backGesturePkg = null;
      }

      try {
        DesktopIpc.teardown(pkg);
      } catch (Throwable ignored) {}
      try {
        DesktopCrash.cleanupPackageRuntime(pkg);
      } catch (Throwable ignored) {}
      try {
        DesktopCrash.recoverMainLooper();
      } catch (Throwable ignored) {}

      for (ActivityController<? extends Activity> c : calleesToCancel) {
        try {
          results.cancelCallee(c);
        } catch (Throwable ignored) {}
      }
      for (DesktopTasks.TaskSlot slot : toRearrange) {
        if (!slot.stack.isEmpty()) {
          try {
            arrange(new ArrayList<>(slot.stack), controls.away());
          } catch (Throwable ignored) {}
        }
      }
      try {
        desktop.publish();
      } catch (Throwable ignored) {}
      try {
        DesktopCrash.recoverMainLooper();
      } catch (Throwable ignored) {}

      if (!desktop.hasLiveActivity()) {
        Crashes.mainThreadDied(e);
      }
    } finally {
      crashingPackages.remove(pkg);
    }
  }

  /**
   * A desktop activity relaunched for {@code changed} (Activity.recreate(): every bit), or told of it when its manifest
   * says it handles that. Robolectric's configurationChange attaches the new instance to the JVM's one Application, so a
   * guest's is made by the plugin, as at a start, with the state and the retained instances of the old one.
   */
  private void relaunchDesktop(DesktopTasks.TaskSlot slot, ActivityController<? extends Activity> c, Configuration config,
      android.util.DisplayMetrics metrics, int changed) {
    Activity old = c.get();
    String pkg = old.getPackageName();
    if (pkg.equals(app.getPackageName())) {
      withPkg(pkg, () -> c.configurationChange(config, metrics, changed));
      TestActivities.ShadowSimActivity.replaced(old, c.get());
      return;
    }
    ActivityInfo info = ReflectionHelpers.getField(old, "mActivityInfo");
    withPkg(pkg, () -> {
      if (changed != RELAUNCH && (info.getRealConfigChanged() & changed) == changed) {
        old.getResources().updateConfiguration(config, metrics);
        ReflectionHelpers.<Configuration>getField(old, "mCurrentConfig").setTo(config);
        old.onConfigurationChanged(config);
        View decor = old.getWindow().peekDecorView();
        if (decor != null && decor.getViewRootImpl() != null) {
          decor.getViewRootImpl().updateConfiguration(android.view.Display.INVALID_DISPLAY);
        }
        return;
      }
      ReflectionHelpers.setField(Activity.class, old, "mChangingConfigurations", true);
      ReflectionHelpers.setField(Activity.class, old, "mConfigChangeFlags", changed);
      moveTo(c, 0);
      android.os.Bundle state = new android.os.Bundle();
      c.saveInstanceState(state);
      Object retained = ReflectionHelpers.callInstanceMethod(Activity.class, old, "retainNonConfigurationInstances");
      ActivityController<? extends Activity> made = AppTasks.startInTask(slot.taskId,
          () -> desktop.create.apply(info, old.getIntent()));
      for (String kept : new String[] {"mReferrer", "mLastNonConfigurationInstances"}) {
        ReflectionHelpers.setField(Activity.class, made.get(), kept,
            kept.equals("mReferrer") ? ReflectionHelpers.getField(old, kept) : retained);
      }
      shadowOf((Activity) made.get()).setCallingActivity(old.getCallingActivity());
      controls.permissions().rebuilt(c, made);
      controls.results().rebuilt(c, made);
      if (Main.HAS_PLUGINS) ServicePlugins.rebuilt(c, made);
      List<ActivityController<? extends Activity>> records = new ArrayList<>(slot.stack);
      records.replaceAll(r -> r == c ? made : r);
      slot.stack.clear();
      slot.stack.addAll(records);
      destroyActivity(c);
      TestActivities.ShadowSimActivity.replaced(old, made.get());
      TestActivities.ShadowSimActivity.place(old, made);  // for AppTasks.now: elsewhere a relaunch keeps the record
      made.create(state).start().restoreInstanceState(state).postCreate(state).resume().visible();
      TestActivities.madeAgain(old);
    });
  }

  /** Activity.recreate()'s "changed": no bit an activity can say it handles. */
  static final int RELAUNCH = 0x80000000;

  static boolean recreateDesktop(ActivityController<?> c) {
    Host h = current;
    DesktopTasks.Caller at = h.desktop.findActivity(c.get());
    if (at == null) return false;
    Activity a = c.get();
    h.relaunchDesktop(at.slot(), at.record(), new Configuration(a.getResources().getConfiguration()),
        a.getResources().getDisplayMetrics(), RELAUNCH);
    h.desktop.arrange(h.controls.away());
    return true;
  }

  /** A configuration change for every app and window on the desktop. Returns how many activities it reached. */
  static int changeDesktopConfiguration(Configuration config, android.util.DisplayMetrics metrics, int changed) {
    Host h = current;
    int n = 0;
    for (DesktopIpc.AppEntry e : DesktopIpc.entries()) {
      if (e.app == null || e.app == h.app) continue;  // the primary's was updated with the device's
      h.withPkg(e.pkg, () -> {
        e.app.getResources().updateConfiguration(config, metrics);
        e.app.onConfigurationChanged(config);
      });
    }
    for (DesktopTasks.TaskSlot slot : new ArrayList<>(h.desktop.slots.values())) {
      for (ActivityController<? extends Activity> c : new ArrayList<>(slot.stack)) {
        h.relaunchDesktop(slot, c, config, metrics, changed);
        n++;
      }
    }
    h.desktop.arrange(h.controls.away());
    return n;
  }

  private ArrayDeque<ActivityController<? extends Activity>> focusedStack() {
    return desktop == null ? stack : desktop.focused();
  }

  /** The package of the desktop's focused window, or null. */
  static String focusedDesktopPackage() {
    Activity a = current == null || current.desktop == null ? null : current.focusedActivity();
    return a == null ? null : a.getPackageName();
  }

  private Activity focusedActivity() {
    var top = focusedStack().peek();
    return top == null ? null : top.get();
  }

  private Application app;
  private int w;
  private int h;
  private HwRenderer hw;
  private DeviceControls controls;
  private FlightRecorder recorder;
  private AgentEvents events;
  private Boolean cursor;  // null follows the flight recorder's input channel
  private long downTime;
  private long frames;
  /**
   * Frames drawn on a loop turn that ran no vsync while one was pending (a window dirtied by input dispatched at the
   * turn's start, before the frame it would be drawn in anyway), and turns that held such a frame back for that vsync
   * (`frames` reports both). `-Dapksim.offVsyncFrames=true` draws them, as before 2026-11-07.
   */
  private long offVsyncFrames, heldForVsync;
  private static final boolean OFF_VSYNC_FRAMES = Boolean.getBoolean("apksim.offVsyncFrames");
  private long looperNanos;
  private long windowStart = System.nanoTime();
  private long windowPresented;
  private View touchTarget;
  /** The fingers of the touch going on, by pointer id, and where each is. A move changes the place in it. */
  private final java.util.TreeMap<Integer, float[]> fingers = new java.util.TreeMap<>();
  /** A finger moved since the app's last event. */
  private boolean fingersDirty;
  /** The POINTER_MOVE or SECOND_MOVE that last made them so, where it was on the screen. */
  private SimWindow.Event dirtyMove;
  /** The pointer id the touch began with, -1 once that finger has lifted: a swipe in from a hidden bar is its. */
  private int firstFinger = -1;
  /** The pointer id of a press on a navigation button ({@link SystemBars#buttonTouch}), -1 for none. */
  private int buttonFinger = -1;
  /** The fingers of a touch that no window has (a headset's room, no window there, the app is hidden), a bit for each pointer id. */
  private int looseFingers;
  /** The injected gesture going on ({@link Control.Pending#gesture}), 0 for a touch that came any other way, or none. */
  private long activeGesture;
  /** The release of the touch going on is on its way to the app: {@link #leaving} has nothing left to cancel. */
  private boolean lifting;
  /** A gesture of the TOUCH2 events is going on. */
  private boolean pair;
  /** An event of one finger is made from these, which MotionEvent.obtain copies; null until the first. Main thread. */
  private MotionEvent.PointerProperties[] oneProp;
  private MotionEvent.PointerCoords[] oneCoord;
  private int touchDx;
  private int touchDy;
  /** Under a frame-rate cap (< 120 Hz), let the first couple of reaction frames after input/restart run at 120 Hz. */
  private int postInputFrames;
  /** Remaining simulated ms of unpaced transition fast-forward (-Dapksim.fastTransitions=true, headless crawls). */
  private long fastTransitionMs;
  /** True when -Dapksim.lazyRaster=true skipped HWUI rasterization on the latest frame; flushed on demand by `shot`. */
  private boolean rasterDirty;
  /** Inspect's revision of the last fast tree computed (Settle.check, `wait-tree`, `ui-tree fast`), reused by an immediate `ui-tree fast`. */
  private long settledTreeRev = -1;
  private String settledTreeAct;
  private String settledTreeBody;
  private long settledTreeNanos;
  /**
   * How long that tree stands for the screen. The revision does not tell all: a view made clickable, or given a
   * description, draws nothing, and on a still screen the tree without it was given out for as long as no frame came.
   */
  private static final long SETTLED_TREE_NANOS = 15_000_000L;

  private void keepSettledTree(long rev, String act, String body) {
    settledTreeRev = rev;
    settledTreeAct = act;
    settledTreeBody = body;
    settledTreeNanos = System.nanoTime();
  }
  /** The Host main-loop thread, unparked by {@link #wake()} when a control command arrives during a paced sleep. */
  private static volatile Thread mainThread;

  /** The running Host, for UiAutomation's synchronous injection (see {@link #inputQueued}). */
  private static volatile Host current;
  private Activity pendingGuide;

  static boolean requestGuide(Activity activity) {
    Host h = current;
    if (h == null || h.stack.isEmpty() || h.stack.peek().get() != activity) return false;
    h.pendingGuide = activity;
    return true;
  }

  /** Home took the screen: a request made on leaving pins nothing, and `resume` can come in the same turn. */
  static void dropGuideRequest() {
    if (current != null) current.pendingGuide = null;
  }

  static boolean requestedGuide(Activity activity) {
    Host h = current;
    return h != null && h.pendingGuide == activity;
  }

  /**
   * Activity.recreate() of one activity in a running instance (TestActivities.runRecreate): as the `recreate`
   * command, through a configuration change, since Robolectric's own recreate leaves the new window detached and then
   * waits for its focus. False when no Host runs or the controller is not in its stack (the caller falls back).
   */
  static boolean recreate(org.robolectric.android.controller.ActivityController<?> c) {
    Host h = current;
    return h != null && h.controls != null && (h.controls.recreate(c) || Device.glassesConnected && Glasses.recreate(c));
  }

  /**
   * Activity.onBackPressed() reaching the framework's default in a running instance: on the task's root launcher
   * activity the task goes to the back (Android 12+), as `home` does. False when no Host runs or it is not that
   * activity (the caller finishes it).
   */
  static boolean moveRootToBack(Activity a) {
    Host h = current;
    return h != null && h.controls != null && h.controls.backToHome(a);
  }

  /** The running instance's activities, bottom first (empty without a Host). Any thread: a copy taken while the loop changes the stack may miss that change. */
  static List<Activity> activities() {
    return activities(null);
  }

  /** One that {@link #finishActivities} has taken off the stack and that still hears of its end, and the stack with it, bottom first. Main thread. */
  private static Activity leaving;
  private static List<Activity> leavingFrom;

  /** The same, and as it was with A while that one leaves it. */
  static List<Activity> activities(Activity a) {
    List<Activity> from = leavingFrom;
    if (a != null && a == leaving && from != null) return new ArrayList<>(from);
    Host h = current;
    List<Activity> out = new ArrayList<>();
    if (h == null) return out;
    Object[] topFirst = {};
    for (int tries = 0; tries < 5; tries++) {
      try {
        topFirst = h.stack.toArray();
        break;
      } catch (RuntimeException e) {  // the array grew meanwhile
        Thread.yield();
      }
    }
    for (int i = topFirst.length - 1; i >= 0; i--) {
      if (topFirst[i] instanceof ActivityController<?> c && c.get() != null) out.add((Activity) c.get());
    }
    return out;
  }

  /** AppTask.moveToFront (AppTasks): the app comes back from the home screen; the lock screen stays. Main thread. */
  static void taskToFront() {
    Host h = current;
    if (h != null && h.controls != null) h.controls.taskToFront();
  }

  /** Whether scripted input is still waiting to be dispatched. Main thread only. */
  static boolean inputQueued() {
    Host h = current;
    return h != null && (!h.pendingScript.isEmpty() || h.drag != null);
  }

  @Test
  public void run() throws Exception {
    current = this;
    mainThread = Thread.currentThread();
    Timing.mark("framework-ready");
    AdbServer.frameworkReady();
    Updates.rememberRunning();
    ThreadQos.ui();
    // By default Robolectric's vsync fires at once and advances the clock itself, which suits tests but
    // spins forever inside the looper on any endless animation. Paused mode fires only when the clock
    // passes the next frame, and this loop moves the clock in real time. Before anything here runs the main queue, as
    // setQualifiers does: Application.onCreate may have left a frame callback that posts itself again (issue 1149).
    applyFrameDelay(true);
    ShadowChoreographer.setPaused(true);
    ShadowSimDisplayManagerGlobal.setQualifiers(System.getProperty("apksim.qualifiers"), 0);
    Device.configured = true;
    DeviceControls.applyLaunchOptions();
    usePersistentDataDir(RuntimeEnvironment.getApplication());
    if (Boolean.getBoolean("apksim.logcat")) AdbLog.showOn(System.err);
    // A phone or tablet has a status bar and gesture navigation, so the app gets their insets as on a device.
    DeviceControls.applySystemUi(Device.current());
    Timing.detail("host-setup");
    app = RuntimeEnvironment.getApplication();
    Timing.detail("got-application");
    useDeviceGestureThresholds(app);
    // MediaCodec decoders (VideoToolbox / AudioToolbox) install lazily on first MediaCodec / MediaCodecList use.
    w = app.getResources().getDisplayMetrics().widthPixels;
    h = app.getResources().getDisplayMetrics().heightPixels;
    // The window opened before Android applied its display metrics. Fractional densities can
    // round differently by a pixel. Match the frame buffer before the first raster is presented.
    Device display = Device.current();
    if (w != display.widthPx() || h != display.heightPx()) SimWindow.resize(w, h, false);
    hw = new HwRenderer(app, w, h);
    controls = new DeviceControls(app, stack, w, h, this::resizeDisplay);
    recorder = new FlightRecorder(app, stack, controls);
    controls.showTitle();
    Timing.detail("controls");
    String shaders = System.getProperty("apksim.prewarmShaders");
    if (shaders != null) dev.apksim.gpu.ShaderProfile.start(shaders);

    // Installed after `am force-stop` (Updates.stopAsked): the app is there and not running, until something starts it.
    // An app restarting itself later in such a build, one without a launcher activity, comes back the same way.
    boolean background = startsWithoutActivity();
    // apksim replay BUNDLE (docs/replay.md): the checkpoint's stack instead of the start activity.
    Replay replay = Replay.load();
    if (replay != null) cursor = true;
    Replay.HostSide replaySide = replay == null ? null : replaySide();
    try {
      if (NativeUptime.enabled()) NativeUptime.catchUp(0);  // Application.onCreate and Host setup before broadcasts/first activity
      if (replay == null) {
        LaunchBroadcasts.send(app);  // --broadcast: after Application.onCreate, before the first activity
        // -Dapksim.deps: the app's start (launch to here) is a span of its own, kept for `deps start` (crawl.py
        // --record-deps, docs/crawl.md); the first activity's span begins now.
        if (dev.apksim.dex.Probes.ON) dev.apksim.dex.Probes.endStartSpan();
        // --no-activity: the process alone. An activity comes when the system hands it an intent (`system deliver`).
        String restore = Restarts.restoreId();
        if (restore != null) {
          Path task = taskFile(restore);
          byte[] saved;
          try {
            saved = Files.readAllBytes(task);
          } finally {
            Files.deleteIfExists(task);
          }
          Replay.restoreStack(app, stack, saved, new ArrayList<>());
          if (!stack.isEmpty()) AppProcesses.processStateChanged();
          restoredTask = restore;
        } else if (!background) start(System.getProperty("apksim.startActivity"), startIntent());
      } else {
        try {
          replay.restore(app, stack, controls);
        } catch (IllegalStateException | java.io.IOException e) {
          System.err.println("[apksim] replay: cannot start: " + e.getMessage());
          exit(2, "the replay could not start");
          return;  // exit halts the process; nothing below may run if it ever returns
        }
      }
    } catch (Throwable crash) {
      Crashes.mainThreadDied(crash);  // returns only with -Dapksim.crashes=log, and no activity started to keep running
      throw crash;
    }
    Timing.mark("activity-resumed");
    // (Not with --no-autofill: `apksim serve` instances must never sign anyone in with the owner's credentials.)
    autofill = Boolean.getBoolean("apksim.noAutofill") ? null
        : Autofill.load(Path.of(System.getProperty("apksim.cacheRoot")), System.getProperty("apksim.package"));

    ShadowLooper looper = shadowOf(Looper.getMainLooper());
    idleSleep = Boolean.parseBoolean(System.getProperty("apksim.idleSleep", "true"));
    wakeHandler = new android.os.Handler(Looper.getMainLooper());
    boolean nativeUptime = NativeUptime.enabled();
    if (nativeUptime) NativeUptime.catchUp(0);  // Application and first activity startup
    long lastInput = 0;
    long last = System.nanoTime();
    clockBaseMs = SystemClock.uptimeMillis();
    clockBaseNanos = last;
    FrameTimes.reset();  // a standby's JVM is older than the launch
    ShadowRealSleep.takeMainAdvancedMs();  // the standby's warm-up, or the app's start before the loop: real time
    firstFrame = true;
    NativeVsync.clock(clockBaseNanos, clockBaseMs);
    NativeVsync.loopStarts();
    boolean closed = false;
    long emptySince = 0;
    long exitAfterSettleMs = Long.getLong("apksim.exitAfterSettleMs", 0L);
    long exitAfterSettleAt = 0L;
    while (!closed) {
      try {
        lastThrown = null;
        lastThrownPkg = null;
        turnWakes = wakeCount.get();  // a wake from here on cuts this turn's idleWait short
        Watchdog.turn(firstFrame);  // the ANR watchdog: this thread answers (--anr-timeout)
        long framesAtTurnStart = frames;
        // Native consumers age MotionEvents on their own monotonic clock. Skip just the time the
        // loop cannot replay, leaving the normal catch-up interval for paced input and timers.
        if (nativeUptime && NativeUptime.catchUp(lastIdleSleepMs + MAX_CATCH_UP_MS)) {
          last = System.nanoTime() - (lastIdleSleepMs + MAX_CATCH_UP_MS) * 1_000_000L;
          ShadowRealSleep.takeMainAdvancedMs();
          FrameTimerClock.anchor(SystemClock.uptimeMillis(), last);
        }
        if (lastIdleSleepMs > 0) {
          // Catch the simulated clock up to the time elapsed in idleWait before input, TimeTick or `stats` reads it.
          last += ShadowRealSleep.takeMainAdvancedMs() * 1_000_000L;
          long catchMs = Math.min((System.nanoTime() - last) / 1_000_000L, lastIdleSleepMs + MAX_CATCH_UP_MS);
          lastIdleSleepMs = 0;
          if (catchMs > 0) {
            last += catchMs * 1_000_000L;
            looper.idleFor(Duration.ofMillis(catchMs));
          }
        }
        long start = System.nanoTime();
        // A menu handoff must interrupt scripted typing even while it has priority over window input.
        if (!SimWindow.isHeadless() && Control.port() != 0) {
          int request = SimWindow.nativeInputControl(Control.leases.menuState());
          if (request != 0 && Control.leases.window(request == 1)) cancelQueuedInput();
        }
        // About one event per 8 ms: a gesture needs time and looper turns between its events, or the app's
        // gesture detectors see no movement. Real mouse input rarely hits this limit.
        // A timed drag's move goes out once a vsync (moveDue): while one runs the loop turns at each vsync (pace), and the
        // move just before the vsync's frame is the one the frame shows, as a device consumes batched touch input in it.
        // Any other event 7 ms on, not 8: turns at vsyncs come 8.3 ms apart give or take a wakeup's jitter, and at 8 one
        // that came at 7.9 ms skipped its event (a fling's touch phase then missed vsyncs); idle turns are 2 ms polls,
        // which reach 8 ms either way.
        // A replayed event goes out at its recorded time, ahead of the spacing below (the recording kept its own).
        SimWindow.Event replayed = replay != null ? replay.next(!firstFrame, replaySide) : null;
        if (replayed != null || (OFF_VSYNC_FRAMES ? start - lastInput >= 8_000_000L
            : drag != null ? moveDue(start, lastInput, last) : start - lastInput >= 7_000_000L)) {
          boolean scripted = replayed != null || drag != null || !pendingScript.isEmpty();
          SimWindow.Event e = replayed != null ? replayed : nextInput(start, lastInput);
          if (replayed != null) committingRun = replayed.type() == SimWindow.CHAR ? replay.runHas(ch -> !hasMappedKey(keysOf(ch)), KEY_ANSWER_NANOS / 1_000_000) : null;
          if (e != null) {
            // A swipe's events carry the app time they were due (Drag.swipe), and it lifts with its final MOVE: a turn
            // of >40 ms made VelocityTracker see a stationary finger (#948). A drag holds on purpose.
            Drag swipe = replayed == null && drag != null && !drag.hold ? drag : null;
            lastInput = inputAt = start;
            if (scripted && cursorOn() && !TapSpots.on) SimWindow.cursor(e);  // show taps draws every finger itself
            if (e.type() == SimWindow.COMMAND) {
              menuCommand((int) e.x());
            } else if (e.type() == SimWindow.RESIZE) {
              FlightRecorder.input(e);
              controls.windowResized((int) e.x(), (int) e.y(), e.value() != 0);
            } else if (isBack(e) && controls.backClosesKeyboard()) {
              // Back put the software keyboard away; the app does not see it, but its IME insets change, so a replay
              // presses it too.
              FlightRecorder.input(e);
            } else if (!controls.hidden()) {
              closed = replayed != null ? dispatch(e, replay.at(), replay.history()) : swipe != null ? dispatch(e, swipe.at, swipe.missed)
                  : scripted ? dispatch(e) : dispatch(e, windowAt, windowMissed);
              if (swipe != null && swipe.arrived && drag == swipe && !closed) {
                SimWindow.Event up = nextInput(start, lastInput);
                if (cursorOn() && !TapSpots.on) SimWindow.cursor(up);
                closed = dispatch(up, swipe.at, List.of());
              }
            } else {
              closed = e.type() == SimWindow.CLOSE;
              hiddenTouch(e);
            }
          }
        }
        if (autofill != null) autofill.tick(Host::rootViews);
        controls.tick();
        if (DesktopIpc.active) DesktopServices.tick();
        recorder.tick(!firstFrame, frames + dev.apksim.video.VideoSurfaces.publishedCount());
        SlotDevice.tick();
        TimeTick.tick(app);
        if (!afterInput.isEmpty() && System.nanoTime() - afterInput.peek().since > AFTER_INPUT_NANOS) {
          pendingScript.removeFirstOccurrence(new SimWindow.Event(AFTER_INPUT, 0, 0, 0));
          AfterInput late = afterInput.poll();
          System.err.println("[apksim] " + late.cmd.args[0] + ": the input queued before it was not done after " + AFTER_INPUT_NANOS / 1_000_000_000L + " s, not waiting longer");
          if (editsText(late.cmd)) late.cmd.fail("error: earlier input did not finish");
          else answer(late.cmd);
        }
        if (LazySystemServices.isLoaded("alarm")) TimeZones.ShadowSimAlarmManager.fireWallClockAlarms();
        if (AppProcesses.on && !AppProcesses.other()) {
          AwayActivity front = awayTop();
          awayInFront = front != null;
          AwayCommands.inFront(front);
        }
        Control.Pending cmd;
        while ((cmd = heldQuery != null ? heldQuery : Control.QUEUE.poll()) != null) {
          if (cmd.client != null) {
            if (Control.leases.stale(cmd.client)) {
              heldQuery = null;
              cmd.fail("error: dropped by an input handoff");
              continue;
            }
            if (cmd.args[0].equals("claim")) {
              // Only a human takeover or release reaches the queue. A disconnected socket's
              // release can have lost a race with the Mac taking over.
              boolean take = cmd.args[1].equals("human");
              if (take || Control.leases.holding(cmd.client)) {
                Control.leases.handoff(cmd.client, take);
                cancelQueuedInput();
              }
              cmd.finish("ok");
              continue;
            }
          }
          // A query of a screen that builds its accessibility tree only once asked (Flutter's) waits for it, and what came after with it.
          heldQuery = LateTrees.reads(cmd.args) && !controls.hidden() && LateTrees.waking(rootViews(), !cmd.args[0].equals("autofill")) ? cmd : null;
          if (heldQuery != null) break;
          // Logged so a scripted session can be followed afterwards. Not each move of a drag (a browser sends one per
          // frame) or the redraws a stream asks for, and not what is typed (CommandLog).
          if (!(cmd.args[0].equals("touch") && cmd.args.length > 1 && cmd.args[1].equals("move")) && !cmd.args[0].equals("redraw") && !cmd.args[0].equals("vsync") && !(AppProcesses.on && cmd.args[0].equals("ui"))) System.err.printf("[apksim] control %tT %s%n", System.currentTimeMillis(), CommandLog.shown(cmd.args));
          if (cmd.args[0].equals("settle")) {
            // Answered later, from the loop, once the UI is quiet (or it gives up).
            Settle next;
            try {
              next = new Settle(cmd);
            } catch (NumberFormatException ex) {
              cmd.fail("error: usage: settle [MAX_MS] [QUIET_MS] [HORIZON_MS]: " + ex.getMessage());
              continue;
            }
            if (settle != null) settle.pending.fail("error: replaced by another settle");
            settle = next;
            continue;
          }
          if (cmd.args[0].equals("wait-tree")) {
            // In-process waypoint wait: waits until the accessibility tree changes and stabilizes (or settles / times out)
            // and returns `activity\x1dtree` in one round-trip, avoiding client-side ui-tree polling loops.
            long maxMs = 1500;
            try {
              if (cmd.args.length > 1) maxMs = Long.parseLong(cmd.args[1]);
            } catch (NumberFormatException ex) {
              cmd.fail("error: usage: wait-tree [MAX_MS]: " + ex.getMessage());
              continue;
            }
            if (waitTree != null) waitTree.pending.fail("error: replaced by another wait-tree");
            waitTree = new WaitTree(cmd, maxMs, focusedStack().isEmpty() ? "" : Nodes.tree(AccessibleWindows.reported(rootViews()), false));
            continue;
          }
          if (cmd.args[0].equals("wait")) {
            // Answered later, from the loop, once a frame shows the condition (or it gives up).
            WaitUntil next;
            try {
              next = new WaitUntil(cmd);
            } catch (IllegalArgumentException ex) {
              cmd.fail(ex.getMessage());
              continue;
            }
            if (waitUntil != null) waitUntil.pending.fail("error: replaced by another wait until");
            waitUntil = next;
            continue;
          }
          // Also behind an event this turn dispatched: what it posted runs below (Back on the root activity hides the app).
          if ((startsActivity(cmd.args) || editsText(cmd) || cmd.args[0].equals("tap-text") && awayInFront
              || cmd.args[0].equals("xr") && cmd.args.length > 1 && !cmd.args[1].equals("info")  // it moves what the input is meant for
              || AppProcesses.on && AppProcesses.other() && AwayCommands.theirs(cmd.args)) && (!pendingScript.isEmpty() || drag != null || lastInput == start)) {
            afterInput.add(new AfterInput(cmd, System.nanoTime()));
            pendingScript.add(new SimWindow.Event(AFTER_INPUT, 0, 0, 0));
            continue;
          }
          answer(cmd);
        }
        // Robolectric's looper clock moves in whole milliseconds and drops any fraction, so advance only
        // by whole milliseconds and leave the remainder for next time, or simulated time runs slow.
        // Time a main-thread SystemClock.sleep already gave the clock (ShadowRealSleep) is not given again.
        last += ShadowRealSleep.takeMainAdvancedMs() * 1_000_000L;
        turnNanos = System.nanoTime();
        long availableMs = (turnNanos - last) / 1_000_000;
        long nowMs = SystemClock.uptimeMillis();
        long stepMs = availableMs;
        boolean boosting = fastTransitionMs > 0 && !firstFrame && pendingScript.isEmpty() && drag == null;
        if (boosting) {
          List<View> preRoots = rootViews();
          if (vsyncWanted() || needsFrame(preRoots) || dueMessage(nowMs + 300) != null) {
            stepMs = Math.min(40L, fastTransitionMs);
            fastTransitionMs -= stepMs;
            last = System.nanoTime();
          } else {
            fastTransitionMs = 0;
            boosting = false;
          }
        }
        if (!boosting && vsyncWanted()) {
          if (frameAtNanos == 0 && !firstFrame && !OFF_VSYNC_FRAMES) {
            // A vsync asked for since the last frame ran (by input dispatched above, or a message): it waits for the
            // display's next one, as one asked for during a frame does (pace). Before, it ran at once: a timed drag's
            // moves go out every 8 ms of real time, out of step with the display, and drew ~165 frames a second.
            long at = followsDisplay() ? vsyncFrameAt(System.nanoTime()) : -1;
            if (at >= 0) frameAtNanos = at;
          }
          if (frameAtNanos != 0) {
            // Following the display: the frame waits for its vsync, then the clock catches up to now.
            if (turnNanos < frameAtNanos) stepMs = 0;
          } else if (effectiveGridHz() < 120 && !firstFrame) {
            // Under a frame rate cap the clock follows real time, and the Choreographer's frame delay (the cap's interval,
            // applyFrameDelay) spaces the frames: moving the clock only to the cap's grid lines froze uptime between
            // frames, so at 1 fps one turn jumped a second, running a tap's long-press timeout before its UP.
          } else {
            // Something is animating. Like a display's vsync, frames happen on a fixed grid, so while one
            // is wanted the clock moves only to grid lines: to the latest that has passed, dropping
            // any others, as a device does under load.
            // (On the 120 Hz grid: under a cap only the first frame comes here.)
            long passed = lineAtOrBefore(nowMs + availableMs, 120);
            stepMs = passed > nowMs ? passed - nowMs : 0;
            // The first frame does not wait for a grid line: nothing is on screen yet to keep in step with. The clock
            // runs up to one frame ahead of real time, and waits for it afterwards (last is then in the future).
            if (firstFrame && stepMs == 0) stepMs = lineAtOrBefore(nowMs, 120) + 1000 / 120 + 1 - nowMs;
          }
        }
        long looperStart = System.nanoTime(), recordedBefore = hw.recordNanos;
        long vsyncDue = ShadowChoreographer.getNextVsyncTimeNanos();
        if (!firstFrame && gridHz() < 120) {
          if (postInputFrames > 0 || fastTransitionMs > 0) ShadowChoreographer.setFrameDelay(Duration.ofMillis(1));
          else alignFrameDelay();
        }
        if (!boosting && availableMs > MAX_CATCH_UP_MS) {
          // Only leave stall debt for NativeUptime.catchUp when the native monotonic clock will actually absorb it;
          // if uptime is already ahead (for example after a fast transition), drop the excess normally.
          if (!nativeUptime || NativeUptime.lagMs() <= MAX_CATCH_UP_MS) {
            last += (availableMs - MAX_CATCH_UP_MS) * 1_000_000;
          }
          stepMs = Math.min(stepMs, MAX_CATCH_UP_MS);
        }
        // A worker can start a timer midway through idleFor or a draw. Its deadline must include
        // time since the last clock advance. Rebase after dropped time and fast transitions.
        FrameTimerClock.anchor(nowMs + (boosting ? stepMs : 0), last);
        // The vsync native code asked for (NativeVsync), before this turn: at the display's, or on its line of the grid.
        // Known before the clock moves, so that what its windows queued is shown by the frame this turn draws.
        boolean nativeVsync = NativeVsync.wanted() && (frameAtNanos != 0 ? turnNanos >= frameAtNanos
            : nowMs + Math.max(0, stepMs) >= NativeVsync.dueMs());
        long displayVsync = frameAtNanos == 0 ? 0 : frameAtNanos - VSYNC_SLACK_NANOS;
        if (nativeVsync) NativeVsync.latch(nowMs + Math.max(0, stepMs));
        if (stepMs > 0) {
          if (!boosting) last += stepMs * 1_000_000;
          looper.idleFor(Duration.ofMillis(stepMs));
        } else {
          looper.idle();
        }
        NativeVsync.clock(last, SystemClock.uptimeMillis());
        looperNanos += System.nanoTime() - looperStart - (hw.recordNanos - recordedBefore);  // recordIfRunning's part
        updateActivityStack();
        pendingGuide = null;  // an unmatched PiP request (e.g. on Home) cannot pin a later Settings visit
        // Something started the app (perhaps an activity that is gone already): from here on it is as any launch.
        if (background && !AppInfo.noActivity() && (!stack.isEmpty() || lastFinished != null)) {
          background = false;
          emptySince = 0;
        }
        if (focusedStack().isEmpty() && (controls.hidden() || !controls.away())) {
          if (nativeVsync) NativeVsync.callbacks(vsyncNanos(displayVsync, last));
          if (events != null) events.sample(null, List.of());
          if (Inspect.wanted()) Inspect.serve(rootViews(), false, false, 0, w, h, null);  // answered, with no windows
          // The last activity finished. A device's process lingers, and a hand-off that finished first may start the
          // next activity from a posted message or a coroutine: the app runs on for a moment before apksim ends.
          if (emptySince == 0) emptySince = System.nanoTime();
          boolean lingered = System.nanoTime() - emptySince >= Exits.LINGER_MS * 1_000_000L;
          if ((background || lingered) && !controls.away() && DeviceControls.launcher()) {
            controls.showHome();  // the process stays, behind the device's own screens
            continue;
          }
          if (!background) {
            if (lingered && !DeviceControls.launcher()) break;
            pace(last, false);
            continue;
          }
          if (lastFinished != null && AppInfo.noActivity()) {
            lastFinished = null;
            if (SystemLink.linked()) SystemLink.send("empty");
          }
          // Started with no activity (--no-activity), it is a process a device keeps for its services and providers:
          // it stays, before its first activity and after its last, until it is told to quit. Nothing on screen is
          // the state it is in, not a moment between two activities: a `settle` or a `wait-tree` is answered as for
          // an app with no window, and it sleeps until a message is due or something arrives (idleWait), where the
          // moment's 2 ms poll would go on for as long as it runs.
          if (settle != null) {
            settle.pending.finish("none");
            settle = null;
          }
          if (waitTree != null) {
            waitTree.pending.finish("none");
            waitTree = null;
          }
          if (waitUntil != null && waitUntil.check(List.of(), frames, controls.hidden(), w, h)) waitUntil = null;
          boolean nothing = drag == null && pendingScript.isEmpty() && !SimWindow.holdsEvent() && Control.QUEUE.isEmpty() && heldQuery == null && !Inspect.wanted()
              && System.nanoTime() - lastInput > IDLE_AFTER_INPUT_NANOS;
          memory.tick(nothing, false, hw);
          pace(last, idleSleep && nothing);
          continue;
        }
        emptySince = 0;
        lastFinished = null;  // only the exit line needs it, once nothing is left
        List<View> roots = rootViews();
        hideLateWindows(roots);  // before anything draws or takes input this turn
        syncWindowPositions(roots);
        if (Device.glassesConnected) {
          List<View> there = Glasses.windows();
          syncWindowPositions(there);
          Glasses.frame(there, hw);
        }
        // A frame is drawn at a vsync (the Choreographer's, which this turn ran) or when none is pending (a window dirtied
        // outside a traversal: a TextureView's picture). Not on a turn between: input dispatched at a turn's start
        // dirties the window at once, and drawing it then drew a frame the pending vsync drew again (a slow drag drew
        // ~170 frames a second at 120 Hz, the rest replaced before the display showed them), as a device never does:
        // its input is handled in the vsync's frame.
        boolean ranVsync = nativeVsync || vsyncDue != 0 && SystemClock.uptimeMillis() * 1_000_000L >= vsyncDue;
        if (ranVsync && dev.apksim.trace.PerfettoTracer.enabled) {
          dev.apksim.trace.PerfettoTracer.instant(null, "apksim", "Host.vsync");
        }
        boolean waits = firstFrame && awaitsPicture();
        boolean offVsync = (!firstFrame || waits) && !ranVsync && vsyncWanted();
        // Its display vsync is used: the next vsync asked for waits for the display's next one (above).
        if (ranVsync && !OFF_VSYNC_FRAMES) frameAtNanos = 0;
        boolean want = !controls.hidden() && (waits ? asksOver(roots) && capAllowsFrame() : firstFrame ? laidOut(roots) : needsFrame(roots) && capAllowsFrame());
        if (want && offVsync && !OFF_VSYNC_FRAMES) heldForVsync++;
        else if (want) {
          if (offVsync) offVsyncFrames++;
          render(roots);
          if (firstFrame && !waits) {
            firstFrame = false;
            AppClasses.onFirstFrame();
            // A service may have used its startup trim before loading any UI. Give the first screen
            // the usual one idle trim too, without repeating it on subsequent switches.
            memory.firstIdleDone = false;
            ProfileRecorder.firstFrame();
            applyFrameDelay(false);
            Timing.mark("first-frame");
            EngineHint.firstFrame();
            Standby.spawnNextSoon();
            NativeMemory.start();
            String shot = System.getProperty("apksim.screenshot");
            if (shot != null) saveFrame(shot, false, false);
            if (Boolean.getBoolean("apksim.exitAfterFirstFrame")) {
              Timing.done();
              exit(0, "--exit-after-first-frame");
            }
            if (exitAfterSettleMs > 0) {
              exitAfterSettleAt = System.nanoTime() + exitAfterSettleMs * 1_000_000L;
            }
          }
        }
        // After the frame: native code may draw its own next one right here.
        if (nativeVsync) NativeVsync.callbacks(vsyncNanos(displayVsync, last));
        if (exitAfterSettleAt != 0L && System.nanoTime() >= exitAfterSettleAt) {
          Timing.done();
          exit(0, "apksim.exitAfterSettleMs");
        }
        // A `ui tree` asked for from the control channel is captured here, after this turn's frame: the main thread has
        // the rest of the frame interval for it (Inspect).
        if (Inspect.wanted() && AppProcesses.on && awayTop() != null) {
          Inspect.moved();
        } else if (Inspect.wanted()) {
          Activity top = focusedActivity();
          Inspect.serve(roots, frames != framesAtTurnStart, !firstFrame && vsyncWanted(),
              System.nanoTime() - looperStart, w, h, top == null ? null : AwayActivity.className(top));
        }
        if (events != null) events.sample(focusedActivity(), roots);
        if (AppProcesses.on && AppProcesses.other() && (!vsyncWanted() || System.nanoTime() - barsCheckedNanos > 50_000_000L)) {
          barsCheckedNanos = System.nanoTime();
          AwayActivities.bars(roots);
        }
        if (settle != null) settle.roots = roots;
        if (settle != null && settle.check(firstFrame ? "no first frame yet" : busy(looper, roots),
            !firstFrame && pendingScript.isEmpty() && drag == null,
            looper.isIdle() && !anyNeedsLayout(roots))) settle = null;
        if (waitTree != null && !awaits(waitTree.pending, waitTree::left, waitTree.deadline) && waitTree.check(roots,
            !firstFrame && pendingScript.isEmpty() && drag == null,
            looper.isIdle() && !anyNeedsLayout(roots))) waitTree = null;
        if (waitUntil != null && !awaits(waitUntil.pending, waitUntil::left, waitUntil.deadline()) && waitUntil.check(roots, frames, controls.hidden(), w, h)) waitUntil = null;
        // Nothing to do until a message is due or something arrives: sleep (idleWait) rather than poll every 2 ms.
        boolean still = !firstFrame && settle == null && waitTree == null && drag == null && pendingScript.isEmpty()
            && !SimWindow.holdsEvent() && System.nanoTime() - lastInput > IDLE_AFTER_INPUT_NANOS && Control.QUEUE.isEmpty() && heldQuery == null && !Inspect.wanted()
            && (controls.hidden() || !needsFrame(roots));
        // A replay's journal has its next event due at a time of its own, which idleWait does not know: no idle sleep
        // until it is done (a sleep of up to IDLE_SLEEP_MAX_MS would delay events recorded closer together than that).
        boolean quiet = idleSleep && still && exitAfterSettleAt == 0L && (replay == null || replay.done());  // -Dapksim.idleSleep=false: the 2 ms poll, but Host.Memory still sees stillness
        // Not a turn that drew or has a frame coming: render() has cleared the dirty flags quiet reads, so a screen that
        // animates without input would otherwise count as still.
        memory.tick(still && frames == framesAtTurnStart && !vsyncWanted(), firstFrame, hw);
        if (!firstFrame || waits || ShadowChoreographer.getNextVsyncTimeNanos() == 0) pace(last, quiet);
      } catch (Throwable crash) {
        Throwable unwrapped = unwrapCrash(crash);
        String activePkg = lastThrown == unwrapped ? lastThrownPkg : null;
        lastThrown = null;
        lastThrownPkg = null;
        if (desktop != null) {
          String pkg;
          if (activePkg != null) {
            String[] attr = new String[1];
            DesktopIpc.withPackage(activePkg, () -> {
              attr[0] = DesktopCrash.attribute(Thread.currentThread(), unwrapped);
            });
            pkg = attr[0];
          } else {
            pkg = DesktopCrash.attribute(Thread.currentThread(), unwrapped);
          }
          if (pkg != null) {
            containDesktopCrash(pkg, Thread.currentThread(), unwrapped, false);
            NativeVsync.turnThrew();
            continue;
          }
        }
        // App code (a posted Runnable, input, a lifecycle callback, a draw) threw out of the main looper: on a
        // device the main thread dies with it (Crashes). Returns only with -Dapksim.crashes=log.
        Crashes.mainThreadDied(crash);
        NativeVsync.turnThrew();
      }
    }
    int lost = closed ? 0 : AwayActivity.status(lastFinished);
    if (lost != 0) exit(lost, AwayActivity.lost(lastFinished));
    exit(0, closed ? "the window was closed (or Cmd+Q)" : Exits.lastActivityFinished(lastFinished));
  }

  /** Runs a control command and answers its client. */
  private void answer(Control.Pending cmd) {
    AwayActivity a = AppProcesses.on && AwayCommands.theirs(cmd.args) ? awayTop() : null;
    if (a != null) {
      AwayCommands.Answer to = finishes(cmd);
      if (cmd.args[0].equals("backgesture") && cmd.args.length > 1) {
        if (cmd.args[1].equals("commit")) FlightRecorder.input(new SimWindow.Event(SimWindow.BACK, 0, 0, 0));  // as backGesture does
        // Only this process knows what is below it.
        if (cmd.args[1].equals("start")) to = (reply, failed) -> finishes(cmd).is(reply.replaceFirst("^target=(home|activity) ", "target=" + (stack.size() <= 1 ? "home" : "activity") + " "), failed);
      }
      AwayCommands.ask(a, cmd, cmd.args, to, AwayCommands.acts(cmd.args) ? () -> cmd.fail("error: the screen changed before it was done") : () -> answer(cmd));
      return;
    }
    String reply;
    boolean hostOwned = Watchdog.hostOwned(cmd.args[0]);
    if (hostOwned) Watchdog.hold();
    boolean plugin = cmd.args[0].equals("plugin");  // it may only ask something: the app stays stopped unless it starts an activity (below)
    if (startsActivity(cmd.args) && !plugin || cmd.args[0].equals("restart")) Updates.stopAsked = false;
    try {
      if (cmd instanceof ArtemisHelper.Edit edit) {
        try {
          if (edit.apply()) cmd.finish("ok");
          else cmd.fail("error: cannot edit the focused editor");
        } catch (Crashes.AppCrash crash) {
          throw crash;
        } catch (RuntimeException ex) {
          cmd.fail("error: cannot edit the focused editor");  // a provider may include the text in its exception
        }
        return;
      }
      if (cmd.args[0].equals("replace64")) {
        beginReplacement(cmd);  // answers after dispatch, or at the first change of editor
        return;
      }
      reply = cmd instanceof RawScreencap shot && copyDisplay(shot) ? "ok" : run(cmd);
    } catch (Crashes.AppCrash crash) {
      // App code threw in a transition the command ran: a crash, as on a device (below). Answered first, so the
      // client sees why (and, with -Dapksim.crashes=log, is not left waiting).
      cmd.fail("error: app crashed: " + crash.getCause());
      throw crash;
    } catch (Exception ex) {
      // A bad command (or one the framework rejects) is an answer, not a crash of the app.
      ex.printStackTrace();
      cmd.fail("error: " + ex);
      return;
    } finally {
      if (hostOwned) Watchdog.release();
      if (plugin && shadowOf(app).peekNextStartedActivityForResult() != null) Updates.stopAsked = false;
    }
    if (Answers.isFailed(reply)) cmd.fail(reply);
    else cmd.finish(reply);
  }

  // ---------------------------------------------------------------- settle: the idle signal for screenshots

  /** A query waiting for a view's first accessibility tree (LateTrees), if any. Main thread only. */
  private Control.Pending heldQuery;

  /** The `settle` waiting for the UI to go quiet, if any. Main thread only. */
  private Settle settle;

  /** The `wait-tree` waiting for a post-tap UI transition, if any. Main thread only. */
  private WaitTree waitTree;

  /** The `wait until` waiting for a node to show or go, if any. Main thread only. */
  private WaitUntil waitUntil;

  private final class WaitTree {
    final Control.Pending pending;
    final long started = System.nanoTime();
    final long deadline;
    final String initialBody;
    long lastCheck = 0;
    long lastFrameChecked = -1;
    String lastChangedBody = null;
    long changedAt = 0;

    WaitTree(Control.Pending pending, long maxMs, String initialBody) {
      this.pending = pending;
      this.deadline = started + maxMs * 1_000_000L;
      this.initialBody = initialBody;
    }

    /** The command for the time that is left. */
    String[] left() {
      return new String[] {"wait-tree", String.valueOf(Math.max(1, (deadline - System.nanoTime()) / 1_000_000))};
    }

    boolean check(List<View> roots, boolean inputDone, boolean layoutIdle) {
      long now = System.nanoTime();
      if (now >= deadline) {
        return reply(roots);
      }
      if (!inputDone) return false;
      // Only sample when layout is idle and either a new frame rendered or 16 ms elapsed since last check.
      if (!layoutIdle) return false;
      if (lastCheck != 0 && frames == lastFrameChecked && (now - lastCheck) < 16_000_000L) return false;
      lastCheck = now;
      lastFrameChecked = frames;
      if (focusedStack().isEmpty()) {
        pending.finish("none");
        return true;
      }
      if (!controls.hidden() && LateTrees.waking(roots)) return false;  // of a screen that came after the command
      boolean quietVsync = !vsyncWanted();
      String body = Nodes.tree(AccessibleWindows.reported(roots), false);
      if (!body.equals(initialBody)) {
        // When no animation frame is pending and layout is idle, the transition is already settled.
        if (quietVsync) {
          return finishWith(body);
        }
        if (body.equals(lastChangedBody) && (now - changedAt) >= 20_000_000L) {
          return finishWith(body);
        }
        if (!body.equals(lastChangedBody)) {
          lastChangedBody = body;
          changedAt = now;
        }
        return false;
      }
      // If UI never changed and layout + vsync are idle after 35 ms (or 75 ms if animating), return current tree.
      long idleLimit = quietVsync ? 35_000_000L : 75_000_000L;
      if ((now - started) >= idleLimit) {
        return finishWith(body);
      }
      return false;
    }

    private boolean reply(List<View> roots) {
      if (focusedStack().isEmpty()) {
        pending.finish("none");
        return true;
      }
      return finishWith(Nodes.tree(AccessibleWindows.reported(roots), false));
    }

    private boolean finishWith(String body) {
      String act = AwayActivity.className(focusedActivity());
      keepSettledTree(Inspect.rev(), act, body);
      pending.finish(act + "\u001d" + body);
      return true;
    }
  }

  /**
   * `settle [MAX_MS] [QUIET_MS] [HORIZON_MS]`: answers once the UI has been quiet for QUIET_MS (default 200) of real
   * time, no frame rendered meanwhile, or with an error after MAX_MS (default 10000) saying what was still busy.
   * Quiet: see {@link #busy}. Messages due later than HORIZON_MS (default 1000) of simulated time do not count, so a
   * 5 s auto-dismiss does not hold a screenshot up. docs/snapshots.md.
   */
  private final class Settle {
    final Control.Pending pending;
    final long start = System.nanoTime();
    final long maxNanos;
    final long quietNanos;
    final long horizonMs;
    /** Optional tree-stability fast exit for endlessly animating screens (`settle MAX QUIET HORIZON tree TREE_MS`). */
    final long treeQuietNanos;
    long startFrames = frames;
    long quietSince;
    long framesAtQuiet;
    long lastTreeSampleNanos;
    long lastTreeSampleFrames = -1;
    /** What Inspect's revision had beside the frames at the sample: more now, and a view has changed its tree since. */
    long lastTreeSampleChanges;
    long treeStableSince;
    String lastTreeAct;
    String lastTreeBody;
    String lastTreeSig;
    String reason = "";
    /** Uptime (ms) from which a vsync has been pending with no frame drawn, 0 when none is (issue 612). */
    long vsyncIdleSince;
    long vsyncIdleFrames;
    /** A frame loop that draws nothing was ignored (HORIZON_MS of pending vsyncs, no frame): said in the answer. */
    boolean idleFrameLoop;
    /** The windows of the last loop turn, to name what wants a frame when the answer is given. */
    List<View> roots = List.of();
    /** The activity in front, another process's, once that one is quiet: only its last picture may still have to be drawn. */
    AwayActivity quiet;
    /** {@link #inputAt} as that process was asked: with input since, it is asked again. */
    long quietInput;
    /** What that process said beside the time. */
    String theirs = "";
    boolean answered;

    Settle(Control.Pending p) {
      pending = p;
      String[] a = p.args;
      maxNanos = (a.length > 1 ? Long.parseLong(a[1]) : 10_000) * 1_000_000L;
      quietNanos = (a.length > 2 ? Long.parseLong(a[2]) : 200) * 1_000_000L;
      horizonMs = a.length > 3 ? Long.parseLong(a[3]) : 1000;
      treeQuietNanos = (a.length > 4 && a[4].equals("tree"))
          ? (a.length > 5 ? Long.parseLong(a[5]) : 150) * 1_000_000L : 0L;
    }

    /** Called every loop turn with what keeps the UI busy (null when nothing does); true once answered. */
    boolean check(String busy, boolean inputDone, boolean layoutIdle) {
      long now = System.nanoTime();
      if (AppProcesses.on) {
        if (answered) return true;
        AwayActivity a = controls.hidden() ? null : awayTop();
        if (a != quiet || inputAt != quietInput) quiet = null;
        if (a != null && quiet == null) {
          if (AwayCommands.has(pending)) {
            if (now - start < maxNanos + AWAY_LATE_NANOS) return false;
            AwayCommands.late(pending);
            return true;
          }
          if (inputDone && a.drawn()) {
            askAway(a, now);
            return false;
          }
          if (busy == null) busy = "the activity's process has not drawn it yet";
        }
      }
      if (busy == null && quietSince != 0 && frames != framesAtQuiet) busy = "a frame was drawn";
      if (busy != null) {
        reason = busy;
        quietSince = 0;
        if (treeQuietNanos > 0) {
          if (!inputDone) {
            // While input/drag is still running, keep resetting so we wait for post-input frames and stability.
            startFrames = frames;
            lastTreeSig = null;
            lastTreeSampleFrames = -1;
            treeStableSince = 0;
          } else if (frames > startFrames && (FRAME_WANTED.equals(busy) || "a window needs drawing".equals(busy))) {
            // Only re-walk Nodes.tree when a new frame has rendered since the last sample (or on the first sample).
            // Finite delayed messages (e.g. a one-shot Handler post) are left to finish normally so static screens
            // still report settled=true.
            boolean needSample = lastTreeSig == null || (frames != lastTreeSampleFrames && now - lastTreeSampleNanos >= 20_000_000L);
            if (needSample) {
              lastTreeSampleNanos = now;
              lastTreeSampleFrames = frames;
              lastTreeSampleChanges = Inspect.rev() - frames;
              Activity focused = focusedActivity();
              String act = focused == null ? "none" : AwayActivity.className(focused);
              String body = Nodes.tree(AccessibleWindows.reported(roots), false);
              String sig = act + "\n" + body;
              if (sig.equals(lastTreeSig)) {
                lastTreeAct = act;
                lastTreeBody = body;
              } else {
                lastTreeAct = act;
                lastTreeBody = body;
                lastTreeSig = sig;
                treeStableSince = now;
              }
            }
            if (lastTreeSig != null && layoutIdle && now - treeStableSince >= treeQuietNanos
                && (frames == lastTreeSampleFrames || now - lastTreeSampleNanos < 20_000_000L) && rastered()) {
              keepSettledTree(Inspect.rev() - frames == lastTreeSampleChanges ? Inspect.rev() : -1, lastTreeAct, lastTreeBody);
              settledTreeNanos = lastTreeSampleNanos;
              pending.fail("error: not settled after " + (now - start) / 1_000_000 + " ms (tree stable): " + busy);
              return true;
            }
          }
        }
      } else if (quietSince == 0) {
        quietSince = now;
        framesAtQuiet = frames;
      } else if (now - quietSince >= (quiet != null ? Math.min(quietNanos, 20_000_000L) : quietNanos) && rastered()) {
        pending.finish("settled in " + (now - start) / 1_000_000 + " ms"
            + (idleFrameLoop ? " (a frame loop runs that draws nothing: a Compose Popup polling its position, say)" : "") + (quiet != null ? theirs : "") + (controls.hidden() ? " (app in background: `resume` brings it back)" : ""));
        return true;
      }
      if (now - start > maxNanos) {
        // Nothing was busy, but the quiet window did not fit before MAX_MS: say so rather than an empty reason.
        String why = FRAME_WANTED.equals(reason) ? reason + frameWantedBy(roots) : !reason.isEmpty() ? reason : "quiet for " + (quietSince == 0 ? 0 : (now - quietSince) / 1_000_000)
            + " of " + quietNanos / 1_000_000 + " ms";
        pending.fail("error: not settled after " + (now - start) / 1_000_000 + " ms: " + why
            + (controls.hidden() ? " (app in background: `resume` brings it back)" : ""));
        return true;
      }
      return false;
    }

    /** Once the last frame's raster has finished, as {@code shot} reads it: false while that is still to reach the app's default process. */
    private boolean rastered() {
      if (!rasterDirty) hw.withLatestFrame(b -> {});
      return !AppProcesses.on || !AppProcesses.other() || !AwayActivities.sending();
    }

    /** {@code settle} for the time that is left, by the process whose activity is in front. */
    private void askAway(AwayActivity a, long now) {
      quietSince = 0;
      quietInput = inputAt;
      String[] args = pending.args.length > 1 ? pending.args.clone() : new String[2];
      args[0] = "settle";
      args[1] = String.valueOf(Math.max(1, (maxNanos - (now - start)) / 1_000_000));
      AwayCommands.ask(a, pending, args, (reply, failed) -> {
        if (failed) {
          pending.fail(reply);
          answered = true;
          return;
        }
        quiet = a;
        int note = reply.indexOf(" (");
        theirs = note < 0 ? "" : reply.substring(note);
      }, () -> {});
    }
  }

  /** How long after its time a waiting command that another process has still gets that one's own answer, which says what it waited for. */
  private static final long AWAY_LATE_NANOS = 2_000_000_000L;

  /** Whether another process, whose activity is in front, has the waiting command P: it is told ARGS, with the time that is left until DEADLINE. */
  private boolean awaits(Control.Pending p, java.util.function.Supplier<String[]> args, long deadline) {
    if (!AppProcesses.on || AppProcesses.other()) return false;
    long over = System.nanoTime() - deadline;
    if (AwayCommands.has(p)) {
      if (over < AWAY_LATE_NANOS) return true;
      AwayCommands.late(p);
      if (waitTree != null && waitTree.pending == p) waitTree = null;
      if (waitUntil != null && waitUntil.pending == p) waitUntil = null;
      return true;
    }
    AwayActivity a = controls.hidden() ? null : awayTop();
    if (a == null) return false;
    if (over < 0 && (!pendingScript.isEmpty() || drag != null)) return true;  // it goes there behind the input, unless that outlasts it
    AwayCommands.ask(a, p, args.get(), (reply, failed) -> {
      finishes(p).is(waitUntil != null && waitUntil.pending == p ? waitUntil.whole(reply) : reply, failed);
      if (waitTree != null && waitTree.pending == p) waitTree = null;
      if (waitUntil != null && waitUntil.pending == p) waitUntil = null;
    }, () -> {});
    return true;
  }

  private static AwayCommands.Answer finishes(Control.Pending p) {
    return (reply, failed) -> {
      if (failed) p.fail(reply);
      else p.finish(reply);
    };
  }

  private static boolean anyNeedsLayout(List<View> roots) {
    for (View r : roots) {
      if (HwRenderer.drawn(r) && r.isLayoutRequested()) return true;
    }
    return false;
  }

  private static final String FRAME_WANTED = "a frame is wanted";

  /** Something no message or vsync shows yet but whose picture is coming (a WebView's page, webview/Mac), or null. */
  public static volatile String drawingElsewhere;

  /** A view has been asked what it shows and has not answered (a WebView's page): UiAutomator's waits give it real time. */
  public static volatile boolean tellingElsewhere;

  /** What a view says of itself has changed, with no frame to show for it (a WebView's page, webview/PageTree). */
  public static void treeChanged() {
    Inspect.bump();
  }

  /** What keeps the UI from being quiet for a screenshot, or null. */
  private String busy(ShadowLooper looper, List<View> roots) {
    if (drawingElsewhere != null) return drawingElsewhere;
    if (AppProcesses.on && AppProcesses.other() && AwayActivities.sending()) return "its picture is on the way to the app's default process";
    if (!pendingScript.isEmpty() || drag != null) return "input queued";
    if (vsyncWanted()) {
      // A vsync pending is a frame wanted, unless vsyncs have kept coming for HORIZON_MS without drawing anything: a
      // loop that asks every frame and draws nothing (Compose's Popup polls its anchor's position; a device renders
      // 0 frames there too). A dirty window or a pending layout is still checked below (issue 612). An animation
      // that draws resets the count; one whose start is more than HORIZON_MS away counts as quiet, as a due message does.
      long up = SystemClock.uptimeMillis();
      if (settle.vsyncIdleSince == 0 || frames != settle.vsyncIdleFrames) {
        settle.vsyncIdleSince = up;
        settle.vsyncIdleFrames = frames;
        settle.idleFrameLoop = false;
      }
      if (up - settle.vsyncIdleSince < Math.max(1, settle.horizonMs)) return FRAME_WANTED;
      settle.idleFrameLoop = true;
    } else {
      settle.vsyncIdleSince = 0;
      settle.idleFrameLoop = false;
    }
    // Behind the home screen nothing is drawn (the loop makes no frames), so a window that differs from the last
    // frame's would stay "needing drawing" until a `resume` (issue 489).
    if (!controls.hidden() && needsFrame(roots)) return "a window needs drawing";
    for (View r : roots) {
      if (HwRenderer.drawn(r) && r.isLayoutRequested()) return "a window needs layout (" + r.getClass().getSimpleName() + ")";
    }
    if (!looper.isIdle()) return "the main looper has messages due";
    String due = dueMessage(SystemClock.uptimeMillis() + settle.horizonMs);
    if (due != null) return "a message is due: " + due;
    return LazySystemServices.isLoaded("alarm") && TimeZones.ShadowSimAlarmManager.wallClockAlarmWithin(settle.horizonMs)
        ? "an alarm is due" : null;
  }

  /**
   * What asks for the next frame, as far as it can be named, for `settle`'s answer: an indeterminate ProgressBar
   * spinning on a shown window, else the running animators (AnimationHandler's callbacks); "" when neither is found
   * (a View animation, a Scroller, Compose's frame clock). What is named may be one of several asking. Called once,
   * when a `settle` gives up.
   */
  private static String frameWantedBy(List<View> roots) {
    StringBuilder spinners = new StringBuilder();
    for (View r : roots) {
      if (r.isShown()) spinners(r, spinners);
    }
    if (spinners.length() > 0) return ": a spinning ProgressBar" + spinners;
    try {
      List<?> callbacks = ReflectionHelpers.getField(android.animation.AnimationHandler.getInstance(), "mAnimationCallbacks");
      java.util.Map<String, Integer> kinds = new java.util.TreeMap<>();
      for (Object c : callbacks) {
        if (c == null) continue;
        String kind = c.getClass().getSimpleName();
        if (c instanceof android.animation.ObjectAnimator o && o.getTarget() != null) {
          kind += " on " + o.getTarget().getClass().getSimpleName() + (o.getPropertyName() == null ? "" : "." + o.getPropertyName());
        }
        kinds.merge(kind, 1, Integer::sum);
      }
      if (kinds.isEmpty()) return "";
      StringBuilder b = new StringBuilder(": animators running:");
      kinds.forEach((k, n) -> b.append(' ').append(k).append(n > 1 ? " x" + n : "").append(','));
      b.setLength(b.length() - 1);
      return b.toString();
    } catch (RuntimeException e) {
      return "";
    }
  }

  private static void spinners(View v, StringBuilder out) {
    if (v.getVisibility() != View.VISIBLE) return;
    if (v instanceof android.widget.ProgressBar p && p.isIndeterminate()
        && p.getIndeterminateDrawable() instanceof android.graphics.drawable.Animatable a && a.isRunning()) {
      String id = "";
      int viewId = p.getId();
      if (Nodes.isResourceId(viewId)) {
        try {
          id = "#" + p.getResources().getResourceEntryName(viewId);
        } catch (RuntimeException e) {
          // an id with no name
        }
      }
      int[] at = new int[2];
      p.getLocationOnScreen(at);
      out.append(' ').append(id.isEmpty() ? "" : id + " ").append("at ").append(at[0]).append(',').append(at[1]);
    } else if (v instanceof ViewGroup g) {
      for (int i = 0; i < g.getChildCount(); i++) spinners(g.getChildAt(i), out);
    }
  }

  /**
   * The first message on the main queue due by [until] (uptime ms) that can change what is on screen, described, or
   * null. Some that never draw are skipped: ViewRootImpl's MSG_TOUCH_BOOST_TIMEOUT (39) and
   * MSG_CHECK_INVALIDATION_IDLE (40), frame-rate bookkeeping that reposts itself for a few seconds after touches and
   * drawing, and AnimationHandler's pauser, which pauses the animators of windows no longer visible a second after one
   * goes (every `restart`), and a focused EditText's caret blink (Editor$Blink, every 500 ms),
   * and what looks for a change that would post its own (WearSystemComplications).
   */
  private static String dueMessage(long until) {
    try {
      android.os.Message m = ReflectionHelpers.getField(Looper.getMainLooper().getQueue(), "mMessages");
      long now = SystemClock.uptimeMillis();
      for (; m != null && m.getWhen() <= until; m = ReflectionHelpers.getField(m, "next")) {
        android.os.Handler target = m.getTarget();
        String handler = target == null ? "" : target.getClass().getName();
        if (m.getCallback() instanceof Sensors.Tick) continue;  // a sensor's tick: the next event, not work that changes the screen
        // A focused EditText's caret blink (every 500 ms): it redraws the caret alone, and counting it kept `settle` from
        // ever answering on a screen with a focused field (issue 479). Espresso counts the main looper idle despite it too.
        if (m.getCallback() != null && m.getCallback().getClass().getName().equals("android.widget.Editor$Blink")) continue;
        // A watch face's battery or notifications, looked at each second. By its name: that class is only for watch faces.
        if (m.getCallback() != null && m.getCallback().getClass().getName().equals("dev.apksim.WearSystemComplications$Look")) continue;
        // AndroidX ProfileInstaller posts a delayed (~5 s) background write at startup; it never draws anything.
        if (m.getCallback() != null && m.getCallback().getClass().getName().startsWith("androidx.profileinstaller.ProfileInstallerInitializer")) continue;
        if ((m.what == 39 || m.what == 40) && handler.equals("android.view.ViewRootImpl$ViewRootHandler")) continue;
        if (m.what == 2 && handler.equals("android.view.Choreographer$FrameHandler") && m.obj != null
            && m.obj.getClass().getName().startsWith("android.animation.AnimationHandler$$Lambda")) continue;
        Object cb = m.getCallback();
        return "in " + (m.getWhen() - now) + " ms, " + (target == null ? "barrier" : target.getClass().getName())
            + (cb == null ? " what=" + m.what : " " + cb.getClass().getName()) + (m.obj == null ? "" : " " + m.obj.getClass().getName());
      }
      return null;
    } catch (RuntimeException e) {
      return "unreadable queue: " + e;
    }
  }

  /** The sign-in for this app (`work/autofill`, or `autofill fill`'s), or null: none saved, or --no-autofill. */
  private Autofill autofill;

  /**
   * `restart [URL]`: every activity finished and destroyed (ViewModels cleared), then the start activity (--activity,
   * else the launcher one) started again with no saved state, or with URL the app's activity for that ACTION_VIEW intent. App statics, the
   * Application and data persist. Screenshot tests start every screen this way, so none sees what another left.
   */
  private String restart(String url) throws Exception {
    String pkg = System.getProperty("apksim.package");
    // Started with no activity (--no-activity), it has none to start again: only a URL names one.
    if (url == null && System.getProperty("apksim.startActivity") == null) {
      return Answers.failed("error: " + (AppInfo.noActivity() ? "the app was started with no activity (--no-activity)" : "the installed build has no launcher activity")
          + ": restart URL starts the one that handles URL");
    }
    Intent intent = url == null ? startIntent() : null;
    if (url != null) {
      // Resolved first: with no activity left the process would end.
      intent = DeviceControls.link(app, url);
      if (intent == null) return Answers.failed("error: no activity in " + pkg + " handles " + url);
    }
    String name = intent.getComponent().getClassName();
    controls.show();
    while (nextStart() != null) {
      // Starts not yet acted on belong to the activities being dropped.
    }
    Crashes.app(() -> {
      if (desktop != null) {
        desktop.destroyGuests();
        controls.desktop = desktop = null;
      }
      while (!stack.isEmpty()) {
        ActivityController<? extends Activity> done = stack.pop();
        moveTo(done, 0);
        destroyActivity(done);
      }
    });
    if (Device.glassesConnected) Glasses.empty(null);
    if (onRestart != null) onRestart.run();
    controls.results().clear();
    controls.permissions().clear();
    if (replacement != null) endReplacement().fail("error: dropped by a restart");
    clearScript();
    for (AfterInput a; (a = afterInput.poll()) != null; ) a.cmd.fail("error: dropped by a restart");
    drags.clear();
    drag = null;
    forgetTouch();
    intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
    // -Dapksim.deps: the old stack's teardown is not the new screen's (docs/crawl-deps-spike.md): a new span begins here.
    if (dev.apksim.dex.Probes.ON) dev.apksim.dex.Probes.command(new String[] {"deps", "reset"});
    settledTreeRev = -1;
    start(name, intent);
    controls.startedAnew();  // after start, which leaves a tile that is shown as if the tile had started it
    if (gridHz() < 120) postInputFrames = 4;
    if (Boolean.getBoolean("apksim.fastTransitions")) fastTransitionMs = 220;
    return "ok, " + AppInfo.activityClass(name);
  }

  /**
   * The last line of the frame grid at or before this time. Line k falls on k * 1000 / hz ms, rounded down: at 120 Hz
   * 8, 16, 25, 33... Rounding ms * hz / 1000 down is not its inverse (8 ms gives 0.96, line 0), and the loop used to
   * take the line it stood on for the one before it: it waited for a line already passed and spun until the next,
   * a core busy for as long as anything animated on the grid (headless, hidden windows, under a cap).
   */
  static long lineAtOrBefore(long ms, long hz) {
    long k = ms * hz / 1000;
    if ((k + 1) * 1000 / hz <= ms) k++;
    return k * 1000 / hz;
  }

  /** The first line of the frame grid after this time. */
  static long lineAfter(long ms, long hz) {
    long k = ms * hz / 1000 + 1;
    if (k * 1000 / hz <= ms) k++;
    return k * 1000 / hz;
  }

  /**
   * The Choreographer's frame delay: how long after a frame is asked for its vsync comes. 1 ms (Host's own grid paces
   * frames, and the first frame comes at once), or under a frame rate cap whatever puts that vsync on the next line of
   * the cap's grid, as an N Hz display's would be: so the clock follows real time while frames come N a second on
   * average and never faster. A fixed delay of the interval ran slow (each frame is asked for when the last one ran,
   * a little after its vsync: 56 fps at a cap of 60, 85 at 101), and rounded down ran fast (16 ms at 60: 62.5 fps).
   * Set every loop turn under a cap ({@link #alignFrameDelay}).
   */
  static void applyFrameDelay(boolean beforeFirstFrame) {
    if (beforeFirstFrame || gridHz() >= 120) {
      ShadowChoreographer.setFrameDelay(Duration.ofMillis(1));
    } else {
      alignFrameDelay();
    }
  }

  /**
   * Under a cap: a frame asked for next is asked for during the pending vsync's frame, at its time, or with none pending
   * about now; its vsync then falls on the grid line after that.
   */
  private static void alignFrameDelay() {
    long pending = ShadowChoreographer.getNextVsyncTimeNanos();
    long nowMs = SystemClock.uptimeMillis();
    long askedMs = pending != 0 ? Math.max(nowMs, (pending + 999_999) / 1_000_000) : nowMs;
    ShadowChoreographer.setFrameDelay(Duration.ofMillis(Math.max(1, lineAfter(askedMs, gridHz()) - askedMs)));
  }

  /** No frame drawn yet. Main thread only. */
  private boolean firstFrame = true;

  /** {@link #vsyncFrameAt}'s 120 Hz budget: no frame starts at a vsync much before this. */
  private static long frameBudgetNanos;

  /**
   * When the next frame starts on the display's vsyncs (just after one, VSYNC_SLACK_NANOS), or -1 without vsyncs. At
   * most 120 a second, as the app's 120 Hz device draws: on a faster display (a 144 or 240 Hz monitor, the window's or
   * a viewer's in a tab) a vsync before the 120 Hz budget is skipped for the next, every other one at 240 Hz and an
   * average of 120 at 144. Before, every vsync drew a frame: 240 a second, twice the work.
   */
  private static long vsyncFrameAt(long now) {
    long until = SimWindow.untilVsync();
    if (until < 0) return -1;
    long at = now + until;
    long period = SimWindow.vsyncPeriodNanos();
    // Any display faster than 120 Hz (125 Hz too), not one a hair fast by its measure: 120 Hz reported as 8333 us
    // (120.005 Hz) would otherwise build up a skipped frame every ~12 s. Up to 120.3 Hz draws at the display's rate.
    if (period > 0 && period < FRAME_NANOS - 20_000L) {
      while (at < frameBudgetNanos - 500_000L) at += period;
      frameBudgetNanos = Math.max(frameBudgetNanos, at - FRAME_NANOS) + FRAME_NANOS;  // idle: the budget starts again
    }
    return at + VSYNC_SLACK_NANOS;
  }

  /**
   * Whether a timed drag's next move goes out on this turn: at a vsync, and not on a turn between two, which a ready
   * descriptor of native code's or a command brings (wake), as the next vsync would then have no move of its own.
   * A view that asked for its touches unbuffered (a FlutterView does) gets them between vsyncs, as they come from a
   * device's screen: its engine asks for a frame when a move arrives, and with moves only at the vsync that starts the
   * frame it asked for every other one.
   */
  private boolean moveDue(long now, long lastInput, long clockSynced) {
    if (unbuffered) {
      long vsync = lastVsync(now, clockSynced), since = vsync - lastMoveVsync;
      if (since < FRAME_NANOS / 2 || now - vsync < UNBUFFERED_NANOS && since < FRAME_NANOS * 3 / 2) return false;
      lastMoveVsync = vsync;
      return true;
    }
    if (now - lastInput < 4_000_000L) return false;
    if (frameAtNanos != 0) return now >= frameAtNanos;
    long uptimeMs = SystemClock.uptimeMillis();
    return lineAtOrBefore(uptimeMs + (now - clockSynced) / 1_000_000L, 120) > uptimeMs;
  }

  /** The view under the touch asked for its events unbuffered (View.requestUnbufferedDispatch). */
  private boolean unbuffered;
  /** The vsync after which a timed drag's last move to such a view went out. */
  private long lastMoveVsync;
  /** How long after a vsync such a move goes out: near the middle of a frame's time. */
  private static final long UNBUFFERED_NANOS = 3_500_000L;

  /** When the last vsync at or before [now] was: the display's, else a line of the 120 Hz grid. */
  private static long lastVsync(long now, long clockSynced) {
    long until = followsDisplay() ? SimWindow.untilVsync() : -1;
    if (until >= 0) return now + until - Math.max(1, SimWindow.vsyncPeriodNanos());
    long zero = clockSynced - SystemClock.uptimeMillis() * 1_000_000L;
    return zero + (now - zero) * 120 / 1_000_000_000L * 1_000_000_000L / 120;
  }

  /** Whether a frame is asked for: by a Choreographer, or by native code. */
  private static boolean vsyncWanted() {
    return ShadowChoreographer.getNextVsyncTimeNanos() != 0 || NativeVsync.wanted();
  }

  /** When this turn's vsync was, in System.nanoTime(): the display's latest at or after [displayVsync], else the grid's. */
  private long vsyncNanos(long displayVsync, long clockSynced) {
    if (displayVsync == 0) return NativeVsync.lineNanos(clockSynced, SystemClock.uptimeMillis(), effectiveGridHz());
    long period = SimWindow.vsyncPeriodNanos();
    return period <= 0 ? displayVsync : displayVsync + Math.max(0, System.nanoTime() - displayVsync) / period * period;
  }

  /** Whether frames follow the display's vsync (when it has one: SimWindow.untilVsync), not Host's own grid. */
  private static boolean followsDisplay() {
    return FOLLOW_DISPLAY && gridHz() >= 120;
  }

  private long effectiveGridHz() {
    return (postInputFrames > 0 || fastTransitionMs > 0) ? 120L : gridHz();
  }

  /** Sleeps until the next vsync (the display's, or a grid line) if a frame is wanted, or briefly if nothing is animating. */
  private void pace(long clockSynced, boolean quiet) {
    Watchdog.idle();  // parked below: a message, a vsync or input ends it
    try {
      paceInner(clockSynced, quiet);
    } finally {
      Watchdog.turn(firstFrame);
    }
  }

  private void paceInner(long clockSynced, boolean quiet) {
    if (fastTransitionMs > 0 && !firstFrame && pendingScript.isEmpty() && drag == null) return;
    long wait = IDLE_POLL_NANOS;
    // Under a frame rate cap the grid paces frames, not the display (which would give its own rate).
    long hz = effectiveGridHz();
    // A timed drag wants a frame at every vsync (its next move), whether or not the app asked for one yet.
    boolean wanted = vsyncWanted() || drag != null && !OFF_VSYNC_FRAMES;
    if (followsDisplay() && wanted && SimWindow.untilVsync() >= 0) {
      // Just after the vsync, so the frame is ready well before the next one, where the screen shows it.
      long now = System.nanoTime();
      // One that came during a turn begun before it has not had its frame: the next turn, at once, runs it.
      if (frameAtNanos == 0 || turnNanos >= frameAtNanos) frameAtNanos = Math.max(0, vsyncFrameAt(now));
      wait = frameAtNanos - now;
    } else if (wanted) {
      frameAtNanos = 0;
      long nowMs = SystemClock.uptimeMillis();
      if (hz < 120 && !firstFrame) {
        // Under a cap: until the vsync the frame delay put off (applyFrameDelay), but at most a 120 Hz interval, since
        // input and commands go out once a loop turn (a whole interval at 1 fps put a tap's DOWN and UP a second apart).
        long next = ShadowChoreographer.getNextVsyncTimeNanos();
        long vsyncMs = Math.min(next == 0 ? Long.MAX_VALUE : (next + 999_999) / 1_000_000, NativeVsync.dueMs());
        wait = vsyncMs == Long.MAX_VALUE ? 1_000_000_000L / 120  // a drag's next move, with no frame asked for yet
            : Math.min(1_000_000_000L / 120, (vsyncMs - nowMs) * 1_000_000 - (System.nanoTime() - clockSynced));
      } else {
        long nextLine = lineAfter(nowMs, 120);
        // Pace real-time wakes on the exact 120 Hz nanosecond grid (k * 1e9 / 120) while the looper clock steps
        // whole ms (8, 8, 9 ms): eliminates the 0.67 ms 9 ms quantization spike so every frame lands 8.33 ms apart.
        long k = (nextLine * 120 + 999) / 1000;
        long subMsNanos = (k * 1_000_000_000L / 120) - nextLine * 1_000_000L;
        wait = (nextLine - nowMs) * 1_000_000L + subMsNanos + 50_000L - (System.nanoTime() - clockSynced);
      }
    }
    if (drag != null && unbuffered) {
      long now = System.nanoTime(), vsync = lastVsync(now, clockSynced), until = vsync + UNBUFFERED_NANOS - now;
      if (until > 0 && vsync - lastMoveVsync > FRAME_NANOS / 2) wait = Math.min(wait, until);
    }
    if (!wanted && quiet && idleWait(clockSynced)) return;
    if (wait > 50_000L && wakeCount.get() == turnWakes && (heldQuery != null || Control.QUEUE.isEmpty())) {
      if (wanted && hz >= 120) parkPrecisely(System.nanoTime() + wait);
      else LockSupport.parkNanos(wait);
    }
  }

  /**
   * Parks until {@code deadline} while animating at 120 Hz without macOS's ~0.5-1.5 ms timer coalescing overshoot:
   * sleeps most of the interval in the kernel (0 CPU) and finishes the last ~0.25 ms with a short spin-wait so
   * consecutive frames stay on the 120 Hz grid / display vsync. Exits immediately on input or control commands.
   */
  private void parkPrecisely(long deadline) {
    while (wakeCount.get() == turnWakes && (heldQuery != null || Control.QUEUE.isEmpty())) {
      long rem = deadline - System.nanoTime();
      if (rem <= 0) return;
      if (rem > 1_200_000L) {
        LockSupport.parkNanos(rem - 900_000L);
      } else if (rem > 300_000L) {
        LockSupport.parkNanos(rem - 200_000L);
      } else {
        Thread.onSpinWait();
      }
    }
  }

  private final Memory memory = new Memory();

  /**
   * Native memory, which HotSpot does not count towards collecting (ART does): Bitmaps, HWUI display lists and
   * renderers are freed only when a collection finds their Java objects, so a session's footprint climbed by hundreds of
   * MB and then dropped at a ~150 ms full collection wherever it fell, mid-scroll included (docs/plan.md, step 2). Here,
   * once the screen has been still for 2 s and the footprint has grown by -Dapksim.idleGcMB (256) since the last one, a
   * collection runs then (D2). When the Mac is short of memory, the scaled-bitmap caches go and a collection runs at
   * once (C4). Checked once a second.
   */
  private static final class Memory {
    private static final long GROWTH = Long.getLong("apksim.idleGcMB", 64) << 20;
    private static final boolean IDLE_GPU_TRIM = !"false".equals(System.getProperty("apksim.idleGpuTrim"));
    /** A still screen for this long is idle: the heap's unused pages go back to the system (HeapTrim). 0: never. */
    private static final long TRIM_AFTER_NANOS = Long.getLong("apksim.idleTrimMs", 3000) * 1_000_000L;
    private long busySince = System.nanoTime();
    private long nextCheck;
    private long baseline = -1;
    /** -1 until the first reading: pressure that was already there is not a change to answer. */
    private int lastPressure = -1;
    /** While idle, a footprint this far above what the last trim left is trimmed again, at most every 10 s. */
    private static final long RETRIM = 16 << 20;
    /** Footprint rise above the last full trim (allowing for young gen) before another idle full trim runs. */
    private static final long FULL_RETRIM_GROWTH = 32L << 20;
    /** Minimum interval between idle full trims so steady-state apps never repeat full GCs every 3 s. */
    private static final long FULL_RETRIM_COOLDOWN_NANOS = 30_000_000_000L;
    /** HeapTrim has been told this still period is idle. */
    private boolean trimmed;
    /** Whether the one-time post-startup full idle trim has run (compacts Tenured startup garbage and SoftRefs). */
    private boolean firstIdleDone;
    private long trimAt;
    /** The footprint the last trim left (read a second after it), -1 until then. */
    private long trimFloor = -1;
    /** The footprint left after the last full idle trim, and when it ran. */
    private long lastFullTrimFp = -1;
    private long lastFullTrimAt;
    private boolean pendingFullFloor;

    /**
     * @param launching before the first frame: nothing is collected then (a full collection is 50-150 ms of the time
     *     to the first frame, and ran in nearly every launch on a Mac already at the warning level, which the first
     *     reading took for a rise). The level is read once, so a rise during the launch is answered after it.
     */
    void tick(boolean quiet, boolean launching, HwRenderer hw) {
      long now = System.nanoTime();
      if (!quiet) {
        busySince = now;
        if (trimmed) {
          trimmed = false;
          HeapTrim.busy();
        }
      } else if (!trimmed && TRIM_AFTER_NANOS > 0 && now - busySince > TRIM_AFTER_NANOS) {
        trimmed = true;
        trimAt = now;
        trimFloor = -1;
        if (IDLE_GPU_TRIM) trimGpuAndHwui(android.content.ComponentCallbacks2.TRIM_MEMORY_UI_HIDDEN, hw);
        long idleFp = firstIdleDone && lastFullTrimFp > 0 && now - lastFullTrimAt >= FULL_RETRIM_COOLDOWN_NANOS
            ? Footprint.bytes() : -1;
        boolean grew = idleFp > 0 && idleFp - lastFullTrimFp > FULL_RETRIM_GROWTH;
        boolean full = (!firstIdleDone || grew) && !"false".equals(System.getProperty("apksim.idleFullTrim"));
        firstIdleDone = true;
        if (full) {
          lastFullTrimAt = now;
          pendingFullFloor = true;
        }
        HeapTrim.idle(full);
      } else if (trimmed && IDLE_GPU_TRIM && hw != null && !hw.isSurfaceTrimmed()
          && TRIM_AFTER_NANOS > 0 && now - busySince > TRIM_AFTER_NANOS) {
        hw.trimIdleSurface();
      }
      if (now - nextCheck < 0) return;
      nextCheck = now + 1_000_000_000L;
      if (launching && lastPressure >= 0) return;
      int pressure = Footprint.pressure();
      boolean pressed = pressure > 1 && lastPressure == 1;
      lastPressure = pressure;
      if (launching) return;
      long fp = Footprint.bytes();
      if (fp < 0) return;
      if (baseline < 0) baseline = fp;
      if (trimmed) {
        // An idle app still allocates a little (timers, its own polling, a cache sweep), so eden's pages fill with
        // garbage again, slowly.
        if (trimFloor < 0) {
          if (now - trimAt > 1_500_000_000L) {
            trimFloor = fp;
            if (pendingFullFloor) {
              lastFullTrimFp = fp;
              pendingFullFloor = false;
            }
          }
        } else if (fp - trimFloor > RETRIM && now - trimAt > 10_000_000_000L) {
          trimAt = now;
          trimFloor = -1;
          HeapTrim.idle();
        } else {
          trimFloor = Math.min(trimFloor, fp);
          if (lastFullTrimFp > 0 && fp > 0) lastFullTrimFp = Math.min(lastFullTrimFp, fp);
        }
      }
      boolean idleGrowth = GROWTH > 0 && now - busySince > 2_000_000_000L && fp - baseline > GROWTH;
      if (!pressed && !idleGrowth) {
        baseline = Math.min(baseline, fp);
        return;
      }
      if (pressed || IDLE_GPU_TRIM) {
        trimGpuAndHwui(pressed
            ? android.content.ComponentCallbacks2.TRIM_MEMORY_COMPLETE
            : android.content.ComponentCallbacks2.TRIM_MEMORY_UI_HIDDEN, hw);
      }
      long t0 = System.nanoTime();
      // A full collection whose end gives the heap's unused pages back to the system.
      HeapTrim.trim(true);
      if (!trimmed) HeapTrim.busy();  // in use (memory pressure mid-scroll): later collections leave the heap alone
      long after = Footprint.bytes();
      if (!Boolean.getBoolean("apksim.quiet")) {
        System.err.printf("[apksim] %s: collected in %d ms, footprint %d -> %d MB%n", pressed ? "memory pressure" : "idle",
            (System.nanoTime() - t0) / 1_000_000, fp >> 20, after >> 20);
      }
      // Native memory goes when the Cleaners run, just after: measured again from the next check.
      baseline = -1;
      lastFullTrimAt = now;
      if (after > 0) lastFullTrimFp = lastFullTrimFp > 0 ? Math.min(lastFullTrimFp, after) : after;
    }

    /**
     * Drops idle GPU bitmap/Metal target caches and asks HWUI to trim native caches. Foreground idle uses
     * {@code TRIM_MEMORY_UI_HIDDEN} (resources only, keeping the rendering context alive); memory pressure uses
     * {@code TRIM_MEMORY_COMPLETE}. Main thread only.
     */
    private static void trimGpuAndHwui(int hwuiLevel, HwRenderer hw) {
      dev.apksim.gpu.GpuBitmaps.trim();
      dev.apksim.video.GraphicFrame.trim();
      if (hw != null) hw.trimIdleSurface();
      android.graphics.HardwareRenderer.trimMemory(hwuiLevel);
    }
  }

  /** -Dapksim.idleSleep=false keeps the 2 ms poll when idle (A/B). */
  private static boolean idleSleep = true;
  /** Set while the main thread sleeps in idleWait; wake() clears it. */
  private static final java.util.concurrent.atomic.AtomicBoolean parked = new java.util.concurrent.atomic.AtomicBoolean();
  private static volatile android.os.Handler wakeHandler;
  private static final Runnable NOTHING = () -> {};
  private static final java.util.concurrent.atomic.AtomicLong wakeCount = new java.util.concurrent.atomic.AtomicLong();
  /** wakeCount when this loop turn began. Main thread only. */
  private long turnWakes;

  /**
   * Sleeps until the next main-queue message is due (at most IDLE_SLEEP_MAX_MS), returning early when another thread
   * posts to the main queue (Robolectric's poll wakes on an executable message: a worker's post, a coroutine resuming on
   * Dispatchers.Main, a video picture) or wake() is called (a control command, window input). Polling every 2 ms
   * instead kept an idle instance at 2.5-5% of a core. False if there is too little time to bother.
   */
  private boolean idleWait(long clockSynced) {
    long nowMs = SystemClock.uptimeMillis();
    long elapsedMs = (System.nanoTime() - clockSynced) / 1_000_000L;
    long maxSleepMs = controls.busy() ? Math.min(IDLE_SLEEP_MAX_MS, 40L) : IDLE_SLEEP_MAX_MS;
    // ExoPlayer schedules work on its own looper. A still UI between pictures must not stall its clock.
    if (dev.apksim.video.VideoSurfaces.videoPlaying()) maxSleepMs = Math.min(maxSleepMs, 8L);
    long sleepMs = maxSleepMs - Math.max(0, elapsedMs);
    ShadowLooperTimers.begin();  // before the next message is read: one posted after that is not in sleepMs
    Duration next = ((org.robolectric.shadows.ShadowPausedLooper) shadowOf(Looper.getMainLooper())).getNextScheduledTaskTime();
    if (!next.isZero()) sleepMs = Math.min(sleepMs, next.toMillis() - nowMs - elapsedMs);
    // A sensor listener on another looper runs when the clock reaches its tick, which only this loop moves.
    sleepMs = Math.min(sleepMs, Sensors.nextOtherLooperMs());
    if (waitUntil != null && !(awayInFront && AwayCommands.has(waitUntil.pending))) sleepMs = Math.min(sleepMs, waitUntil.nextCheckMs());
    if (sleepMs < 3) return false;
    // So does any other delayed message of another looper (ShadowLooperTimers); one posted from here on shortens the sleep.
    long pollStart = System.nanoTime(), longestMs = sleepMs, latest = pollStart + sleepMs * 1_000_000L;
    sleepMs = ShadowLooperTimers.sleepMs(latest);
    if (sleepMs < 3) {
      ShadowLooperTimers.awake();
      return false;
    }
    parked.set(true);
    // A wake that came after the loop's checks but before parked was set posted nothing: do not sleep through it.
    if (wakeCount.get() != turnWakes || ShadowLooperTimers.mainPosted()) {
      parked.set(false);
      ShadowLooperTimers.awake();
      return true;
    }
    FrameTimerClock.idle(longestMs);
    try {
      var main = (org.robolectric.shadows.ShadowPausedLooper) shadowOf(Looper.getMainLooper());
      // Shortened, it sleeps on rather than taking a turn: a turn moves the clock past the time of the message just posted.
      // Not when anything else came too: a message for this queue, due or not, or a wake.
      do main.poll(sleepMs);
      while (ShadowLooperTimers.shortened() && !ShadowLooperTimers.mainPosted() && wakeCount.get() == turnWakes
          && (sleepMs = ShadowLooperTimers.sleepMs(latest)) > 0);
    } finally {
      parked.set(false);
      ShadowLooperTimers.awake();
      lastIdleSleepMs = Math.max(0L, (System.nanoTime() - pollStart) / 1_000_000L);
    }
    return true;
  }

  /** Wakes the loop if it sleeps in idleWait or pace(). Any thread; does nothing when there is no running Host (test runs). */
  static void wake() {
    wakeCount.incrementAndGet();
    android.os.Handler h = wakeHandler;
    if (h != null && parked.compareAndSet(true, false)) {
      h.post(NOTHING);
      ShadowLooperTimers.endSleep();  // a sync barrier would hide NOTHING
    }
    Thread t = mainThread;
    if (t != null) LockSupport.unpark(t);
  }

  private final ArrayDeque<SimWindow.Event> pendingScript = new ArrayDeque<>();
  /**
   * Of a finger in pendingScript that comes or goes: where the others are by then, [id, x, y] each. By identity, as equal
   * events may be queued; {@link #bundled} takes an entry out. With it and not before it: the event is refused whole.
   */
  private final Map<SimWindow.Event, float[]> bundledCoords = new java.util.IdentityHashMap<>();
  /** Of an injected DOWN in pendingScript its gesture, and of a CANCEL the only one it may end ({@link Control.Pending#gesture}). */
  private final Map<SimWindow.Event, Long> gestures = new java.util.IdentityHashMap<>();

  private void clearScript() {
    pendingScript.clear();
    bundledCoords.clear();
    gestures.clear();
  }

  private float[] bundled(SimWindow.Event e) {
    return bundledCoords.isEmpty() ? null : bundledCoords.remove(e);
  }

  private long gestureOf(SimWindow.Event e) {
    Long gesture = gestures.isEmpty() ? null : gestures.remove(e);
    return gesture == null ? 0 : gesture;
  }

  /** In pendingScript: the next of {@link #drags} starts here. */
  private static final int DRAG = 100;
  // Queue marker only. x counts turns remaining, y is the minimum interval in ms.
  private static final int REPEAT_ROTARY = 101;
  /** The longest one `rotary` may take, from its first turn to its last. */
  private static final long MAX_ROTARY_MS = 120_000;
  /** In pendingScript: the next of {@link #afterInput} runs here. */
  private static final int AFTER_INPUT = 102;
  /** Holds the place of a single guarded replacement through its last character. */
  private static final int REPLACE = 103;
  /** In another process: a touch went down beside the windows of the activity whose stand-in is the event's value. */
  static final int OUTSIDE = 104;
  /** The longest a command waits for the input before it (minutes of `rotary`, a page of text): less than the 30 s drive.py waits for an answer. */
  private static final long AFTER_INPUT_NANOS = 20_000_000_000L;

  private record AfterInput(Control.Pending cmd, long since) {}

  /**
   * Commands that start an activity, leave a car's screen or clear an editor, waiting for the input queued before them: Back, keys and text are answered once
   * queued, and an `open` sent next covered the screen they were meant for before they were dispatched (issue 1178).
   * A clear would erase only a prefix. Reads can still run at once, a gesture going on or not.
   */
  private final ArrayDeque<AfterInput> afterInput = new ArrayDeque<>();

  private static boolean editsText(Control.Pending cmd) {
    return cmd instanceof ArtemisHelper.Edit || cmd.args[0].equals("clear-text") || cmd.args[0].equals("replace64");
  }

  private static boolean startsActivity(String[] a) {
    // A plugin's command too, as only the plugin knows what it does.
    return a[0].equals("open") || Main.HAS_PLUGINS && a[0].equals("plugin")
        || a.length > 1 && (a[0].equals("system") && (a[1].equals("deliver") || a[1].equals("activate"))
        || (a[0].equals("tile") || a[0].equals("watchface")) && a[1].equals("show") || a[0].equals("complication") && a[1].equals("tap")
        || a[0].equals("launcher") && (a[1].equals("open") || a[1].equals("shortcut"))
        || a[0].equals("car") && List.of("show", "back", "finish").contains(a[1])  // leaving a screen is as `open`: the input is for it
        || a[0].equals("widget") && List.of("show", "add", "configure", "pin").contains(a[1])
        || a[0].equals("notifications") && (a[1].equals("open") || a[1].equals("action") || a[1].equals("reply")
            || a[1].equals("ongoing") && a.length > 2));
  }

  /** How long, on the app's clock, a `drag` stays still at its end before lifting, so it does not fling. */
  private static final long HOLD_MS = 120;
  /**
   * And at least this many moves at the end point. Robolectric's VelocityTracker, which apksim had, took its velocity
   * from its last 20 samples within 200 ms, so a 120 ms hold of 15-16 moves (one per loop turn) still had a few moving
   * ones in its window and the list flung by a different amount each time (a crawl's same path landed up to 54 px
   * apart). ShadowSimVelocityTracker looks back 100 ms, as a device's, and no longer needs it.
   */
  private static final int HOLD_MOVES = 24;
  /**
   * Or this long still, whichever comes first: past those 200 ms its window held no moving sample either. On
   * the app's clock, which the samples carry: it drops the rest of a turn over {@link #MAX_CATCH_UP_MS}, so 250 ms of
   * real time could be 50 ms of the tracker's.
   */
  private static final long HOLD_MAX_MS = 250;
  private final ArrayDeque<Drag> drags = new ArrayDeque<>();
  /** The timed drag in progress, or null. Scripted and window input wait for it to end. */
  private Drag drag;

  /**
   * `swipe X1 Y1 X2 Y2 [MS]` (and adb's `input swipe`) and `drag X1 Y1 X2 Y2 [MS]`: one finger down, moving from the
   * first point to the second, then up. A swipe moves over MS of the app's time, as InputShellCommand's swipe follows
   * the clock ({@link #swipe}), and lifts at the end point with no still tail, as a device's, so the velocity tracker
   * reads its speed and a list flings in proportion (issue 346: it held 120 ms first, and never flung). A drag scrolls
   * by the same distance every time: its moves are a fixed series of points, one per 8.3 ms of MS, one per loop turn
   * (so on a screen slower than 120 fps its moving part takes longer than MS: a 300 ms drag at 20 fps ~1.8 s; skipping
   * points would bring the variance back), then it stays still at the end for {@link #HOLD_MS} and until either
   * {@link #HOLD_MOVES} moves or {@link #HOLD_MAX_MS} have passed, so it does not fling. The hold is not a fixed number
   * of events alone: input goes out at most once a loop turn, and a turn takes as long as a frame.
   */
  private static final class Drag {
    final float x1;
    final float y1;
    final float x2;
    final float y2;
    final long ms;
    /** Stay at the end point for {@link #HOLD_MS} before lifting (`drag`). */
    final boolean hold;
    /** When the finger went down: on the app's clock (SystemClock.uptimeMillis), and System.nanoTime. */
    long start;
    long startNanos;
    /** The app time a swipe's last event was due. */
    long at;
    /** A swipe's moves that were due between its last event and the one before: they go out as its history. */
    final List<Due> missed = new ArrayList<>();
    /** Whether the move to the end point went out, and the app time it did: the hold counts from there, not from the deadline. */
    boolean arrived;
    long atEnd;
    /** Moves sent at the end point so far (see HOLD_MOVES). */
    int heldMoves;

    Drag(float x1, float y1, float x2, float y2, long ms, boolean hold) {
      this.x1 = x1;
      this.y1 = y1;
      this.x2 = x2;
      this.y2 = y2;
      this.ms = Math.max(0, ms);
      this.hold = hold;
    }

    /** Moves sent along the way so far (a `drag`'s steps). */
    int steps;

    SimWindow.Event down(long now) {
      start = at = SystemClock.uptimeMillis();
      startNanos = now;
      return new SimWindow.Event(SimWindow.DOWN, x1, y1, 0);
    }

    /**
     * The event due at {@code now} (System.nanoTime): a move along the way, one at the end, then the lift; null when none
     * is due yet. A swipe's moves are where the finger is at that time, as a device samples it. A drag's are the next of
     * a fixed series of points, one per 8.3 ms of its duration, whenever its turn comes: a list starts scrolling from the
     * first sample past the touch slop (RecyclerView intercepting a touch that began on an item), and a sample read off
     * the clock crossed it anywhere within one step, so the same drag scrolled up to a step's length (10-20 px) less or
     * more.
     */
    SimWindow.Event next(long now) {
      long uptime = SystemClock.uptimeMillis();
      if (!hold) return swipe(uptime, now);
      int n = (int) Math.max(1, Math.round(ms / 8.333333));
      if (steps < n - 1) return move((float) ++steps / n);
      if (!arrived) atEnd = uptime;
      long held = uptime - atEnd;
      if (!arrived || held < HOLD_MS || heldMoves < HOLD_MOVES && held < HOLD_MAX_MS) {
        arrived = true;
        heldMoves++;
        return move(1);
      }
      return new SimWindow.Event(SimWindow.UP, x2, y2, 0);
    }

    /**
     * A device's `input swipe` runs in a process of its own: a slow frame in the app delays its events but not the times
     * they carry, and those that queued up reach the app as one event's history. Here each move goes out in a loop turn,
     * so it is placed on the app's clock, which stamps it, and after a long turn it brings the moves missed meanwhile,
     * 8 ms apart. Without them a turn of more than 40 ms among the last moves was a finger that had stopped to the
     * velocity tracker, and the list did not fling (#948).
     */
    private SimWindow.Event swipe(long uptime, long now) {
      if (arrived) return new SimWindow.Event(SimWindow.UP, x2, y2, 0);  // at the same time as the move there
      long end = start + ms;
      // Nor sooner than MS of real time: a hold of 1500 ms (adb's `input swipe`) takes that long to its caller.
      if (uptime >= end && now - startNanos < ms * 1_000_000L) return null;
      long due = Math.min(uptime, end);
      if (due == at && due < end) return null;  // the app's clock waits for a vsync
      missed.clear();
      for (long t = at + 8; t + 4 < due; t += 8) missed.add(new Due(move((float) (t - start) / ms), t));
      at = due;
      arrived = due == end;
      return move(arrived ? 1 : (float) (due - start) / ms);
    }

    /** The move to the point {@code f} (0 to 1) of the way. */
    private SimWindow.Event move(float f) {
      return f >= 1 ? new SimWindow.Event(SimWindow.MOVE, x2, y2, 0)
          : new SimWindow.Event(SimWindow.MOVE, x1 + (x2 - x1) * f, y1 + (y2 - y1) * f, 0);
    }
  }

  /** A touch event and the app time (SystemClock.uptimeMillis) it was due. */
  record Due(SimWindow.Event event, long at) {}

  private void fastDrag(float x1, float y1, float x2, float y2, long ms) {
    if (controls.hidden()) return;
    ShadowLooper looper = shadowOf(Looper.getMainLooper());
    int n = (int) Math.max(1, Math.round(Math.max(0, ms) / 8.333333));
    Crashes.app(() -> {
      dispatch(new SimWindow.Event(SimWindow.DOWN, x1, y1, 0));
      looper.idle();
      for (int s = 1; s < n; s++) {
        looper.idleFor(Duration.ofMillis(8));
        float f = (float) s / n;
        dispatch(new SimWindow.Event(SimWindow.MOVE, x1 + (x2 - x1) * f, y1 + (y2 - y1) * f, 0));
        looper.idle();
      }
      for (int h = 0; h < HOLD_MOVES; h++) {
        looper.idleFor(Duration.ofMillis(8));
        dispatch(new SimWindow.Event(SimWindow.MOVE, x2, y2, 0));
        looper.idle();
      }
      looper.idleFor(Duration.ofMillis(8));
      dispatch(new SimWindow.Event(SimWindow.UP, x2, y2, 0));
      looper.idle();
      for (int i = 0; i < 2; i++) {
        looper.idleFor(Duration.ofMillis(16));
        List<View> r = rootViews();
        if (!controls.hidden() && needsFrame(r)) render(r);
      }
    });
    settledTreeRev = -1;
    if (gridHz() < 120) postInputFrames = 4;
  }

  /** Called on the dispatch thread before acknowledging a change of human ownership. */
  private void cancelQueuedInput() {
    if (replacement != null) endReplacement().fail("error: typing interrupted by an input handoff");
    clearScript();
    for (AfterInput a; (a = afterInput.poll()) != null; ) a.cmd.fail("error: dropped by an input handoff");
    drags.clear();
    drag = null;
    pendingHighSurrogate = 0;
    committingRun = null;
    cancelTouch();
    SimWindow.cursor(null);
  }

  /** The next input to dispatch: a timed drag's, else scripted input, else the window's. */
  private SimWindow.Event nextInput(long now, long lastInput) {
    windowAt = SystemClock.uptimeMillis();
    windowMissed.clear();
    if (drag != null) {
      SimWindow.Event e = drag.next(now);
      if (e != null && e.type() == SimWindow.UP) drag = null;
      return e;
    }
    if (pendingScript.isEmpty()) {
      SimWindow.Event e = SimWindow.poll();
      if (e == null || e.type() != SimWindow.CHAR) {
        committingRun = null;
        if (e == null || !windowTakes(e, now)) return null;
        windowAt = windowTime(e);
        return mergeQueued(e, true);
      }
      pendingScript.add(e);  // typed or pasted (Cmd+V) in the window: it waits for the key before it as a script's does, below
    }
    SimWindow.Event repeat = pendingScript.peek();
    if (repeat.type() == REPEAT_ROTARY) {
      if (now - lastInput < (long) repeat.y() * 1_000_000L) return null;
      pendingScript.remove();
      if (repeat.x() > 1) {
        pendingScript.addFirst(new SimWindow.Event(REPEAT_ROTARY, repeat.x() - 1, repeat.y(), repeat.value()));
      }
      return new SimWindow.Event(SimWindow.ROTARY, w / 2f, h / 2f, repeat.value());
    }
    if (repeat.type() == REPLACE) return nextReplacement(now - lastInput);
    if (waitingForKey(repeat, pendingScript, now - lastInput)) return null;
    SimWindow.Event e = pendingScript.poll();
    if (e.type() == AFTER_INPUT) {
      answer(afterInput.poll().cmd);
      return null;
    }
    if (!windowTakes(e, now)) return null;
    e = mergeQueued(e, false);
    if (e == null || e.type() != DRAG) return e;
    drag = drags.poll();
    return drag.down(now);
  }

  // The marker stays ahead of later input, even from another controller. Keep the actual events separate
  // so a focus change discards only this command's suffix. Ordinary typing never walks the accessibility tree.
  private record Replacement(Control.Pending cmd, View host, int virtualId, ArrayDeque<SimWindow.Event> events) {}
  private Replacement replacement;

  private void beginReplacement(Control.Pending cmd) {
    String[] a = cmd.args;
    try {
      if (a.length < 2 || a.length > 3) throw new IllegalArgumentException();
      byte[] bytes = java.util.Base64.getDecoder().decode(a[1]);
      String text = java.nio.charset.StandardCharsets.UTF_8.newDecoder().decode(ByteBuffer.wrap(bytes)).toString();
      ArrayDeque<SimWindow.Event> events = new ArrayDeque<>();
      for (char ch : text.toCharArray()) {
        if (ch < ' ' && ch != '\n') throw new IllegalArgumentException();
        events.add(ch == '\n' ? new SimWindow.Event(SimWindow.KEY, 0, 0, KeyEvent.KEYCODE_ENTER)
            : new SimWindow.Event(SimWindow.CHAR, 0, 0, ch));
      }
      Nodes.Node editor = clearEditor(a.length == 3 ? a[2] : null);
      if (editor == null) {
        cmd.fail("error: cannot clear the focused editor");
        return;
      }
      replacement = new Replacement(cmd, editor.host, editor.virtualId, events);
      committingRun = null;
      pendingScript.addFirst(new SimWindow.Event(REPLACE, 0, 0, 0));
    } catch (Crashes.AppCrash crash) {
      throw crash;
    } catch (Exception ex) {
      cmd.fail("error: cannot replace text");  // never echo a payload or a provider's exception
    }
  }

  private SimWindow.Event nextReplacement(long elapsed) {
    if (replacement.events.isEmpty()) {
      endReplacement().finish("ok");
      return null;
    }
    if (waitingForKey(replacement.events.peek(), replacement.events, elapsed)) return null;
    // A clear listener, a key or Enter may move focus, even between virtual fields on the same View.
    Nodes.Node current;
    try {
      current = focusedEditor(null);
    } catch (RuntimeException unavailable) {
      // A provider that stops answering during the edit must not turn a control query into an app crash.
      endReplacement().fail("error: cannot verify the focused editor");
      return null;
    }
    if (current == null || current.host != replacement.host || current.virtualId != replacement.virtualId) {
      endReplacement().fail("error: editor changed during replacement");
      return null;
    }
    return replacement.events.remove();
  }

  private Control.Pending endReplacement() {
    pendingScript.removeFirstOccurrence(new SimWindow.Event(REPLACE, 0, 0, 0));
    committingRun = null;
    pendingHighSurrogate = 0;
    Control.Pending cmd = replacement.cmd;
    replacement = null;
    return cmd;
  }

  /** How long keys wait for a new activity's window: the input dispatcher's timeout on a device. */
  private static final long KEY_WAIT_NANOS = 5_000_000_000L;
  /** The window keys wait for, and since when. */
  private WeakReference<View> keysWaitFor = new WeakReference<>(null);
  private long keysWaitSince;

  /** Whether an event needs a window to go to: Back, keys and text, unless the home or lock screen is up. */
  private boolean needsWindow(SimWindow.Event e) {
    return (e.type() == SimWindow.BACK || e.type() == SimWindow.KEY || e.type() == SimWindow.CHAR) && !controls.hidden();
  }

  /**
   * Whether an event waits for a new activity's window: Back, keys and text do until its first layout, at most
   * {@link #KEY_WAIT_NANOS}, as a device holds them until the app it started has a focused window (sent right after an
   * `open` they were lost: issue 1178). A replay asks too: it can be late with an `open` and have the keys due with it.
   */
  private boolean waitsForWindow(SimWindow.Event e, long now) {
    View coming = needsWindow(e) ? unlaidWindow() : null;
    if (coming == null) return false;
    if (keysWaitFor.get() != coming) {
      keysWaitFor = new WeakReference<>(coming);
      keysWaitSince = now;
    }
    return now - keysWaitSince < KEY_WAIT_NANOS;
  }

  /**
   * Whether an event may go out now. One that waits for a window goes back to the head of the queue; one that no window
   * takes, with none to wait for, is dropped with a log line.
   */
  private boolean windowTakes(SimWindow.Event e, long now) {
    if (waitsForWindow(e, now)) {
      pendingScript.addFirst(e);
      return false;
    }
    if (!needsWindow(e) || keyTarget(rootViews()) != null) return true;
    int n = 1;
    for (SimWindow.Event next; (next = pendingScript.peek()) != null && next.type() == e.type(); n++) pendingScript.poll();
    pendingHighSurrogate = 0;
    committingRun = null;
    System.err.println("[apksim] no window takes keys: dropped " + (e.type() == SimWindow.BACK ? "back"
        : e.type() == SimWindow.KEY ? "key " + (int) e.value() : "text") + (n > 1 ? " (" + n + " events)" : ""));
    return false;
  }

  /** The top activity's window while it is still to have its first layout, else null (also for one the app hides). */
  private View unlaidWindow() {
    Activity top = focusedActivity();
    View decor = top == null || top.getWindow() == null ? null : top.getWindow().peekDecorView();
    return decor != null && decor.getVisibility() == View.VISIBLE && !decor.isLaidOut() ? decor : null;
  }

  /**
   * `stats` inputMerged: queued moves and wheel events that went out as part of a later one.
   *
   * As a device's input dispatcher batches touch input: a MOVE followed in its queue (the script's or the window's) by
   * more MOVEs is dispatched as the newest of them, and WHEELs at one point as one with their amounts summed. DOWN, UP
   * and everything else stay in order and are never merged, so a page sending one move per animation frame, or a mouse
   * that reports faster than events go out, stays at most a frame behind its pointer and its UP is not stuck behind a
   * backlog (issue 450). A window's two-finger moves are merged too; the script's are not: `pinch` queues all of its at
   * once, to go out one by one. The window's merged moves go with the last as its history, each at the time it came
   * ({@link WindowTimes}). A move of a finger that is not down is left out here, before it can stand for one that is.
   */
  private long inputMerged;

  private SimWindow.Event mergeQueued(SimWindow.Event e, boolean window) {
    if (!window && isMove(e.type())) {
      SimWindow.Event last = null;  // the newest of a finger that is down
      int events = 0;  // how many the app would have got
      while (true) {
        long g = gestureOf(e);
        boolean mine = !otherGestures(e, g);
        if (mine && isDown(e)) {
          // Another finger's before it: where that one is now goes with the event to come.
          if (last != null && moveId(last) != moveId(e)) dispatch(as(SimWindow.POINTER_MOVE, last));
          last = e;
        }
        if (mine && e.type() == SimWindow.MOVE && (last != null || fingersDirty)) events++;
        SimWindow.Event n = pendingScript.peek();
        // After a MOVE only to another one: what comes before a finger's POINTER_DOWN or POINTER_UP belongs to that.
        if (n == null || !isMove(n.type()) || e.type() == SimWindow.MOVE && !moveFollows()) break;
        e = pendingScript.poll();
      }
      if (events > 0) {
        inputMerged += events - 1;
        return last == null ? e : as(SimWindow.MOVE, last);
      }
      if (last == null) return null;
      SimWindow.Event n = pendingScript.peek();
      if (n == null || !comesOrGoes(n.type())) return last;
      dispatch(last);  // no event of its own: the finger that comes or goes next brings every place along
      return pendingScript.poll();
    } else if (window && (e.type() == SimWindow.MOVE || e.type() == SimWindow.TOUCH2_MOVE)) {
      int type = e.type();
      for (SimWindow.Event n; (n = SimWindow.peek()) != null && n.type() == type; ) {
        windowMissed.add(new Due(e, windowAt));
        e = SimWindow.poll();
        windowAt = windowTime(e);
        inputMerged++;
      }
      windowTimes.thin(windowMissed, windowAt);
    } else if (e.type() == SimWindow.WHEEL) {
      float sum = e.value();
      boolean merged = false;
      for (SimWindow.Event n; (n = peekInput(window)) != null && n.type() == SimWindow.WHEEL
          && n.x() == e.x() && n.y() == e.y(); ) {
        sum += n.value();
        pollInput(window);
        merged = true;
        inputMerged++;
      }
      if (merged && sum == 0) return null;  // they cancelled out: nothing to scroll
      if (merged) e = new SimWindow.Event(SimWindow.WHEEL, e.x(), e.y(), sum);
    }
    return e;
  }

  /** Whether a MOVE is still to come in the run of moves at the head of the script. */
  private boolean moveFollows() {
    for (SimWindow.Event n : pendingScript) {
      if (n.type() == SimWindow.MOVE) return true;
      if (!isMove(n.type())) return false;
    }
    return false;
  }

  /** Whether the finger that a move is about is down. */
  private boolean isDown(SimWindow.Event move) {
    int id = moveId(move);
    if (buttonFinger >= 0) return move.type() == SimWindow.MOVE && id == buttonFinger;
    return isDown(id);
  }

  /** Whether a window's touch, or one that no window has, has this finger down. */
  private boolean isDown(int id) {
    return touchTarget != null ? fingers.containsKey(id) : (looseFingers & 1 << id) != 0;
  }

  private static int moveId(SimWindow.Event move) {
    return move.type() == SimWindow.MOVE ? (int) move.value() : fingerId(move);
  }

  /** The same move as another type. */
  private static SimWindow.Event as(int type, SimWindow.Event move) {
    return move.type() == type ? move : new SimWindow.Event(type, move.x(), move.y(), moveId(move));
  }

  private static boolean comesOrGoes(int type) {
    return type == SimWindow.SECOND_DOWN || type == SimWindow.POINTER_DOWN || type == SimWindow.SECOND_UP || type == SimWindow.POINTER_UP;
  }

  private static boolean isMove(int type) {
    return type == SimWindow.MOVE || type == SimWindow.SECOND_MOVE || type == SimWindow.POINTER_MOVE;
  }

  /** The app time of the window event about to go out, and the moves merged into it: its history. */
  private long windowAt;
  private final List<Due> windowMissed = new ArrayList<>();
  private final WindowTimes windowTimes = new WindowTimes();

  /** The app time of the event just polled from the window: a touch's by {@link WindowTimes}, anything else's is now. */
  private long windowTime(SimWindow.Event e) {
    long now = SystemClock.uptimeMillis();
    return switch (e.type()) {
      case SimWindow.DOWN, SimWindow.TOUCH2_DOWN -> windowTimes.down(now, System.nanoTime(), SimWindow.polledNanos());
      case SimWindow.MOVE, SimWindow.TOUCH2_MOVE -> windowTimes.next(now, SimWindow.polledNanos(), false);
      case SimWindow.UP, SimWindow.TOUCH2_UP -> windowTimes.next(now, SimWindow.polledNanos(), true);
      default -> now;
    };
  }

  private SimWindow.Event peekInput(boolean window) {
    return window ? SimWindow.peek() : pendingScript.peek();
  }

  private SimWindow.Event pollInput(boolean window) {
    return window ? SimWindow.poll() : pendingScript.poll();
  }

  /** Where the simulated clock and real time stood together when the loop started (`stats` reports the drift). */
  private long clockBaseMs;
  private long clockBaseNanos;

  /** The app data slot this instance holds (`stats` reports it, so `apksim serve` can erase it afterwards). */
  private static Path dataDir;

  /** The app data slot this instance holds, or null before the app starts (the flight recorder clones it). */
  static Path dataDir() {
    return dataDir;
  }

  /**
   * Swaps the temp "pkg-dataDir" Robolectric made for a link to a directory that outlives the process. Once: the
   * first call is before Application.attachBaseContext (ShadowSimApplication.callAttach), so files and directories made
   * during attachBaseContext or onCreate land in the slot and the slot's serial is known; later calls finish the
   * post-attach setup (AppOps, font scale) once the Application has its base context.
   */
  static synchronized void usePersistentDataDir(android.content.Context app) throws Exception {
    if (dataDir != null) {
      if (app instanceof android.app.Application a && a.getBaseContext() != null) {
        SlotDevice.configureAppOps(a);
        SlotDevice.applyFontScale();
      }
      return;
    }
    String pkg = System.getProperty("apksim.package");
    Path data = Storage.dataDir(Path.of(System.getProperty("apksim.cacheRoot")), pkg);
    // --fresh: start as a just-installed app (as `ctl.py erase` would, but for the slot this instance holds).
    // Not when the app restarted its process (Restarts): it comes back to the data it just wrote.
    boolean fresh = Boolean.getBoolean("apksim.fresh") && !Restarts.restarted();
    // --avd-wipe ID: Android Studio's Wipe Data of the AVD this instance is (scripts/avd.sh). Every start passes the last
    // id; a slot whose record is another id still has the data from before the wipe.
    Path wiped = avdWipeMarker(pkg, data);
    if (avdWipeDue(wiped)) fresh = true;
    String wipe = System.getProperty("apksim.avdWipe");
    // --data-from DIR: on a copy of what `data save` wrote, in place of what the slot had.
    Path from = SavedData.from();
    if (from != null) {
      SavedData.check(from, data, app);
      fresh = true;
    }
    if (AppProcesses.other()) fresh = false;  // the app's default process is running on it
    if (fresh) Storage.clearDataDir(data);
    // The slot's /sdcard and Settings values (SlotDevice), before onCreate reads them, as a device has them at app start.
    SlotDevice.take(data, fresh, app);
    if (fresh && wiped != null) {  // only now: a launch that fails before this leaves the wipe to the next one
      Files.createDirectories(wiped.getParent());
      Files.writeString(wiped, wipe);
    }
    SysFiles.seed();
    dataDir = data;
    // apksim serve learns the slot from here (not from `stats`, which waits for the activity to start): it empties the
    // slot when the session ends, even if the app never got that far.
    if (System.getProperty("apksim.dataSlots") != null) {
      System.err.println("[apksim] data slot " + data + " pid " + ProcessHandle.current().pid());
    }
    Path link = RuntimeEnvironment.getTempDirectory().getBasePath().resolve(pkg + "-dataDir");
    Storage.deleteTree(link);
    Files.createSymbolicLink(link, data);
    // Two more folders that Robolectric makes for the process alone. A credential protected context's is the app's own
    // data folder; the device protected one (createDeviceProtectedStorageContext) is another, which a device keeps too.
    android.content.pm.ApplicationInfo info = app.getApplicationInfo();
    link(info.credentialProtectedDataDir, data);
    link(info.deviceProtectedDataDir, SlotDevice.dirFor(data).resolve(SavedData.DEVICE_PROTECTED));
  }

  private static void link(String folder, Path to) throws java.io.IOException {
    if (folder == null) return;
    Files.createDirectories(to);
    Storage.deleteTree(Path.of(folder));
    Files.createSymbolicLink(Path.of(folder), to);
  }

  /** The marker of a slot's --avd-wipe (the id of the last wipe it saw), or null without --avd-wipe. */
  static Path avdWipeMarker(String pkg, Path slot) {
    if (System.getProperty("apksim.avdWipe") == null) return null;
    return Path.of(System.getProperty("apksim.cacheRoot"), "avd-wipes", pkg,
        System.getProperty("apksim.avdName", "avd") + "@" + slot.getFileName());
  }

  /** True when this start wipes the slot: its marker is absent or holds another id than the one asked for now. */
  static boolean avdWipeDue(Path wiped) throws IOException {
    return wiped != null && (!Files.exists(wiped) || !Files.readString(wiped).equals(System.getProperty("apksim.avdWipe")));
  }

  private static void exit(int code, String reason) {
    Exits.log(code, reason);
    Mp4Recorder.finishScreen();
    SlotDevice.flush();
    ClassCache.flush();
    if (code == 0 && System.getProperty("apksim.prewarmShaders") != null) dev.apksim.gpu.ShaderProfile.finish();
    FlightRecorder.awaitSaves(60_000);  // a `rec save` still writing reads checkpoints from the scratch folder
    Storage.deleteScratch();
    Standby.halt(code);
  }

  // ---------------------------------------------------------------- activities

  /**
   * What the instance starts, and `restart` starts again: --activity's activity, else the manifest's first MAIN/LAUNCHER
   * one (on a TV MAIN/LEANBACK_LAUNCHER, else MAIN/HOME, see AppInfo), with the intent a device gives it: MAIN and its
   * filter's category (LAUNCHER, a TV's LEANBACK_LAUNCHER, or HOME for a home app), or the component alone for an activity with no MAIN filter, as `am start -n` sends. An
   * alias stays the component; start() makes its targetActivity.
   */
  private static Intent startIntent() {
    String category = System.getProperty("apksim.startCategory", "");
    Intent intent = category.isEmpty() ? new Intent()
        : new Intent(Intent.ACTION_MAIN).addCategory("android.intent.category." + category);
    String pkg = System.getProperty("apksim.package");
    return intent.setComponent(new ComponentName(pkg, System.getProperty("apksim.startActivity")));
  }

  /**
   * Starts the app's activity component NAME (an alias makes its targetActivity, the intent keeps the alias). An
   * implicit intent gets the component it resolved to, on a copy, as a device's activity gets it (TestActivities.launch).
   */
  private void start(String name, Intent intent) throws Exception {
    Intent started = intent.getComponent() == null
        ? new Intent(intent).setComponent(new ComponentName(System.getProperty("apksim.package"), name)) : intent;
    String className = AppProcesses.awayActivity(started.getComponent()) == null ? AppInfo.activityClass(name)
        : AwayActivity.class.getName();  // it runs in another process of the app's
    boolean stopped = controls.leaveHome();
    Crashes.app(() -> {
      Class<? extends Activity> cls = Class.forName(className, true, Host.class.getClassLoader()).asSubclass(Activity.class);
      ActivityController<? extends Activity> top = stack.peek();
      if (top != null && !stopped && (desktop == null || top.get().isResumed())) {
        if (cls == SpecialAccessActivity.class && (intent.getFlags() & Intent.FLAG_ACTIVITY_NO_USER_ACTION) == 0) top.userLeaving();
        top.pause();
      }
      if (cls != AwayActivity.class) AwayActivity.alone = false;
      ActivityController<? extends Activity> c = AppTasks.start(intent, () -> Robolectric.buildActivity(cls, started));
      boolean wasEmpty = stack.isEmpty();
      stack.push(c);
      if (wasEmpty) AppProcesses.processStateChanged();
      if (startingFor != 0) {  // before its onCreate, which may finish it and end the process
        AwayActivities.started(c, startingFor);
        controls.results().startedFor(c, startingFor);
        startingFor = 0;
      }
      Restarts.beforeCreate(className, started);
      c.setup();
      // One that finished in onCreate (a redirect trampoline that started the real target and finished) never comes
      // up on a device, and the one below is not resumed for it: it gets the pending start's onNewIntent first. Resumed
      // here, an SDK that reads its old intent on resume reported a cancel and finished, and the start then made a
      // second instance (issue 435). updateActivityStack arranges once the pending starts are handled.
      if (!c.get().isFinishing()) arrange(new ArrayList<>(stack), desktop != null && controls.away());
      return null;
    });
  }

  /**
   * What ActivityThread does on stop and restart (updateVisibility): a stopped activity's window is hidden, not
   * removed. Robolectric's controller leaves it visible, so every activity below the top was drawn each frame: a
   * large app 4 activities deep drew at 3 fps.
   */
  static void setWindowVisible(Activity a, boolean visible) {
    android.view.Window w = a.getWindow();
    View decor = w == null ? null : w.peekDecorView();
    // Shown only if the app has not hidden it itself (Activity.setVisible(false)), as updateVisibility checks.
    if (decor != null && (!visible || (boolean) org.robolectric.util.ReflectionHelpers.getField(a, "mVisibleFromClient"))) {
      decor.setVisibility(visible ? View.VISIBLE : View.INVISIBLE);
      touchable(decor, visible);
    }
    // The activity's other windows (dialogs, popups) go with it, as the window manager hides an app token's windows.
    // Only those hidden here are shown again: a dialog the app hid (Dialog.hide) stays hidden.
    for (View r : windowsOf(a)) {
      if (r == decor || TestActivities.activityOf(r) != a) continue;
      setSecondaryWindowVisible(r, visible);
    }
  }

  /**
   * A secondary window (a dialog, a popup) shown or hidden on the looper that owns it: it can have its own looper, so
   * the change is queued there, in order, and ignored if the view has since detached or acquired a different root.
   * Before the first traversal View.getHandler() can still be null despite an assigned parent.
   */
  private static void setSecondaryWindowVisible(View r, boolean visible) {
    setSecondaryWindowVisible(r, visible, false);
  }

  /**
   * As above; with refocus, the topmost visible window then gets the focus (see hideLateWindows). On another looper the
   * hide is posted asynchronously, so a sync barrier on that queue (a traversal in progress) cannot hold it back, and the
   * focus is posted to the main looper after it: the focus is taken from a window that is still shown otherwise.
   */
  private static void setSecondaryWindowVisible(View r, boolean visible, boolean refocus) {
    if (!(r.getParent() instanceof ViewRootImpl root)) return;
    android.os.Handler owner = org.robolectric.util.ReflectionHelpers.getField(root, "mHandler");
    if (owner != null && owner.getLooper() != Looper.myLooper()) {
      android.os.Handler hide = refocus ? android.os.Handler.createAsync(owner.getLooper()) : owner;
      hide.post(() -> {
        if (r.getParent() == root) setChildWindowVisible(r, visible);
        if (refocus) new android.os.Handler(Looper.getMainLooper()).post(ShadowSimWindowManagerImpl::focusTop);
      });
    } else {
      setChildWindowVisible(r, visible);
      if (refocus) ShadowSimWindowManagerImpl.focusTop();
    }
  }

  /** The window list of the last loop turn, which hideLateWindows compares with the next. */
  private static List<View> lastRoots = List.of();

  /**
   * A dialog or popup an app adds after its activity stopped (an answer that arrives late opens one) is hidden as the
   * others were: setWindowVisible hides a stopped activity's windows only at the stop, so this one would show, take the
   * focus and the touches over the activity in front. Looked at only when the window list changed. Not a toast, not a
   * window of an application context (no activity), and not the activity's own decor, which arrange sets.
   */
  private static void hideLateWindows(List<View> roots) {
    if (roots.equals(lastRoots)) return;
    List<View> before = lastRoots;
    lastRoots = new ArrayList<>(roots);
    for (View r : roots) {
      if (before.contains(r)) continue;
      // Another looper is still adding it: ViewRootImpl.setView asks for a frame, which wakes this loop, before the view
      // has its parent. Nothing could be hidden yet, so it stays new, and this loop comes back for it soon.
      if (r.getParent() == null) {
        lastRoots.remove(r);
        new android.os.Handler(Looper.getMainLooper()).postDelayed(() -> {}, 1);
        continue;
      }
      Activity a = TestActivities.activityOf(r);
      if (a == null || !isStopped(a) || a.getWindow() == null || a.getWindow().peekDecorView() == r) continue;
      if (r.getLayoutParams() instanceof WindowManager.LayoutParams lp && lp.type == 2005) continue;  // TYPE_TOAST (deprecated name)
      // A hidden window keeps the focus it took when it was added, and no window is then focused (the activity in front
      // stays without it): the topmost visible window gets it, as windowsInOrder gives it after an arrangement. That is
      // after the hide, which a dialog on another looper does itself, later.
      setSecondaryWindowVisible(r, false, true);
    }
  }

  /** The windows of the display the activity is on. */
  private static List<View> windowsOf(Activity a) {
    return Device.glassesConnected && Glasses.has(a) ? Glasses.windows() : rootViews();
  }

  private static void setChildWindowVisible(View r, boolean visible) {
    if (!visible && r.getVisibility() == View.VISIBLE) {
      r.setVisibility(View.INVISIBLE);
      touchable(r, false);
      HIDDEN_WITH_ACTIVITY.add(r);
    } else if (visible && HIDDEN_WITH_ACTIVITY.remove(r) && r.getVisibility() == View.INVISIBLE) {
      r.setVisibility(View.VISIBLE);
      touchable(r, true);
    }
  }

  /** Dialog and popup windows hidden with their stopped activity, to show again with it. */
  private static final java.util.Set<View> HIDDEN_WITH_ACTIVITY =
      java.util.Collections.synchronizedSet(java.util.Collections.newSetFromMap(new java.util.WeakHashMap<>()));
  /** Windows this class made untouchable, so that only its own flag is taken off again. */
  private static final java.util.Set<View> MADE_UNTOUCHABLE =
      java.util.Collections.synchronizedSet(java.util.Collections.newSetFromMap(new java.util.WeakHashMap<>()));

  /**
   * A hidden window takes no touches. Host's dispatch skips invisible windows itself; Robolectric's UiAutomation
   * injection (test runs) only skips windows flagged FLAG_NOT_TOUCHABLE, and ranks a dialog above every activity
   * window, so a stopped activity's dialog took the touches meant for the activity on top.
   */
  private static void touchable(View root, boolean on) {
    if (!(root.getLayoutParams() instanceof WindowManager.LayoutParams lp)) return;
    if (!on && (lp.flags & WindowManager.LayoutParams.FLAG_NOT_TOUCHABLE) == 0) {
      lp.flags |= WindowManager.LayoutParams.FLAG_NOT_TOUCHABLE;
      MADE_UNTOUCHABLE.add(root);
    } else if (on && MADE_UNTOUCHABLE.remove(root)) {
      lp.flags &= ~WindowManager.LayoutParams.FLAG_NOT_TOUCHABLE;
    }
  }

  /**
   * An activity whose window lets the ones below show (windowIsTranslucent, or windowIsFloating as a dialog-themed
   * one): on a device the activity below then stays paused and visible, not stopped.
   */
  static boolean seeThrough(Activity a) {
    if (a instanceof AwayActivity stand && stand.ready()) return stand.seeThrough;
    return seeThrough(a.getTheme());
  }

  static boolean seeThrough(android.content.res.Resources.Theme theme) {
    for (int attr : new int[] {android.R.attr.windowIsTranslucent, android.R.attr.windowIsFloating}) {
      android.content.res.TypedArray t = theme.obtainStyledAttributes(new int[] {attr});
      try {
        if (t.getBoolean(0, false)) return true;
      } finally {
        t.recycle();
      }
    }
    return false;
  }

  /**
   * Puts the stack (top first) where a device's activity manager would have it after a start, a finish, a
   * configuration change, a rebuild, or the app leaving or coming back: the top resumed (unless {@code backgrounded},
   * the home or lock screen); below it, while everything above is see-through (translucent or floating), paused and
   * visible; every other one stopped, its windows hidden. A visible activity that has no window (recreated or rebuilt
   * while it was not) gets one, and the windows are put in the stack's order, which is the order they are drawn,
   * touched and found in; the top visible window has the focus. Each path used to fix up only its own
   * part: a rotation left the whole stack resumed, a rebuilt stack's revealed windows were added above the top one.
   */
  static void arrange(List<? extends ActivityController<?>> topFirst, boolean backgrounded) {
    arrange(topFirst, backgrounded, false);
  }

  /**
   * {@code onlyUp}: activities are only brought up (stopped to paused or resumed, paused to resumed), never down:
   * what a finish needs in a test run, whose activities a test may have launched side by side with ActivityScenario.
   */
  static void arrange(List<? extends ActivityController<?>> topFirst, boolean backgrounded, boolean onlyUp) {
    Crashes.app(() -> arrangeNow(topFirst, backgrounded, onlyUp));
  }

  private static void arrangeNow(List<? extends ActivityController<?>> topFirst, boolean backgrounded, boolean onlyUp) {
    Host h = current;
    // On a locked phone each activity says whether it is over the lock screen. (Not for a list of the glasses', whose display has none.)
    List<Activity> over = h != null && h.controls != null && h.controls.arrangesLock() && !topFirst.isEmpty() && h.stack.contains(topFirst.get(0))
        ? h.controls.overLock() : null;
    boolean shown = over == null ? !backgrounded : !over.isEmpty();
    boolean first = true;
    boolean away = AppProcesses.other();  // each is as its stand-in in the default process (AwayActivity)
    List<Activity> order = new ArrayList<>();
    for (ActivityController<?> c : topFirst) {
      Activity a = c.get();
      if (a.isFinishing() || a.isDestroyed()) continue;  // finish() ends those
      boolean guide = shadowOf(a) instanceof TestActivities.ShadowSimActivity sim
          && sim.guide(order.size() == 1 && order.get(0) instanceof SpecialAccessActivity);
      order.add(guide ? order.size() : 0, a);
      if (away) shown = AwayActivities.state(c) != 0;
      boolean visible = shown && (over == null || over.contains(a)) || (guide && !backgrounded);
      int target = away ? AwayActivities.state(c) : !visible ? 0 : first ? 2 : 1;
      first = false;
      int now = state(a);
      if (onlyUp && target <= now) {
        if (shown) shown = seeThrough(a);
        continue;
      }
      boolean showNow = visible;
      withPkgStatic(a.getPackageName(), () -> {
        moveTo(c, target);
        if (showNow) {
          View decor = a.getWindow().peekDecorView();
          if (decor == null || decor.getViewRootImpl() == null) c.visible();
          setWindowVisible(a, true);
        } else {
          setWindowVisible(a, false);
        }
      });
      if (shown) shown = seeThrough(a) || a instanceof AwayActivity stand && !stand.ready();
    }
    windowsInOrder(order);
    if (AppProcesses.on && !away) AwayActivity.arranged(order);
  }

  /** The activities' windows (bottom first) in that order, and the focus on the top visible one. */
  static void windowsInOrder(List<Activity> bottomFirst) {
    ShadowSimWindowManagerImpl.reorder(v -> bottomFirst.indexOf(TestActivities.activityOf(v)));
    ShadowSimWindowManagerImpl.focusTop();
  }

  /** Stopped (0), paused (1) or resumed (2). */
  static int state(Activity a) {
    return a.isResumed() ? 2 : isStopped(a) ? 0 : 1;
  }

  /**
   * Moves an activity to stopped (0), paused (1) or resumed (2) along the path a device takes (TransactionExecutor:
   * stopped to paused is restart, start, resume, pause).
   */
  static void moveTo(ActivityController<?> c, int target) {
    Activity a = c.get();
    boolean stopped = isStopped(a);
    if (target == 0) {
      if (a.isResumed()) c.pause();
      if (!stopped) c.stop();
      return;
    }
    if (stopped) c.restart();
    if (!a.isResumed() && (stopped || target == 2)) {
      Host h = current;
      if (h != null) h.controls.results().deliverHeld(c);
      if (a.isFinishing()) return;  // in its onActivityResult: the caller's next pass ends it
      c.resume();
    }
    if (target == 1 && a.isResumed()) c.pause();
  }

  static boolean isStopped(Activity a) {
    return org.robolectric.util.ReflectionHelpers.getField(a, "mStopped");
  }

  /**
   * Robolectric's ViewConfiguration uses older fixed slops (16 dp touch slop where Android 17 has 8 dp), so a drag
   * scrolled 16 px less than the same drag on a device. Use the framework's own values. Instances are cached per
   * density, so fixing the one for this display covers every context. Test runs (SimRunner) do the same.
   */
  static void useDeviceGestureThresholds(android.content.Context app) throws Exception {
    android.content.res.Resources res = app.getResources();
    Class<?> dimen = Class.forName("com.android.internal.R$dimen");
    int touch = res.getDimensionPixelSize(dimen.getField("config_viewConfigurationTouchSlop").getInt(null));
    Object shadow = org.robolectric.shadow.api.Shadow.extract(android.view.ViewConfiguration.get(app));
    ReflectionHelpers.setField(shadow, "touchSlop", touch);
    ReflectionHelpers.setField(shadow, "pagingTouchSlop", touch * 2);
    org.robolectric.shadows.ShadowViewConfiguration.setHasPermanentMenuKey(false);  // again: the last test may have set it
  }

  /** What a `restart` ends beside the activities: a widget's settings ({@link WidgetScreen}). Null until those are used. */
  static Runnable onRestart;

  /** As Activity.finishActivity: what A started for the result REQUEST. A result that one has set is not sent. Any thread. */
  static void finishChild(Activity caller, int request) {
    if (Looper.myLooper() != Looper.getMainLooper()) {
      new android.os.Handler(Looper.getMainLooper()).post(() -> finishChild(caller, request));
      return;
    }
    Activity a = AppTasks.now(caller);
    Throwable by = new Throwable("Activity.finishActivity()");
    current.takeStarts();
    current.asked.removeIf(ask -> ask.start.requestCode == request && ask.by != null && ask.by.get() == a);  // not there yet
    for (Activity started : current.controls.results().startedBy(a, request)) if (!started.isFinishing()) AppTasks.endOther(started, by);
  }

  /** What those of GONE asked to start in their own task does not start any more. */
  static void dropStarts(List<ActivityController<? extends Activity>> gone) {
    current.takeStarts();
    current.asked.removeIf(ask -> gone.contains(ask.by) && !AppTasks.ownTask(current.app, ask.start.intent));
  }

  /** Honours startActivity() and finish(), which the framework leaves to the system server. */
  /** The activity that last left the top of the stack by finishing: the exit line names it once none is left. */
  private Activity lastFinished;

  /**
   * A start that a running activity takes itself, as a device's activity manager decides (issue 336): a singleTask or
   * singleInstance activity that is running; a singleTop one (or FLAG_ACTIVITY_SINGLE_TOP) that is on top; or, with
   * FLAG_ACTIVITY_CLEAR_TOP, one anywhere in the stack that is not standard or was started with SINGLE_TOP. Those
   * above it are finished and it gets onNewIntent, paused around it as ActivityThread does, then comes to the top.
   * An OAuth redirect activity reaches the activity waiting for the sign-in this way (Auth0, AppAuth: CLEAR_TOP |
   * SINGLE_TOP to a singleTask activity); stacked as a second copy, that one finished at once and the first saw a
   * cancel. Activities that are finishing do not count as being above it (the redirect activity itself). A standard
   * activity under CLEAR_TOP alone is finished with those above it, and the caller makes it again, as a device does.
   * The intent the task was started with (the launcher's) only brings the task to the front ({@link
   * AppTasks#bringsToFront}). Still stacked: a start for a result. NEW_TASK | CLEAR_TASK is a fresh instance over an emptied task
   * (updateActivityStack). A start of navigateUpTo looks only at the parent's task, and goes by {@link AppTasks.Up}. Approximate: there is one stack, so a singleInstance activity's return finishes what is
   * above it, where a device keeps those in another task.
   */
  private boolean deliverToRunning(String name, Intent intent) throws Exception {
    android.content.pm.ActivityInfo info;
    try {
      info = app.getPackageManager().getActivityInfo(new ComponentName(app.getPackageName(), name), 0);
    } catch (android.content.pm.PackageManager.NameNotFoundException e) {
      return false;
    }
    return deliverToRunning(stack, null, info, AppInfo.activityClass(name), intent, intent, null);
  }

  private boolean deliverToRunning(ArrayDeque<ActivityController<? extends Activity>> stack,
      DesktopTasks.TaskSlot slot, ActivityInfo info, String className, Intent original, Intent opened,
      String callerPkg) throws Exception {
    ActivityController<? extends Activity> target = null;
    boolean onTop = true, apart = AppTasks.apart(original, info);
    AppTasks.Up up = AppTasks.up(original);
    for (ActivityController<? extends Activity> c : stack) {  // top first
      if (c.get().isFinishing() || up != null && !up.with(c.get())) continue;
      if ((slot == null || c.get().getPackageName().equals(info.packageName)) && AwayActivity.className(c.get()).equals(className)) {
        target = c;
        break;
      }
      // (The widgets' home screen has a task of its own on a device, which is over the app's.)
      if (apart || !c.get().getClass().getName().equals(WidgetScreen.HOME)) onTop = false;
    }
    boolean singleTop = info.launchMode == android.content.pm.ActivityInfo.LAUNCH_SINGLE_TOP
        || (original.getFlags() & Intent.FLAG_ACTIVITY_SINGLE_TOP) != 0;
    if (up != null) singleTop = up.takes;
    if (up == null && !(singleTop && onTop && target != null)) {
      if (slot != null) {
        if (!stack.isEmpty() && DesktopTasks.bringsToFront(slot, original, className, info)) {
          desktop.raise(slot);
          controls.taskToFront();
          return true;
        }
      } else if (stack == this.stack && AppTasks.bringsToFront(original, className, info)) {
        Activity covering = stack.isEmpty() ? null : stack.peek().get();
        boolean home = covering != null && covering.getClass().getName().equals(WidgetScreen.HOME);
        if (!home || stack.stream().anyMatch(c -> c.get() != covering && !c.get().isFinishing())) {
          if (home) covering.finish();  // its task goes behind the app's
          controls.taskToFront();
          return true;
        }  // else the app's own are gone (noHistory), and it starts
      }
    }
    if (target == null) return false;
    boolean task = info.launchMode == android.content.pm.ActivityInfo.LAUNCH_SINGLE_TASK
        || info.launchMode == android.content.pm.ActivityInfo.LAUNCH_SINGLE_INSTANCE;
    boolean clears = up != null ? up.clears : (original.getFlags() & Intent.FLAG_ACTIVITY_CLEAR_TOP) != 0;
    boolean clearTop = clears && (singleTop || info.launchMode != android.content.pm.ActivityInfo.LAUNCH_MULTIPLE);
    if (clearsTask(original)) return false;
    Throwable clearing = new Throwable("a start of " + className);
    if (clears && !clearTop) {
      ActivityController<? extends Activity> last = target;
      Crashes.app(() -> {
        for (ActivityController<? extends Activity> c : stack) {  // top first, down to the target
          if (!c.get().isFinishing() && (up == null || up.with(c.get()))) withPkg(c.get().getPackageName(), () -> AppTasks.endOther(c.get(), clearing));
          if (c == last) break;
        }
        return null;
      });
      return false;
    }
    boolean stays = up != null && up.stays;
    if (!task && !clearTop && !stays && !(singleTop && onTop)) return false;
    Intent delivered = opened.getComponent() == null
        ? new Intent(opened).setComponent(new ComponentName(info.packageName, info.name)) : opened;
    ActivityController<? extends Activity> running = target;
    ActivityResults results = controls.results();
    controls.leaveHome();
    Crashes.app(() -> {
      // Those above it go (the finishing ones too: they would be destroyed at this turn's end anyway).
      ArrayDeque<ActivityController<? extends Activity>> others = new ArrayDeque<>();  // that are behind it now
      while (stack.peek() != running) {
        ActivityController<? extends Activity> above = stack.pop();
        if (up != null && !above.get().isFinishing() && (stays || !up.with(above.get()))) {
          others.push(above);
          continue;
        }
        String abovePkg = above.get().getPackageName();
        withPkg(abovePkg, () -> {
          if (!above.get().isFinishing()) AppTasks.endOther(above.get(), clearing);  // a result that it has set is not sent
          lastFinished = above.get();
          moveTo(above, 0);
          destroyActivity(above);
        });
        results.finishedAway(above);
      }
      if (!others.isEmpty()) {
        stack.pop();
        others.forEach(stack::push);
        stack.push(running);
      }
      if (up != null && up.answered) stack.stream().filter(c -> c.get() == up.parent()).findFirst().ifPresent(c -> results.answerCancelled(c, delivered, 0));
      // As TransactionExecutor: a resumed one is paused around onNewIntent, and a stopped one is started before it.
      String runPkg = running.get().getPackageName();
      withPkg(runPkg, () -> {
        if (running.get().isResumed()) running.pause();
        else if (isStopped(running.get()) && !controls.away()) running.restart();  // it stays stopped while the app is hidden
        results.deliverHeld(running);  // a device sends pending results before new intents
        delivered.setExtrasClassLoader(running.get().getClassLoader());
        if (callerPkg != null) {
          String previousReferrer = ReflectionHelpers.getField(running.get(), "mReferrer");
          ReflectionHelpers.setField(Activity.class, running.get(), "mReferrer", callerPkg);
          try {
            running.newIntent(delivered);
          } finally {
            ReflectionHelpers.setField(Activity.class, running.get(), "mReferrer", previousReferrer);
          }
        } else {
          running.newIntent(delivered);
        }
        // Also one that the lock screen covers now: a device resumes it, and stops it then (AOSP 16's TaskFragment.resumeTopActivity).
        if (controls.arrangesLock() && !controls.away()) moveTo(running, 2);
      });
      arrange(new ArrayList<>(stack), controls.away());
      return null;
    });
    return true;
  }

  /** NEW_TASK | CLEAR_TASK: the task's activities are finished and a fresh instance of the target starts (an app restarting itself). */
  static boolean clearsTask(Intent intent) {
    int clearTask = Intent.FLAG_ACTIVITY_NEW_TASK | Intent.FLAG_ACTIVITY_CLEAR_TASK;
    return (intent.getFlags() & clearTask) == clearTask;
  }

  /** FLAG_ACTIVITY_NO_HISTORY on the intent that started it, or android:noHistory in the manifest. */
  static boolean noHistory(Activity a) {
    Intent started = a.getIntent();  // null once an app calls setIntent(null)
    if (started != null && (started.getFlags() & Intent.FLAG_ACTIVITY_NO_HISTORY) != 0) return true;
    // A guest's secondary activities are local to its manifest, outside the global PackageManager.
    if (current != null && current.desktop != null) {
      ActivityInfo info = ReflectionHelpers.getField(a, "mActivityInfo");
      return info != null && (info.flags & ActivityInfo.FLAG_NO_HISTORY) != 0;
    }
    try {
      return (a.getPackageManager().getActivityInfo(a.getComponentName(), 0).flags
          & android.content.pm.ActivityInfo.FLAG_NO_HISTORY) != 0;
    } catch (android.content.pm.PackageManager.NameNotFoundException e) {
      return false;
    }
  }

  /** A start, and the activity that was on top as it was asked for: another one asked for with it may be there by now. */
  private record Asked(ShadowActivity.IntentForResult start, String target, ActivityController<? extends Activity> by) {}

  private final ArrayDeque<Asked> asked = new ArrayDeque<>();

  /** The next start the app asked for, or null. */
  private Asked nextStart() {
    takeStarts();
    return asked.poll();
  }

  private void takeStarts() {
    for (ApksimResults.Start s : ApksimResults.started()) asked.add(new Asked(s.start(), s.target(), stack.peek()));
  }

  // The activities another process of the app runs (AwayActivity in the default one, AwayActivities in that one).

  /** In the other process: the stand-in whose activity is being started, 0 for none. */
  private int startingFor;

  /** In the other process: since when what the default one's stand-ins ask waits for the input sent before it, 0 while none does. */
  private long awayHeld;
  /** When the last input was dispatched. */
  private long inputAt;

  /**
   * In the other process: what the default one's stand-ins ask, in order. Input goes behind what is still queued, as any,
   * and the rest waits for it, so that an activity has all that was typed as it pauses, and the next one none of it.
   */
  private void awayActivities(ActivityResults results) throws Exception {
    for (AwayActivities.Ask a; (a = AwayActivities.next()) != null; ) {
      long now = System.nanoTime();
      // Also for a moment after the last of it, as the next event would: a click is posted as the finger lifts.
      if (a.what() != AwayActivities.INPUT && (!pendingScript.isEmpty() || drag != null || now - inputAt < 7_000_000L)) {
        if (awayHeld == 0) awayHeld = now;
        if (now - awayHeld < KEY_WAIT_NANOS) return;
      }
      awayHeld = 0;
      AwayActivities.Ask ask = AwayActivities.asked();
      if (ask.what() == AwayActivities.START) {
        startingFor = ask.token();
        start(ask.intent().getComponent().getClassName(), ask.intent());
        AppProcesses.forwardActivities();  // what its onCreate started, as the asker is the one on top
        continue;
      }
      if (ask.what() == AwayActivities.COMMAND) {
        AwayActivities.command(ask);
        continue;
      }
      if (ask.what() == AwayActivities.INPUT) {
        pendingScript.add(ask.input());
        continue;
      }
      if (ask.what() == AwayActivities.ARRANGE) {
        for (int i = 0; i < ask.order().length; i += 2) {
          ActivityController<? extends Activity> c = awayActivity(ask.order()[i]);
          if (c == null) continue;
          AwayActivities.state(c, ask.order()[i + 1]);
          stack.remove(c);
          stack.push(c);
        }
        AwayActivities.arranged(ask.order());
        arrange(new ArrayList<>(stack), false);
        continue;
      }
      ActivityController<? extends Activity> to = awayActivity(ask.token());
      if (to == null || to.get().isFinishing()) {  // it has finished, and its stand-in is about to hear
        if (ask.what() != AwayActivities.STATE) continue;
        if (to != null) Crashes.app(() -> {  // finished just now, and finishActivities has yet to pause it
          if (to.get().isResumed()) to.pause();
        });
        AwayActivities.paused(ask);
        continue;
      }
      Crashes.app(() -> {
        switch (ask.what()) {
          case AwayActivities.STATE -> {
            AwayActivities.state(to, ask.a());
            arrange(new ArrayList<>(stack), false);
            AwayActivities.paused(ask);
          }
          case AwayActivities.NEW_INTENT -> {
            if (ask.order()[0] == 1 && isStopped(to.get())) to.restart();  // as in deliverToRunning
            to.newIntent(ask.intent());
          }
          case AwayActivities.RESULT -> {
            if (ask.order()[0] == 1 && isStopped(to.get())) to.restart();  // between onStart and onResume, as below
            results.fromStandIn(ask.a(), ask.b(), ask.intent());
          }
          case AwayActivities.ANSWER_PERMISSIONS -> Permissions.answeredThere(app, ask.a(), ask.order());
          case AwayActivities.LEAVE -> to.userLeaving();
          case AwayActivities.FINISH -> to.get().finish();
          case AwayActivities.FOCUS -> AwayActivities.focused(to, ask.order()[0] == 1);
          case AwayActivities.DIM -> AwayActivities.dimmedAbove(to, ask.order()[0] == 1);
          default -> throw new IllegalArgumentException("away " + ask.what());
        }
        return null;
      });
    }
  }

  private ActivityController<? extends Activity> awayActivity(int token) {
    for (ActivityController<? extends Activity> c : stack) if (AwayActivities.token(c) == token) return c;
    return null;
  }

  /** In the other process, which is about to end: the stand-ins of the activities that have finished hear their results first. */
  static void awayFinishing() {
    Host h = current;
    if (h != null) h.controls.results().answerFinishing();
  }

  /** In the other process: the number of the stand-in for the activity that starts another one, 0 when a service does. */
  static int awayAsking() {
    Host h = current;
    return h == null ? 0 : AwayActivities.token(h.stack.peek());
  }

  /**
   * In the other process: where touches are for the windows of the stand-in TOKEN's activity (left, top, right, bottom of each),
   * for its stand-in. Everywhere for one that is touch modal, nowhere for one with FLAG_NOT_TOUCHABLE. Main thread.
   */
  static int[] awayTakes(int token) {
    Host h = current;
    if (h == null) return AwayActivity.EVERYTHING;
    List<Integer> places = new ArrayList<>();
    for (View r : rootViews()) {
      Activity a = TestActivities.activityOf(r);
      if (a == null || !HwRenderer.drawn(r) || !AwayActivities.is(a, token)) continue;
      if (isUntouchable(r)) continue;
      if (!isTouchThrough(r)) return AwayActivity.EVERYTHING;
      int[] at = h.position(r);
      places.addAll(List.of(at[0], at[1], at[0] + r.getWidth(), at[1] + r.getHeight()));
    }
    return places.stream().mapToInt(i -> i).toArray();
  }

  /** In the other process: a number for START's request, which the answer comes back with. */
  static int awayRequest(ShadowActivity.IntentForResult start) {
    Host h = current;
    return h == null || h.stack.isEmpty() ? 0 : h.controls.results().elsewhere(new ActivityResults.Request(h.stack.peek(), start));
  }

  /** Main thread: waits for the frame that is being rasterized, if any. */
  static void finishRaster() {
    Host h = current;
    if (h != null && h.hw != null) h.hw.finish();
  }

  /** In the default process, main thread: a stand-in has its first picture, so what is below it may stop. */
  static void awayDrawn() {
    Host h = current;
    if (h == null) return;
    for (ActivityController<? extends Activity> c : new ArrayList<>(h.stack)) {
      if (!(c.get() instanceof AwayActivity a) || a.covers.isEmpty() || !a.ready() || a.seeThrough) continue;
      List<Activity> covered = a.covers;
      a.covers = List.of();
      for (Activity below : covered) if (!below.isFinishing()) Crashes.app(below::finish);
    }
    arrange(new ArrayList<>(h.stack), h.controls.away());
  }

  /** In the default process, main thread: Back on the activity A stands for, which the launcher's intent started. */
  static void awayBack(AwayActivity a) {
    Host h = current;
    if (h != null && !a.isFinishing() && !h.controls.backToHome(a)) a.finish();
  }

  /** Whether the activity in front is another process's, as of the loop's last turn. For other threads. */
  static volatile boolean awayInFront;

  /** In the default process: the stand-in that has the screen, with no window of this process's over it, or null. */
  private AwayActivity awayTop() {
    if (AppProcesses.other() || stack.isEmpty() || !(stack.peek().get() instanceof AwayActivity)) return null;
    return awayOf(keyTarget(rootViews()));
  }

  /** The stand-in whose window ROOT is, or null. */
  private static AwayActivity awayOf(View root) {
    return root != null && TestActivities.activityOf(root) instanceof AwayActivity a && a.getWindow().peekDecorView() == root ? a : null;
  }

  /** Whether an activity of A's process still has the screen. Main thread. */
  static boolean stillInFront(AwayActivity a) {
    AwayActivity now = current == null ? null : current.awayTop();
    return now != null && now.process().equals(a.process());
  }

  /** In another process: when the bars were last compared with what the default one was told. */
  private long barsCheckedNanos;

  /** Whether E is for an activity another process runs, where it then goes as it is. Touches go to it as to any window. */
  private boolean goesAway(SimWindow.Event e) {
    switch (e.type()) {
      case SimWindow.BACK, SimWindow.KEY, SimWindow.CHAR, SimWindow.WHEEL, SimWindow.ROTARY -> { }
      default -> {
        return false;
      }
    }
    // Not awayTop: an activity of this process over it may leave it the keys (FLAG_NOT_FOCUSABLE).
    AwayActivity a = awayOf(e.type() == SimWindow.WHEEL && !Device.current().watch() ? wheelTarget(rootViews()) : keyTarget(rootViews()));
    if (a == null) return false;
    if (e.type() == SimWindow.KEY && !isBack(e) && controls.systemKey((int) e.value())) return true;
    a.input(e.type(), e.x(), e.y(), e.value());
    return true;
  }

  private void updateActivityStack() throws Exception {
    ActivityResults results = controls.results();
    boolean forwards = AppProcesses.other();  // whose activities the app's default process starts
    if (forwards) {
      AppProcesses.forwardActivities();
      awayActivities(results);
      AppProcesses.forwardActivities();  // before one that starts another and finishes (a redirect) says that it has finished
    }
    for (Asked ask; !forwards && (ask = nextStart()) != null; ) {
      ShadowActivity.IntentForResult start = ask.start;
      controls.startedByApp();
      if (desktop != null) {
        startDesktop(ask);
        continue;
      }
      Intent next = start.intent;
      ComponentName c = next.getComponent();
      ActivityController<? extends Activity> asking = Device.glassesConnected ? Glasses.asking(next, ask.by) : ask.by;
      Activity requester = asking == null ? null : asking.get();
      boolean forResult = requester != null && start.requestCode >= 0;
      ActivityResults.Request request = forResult ? new ActivityResults.Request(asking, next, start.requestCode, ask.target) : null;
      // Delivered by the system for another app (SystemLink): the token its result goes back under.
      int token = next.getIntExtra(SystemLink.TOKEN_EXTRA, 0);
      if (token != 0) next.removeExtra(SystemLink.TOKEN_EXTRA);
      if (ActivityResults.cancelled(token)) continue;
      if (c == null) {
        android.content.pm.ResolveInfo r = app.getPackageManager().resolveActivity(next, 0);
        if (r != null && r.activityInfo != null) c = new ComponentName(r.activityInfo.packageName, r.activityInfo.name);
        if (c == null || InstallState.isStandIn(c)) {  // (nothing's, or the file panel's or the browser's: last)
          ComponentName other = SystemLink.resolve(next);  // another app's, which this app's PackageManager may not show
          if (other != null) c = other;
        }
        if (c == null) {
          if (forResult) {
            results.outside(request);  // a picker, or cancelled
          } else if (android.provider.Settings.ACTION_SETTINGS.equals(next.getAction()) && next.getPackage() == null) {
            // Apps expect a system Settings activity. Give the user a way back when there is none.
            System.err.println("[apksim] Android Settings is unavailable. Use locale fr-FR or launch with --locale fr-FR.");
            if (requester != null && !requester.isFinishing() && !requester.isDestroyed()) {
              new android.app.AlertDialog.Builder(requester, android.R.style.Theme_Material_Light_Dialog_Alert)
                  .setTitle("Device settings")
                  .setMessage("Android Settings is unavailable in this simulator. Use the simulator’s language control "
                      + "or run locale fr-FR to change the language.")
                  .setPositiveButton(android.R.string.ok, null)
                  .show();
            }
          } else if (!"android.content.pm.action.REQUEST_PERMISSIONS".equals(next.getAction()) && !DeviceControls.openOnHost(next)) {
            // (Permission requests go to a system activity that is not here; Permissions answers them instead.)
            System.err.println("[apksim] no activity for " + next);
          }
          continue;
        }
      }
      if (SpecialAccess.handles(c, next.getAction())) {
        Intent page = SpecialAccess.local(app, next);
        start(page.getComponent().getClassName(), page);
        if (forResult) results.started(stack.peek(), request);
        continue;
      }
      if (!c.getPackageName().equals(System.getProperty("apksim.package"))) {
        if (SystemLink.startable(c)) {
          // Another app the system runs: it opens there, and a result comes back with `system result`.
          SystemLink.start(forResult ? results.elsewhere(request) : 0, next, c);
        } else if (forResult) {
          results.outside(request);
        } else if (!DeviceControls.openOnHost(next)) {
          System.err.println("[apksim] intent leaves the app, ignored: " + next);
        }
        continue;
      }
      if (Device.glassesConnected && token == 0 && Glasses.takes(next, start.options)) {
        ActivityController<? extends Activity> made = Glasses.start(c.getClassName(), next, forResult);
        if (made != null) AppTasks.made(next);
        if (forResult) results.started(made, request);
        continue;
      }
      // (One started for another app's result is a new activity: an onNewIntent would lose its token.)
      if (!forResult && token == 0 && deliverToRunning(c.getClassName(), next)) continue;
      Activity under = stack.isEmpty() ? null : stack.peek().get();  // not always the requester: see Asked
      List<ActivityController<? extends Activity>> cleared = clearsTask(next) ? new ArrayList<>(stack) : List.of();
      AppTasks.Up up = AppTasks.up(next);
      if (up != null && !cleared.isEmpty()) cleared.removeIf(old -> !up.with(old.get()));
      boolean full = start.options != null && Device.headset() && start.options.getBoolean(dev.apksim.xr.XrScene.START_FULL_SPACE);
      if (full) dev.apksim.xr.XrScene.startFull(AppInfo.activityClass(c.getClassName()));
      start(c.getClassName(), next);
      if (full) dev.apksim.xr.XrScene.started(stack.isEmpty() ? null : stack.peek().get());
      // The task's earlier activities finish (issue 892), and a no-history one (a splash, a sign-in screen) once an
      // opaque start covers it, as a device finishes it on stop: the loops below stop and destroy them.
      Activity top = stack.peek().get();
      // (The one that asked, too: a see-through one asked for with this one, of no history itself, may be between them. Not one on
      // the glasses, which keeps its place there.)
      List<Activity> left = new ArrayList<>();
      if (!top.isFinishing()) {
        if (under != null && under != top && !under.isFinishing() && noHistory(under)) left.add(under);
        if (asking == ask.by && requester != null && requester != top && requester != under && !requester.isFinishing() && noHistory(requester)) left.add(requester);
      }
      boolean leaves = !left.isEmpty();
      // Whether one of another process covers it is known with its picture: it may take another theme as it is made.
      if (leaves && top instanceof AwayActivity stand && !stand.drawn()) stand.covers = left;
      boolean covered = leaves && !(top instanceof AwayActivity stand && !stand.drawn()) && !seeThrough(top);
      Crashes.app(() -> {
        for (ActivityController<? extends Activity> old : cleared) if (!old.get().isFinishing()) old.get().finish();
        AppTasks.made(next);
        if (covered) for (Activity a : left) if (!a.isFinishing()) a.finish();
        return null;
      });
      if (forResult) results.started(stack.peek(), request);
      if (token != 0) results.startedFor(stack.peek(), token);
    }
    if (Main.HAS_PLUGINS) ServicePlugins.forward(results);
    if (desktop == null) {
      finishActivities(stack);
    } else {
      for (var slot : new ArrayList<>(desktop.slots.values())) {
        finishActivities(slot.stack);
        if (slot.dynamic && slot.stack.isEmpty()) desktop.removeSlot(slot.slotId);
      }
      if (desktop.changed) desktop.publish();
    }
  }

  private static Intent prepareDesktopIntent(Intent next, ActivityInfo info, String callerPkg) {
    return DesktopBinders.copyIntent(next, callerPkg, info.packageName)
        .setComponent(new ComponentName(info.packageName, info.name));
  }

  private void startDesktop(Asked ask) throws Exception {
    ShadowActivity.IntentForResult start = ask.start;
    Intent next = start.intent;
    ComponentName c = next.getComponent();
    DesktopTasks.Asker asker = DesktopTasks.caller(next);
    Context caller = asker == null ? null : asker.context().get();
    Activity callerActivity = DesktopTasks.activityOf(caller);
    DesktopTasks.Caller found = callerActivity == null ? null : desktop.findActivity(AppTasks.now(callerActivity));
    DesktopTasks.TaskSlot sourceSlot;
    ArrayDeque<ActivityController<? extends Activity>> source;
    ActivityController<? extends Activity> asking;
    if (found != null) {
      sourceSlot = found.slot();
      source = found.stack();
      asking = found.record();
    } else {
      String pkg = asker != null && asker.pkg() != null ? asker.pkg()
          : c != null ? c.getPackageName() : next.getPackage();
      sourceSlot = desktop.staticByPkg.getOrDefault(pkg, desktop.focusedSlot());
      source = sourceSlot.stack;
      asking = source.peek();
    }
    // An unknown caller is no app's: it reaches exported activities only.
    String callerPkg = asker != null && asker.pkg() != null ? asker.pkg() : "";
    ActivityResults results = controls.results();
    boolean forward = (next.getFlags() & Intent.FLAG_ACTIVITY_FORWARD_RESULT) != 0;
    ActivityResults.Request request = found != null && start.requestCode >= 0
        ? new ActivityResults.Request(asking, next, start.requestCode, ask.target) : null;
    if (forward && start.requestCode >= 0) {
      System.err.println("[apksim] refusing FLAG_ACTIVITY_FORWARD_RESULT with requestCode >= 0: " + next);
      if (request != null) Crashes.app(() -> results.cancel(request));
      return;
    }
    ActivityResults.Request taken = forward && found != null ? results.takePending(asking) : null;
    ActivityResults.Request forwarded = taken == null ? null
        : new ActivityResults.Request(taken.record(), next, taken.code(), taken.target());
    ActivityResults.Request activeRequest = request != null ? request : forwarded;

    ActivityInfo info = desktop.resolve.apply(callerPkg, next);
    if (info == null) {
      boolean targetsDesktop = (c != null && desktop.staticByPkg.containsKey(c.getPackageName()))
          || (next.getPackage() != null && desktop.staticByPkg.containsKey(next.getPackage()));
      if (targetsDesktop) {
        System.err.println("[apksim] refusing desktop activity " + next);
        ActivityResults.Request cancelled = activeRequest;
        if (cancelled != null) Crashes.app(() -> results.cancel(cancelled));
        return;
      }
      if (activeRequest != null) {
        results.outside(activeRequest);
      } else if (android.provider.Settings.ACTION_SETTINGS.equals(next.getAction()) && next.getPackage() == null) {
        System.err.println("[apksim] Android Settings is unavailable. Use locale fr-FR or launch with --locale fr-FR.");
        Activity requester = asking == null ? null : asking.get();
        if (requester != null && !requester.isFinishing() && !requester.isDestroyed()) {
          new android.app.AlertDialog.Builder(requester, android.R.style.Theme_Material_Light_Dialog_Alert)
              .setTitle("Device settings")
              .setMessage("Android Settings is unavailable in this simulator. Use the simulator’s language control "
                  + "or run locale fr-FR to change the language.")
              .setPositiveButton(android.R.string.ok, null)
              .show();
        }
      } else if (!"android.content.pm.action.REQUEST_PERMISSIONS".equals(next.getAction()) && !DeviceControls.openOnHost(next)) {
        System.err.println("[apksim] no activity for " + next);
      }
      return;
    }

    if (info.permission != null && !callerPkg.equals(info.packageName) && !DesktopIpc.holdsPermission(callerPkg, info.permission)) {
      System.err.println("[apksim] refusing desktop activity " + next + ": requires permission " + info.permission);
      ActivityResults.Request cancelled = activeRequest;
      if (cancelled != null) Crashes.app(() -> results.cancel(cancelled));
      return;
    }

    int flags = next.getFlags();
    int docMode = info.documentLaunchMode;
    boolean newDoc = (flags & Intent.FLAG_ACTIVITY_NEW_DOCUMENT) != 0;
    boolean multiTask = (flags & Intent.FLAG_ACTIVITY_MULTIPLE_TASK) != 0;
    boolean newTask = (flags & Intent.FLAG_ACTIVITY_NEW_TASK) != 0;
    if (docMode == ActivityInfo.DOCUMENT_LAUNCH_NEVER) {
      newDoc = false;
    } else if (docMode == ActivityInfo.DOCUMENT_LAUNCH_ALWAYS) {
      newDoc = true;
      newTask = true;
      multiTask = true;
    } else if (docMode == ActivityInfo.DOCUMENT_LAUNCH_INTO_EXISTING) {
      newDoc = true;
      newTask = true;
    } else if (newDoc) {
      newTask = true;
    }
    boolean taskMode = info.launchMode == ActivityInfo.LAUNCH_SINGLE_TASK
        || info.launchMode == ActivityInfo.LAUNCH_SINGLE_INSTANCE;

    String targetClass = info.targetActivity == null ? info.name : info.targetActivity;
    boolean crossApp = !callerPkg.equals(info.packageName);
    if (crossApp) {
      DesktopProviders.grantForIntent(callerPkg, info.packageName, next);
    }
    Intent opened = prepareDesktopIntent(next, info, callerPkg);

    DesktopTasks.TaskSlot homeSlot = desktop.staticByPkg.get(info.packageName);
    String targetAffinity = info.taskAffinity;
    DesktopTasks.TaskSlot targetSlot;
    boolean createdDynamic = false;
    boolean reuseDocument = false;

    if (newDoc) {
      if (multiTask) {
        targetSlot = desktop.createDynamicSlot(info.packageName, targetAffinity, true, opened, targetClass);
        createdDynamic = true;
      } else {
        DesktopTasks.TaskSlot existing = desktop.findDocumentSlot(info.packageName, targetClass, opened);
        if (existing != null) {
          targetSlot = existing;
          reuseDocument = true;
        } else {
          targetSlot = desktop.createDynamicSlot(info.packageName, targetAffinity, true, opened, targetClass);
          createdDynamic = true;
        }
      }
    } else if (newTask && multiTask) {
      targetSlot = desktop.createDynamicSlot(info.packageName, targetAffinity, false, opened, targetClass);
      createdDynamic = true;
    } else if (newTask || taskMode) {
      if (targetAffinity != null && !targetAffinity.isEmpty()) {
        DesktopTasks.TaskSlot existing = desktop.findAffinitySlot(targetAffinity);
        if (existing != null) {
          targetSlot = existing;
        } else if (targetAffinity.equals(info.packageName) && homeSlot != null) {
          targetSlot = homeSlot;
        } else {
          targetSlot = desktop.createDynamicSlot(info.packageName, targetAffinity, false, opened, targetClass);
          createdDynamic = true;
        }
      } else {
        targetSlot = desktop.createDynamicSlot(info.packageName, null, false, opened, targetClass);
        createdDynamic = true;
      }
    } else if (callerActivity == null || source.isEmpty()) {
      targetSlot = homeSlot != null ? homeSlot : sourceSlot;
    } else {
      targetSlot = sourceSlot;
    }

    var targetTask = targetSlot.stack;
    boolean wasEmpty = targetTask.isEmpty();

    if (activeRequest != null && (createdDynamic || targetSlot != sourceSlot || taskMode || newTask || newDoc)) {
      ActivityResults.Request cancelled = activeRequest;
      activeRequest = null;
      Crashes.app(() -> results.cancel(cancelled));
    }

    desktop.changed = true;
    if (createdDynamic || targetSlot != sourceSlot || wasEmpty || reuseDocument || newTask || taskMode) {
      desktop.raise(targetSlot);
    }

    if (activeRequest == null && deliverToRunning(targetTask, targetSlot, info, targetClass, next, opened, callerPkg)) {
      return;
    }
    if (reuseDocument && !clearsTask(next)) {
      if (controls.away()) controls.taskToFront();
      return;
    }

    if (!createdDynamic && wasEmpty) {
      targetSlot.taskId = AppTasks.nextTaskId();
      targetSlot.setBase(opened, info.packageName, targetClass, targetAffinity, newDoc);
      targetSlot.excludedFromRecents = (flags & Intent.FLAG_ACTIVITY_EXCLUDE_FROM_RECENTS) != 0;
    }

    boolean isPrimary = info.packageName.equals(app.getPackageName());
    var previous = targetTask.peek();
    var cleared = clearsTask(next) ? new ArrayList<>(targetTask) : List.<ActivityController<? extends Activity>>of();
    ActivityResults.Request finalRequest = activeRequest;
    DesktopTasks.TaskSlot finalTargetSlot = targetSlot;
    boolean finalCreatedDynamic = createdDynamic;
    Crashes.app(() -> {
      if (previous != null && previous.get().isResumed()) {
        withPkg(previous.get().getPackageName(), previous::pause);
      }
      ActivityController<? extends Activity> child;
      try {
        child = withPkgCall(info.packageName, () -> {
          ActivityController<? extends Activity> made;
          if (isPrimary) {
            opened.setExtrasClassLoader(app.getClassLoader());
            Class<? extends Activity> cls = Class.forName(targetClass, true, Host.class.getClassLoader()).asSubclass(Activity.class);
            made = AppTasks.startInTask(finalTargetSlot.taskId, () -> Robolectric.buildActivity(cls, opened));
            Restarts.beforeCreate(targetClass, opened);
          } else {
            made = AppTasks.startInTask(finalTargetSlot.taskId, () -> desktop.create.apply(info, opened));
          }
          ReflectionHelpers.setField(Activity.class, made.get(), "mReferrer", callerPkg);
          shadowOf((Activity) made.get()).setCallingActivity(
              finalRequest == null ? null : finalRequest.requester().getComponentName());
          targetTask.push(made);
          if (finalRequest != null) results.started(made, finalRequest);
          made.setup();
          return made;
        });
      } catch (Throwable t) {
        if (finalCreatedDynamic && targetTask.isEmpty()) desktop.removeSlot(finalTargetSlot.slotId);
        throw t;
      }
      if (!child.get().isFinishing()) arrange(new ArrayList<>(targetTask), controls.away());
      for (var old : cleared) {
        if (!old.get().isFinishing()) withPkg(old.get().getPackageName(), () -> old.get().finish());
      }
      AppTasks.made(next);
      if (previous != null && !child.get().isFinishing() && !seeThrough(child.get()) && noHistory(previous.get())
          && !previous.get().isFinishing()) {
        withPkg(previous.get().getPackageName(), () -> previous.get().finish());
      }
      return null;
    });
  }

  /** DONE's result goes back, unless it handed the request on, in the callback of a result of its own too. */
  private static void finished(ActivityResults results, ActivityController<? extends Activity> done) {
    if (Main.HAS_PLUGINS) ServicePlugins.forward(results);
    results.finished(done);
  }

  /** The same for one that does not return to who started it: that one hears of it as it resumes. */
  private static void finishedAway(ActivityResults results, ActivityController<? extends Activity> done) {
    if (Main.HAS_PLUGINS) ServicePlugins.forward(results);
    results.finishedAway(done);
  }

  private static void leaves(Activity a) {
    List<Activity> with = a == null ? null : activities();
    leaving = a;
    leavingFrom = with;
  }

  private void finishActivities(ArrayDeque<ActivityController<? extends Activity>> stack) {
    ActivityResults results = controls.results();
    boolean popped = false;
    boolean forwards = AppProcesses.other();
    boolean leadsHome = false;  // one of those that end has, whatever ends below it
    while (!stack.isEmpty() && stack.peek().get().isFinishing()) {
      popped = true;
      if (desktop != null) desktop.changed = true;
      leaves(stack.peek().get());
      ActivityController<? extends Activity> done = stack.pop();
      lastFinished = done.get();
      if (forwards) answerPaused(results, done);
      String donePkg = done.get().getPackageName();
      ActivityController<? extends Activity> below = stack.peek();
      boolean behind = controls.away() || controls.arrangesLock() && LockScreen.over(stack).isEmpty();  // the one below hears of it once it is back
      if (below != null && !leadsHome && !behind && results.returnsTo(done, below.get())) {
        // Android delivers between the caller's onStart and onResume. Its result can depend on resources
        // the child releases in onStop or onDestroy. A translucent child has left the caller started.
        try {
          Crashes.app(() -> {
            if (done.get().isResumed()) withPkg(donePkg, done::pause);
            if (isStopped(below.get())) withPkg(below.get().getPackageName(), below::restart);
            results.deliverHeld(below);  // of those that finished over this one before
            finished(results, done);
            // The caller can finish inside its callback. Let the next iteration deliver its
            // own result before resuming the activity underneath it.
            if (!below.get().isFinishing()) arrange(new ArrayList<>(stack), false);
          });
        } finally {
          withPkg(donePkg, () -> {
            moveTo(done, 0);
            destroyActivity(done);
          });
          if (!below.get().isFinishing()) ShadowSimWindowManagerImpl.focusTop();
        }
      } else {
        withPkg(donePkg, () -> {
          moveTo(done, 0);  // a clear-task start's old activities may be paused or stopped already
          destroyActivity(done);
        });
        leadsHome |= results.fromHome(done);
        finishedAway(results, done);
        if (leadsHome && !controls.away() && (below == null || !below.get().isFinishing())) controls.toHome();
        // One that ends, too, comes next, and says what is in front then: what is below it may wait for its result.
        if (below != null && !below.get().isFinishing()) arrange(new ArrayList<>(stack), controls.away());
      }
    }
    if (popped && stack.isEmpty()) {
      AwayActivity.states = Map.of();
      if (forwards) AwayActivities.ended();
      AppProcesses.processStateChanged();
    }
    // An activity below the top that finished (startActivity(next) then finish(), the usual hand-off) is destroyed
    // too, as the system server would. It stayed stopped instead, its window up and its ViewModels alive.
    boolean removed = false;
    int above = 0;
    for (java.util.Iterator<ActivityController<? extends Activity>> it = stack.iterator(); it.hasNext(); ) {
      ActivityController<? extends Activity> c = it.next();
      if (c == stack.peek() || !c.get().isFinishing()) {
        above++;
        continue;
      }
      leaves(c.get());
      it.remove();
      if (forwards) answerPaused(results, c);
      withPkg(c.get().getPackageName(), () -> {
        moveTo(c, 0);  // onStop first: arrange leaves a finishing one as it was (paused, in a hand-off)
        destroyActivity(c);
      });
      boolean ledHome = results.fromHome(c);
      finishedAway(results, c);
      if (ledHome) results.homeUnder(new ArrayList<>(stack), above);
      removed = true;
    }
    leaves(null);
    // What it covered may now show: under a see-through top, the one below it is paused and visible again (it
    // stayed stopped and hidden until the top finished).
    if (removed) {
      arrange(new ArrayList<>(stack), controls.away());
      if (desktop != null) desktop.changed = true;
    }
    if (Device.glassesConnected) Glasses.update(results);
  }

  /** In the other process: DONE's stand-in hears of its end once it is paused, as the caller resumes then, and before its onDestroy, which may end the process. */
  private static void answerPaused(ActivityResults results, ActivityController<? extends Activity> done) {
    Crashes.app(() -> {
      if (done.get().isResumed()) done.pause();
    });
    results.answerOther(done);
  }

  // ---------------------------------------------------------------- input

  private static boolean startsWithoutActivity() {
    return AppInfo.noActivity() || Restarts.stopped()
        || Restarts.updateId() != null && System.getProperty("apksim.startActivity") == null;
  }

  /**
   * The state a device's activity manager has this process in: TOP in front (being started for an activity, too),
   * TOP_SLEEPING behind the lock screen, CACHED_ACTIVITY behind the home screen, also of a locked phone, and CACHED_EMPTY while it has no
   * activity yet (--no-activity, after `am force-stop`). Another of the app's processes is SERVICE without one. Any thread. Running services do not count (a foreground
   * service's process is FOREGROUND_SERVICE on a device).
   */
  static int processState() {
    if (AppProcesses.other()) {  // AwayActivity.states has the same for the others: the default one stops its activities
      Host o = current;
      if (o == null || o.stack.isEmpty()) return ActivityManager.PROCESS_STATE_SERVICE;
      return AwayActivities.front == 0 ? ActivityManager.PROCESS_STATE_CACHED_ACTIVITY : ActivityManager.PROCESS_STATE_TOP;
    }
    String by = hiddenBy();
    if (by != null) return by.equals("lock") && !current.controls.homeOver() ? ActivityManager.PROCESS_STATE_TOP_SLEEPING : ActivityManager.PROCESS_STATE_CACHED_ACTIVITY;
    Host h = current;
    if (AppProcesses.on && AwayActivity.alone) return ActivityManager.PROCESS_STATE_CACHED_ACTIVITY;
    return (h == null || h.stack.isEmpty()) && startsWithoutActivity()
        ? ActivityManager.PROCESS_STATE_CACHED_EMPTY : ActivityManager.PROCESS_STATE_TOP;
  }

  /**
   * A window was added. One of a stopped activity (a dialog shown by a late callback) stays hidden with its activity, as
   * on a device, where the device's own screens are drawn; behind the still picture nothing is.
   */
  static void windowAdded(View root) {
    if (Device.glassesConnected && Glasses.owns(root)) {
      Glasses.added(root);
      return;
    }
    Host h = current;
    if (h == null || h.controls == null || !h.controls.homeShown()) return;
    Activity a = TestActivities.activityOf(root);
    if (a == null || !isStopped(a)) return;
    setWindowVisible(a, false);
    ShadowSimWindowManagerImpl.focusTop();
  }

  /** The phone's home screen, unlocked, from wherever it is ({@link WidgetSystem}). A widget's settings that are open are left, as with Home. */
  static void showHome() {
    current.controls.results().cancelForHome(List.copyOf(current.stack));
    if (locked()) current.controls.show();
    current.controls.toHome();
  }

  /** The app in front again. */
  static void showApp() {
    current.controls.show();
  }

  /** Resolve on the same turn as set-text, with the display size used by ui-tree mcp. */
  static Nodes.Node focusedEditor(String id) {
    Host h = current;
    if (h == null || h.controls.hidden()) return null;
    Nodes.Node editor = Nodes.focusedEditor(AccessibleWindows.reported(rootViews()), h.w, h.h, id);
    // A non-modal dialog can leave the editor visible and locally focused in the window below it.
    return editor != null && focusOf(keyTarget(rootViews())) == editor.host ? editor : null;
  }

  static Nodes.Node clearEditor(String id) {
    Nodes.Node editor = focusedEditor(id);
    if (editor == null || !editor.setText("")) return null;
    FlightRecorder.editorCleared();
    return editor;
  }

  /** Whether the phone is locked, also with an activity over the lock screen. Any thread. */
  static boolean locked() {
    Host h = current;
    return h != null && h.controls != null && h.controls.locked();
  }

  /** {@link DeviceControls#dismissLock}: false when nothing waits for the unlocking. Main thread. */
  static boolean dismissLock(Activity a, android.app.KeyguardManager.KeyguardDismissCallback callback) {
    return locked() && current.controls.dismissLock(a, callback);
  }

  /** "home" or "lock" while that screen is in front of the app, else null. */
  static String hiddenBy() {
    Host h = current;
    return h == null || h.controls == null ? null : h.controls.hiddenBy();
  }

  @SuppressWarnings("unchecked")
  static List<View> rootViews() {
    List<View> added;
    try {
      added = new ArrayList<>((List<View>) Views.FIELD.get(WindowManagerGlobal.getInstance()));
    } catch (IllegalAccessException e) {
      throw new IllegalStateException(e);
    }
    if (Device.headset()) {
      xrFront();
      added = dev.apksim.xr.XrScene.withPanels(added);
    }
    if (Device.glassesConnected) added = Glasses.phone(added);
    return stackSubWindows(added);
  }

  /** A sub-window's sublayer as WindowManagerPolicy gives it: media below its parent, panels above (0 = not a sub-window); types are the framework's TYPE_APPLICATION_MEDIA 1001, _MEDIA_OVERLAY 1004, _PANEL 1000, _ATTACHED_DIALOG 1003, _SUB_PANEL 1002, _ABOVE_SUB_PANEL 1005. */
  private static int sublayer(View v) {
    if (!(v.getLayoutParams() instanceof WindowManager.LayoutParams lp)) return 0;
    return switch (lp.type) {
      case 1001 -> -2;
      case 1004 -> -1;
      case 1000,
           1003 -> 1;
      case 1002 -> 2;
      case 1005 -> 3;
      default -> 0;
    };
  }

  /** ActivityRecord.isFirstChildWindowGreaterThanSecond: of one activity's windows, the TYPE_BASE_APPLICATION one is the lowest. */
  private static List<View> baseWindowsFirst(List<View> added) {
    List<View> out = added;
    for (int i = 1; i < out.size(); i++) {
      if (!(out.get(i).getLayoutParams() instanceof WindowManager.LayoutParams base)
          || base.type != WindowManager.LayoutParams.TYPE_BASE_APPLICATION || base.token == null) continue;
      for (int j = 0; j < i; j++) {
        if (!(out.get(j).getLayoutParams() instanceof WindowManager.LayoutParams p)
            || p.type != WindowManager.LayoutParams.TYPE_APPLICATION || p.token != base.token) continue;
        if (out == added) out = new ArrayList<>(added);
        out.add(j, out.remove(i));
        break;
      }
    }
    return out;
  }

  /**
   * Windows in the order they were added, except that the window manager stacks a sub-window (a PopupWindow, an
   * attached dialog) on its parent window: just above it (below it for the media types), under whatever was
   * added on top of the parent later, and by sublayer among its siblings (issue 613). The parent is the window
   * whose token the sub-window carries. An activity's own window is below its dialogs whichever came first: one shown in
   * onCreate or onResume is added before the activity's window is. A list in order already is returned as it is.
   */
  static List<View> stackSubWindows(List<View> added) {
    added = baseWindowsFirst(added);
    int n = added.size();
    boolean any = false;
    for (int i = 0; i < n && !any; i++) any = sublayer(added.get(i)) != 0;
    if (!any) return added;
    View[] parent = new View[n];
    for (int i = 0; i < n; i++) {
      View v = added.get(i);
      if (sublayer(v) == 0) continue;
      android.os.IBinder token = ((WindowManager.LayoutParams) v.getLayoutParams()).token;
      if (token == null) continue;
      for (View c : added) {
        if (c != v && sublayer(c) == 0 && (c.getWindowToken() == token
            || ((WindowManager.LayoutParams) c.getLayoutParams()).token == token)) {
          parent[i] = c;
          break;
        }
      }
    }
    List<View> out = new ArrayList<>(n);
    for (int i = 0; i < n; i++) {
      View v = added.get(i);
      if (parent[i] != null) continue;  // placed with its parent
      List<View> below = new ArrayList<>(), above = new ArrayList<>();
      if (sublayer(v) == 0) {
        for (int layer = -2; layer <= 3; layer++) {
          for (int j = 0; j < n; j++) {
            if (parent[j] == v && sublayer(added.get(j)) == layer) (layer < 0 ? below : above).add(added.get(j));
          }
        }
      }
      out.addAll(below);
      out.add(v);
      out.addAll(above);
    }
    return out;
  }

  /**
   * ActivityThread.handleDestroyActivity: destroy, then `WindowManagerGlobal.closeAll(token)` removes the windows the
   * activity leaked (a Dialog or PopupWindow still showing). Robolectric does neither, so they stayed in `windows`,
   * drawn and touchable, after a `restart` or a finish (issue 614). A window is the activity's when its view's context
   * unwraps to it (dialogs and popups are made with the activity as their context).
   */
  static void destroyActivity(ActivityController<? extends Activity> c) {
    Activity activity = c.get();
    c.destroy();
    WindowManagerGlobal wmg = WindowManagerGlobal.getInstance();
    for (View v : windowsOf(activity)) {
      android.content.Context ctx = v.getContext();
      while (ctx instanceof android.content.ContextWrapper w && ctx != activity) ctx = w.getBaseContext();
      if (ctx != activity) continue;
      removeActivityWindow(wmg, v);
    }
  }

  static void removeActivityWindow(WindowManagerGlobal wmg, View view) {
    // View.getHandler() is null until the first traversal, even for a registered window.
    if (!(view.getParent() instanceof ViewRootImpl root)) return;
    android.os.Handler owner = org.robolectric.util.ReflectionHelpers.getField(root, "mHandler");
    if (!owner.getLooper().isCurrentThread()) {
      // A secondary root can be behind a traversal barrier with no more vsyncs. A synchronous
      // MSG_DIE would stay there. Run removal on the owner without blocking the activity thread.
      android.os.Handler.createAsync(owner.getLooper()).post(() -> {
        if (view.getParent() == root) removeWindowNow(wmg, view);
      });
      return;
    }
    removeWindowNow(wmg, view);
  }

  private static void removeWindowNow(WindowManagerGlobal wmg, View view) {
    try {
      wmg.removeView(view, true);
    } catch (IllegalArgumentException e) {
      // already gone (its parent's removal took it)
    }
  }

  /** WindowManagerGlobal.mViews, looked up once: rootViews() runs on every loop turn. */
  private static final class Views {
    static final java.lang.reflect.Field FIELD;

    static {
      try {
        FIELD = WindowManagerGlobal.class.getDeclaredField("mViews");
        FIELD.setAccessible(true);
      } catch (NoSuchFieldException e) {
        throw new IllegalStateException(e);
      }
    }
  }

  private boolean dispatch(SimWindow.Event e) {
    return dispatch(e, SystemClock.uptimeMillis(), List.of());
  }

  /** {@code now}: the event's time, which is not the clock's for a swipe's ({@link Drag#swipe}) and the window's ({@link WindowTimes}), whose missed moves go with it. */
  private boolean dispatch(SimWindow.Event e, long now, List<Due> missed) {
    float[] bundled = bundled(e);
    long gesture = gestureOf(e);
    if (!fits(e) || !fits(bundled) || otherGestures(e, gesture)) return false;  // nothing hears of it, the recorder included
    // One of a finger that is not down, after another's POINTER_MOVE on an earlier turn: the app gets that one's now.
    if (e.type() == SimWindow.MOVE && !isDown(e)) return dispatch(as(SimWindow.MOVE, dirtyMove), now, List.of());
    if (e.type() == SimWindow.DOWN || e.type() == SimWindow.TOUCH2_DOWN) {
      cancelTouch();  // the one before it never ended
      activeGesture = gesture;
    }
    settledTreeRev = -1;
    if (bundled != null) moveBundled(bundled, now);
    FlightRecorder.input(e, now, missed);
    if (Updates.stopAsked && !focusedStack().isEmpty() && !continuesTouch(e.type())) Updates.stopAsked = false;  // the app is in use again
    if (TapSpots.on) TapSpots.event(e);  // show taps: drawn above the app, the event goes on unchanged
    if (AppProcesses.on && !AppProcesses.other() && goesAway(e)) return false;
    switch (e.type()) {
      case SimWindow.DOWN, SimWindow.MOVE, SimWindow.UP, SimWindow.CANCEL -> {
        if (dispatchTouch(e, now, missed)) {
          View focused = focusOf(keyTarget(rootViews()));
          if (noTextEditor(focused) && LateTrees.drawsItsOwn(focused)) keyUnanswered = focusUnsettled = true;
          if (gridHz() < 120) postInputFrames = 4;
          if (Boolean.getBoolean("apksim.fastTransitions")) fastTransitionMs = 220;
        }
      }
      case SimWindow.SECOND_DOWN, SimWindow.POINTER_DOWN -> {
        int id = fingerId(e);
        if (touchTarget == null) {
          looseFingers |= 1 << id;
        } else {
          fingers.put(id, onTouchPanel(e.x(), e.y()));
          sendFingers(MotionEvent.ACTION_POINTER_DOWN, id, now);
        }
      }
      case SimWindow.SECOND_UP, SimWindow.POINTER_UP -> {
        int id = fingerId(e);
        if (touchTarget != null) {
          fingers.put(id, onTouchPanel(e.x(), e.y()));
          sendFingers(MotionEvent.ACTION_POINTER_UP, id, now);
        }
        dropFinger(id);
      }
      case OUTSIDE -> {
        downTime = now;
        sendOutsideTouches(rootViews().stream().filter(r -> AwayActivities.is(TestActivities.activityOf(r), (int) e.value())).toList(), 0, e, now);
      }
      case SimWindow.SECOND_MOVE, SimWindow.POINTER_MOVE -> {
        if (touchTarget == null) return false;  // no window's
        fingers.put(fingerId(e), onTouchPanel(e.x(), e.y()));
        fingersDirty = true;
        dirtyMove = e;
      }
      case SimWindow.TOUCH2_CENTRE, SimWindow.TOUCH2_DOWN, SimWindow.TOUCH2_MOVE, SimWindow.TOUCH2_UP -> dispatchTouch2(e, now, missed);
      case SimWindow.WHEEL -> dispatchWheel(e, now, Device.current().watch());
      case SimWindow.ROTARY -> dispatchWheel(e, now, true);
      case SimWindow.BACK -> {
        View panel = Device.headset() ? keyTarget(rootViews()) : null;
        if (!dispatchPredictiveBack()) {
          // An embedded panel's window has no activity to finish: what its own callback does, in an app without them.
          if (panel != null && dev.apksim.xr.XrScene.embedded(panel)) Crashes.app(stack.peek().get()::onBackPressed);
          else sendKey(KeyEvent.KEYCODE_BACK, 0, now);
        }
        if (gridHz() < 120) postInputFrames = 4;
        if (Boolean.getBoolean("apksim.fastTransitions")) fastTransitionMs = 220;
      }
      case SimWindow.KEY -> {
        // An unmodified Back goes the way the BACK case sends it, so a predictive-back app's callback gets it.
        if (isBack(e) && dispatchPredictiveBack()) {
          // Taken by the app's own callback.
        } else if (!controls.systemKey((int) e.value())) sendKey((int) e.value(), (int) e.x(), now);
        if (gridHz() < 120) postInputFrames = 4;
        if (Boolean.getBoolean("apksim.fastTransitions")) fastTransitionMs = 220;
      }
      case SimWindow.CHAR -> sendChar((char) e.value(), now, e.y() == SimWindow.PASTED);
      case SimWindow.CLOSE -> {
        return true;
      }
      default -> {
      }
    }
    return false;
  }

  /** Whether an event goes on with a touch or ends it, rather than beginning something. */
  private static boolean continuesTouch(int type) {
    return isMove(type) || type == SimWindow.UP || type == SimWindow.CANCEL || type == SimWindow.SECOND_UP || type == SimWindow.POINTER_UP;
  }

  /**
   * Whether an event fits the touch going on: its pointer id is one there can be, and that finger is down to move or
   * lift, not down yet to go down. A release that names a finger ends the gesture only as the last one down.
   */
  private boolean fits(SimWindow.Event e) {
    if (!pointerIdFits(e.type(), e.value())) return false;
    return switch (e.type()) {
      case SimWindow.MOVE -> isDown(e) || touchTarget != null && fingersDirty;
      case SimWindow.UP -> e.value() == 0 || (buttonFinger >= 0 ? buttonFinger == (int) e.value() - 1
          : fingersDown() == 1 && isDown((int) e.value() - 1));
      case SimWindow.SECOND_MOVE, SimWindow.POINTER_MOVE -> isDown(e);
      case SimWindow.SECOND_DOWN, SimWindow.POINTER_DOWN -> fingersDown() > 0 && !isDown(fingerId(e));
      case SimWindow.SECOND_UP, SimWindow.POINTER_UP -> fingersDown() > 1 && isDown(fingerId(e));
      case SimWindow.TOUCH2_MOVE -> pair && (touchTarget == null || fingers.size() == 2 && fingers.containsKey(0) && fingers.containsKey(1));
      case SimWindow.TOUCH2_UP -> pair;
      default -> true;
    };
  }

  /** Whether an event's value is a pointer id from 0 to 31, as its type has it (an UP: 0 for none, else the id + 1). */
  static boolean pointerIdFits(int type, float value) {
    return switch (type) {
      case SimWindow.DOWN, SimWindow.MOVE, SimWindow.SECOND_DOWN, SimWindow.SECOND_UP, SimWindow.SECOND_MOVE,
          SimWindow.POINTER_DOWN, SimWindow.POINTER_UP, SimWindow.POINTER_MOVE -> value >= 0 && value <= 31;
      case SimWindow.UP -> value >= 0 && value <= 32;
      default -> true;
    };
  }

  /** How many fingers a window's touch, or one that no window has, has down. */
  private int fingersDown() {
    return touchTarget != null ? fingers.size() : Integer.bitCount(looseFingers);
  }

  /** Whether all the fingers that a {@link #bundledCoords} entry places are down. None to place: they are. */
  private boolean fits(float[] bundled) {
    for (int i = 0; bundled != null && i < bundled.length; i += 3) if (!isDown((int) bundled[i])) return false;
    return true;
  }

  /** Whether an event is for one injected gesture only, and another touch, or none, goes on by now. */
  private boolean otherGestures(SimWindow.Event e, long gesture) {
    return gesture != 0 && e.type() != SimWindow.DOWN && e.type() != SimWindow.TOUCH2_DOWN && gesture != activeGesture;
  }

  /** Puts the fingers of a {@link #bundledCoords} entry where they are as another comes or goes: its event has them there. */
  private void moveBundled(float[] bundled, long now) {
    for (int i = 0; i < bundled.length; i += 3) {
      SimWindow.Event move = new SimWindow.Event(SimWindow.POINTER_MOVE, bundled[i + 1], bundled[i + 2], bundled[i]);
      FlightRecorder.input(move, now, List.of());
      if (TapSpots.on) TapSpots.event(move);
      if (touchTarget != null) fingers.put((int) move.value(), onTouchPanel(move.x(), move.y()));
    }
  }

  private boolean touching() {
    return touchTarget != null || buttonFinger >= 0 || looseFingers != 0 || pair;
  }

  /** Cancels the touch going on, if there is one, with every finger where it is. */
  private void cancelTouch() {
    if (!touching()) return;
    float[] at = fingers.isEmpty() ? new float[2] : fingers.firstEntry().getValue();
    dispatch(new SimWindow.Event(SimWindow.CANCEL, at[0], at[1], -1));
  }

  /**
   * The app is about to go behind the home or the lock screen: its window, still up, gets the cancel of the touch going on,
   * as a device's does, and the fingers' later events are no longer the app's. {@code unseen}: no window takes the
   * place of the app's, so the fingers' spots stay until they lift ({@link #hiddenTouch}).
   */
  static void leaving(boolean unseen) {
    Host h = current;
    if (h == null || h.lifting || !h.touching()) return;
    if (!unseen) {
      h.cancelTouch();
      return;
    }
    SimWindow.Event cancel = new SimWindow.Event(SimWindow.CANCEL, 0, 0, -1);
    h.settledTreeRev = -1;
    FlightRecorder.input(cancel);
    h.dispatchTouch(cancel, SystemClock.uptimeMillis(), List.of());
  }

  /** The app comes back from there: a finger put down meanwhile is not on its window. */
  static void returning() {
    if (current != null) current.forgetTouch();
  }

  /** The touch going on is over and no window is told: the one it was in is gone or out of sight. */
  private void forgetTouch() {
    endTouch();
    FlightRecorder.clearPointers();
    if (TapSpots.on) TapSpots.event(new SimWindow.Event(SimWindow.CANCEL, 0, 0, -1));
  }

  /**
   * An event while the app is hidden, which reaches no window. The app's own touch was cancelled as it went away
   * ({@link #leaving}): of its fingers only the spots are left, which go as they lift.
   */
  private void hiddenTouch(SimWindow.Event e) {
    float[] bundled = bundled(e);
    long gesture = gestureOf(e);
    if (!pointerIdFits(e.type(), e.value()) || otherGestures(e, gesture) || bundled != null && !fits(bundled)) return;
    if (TapSpots.on) TapSpots.lift(e);
    if (!fits(e)) return;
    switch (e.type()) {
      case SimWindow.DOWN -> {
        forgetTouch();
        looseFingers = 1 << (int) e.value();
        activeGesture = gesture;
      }
      case SimWindow.SECOND_DOWN, SimWindow.POINTER_DOWN -> looseFingers |= 1 << fingerId(e);
      case SimWindow.SECOND_UP, SimWindow.POINTER_UP -> dropFinger(fingerId(e));
      case SimWindow.CANCEL -> forgetTouch();
      case SimWindow.UP -> {
        boolean click = looseFingers != 0;  // not the release of a finger that went down on the app
        forgetTouch();
        if (click) controls.show();  // a click on the home or lock screen brings the app back
      }
      default -> {
      }
    }
  }

  private void dropFinger(int id) {
    looseFingers &= ~(1 << id);
    fingers.remove(id);
    if (id == firstFinger) firstFinger = -1;
  }

  /** Back as the window sends it: the BACK event, or an unmodified KEY of KEYCODE_BACK (`key BACK`). */
  private static boolean isBack(SimWindow.Event e) {
    return e.type() == SimWindow.BACK || e.type() == SimWindow.KEY && (int) e.value() == KeyEvent.KEYCODE_BACK && e.x() == 0;
  }

  /**
   * Back (the BACK case and an unmodified KEY of KEYCODE_BACK) goes to the window's top callback. An app opted in gets
   * its own; an app not opted in gets ViewRootImpl's compatibility callback, which re-sends the key through the input
   * pipeline (ViewRootImpl's pre-IME stage, so onKeyPreIme runs), as a device does: the key must not skip it, so both
   * cases call the callback here (scripts/back-fixture-check.sh).
   *
   * <p>ViewRootImpl$NativePreImeInputStage.doOnBackKeyEvent (android-all 17, javap): the key's ACTION_DOWN (repeat 0)
   * calls {@code onBackStarted(new BackEvent(0, 0, 0, BackEvent.EDGE_NONE))} through the dispatcher, which calls it
   * on an {@code OnBackAnimationCallback} only (not on the IME's), and its ACTION_UP calls {@code onBackInvoked}. Both
   * go out in this turn: androidx's ComposePredictiveBackHandler buffers the gesture (a BUFFERED channel, its collector
   * launched later) and a close after it keeps the buffer, so the collector sees the completed gesture. The IME's own
   * callback is only invoked, as the framework does. The backEvent helper cannot make EDGE_NONE.
   */
  private boolean dispatchPredictiveBack() {
    View target = keyTarget(rootViews());
    OnBackInvokedCallback top = topBackCallback(target);
    if (top == null) return false;
    withPkg(packageOfView(target), () -> backInvoked(top));
    return true;
  }

  /**
   * Back to a callback as the framework gives it: an OnBackAnimationCallback gets onBackStarted (EDGE_NONE, the key's
   * start) before onBackInvoked, except the IME's. Test runs use it too (TestActivities's key path).
   */
  static void backInvoked(OnBackInvokedCallback top) {
    if (top instanceof android.window.OnBackAnimationCallback c && !imeBackCallback(top)) {
      android.window.BackEvent start = new android.window.BackEvent(0, 0, 0, android.window.BackEvent.EDGE_NONE);
      Crashes.app(() -> c.onBackStarted(start));
    }
    top.onBackInvoked();
  }

  /** The IME's back callbacks (android.view.ImeBackAnimationController, android.window.ImeBackCallbackProxy). */
  private static boolean imeBackCallback(OnBackInvokedCallback c) {
    String n = c.getClass().getName();
    return n.equals("android.view.ImeBackAnimationController") || n.startsWith("android.window.ImeBackCallbackProxy");
  }

  /** Where a back gesture in progress goes (`backgesture start`): a platform callback, androidx's dispatcher, or null. */
  private OnBackInvokedCallback backGestureCallback;
  private Object backGestureDispatcher;
  private String backGesturePkg;

  /**
   * {@code backgesture start X Y left|right | progress X Y P | cancel | commit}: a back swipe as the system's gesture
   * handler sends it while the finger moves (the system shell, native/shell.m, follows the finger; X Y in display
   * pixels, P from 0 to 1), so an app's predictive back animations run (Compose's PredictiveBackHandler, Navigation's
   * pop, Material's sheets). It reaches the app the way its Back would:
   * <ul>
   *   <li>an app opted in to platform back (its top callback an OnBackAnimationCallback, as androidx registers one on
   *       Android 14 for an enabled callback) gets onBackStarted, onBackProgressed, onBackCancelled or onBackInvoked;
   *   <li>an androidx app that is not (back still comes as KEYCODE_BACK, ViewRootImpl's compatibility callback) and
   *       has an enabled OnBackPressedCallback gets the same through its OnBackPressedDispatcher's dispatchOnBack*
   *       methods, as androidx does for the platform's events;
   *   <li>anything else gets a plain Back on commit.
   * </ul>
   * An opted-in app's Back goes to its default callback, which does not call its onBackPressed override, so that
   * override does not make {@code target=app} there. Without an opt-in, Back calls the override (or the window's
   * dialog takes it).
   * Start answers where Back would go, for the system's own preview: {@code target=home} (no callback of the app's
   * takes it and the activity is the task's last: the task moves back), {@code activity} (an activity under it
   * appears), or {@code app} (the app handles it), with {@code animated=1} when the app gets the gesture's progress.
   */
  private String backGesture(String[] a) throws Exception {
    String op = a.length > 1 ? a[1] : "";
    switch (op) {
      case "start" -> {
        if (a.length < 5) return Answers.failed("error: backgesture start X Y left|right");
        // A gesture still in progress (its end never came: the shell went) is cancelled first, as the system does.
        if (backGestureCallback != null || backGestureDispatcher != null) backGesture(new String[] {"backgesture", "cancel"});
        View kt = keyTarget(rootViews());
        OnBackInvokedCallback top = topBackCallback(kt);
        var task = focusedStack();
        Activity act = task.isEmpty() ? null : task.peek().get();
        String targetPkg = kt != null ? packageOfView(kt) : (act != null ? act.getPackageName() : null);
        Object fallback = act == null ? null : ReflectionHelpers.getField(act, "mDefaultBackCallback");
        Object androidx = top == null || top instanceof android.window.OnBackAnimationCallback ? null : androidxBackDispatcher(act);
        boolean appTakes;
        if (top instanceof android.window.OnBackAnimationCallback c) {
          backGestureCallback = top;
          backGesturePkg = targetPkg;
          android.window.BackEvent e = backEvent(a[2], a[3], 0, a[4]);
          withPkg(targetPkg, () -> Crashes.app(() -> c.onBackStarted(e)));
          appTakes = true;
        } else if (androidx != null && androidxCall(androidx, "hasEnabledCallbacks") == Boolean.TRUE) {
          backGestureDispatcher = androidx;
          backGesturePkg = targetPkg;
          Object started = withPkgCall(targetPkg, () -> androidxCall(androidx, "dispatchOnBackStarted", androidxEvent(androidx, a[2], a[3], 0, a[4])));
          if (started == null) {
            backGestureDispatcher = null;  // an app whose androidx was renamed by R8: a plain Back on commit
            backGesturePkg = null;
          }
          appTakes = true;
        } else {
          // Not opted in and no androidx callback: KEYCODE_BACK reaches Activity.onBackPressed, which moves a task's
          // last activity back (or finishes an activity under which another one waits), unless the app overrides it
          // (a confirm-to-exit) or a window over the activity (a dialog) takes Back.
          appTakes = top != null && top != fallback && androidx == null && !isCompatBackCallback(top);
          // An opted-in app's Back goes to the activity's default callback, which does not call onBackPressed.
          appTakes |= act != null && (fallback == null && overridesBack(act) || !isActivityWindowOnTop(act));
        }
        if (backGestureCallback != null || backGestureDispatcher != null) postInputFrames = Math.max(postInputFrames, 4);
        String target = appTakes ? "app" : task.size() <= 1 ? "home" : "activity";
        return "target=" + target + " animated=" + (backGestureCallback != null || backGestureDispatcher != null ? 1 : 0);
      }
      case "progress" -> {
        if (a.length < 5) return Answers.failed("error: backgesture progress X Y P");
        float p = Math.max(0, Math.min(1, Float.parseFloat(a[4])));
        String pkg = backGesturePkg;
        if (backGestureCallback instanceof android.window.OnBackAnimationCallback c) {
          android.window.BackEvent e = backEvent(a[2], a[3], p, backEdge);
          withPkg(pkg, () -> Crashes.app(() -> c.onBackProgressed(e)));
        } else if (backGestureDispatcher != null) {
          withPkg(pkg, () -> androidxCall(backGestureDispatcher, "dispatchOnBackProgressed", androidxEvent(backGestureDispatcher, a[2], a[3], p, backEdge)));
        } else {
          return "ok";
        }
        postInputFrames = Math.max(postInputFrames, 4);
        return "ok";
      }
      case "cancel" -> {
        OnBackInvokedCallback was = backGestureCallback;
        Object d = backGestureDispatcher;
        String pkg = backGesturePkg;
        backGestureCallback = null;
        backGestureDispatcher = null;
        backGesturePkg = null;
        if (was instanceof android.window.OnBackAnimationCallback c) withPkg(pkg, () -> Crashes.app(c::onBackCancelled));
        if (d != null) withPkg(pkg, () -> androidxCall(d, "dispatchOnBackCancelled"));
        postInputFrames = Math.max(postInputFrames, 4);
        return "ok";
      }
      case "commit" -> {
        OnBackInvokedCallback c = backGestureCallback;
        Object d = backGestureDispatcher;
        String pkg = backGesturePkg;
        backGestureCallback = null;
        backGestureDispatcher = null;
        backGesturePkg = null;
        if (c != null || d != null) {
          // Recorded as the Back it is, which a replay sends the same way (dispatchPredictiveBack, or the key to
          // onBackPressed and androidx's dispatcher); the plain Back below is recorded as it is dispatched.
          FlightRecorder.input(new SimWindow.Event(SimWindow.BACK, 0, 0, 0));
          if (c != null) withPkg(pkg, () -> Crashes.app(c::onBackInvoked));
          else withPkg(pkg, () -> androidxCall(d, "onBackPressed"));
        } else {
          pendingScript.add(new SimWindow.Event(SimWindow.BACK, 0, 0, 0));
        }
        postInputFrames = Math.max(postInputFrames, 4);
        return "ok";
      }
      default -> {
        return Answers.failed("error: backgesture start X Y left|right | progress X Y P | cancel | commit");
      }
    }
  }

  private String backEdge = "left";

  private android.window.BackEvent backEvent(String x, String y, float progress, String edge) {
    backEdge = edge;
    int e = edge.equals("right") ? android.window.BackEvent.EDGE_RIGHT : android.window.BackEvent.EDGE_LEFT;
    return new android.window.BackEvent(Float.parseFloat(x), Float.parseFloat(y), progress, e);
  }

  /** ViewRootImpl's compatibility callback, which sends KEYCODE_BACK (an app not opted in to platform back). */
  private static boolean isCompatBackCallback(OnBackInvokedCallback c) {
    String n = c.getClass().getName();
    return n.startsWith("android.view.ViewRootImpl") || n.startsWith("android.window.CompatOnBackInvokedCallback");
  }

  /** The activity's androidx OnBackPressedDispatcher (a ComponentActivity's), or null. Only reflection: the app's own. */
  private static Object androidxBackDispatcher(Activity act) {
    if (act == null) return null;
    try {
      java.lang.reflect.Method m = act.getClass().getMethod("getOnBackPressedDispatcher");
      return m.invoke(act);
    } catch (ReflectiveOperationException | RuntimeException e) {
      return null;
    }
  }

  /**
   * A method of androidx's dispatcher by name (one argument at most); null when it is missing. What the app's code
   * throws from it is the app's crash (Crashes.app), as on a device.
   */
  private static Object androidxCall(Object dispatcher, String name, Object... args) {
    for (java.lang.reflect.Method m : dispatcher.getClass().getMethods()) {
      if (!m.getName().equals(name) || m.getParameterCount() != args.length) continue;
      try {
        Object r = Crashes.app(() -> {
          try {
            return m.invoke(dispatcher, args);
          } catch (java.lang.reflect.InvocationTargetException e) {
            throw e.getCause() instanceof Exception x ? x : new RuntimeException(e.getCause());
          }
        });
        return m.getReturnType() == void.class ? Boolean.TRUE : r;
      } catch (Crashes.AppCrash c) {
        throw c;
      } catch (Exception e) {
        System.err.println("[apksim] backgesture: " + name + ": " + e);
        return null;
      }
    }
    return null;
  }

  /** Whether the activity's class (or one of the app's above Activity) overrides onBackPressed: it may not leave. */
  private static boolean overridesBack(Activity act) {
    try {
      Class<?> c = act.getClass().getMethod("onBackPressed").getDeclaringClass();
      return c != Activity.class && !c.getName().startsWith("androidx.") && !c.getName().startsWith("android.");
    } catch (NoSuchMethodException e) {
      return false;
    }
  }

  /** Whether the top window that takes Back is the activity's own (a dialog over it takes Back first). */
  private boolean isActivityWindowOnTop(Activity act) {
    View target = keyTarget(rootViews());
    return target == null || target == act.getWindow().getDecorView();
  }

  /** androidx's BackEventCompat(touchX, touchY, progress, swipeEdge), from the app's class loader. */
  private static Object androidxEvent(Object dispatcher, String x, String y, float progress, String edge) {
    try {
      Class<?> c = Class.forName("androidx.activity.BackEventCompat", true, dispatcher.getClass().getClassLoader());
      return c.getConstructor(float.class, float.class, float.class, int.class)
          .newInstance(Float.parseFloat(x), Float.parseFloat(y), progress, edge.equals("right") ? 1 : 0);
    } catch (ReflectiveOperationException | RuntimeException e) {
      return null;
    }
  }

  /** The callback Back goes to now: the top window's dispatcher's top callback. */
  private OnBackInvokedCallback topBackCallback() {
    // A toast can have a back dispatcher even though it cannot receive keys.
    return topBackCallback(keyTarget(rootViews()));
  }

  /** The window's own, or null: an app without predictive back gets the key. */
  static OnBackInvokedCallback topBackCallback(View target) {
    if (target == null) return null;
    ViewRootImpl root = target.getViewRootImpl();
    if (root == null) return null;
    return ReflectionHelpers.callInstanceMethod(root.getOnBackInvokedDispatcher(), "getTopCallback");
  }

  /** Where the last touch went down, in display pixels (`stats` lastDown): what a window click reached. */
  private String lastDown = "none";

  /** The panel in Full Space that a gesture went down on, whose coordinates its events have. */
  private dev.apksim.xr.XrScene.Placement touchPanel;

  /** The event at its place on its panel, on a headset in Full Space; the nodes that listen for the pointer hear of it. */
  private SimWindow.Event onPanel(SimWindow.Event e) {
    int action = e.type() == SimWindow.DOWN ? MotionEvent.ACTION_DOWN : e.type() == SimWindow.UP ? MotionEvent.ACTION_UP
        : e.type() == SimWindow.CANCEL ? MotionEvent.ACTION_CANCEL : MotionEvent.ACTION_MOVE;
    if (e.type() == SimWindow.DOWN) touchPanel = dev.apksim.xr.XrScene.at(rootViews(), this::position, e.x(), e.y());
    if (e.type() == SimWindow.DOWN && (touchPanel != null || !dev.apksim.xr.XrScene.spatial())) {
      List<View> roots = rootViews();
      xrFocus(touchPanel == null ? roots : dev.apksim.xr.XrScene.on(touchPanel, roots), roots);
    }
    dev.apksim.xr.XrScene.pointer(action, e.x(), e.y(), touchPanel);
    if (touchPanel == null) return e;
    float[] at = dev.apksim.xr.XrScene.onPanel(touchPanel, e.x(), e.y());
    return new SimWindow.Event(e.type(), at[0], at[1], e.value());
  }

  /** {@link #rootViews}, for the headset's own classes. */
  public static List<View> xrWindows() {
    return rootViews();
  }

  /** The top window of a headset's panel has the focus, and no other: not one out of sight either, which would have it still when seen again. */
  public static void xrFocus(List<View> panel, List<View> roots) {
    View focus = focusableWindow(panel, 0);
    if (focus != null) ShadowSimWindowManagerImpl.focus(focus, dev.apksim.xr.XrScene.withHidden(roots));
  }

  /** Tells the headset's scene which activity is in front. */
  public static void xrFront() {
    Host h = current;
    Activity restoring = restored;
    dev.apksim.xr.XrScene.front(restoring != null ? restoring : h == null || h.stack.isEmpty() ? null : h.stack.peek().get());
  }

  /** The activity that will be in front, while it is created and resumed from its saved state: it is not in the stack yet. */
  static volatile Activity restored;

  /** The headset's space looks otherwise: the loop, which may sleep, draws it. */
  public static void xrChanged() {
    wake();
  }

  /** Whether the view is on the display of AI glasses, which the phone's frames do not draw. */
  public static boolean onGlasses(View view) {
    return Device.glassesConnected && Glasses.owns(view.getRootView());
  }

  /** {@link Device#headset}, for the headset's own classes. */
  public static boolean headset() {
    return Device.headset();
  }

  /** `setMainWindowSize` of a headset's front activity: its window's size, not the display's. */
  public static void xrWindow(Activity activity, int width, int height) {
    activity.getWindow().setLayout(width, height);
  }

  /** A file of the simulated device's, beside the app's data; null without a data slot. */
  public static Path deviceFile(String name) {
    Path dir = SlotDevice.currentDir();
    return dir == null ? null : dir.resolve(name);
  }

  /** A DOWN, MOVE, UP or CANCEL. True when it lifted the last finger of a touch a window had. */
  private boolean dispatchTouch(SimWindow.Event e, long now, List<Due> missed) {
    if (Device.headset()) {
      missed = missed.stream().map(m -> new Due(onPanel(m.event()), m.at())).toList();
      e = onPanel(e);
      if (e.type() == SimWindow.DOWN && touchPanel == null && dev.apksim.xr.XrScene.spatial()) {
        looseFingers = 1 << (int) e.value();  // the room: no window's
        return false;
      }
    } else {
      touchPanel = null;
    }
    if (e.type() == SimWindow.DOWN) TouchMode.set(true);  // a touch on the screen enters touch mode, as on a device
    // Three-button navigation: the bar's window takes the touches that go down on it, as SystemUI's does.
    String button = e.type() == SimWindow.DOWN || buttonFinger >= 0 ? SystemBars.buttonTouch(e.type(), e.x(), e.y(), w, h) : null;
    if (button != null) {
      if (e.type() == SimWindow.DOWN) buttonFinger = (int) e.value();
      else if (e.type() != SimWindow.MOVE) endTouch();
      // Next, ahead of what is queued behind the touch (an `open` waiting for its turn).
      if (button.equals("back")) pendingScript.addFirst(new SimWindow.Event(SimWindow.BACK, 0, 0, 0));
      if (button.equals("home")) {
        try {
          runCommand(new String[] {"home"});
        } catch (Exception x) {
          System.err.println("[apksim] nav button: home: " + x);
        }
      }
      // recents: a single app has none (the system shell, `apksim os`, draws its own buttons and takes their touches)
      return false;
    }
    boolean move = e.type() == SimWindow.MOVE;
    // A swipe in from a bar the app hid shows it. This MOVE can be another finger's: the first one's place goes below.
    if (!move || touchTarget == null) SystemBars.touch(e.type(), e.x(), e.y(), rootViews(), h);
    if (e.type() == SimWindow.DOWN) {
      downTime = now;
      lastDown = Math.round(e.x()) + "," + Math.round(e.y());
      List<View> roots = rootViews();
      if (touchPanel != null) roots = dev.apksim.xr.XrScene.on(touchPanel, roots);
      for (int i = roots.size() - 1; i >= 0 && touchTarget == null; i--) {
        if (!isUntouchable(roots.get(i))) touchTarget = roots.get(i);  // the fallback: the topmost window that takes touches
      }
      for (int i = roots.size() - 1; i >= 0; i--) {
        View r = roots.get(i);
        // FLAG_NOT_TOUCHABLE: InputDispatcher never targets the window, inside it or not (an overlay above the activity).
        if (isUntouchable(r)) continue;
        // A hidden window (a stopped activity's) is not drawn, so it takes no touches either.
        if (r.getVisibility() != View.VISIBLE || r.getWidth() == 0 || r.getHeight() == 0) continue;
        int[] at = position(r);
        boolean inside = e.x() >= at[0] && e.x() < at[0] + r.getWidth() && e.y() >= at[1] && e.y() < at[1] + r.getHeight()
            && (!AppProcesses.on || AwayActivity.takes(r, e.x(), e.y()));
        touchTarget = r;
        if (inside || !isTouchThrough(r)) break;
      }
      if (touchTarget == null) {  // no window (the last activity finished, a start may follow): nothing to touch
        looseFingers = 1 << (int) e.value();
        return false;
      }
      int[] at = position(touchTarget);
      touchDx = at[0];
      touchDy = at[1];
      sendOutsideTouches(roots, touchTarget, e, now);
      firstFinger = (int) e.value();
      setFinger(firstFinger, e.x(), e.y());
      unbufferedAsked(touchTarget);  // forgets what an earlier gesture's moves asked for
      sendFinger(MotionEvent.ACTION_DOWN, firstFinger, e.x(), e.y(), now, List.of());
      unbuffered = touchTarget != null && unbufferedAsked(touchTarget);
      return false;
    }
    if (touchTarget == null || fingers.isEmpty()) {
      if (!move) endTouch();
      return false;
    }
    if (move) {
      int id = (int) e.value();
      setFinger(id, e.x(), e.y());
      float[] swipe = fingers.get(firstFinger);
      if (swipe != null) SystemBars.touch(SimWindow.MOVE, swipe[0], swipe[1], rootViews(), h);
      if (fingers.size() > 1) {
        sendFingers(MotionEvent.ACTION_MOVE, 0, now);
      } else {
        int only = fingers.firstKey();
        float[] at = fingers.get(only);
        sendFinger(MotionEvent.ACTION_MOVE, only, at[0], at[1], now, only == id ? missed : List.of());
      }
      return false;
    }
    if (e.type() == SimWindow.CANCEL) {
      if (e.value() == 0 && fingers.containsKey(0)) setFinger(0, e.x(), e.y());  // `touch cancel X Y`; -1: all where they are
      int first = fingers.firstKey();
      float[] at = fingers.get(first);
      if (fingers.size() > 1) sendFingers(MotionEvent.ACTION_CANCEL, 0, now);
      else sendFinger(MotionEvent.ACTION_CANCEL, first, at[0], at[1], now, List.of());
      endTouch();
      return false;
    }
    // A release ends the gesture even if a client left other fingers down: they lift first, the highest id first.
    int last = fingers.firstKey();
    setFinger(last, e.x(), e.y());
    lifting = true;
    try {
      while (fingers.size() > 1) {
        sendFingers(MotionEvent.ACTION_POINTER_UP, fingers.lastKey(), now);
        fingers.pollLastEntry();
      }
      sendFinger(MotionEvent.ACTION_UP, last, e.x(), e.y(), now, missed);
    } finally {
      lifting = false;
    }
    endTouch();
    return true;
  }

  private void endTouch() {
    fingers.clear();
    fingersDirty = false;
    dirtyMove = null;
    firstFinger = buttonFinger = -1;
    looseFingers = 0;
    activeGesture = 0;
    pair = false;
    touchTarget = null;
    touchPanel = null;
    unbuffered = false;
  }

  private void setFinger(int id, float x, float y) {
    float[] at = fingers.get(id);
    if (at == null) {
      fingers.put(id, new float[] {x, y});
    } else {
      at[0] = x;
      at[1] = y;
    }
  }

  /**
   * An event of the only finger down, as a device delivers it: raw coordinates on the screen, x and y in the window
   * (Compose reads the raw ones and takes the window's position off them). Its samples oldest first: the last one is the
   * event itself, those before it ({@code missed}) are its history.
   */
  private void sendFinger(int action, int id, float x, float y, long now, List<Due> missed) {
    fingersDirty = false;
    MotionEvent m;
    if (missed.isEmpty()) {
      m = touchOne(action, id, now, x, y);
    } else {
      Due first = missed.get(0);
      m = touchOne(action, id, first.at(), first.event().x(), first.event().y());
      m.offsetLocation(touchDx, touchDy);  // the samples are on the screen, as the first one was
      for (int i = 1; i < missed.size(); i++) {
        Due s = missed.get(i);
        m.addBatch(s.at(), s.event().x(), s.event().y(), 1f, 1f, 0);
      }
      m.addBatch(now, x, y, 1f, 1f, 0);
      m.offsetLocation(-touchDx, -touchDy);
    }
    View target = touchTarget;
    try {
      withPkg(packageOfView(target), () -> target.dispatchTouchEvent(m));
    } finally {
      m.recycle();
    }
  }

  /** {@link #touch} for one finger, with nothing allocated but the event: most moves are one's. */
  private MotionEvent touchOne(int action, int id, long at, float x, float y) {
    if (oneProp == null) {
      oneProp = new MotionEvent.PointerProperties[] {new MotionEvent.PointerProperties()};
      oneCoord = new MotionEvent.PointerCoords[] {new MotionEvent.PointerCoords()};
    }
    oneProp[0].id = id;
    oneProp[0].toolType = MotionEvent.TOOL_TYPE_FINGER;  // in every event: Compose cancels a gesture whose tool type changes
    MotionEvent.PointerCoords c = oneCoord[0];
    c.clear();
    c.x = x;
    c.y = y;
    c.pressure = 1;
    c.size = 1;
    MotionEvent m = MotionEvent.obtain(downTime, at, action, 1, oneProp, oneCoord, 0, 0, 1f, 1f,
        ShadowSimInputManagerGlobal.TOUCHSCREEN_ID, 0, InputDevice.SOURCE_TOUCHSCREEN, 0);
    m.offsetLocation(-touchDx, -touchDy);  // raw on the screen, x and y in the window
    return m;
  }

  /**
   * As InputDispatcher on ACTION_DOWN: every window above the touched one that has FLAG_WATCH_OUTSIDE_TOUCH and does
   * not contain the point gets an ACTION_OUTSIDE (coordinates in its own window). Compose's Popup sets the flag and
   * dismisses on it, so an outside tap closes tooltips, popovers and dropdowns whether or not they are focusable.
   */
  private void sendOutsideTouches(List<View> roots, View target, SimWindow.Event e, long now) {
    int from = roots.indexOf(target) + 1;
    if (from <= 0) return;
    for (int i = from; AppProcesses.on && i < roots.size(); i++) {
      if (roots.get(i).getVisibility() == View.VISIBLE && TestActivities.activityOf(roots.get(i)) instanceof AwayActivity a
          && !a.sameProcess(TestActivities.activityOf(target))) a.outside(e.x(), e.y());  // that process sees to its own as it gets the touch
    }
    sendOutsideTouches(roots, from, e, now);
  }

  private void sendOutsideTouches(List<View> roots, int from, SimWindow.Event e, long now) {
    List<View> watchers = new java.util.ArrayList<>();
    for (int i = from; i < roots.size(); i++) {
      View r = roots.get(i);
      if (isUntouchable(r) || r.getVisibility() != View.VISIBLE || r.getWidth() == 0 || r.getHeight() == 0) continue;
      if (!(r.getLayoutParams() instanceof WindowManager.LayoutParams wl)
          || (wl.flags & WindowManager.LayoutParams.FLAG_WATCH_OUTSIDE_TOUCH) == 0) continue;
      int[] at = position(r);
      boolean inside = e.x() >= at[0] && e.x() < at[0] + r.getWidth() && e.y() >= at[1] && e.y() < at[1] + r.getHeight();
      if (!inside) watchers.add(r);
    }
    for (View r : watchers) {  // collected first: a dismissal removes the window from the stack
      int[] at = position(r);
      MotionEvent m = MotionEvent.obtain(downTime, now, MotionEvent.ACTION_OUTSIDE, e.x(), e.y(), 1f, 1f, 0, 1f, 1f,
          ShadowSimInputManagerGlobal.TOUCHSCREEN_ID, 0);
      m.offsetLocation(-at[0], -at[1]);
      m.setSource(InputDevice.SOURCE_TOUCHSCREEN);
      try {
        withPkg(packageOfView(r), () -> r.dispatchTouchEvent(m));
      } finally {
        m.recycle();
      }
    }
  }

  /** FLAG_NOT_TOUCHABLE: InputDispatcher never targets the window with a pointer event, inside it or not. */
  private static boolean isUntouchable(View root) {
    return root.getLayoutParams() instanceof WindowManager.LayoutParams wl
        && (wl.flags & WindowManager.LayoutParams.FLAG_NOT_TOUCHABLE) != 0 || AppProcesses.on && AwayActivity.untouchable(root);
  }

  /**
   * Whether a touch outside this window goes on to the windows behind it. As InputDispatcher's isTouchModal: a window
   * is touch-modal only when it is focusable and has no FLAG_NOT_TOUCH_MODAL, so a non-focusable popup (a slider's
   * value tooltip) takes only the touches inside it. Robolectric's UiAutomation injection, used in test runs, has the
   * same rule.
   */

  private static boolean isTouchThrough(View root) {
    ViewGroup.LayoutParams lp = root.getLayoutParams();
    return lp instanceof WindowManager.LayoutParams wl
        && (wl.flags & (WindowManager.LayoutParams.FLAG_NOT_TOUCH_MODAL | WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE
            | WindowManager.LayoutParams.FLAG_NOT_TOUCHABLE)) != 0 || AppProcesses.on && AwayActivity.touchThrough(root);
  }

  // Two fingers (Option-drag, trackpad pinch and rotate, the `pinch` command): the first finger follows the event,
  // the second mirrors it around a centre, or with value 1 keeps its offset so both move together.
  private float centreX;
  private float centreY;
  private float offsetX;
  private float offsetY;
  private boolean parallel;

  /**
   * `touch ...`: queues its events once all of the line is read, so a wrong one does nothing. {@code gesture}: the injected
   * one that a `down` begins or that a `cancel` is for ({@link Control.Pending#gesture}), 0 for none.
   */
  private void queueTouch(String[] a, long gesture) {
    String action = a.length > 1 ? a[1] : "";
    boolean named = action.equals("move") && a.length > 2 && a[2].equals("id");
    if (action.equals("move")) {
      int from = named ? 3 : 4;
      if (a.length < (named ? 6 : 4) || (a.length - from) % 3 != 0) throw new IllegalArgumentException("touch move X Y [ID X Y]... or touch move id ID X Y [ID X Y]...");
      List<SimWindow.Event> moves = new ArrayList<>();
      int seen = named ? 0 : 1;
      for (int i = from; i < a.length; i += 3) {
        int id = named ? pointerId(a[i]) : finger(a[i]);
        if ((seen & 1 << id) != 0) throw new IllegalArgumentException("finger " + id + " is named twice");
        seen |= 1 << id;
        boolean last = named && i + 3 == a.length;
        moves.add(new SimWindow.Event(last ? SimWindow.MOVE : named ? SimWindow.POINTER_MOVE : SimWindow.SECOND_MOVE,
            finite(a[i + 1]), finite(a[i + 2]), id));
      }
      if (!named) moves.add(new SimWindow.Event(SimWindow.MOVE, finite(a[2]), finite(a[3]), 0));
      for (SimWindow.Event m : moves) queueTouch(m, null, gesture);
      return;
    }
    if (action.equals("cancel") && a.length == 2) {
      queueTouch(new SimWindow.Event(SimWindow.CANCEL, 0, 0, -1), null, gesture);
      return;
    }
    boolean further = action.equals("second-down") || action.equals("second-up");
    if (a.length != 4 && (action.equals("cancel") || (further ? a.length < 5 || (a.length - 5) % 3 != 0 : a.length != 5))) {
      throw new IllegalArgumentException("touch down|up X Y [ID], touch second-down|second-up X Y [ID [OTHER_ID X Y]...] or touch cancel [X Y]");
    }
    float x = finite(a[2]), y = finite(a[3]);
    int id = a.length >= 5 ? pointerId(a[4]) : -1;  // -1: none given
    float[] others = a.length > 5 ? new float[a.length - 5] : null;
    int seen = others == null ? 0 : 1 << id;
    for (int i = 5; i < a.length; i += 3) {
      int other = pointerId(a[i]);
      if ((seen & 1 << other) != 0) throw new IllegalArgumentException("finger " + other + " is named twice");
      seen |= 1 << other;
      others[i - 5] = other;
      others[i - 4] = finite(a[i + 1]);
      others[i - 3] = finite(a[i + 2]);
    }
    queueTouch(switch (action) {
      case "down" -> new SimWindow.Event(SimWindow.DOWN, x, y, Math.max(0, id));
      case "up" -> new SimWindow.Event(SimWindow.UP, x, y, id + 1);
      case "cancel" -> new SimWindow.Event(SimWindow.CANCEL, x, y, 0);
      case "second-down" -> new SimWindow.Event(id == 0 ? SimWindow.POINTER_DOWN : SimWindow.SECOND_DOWN, x, y, Math.max(0, id));
      case "second-up" -> new SimWindow.Event(id == 0 ? SimWindow.POINTER_UP : SimWindow.SECOND_UP, x, y, Math.max(0, id));
      default -> throw new IllegalArgumentException("touch down|move|up|cancel|second-down|second-up X Y");
    }, others, gesture);
  }

  private void queueTouch(SimWindow.Event e, float[] others, long gesture) {
    if (others != null) bundledCoords.put(e, others);
    if (gesture != 0) gestures.put(e, gesture);
    pendingScript.add(e);
  }

  private static float finite(String s) {
    float f = Float.parseFloat(s);
    if (!Float.isFinite(f)) throw new IllegalArgumentException("not a place: " + s);
    return f;
  }

  private static int pointerId(String s) {
    int id = Integer.parseInt(s);
    if (id < 0 || id > 31) throw new IllegalArgumentException("a pointer id is 0 to 31, not " + s);
    return id;
  }

  /** A further finger's pointer id in `touch move X Y ID X Y`, which begins with finger 0. */
  private static int finger(String s) {
    int id = Integer.parseInt(s);
    if (id < 1 || id > 31) throw new IllegalArgumentException("a finger after the first is 1 to 31, not " + s);
    return id;
  }

  private void dispatchTouch2(SimWindow.Event e, long now, List<Due> missed) {
    if (e.type() == SimWindow.TOUCH2_CENTRE) {
      centreX = e.x();
      centreY = e.y();
      return;
    }
    float x1 = e.x();
    float y1 = e.y();
    if (e.type() == SimWindow.TOUCH2_DOWN) TouchMode.set(true);
    if (e.type() == SimWindow.TOUCH2_DOWN) {
      parallel = e.value() == 1;
      offsetX = 2 * (centreX - x1);
      offsetY = 2 * (centreY - y1);
    }
    float x2 = secondX(x1);
    float y2 = secondY(y1);
    if (TapSpots.on) TapSpots.two(e.type(), x1, y1, x2, y2);
    if (e.type() == SimWindow.TOUCH2_DOWN) {
      dispatchTouch(new SimWindow.Event(SimWindow.DOWN, x1, y1, 0), now, List.of());
      pair = true;
      if (touchTarget != null) {
        fingers.put(1, onTouchPanel(x2, y2));
        sendFingers(MotionEvent.ACTION_POINTER_DOWN, 1, now);
      }
    } else if (touchTarget != null && e.type() == SimWindow.TOUCH2_MOVE) {
      fingers.put(0, onTouchPanel(x1, y1));
      fingers.put(1, onTouchPanel(x2, y2));
      // The missed moves first, as its history (dispatchTouch).
      Due own = new Due(e, now), first = missed.isEmpty() ? own : missed.get(0);
      MotionEvent m = twoFingersAt(MotionEvent.ACTION_MOVE, first.at(), first.event().x(), first.event().y(),
          secondX(first.event().x()), secondY(first.event().y()));
      for (int i = 1; i <= missed.size(); i++) {
        Due s = i < missed.size() ? missed.get(i) : own;
        float[] one = onTouchPanel(s.event().x(), s.event().y());
        float[] two = onTouchPanel(secondX(s.event().x()), secondY(s.event().y()));
        m.addBatch(s.at(), pairCoords(one[0] - touchDx, one[1] - touchDy, two[0] - touchDx, two[1] - touchDy), 0);
      }
      View target = touchTarget;
      try {
        withPkg(packageOfView(target), () -> target.dispatchTouchEvent(m));
      } finally {
        m.recycle();
      }
    } else if (e.type() == SimWindow.TOUCH2_UP) {
      if (fingers.size() > 1 && fingers.containsKey(1)) {
        fingers.put(0, onTouchPanel(x1, y1));
        fingers.put(1, onTouchPanel(x2, y2));
        sendFingers(MotionEvent.ACTION_POINTER_UP, 1, now);
        dropFinger(1);
      }
      // On a navigation button or in the room it is no press of one finger.
      dispatchTouch(new SimWindow.Event(touchTarget != null ? SimWindow.UP : SimWindow.CANCEL, x1, y1, 0), now, List.of());
    }
  }

  /** Two fingers at places on the screen, which on a headset are on the panel the first went down on. */
  private MotionEvent twoFingersAt(int action, long now, float x1, float y1, float x2, float y2) {
    float[] a = onTouchPanel(x1, y1), b = onTouchPanel(x2, y2);
    return twoFingers(action, now, a[0], a[1], b[0], b[1]);
  }

  private float[] onTouchPanel(float x, float y) {
    return touchPanel == null ? new float[] {x, y} : dev.apksim.xr.XrScene.onPanel(touchPanel, x, y);
  }

  /** Where the second finger is with the first at x: as far from it as it went down, or on the other side of the centre. */
  private float secondX(float x) {
    return parallel ? x + offsetX : 2 * centreX - x;
  }

  private float secondY(float y) {
    return parallel ? y + offsetY : 2 * centreY - y;
  }

  /** The pointer id of a POINTER_* event, or of a SECOND_* one: 1 where none was given. */
  private static int fingerId(SimWindow.Event e) {
    return e.type() >= SimWindow.POINTER_DOWN ? (int) e.value() : Math.max(1, (int) e.value());
  }

  /** One event with every finger that is down; {@code id}: the one a POINTER_DOWN or POINTER_UP is about. */
  private void sendFingers(int action, int id, long now) {
    fingersDirty = false;
    View target = touchTarget;
    MotionEvent event = touch(action, id, now, fingers);
    try {
      withPkg(packageOfView(target), () -> target.dispatchTouchEvent(event));
    } finally {
      event.recycle();
    }
  }

  private MotionEvent twoFingers(int action, long now, float x1, float y1, float x2, float y2) {
    return touch(action, 1, now, new java.util.TreeMap<>(java.util.Map.of(0, new float[] {x1, y1}, 1, new float[] {x2, y2})));
  }

  private MotionEvent touch(int action, int id, long now, java.util.TreeMap<Integer, float[]> fingers) {
    int n = fingers.size();
    MotionEvent.PointerProperties[] props = new MotionEvent.PointerProperties[n];
    MotionEvent.PointerCoords[] coords = new MotionEvent.PointerCoords[n];
    int i = 0;
    for (java.util.Map.Entry<Integer, float[]> f : fingers.entrySet()) {
      props[i] = new MotionEvent.PointerProperties();
      props[i].id = f.getKey();
      props[i].toolType = MotionEvent.TOOL_TYPE_FINGER;
      coords[i] = new MotionEvent.PointerCoords();
      coords[i].x = f.getValue()[0];
      coords[i].y = f.getValue()[1];
      coords[i].pressure = 1;
      coords[i].size = 1;
      i++;
    }
    int masked = action == MotionEvent.ACTION_POINTER_DOWN || action == MotionEvent.ACTION_POINTER_UP
        ? action | (fingers.headMap(id).size() << MotionEvent.ACTION_POINTER_INDEX_SHIFT) : action;
    MotionEvent m = MotionEvent.obtain(downTime, now, masked, n, props, coords, 0, 0, 1f, 1f,
        ShadowSimInputManagerGlobal.TOUCHSCREEN_ID, 0, InputDevice.SOURCE_TOUCHSCREEN, 0);
    m.offsetLocation(-touchDx, -touchDy);  // raw on the screen, x and y in the window
    return m;
  }

  private static MotionEvent.PointerCoords[] pairCoords(float x1, float y1, float x2, float y2) {
    MotionEvent.PointerCoords[] coords = {new MotionEvent.PointerCoords(), new MotionEvent.PointerCoords()};
    coords[0].x = x1;
    coords[0].y = y1;
    coords[1].x = x2;
    coords[1].y = y2;
    for (MotionEvent.PointerCoords c : coords) c.pressure = c.size = 1;
    return coords;
  }

  /** The topmost window, not an untouchable overlay's. */
  private static View wheelTarget(List<View> roots) {
    for (int i = roots.size() - 1; i >= 0; i--) if (!isUntouchable(roots.get(i))) return roots.get(i);
    return null;
  }

  private void dispatchWheel(SimWindow.Event e, long now, boolean rotary) {
    MotionEvent.PointerProperties props = new MotionEvent.PointerProperties();
    props.id = 0;
    props.toolType = MotionEvent.TOOL_TYPE_MOUSE;
    MotionEvent.PointerCoords coords = new MotionEvent.PointerCoords();
    coords.x = e.x();
    coords.y = e.y();
    // On a watch the wheel is the crown: rotary input (what Wear's rotary scrolling reads), not a mouse wheel.
    if (rotary) props.toolType = MotionEvent.TOOL_TYPE_UNKNOWN;
    coords.setAxisValue(rotary ? MotionEvent.AXIS_SCROLL : MotionEvent.AXIS_VSCROLL, e.value());
    boolean crown = rotary && Device.current().watch();
    MotionEvent m = MotionEvent.obtain(now, now, MotionEvent.ACTION_SCROLL, 1,
        new MotionEvent.PointerProperties[] {props}, new MotionEvent.PointerCoords[] {coords},
        0, 0, 1f, 1f, crown ? ShadowSimInputManagerGlobal.ROTARY_ENCODER_ID : 0, 0,
        rotary ? InputDevice.SOURCE_ROTARY_ENCODER : InputDevice.SOURCE_MOUSE, 0);
    List<View> roots = rootViews();
    // Rotary input goes to the focused window, as keys do; a mouse wheel to the topmost.
    View top = rotary ? keyTarget(roots) : wheelTarget(roots);
    if (top != null) {
      View target = top;
      int[] at = position(target);
      m.offsetLocation(-at[0], -at[1]);  // raw on the screen, x and y in the window
      // Robolectric's ShadowInputEvent returns a stored device instead of resolving the event ID.
      // Clear it before the pooled event can be reused for a different source.
      try {
        if (crown) {
          org.robolectric.shadows.ShadowInputEvent shadow = org.robolectric.shadow.api.Shadow.extract(m);
          shadow.setDevice(InputDevice.getDevice(m.getDeviceId()));
          try {
            withPkg(packageOfView(target), () -> target.dispatchGenericMotionEvent(m));
          } finally {
            shadow.setDevice(null);
          }
        } else {
          withPkg(packageOfView(target), () -> target.dispatchGenericMotionEvent(m));
        }
      } finally {
        m.recycle();
      }
      return;
    }
    m.recycle();
  }

  /** A raw key press; the window sends meta 0, and the `key` command can add modifiers. */
  private void sendKey(int code, int meta, long now) {
    List<View> roots = rootViews();
    View root = keyTarget(roots);
    if (root == null) return;
    // As a hardware keyboard sends a shortcut: each modifier pressed first and released last, and every event
    // marked as coming from a keyboard. Compose ignores Ctrl+A and the like without that.
    int[] modifiers = {KeyEvent.KEYCODE_CTRL_LEFT, KeyEvent.KEYCODE_SHIFT_LEFT, KeyEvent.KEYCODE_ALT_LEFT, KeyEvent.KEYCODE_META_LEFT};
    int[] masks = {KeyEvent.META_CTRL_ON, KeyEvent.META_SHIFT_ON, KeyEvent.META_ALT_ON, KeyEvent.META_META_ON};
    int held = 0;
    for (int i = 0; i < modifiers.length; i++) {
      if ((meta & masks[i]) == 0) continue;
      held |= masks[i] | metaSide(masks[i]);
      sendKeyEvent(root, keyboardEvent(now, KeyEvent.ACTION_DOWN, modifiers[i], held));
    }
    sendKeyEvent(root, keyboardEvent(now, KeyEvent.ACTION_DOWN, code, meta));
    sendKeyEvent(root, keyboardEvent(now, KeyEvent.ACTION_UP, code, meta));
    keyUnanswered = true;
    textUnanswered = types(code, meta);
    focusUnsettled = movesFocus(code, focusOf(keyTarget(rootViews())));
    for (int i = modifiers.length - 1; i >= 0; i--) {
      if ((meta & masks[i]) == 0) continue;
      held &= ~(masks[i] | metaSide(masks[i]));
      sendKeyEvent(root, keyboardEvent(now, KeyEvent.ACTION_UP, modifiers[i], held));
    }
  }

  /**
   * A key event to its window, unless leaving touch mode used it up (TouchMode.key: a device's early input stage). One
   * that no view takes then moves the focus. Not a pasted one (sendChar): an IME's text moves nothing.
   */
  static void sendKeyEvent(View root, KeyEvent k) {
    withPkgStatic(packageOfView(root), () -> {
      if (TouchMode.key(root, k) || root.dispatchKeyEvent(k)) return;
      if (k.getAction() == KeyEvent.ACTION_DOWN && (k.getFlags() & KeyEvent.FLAG_KEEP_TOUCH_MODE) == 0) moveFocus(root, k);
    });
  }

  /**
   * An arrow or Tab moves the focus between views (issue 1221), by ViewRootImpl's own last step for a key:
   * ViewPostImeInputStage.performFocusNavigation, which dispatching to the views directly goes past. Nothing for other
   * keys, nor when the key closed its window.
   */
  private static void moveFocus(View root, KeyEvent k) {
    Object vri = root.getViewRootImpl();
    if (vri == null) return;
    for (Object stage = ReflectionHelpers.getField(vri, "mFirstPostImeInputStage"); stage != null; stage = ReflectionHelpers.getField(stage, "mNext")) {
      if (!stage.getClass().getSimpleName().equals("ViewPostImeInputStage")) continue;
      ReflectionHelpers.callInstanceMethod(stage, "performFocusNavigation", ReflectionHelpers.ClassParameter.from(KeyEvent.class, k));
      return;
    }
  }

  private static int metaSide(int mask) {
    return mask == KeyEvent.META_CTRL_ON ? KeyEvent.META_CTRL_LEFT_ON : mask == KeyEvent.META_SHIFT_ON ? KeyEvent.META_SHIFT_LEFT_ON
        : mask == KeyEvent.META_ALT_ON ? KeyEvent.META_ALT_LEFT_ON : KeyEvent.META_META_LEFT_ON;
  }

  private static KeyEvent keyboardEvent(long now, int action, int code, int meta) {
    return new KeyEvent(now, now, action, code, 0, meta, KeyCharacterMap.VIRTUAL_KEYBOARD, 0, 0, InputDevice.SOURCE_KEYBOARD);
  }

  /**
   * The window key events go to: the topmost window that is shown, has a size and takes focus (no FLAG_NOT_FOCUSABLE),
   * as a device's input dispatcher gives keys to the focused window. An empty overlay added after the activity's window
   * (issue 123) is hidden or zero-sized, so it gets no keys, and a focusable dialog above the activity gets them. Window
   * focus is not used: in a snapshot run the activity's window keeps it while a dialog is on top. Null when none qualifies.
   */
  static View keyTarget(List<View> roots) {
    if (Device.headset() && dev.apksim.xr.XrScene.spatial()) {  // panels are side by side: the one touched last (onPanel)
      for (View r : roots) if (ShadowSimWindowManagerImpl.hasFocus(r)) return r;
    }
    return focusableWindow(roots, 0);
  }

  static View focusableWindow(List<View> roots, int excludedFlags) {
    for (int i = roots.size() - 1; i >= 0; i--) {
      View r = roots.get(i);
      if (r.getVisibility() != View.VISIBLE || r.getWidth() == 0 || r.getHeight() == 0) continue;
      ViewGroup.LayoutParams lp = r.getLayoutParams();
      if (lp instanceof WindowManager.LayoutParams wl
          && (wl.flags & (WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE | excludedFlags)) != 0) continue;
      return r;
    }
    return null;
  }

  private char pendingHighSurrogate;

  /**
   * Whether the characters being typed from the script queue, or one of the window's, have one no key types among them; null between such runs.
   * A view that answers keys later than it takes them (Flutter's: Dart is asked first, on its own thread) would get
   * "h" of "h\u00e9" after the committed "\u00e9", so the whole run goes to it as committed text ({@link #commitsForLateKeys}).
   */
  private Boolean committingRun;
  /** Whether the last input was a key (or a tap) such a view may not have answered yet: a commit waits KEY_ANSWER_NANOS after it. */
  private boolean keyUnanswered;
  /**
   * Whether that key typed nothing and may move the focus (Tab, Enter), or it was a tap: any character waits then. Until the answer the view
   * still tells of the field before, so FlightRecorder took the first letters of a password for a name's.
   */
  private boolean focusUnsettled;

  /**
   * Whether the last input put text in a field, which such a view may not have in yet: a key that types nothing waits then.
   * Flutter's engine asks Dart about a letter and puts it in on the answer, but Dart moves the caret at once, and told the
   * engine of the text without the letter (an arrow right after Enter took the line break away).
   */
  private boolean textUnanswered;

  /** Whether a key puts a character in a text field: not Tab, nor a shortcut. */
  private static boolean types(int code, int meta) {
    if ((meta & (KeyEvent.META_CTRL_ON | KeyEvent.META_ALT_ON | KeyEvent.META_META_ON)) != 0) return false;
    if (code == KeyEvent.KEYCODE_ENTER || code == KeyEvent.KEYCODE_NUMPAD_ENTER) return true;
    return KeyCharacterMap.load(KeyCharacterMap.VIRTUAL_KEYBOARD).get(code, meta) >= ' ';
  }

  /** Tab and Enter, and the arrows in a view with widgets of its own (Flutter): in a game they are its controls, and the letters after them may not wait. */
  private static boolean movesFocus(int code, View focused) {
    if (code == KeyEvent.KEYCODE_TAB || code == KeyEvent.KEYCODE_ENTER || code == KeyEvent.KEYCODE_NUMPAD_ENTER) return true;
    boolean arrow = code == KeyEvent.KEYCODE_DPAD_UP || code == KeyEvent.KEYCODE_DPAD_DOWN || code == KeyEvent.KEYCODE_DPAD_LEFT || code == KeyEvent.KEYCODE_DPAD_RIGHT;
    return arrow && focused != null && LateTrees.drawsItsOwn(focused);
  }
  private static final long KEY_ANSWER_NANOS = 100_000_000L;

  private boolean waitingForKey(SimWindow.Event e, ArrayDeque<SimWindow.Event> queue, long elapsed) {
    if (e.type() != SimWindow.CHAR) committingRun = null;
    else if (committingRun == null) committingRun = runNeedsCommit(queue);
    if (elapsed >= KEY_ANSWER_NANOS) return false;
    if (committingRun != null) return waitsForKey((char) e.value(), e.y() == SimWindow.PASTED);
    return e.type() == SimWindow.KEY && textUnanswered && !types((int) e.value(), (int) e.x())
        && mayAnswerKeysLate(keyTarget(rootViews()));
  }

  private boolean runNeedsCommit(ArrayDeque<SimWindow.Event> queue) {
    for (SimWindow.Event e : queue) {
      if (e.type() != SimWindow.CHAR) return false;
      if (!hasMappedKey(keysOf((char) e.value()))) return true;
    }
    return false;
  }

  /** Whether the script queue's next character waits for the answer to the key before it. */
  private boolean waitsForKey(char ch, boolean pasted) {
    if (pendingHighSurrogate != 0) return false;  // its first half has waited
    if (pageUnanswered(focusOf(keyTarget(rootViews())))) return true;
    return keyUnanswered && (focusUnsettled ? noTextEditor(focusOf(keyTarget(rootViews()))) : commitsForLateKeys(ch, pasted));
  }

  /**
   * A WebView whose page has not answered its last key or touch (dev.apksim.webview): any of them may move the focus, a full
   * field to the next one too, and until then it tells of the field before.
   */
  private static boolean pageUnanswered(View focused) {
    return drawingElsewhere != null && focused instanceof android.webkit.WebView && dev.apksim.webview.Mac.unanswered(focused, KEY_ANSWER_NANOS);
  }

  /**
   * Whether a character is committed to a view that may answer keys late: no key types it, or another of its run, or it
   * was pasted (the window's run is not all here yet as it begins). Not Enter.
   */
  private boolean commitsForLateKeys(char ch, boolean pasted) {
    return ch >= ' ' && (pasted || committingRun == Boolean.TRUE || !hasMappedKey(keysOf(ch))) && mayAnswerKeysLate(keyTarget(rootViews()));
  }

  /**
   * Whether the focused view has an input connection though it does not call itself a text editor
   * (onCheckIsTextEditor), as Flutter's does: its text field is not a view, and its keys go through another thread.
   */
  private static boolean mayAnswerKeysLate(View root) {
    View focused = focusOf(root);
    return noTextEditor(focused) && ShadowSimInputMethodManager.connectionTo(focused) != null;
  }

  /** Whether the focused view does not call itself a text editor. Between two fields Flutter's has no connection either. */
  private static boolean noTextEditor(View focused) {
    return focused != null && !focused.onCheckIsTextEditor();
  }

  private static View focusOf(View root) {
    return root == null ? null : root.findFocus();
  }

  private static KeyEvent[] keysOf(char ch) {
    return KeyCharacterMap.load(KeyCharacterMap.VIRTUAL_KEYBOARD).getEvents(new char[] {ch});
  }

  /** PASTED: text put in whole, as an IME commits it; its key events keep touch mode (FLAG_KEEP_TOUCH_MODE), as an IME's do. */
  private void sendChar(char ch, long now, boolean pasted) {
    List<View> roots = rootViews();
    View root = keyTarget(roots);
    if (root == null) {
      pendingHighSurrogate = 0;
      return;
    }
    if (Character.isHighSurrogate(ch)) {
      pendingHighSurrogate = ch;
      return;
    }
    if (pendingHighSurrogate != 0) {
      char hi = pendingHighSurrogate;
      pendingHighSurrogate = 0;
      if (Character.isLowSurrogate(ch)) {
        commitText(root, new String(new char[] {hi, ch}), now, pasted);
        keyUnanswered = false;
        textUnanswered = true;
        return;
      }
      commitText(root, String.valueOf(hi), now, pasted);
    }
    textUnanswered = true;
    KeyEvent[] events = keysOf(ch);
    if (hasMappedKey(events) && !commitsForLateKeys(ch, pasted)) {
      for (KeyEvent k : events) {
        sendKeyEvent(root, pasted ? KeyEvent.changeFlags(k, k.getFlags() | KeyEvent.FLAG_KEEP_TOUCH_MODE) : k);
      }
      keyUnanswered = true;
      focusUnsettled = ch < ' ';
    } else {
      commitText(root, String.valueOf(ch), now, pasted);
      keyUnanswered = false;
    }
  }

  private static boolean hasMappedKey(KeyEvent[] events) {
    if (events == null || events.length == 0) return false;
    for (KeyEvent k : events) {
      if (k.getKeyCode() != KeyEvent.KEYCODE_UNKNOWN) return true;
    }
    return false;
  }

  /**
   * Text no key types, committed as an input method does: through the connection the focused view already has
   * ({@link ShadowSimInputMethodManager}). A view InputMethodManager does not serve is asked for one of its own: in a
   * snapshot run the activity's window keeps the focus while a dialog is on top.
   */
  private void commitText(View root, String text, long now, boolean pasted) {
    withPkg(packageOfView(root), () -> {
      View focused = root.findFocus();
      View target = focused != null ? focused : root;
      android.view.inputmethod.InputConnection served = ShadowSimInputMethodManager.serves(target)
          ? ShadowSimInputMethodManager.connectionTo(target)
          : target.onCreateInputConnection(new android.view.inputmethod.EditorInfo());
      // Not served yet though an editor: Compose restarts its input in the frame after the focus.
      android.view.inputmethod.InputConnection ic = served == null && target.onCheckIsTextEditor()
          ? target.onCreateInputConnection(new android.view.inputmethod.EditorInfo()) : served;
      if (ic != null) {
        android.os.Handler h = ic.getHandler();  // an editor on another thread names it
        if (h == null || h.getLooper().isCurrentThread()) ic.commitText(text, 1);
        else h.post(() -> ic.commitText(text, 1));
        return;
      }
      int flags = pasted ? KeyEvent.FLAG_KEEP_TOUCH_MODE : 0;
      @SuppressWarnings("deprecation")
      KeyEvent multi = new KeyEvent(now, text, KeyCharacterMap.VIRTUAL_KEYBOARD, flags);
      sendKeyEvent(root, multi);
    });
  }

  // ---------------------------------------------------------------- rendering

  /** Whether the activity in front runs in another process that has not drawn it yet: the app's first frame has it. */
  private boolean awaitsPicture() {
    return AppProcesses.on && !stack.isEmpty() && stack.peek().get() instanceof AwayActivity a && !a.isFinishing() && !a.drawn();
  }

  /** Whether a window of this process's over a stand-in without a picture, a permission's dialog, has something to draw. */
  private boolean asksOver(List<View> roots) {
    if (!needsFrame(roots)) return false;
    for (View r : roots) if (HwRenderer.drawn(r) && TestActivities.activityOf(r) instanceof AwayActivity a && a.getWindow().peekDecorView() != r) return true;
    return false;
  }

  /**
   * Whether the first frame can be drawn: the bottom window that is shown and has a size is laid out. Windows that are
   * hidden or empty do not count, as on a device: an app's overlay added before its activity that never gets a size
   * (an empty ComposeView, 0x0) was the bottom window, and the first frame waited for it for good (issue 83).
   */
  private static boolean laidOut(List<View> roots) {
    for (View r : roots) {
      if (HwRenderer.drawn(r) && r.getHeight() != 0) return !r.isLayoutRequested();
    }
    return false;
  }

  /**
   * Whether the screen needs a new frame: a window that is drawn has changed, or the windows drawn are not those of
   * the last frame (one was added, removed, shown or hidden). Hidden windows do not count: HwRenderer skips them, so
   * nothing clears their dirty flags, and a window below the top activity that was invalidated after it was hidden (a
   * video screen's: its status bar background) made every loop turn draw a frame, 150-400 a second, no vsync waited for.
   * A window its traversal recorded ({@link #recordIfRunning}) still needs the frame that shows it, dirty or not.
   */
  private boolean needsFrame(List<View> roots) {
    if (Device.headset() && dev.apksim.xr.XrScene.needsFrame()) return true;
    int n = 0;
    for (View r : roots) {
      if (!HwRenderer.drawn(r)) continue;
      if (r.isDirty() || hw.awaitsFrame(r) || n >= lastDrawn.size() || lastDrawn.get(n) != r) return true;
      n++;
    }
    return n != lastDrawn.size();
  }

  /** The windows the last frame drew, bottom to top. */
  private List<View> lastDrawn = List.of();

  /**
   * ViewRootImpl's draw of a window, at the end of its traversal: the window's display list is recorded here, so that
   * its views' draw code runs inside the Choreographer's frame, as on a device, whose whole frame (callbacks, measure,
   * layout, draw) is one message. The loop draws only once the looper has nothing due, after every message the
   * frame posted, and with the recording left to it too, those messages saw a window not drawn yet: Compose measures a
   * node whose size cannot change the window's in the draw (AndroidComposeView.dispatchDraw), so an effect started by
   * the recomposition ran with the layout of the text before (issue 1079). The loop's frame shows what was recorded
   * here ({@link HwRenderer#record}); what the draw itself or those messages invalidated waits for the next vsync.
   * Nothing to do without a Host (a test run), for a window of another thread, or behind the home screen, where nothing
   * is drawn.
   */
  static void recordIfRunning(View root) {
    Host h = current;
    if (h == null || h.controls == null || root == null || !Looper.getMainLooper().isCurrentThread()) return;
    if (Device.glassesConnected && Glasses.owns(root)) {
      if (root.isDirty() && HwRenderer.drawn(root)) Glasses.drawn(root, h.hw);
      return;
    }
    if (h.controls.hidden() || !root.isDirty() || !HwRenderer.drawn(root)) return;
    long start = System.nanoTime();
    withPkgStatic(packageOfView(root), () -> {
      h.hw.captureCommits(root);
      root.getViewTreeObserver().dispatchOnDraw();
      dev.apksim.video.VideoSurfaces.unseenFrame = h.deferRaster();
      try {
        h.hw.record(root);
      } finally {
        dev.apksim.video.VideoSurfaces.unseenFrame = false;
      }
    });
    h.hw.recordNanos += System.nanoTime() - start;
  }

  /** A view of this window lost its display list ({@link HwRenderer#lost}), perhaps since its traversal recorded it. */
  public static void displayListLost(View root) {
    Host h = current;
    if (h == null || h.hw == null || root == null || !Looper.getMainLooper().isCurrentThread()) return;
    h.hw.lost(root);
  }

  /** The app discarded the display list of a RenderNode of its own ({@link HwRenderer#lost()}); called from any thread. */
  public static void displayListLost() {
    Host h = current;
    if (h != null && h.hw != null && Looper.getMainLooper().isCurrentThread()) h.hw.lost();
  }

  /** Where a window sits on screen, from its layout params (the window manager's job on a device). */
  private int[] position(View root) {
    return position(root, root.getWidth(), root.getHeight());
  }

  /** Where a window of this size goes: its gravity and offsets on the display. */
  private int[] position(View root, int rw, int rh) {
    if (Device.headset() && dev.apksim.xr.XrScene.panel(root)) return new int[2];
    if (Device.glassesConnected && Glasses.owns(root)) return Glasses.position(root, rw, rh);
    int x = 0;
    int y = 0;
    if (root.getLayoutParams() instanceof WindowManager.LayoutParams appLp) {
      // The window's attributes as ViewRootImpl sends them (mWindowAttributes: adjustLayoutParamsForCompatibility
      // drops the status bar from the fitted types for FLAG_LAYOUT_IN_SCREEN, FLAG_TRANSLUCENT_STATUS and the like),
      // which Robolectric sized the frame from; the app's own params otherwise.
      WindowManager.LayoutParams lp = windowAttributes(root, appLp);
      // As the window manager places it (WindowLayout.computeFrames): in the parent frame, the display less the
      // insets of the types and sides the window fits (a dialog's system bars, unless hidden; none for an
      // edge-to-edge activity window), by its gravity, offsets and margins, then kept on that frame
      // (Gravity.applyDisplay). An axis with no pull to either side (NO_GRAVITY, the default) is centred. On the whole
      // display, a dialog with BOTTOM gravity sat over the navigation bar (issue 506). Not done: the display cutout's
      // safe area, an IME-inset parent frame and multi-window modes.
      // A sub-window (a PopupWindow: a panel attached to its activity's window) is placed in the window it is attached
      // to, unless FLAG_LAYOUT_IN_SCREEN, and kept on the display frame all the same, except with FLAG_LAYOUT_NO_LIMITS
      // (a popup with clipping off), whose display frame has no bounds.
      android.graphics.Rect display = displayFrame(lp);
      android.graphics.Rect attached = attachedFrame(root, lp);
      boolean inScreen = (lp.flags & WindowManager.LayoutParams.FLAG_LAYOUT_IN_SCREEN) != 0;
      android.graphics.Rect parent = attached != null && !inScreen ? attached : display;
      android.graphics.Rect out = new android.graphics.Rect();
      int gravity = Gravity.getAbsoluteGravity(lp.gravity, root.getLayoutDirection());
      Gravity.apply(gravity, rw, rh, parent, (int) (lp.x + lp.horizontalMargin * parent.width()),
          (int) (lp.y + lp.verticalMargin * parent.height()), out);
      boolean noLimits = (lp.flags & WindowManager.LayoutParams.FLAG_LAYOUT_NO_LIMITS) != 0
          && lp.type != WindowManager.LayoutParams.TYPE_SYSTEM_ERROR;
      if (!noLimits) Gravity.applyDisplay(gravity, display, out);
      x = out.left;
      y = out.top;
    }
    return new int[] {x, y};
  }

  /** ViewRootImpl's copy of a window's attributes, or the params given when it has none. */
  private static WindowManager.LayoutParams windowAttributes(View root, WindowManager.LayoutParams lp) {
    ViewRootImpl vri = root.getViewRootImpl();
    if (vri == null) return lp;
    try {
      Object attrs = WINDOW_ATTRIBUTES.get(vri);
      return attrs instanceof WindowManager.LayoutParams a ? a : lp;
    } catch (IllegalAccessException e) {
      return lp;
    }
  }

  private static final java.lang.reflect.Field WINDOW_ATTRIBUTES;

  static {
    try {
      WINDOW_ATTRIBUTES = ViewRootImpl.class.getDeclaredField("mWindowAttributes");
      WINDOW_ATTRIBUTES.setAccessible(true);
    } catch (NoSuchFieldException e) {
      throw new ExceptionInInitializerError(e);
    }
  }

  /**
   * The display less the insets this window fits ({@code getFitInsetsTypes}, {@code getFitInsetsSides}, visible ones
   * unless it ignores visibility). The bars come from the display's SystemUi: a window's own insets state has them
   * clipped to the frame Robolectric gave it.
   */
  private android.graphics.Rect displayFrame(WindowManager.LayoutParams lp) {
    android.graphics.Rect display = new android.graphics.Rect(0, 0, w, h);
    int types = lp.getFitInsetsTypes();
    if (types == 0) return display;
    android.graphics.Insets in = SystemBars.fitInsets(types, lp.isFitInsetsIgnoringVisibility());
    int sides = lp.getFitInsetsSides();
    return new android.graphics.Rect(
        (sides & WindowInsets.Side.LEFT) != 0 ? in.left : 0,
        (sides & WindowInsets.Side.TOP) != 0 ? in.top : 0,
        w - ((sides & WindowInsets.Side.RIGHT) != 0 ? in.right : 0),
        h - ((sides & WindowInsets.Side.BOTTOM) != 0 ? in.bottom : 0));
  }

  /**
   * For a sub-window (TYPE_APPLICATION_PANEL and the like, whose token is its parent window's), where Host shows the
   * window it is attached to; null for any other window, or when that window is not found.
   */
  private android.graphics.Rect attachedFrame(View root, WindowManager.LayoutParams lp) {
    if (lp.type < WindowManager.LayoutParams.FIRST_SUB_WINDOW || lp.type > WindowManager.LayoutParams.LAST_SUB_WINDOW
        || lp.token == null) {
      return null;
    }
    for (View r : rootViews()) {
      if (r == root || r.getWindowToken() != lp.token) continue;
      int[] at = position(r);
      return new android.graphics.Rect(at[0], at[1], at[0] + r.getWidth(), at[1] + r.getHeight());
    }
    return null;
  }

  /** The clock when the last frame was drawn (ms). */
  private long lastRenderMs;

  /**
   * Under a frame rate cap, a frame only once the clock reaches the cap's grid line after the last one. The
   * Choreographer's frames fall on those lines already (alignFrameDelay); this holds back the rest, windows dirtied
   * outside a traversal (a View invalidated from another handler, a TextureView's new picture), which otherwise drew
   * on any loop turn, up to 120 a second.
   */
  private static boolean capAllowsFrame(long lastMs) {
    long hz = gridHz();
    if (hz >= 120) return true;
    return SystemClock.uptimeMillis() >= lineAfter(lineAtOrBefore(lastMs, hz), hz);
  }

  private boolean capAllowsFrame() {
    if (postInputFrames > 0 || fastTransitionMs > 0) return true;
    return capAllowsFrame(lastRenderMs);
  }

  /**
   * -Dapksim.lazyRaster=true, and nothing shows the screen now: no window, stream, framewatch, recording (`record`, a flight
   * recording's screen) or shared surface, which are all that take the frames HwRenderer presents. Frames are then
   * recorded and not drawn; what asks for pixels (`shot`, a screenshot, a new stream) draws the last one then
   * ({@link #flushRaster}).
   */
  private boolean deferRaster() {
    return !firstFrame && Boolean.getBoolean("apksim.lazyRaster") && !MjpegRecorder.recording() && !SimWindow.screenMp4
        && !SimWindow.displayAvailable() && !FrameStream.active() && !FlightRecorder.screen
        && !SharedSurface.active() && !SharedFrames.active()
        && !(Device.headset() && (dev.apksim.xr.XrScene.spatial() || dev.apksim.xr.XrScene.needsFrame()));  // the room is drawn with the frame
  }

  /** The same for a producer of pictures on its own thread (EglWindow), which then need not read each one. False without a Host (a test run). */
  public static boolean unseen() {
    Host h = current;
    return h != null && h.deferRaster();
  }

  /** The screen as Host shows it (every window, dim and hidden windows as drawn), or null before a frame exists. Main thread. */
  private Bitmap screenBitmap() {
    flushRaster();
    Bitmap b = Bitmap.createBitmap(w, h, Bitmap.Config.ARGB_8888);
    boolean[] got = {false};
    hw.withLatestFrame(pixels -> {
      if (pixels.capacity() < w * h * 4) return;
      pixels.rewind();
      b.copyPixelsFromBuffer(pixels);
      pixels.rewind();
      got[0] = true;
    });
    if (got[0]) return b;
    b.recycle();
    return null;
  }

  /** What the running Host shows now, for UiAutomation.takeScreenshot; null when no Host runs (a test run). Main thread. */
  static Bitmap runningScreen() {
    Host h = current;
    return h == null ? null : h.screenBitmap();
  }

  private void flushRaster() {
    if (!rasterDirty && !hw.isSurfaceTrimmed()) return;
    List<View> roots = rootViews();
    recordDesktopRoots(roots);
    // Deliver any commits already captured by a traversal whose recording draw() is about to consume.
    hw.draw(roots, this::position, hw.takeCommits(roots));
    rasterDirty = false;
  }

  private void recordDesktopRoots(List<View> roots) {
    if (desktop == null) return;
    for (View r : roots) {
      if (HwRenderer.drawn(r) && !hw.recorded(r)) {
        withPkg(packageOfView(r), () -> hw.record(r));
      }
    }
  }

  private void render(List<View> roots) {
    boolean tracing = dev.apksim.trace.PerfettoTracer.enabled;
    if (tracing) dev.apksim.trace.PerfettoTracer.beginSection("apksim", "Host.render");
    try {
      settledTreeRev = -1;
      lastRenderMs = SystemClock.uptimeMillis();
      dispatchOnDraw(roots);
      recordDesktopRoots(roots);
      var commits = hw.takeCommits(roots);
      lastDrawn = roots.stream().filter(HwRenderer::drawn).toList();
      if (commits == null && deferRaster()) {
        hw.recordOnly(roots);
        rasterDirty = true;
      } else {
        hw.draw(roots, this::position, commits);
        rasterDirty = false;
      }
      frames++;
      if (tracing) dev.apksim.trace.PerfettoTracer.counter("apksim", "apksim.frames", frames);
      Inspect.frame(frames, roots);  // `ui rev`
      if (postInputFrames > 0) postInputFrames--;
    } finally {
      if (tracing) dev.apksim.trace.PerfettoTracer.endSection("apksim");
    }
  }

  /**
   * Tells each window about to be drawn so (ViewTreeObserver.OnDrawListener), as ViewRootImpl.draw does before the
   * renderer records it (one its traversal recorded was told then). ViewRootImpl's own call never comes here, since its
   * surface is not valid. androidx's ComponentActivity waits for it to call reportFullyDrawn, performance libraries to
   * time the first draw.
   */
  private void dispatchOnDraw(List<View> roots) {
    for (View r : roots) {
      if (HwRenderer.drawn(r) && !hw.recorded(r) && (r.isDirty() || !lastDrawn.contains(r))) {
        withPkg(packageOfView(r), () -> {
          hw.captureCommits(r);
          r.getViewTreeObserver().dispatchOnDraw();
        });
      }
    }
  }

  /** The display changed size (rotation, resizing, another device): the renderer, the window and screenshots follow. */
  private void resizeDisplay(int newW, int newH, boolean actualSize) {
    w = newW;
    h = newH;
    hw.resize(w, h, actualSize);
  }

  /** What a replay uses of the Host: commands, the latest frame, the frame count, the exit. */
  private Replay.HostSide replaySide() {
    return new Replay.HostSide() {
      @Override
      public String run(String[] command) throws Exception {
        return runCommand(command);
      }

      @Override
      public Bitmap screen() {
        return screenBitmap();
      }

      @Override
      public long frames() {
        return frames;
      }

      @Override
      public boolean waitsForWindow(SimWindow.Event e) {
        return Host.this.waitsForWindow(e, System.nanoTime());
      }

      @Override
      public boolean waitsForPage() {
        return pageUnanswered(focusOf(keyTarget(rootViews())));
      }

      @Override
      public void exit(int code, String why) {
        Host.exit(code, why);
      }
    };
  }

  /**
   * {@code display}: as a device's screencap, with the drawn system UI (keyboard, bars) over the app, if there is a window.
   * The bitmap is made for the shot and freed after it: kept for the life of the instance it held a display's worth of
   * native memory (5.9 MB on a phone, 16 MB on a tablet) that only screenshots use.
   */
  /**
   * The screen in the skin's frame (shot --skin): the frame turned and scaled as the window draws it, the app's
   * pixels at its screen, clipped to its corners or mask; transparent outside the device.
   */
  private void saveSkinned(String path, Skinning.Layout l) throws Exception {
    flushRaster();
    Bitmap screen = Bitmap.createBitmap(w, h, Bitmap.Config.ARGB_8888);
    Bitmap out = Bitmap.createBitmap(l.outerW(), l.outerH(), Bitmap.Config.ARGB_8888);
    try {
      hw.withLatestFrame(pixels -> {
        pixels.rewind();
        screen.copyPixelsFromBuffer(pixels);
        pixels.rewind();
      });
      android.graphics.Canvas c = new android.graphics.Canvas(out);
      android.graphics.Paint smooth = new android.graphics.Paint(android.graphics.Paint.FILTER_BITMAP_FLAG | android.graphics.Paint.ANTI_ALIAS_FLAG);
      android.graphics.RectF at = new android.graphics.RectF(l.screenX(), l.screenY(), l.screenX() + w, l.screenY() + h);
      byte[] maskPng = Skinning.maskImage();
      // The hole, black (what a few pixels between it and the display show, as a device's glass), and the app's pixels
      // in it, in one layer clipped to the screen's shape: its rounded corners, or its mask turned and stretched over
      // the hole, as the window stretches it. Outside that shape both stay transparent.
      android.graphics.RectF hole = new android.graphics.RectF(l.holeX(), l.holeY(), l.holeX() + l.holeW(), l.holeY() + l.holeH());
      int layer = c.saveLayer(hole, null);
      if (maskPng == null && l.cornerRadius() > 0) {
        android.graphics.Path round = new android.graphics.Path();
        round.addRoundRect(hole, l.cornerRadius(), l.cornerRadius(), android.graphics.Path.Direction.CW);
        c.clipPath(round);
      }
      c.drawColor(android.graphics.Color.BLACK);
      c.drawBitmap(screen, l.screenX(), l.screenY(), null);
      if (maskPng != null) {
        Bitmap mask = android.graphics.BitmapFactory.decodeByteArray(maskPng, 0, maskPng.length);
        android.graphics.Paint dstIn = new android.graphics.Paint(smooth);
        dstIn.setXfermode(new android.graphics.PorterDuffXfermode(android.graphics.PorterDuff.Mode.DST_IN));
        int q = l.quarterTurns();
        int tw = q % 2 == 1 ? mask.getHeight() : mask.getWidth(), th = q % 2 == 1 ? mask.getWidth() : mask.getHeight();
        android.graphics.Matrix fit = turned(mask.getWidth(), mask.getHeight(), q, 1f, 0, 0);
        fit.postScale((float) l.holeW() / tw, (float) l.holeH() / th);
        fit.postTranslate(l.holeX(), l.holeY());
        c.drawBitmap(mask, fit, dstIn);
        mask.recycle();
      }
      c.restoreToCount(layer);
      int[] turns = new int[1];
      byte[] framePng = Skinning.frameImage(l, turns);
      Bitmap frame = android.graphics.BitmapFactory.decodeByteArray(framePng, 0, framePng.length);
      c.drawBitmap(frame, turned(frame.getWidth(), frame.getHeight(), turns[0], (float) l.k(), 0, 0), smooth);
      frame.recycle();
      try (FileOutputStream o = new FileOutputStream(path)) {
        out.compress(Bitmap.CompressFormat.PNG, 100, o);
      }
    } finally {
      screen.recycle();
      out.recycle();
    }
  }

  /**
   * An image of iw x ih turned by q quarter turns counterclockwise (Skinning.turnRect: q 1 puts its top edge on the
   * left), scaled by k and moved to (dx, dy).
   */
  private static android.graphics.Matrix turned(int iw, int ih, int q, float k, float dx, float dy) {
    android.graphics.Matrix m = new android.graphics.Matrix();
    float[] v = switch (q & 3) {
      case 1 -> new float[] {0, 1, 0, -1, 0, iw, 0, 0, 1};
      case 2 -> new float[] {-1, 0, iw, 0, -1, ih, 0, 0, 1};
      case 3 -> new float[] {0, -1, ih, 1, 0, 0, 0, 0, 1};
      default -> new float[] {1, 0, 0, 0, 1, 0, 0, 0, 1};
    };
    m.setValues(v);
    m.postScale(k, k);
    m.postTranslate(dx, dy);
    return m;
  }

  /** " cutout=[l,t][r,b] safe=Insets{...} corners=r,r,r,r" as the window's insets give them (a skin's: SkinShape); "" for none. */
  private static String cutoutAndCorners(android.view.WindowInsets wi) {
    StringBuilder b = new StringBuilder();
    android.view.DisplayCutout c = wi.getDisplayCutout();
    if (c != null) {
      b.append(" cutout=");
      for (android.graphics.Rect r : c.getBoundingRects()) b.append(r.toShortString());
      b.append(" safe=").append(wi.getInsets(android.view.WindowInsets.Type.displayCutout()));
    }
    StringBuilder corners = new StringBuilder();
    for (int p = 0; p < 4; p++) {
      android.view.RoundedCorner rc = wi.getRoundedCorner(p);
      corners.append(p > 0 ? "," : "").append(rc == null ? 0 : rc.getRadius());
    }
    if (!corners.toString().equals("0,0,0,0")) b.append(" corners=").append(corners);
    return b.toString();
  }

  /** Keep adb's shot in queue order. A window can add system UI, so leave it to shot --display. */
  private boolean copyDisplay(RawScreencap shot) {
    if (SimWindow.displayAvailable()) return false;
    flushRaster();
    hw.withLatestFrame(pixels -> shot.copy(pixels, w, h, NativeBitmaps.bgra()));
    if (shot.bytes == null) return false;
    if (Boolean.getBoolean("apksim.verbose")) System.err.println("[apksim] screencap: direct RGBA " + w + "x" + h);
    return true;
  }

  private void saveFrame(String path, boolean display, boolean raw) throws Exception {
    boolean round = !raw && !display && Device.current().watch()
        && app.getResources().getConfiguration().isScreenRound();
    flushRaster();
    Bitmap bitmap = Bitmap.createBitmap(w, h, Bitmap.Config.ARGB_8888);
    try {
      hw.withLatestFrame(pixels -> {
        pixels.rewind();
        if (round) {
          // The renderer owns the frame. Mask only the copy going to this PNG.
          byte[] copy = new byte[w * h * 4];
          pixels.get(copy);
          FrameStream.roundMask(copy, w, h);
          bitmap.copyPixelsFromBuffer(ByteBuffer.wrap(copy));
        } else {
          bitmap.copyPixelsFromBuffer(pixels);
        }
        pixels.rewind();
      });
      if (display && SimWindow.displayAvailable()) {
        ByteBuffer shot = ByteBuffer.allocateDirect(w * h * 4).order(ByteOrder.nativeOrder());
        if (SimWindow.displayImage(shot, w, h)) {
          shot.rewind();
          bitmap.copyPixelsFromBuffer(shot);
        }
      }
      try (FileOutputStream out = new FileOutputStream(path)) {
        bitmap.compress(Bitmap.CompressFormat.PNG, 100, out);
      }
    } finally {
      bitmap.recycle();
    }
  }

  // ---------------------------------------------------------------- control channel

  /** A Mac menu item (Device, Features, Debug...): the same as its control command. */
  private void menuCommand(int tag) {
    String cmd = DeviceControls.menuCommand(tag);
    if (cmd == null) return;
    AwayActivity away = AppProcesses.on && AwayCommands.theirs(cmd.split(" ")) ? awayTop() : null;
    if (away != null) {
      AwayCommands.ask(away, new Control.Pending(cmd.split(" ")), cmd.split(" "), (reply, failed) -> System.err.println("[apksim] menu: " + cmd + " -> " + reply), () -> {});
      return;
    }
    try {
      System.err.println("[apksim] menu: " + cmd + " -> " + runCommand(cmd.split(" ")));
      // A click on its banner brings the app back from the home or lock screen, as one anywhere else there does.
      if (cmd.startsWith("notifications open") && controls.hidden()) controls.show();
    } catch (Crashes.AppCrash crash) {
      System.err.println("[apksim] menu: " + cmd + ": the app crashed");
      throw crash;  // to Host's crash path, as a command's
    } catch (Exception ex) {
      System.err.println("[apksim] menu: " + cmd + " failed: " + ex);
    }
  }

  /**
   * Puts each window where Host shows it as far as its views know: AttachInfo's window position, which
   * getLocationOnScreen, accessibility's boundsInScreen and the window's matrix to the screen read, and the frame's top
   * left, which ViewRootImpl copies into it on each traversal. Robolectric's window session places a window that is
   * not full-screen (a centred dialog) inside the bars' insets, not where the window manager would (with
   * useRequestedSize off, a display-sized frame at lp.x/lp.y), so its views reported positions inside the window as
   * screen positions: a dialog's nodes sat at the top left, where `tap-text` and UiAutomator then tapped.
   * The frame's size is left as it is (it sets the window's measure specs and insets); a relayout puts Robolectric's
   * frame back, and the next loop turn moves it again.
   */
  private void syncWindowPositions(List<View> roots) {
    for (View root : roots) {
      ViewRootImpl vr = root.getViewRootImpl();
      if (vr == null) continue;
      try {
        Object attach = WindowPosition.ATTACH.get(vr);
        if (attach == null) continue;
        int[] at = position(root);
        android.graphics.Rect frame = (android.graphics.Rect) WindowPosition.FRAME.get(vr);
        if (frame.left != at[0] || frame.top != at[1]) frame.offsetTo(at[0], at[1]);
        if (WindowPosition.LEFT.getInt(attach) != at[0] || WindowPosition.TOP.getInt(attach) != at[1]) {
          WindowPosition.LEFT.setInt(attach, at[0]);
          WindowPosition.TOP.setInt(attach, at[1]);
        }
      } catch (IllegalAccessException e) {
        throw new IllegalStateException(e);
      }
    }
  }

  /** Whether a view of [root]'s window asked for unbuffered touches since this was last asked. */
  private static boolean unbufferedAsked(View root) {
    Object attach = org.robolectric.util.ReflectionHelpers.getField(root, "mAttachInfo");
    if (attach == null || !(boolean) org.robolectric.util.ReflectionHelpers.getField(attach, "mUnbufferedDispatchRequested")) return false;
    org.robolectric.util.ReflectionHelpers.setField(attach, "mUnbufferedDispatchRequested", false);
    return true;
  }

  /** ViewRootImpl's mAttachInfo and mWinFrame and AttachInfo's mWindowLeft/mWindowTop, looked up once. */
  private static final class WindowPosition {
    static final java.lang.reflect.Field ATTACH;
    static final java.lang.reflect.Field FRAME;
    static final java.lang.reflect.Field LEFT;
    static final java.lang.reflect.Field TOP;

    static {
      try {
        ATTACH = ViewRootImpl.class.getDeclaredField("mAttachInfo");
        FRAME = ViewRootImpl.class.getDeclaredField("mWinFrame");
        Class<?> info = Class.forName("android.view.View$AttachInfo", false, ViewRootImpl.class.getClassLoader());
        LEFT = info.getDeclaredField("mWindowLeft");
        TOP = info.getDeclaredField("mWindowTop");
        for (java.lang.reflect.Field f : new java.lang.reflect.Field[] {ATTACH, FRAME, LEFT, TOP}) f.setAccessible(true);
      } catch (ReflectiveOperationException e) {
        throw new IllegalStateException(e);
      }
    }
  }

  /**
   * A window's top left on the screen: where Host places it in a running instance (its views learn it each loop turn,
   * {@link #syncWindowPositions}, so this does not wait for that), else where the window manager put it (test runs).
   * Main thread.
   */
  static int[] screenPosition(View root) {
    int[] at = screenPositionIfRunning(root);
    if (at != null) return at;
    at = new int[2];
    root.getLocationOnScreen(at);
    return at;
  }

  /** Where Host shows a window, or null when no Host is running (a test run). Main thread. */
  static int[] screenPositionIfRunning(View root) {
    Host h = current;
    return h == null ? null : h.position(root);
  }

  /** Where Host will show a window once it is laid out at this size (a relayout's, measured), or null. */
  static int[] screenPositionIfRunning(View root, int width, int height) {
    Host h = current;
    return h == null ? null : h.position(root, width, height);
  }

  /**
   * A control command from code already on the main thread (UiAutomation.executeShellCommand from a test or app
   * callback), which cannot wait for the loop to take it from Control.QUEUE. Null when no Host is running.
   */
  static String runOnMain(Control.Pending cmd) throws Exception {
    Host h = current;
    return h == null ? null : h.run(cmd);
  }

  private String run(Control.Pending cmd) throws Exception {
    if (cmd.gesture == 0) return runCommand(cmd.args);
    queueTouch(cmd.args, cmd.gesture);
    return "ok";
  }

  private boolean cursorOn() {
    return cursor != null ? cursor : FlightRecorder.input;
  }

  private String restoredTask;

  private static Path taskFile(String id) {
    return SlotDevice.currentDir().resolve("task-" + id);
  }

  private String killRestore(String[] a) throws Exception {
    if (a.length == 2 && a[1].equals("status")) return restoredTask == null ? "none" : restoredTask;
    if (a.length != 2 || !a[1].matches("[a-f0-9]{32}")) return Answers.failed("error: expected a task id");
    if (stack.isEmpty() || dataDir == null || Control.port() == 0 || Restarts.mode() == Restarts.SESSION
        || System.getProperty("apksim.replay") != null) return Answers.failed("error: need a standalone app with a task");
    boolean foreground = !controls.away();
    Path task = Files.createFile(taskFile(a[1]), java.nio.file.attribute.PosixFilePermissions.asFileAttribute(
        java.nio.file.attribute.PosixFilePermissions.fromString("rw-------")));
    try {
      if (foreground) controls.run(new String[] {"home"});
      recorder.saveTask(task);
      // Success replaces this JVM and closes the requesting socket. No onDestroy or app shutdown hooks.
      return Answers.failed("error: could not restart: " + Restarts.restoreTask(a[1]));
    } finally {
      try {
        Files.deleteIfExists(task);
      } finally {
        // Only reached on failure. Leave an already backgrounded task alone.
        if (foreground && controls.away()) controls.run(new String[] {"resume"});
      }
    }
  }

  private String runCommand(String[] a) throws Exception {
    FlightRecorder.commandRan(a);
    // Home icon or Recents. Decide and start on the activity thread in one turn: two taps must not both
    // queue a launcher, and returning to a task opened by another app must leave its top activity alone.
    if (a.length == 2 && a[0].equals("system") && a[1].equals("activate")) {
      controls.show();
      if (focusedStack().isEmpty()) updateActivityStack();  // a preceding system deliver may have just posted its start
      if (focusedStack().isEmpty()) {
        String name = System.getProperty(AppInfo.noActivity() ? "apksim.deferredActivity" : "apksim.startActivity");
        if (name == null) {
          if (SystemLink.linked()) SystemLink.send("empty");
          return Answers.failed("error: no launcher activity");
        }
        String category = System.getProperty("apksim.startCategory", "");
        Intent intent = new Intent(Intent.ACTION_MAIN)
            .addCategory("android.intent.category." + (category.isEmpty() ? "HOME" : category))
            .setComponent(new ComponentName(app.getPackageName(), name));
        if (AppInfo.noActivity()) AppClasses.startingLauncher();
        start(name, intent);
        if (desktop != null) {
          desktop.raise(stack);
          desktop.publish();
        }
      }
      return "ok";
    }
    switch (a[0]) {
      case "kill-restore" -> { return killRestore(a); }
      case "events", "what-happened" -> {
        String result = AgentEvents.command(a, focusedActivity());
        events = AgentEvents.current();
        return result;
      }
      case "mode" -> {
        if (a.length < 2 || !a[1].equals("cursor") || a.length > 3
            || a.length == 3 && !a[2].equals("on") && !a[2].equals("off")) return Answers.failed("error: usage: mode cursor [on|off]");
        if (a.length == 3) {
          cursor = a[2].equals("on");
          if (!cursor) SimWindow.cursor(null);
        }
        return cursorOn() ? "cursor on" : "cursor off";
      }
      case "rec" -> {
        return recorder.command(a);
      }
      case "trace" -> {
        return dev.apksim.trace.PerfettoTracer.command(a, Storage::absolute);
      }
      case "replay" -> {
        return Replay.commandNow();
      }
      case "tap" -> {
        float x = Float.parseFloat(a[1]);
        float y = Float.parseFloat(a[2]);
        pendingScript.add(new SimWindow.Event(SimWindow.DOWN, x, y, 0));
        pendingScript.add(new SimWindow.Event(SimWindow.UP, x, y, 0));
      }
      case "swipe", "drag" -> {
        // swipe X1 Y1 X2 Y2 [MS]: a finger moving over that much of the app's time (300 ms by default, as `input swipe`) and
        // lifting at the end point as a device does, so the release velocity flings in proportion. drag: the same,
        // a fixed series of points, then still for 120 ms and 24 moves (or 250 ms) before lifting, so it never flings: a
        // scroll by a fixed distance (Drag).
        long ms = a.length > 5 ? Long.parseLong(a[5]) : 300;
        drags.add(new Drag(Float.parseFloat(a[1]), Float.parseFloat(a[2]), Float.parseFloat(a[3]), Float.parseFloat(a[4]), ms, a[0].equals("drag")));
        pendingScript.add(new SimWindow.Event(DRAG, Float.parseFloat(a[1]), Float.parseFloat(a[2]), 0));
        return "ok";
      }
      case "fast-drag" -> {
        // Synchronous drag in simulated time (scripts/crawl.py): same fixed series of points and zero-fling hold
        // moves as `drag`, without sleeping real wall time between intermediate frames.
        float x1 = Float.parseFloat(a[1]), y1 = Float.parseFloat(a[2]);
        float x2 = Float.parseFloat(a[3]), y2 = Float.parseFloat(a[4]);
        long ms = a.length > 5 ? Long.parseLong(a[5]) : 300;
        fastDrag(x1, y1, x2, y2, ms);
        return "ok";
      }
      case "touch" -> {
        // touch down|up X Y [ID]: a gesture's first and last finger. second-down and second-up X Y [ID]: one that comes or
        // goes while another stays down (ID 0 to 31, 1 when left out), after it ID X Y of others that moved meanwhile. move X Y [ID X Y]... moves finger 0 and those named,
        // move id ID X Y [ID X Y]... only those named. UiAutomation's injectInputEvent comes here too.
        queueTouch(a, 0);
      }
      case "wheel" -> pendingScript.add(new SimWindow.Event(SimWindow.WHEEL, Float.parseFloat(a[1]), Float.parseFloat(a[2]), Float.parseFloat(a[3])));
      case "type" -> {
        for (char ch : String.join(" ", java.util.Arrays.copyOfRange(a, 1, a.length)).toCharArray()) {
          pendingScript.add(new SimWindow.Event(SimWindow.CHAR, 0, 0, ch));
        }
      }
      case "clear-text" -> {
        if (clearEditor(a.length > 1 ? a[1] : null) == null) return Answers.failed("error: cannot clear the focused editor");
      }
      case "type64" -> {
        // type64 BASE64: UTF-8 text typed as it is, spaces included (a command line splits on whitespace).
        String text = new String(java.util.Base64.getDecoder().decode(a.length > 1 ? a[1] : ""), java.nio.charset.StandardCharsets.UTF_8);
        text.codePoints().forEach(cp -> {
          for (char ch : Character.toChars(cp)) pendingScript.add(new SimWindow.Event(SimWindow.CHAR, 0, 0, ch));
        });
      }
      case "back" -> pendingScript.add(new SimWindow.Event(SimWindow.BACK, 0, 0, 0));
      case "backgesture" -> {
        return backGesture(a);
      }
      // glasses [...]: AI glasses connected to the phone, their touchpad, and what is on their display (Glasses.USAGE).
      case "glasses" -> {
        return Glasses.command(app, hw, controls.results(), a);
      }
      case "pinch" -> {
        // pinch CX CY FROM TO [ms]: two fingers FROM px apart, moving to TO px apart around CX,CY (zoom in: TO > FROM).
        float cx = Float.parseFloat(a[1]);
        float cy = Float.parseFloat(a[2]);
        float from = Float.parseFloat(a[3]);
        float to = Float.parseFloat(a[4]);
        int steps = Math.max(2, (a.length > 5 ? Integer.parseInt(a[5]) : 300) / 8);
        pendingScript.add(new SimWindow.Event(SimWindow.TOUCH2_CENTRE, cx, cy, 0));
        pendingScript.add(new SimWindow.Event(SimWindow.TOUCH2_DOWN, cx - from / 2, cy, 0));
        for (int i = 1; i <= steps; i++) {
          float d = from + (to - from) * i / steps;
          pendingScript.add(new SimWindow.Event(SimWindow.TOUCH2_MOVE, cx - d / 2, cy, 0));
        }
        pendingScript.add(new SimWindow.Event(SimWindow.TOUCH2_UP, cx - to / 2, cy, 0));
      }
      case "rotary" -> {
        // Positive turns scroll down. Android reports them as negative AXIS_SCROLL deltas.
        int count = a.length > 2 ? Integer.parseInt(a[2]) : 1;
        int interval = a.length > 3 ? Integer.parseInt(a[3]) : 20;
        if (a.length < 2 || a.length > 4 || count < 1 || count > 1000 || interval < 1 || interval > 60000) {
          return Answers.failed("usage: rotary N [COUNT (1-1000) [INTERVAL_MS (1-60000)]]");
        }
        // The window's own input waits behind the turns.
        if ((count - 1L) * interval > MAX_ROTARY_MS) {
          return Answers.failed("error: rotary: " + count + " turns " + interval + " ms apart take over " + MAX_ROTARY_MS / 1000 + " s");
        }
        float delta = -Float.parseFloat(a[1]);
        if (!Float.isFinite(delta)) return Answers.failed("error: rotary delta must be finite");
        pendingScript.add(new SimWindow.Event(SimWindow.ROTARY, w / 2f, h / 2f, delta));
        if (count > 1) pendingScript.add(new SimWindow.Event(REPEAT_ROTARY, count - 1, interval, delta));
      }
      case "key" -> {
        // key NAME [COUNT] [ctrl|shift|alt|meta|numlock|capslock ...]: a raw key, such as DEL, MOVE_END or A with ctrl.
        int code = KeyEvent.keyCodeFromString("KEYCODE_" + a[1].toUpperCase(java.util.Locale.ROOT));
        if (code == KeyEvent.KEYCODE_UNKNOWN) return CommandLog.unknownKey(a[1]);
        int count = 1;
        int meta = 0;
        for (int i = 2; i < a.length; i++) {
          switch (a[i]) {
            case "ctrl" -> meta |= KeyEvent.META_CTRL_ON | KeyEvent.META_CTRL_LEFT_ON;
            case "shift" -> meta |= KeyEvent.META_SHIFT_ON | KeyEvent.META_SHIFT_LEFT_ON;
            case "alt" -> meta |= KeyEvent.META_ALT_ON | KeyEvent.META_ALT_LEFT_ON;
            case "meta" -> meta |= KeyEvent.META_META_ON | KeyEvent.META_META_LEFT_ON;
            case "numlock" -> meta |= KeyEvent.META_NUM_LOCK_ON;  // the number pad's digits type only with it
            case "capslock" -> meta |= KeyEvent.META_CAPS_LOCK_ON;
            default -> count = Integer.parseInt(a[i]);
          }
        }
        for (int i = 0; i < count; i++) pendingScript.add(new SimWindow.Event(SimWindow.KEY, meta, 0, code));
      }
      case "paste" -> {
        // Queued with the other scripted input rather than through the window, so a tap sent after a paste
        // lands after the last pasted character (a sign-in's Connect after its password).
        String text = SimWindow.clipboardText();
        int n = 0;
        for (char ch : text == null ? new char[0] : text.toCharArray()) {
          if (ch == '\n' || ch == '\r') continue;  // A copied password often carries a trailing newline.
          pendingScript.add(new SimWindow.Event(SimWindow.CHAR, 0, SimWindow.PASTED, ch));
          n++;
        }
        return "pasted " + n + " characters";
      }
      case "shot" -> {
        // Plain shots follow the watch display. --raw keeps the entire app framebuffer.
        boolean raw = a.length > 1 && a[1].equals("--raw");
        boolean display = a.length > 1 && a[1].equals("--display");
        boolean skinned = a.length > 1 && a[1].equals("--skin");
        boolean option = raw || display || skinned;
        if (a.length != (option ? 3 : 2)) return Answers.failed("usage: shot [--raw|--display|--skin] FILE");
        if (skinned) {
          Skinning.Layout l = Skinning.layout(w, h, SkinShape.rotation);
          if (l == null) return Answers.failed("error: no skin (skin NAME, or --skin at launch)");
          saveSkinned(a[2], l);
        } else {
          saveFrame(option ? a[2] : a[1], display, raw);
        }
      }
      case "restart" -> {
        return restart(a.length > 1 ? a[1] : null);
      }
      case "autofill" -> {
        // autofill [on|off]: where the saved sign-in is (Autofill.state); scripts/crawl.py --autofill waits for it before
        // reading a screen, stops it looking once a start's sign-in is settled, and has it look again after its restarts.
        // `autofill fill FIELDS`: sign in with values the sender hands over instead (Autofill.given), --no-autofill too:
        // that switch keeps the owner's saved sign-ins out of an instance, and these are not theirs.
        String op = a.length > 1 ? a[1] : "";
        if (op.equals("fill")) {
          Autofill given = a.length == 3 ? Autofill.given(a[2]) : null;
          if (given == null) return Answers.failed("error: autofill fill FIELDS (URL-encoded: Label=value&...&submit=Button)");
          autofill = given;
          System.err.println("[apksim] autofill given: " + given.names());
          return given.state();
        }
        if (!op.isEmpty() && !op.equals("on") && !op.equals("off")) return Answers.failed("error: autofill [on|off|fill FIELDS]");
        if (AppProcesses.on) ProcessDevice.done(app, a, "ok");
        if (autofill != null) {
          if (op.equals("off")) return autofill.disarm();
          if (op.equals("on")) autofill.rearm();
          return autofill.state();
        }
        return Boolean.getBoolean("apksim.noAutofill") ? "off (--no-autofill)" : "none: no saved sign-in for this app";
      }
      case "diff" -> {
        // diff GOLDEN.png ACTUAL.png [MAP.png] [DELTA]: how many pixels differ by more than DELTA in any channel.
        return ImageDiff.compare(a[1], a[2], a.length > 3 ? a[3] : null, a.length > 4 ? Integer.parseInt(a[4]) : 0);
      }
      case "wshot" -> SimWindow.windowSnapshot(a[1]);
      case "quit" -> {
        if (a.length > 1 && a[1].equals("fast")) {
          Storage.deleteScratch();
          Standby.halt(0);
        }
        // quit [WHY...]: the exit line's reason (the emulator console's `kill` says "adb emu kill").
        exit(0, a.length > 1 ? String.join(" ", java.util.Arrays.copyOfRange(a, 1, a.length)) : "quit command");
      }
      case "ping" -> {
        return "pong";
      }
      case "ui" -> {
        // ui [rev | tree | find SELECTOR | node ID | at X Y | names | recompositions | attributes]: the UI hierarchy for an
        // inspector (Inspect; find: Selector). From the control channel, `rev`, `tree` and `at` are answered without waiting for this loop.
        Activity top = focusedActivity();
        ClassLoader loader = top == null ? app.getClassLoader() : top.getClass().getClassLoader();
        return Inspect.command(a, rootViews(), w, h, top == null ? null : AwayActivity.className(top), loader);
      }
      case "activity" -> {
        Activity top = focusedActivity();
        return top == null ? "none" : AwayActivity.className(top);
      }
      case "stack" -> {
        // stack: the activity stack from the top, "Class=resumed|paused|stopped|finishing; ..." (adb's dumpsys activity).
        if (desktop != null && a.length > 1) {
          if (a[1].matches("\\d+")) {
            DesktopTasks.TaskSlot slot = desktop.slotByTaskId(Integer.parseInt(a[1]));
            return slot == null ? Answers.failed("error: unknown task " + a[1]) : Dumpsys.stackLine(slot.stack);
          }
          DesktopTasks.TaskSlot slot = desktop.staticByPkg.get(a[1]);
          return slot == null ? Answers.failed("error: unknown desktop package") : Dumpsys.stackLine(slot.stack);
        }
        return Dumpsys.stackLine(focusedStack());
      }
      case "tasks" -> {
        String filterPkg = a.length > 1 ? a[1] : null;
        if (desktop == null) {
          if (stack.isEmpty()) return "none";
          Activity root = stack.peekLast().get();
          Activity top = stack.peek().get();
          if (filterPkg != null && !filterPkg.equals(root.getPackageName())) return "none";
          return "id=" + AppTasks.id() + " slot=0 pkg=" + root.getPackageName()
              + " dynamic=0 focused=1 excluded=0 count=" + stack.size()
              + " affinity=" + root.getPackageName() + " bounds=0,0," + w + "," + h
              + " base=" + AwayActivity.className(root) + " top=" + AwayActivity.className(top)
              + " label=" + DesktopTasks.encodeLabel(root.getPackageName());
        }
        return desktop.describeTasks(filterPkg);
      }
      case "task" -> {
        if (desktop == null) return Answers.failed("error: no desktop");
        if (a.length != 3 || !a[2].matches("\\d+")) return Answers.failed("usage: task focus|close TASK_ID");
        int id = Integer.parseInt(a[2]);
        return switch (a[1]) {
          case "focus" -> {
            DesktopTasks.TaskSlot slot = desktop.slotByTaskId(id);
            if (slot == null) yield Answers.failed("error: unknown task " + id);
            desktop.raise(slot);
            desktop.publish();
            yield "ok";
          }
          case "close" -> {
            DesktopTasks.TaskSlot slot = desktop.slotByTaskId(id);
            if (slot == null || !AppTasks.finishTask(id)) yield Answers.failed("error: unknown task " + id);
            finishActivities(slot.stack);
            if (slot.dynamic && slot.stack.isEmpty()) desktop.removeSlot(slot.slotId);
            if (desktop.changed) desktop.publish();
            yield "ok";
          }
          default -> Answers.failed("usage: task focus|close TASK_ID");
        };
      }
      case "ui-tree" -> {
        // Combined activity + `nodes tree` in one control round-trip (scripts/crawl.py).
        // `ui-tree fast` skips TextTruncation reflection (only needed by font-scale/locale sweeps).
        Activity top = focusedActivity();
        if (a.length > 1 && a[1].equals("mcp")) {
          try {
            Selector selector = a.length > 2 ? Selector.parse(a, 2) : null;
            return Nodes.mcp(AccessibleWindows.reported(rootViews()), top == null ? "none" : AwayActivity.className(top), w, h, selector);
          } catch (IllegalArgumentException e) {
            return Answers.failed(e.getMessage());
          }
        }
        if (top == null) return "none";
        String act = AwayActivity.className(top);
        boolean checkTruncation = !(a.length > 1 && a[1].equals("fast"));
        if (!checkTruncation && settledTreeRev == Inspect.rev() && settledTreeBody != null
            && System.nanoTime() - settledTreeNanos < SETTLED_TREE_NANOS
            && act.equals(settledTreeAct) && pendingScript.isEmpty() && drag == null) {
          return act + "\u001d" + settledTreeBody;
        }
        String body = Nodes.tree(AccessibleWindows.reported(rootViews()), checkTruncation);
        if (!checkTruncation && pendingScript.isEmpty() && drag == null) {
          keepSettledTree(Inspect.rev(), act, body);
        }
        return act + "\u001d" + body;
      }
      case "windows" -> {
        StringBuilder b = new StringBuilder();
        for (View r : rootViews()) b.append(ViewTree.window(r, position(r))).append("; ");
        return b.toString();
      }
      case "viewtree" -> {
        // viewtree [FILE]: every view of every window, one per line (ViewTree). A reply is one line, so it joins them
        // with "; " (indentation kept); FILE gets them as lines.
        String tree = ViewTree.dump(rootViews(), this::position);
        if (a.length < 2) return tree.strip().replace("\n", "; ");
        Files.writeString(Storage.absolute(a[1]), tree);
        return "ok, " + tree.lines().count() + " lines in " + Storage.absolute(a[1]);
      }
      case "selftest" -> {
        if (a.length == 2 && a[1].equals("gpu")) return dev.apksim.gpu.GpuFallbackCheck.run(app);
        if (a.length == 2 && a[1].equals("external-binders")) return ExternalBinders.selftest(app);
        if (a.length == 2 && a[1].equals("long-write")) return dev.apksim.video.SelfTest.longWrite();
        // selftest [file]: libwebrtc's native scaler (19 arguments: stack arguments must be translated; needs an APK with
        // libwebrtc), and with a file, MediaCodec as media players use it: H.264 (.h264) or HEVC (.h265) to a Surface,
        // AAC (.aac, ADTS) or MP3 (.mp3) through AudioTrack to the speakers.
        String r;
        try {
          r = dev.apksim.video.SelfTest.scale();
        } catch (ReflectiveOperationException | LinkageError e) {
          r = "scale: no libwebrtc in this app";
        }
        r += " | " + dev.apksim.video.SelfTest.colour();
        if (a.length > 1) r += " | " + dev.apksim.video.SelfTest.file(app, a[1]);
        return r;
      }
      case "tap-text" -> {
        // tap-text TEXT: a tap at the centre of the first element showing TEXT (or described by it).
        String text = String.join(" ", java.util.Arrays.copyOfRange(a, 1, a.length));
        int[] at = Nodes.centreOf(AccessibleWindows.reported(rootViews()), text);
        if (at == null) return Answers.failed("not found: " + text);
        pendingScript.add(new SimWindow.Event(SimWindow.DOWN, at[0], at[1], 0));
        pendingScript.add(new SimWindow.Event(SimWindow.UP, at[0], at[1], 0));
        return "tapped " + at[0] + "," + at[1];
      }
      case "nodes" -> {
        // The windows accessibility reports (none a touch-modal or full-screen window covers); `nodes all`: every one.
        // `nodes tree [all] [ids]`: every node with its depth, class, id and flags (Nodes.tree), for scripts/crawl.py;
        // `ids` adds each node's id in `ui tree`.
        boolean tree = a.length > 1 && a[1].equals("tree");
        boolean all = false, ids = false;
        for (int i = tree ? 2 : 1; i < a.length; i++) {
          all |= a[i].equals("all");
          ids |= tree && a[i].equals("ids");
        }
        java.util.List<View> roots = all ? rootViews() : AccessibleWindows.reported(rootViews());
        return tree ? Nodes.tree(roots, true, ids) : Nodes.dump(roots);
      }
      case "logcat" -> {
        // logcat on|off: the app's android.util.Log output to this process's stderr (Robolectric drops it otherwise).
        if (a.length > 1 && !a[1].matches("on|off")) return Answers.failed("usage: logcat on|off");
        AdbLog.showOn(a.length > 1 && a[1].equals("off") ? null : System.err);
        return "ok";
      }
      case "video" -> {
        // video: decode and draw counts; video on|blank: the mode codecs configured from now on take (Features).
        return a.length > 1 ? Features.videoCommand(a[1]) : Features.describe() + " | " + dev.apksim.video.VideoSurfaces.report();
      }
      case "audio" -> {
        // audio [on|mute]: sound on or silent from now on, open tracks included (Features).
        return Features.audioCommand(a);
      }
      case "vsync" -> {
        return SimWindow.remoteVsync(a);
      }
      case "maxfps" -> {
        String r = Features.maxFpsCommand(a);
        applyFrameDelay(firstFrame);
        return r;
      }
      case "webrtclog" -> {
        // libwebrtc's own log (ICE, networks, codecs) to stderr: webrtclog [verbose|info|warning|error].
        Class<?> logging = Class.forName("org.webrtc.Logging", true, Host.class.getClassLoader());
        Class<?> severity = Class.forName("org.webrtc.Logging$Severity", true, Host.class.getClassLoader());
        Object level = severity.getField("LS_" + (a.length > 1 ? a[1] : "info").toUpperCase()).get(null);
        logging.getMethod("enableLogToDebugOutput", severity).invoke(null, level);
        return "ok";
      }
      case "touchmode" -> {
        return TouchMode.command(a);
      }
      case "screenreader" -> {
        return ScreenReader.command(a);  // issue 805
      }
      case "slop" -> {
        android.view.ViewConfiguration vc = android.view.ViewConfiguration.get(app);
        return "touch=" + vc.getScaledTouchSlop() + " paging=" + vc.getScaledPagingTouchSlop() + " doubleTap=" + vc.getScaledDoubleTapSlop()
            + " minFling=" + vc.getScaledMinimumFlingVelocity() + " maxFling=" + vc.getScaledMaximumFlingVelocity();
      }
      case "insets" -> {
        // What the app sees: system bar insets as delivered to each root view.
        StringBuilder b = new StringBuilder();
        for (View r : rootViews()) {
          android.view.WindowInsets wi = r.getRootWindowInsets();
          b.append(r.getClass().getSimpleName()).append(' ').append(wi == null ? "null"
              : wi.getInsets(android.view.WindowInsets.Type.systemBars()) + " ime=" + wi.getInsets(android.view.WindowInsets.Type.ime())
                  + cutoutAndCorners(wi))
              .append("; ");
        }
        return b.toString();
      }
      case "frames" -> {
        String held = " | off-vsync frames=" + offVsyncFrames + " held for their vsync=" + heldForVsync;
        offVsyncFrames = heldForVsync = 0;
        return hw.frameIntervals() + " | " + SimWindow.vsyncStats() + held + " | " + GpuFallbacks.report(true);
      }
      case "display" -> {
        return SimWindow.displayInfo();
      }
      case "shaders" -> {
        return TrackedRuntimeShader.report() + " effects: runtime=" + dev.apksim.gpu.GpuEffects.runtimeEffects + " blur=" + dev.apksim.gpu.GpuEffects.otherEffects
            + " | " + GpuFallbacks.report(false) + HwuiPatch.report();
      }
      case "fps" -> {
        // Frames that reached the window since the last `fps`, and what each stage cost on average.
        long now = System.nanoTime();
        double secs = (now - windowStart) / 1e9;
        long shown = hw.presented - windowPresented;
        double n = Math.max(1, shown) * 1e6;
        String r = String.format("fps=%.1f frames=%d overBudget=%d | main: looper=%.2f record=%.2f (gpu=%.2f: wait=%.2f copy=%.2f) syncWait=%.2f | raster=%.2f present=%.2f",
            shown / secs, shown, hw.overBudget, looperNanos / n, hw.recordNanos / n, TrackedRuntimeShader.renderNanos / n,
            TrackedRuntimeShader.collectNanos / n, TrackedRuntimeShader.publishNanos / n,
            hw.syncWaitNanos / n, hw.renderNanos / n, hw.presentNanos / n);
        windowStart = now;
        windowPresented = hw.presented;
        hw.overBudget = 0;
        hw.recordNanos = 0;
        hw.renderNanos = 0;
        hw.presentNanos = 0;
        hw.syncWaitNanos = 0;
        looperNanos = 0;
        TrackedRuntimeShader.renderNanos = 0;
        TrackedRuntimeShader.collectNanos = 0;
        TrackedRuntimeShader.publishNanos = 0;
        return r;
      }
      case "stats" -> {
        Runtime rt = Runtime.getRuntime();
        // clockAheadMs: how far SystemClock has run ahead of real time since the loop started (negative: behind, from
        // stalls it does not replay). It should stay within a frame or two; app timers fire early by as much.
        long ahead = SystemClock.uptimeMillis() - clockBaseMs - (System.nanoTime() - clockBaseNanos) / 1_000_000L;
        // footprintMb: the process as the system counts it (Footprint), which Java's heap figure is a fraction of.
        long fp = Footprint.bytes();
        return String.format("frames=%d heapUsedMb=%d footprintMb=%d cpuMs=%d pid=%d data=%s clockAheadMs=%d lastDown=%s inputMerged=%d gpuFallbacks=%d drawn=%d glFrames=%s", frames,
            (rt.totalMemory() - rt.freeMemory()) >> 20, fp < 0 ? -1 : fp >> 20, Footprint.cpuMs(),
            ProcessHandle.current().pid(), dataDir, ahead, lastDown, inputMerged, GpuFallbacks.total(), hw.presented,
            dev.apksim.video.EglWindow.counts());
      }
      case "redraw" -> {
        // Draws a frame now even if nothing changed (a frame stream that just started needs the current screen).
        for (View r : rootViews()) r.invalidate();
        controls.streamHidden();  // nothing draws in the background
      }
      default -> {
        String r = controls.run(a);
        if (Main.HAS_PLUGINS && a[0].equals("plugin")) r = ServicePlugins.command(a);
        return r != null ? r : Answers.failed("unknown command: " + a[0]);
      }
    }
    return "ok";
  }
}

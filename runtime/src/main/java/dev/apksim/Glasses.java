package dev.apksim;

import android.app.Activity;
import android.app.ActivityOptions;
import android.app.Application;
import android.companion.virtual.VirtualDeviceManager;
import android.companion.virtual.VirtualDeviceParams;
import android.content.ComponentName;
import android.content.Context;
import android.content.Intent;
import android.content.pm.ActivityInfo;
import android.content.res.Configuration;
import android.content.res.Resources;
import android.graphics.Bitmap;
import android.graphics.HardwareRenderer;
import android.graphics.RecordingCanvas;
import android.graphics.Rect;
import android.graphics.RenderNode;
import android.hardware.display.VirtualDisplay;
import android.hardware.display.VirtualDisplayConfig;
import android.media.Image;
import android.media.ImageReader;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import android.os.SystemClock;
import android.util.DisplayMetrics;
import android.view.Gravity;
import android.view.InputDevice;
import android.view.KeyCharacterMap;
import android.view.KeyEvent;
import android.view.MotionEvent;
import android.view.Surface;
import android.view.View;
import android.view.WindowManager;
import java.io.FileOutputStream;
import java.util.ArrayDeque;
import java.util.ArrayList;
import java.util.Iterator;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.WeakHashMap;
import org.robolectric.Robolectric;
import org.robolectric.RuntimeEnvironment;
import org.robolectric.android.controller.ActivityController;
import org.robolectric.shadow.api.Shadow;
import org.robolectric.shadows.ShadowInputEvent;
import org.robolectric.shadows.ShadowVirtualDeviceManager;
import org.robolectric.util.ReflectionHelpers;
import org.robolectric.util.ReflectionHelpers.ClassParameter;

/**
 * AI glasses connected to the phone ({@code --glasses}, the `glasses` command; docs/internals/glasses.md): a virtual device
 * with a display of its own, as Glasses Core makes them, on which an app of Jetpack Projected starts activities that run
 * in the phone's process beside the phone's. They have a stack here, apart from {@link Host}'s: the top one of each is
 * resumed and focused. {@link Host#rootViews} leaves their windows out, so all else (the frame, touches, `nodes`) is
 * the phone's; the glasses' windows are drawn by a renderer of their own ({@link Screen}).
 *
 * <p>{@code --device glasses} is the other way round, the glasses' screen as the only one, for an app of Jetpack Compose
 * Glimmer launched on its own: only {@link GlassesCore}'s services and the touchpad are of use there.
 *
 * <p>Main thread, but for {@link Device#glassesConnected} and {@link #asked}.
 */
final class Glasses {
  /** ProjectionDisplay, as the AI glasses emulator's Glasses Core creates it. */
  static final int WIDTH = 450, HEIGHT = 394;
  private static final int DPI = 160;
  /** Jetpack Projected knows the device by the prefix ProjectionDevice and the display by its whole name. */
  private static final String DEVICE = "ProjectionDevice-Glasses Simulator", DISPLAY = "ProjectionDisplay";

  /** The glasses' touchpad: its ranges, and how far a stroke of the emulator's goes in them (forward is +X, up is -Y). */
  private static final int PAD_X = 1541, PAD_Y = 296, STROKE_X = 220, STROKE_Y = 80;
  private static final long STROKE_MS = 150, TAP_MS = 50;
  /** Input device ids clear of ShadowSimInputManagerGlobal's. */
  private static final int TOUCHPAD_ID = 0x6c00, DPAD_ID = 0x6d00;

  private static volatile int display = -1;
  private static VirtualDeviceManager.VirtualDevice device;
  private static GlassesCore core;
  /** When the last stroke asked for is over. */
  private static long strokeEnds;
  private static final ArrayDeque<ActivityController<? extends Activity>> stack = new ArrayDeque<>();
  /** The starts a glasses activity made, until Host takes them: with no display named, they go to its display. */
  private static final Map<Intent, java.lang.ref.WeakReference<Activity>> asked = new WeakHashMap<>();

  private Glasses() {}

  /** Before the Application's onCreate, and before its providers. */
  static void beforeApplicationOnCreate(Application app) {
    boolean only = Device.peek().glasses();
    if (!only && !Boolean.getBoolean("apksim.glasses")) return;
    if (!only && TestActivities.testRun()) {
      System.err.println("[apksim] --glasses: not in a test run, where a second display's activities are not run");
      return;
    }
    core = new GlassesCore(app);
    if (!only) connect(app);
  }

  private static void connect(Application app) {
    VirtualDeviceManager manager = app.getSystemService(VirtualDeviceManager.class);
    device = manager.createVirtualDevice(1, new VirtualDeviceParams.Builder().setName(DEVICE).build());
    VirtualDisplayConfig config = new VirtualDisplayConfig.Builder(DISPLAY, WIDTH, HEIGHT, DPI)
        .setDisplayCategories(Set.of("xr_projected", "android.hardware.display.category.XR_PROJECTED")).build();
    VirtualDisplay made = device.createVirtualDisplay(config, Runnable::run, null);
    display = made.getDisplay().getDisplayId();
    Device.glassesConnected = true;
    System.err.println("[apksim] glasses: connected, display " + display);
  }

  /** Ends the activities on the glasses, as `restart` does the phone's; {@code results}, unless null, hears that they are over. */
  static void empty(ActivityResults results) {
    while (!stack.isEmpty()) {
      ActivityController<? extends Activity> c = stack.pop();
      Crashes.app(() -> {
        if (results != null) c.get().finish();
        Host.moveTo(c, 0);
        Host.destroyActivity(c);
        if (results != null) results.finishedAway(c);
      });
    }
  }

  /** The glasses go: their activities end with the display, then the app hears that the device is gone. */
  private static void disconnect(ActivityResults results) {
    empty(results);
    if (screen != null) screen.close();
    screen = null;
    for (int base : new int[] {TOUCHPAD_ID, DPAD_ID}) inputDevices().remove(base + display);
    Device.glassesConnected = false;
    display = -1;
    VirtualDeviceManager.VirtualDevice gone = device;
    device = null;
    gone.close();
  }

  /** Between the tests of a run: Robolectric's reset leaves the virtual device in its list. */
  static void reset() {
    if (core == null) return;  // none were asked for: a test's own virtual devices are Robolectric's to close
    Device.glassesConnected = false;
    strokeEnds = 0;
    display = -1;
    device = null;
    core = null;
    screen = null;
    recorded = false;
    stack.clear();
    synchronized (asked) {
      asked.clear();
    }
    ReflectionHelpers.<List<?>>getStaticField(ShadowVirtualDeviceManager.class, "mVirtualDevices").clear();
  }

  // ---------------------------------------------------------------- windows

  /** Whether the activity is on the glasses' display. */
  static boolean has(Activity a) {
    return Device.glassesConnected && a.getDisplayId() == display;
  }

  /** Whether the window is on the glasses' display. */
  static boolean owns(View root) {
    if (!Device.glassesConnected) return false;
    Activity a = TestActivities.activityOf(root);
    return (a != null ? a : root.getContext()).getDisplayId() == display;
  }

  /** {@code added} without the glasses' windows. */
  static List<View> phone(List<View> added) {
    added.removeIf(Glasses::owns);
    return added;
  }

  /** The glasses' activities, bottom first. */
  static List<Activity> activities() {
    return activities(null);
  }

  /** As Host's: one that has left the stack and still hears of its end, and the stack with it. Main thread. */
  private static Activity leaving;
  private static List<Activity> leavingFrom;

  static boolean leaves(Activity a) {
    return a != null && a == leaving;
  }

  /** The same, and as it was with A while that one leaves it. */
  static List<Activity> activities(Activity a) {
    List<Activity> from = leavingFrom;
    if (leaves(a) && from != null) return new ArrayList<>(from);
    for (int tries = 0; ; tries++) {
      List<Activity> order = new ArrayList<>();
      try {
        for (ActivityController<? extends Activity> c : stack) order.add(0, c.get());
        return order;
      } catch (RuntimeException e) {  // it changed meanwhile, for one who asks on another thread
        if (tries == 4 || android.os.Looper.getMainLooper().isCurrentThread()) throw e;
        Thread.yield();
      }
    }
  }

  /** The glasses' windows, bottom first: each activity's together, in the stack's order. */
  static List<View> windows() {
    List<Activity> order = activities();
    List<View> out = new ArrayList<>(ReflectionHelpers.<List<View>>getField(android.view.WindowManagerGlobal.getInstance(), "mViews"));
    out.removeIf(v -> !owns(v));
    out.sort(java.util.Comparator.comparingInt(v -> order.indexOf(TestActivities.activityOf(v))));
    return Host.stackSubWindows(out);
  }

  /** The windows of the glasses' screen: the connected ones', or the only screen's of {@code --device glasses}. */
  private static List<View> targets() {
    return Device.glassesConnected ? windows() : Host.rootViews();
  }

  /** Where a window goes on the glasses' display, which has no bars: by its gravity and offsets. */
  static int[] position(View root, int w, int h) {
    if (!(root.getLayoutParams() instanceof WindowManager.LayoutParams lp)) return new int[2];
    Rect bounds = new Rect(0, 0, WIDTH, HEIGHT), out = new Rect();
    int gravity = Gravity.getAbsoluteGravity(lp.gravity, root.getLayoutDirection());
    Gravity.apply(gravity, w, h, bounds, lp.x, lp.y, out);
    if ((lp.flags & WindowManager.LayoutParams.FLAG_LAYOUT_NO_LIMITS) == 0) Gravity.applyDisplay(gravity, bounds, out);
    return new int[] {out.left, out.top};
  }

  /** A window was added to the glasses' display. It is not a touch screen: the window starts out of touch mode, whatever the phone's is. */
  static void added(View root) {
    Object vri = root.getParent();
    if (vri != null) ReflectionHelpers.setField(vri, "mAddedTouchMode", false);
  }

  /** A traversal of one of the glasses' windows: drawn, as far as its views and their listeners know. */
  static void drawn(View root, HwRenderer hw) {
    ArrayList<Runnable> commits = hw.commits(root);
    root.getViewTreeObserver().dispatchOnDraw();
    hw.record(root);
    recorded = true;
    if (commits != null) new Handler(Looper.getMainLooper()).post(() -> commits.forEach(Runnable::run));
  }

  // ---------------------------------------------------------------- activities

  /** {@code who} asked for a start (Instrumentation.execStartActivity). Any thread. */
  static void asked(Intent intent, Context who) {
    Activity a = who instanceof Activity act && act.getDisplayId() == display ? act : null;
    synchronized (asked) {
      if (a == null) asked.remove(intent); else asked.put(intent, new java.lang.ref.WeakReference<>(a));
    }
  }

  /** The glasses activity that asked for the start, or {@code phone}, the top one of the phone's. */
  static ActivityController<? extends Activity> asking(Intent intent, ActivityController<? extends Activity> phone) {
    java.lang.ref.WeakReference<Activity> by;
    synchronized (asked) {
      by = asked.get(intent);
    }
    Activity a = by == null ? null : by.get();
    if (a != null) for (ActivityController<? extends Activity> c : stack) if (c.get() == a) return c;
    return phone;
  }

  /** Whether a start goes to the glasses: to the display its options name, else that of the activity that asked. */
  static boolean takes(Intent intent, Bundle options) {
    int to = options == null ? -1 : ActivityOptions.fromBundle(options).getLaunchDisplayId();
    if (to >= 0) return to == display;
    synchronized (asked) {
      return asked.containsKey(intent);
    }
  }

  /** Starts the app's activity {@code name} on the glasses. The new one, or null: a running one took the intent. */
  static ActivityController<? extends Activity> start(String name, Intent intent, boolean forResult) throws Exception {
    if (!forResult && deliver(name, intent)) return null;
    Intent started = intent.getComponent() == null
        ? new Intent(intent).setComponent(new ComponentName(RuntimeEnvironment.getApplication().getPackageName(), name)) : intent;
    ActivityController<? extends Activity> top = stack.peek();
    List<ActivityController<? extends Activity>> cleared = Host.clearsTask(intent) ? new ArrayList<>(stack) : List.of();
    @SuppressWarnings("unchecked")
    ActivityController<? extends Activity>[] made = new ActivityController[1];
    Crashes.app(() -> {
      Class<? extends Activity> cls = Class.forName(AppInfo.activityClass(name), true, Glasses.class.getClassLoader()).asSubclass(Activity.class);
      if (top != null) top.pause();
      Bundle there = ActivityOptions.makeBasic().setLaunchDisplayId(display).toBundle();
      ActivityController<? extends Activity> c = AppTasks.start(intent, () -> Robolectric.buildActivity(cls, started, there));
      place(c.get());
      c.stayOn(there, Glasses::place);
      stack.push(made[0] = c);
      c.setup();
      for (ActivityController<? extends Activity> old : cleared) if (!old.get().isFinishing()) old.get().finish();
      // As on the phone (Host.updateActivityStack): a no-history activity ends once an opaque one covers it.
      if (top != null && !top.get().isFinishing() && !c.get().isFinishing() && !Host.seeThrough(c.get()) && Host.noHistory(top.get())) {
        top.get().finish();
      }
      return null;
    });
    arrange();
    return made[0];
  }

  /** An activity just attached to the glasses' display, before its onCreate. */
  private static void place(Activity a) {
    a.getBaseContext().updateDeviceId(device.getDeviceId());
    configure(a);
  }

  /** Activity.recreate() of one on the glasses. False when it is not. */
  static boolean recreate(ActivityController<?> c) {
    if (!stack.contains(c)) return false;
    Activity a = c.get();
    c.configurationChange(new Configuration(a.getResources().getConfiguration()), a.getResources().getDisplayMetrics(), 0x80000000);
    if (!c.get().isFinishing()) arrange();  // else as it ends, as on the phone (DeviceControls.recreate)
    return true;
  }

  /** The display's size and density in the activity's configuration, which has the phone's: the rest of it stays so. */
  private static void configure(Activity a) {
    // Not Display.getRealMetrics: that reads the bounds of the configuration, the phone's still.
    DisplayMetrics metrics = new DisplayMetrics();
    metrics.widthPixels = metrics.noncompatWidthPixels = WIDTH;
    metrics.heightPixels = metrics.noncompatHeightPixels = HEIGHT;
    metrics.density = metrics.noncompatDensity = 1f;
    metrics.densityDpi = metrics.noncompatDensityDpi = DPI;
    metrics.xdpi = metrics.ydpi = metrics.noncompatXdpi = metrics.noncompatYdpi = DPI;
    Resources resources = a.getResources();
    Configuration c = new Configuration(resources.getConfiguration());
    c.densityDpi = DPI;
    c.screenWidthDp = WIDTH;
    c.screenHeightDp = c.smallestScreenWidthDp = HEIGHT;
    c.orientation = Configuration.ORIENTATION_LANDSCAPE;
    c.screenLayout = Configuration.reduceScreenLayout(Configuration.resetScreenLayout(c.screenLayout), WIDTH, HEIGHT);
    c.touchscreen = Configuration.TOUCHSCREEN_NOTOUCH;
    c.navigation = Configuration.NAVIGATION_DPAD;
    Rect bounds = new Rect(0, 0, WIDTH, HEIGHT);
    c.windowConfiguration.setBounds(bounds);
    c.windowConfiguration.setMaxBounds(bounds);
    c.windowConfiguration.setAppBounds(bounds);
    metrics.scaledDensity = metrics.noncompatScaledDensity = c.fontScale;
    resources.updateConfiguration(c, metrics);
    ReflectionHelpers.setField(a, "mCurrentConfig", new Configuration(c));
  }

  /** A start that a running activity takes: a singleTask or singleInstance one, a singleTop one on top, or CLEAR_TOP's. */
  private static boolean deliver(String name, Intent intent) {
    if (Host.clearsTask(intent)) return false;
    ActivityController<? extends Activity> target = null;
    boolean top = true;
    for (ActivityController<? extends Activity> c : stack) {
      if (c.get().isFinishing()) continue;
      if (c.get().getClass().getName().equals(AppInfo.activityClass(name))) {
        target = c;
        break;
      }
      top = false;
    }
    if (target == null) return false;
    int mode = ((ActivityInfo) ReflectionHelpers.getField(target.get(), "mActivityInfo")).launchMode;
    boolean singleTop = mode == ActivityInfo.LAUNCH_SINGLE_TOP || (intent.getFlags() & Intent.FLAG_ACTIVITY_SINGLE_TOP) != 0;
    boolean single = mode > ActivityInfo.LAUNCH_SINGLE_TOP;
    boolean clearTop = (intent.getFlags() & Intent.FLAG_ACTIVITY_CLEAR_TOP) != 0;
    AppTasks.Up up = AppTasks.up(intent);
    if (up != null) {
      singleTop = up.takes;
      clearTop = up.clears;
      single = singleTop && clearTop;
    }
    if (!single && !(singleTop && (top || clearTop)) && !clearTop) return false;
    boolean taken = single || singleTop;
    Throwable clearing = new Throwable("a start of " + name);
    ActivityController<? extends Activity> running = target;
    Crashes.app(() -> {
      for (ActivityController<? extends Activity> c : stack) {  // top first
        if (c == running) break;
        if (!c.get().isFinishing()) AppTasks.endOther(c.get(), clearing);  // a result that it has set is not sent
      }
      if (!taken) {
        AppTasks.endOther(running.get(), clearing);  // a standard one under CLEAR_TOP alone is made again
        return;
      }
      if (running.get().isResumed()) running.pause();
      running.newIntent(intent);
    });
    if (taken) arrange();
    return taken;
  }

  private static void arrange() {
    Host.arrange(new ArrayList<>(stack), false);
    focusTop();
  }

  /** The top window of the glasses has the focus of their display, whichever has the phone's. */
  static void focusTop() {
    List<View> windows = windows();
    View top = Host.keyTarget(windows);
    if (top == null) for (View v : windows) if (v.getVisibility() == View.VISIBLE) top = v;  // not laid out yet
    if (top != null) ShadowSimWindowManagerImpl.focus(top, windows);
  }

  /** Host's turn: the finished activities go, and give their results. */
  static void update(ActivityResults results) {
    boolean removed = false;
    for (Iterator<ActivityController<? extends Activity>> it = stack.iterator(); it.hasNext(); ) {
      ActivityController<? extends Activity> c = it.next();
      if (!c.get().isFinishing()) continue;
      leavingFrom = activities();
      leaving = c.get();
      it.remove();
      Host.moveTo(c, 0);
      Host.destroyActivity(c);
      results.finishedAway(c);
      removed = true;
    }
    leaving = null;
    leavingFrom = null;
    if (removed) arrange();
  }

  // ---------------------------------------------------------------- the command

  static final String USAGE = "usage: glasses [info | connect | disconnect | nodes | shot FILE.png | tap | swipe forward|backward|up|down"
      + " | key up|down|left|right|center | back | camera | battery LEVEL [charging] | active on|off | visuals on|off | audio on|off]";

  /** `glasses ...`: the glasses' state, their touchpad and buttons, and what is on their display. */
  static String command(Application app, HwRenderer hw, ActivityResults results, String[] a) throws Exception {
    String what = a.length > 1 ? a[1] : "";
    boolean only = !Device.glassesConnected && Device.current().glasses();
    if (only && core == null) core = new GlassesCore(app);  // `device glasses` in a running instance
    if (what.equals("connect")) {
      if (only) return Answers.failed("error: --device glasses is the glasses' own screen");
      if (Device.glassesConnected) return "ok, connected already";
      if (core == null) core = new GlassesCore(app); else core.connected(true);
      Crashes.app(() -> connect(app));
      return "ok, display " + display;
    }
    if (!Device.glassesConnected && !only || core == null) return Answers.failed("error: no glasses are connected: glasses connect, or launch with --glasses");
    switch (what) {
      case "" -> {
        List<String> names = new ArrayList<>();
        for (ActivityController<? extends Activity> c : stack) names.add(c.get().getClass().getSimpleName());
        return "glasses: " + (only ? "this device" : "display " + display) + ", " + core.summary() + (only ? "" : ", activities: " + (names.isEmpty() ? "none" : String.join(", ", names)));
      }
      case "info" -> {
        JsonOut o = new JsonOut(256).obj().key("display").num(only ? 0 : display).key("device").str(only ? "" : DEVICE)
            .key("width").num(WIDTH).key("height").num(HEIGHT).key("activities").arr();
        for (ActivityController<? extends Activity> c : stack) o.str(c.get().getClass().getName());
        o.endArr();
        core.describe(o);
        return o.endObj().b.toString();
      }
      case "disconnect" -> {
        if (only) return Answers.failed("error: --device glasses is the glasses' own screen");
        core.connected(false);
        disconnect(results);
        return "ok";
      }
      case "nodes" -> {
        if (only) return Answers.failed("error: the glasses are this device: nodes");
        String s = Nodes.tree(AccessibleWindows.reported(windows()), false);
        return s.isEmpty() ? "nothing is on the glasses" : s;
      }
      case "shot" -> {
        if (a.length != 3) return Answers.failed(USAGE);
        if (only) return Answers.failed("error: the glasses are this device: shot FILE");
        frame(windows(), hw);
        if (screen == null || screen.drawn.isEmpty() || screen.shown == null) return Answers.failed("error: nothing is on the glasses");
        screen.save(a[2]);
        return "ok";
      }
      case "tap" -> stroke(0, 0);
      case "swipe" -> {
        switch (a.length == 3 ? a[2] : "") {
          case "forward" -> stroke(STROKE_X, 0);
          case "backward" -> stroke(-STROKE_X, 0);
          case "up" -> stroke(0, -STROKE_Y);
          case "down" -> stroke(0, STROKE_Y);
          default -> {
            return Answers.failed(USAGE);
          }
        }
      }
      case "key" -> {
        int code = switch (a.length == 3 ? a[2] : "") {
          case "up" -> KeyEvent.KEYCODE_DPAD_UP;
          case "down" -> KeyEvent.KEYCODE_DPAD_DOWN;
          case "left" -> KeyEvent.KEYCODE_DPAD_LEFT;
          case "right" -> KeyEvent.KEYCODE_DPAD_RIGHT;
          case "center" -> KeyEvent.KEYCODE_DPAD_CENTER;
          default -> 0;
        };
        if (code == 0) return Answers.failed(USAGE);
        return key(code);
      }
      case "back" -> {
        if (Host.keyTarget(targets()) == null) return Answers.failed("error: nothing is on the glasses");
        afterStrokes(() -> {
          android.window.OnBackInvokedCallback top = Host.topBackCallback(Host.keyTarget(targets()));
          if (top == null) press(KeyEvent.KEYCODE_BACK); else Crashes.app(top::onBackInvoked);  // as the phone's Back
        });
      }
      case "camera" -> {
        String heard = core.camera();
        return heard == null ? Answers.failed("error: the app listens to no input events and set no input receiver") : "ok, " + heard;
      }
      case "battery" -> {
        int level = a.length > 2 && a[2].matches("\\d{1,3}") ? Integer.parseInt(a[2]) : -1;
        if (level < 0 || level > 100 || a.length > 4 || a.length == 4 && !a[3].equals("charging")) return Answers.failed(USAGE);
        core.battery(level, a.length == 4);
      }
      case "active", "visuals", "audio" -> {
        String value = a.length == 3 ? a[2] : "";
        if (!value.equals("on") && !value.equals("off")) return Answers.failed(USAGE);
        boolean set = value.equals("on");
        if (what.equals("active")) core.active(set); else if (what.equals("visuals")) core.visuals(set); else core.audio(set);
      }
      default -> {
        return Answers.failed(USAGE);
      }
    }
    return "ok";
  }

  /**
   * The glasses' own renderer. Each frame its windows record is rasterized, as on a device, although only `glasses shot`
   * looks at it: HWUI drops the display lists of layers that Compose keeps in a tree of its own meanwhile unless they
   * are in this one too, and a picture made from time to time lacked them.
   */
  private static final class Screen {
    final HardwareRenderer renderer = new HardwareRenderer();
    final RenderNode content = RenderNode.create("apksim-glasses", null);
    final ImageReader reader = dev.apksim.camera.ShadowSimImageReader.raster(WIDTH, HEIGHT, 2);
    final Surface surface = reader.getSurface();
    Image shown;
    List<View> drawn = List.of();

    Screen() {
      content.setPosition(0, 0, WIDTH, HEIGHT);
      renderer.setSurface(surface);
      renderer.setContentRoot(content);
    }

    void draw(List<View> windows, HwRenderer hw) {
      RecordingCanvas c = content.beginRecording(WIDTH, HEIGHT);
      c.drawColor(0xff000000);  // what the glasses leave clear
      for (View v : windows) {
        if (v.getLayoutParams() instanceof WindowManager.LayoutParams lp && (lp.flags & WindowManager.LayoutParams.FLAG_DIM_BEHIND) != 0) {
          c.drawColor((int) (lp.dimAmount * 255) << 24);
        }
        int[] at = position(v, v.getWidth(), v.getHeight());
        c.save();
        c.translate(at[0], at[1]);
        c.drawRenderNode(hw.recording(v));  // as its traversal made it: one that is dirty again has the next
        c.restore();
      }
      content.endRecording();
      hw.shown(windows);
      drawn = windows;
      hw.finish();  // the phone's frame in flight reads the shaders' pictures
      dev.apksim.gpu.GpuRenderNode.beforeSync();
      renderer.createRenderRequest().syncAndDraw();
      Image next = reader.acquireNextImage();
      if (next == null) return;
      if (shown != null) shown.close();
      shown = next;
    }

    void save(String file) throws Exception {
      Bitmap picture = Bitmap.createBitmap(WIDTH, HEIGHT, Bitmap.Config.ARGB_8888);
      try (FileOutputStream out = new FileOutputStream(file)) {
        java.nio.ByteBuffer pixels = shown.getPlanes()[0].getBuffer();
        pixels.rewind();
        picture.copyPixelsFromBuffer(pixels);
        pixels.rewind();
        picture.compress(Bitmap.CompressFormat.PNG, 100, out);
      } finally {
        picture.recycle();
      }
    }

    void close() {
      renderer.setSurface(null);
      renderer.destroy();
      content.discardDisplayList();
      if (shown != null) shown.close();
      reader.close();
      surface.release();
    }
  }

  private static Screen screen;
  private static boolean recorded;

  /** Host's turn: draws the glasses' windows if one was recorded since the last frame, came or went. {@code windows}: theirs. */
  static void frame(List<View> windows, HwRenderer hw) {
    List<View> shown = new ArrayList<>(windows);
    shown.removeIf(v -> !HwRenderer.drawn(v));
    if (screen == null ? shown.isEmpty() : !recorded && shown.equals(screen.drawn)) return;
    if (screen == null) screen = new Screen();
    recorded = false;
    screen.draw(shown, hw);
  }

  // ---------------------------------------------------------------- input

  /**
   * A finger's stroke on the glasses' touchpad, from {@code projection-vnt-N}: SOURCE_TOUCH_NAVIGATION events, which the
   * focused view gets, as it does keys. Compose reads the device's ranges to see that X is the way along.
   */
  private static void stroke(int dx, int dy) {
    InputDevice pad = inputDevice(TOUCHPAD_ID);
    int to = display;
    float x = (PAD_X + 1 - dx) / 2f, y = (PAD_Y + 1 - dy) / 2f;
    // After the stroke before it, whose command was answered at its start.
    long down = Math.max(SystemClock.uptimeMillis(), strokeEnds), ms = dx == 0 && dy == 0 ? TAP_MS : STROKE_MS;
    strokeEnds = down + ms + 1;
    int steps = dx == 0 && dy == 0 ? 0 : (int) (ms / 16);
    Handler main = new Handler(Looper.getMainLooper());
    main.postAtTime(() -> touch(pad, to, down, MotionEvent.ACTION_DOWN, x, y), down);
    for (int i = 1; i <= steps; i++) {
      float f = i / (float) steps;
      main.postAtTime(() -> touch(pad, to, down, MotionEvent.ACTION_MOVE, x + dx * f, y + dy * f), down + ms * i / (steps + 1));
    }
    main.postAtTime(() -> touch(pad, to, down, MotionEvent.ACTION_UP, x + dx, y + dy), down + ms);
  }

  /** {@code to}: the display the stroke began on. The rest of it is dropped if the glasses went meanwhile. */
  private static void touch(InputDevice pad, int to, long down, int action, float x, float y) {
    if (to != display) return;
    View root = Host.keyTarget(targets());
    if (root == null) return;
    MotionEvent.PointerProperties p = new MotionEvent.PointerProperties();
    p.toolType = MotionEvent.TOOL_TYPE_FINGER;
    MotionEvent.PointerCoords at = new MotionEvent.PointerCoords();
    at.x = x;
    at.y = y;
    at.size = 1f;
    at.pressure = action == MotionEvent.ACTION_UP ? 0f : 1f;
    MotionEvent e = MotionEvent.obtain(down, SystemClock.uptimeMillis(), action, 1, new MotionEvent.PointerProperties[] {p},
        new MotionEvent.PointerCoords[] {at}, 0, 0, 1f, 1f, pad.getId(), 0, InputDevice.SOURCE_TOUCH_NAVIGATION, 0);
    ShadowInputEvent shadow = Shadow.extract(e);
    shadow.setDevice(pad);  // Robolectric's event does not look its device up
    try {
      Crashes.app(() -> {
        root.dispatchGenericMotionEvent(e);
      });
    } finally {
      shadow.setDevice(null);  // e goes back to the pool
      e.recycle();
    }
  }

  /** A press of the glasses' D-pad, {@code projection-dpad-N}, or Back. */
  private static String key(int code) {
    if (Host.keyTarget(targets()) == null) return Answers.failed("error: nothing is on the glasses");
    afterStrokes(() -> press(code));
    return "ok";
  }

  /** Runs {@code press} now, or once the strokes asked for before it are over: they are for the screen it may leave. */
  private static void afterStrokes(Runnable press) {
    int to = display;
    if (SystemClock.uptimeMillis() >= strokeEnds) press.run();
    else new Handler(Looper.getMainLooper()).postAtTime(() -> {
      if (to == display) press.run();
    }, strokeEnds);
  }

  private static void press(int code) {
    View root = Host.keyTarget(targets());
    if (root == null) return;
    long now = SystemClock.uptimeMillis();
    InputDevice pad = code == KeyEvent.KEYCODE_BACK ? null : inputDevice(DPAD_ID);
    for (int action : new int[] {KeyEvent.ACTION_DOWN, KeyEvent.ACTION_UP}) {
      KeyEvent e = new KeyEvent(now, now, action, code, 0, 0, pad == null ? KeyCharacterMap.VIRTUAL_KEYBOARD : pad.getId(), 0, 0,
          pad == null ? InputDevice.SOURCE_KEYBOARD : InputDevice.SOURCE_KEYBOARD | InputDevice.SOURCE_DPAD);
      if (pad != null) ((ShadowInputEvent) Shadow.extract(e)).setDevice(pad);
      Crashes.app(() -> Host.sendKeyEvent(root, e));
    }
  }

  /** The glasses' touchpad or D-pad, listed with the phone's devices from its first use. */
  private static InputDevice inputDevice(int base) {
    int on = Math.max(0, display), id = base + on;
    InputDevice known = InputDevice.getDevice(id);
    if (known != null) return known;
    boolean pad = base == TOUCHPAD_ID;
    int source = pad ? InputDevice.SOURCE_TOUCH_NAVIGATION : InputDevice.SOURCE_DPAD;
    String name = (pad ? "projection-vnt-" : "projection-dpad-") + on;
    InputDevice.Builder b = new InputDevice.Builder().setId(id).setName(name).setDescriptor(name).setEnabled(true)
        .setSources(source | (pad ? InputDevice.SOURCE_TOUCHPAD : InputDevice.SOURCE_KEYBOARD)).setAssociatedDisplayId(on)
        .setKeyCharacterMap(KeyCharacterMap.load(KeyCharacterMap.VIRTUAL_KEYBOARD));
    if (pad) {
      b.addMotionRange(MotionEvent.AXIS_X, source, 0, PAD_X, 0, 0, 0).addMotionRange(MotionEvent.AXIS_Y, source, 0, PAD_Y, 0, 0, 0)
          .addMotionRange(MotionEvent.AXIS_PRESSURE, source, 0, 1, 0, 0, 0);
    } else {
      b.setKeyboardType(InputDevice.KEYBOARD_TYPE_NON_ALPHABETIC);
    }
    InputDevice made = b.build();
    inputDevices().put(id, made);
    return made;
  }

  /** The input devices the framework knows, by id. */
  private static android.util.SparseArray<InputDevice> inputDevices() {
    InputDevice.getDeviceIds();  // makes the list
    return ReflectionHelpers.getField(android.hardware.input.InputManagerGlobal.getInstance(), "mInputDevices");
  }
}

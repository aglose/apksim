package dev.apksim;

import android.app.Activity;
import android.app.ActivityManager;
import android.app.Application;
import android.content.ComponentName;
import android.content.ContextWrapper;
import android.content.Intent;
import android.content.pm.PackageManager;
import android.content.res.Resources;
import android.graphics.Bitmap;
import android.graphics.Canvas;
import android.graphics.drawable.ColorDrawable;
import android.os.Bundle;
import android.os.Handler;
import android.os.IBinder;
import android.os.Looper;
import android.view.MotionEvent;
import android.view.View;
import android.view.Window;
import android.view.WindowManager;
import java.io.IOException;
import java.nio.ByteBuffer;
import java.nio.channels.FileChannel;
import java.nio.file.Path;
import java.nio.file.StandardOpenOption;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.Comparator;
import java.util.HashMap;
import java.util.HashSet;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.atomic.AtomicInteger;
import org.robolectric.util.ReflectionHelpers;

/**
 * In the app's default process, what stands on the stack for an activity whose {@code android:process} is another one
 * ({@link AppProcesses}, {@code --processes declared}): it shows the picture that process draws, passes input on to it, and
 * has the activity there started, paused, stopped, given intents and results and finished as it is itself. So the stack,
 * launch modes and results are the default process's alone, as they are the system's on a device. The other side is
 * {@link AwayActivities}.
 */
public final class AwayActivity extends Activity {
  private static final AtomicInteger TOKENS = new AtomicInteger();
  private static final Map<Integer, AwayActivity> BY_TOKEN = new ConcurrentHashMap<>();
  /** How long the next activity waits for the pause of one in another process (AOSP's ActivityRecord.PAUSE_TIMEOUT). */
  private static final long PAUSE_MS = 500;

  private final int token = TOKENS.incrementAndGet();
  private Picture picture = new Picture();
  private String process, className;
  /** The process it runs in, once that has been asked for it. */
  volatile IBinder node;
  /** The state the other process has it in, as Host.state. */
  private int told = 2;
  /** The stand-ins and their states as each process was last told. Main thread. */
  private static final Map<String, List<Integer>> TOLD = new HashMap<>();
  private Screen screen;
  /** The activity has finished, or its process has ended: it is not to be told of this one's end. */
  private boolean over;
  /** What its process ended with, if it was lost to that, else 0. */
  private int lost;
  /** Where its windows take touches, as {@link Host#awayTakes}. The main thread's. */
  private int[] takes = EVERYTHING;
  /** Whether what is below shows, once it is {@link #drawn}. */
  boolean seeThrough;
  /** The no-history activities under it, which finish once this one has a picture that covers them. */
  java.util.List<Activity> covers = java.util.List.of();
  /** The picture of one above it, of the same process, had it: it may have none of its own then. Main thread. */
  private boolean inOther;
  /** Its picture has a dim layer, or would have: see {@link #dimmer}. */
  private boolean dims;
  /** The other process knows that a window above it dims. */
  private boolean dimmedAbove;
  /** One above it has a picture of the same process: that has this one in it. */
  private boolean inAnother;

  /** The class of the activity A stands for, or A's own. */
  static String className(Activity a) {
    if (!(a instanceof AwayActivity away)) return a.getClass().getName();
    if (away.className == null) {  // as it is attached: before its onCreate (AppTasks)
      ComponentName declared = away.getIntent() == null ? null : away.getIntent().getComponent();
      if (declared == null) return a.getClass().getName();
      away.className = AppInfo.activityClass(declared.getClassName());
    }
    return away.className;
  }

  static AwayActivity of(int token) {
    return BY_TOKEN.get(token);
  }

  /** Before anything is called on it: the app's ActivityLifecycleCallbacks here hear nothing of an activity of another process. */
  void unseen() {
    Application none = new Application();
    ReflectionHelpers.setField(ContextWrapper.class, none, "mBase", getApplication().getBaseContext());
    ReflectionHelpers.setField(Activity.class, this, "mApplication", none);
  }

  @Override
  protected void onCreate(Bundle state) {
    ComponentName declared = getIntent().getComponent();
    process = AppProcesses.awayActivity(declared);
    className = className(this);
    try {
      Resources.Theme theirs = getResources().newTheme();
      theirs.applyStyle(getPackageManager().getActivityInfo(declared, 0).getThemeResource(), true);
      setTheme(Host.seeThrough(theirs) ? android.R.style.Theme_Translucent_NoTitleBar : android.R.style.Theme_NoTitleBar);
    } catch (PackageManager.NameNotFoundException e) {
      throw new IllegalStateException(e);  // it was there as Host.start looked
    }
    super.onCreate(state);
    BY_TOKEN.put(token, this);
    Window w = getWindow();
    w.setDecorFitsSystemWindows(false);
    w.addFlags(WindowManager.LayoutParams.FLAG_DRAWS_SYSTEM_BAR_BACKGROUNDS);
    w.setStatusBarColor(0);
    w.setNavigationBarColor(0);
    w.setNavigationBarContrastEnforced(false);
    w.setBackgroundDrawable(new ColorDrawable(0));  // what is below shows until there is a picture, and around a dialog
    w.getAttributes().layoutInDisplayCutoutMode = WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_ALWAYS;
    setContentView(screen = new Screen(this));
    tell(AwayActivities.START, d -> d.writeTypedObject(getIntent(), 0));
  }

  /** Whether the other process has drawn it: until then what is below stays in view, as on a device. */
  boolean drawn() {
    return picture.shown != null;
  }

  /** Whether the other process has drawn it, be it only in the picture of one above it. */
  boolean ready() {
    return drawn() || inOther;
  }

  /** The flags of a frame: whether what is below it shows, and whether a window of it dims that. */
  static final int SEE_THROUGH = 1, DIMS = 2;

  /**
   * The window of this process's, of ROOTS, to dim what is below, or null: the top-most of all processes' that ask for
   * it. A picture has its own dim in it, so its process hears whether that is wanted.
   */
  static View dimmer(List<View> roots) {
    View dimmer = null;
    boolean above = false;
    for (int i = roots.size() - 1; i >= 0; i--) {
      View root = roots.get(i);
      if (!HwRenderer.drawn(root)) continue;
      if (TestActivities.activityOf(root) instanceof AwayActivity a && a.getWindow().peekDecorView() == root) {
        if (!a.drawn() || a.inAnother) continue;
        boolean is = above && a.dims;
        if (is != a.dimmedAbove) {
          a.dimmedAbove = is;
          a.tell(AwayActivities.DIM, d -> d.writeIntArray(new int[] {is ? 1 : 0}));
        }
        above |= a.dims;
      } else if (!above && root.getLayoutParams() instanceof WindowManager.LayoutParams lp && (lp.flags & WindowManager.LayoutParams.FLAG_DIM_BEHIND) != 0) {
        dimmer = root;
        above = true;
      }
    }
    return dimmer;
  }

  static final int[] EVERYTHING = {Integer.MIN_VALUE, Integer.MIN_VALUE, Integer.MAX_VALUE, Integer.MAX_VALUE};

  private static final int[] NOTHING = {};

  private static int[] takes(View root) {
    // Not a dialog this process shows over it (a permission's), which has it as its context.
    if (!(TestActivities.activityOf(root) instanceof AwayActivity a) || a.getWindow().peekDecorView() != root) return EVERYTHING;
    return a.ready() ? a.takes : NOTHING;  // not shown yet: a device sends touches to what is
  }

  /** Whether ROOT is the window of a stand-in whose activity has only windows with FLAG_NOT_TOUCHABLE, or has no picture yet: a touch goes to what is below. */
  static boolean untouchable(View root) {
    return takes(root).length == 0;
  }

  /** Whether it is one whose activity's windows leave the touches beside them to what is below. */
  static boolean touchThrough(View root) {
    return takes(root).length != 0 && takes(root)[0] != Integer.MIN_VALUE;
  }

  /** Whether ROOT is the window of a stand-in. */
  static boolean shows(View root) {
    return root != null && TestActivities.activityOf(root) instanceof AwayActivity a && a.getWindow().peekDecorView() == root;
  }

  /** Whether a touch at X, Y is for ROOT, if that is a stand-in's window. */
  static boolean takes(View root, float x, float y) {
    int[] t = takes(root);
    for (int i = 0; i < t.length; i += 4) if (x >= t[i] && y >= t[i + 1] && x < t[i + 2] && y < t[i + 3]) return true;
    return false;
  }

  private void tell(int what, AppProcesses.Writes more) {
    if (!over) AppProcesses.tellAway(process, what, token, more);
  }

  /** Down at once, before what comes in its place is started; up only as the stack is arranged ({@link #arranged}). */
  private void down(int state) {
    if (state >= told) return;
    told = state;
    TOLD.remove(process);
    int number = state == 1 ? pause : 0;
    if (isFinishing()) tell(AwayActivities.FINISH, d -> {});  // first: its onPause and onStop may ask whether it is
    tell(AwayActivities.STATE, d -> {
      d.writeInt(state);
      d.writeInt(number);
    });
  }

  /** Whether only stand-ins are in view: this process's own activities are then behind another process's, as after Home. */
  static volatile boolean alone;
  /** The state (Host.processState) of each process that has an activity on the stack; the others run for a service. */
  static volatile Map<String, Integer> states = Map.of();

  /** Host has arranged the stack: each process hears of its activities' order, bottom first, and their states. */
  static void arranged(List<Activity> bottomFirst) {
    Map<String, List<Integer>> now = new HashMap<>();
    Map<String, AwayActivity> last = new HashMap<>();
    boolean own = false;
    for (Activity each : bottomFirst) {
      own |= !(each instanceof AwayActivity) && Host.state(each) != 0;
      if (!(each instanceof AwayActivity a) || a.over) continue;
      a.told = Host.state(a);
      now.computeIfAbsent(a.process, p -> new ArrayList<>()).addAll(List.of(a.token, a.told));
      last.put(a.process, a);
    }
    alone = !own && now.values().stream().anyMatch(order -> order.get(order.size() - 1) != 0);
    Map<String, Integer> in = new HashMap<>();
    now.forEach((process, order) -> {
      boolean view = false;
      for (int i = 1; i < order.size(); i += 2) view |= order.get(i) != 0;
      in.put(process, view ? ActivityManager.PROCESS_STATE_TOP : ActivityManager.PROCESS_STATE_CACHED_ACTIVITY);
    });
    states = in;
    AppProcesses.processStateChanged();
    Set<String> pictured = new HashSet<>();
    for (int i = bottomFirst.size() - 1; i >= 0; i--) {
      if (!(bottomFirst.get(i) instanceof AwayActivity a) || a.over || a.told == 0) continue;
      boolean inAnother = pictured.contains(a.process);
      if (inAnother != a.inAnother) a.screen.invalidate();
      a.inAnother = inAnother;
      if (a.drawn()) pictured.add(a.process);
    }
    now.forEach((process, order) -> {
      if (order.equals(TOLD.put(process, order))) return;
      last.get(process).tell(AwayActivities.ARRANGE, d -> d.writeIntArray(order.stream().mapToInt(i -> i).toArray()));
    });
  }

  /** Counted down once the other process has paused it: for the pause with the number {@link #pause}, not a late answer to an earlier one. */
  private volatile CountDownLatch pausing;
  private volatile int pause;

  /** What is started next must find it paused, as on a device: it may let go of a camera or save what the next one reads. */
  @Override
  protected void onPause() {
    super.onPause();
    IBinder to = node;
    boolean waits = told > 1 && !over && to != null && to.isBinderAlive();
    if (waits) {
      pausing = null;
      pause++;
      pausing = new CountDownLatch(1);
    }
    down(1);
    if (!waits) return;
    try {
      if (!pausing.await(PAUSE_MS, TimeUnit.MILLISECONDS)) System.err.println("[apksim] " + className + " has not paused in " + PAUSE_MS + " ms");
    } catch (InterruptedException e) {
      Thread.currentThread().interrupt();
    }
    pausing = null;
  }

  /** Whether its window has the focus, as the other process was last told. */
  private boolean focused = true;

  /** A window of this process can take the focus from it and leave it resumed: a chooser of apksim's, an overlay of the app's. */
  @Override
  public void onWindowFocusChanged(boolean has) {
    super.onWindowFocusChanged(has);
    if (has == focused) return;
    focused = has;
    tell(AwayActivities.FOCUS, d -> d.writeIntArray(new int[] {has ? 1 : 0}));
  }

  /** The other process has done the pause NUMBER. On a binder thread. */
  static void paused(int token, int number) {
    AwayActivity a = BY_TOKEN.get(token);
    CountDownLatch p = a == null ? null : a.pausing;
    if (p != null && number == a.pause) p.countDown();
  }

  @Override
  protected void onStop() {
    super.onStop();
    down(0);
  }

  @Override
  protected void onDestroy() {
    super.onDestroy();
    BY_TOKEN.remove(token);
    // One that was only in this one's picture keeps that until it has its own.
    BY_TOKEN.values().stream().filter(a -> a.inOther && !a.drawn() && a.process.equals(process)).max(Comparator.comparingInt(a -> a.token)).ifPresent(a -> {
      Picture none = a.picture;
      a.picture = picture;
      picture = none;
      a.screen.invalidate();
    });
    picture.close();
    tell(AwayActivities.FINISH, d -> {});
  }

  @Override
  protected void onUserLeaveHint() {
    tell(AwayActivities.LEAVE, d -> {});
  }

  @Override
  protected void onNewIntent(Intent intent) {
    boolean back = !Host.isStopped(this);  // else the app is hidden, and it gets the intent there
    tell(AwayActivities.NEW_INTENT, d -> {
      d.writeInt(back ? 1 : 0);
      d.writeTypedObject(intent, 0);
    });
  }

  /** What an activity it started for the other one answers: REQUEST is the number that one's own request has there. */
  @Override
  protected void onActivityResult(int request, int code, Intent data) {
    boolean back = !Host.isStopped(this);  // else it stays behind the one in front, and gets the result there
    tell(AwayActivities.RESULT, d -> {
      d.writeInt(back ? 1 : 0);
      d.writeInt(request);
      d.writeInt(code);
      d.writeTypedObject(data, 0);
    });
  }

  String process() {
    return process;
  }

  void answerPermissions(int number, int[] results) {
    tell(AwayActivities.ANSWER_PERMISSIONS, d -> {
      d.writeInt(number);
      d.writeIntArray(results);
    });
  }

  /** A control command for the process it runs in, whose answer comes back with NUMBER ({@link AwayCommands}). */
  void command(int number, String[] command) {
    tell(AwayActivities.COMMAND, d -> {
      d.writeInt(number);
      d.writeStringArray(command);
    });
  }

  @Override
  public void onBackPressed() {
    input(SimWindow.BACK, 0, 0, 0);
  }

  boolean sameProcess(Activity other) {
    return other instanceof AwayActivity a && a.process.equals(process);
  }

  /** A touch went down at X, Y on what is below: for its windows with FLAG_WATCH_OUTSIDE_TOUCH. */
  void outside(float x, float y) {
    input(Host.OUTSIDE, x, y, token);
  }

  void input(int type, float x, float y, float value) {
    tell(AwayActivities.INPUT, d -> {
      d.writeInt(type);
      d.writeFloat(x);
      d.writeFloat(y);
      d.writeFloat(value);
    });
  }

  /** From the other process: the activity asks for another one, REQUEST its number there, 0 without one. Main thread. */
  void starts(Intent intent, int request) {
    if (request == 0) startActivity(intent);
    else startActivityForResult(intent, request);
  }

  /** From the other process: the activity has finished. Main thread. */
  void finished(int code, Intent data) {
    over = true;
    if (isFinishing()) return;  // the default process ended it, not itself
    setResult(code, data);
    finish();
  }

  /** The process of NODE has ended, and its activities with it. Any thread. */
  static void ended(IBinder node) {
    for (AwayActivity a : BY_TOKEN.values()) if (a.node == node) a.ended();
  }

  void ended() {
    int status = AppProcesses.status(process);
    new Handler(Looper.getMainLooper()).post(() -> {
      if (over) return;
      lost = status;
      finished(RESULT_CANCELED, null);
    });
  }

  boolean over() {
    return over;
  }

  /** It is over and its process has ended, or never started: nothing answers for it any more. */
  boolean processGone() {
    IBinder in = node;
    return over && (in == null || !in.isBinderAlive());
  }

  /**
   * The status to end with when A was the last activity: its process's own, as when all is in one process, if that took
   * it or has ended since (its onStop and onDestroy come once it has finished here); else 0.
   */
  static int status(Activity a) {
    if (!(a instanceof AwayActivity away)) return 0;
    if (away.lost == 0 && away.node != null) away.lost = AppProcesses.status(away.process, away.node);
    return away.lost;
  }

  /** What {@link #status} is about, for the exit line. */
  static String lost(Activity a) {
    AwayActivity away = (AwayActivity) a;
    return "process " + away.process + (away.node == null ? " did not start" : " ended with " + away.lost)
        + (away.lost == 10 ? " (it crashed, see above)" : "") + ", and the last activity, " + className(a) + ", with it";
  }

  // ---------------------------------------------------------------- its picture

  /** The last picture the other process drew. Main thread. */
  private static final class Picture {
    private String path;
    private ByteBuffer file;
    Bitmap shown;
    private Bitmap spare;
    /** {@link HwRenderer#syncs} as a display list got {@link #shown}, -1 while none has it. */
    private long recorded = -1;
    private boolean closed;

    ByteBuffer at(String path, int index, int size) throws IOException {
      if (!path.equals(this.path)) {
        unmap();
        try (FileChannel c = FileChannel.open(Path.of(path), StandardOpenOption.READ)) {
          file = c.map(FileChannel.MapMode.READ_ONLY, 0, c.size());
        }
        this.path = path;
      }
      return file.slice(index * size, size);
    }

    private void unmap() {
      DirectBuffers.free(file);
      file = null;
      path = null;
    }

    Bitmap toDraw() {
      recorded = HwRenderer.syncs;
      return shown;
    }

    /**
     * Into the bitmap that no frame is drawn from: the one shown, if nothing has recorded it yet, else the other. A frame
     * may still be rasterized from that one, until HWUI has taken the next.
     */
    void show(ByteBuffer pixels, int w, int h) {
      if (recorded >= 0) {
        if (recorded == HwRenderer.syncs) Host.finishRaster();
        Bitmap last = shown;
        shown = spare;
        spare = last;
        recorded = -1;
      }
      Bitmap b = shown;
      if (b != null && (b.getWidth() != w || b.getHeight() != h)) {
        b.recycle();
        b = null;
      }
      if (b == null) b = Bitmap.createBitmap(w, h, Bitmap.Config.ARGB_8888);
      b.copyPixelsFromBuffer(pixels);
      shown = b;
    }

    /** Frees all at once, as nothing else would soon (11 MB for a phone's). A frame that is still being drawn has its own hold on the pixels. */
    void close() {
      closed = true;
      if (shown != null) shown.recycle();
      if (spare != null) spare.recycle();
      shown = spare = null;
      unmap();
    }
  }

  /** The other process has drawn a frame. On a binder thread, which returns once the buffer in PATH is free again. */
  static void frame(int token, String path, int index, int w, int h, int[] takes, int[] below, int flags) {
    AwayActivity to = BY_TOKEN.get(token);
    if (to == null) return;
    CountDownLatch done = new CountDownLatch(1);
    new Handler(Looper.getMainLooper()).post(() -> {
      Picture picture = to.picture;
      boolean first = picture.shown == null;
      try {
        if (picture.closed) return;
        picture.show(picture.at(path, index, 4 * w * h), w, h);
      } catch (IOException e) {  // one of a size before the present one, whose file has gone
        return;
      } finally {
        done.countDown();
      }
      to.takes = takes;
      to.dims = (flags & DIMS) != 0;
      boolean seeThrough = (flags & SEE_THROUGH) != 0, changed = first || to.seeThrough != seeThrough;
      to.seeThrough = seeThrough;
      for (int i = 0; i < below.length; i += 3 + below[i + 2]) {
        AwayActivity a = BY_TOKEN.get(below[i]);
        if (a == null) continue;
        a.takes = Arrays.copyOfRange(below, i + 3, i + 3 + below[i + 2]);
        changed |= !a.ready() || a.seeThrough != (below[i + 1] == 1);
        a.inOther = true;
        a.seeThrough = below[i + 1] == 1;
      }
      to.screen.invalidate();
      if (first) Host.displayListLost(to.getWindow().getDecorView());  // recorded without it, maybe, for a frame that has been waiting for it
      if (changed) Host.awayDrawn();
    });
    try {
      done.await();  // however long: the other process draws into the buffer once this returns
    } catch (InterruptedException e) {
      Thread.currentThread().interrupt();
    }
  }

  private static final class Screen extends View {
    private final AwayActivity of;

    Screen(AwayActivity of) {
      super(of);
      this.of = of;
    }

    @Override
    protected void onDraw(Canvas c) {
      if (of.drawn() && !of.inAnother) c.drawBitmap(of.picture.toDraw(), 0, 0, null);
    }

    /** As the window's own events, for the other process to make the app's from. */
    @Override
    public boolean onTouchEvent(MotionEvent e) {
      int action = e.getActionMasked();
      if (action == MotionEvent.ACTION_MOVE) {
        int last = e.getPointerCount() - 1;
        for (int i = 0; i < last; i++) touch(SimWindow.POINTER_MOVE, e, i);
        touch(SimWindow.MOVE, e, last);
      } else if (action == MotionEvent.ACTION_DOWN) {
        touch(SimWindow.DOWN, e, 0);
      } else if (action == MotionEvent.ACTION_UP) {
        of.input(SimWindow.UP, e.getRawX(0), e.getRawY(0), e.getPointerId(0) + 1);
      } else if (action == MotionEvent.ACTION_CANCEL) {
        touch(SimWindow.CANCEL, e, 0);
      } else if (action == MotionEvent.ACTION_POINTER_DOWN || action == MotionEvent.ACTION_POINTER_UP) {
        int index = e.getActionIndex();
        for (int i = 0; i < e.getPointerCount(); i++) if (i != index) touch(SimWindow.POINTER_MOVE, e, i);  // where the others are by now
        touch(action == MotionEvent.ACTION_POINTER_DOWN ? SimWindow.POINTER_DOWN : SimWindow.POINTER_UP, e, index);
      } else {
        return false;
      }
      return true;
    }

    private void touch(int type, MotionEvent e, int index) {
      of.input(type, e.getRawX(index), e.getRawY(index), e.getPointerId(index));
    }
  }
}

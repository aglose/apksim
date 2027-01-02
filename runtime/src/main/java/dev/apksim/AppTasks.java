package dev.apksim;

import android.app.Activity;
import android.app.ActivityManager;
import android.app.IAppTask;
import android.app.IApplicationThread;
import android.content.ComponentName;
import android.content.Context;
import android.content.Intent;
import android.content.pm.ActivityInfo;
import android.content.pm.PackageManager;
import android.graphics.Rect;
import android.os.Binder;
import android.os.Bundle;
import android.os.Handler;
import android.os.IBinder;
import android.os.IRemoteCallback;
import android.os.Looper;
import java.lang.ref.WeakReference;
import java.util.ArrayList;
import java.util.Collections;
import java.util.List;
import java.util.Map;
import java.util.Objects;
import java.util.Set;
import java.util.WeakHashMap;
import java.util.function.Supplier;
import org.robolectric.RuntimeEnvironment;
import org.robolectric.android.controller.ActivityController;
import org.robolectric.annotation.Implementation;
import org.robolectric.annotation.Implements;
import org.robolectric.annotation.RealObject;
import org.robolectric.shadow.api.Shadow;
import org.robolectric.shadows.ShadowAppTask;
import org.robolectric.util.ReflectionHelpers;

/**
 * The app's one task, as ActivityManager.getAppTasks() gives it ({@link ShadowSimActivityManager}): its id is the one
 * Activity.getTaskId() and `dumpsys activity` say, its info comes from the activities alive now (Host's stack in a
 * running instance, those with a window in a test run, and one whose onCreate is running, where an app calls
 * setExcludeFromRecents), and its calls act on them. There is no Recents screen: once the last activity has finished there is no task,
 * where a device keeps an entry until it is removed.
 *
 * <p>Ids: a task that starts once the one before it is gone (finished, or removed with finishAndRemoveTask) is a new
 * task with a new id, as on a device, where ids are never given twice: the first is 1, each after it one more. An
 * activity keeps the id of the task it started in (a recreated one its predecessor's: the same ActivityController),
 * also while it finishes; an activity started while another is alive joins that task, whatever its flags. Whether one
 * is alive is what was so when the app asked for the start ({@link #requested}): apksim makes the activity later, and in
 * a hand-off (startActivity(next), then finish()) the one that asked is finishing by then.
 */
final class AppTasks {
  private AppTasks() {}

  /** The first task's id. */
  private static final int FIRST = 1;

  /** The id of the task now (Dumpsys prints it), and whether an activity has had it yet. Guarded by AppTasks.class. */
  private static int current = FIRST;
  private static boolean started;

  /** The task each activity record started in, by its controller (which a recreated activity takes over). Guarded by AppTasks.class. */
  private static final Map<Object, Integer> BY_RECORD = new WeakHashMap<>();

  /**
   * Activities whose task was removed (finishAndRemoveTask, either kind): out of it at the call, before they finish on
   * the main thread, and what one of them starts afterwards does not join it.
   */
  private static final Set<Activity> REMOVED = Collections.synchronizedSet(Collections.newSetFromMap(new WeakHashMap<>()));

  /**
   * The task a start the app asked for goes to, by its Intent (compared by identity: Intent has no equals); one that
   * is not here starts a new task unless another activity is alive. Guarded by AppTasks.class.
   */
  private static final Map<Intent, Integer> REQUESTED = new WeakHashMap<>();

  /** The task the activity being made was asked to start in ({@link #start}), or null. Main thread. */
  private static Integer starting;

  /**
   * The task a device would have an activity in, where apksim has one for all ({@link #current}): what ends several
   * activities keeps to it. An activity's is settled as it starts ({@link #settle}), for good.
   */
  private static final class Border {
    /** The class of the first one in it, which may be gone, and its affinity, or null. */
    final String root, affinity;
    /** A document's, a singleInstance activity's or the widgets' home screen's: no other start looks for it. */
    final boolean closed;

    Border(String root, String affinity, boolean closed) {
      this.root = root;
      this.affinity = affinity;
      this.closed = closed;
    }
  }

  /** By activity record, as {@link #BY_RECORD}. Guarded by AppTasks.class. */
  private static final Map<Object, Border> BORDERS = new WeakHashMap<>();

  /** Who asked for a start, as it was then: it may be gone by the time the activity is made. */
  private static final class Asker {
    /** The task it was in, or null for none that is an activity. */
    Border border;
    /** Whether it is a singleInstance one. */
    boolean alone;
    /** Whether it is the home screen with the widgets. */
    boolean home;
    /** No activity asked (the application, a service, a PendingIntent): a device starts it with NEW_TASK then. */
    boolean outside;
    /** Whether the activity answers somebody: the one that asked, or the one that that answers (FORWARD_RESULT). */
    boolean forResult;
    /** With startActivities, the start before it, whose activity ({@link #made}) is the one that asks for this one. */
    Asker after;
    /** What the start made: as {@link #border} and {@link #alone}. */
    Border made;
    boolean madeAlone;
  }

  /** The records of activities that answer somebody. Guarded by AppTasks.class. */
  private static final Map<Object, Boolean> ANSWERS = new WeakHashMap<>();

  /**
   * The start that navigateUpTo makes for the parent, with the flags it was given. The parent takes the intent when its launchMode is
   * not standard or a flag says so, and it is on top or what is over it goes. Else an activity is made, over what is left, and the
   * parent ends. Measured on an API 37 emulator (the results fixture's Client$Ways).
   */
  static final class Up {
    /** The parent's record. Weak, as {@link #UPS} has this for as long as the intent is there, which the new parent keeps. */
    private final WeakReference<ActivityController<?>> record;
    private final Border border;
    final Throwable by;
    /** Whether all over the one that the intent is for goes, or stays and is under it then (REORDER_TO_FRONT), and whether one that is there takes the intent. */
    final boolean clears, stays, takes;
    /** Whether the parent hears of a cancelled result for the request 0: for a device it is who asked for the start, with that number. */
    final boolean answered;

    Up(Activity parent, ActivityInfo info, int flags, Throwable by) {
      record = new WeakReference<>(TestActivities.controller(parent));
      border = border(parent);
      this.by = by;
      int mode = info == null ? ActivityInfo.LAUNCH_MULTIPLE : info.launchMode;
      boolean newTask = (flags & Intent.FLAG_ACTIVITY_NEW_TASK) != 0, several = (flags & Intent.FLAG_ACTIVITY_MULTIPLE_TASK) != 0;
      boolean document = info != null && apart(new Intent().setFlags(flags), info) && !several;  // the parent is the document that it looks for
      boolean elsewhere = newTask && several && mode <= ActivityInfo.LAUNCH_SINGLE_TOP;
      clears = !elsewhere && (document || mode > ActivityInfo.LAUNCH_SINGLE_TOP || (flags & Intent.FLAG_ACTIVITY_CLEAR_TOP) != 0);
      stays = !elsewhere && !clears && (flags & Intent.FLAG_ACTIVITY_REORDER_TO_FRONT) != 0;
      takes = stays || !elsewhere && (document || mode != ActivityInfo.LAUNCH_MULTIPLE || (flags & Intent.FLAG_ACTIVITY_SINGLE_TOP) != 0);
      answered = !stays && (newTask || mode == ActivityInfo.LAUNCH_SINGLE_INSTANCE_PER_TASK || !clears);
    }

    /** The parent, also if it has been made again since; null once nobody has it. */
    Activity parent() {
      ActivityController<?> c = record.get();
      return c == null ? null : (Activity) c.get();
    }

    /** Whether a device has {@code a} in the parent's task: what is in another one is passed by. */
    boolean with(Activity a) {
      return border(a) == border;
    }
  }

  /** By the start's Intent, as {@link #REQUESTED}. Guarded by AppTasks.class. */
  private static final Map<Intent, Up> UPS = new WeakHashMap<>();

  /** Set while navigateUpTo asks for its start. Main thread. */
  private static Up goingUp;

  /** What navigateUpTo started {@code intent} for, or null. */
  static synchronized Up up(Intent intent) {
    return UPS.get(intent);
  }

  /** The starts of a startActivities under way on this thread: the last one so far. */
  private static final ThreadLocal<Asker[]> SEVERAL = new ThreadLocal<>();

  /** Set on a thread that sends a PendingIntent, with who asks for it: {@link #sent}. */
  private static final ThreadLocal<Activity[]> SENT = new ThreadLocal<>();

  /** Whether the start under way on this thread is a PendingIntent's that no activity asks for. */
  static boolean sentByNone() {
    Activity[] sent = SENT.get();
    return sent != null && sent[0] == null;
  }

  /** By the start's Intent, as {@link #REQUESTED}. Guarded by AppTasks.class. */
  private static final Map<Intent, Asker> ASKERS = new WeakHashMap<>();

  /** Of the activity being made, as {@link #starting}. Main thread. */
  private static Asker asker;

  /** Explicit task id for desktop multi-task launches ({@link #startInTask}), or null. Main thread. */
  private static Integer startingTaskId;

  /**
   * The intent the task was started with and its activity's class (an alias's target), as Task.intent and realActivity.
   * They stay for the task's life: when that activity has finished, when another intent was delivered to it, and when a
   * clear-task start replaced it (a sign-in screen's start of the home screen). ActivityStarter calls Task.setIntent in
   * the last two cases, but that keeps the intent a task has (AOSP 13 and 16), unless its activity has
   * relinquishTaskIdentity, which is not simulated. Guarded by AppTasks.class.
   */
  private static Intent base;
  private static String baseClass;

  /** Set while activities are rebuilt in the task they had (the process-death command): no new task for them. Main thread. */
  private static boolean rebuilding;

  /** The current task's id (the focused task's id in desktop mode). */
  static int id() {
    DesktopTasks desktop = Host.desktop();
    if (desktop != null && !TestActivities.testRun()) {
      DesktopTasks.TaskSlot focused = desktop.focusedSlot();
      if (focused != null) return focused.taskId;
    }
    synchronized (AppTasks.class) {
      return current;
    }
  }

  /** Allocates the next monotonic task id (used by desktop guest and dynamic tasks). */
  static synchronized int nextTaskId() {
    started = true;
    return ++current;
  }

  /** Assigns {@code record} to {@code taskId}, overwriting any pre-desktop assignment. */
  static synchronized void assignTask(Object record, int taskId) {
    if (record == null) return;
    BY_RECORD.put(record, taskId);
    if (taskId > current) current = taskId;
    started = true;
  }

  /** Makes an activity directly in {@code taskId} (desktop multi-task routing). Main thread. */
  static <T> T startInTask(int taskId, Supplier<T> make) {
    Integer prev = startingTaskId;
    startingTaskId = taskId;
    try {
      return make.get();
    } finally {
      startingTaskId = prev;
    }
  }

  /** The id of the task {@code a} is in (a child activity's is its parent's). */
  static int of(Activity a) {
    while (a.getParent() != null) a = a.getParent();
    Object record = TestActivities.controller(a);
    synchronized (AppTasks.class) {
      Integer id = record == null ? null : BY_RECORD.get(record);
      return id == null ? current : id;
    }
  }

  /**
   * From ShadowSimActivity.attachController, before onCreate: an activity record joins the task, or starts a new one
   * when none is left and it was not asked for from the current one. Main thread.
   */
  static void attached(Activity a, Object record) {
    if (record == null) return;
    settle(a, record);
    Integer explicit = startingTaskId;
    if (explicit != null) {
      synchronized (AppTasks.class) {
        if (BY_RECORD.containsKey(record)) return;  // recreated: the same record, the same task
        BY_RECORD.put(record, explicit);
        if (explicit > current) current = explicit;
        started = true;
      }
      return;
    }
    boolean alive = rebuilding;
    if (!alive) {
      for (Activity o : activities()) alive |= o != a;
    }
    synchronized (AppTasks.class) {
      if (BY_RECORD.containsKey(record)) return;  // recreated: the same record, the same task
      alive |= starting != null && starting == current;
      if (started && !alive) current++;
      if (!started || !alive || baseClass == null) {
        // The field, as an app's getIntent may be an override that needs its onCreate, which has not run.
        Intent own = ReflectionHelpers.getField(a, "mIntent");
        // The widgets' home screen and the settings it opens are of the launcher's task: the next one is the first of the app's.
        boolean launchers = a.getClass().getName().equals(WidgetScreen.HOME)
            || own != null && android.appwidget.AppWidgetManager.ACTION_APPWIDGET_CONFIGURE.equals(own.getAction());
        base = own == null || launchers ? null : new Intent(own);
        baseClass = launchers ? null : AwayActivity.className(a);
      }
      started = true;
      BY_RECORD.put(record, current);
    }
  }

  /**
   * The app asked for a start (Instrumentation.execStartActivity) from {@code who}. The task it goes to is settled now, as
   * the system settles it in the call (AOSP 16, ActivityStarter): the one that has an activity that is not finishing;
   * else, without NEW_TASK, the caller's own, although it is finishing (computeTargetTask), unless that was removed; else
   * a new one (findTask passes over a task whose activities are all finishing). Any thread.
   */
  static void requested(Intent intent, Context who, int requestCode) {
    Host.recordDesktopCaller(intent, who);
    Integer task = null;
    Asker by = new Asker();
    Activity[] sent = SENT.get();
    Activity a = sent != null ? sent[0] : who instanceof Activity x ? x : null;
    while (a != null && a.getParent() != null) a = a.getParent();
    by.outside = a == null;
    if (a != null) {
      by.border = border(a);
      by.alone = alone(a);
      by.home = home(a);
      by.forResult = requestCode >= 0 || (intent.getFlags() & Intent.FLAG_ACTIVITY_FORWARD_RESULT) != 0 && answers(a);
    }
    Asker[] last = SEVERAL.get();
    if (last != null) {
      by.after = last[0];
      last[0] = by;
    }
    if (!activities().isEmpty()) {
      task = id();
    } else if (a != null && (intent.getFlags() & Intent.FLAG_ACTIVITY_NEW_TASK) == 0) {
      if (!a.isDestroyed() && !REMOVED.contains(a)) task = of(a);
    }
    synchronized (AppTasks.class) {
      if (task == null) REQUESTED.remove(intent); else REQUESTED.put(intent, task);
      ASKERS.put(intent, by);
      if (goingUp != null && Looper.getMainLooper().isCurrentThread()) UPS.put(intent, goingUp);
    }
  }

  /** COPY is started in the place of INTENT, as {@link #requested} has it. */
  static void copied(Intent intent, Intent copy) {
    synchronized (AppTasks.class) {
      if (REQUESTED.containsKey(intent)) REQUESTED.put(copy, REQUESTED.get(intent));
      if (ASKERS.containsKey(intent)) ASKERS.put(copy, ASKERS.get(intent));
      if (UPS.containsKey(intent)) UPS.put(copy, UPS.get(intent));
    }
  }

  /** What makes starts. */
  interface Starts<E extends Exception> {
    void run() throws E;
  }

  /** Runs STARTS, the starts of one startActivities: each but the first is asked for by the one before it. */
  static <E extends Exception> void several(Starts<E> starts) throws E {
    Asker[] before = SEVERAL.get();
    SEVERAL.set(new Asker[1]);
    try {
      starts.run();
    } finally {
      SEVERAL.set(before);
    }
  }

  /**
   * The same for those of a PendingIntent. {@code by} asks for the first: the activity that starts its IntentSender, or null
   * for no activity, whichever context it was made with.
   */
  static <E extends Exception> void sent(Activity by, Starts<E> starts) throws E {
    Activity[] before = SENT.get();
    SENT.set(new Activity[] {by});
    try {
      several(starts);
    } finally {
      SENT.set(before);
    }
  }

  /** MADE takes the place of WAS, whose process has ended, in its task. Main thread. */
  static void remade(Activity was, Activity made) {
    Object old = TestActivities.controller(was), record = TestActivities.controller(made);
    if (old == null || record == null) return;
    synchronized (AppTasks.class) {
      if (BORDERS.containsKey(old)) BORDERS.put(record, BORDERS.get(old));
      if (ANSWERS.containsKey(old)) ANSWERS.put(record, true);
    }
  }

  /** {@code a}, or the one in its place since it was made again: what calls an activity may have kept the old one. */
  static Activity now(Activity a) {
    ActivityController<?> record = TestActivities.controller(a);
    return record == null || record.get() == null ? a : record.get();
  }

  private static boolean alone(Activity a) {
    ActivityInfo info = info(a);
    return info != null && info.launchMode == ActivityInfo.LAUNCH_SINGLE_INSTANCE;
  }

  /** Whether it is the home screen with the widgets. */
  private static boolean home(Activity a) {
    return WidgetScreen.HOME.equals(a.getClass().getName());
  }

  private static boolean answers(Activity a) {
    Object record = TestActivities.controller(a);
    synchronized (AppTasks.class) {
      return record != null && ANSWERS.containsKey(record);
    }
  }

  private static Border border(Activity a) {
    Object record = TestActivities.controller(a);
    synchronized (AppTasks.class) {
      return record == null ? null : BORDERS.get(record);
    }
  }

  /**
   * Which {@link Border} {@code a} starts in, as AOSP's ActivityStarter has it: that of the one that asked for it, also when that
   * one has finished, or else of the one on top. One started with NEW_TASK, by no activity, by a singleInstance one, or a singleTask one not for a
   * result, is in the task whose root has its class, or else its affinity, or else in a new one (a singleInstancePerTask one is always
   * its root); a task with a singleInstance one on top is passed over. MULTIPLE_TASK makes a new one at once. A document and a
   * singleInstance one have their own. A document that a start would find again is not looked for: each is made anew here. Main thread.
   */
  private static void settle(Activity a, Object record) {
    synchronized (AppTasks.class) {
      if (BORDERS.containsKey(record)) return;  // recreated
    }
    // The start's: the app may have replaced what getIntent() says by the time that it matters.
    Intent start = ReflectionHelpers.getField(a, "mIntent");
    String name = AwayActivity.className(a);
    ActivityInfo info = info(a);
    int mode = info == null ? ActivityInfo.LAUNCH_MULTIPLE : info.launchMode, flags = start == null ? 0 : start.getFlags();
    boolean newTask = (flags & Intent.FLAG_ACTIVITY_NEW_TASK) != 0 || asker != null && asker.outside && asker.after == null;
    boolean result = asker != null && asker.forResult && !newTask;  // one that waits for a result has the activity in its own task
    boolean own = !result && info != null && start != null && apart(start, info);
    boolean closed = home(a) || !result && mode == ActivityInfo.LAUNCH_SINGLE_INSTANCE || own && document(start, info);
    Map<Border, Activity> tops = new java.util.LinkedHashMap<>();  // the one on top last
    for (Activity o : activities()) {
      Border b = o == a ? null : border(o);
      if (b == null) continue;
      tops.remove(b);
      tops.put(b, o);
    }
    List<Border> open = new ArrayList<>(tops.keySet());
    java.util.Collections.reverse(open);
    Asker before = asker == null ? null : asker.after;
    Border from = before != null ? before.made : asker == null ? null : asker.border;
    boolean alone = before != null ? before.madeAlone : asker != null && asker.alone, atHome = asker != null && asker.home && before == null;
    if (from == null && !open.isEmpty()) {
      from = open.get(0);
      atHome = from.root.equals(WidgetScreen.HOME);
    }
    boolean looks = newTask || mode > ActivityInfo.LAUNCH_SINGLE_TOP || alone || atHome;
    Border in = closed || own ? null : result || !looks ? from : null;
    String affinity = affinity(a, info);
    if (in == null && !closed && !own) {
      for (Border b : open) {
        if (b.closed) continue;
        boolean root = b.root.equals(name);
        if (!root && (in != null || affinity == null || !affinity.equals(b.affinity) || mode == ActivityInfo.LAUNCH_SINGLE_INSTANCE_PER_TASK)) continue;
        if (alone(tops.get(b))) continue;
        in = b;
        if (root) break;
      }
    }
    if (in == null) in = new Border(name, affinity, closed);
    synchronized (AppTasks.class) {
      BORDERS.put(record, in);
      if (result) ANSWERS.put(record, true);
    }
    if (asker != null) {
      asker.made = in;
      asker.madeAlone = mode == ActivityInfo.LAUNCH_SINGLE_INSTANCE;
    }
  }

  /**
   * Whether a start of a standard or singleTop activity ({@code info}) only brings the task to the front, as the
   * launcher's intent does for a running app: NEW_TASK, and the intent the task was started with. No activity is made,
   * and none gets the intent, whose extras are lost (AOSP 16: ActivityStarter.complyActivityFlags and
   * Task.isSameIntentFilter, which compares neither extras nor flags). A different intent for the same activity makes a
   * new one on top; a singleTop one that is on top gets it, which the caller checks first.
   */
  static synchronized boolean bringsToFront(Intent intent, String className, ActivityInfo info) {
    if (info.launchMode > ActivityInfo.LAUNCH_SINGLE_TOP) return false;
    // documentLaunchMode intoExisting and always add NEW_DOCUMENT (and MULTIPLE_TASK) to every start (AOSP 16,
    // ActivityStarter.adjustLaunchFlagsToDocumentMode), so the launcher's makes a new activity or finds its document.
    if (info.documentLaunchMode == ActivityInfo.DOCUMENT_LAUNCH_INTO_EXISTING
        || info.documentLaunchMode == ActivityInfo.DOCUMENT_LAUNCH_ALWAYS) return false;
    int other = Intent.FLAG_ACTIVITY_MULTIPLE_TASK | Intent.FLAG_ACTIVITY_NEW_DOCUMENT | Intent.FLAG_ACTIVITY_CLEAR_TASK
        | Intent.FLAG_ACTIVITY_CLEAR_TOP | Intent.FLAG_ACTIVITY_REORDER_TO_FRONT;
    if ((intent.getFlags() & (Intent.FLAG_ACTIVITY_NEW_TASK | other)) != Intent.FLAG_ACTIVITY_NEW_TASK) return false;
    Integer task = REQUESTED.get(intent);
    if (task == null || task != current || base == null || !className.equals(baseClass)) return false;
    Intent same = new Intent(intent).setComponent(base.getComponent());
    if (same.getSelector() == null) same.setPackage(base.getPackage());
    return same.filterEquals(base);
  }

  /**
   * Whether a device has {@code a} in another task than the launcher's, in which a widget's settings are: started as NEW_TASK, or its
   * manifest says so. (One of the app's affinity: no other is the launcher's.)
   */
  static boolean ownTask(Activity a) {
    Intent started = a.getIntent();
    return ownTask(a, new Intent().setComponent(a.getComponentName()).setFlags(started == null ? 0 : started.getFlags()));
  }

  /** The same of what {@code start} is for. */
  static boolean ownTask(Context c, Intent start) {
    if ((start.getFlags() & Intent.FLAG_ACTIVITY_NEW_TASK) != 0) return true;
    ActivityInfo info = start.resolveActivityInfo(c.getPackageManager(), 0);
    return info != null && (info.launchMode > ActivityInfo.LAUNCH_SINGLE_TOP || apart(start, info));
  }

  /**
   * Whether INTENT, for an activity of INFO, always starts a task or a document of its own, or looks for that document. The
   * manifest goes first: documentLaunchMode "never" takes no notice of either flag, nor does a singleTask or singleInstance one.
   */
  static boolean apart(Intent intent, ActivityInfo info) {
    if (info.documentLaunchMode == ActivityInfo.DOCUMENT_LAUNCH_NEVER || info.launchMode == ActivityInfo.LAUNCH_SINGLE_TASK
        || info.launchMode == ActivityInfo.LAUNCH_SINGLE_INSTANCE) return false;
    int own = Intent.FLAG_ACTIVITY_NEW_TASK | Intent.FLAG_ACTIVITY_MULTIPLE_TASK;
    return (intent.getFlags() & own) == own || (intent.getFlags() & Intent.FLAG_ACTIVITY_NEW_DOCUMENT) != 0
        || info.documentLaunchMode == ActivityInfo.DOCUMENT_LAUNCH_INTO_EXISTING || info.documentLaunchMode == ActivityInfo.DOCUMENT_LAUNCH_ALWAYS;
  }

  /** Whether what {@link #apart} says of it is for a document: no other start goes to its task, as one does to a MULTIPLE_TASK one. */
  private static boolean document(Intent intent, ActivityInfo info) {
    return (intent.getFlags() & Intent.FLAG_ACTIVITY_NEW_DOCUMENT) != 0
        || info.documentLaunchMode == ActivityInfo.DOCUMENT_LAUNCH_INTO_EXISTING || info.documentLaunchMode == ActivityInfo.DOCUMENT_LAUNCH_ALWAYS;
  }

  /** Makes, with {@code make}, the activity that {@code intent} starts: it goes to the task settled when the app asked. Main thread. */
  static <T> T start(Intent intent, Supplier<T> make) {
    synchronized (AppTasks.class) {
      starting = REQUESTED.get(intent);
      asker = ASKERS.get(intent);
    }
    try {
      return make.get();
    } finally {
      starting = null;
      asker = null;
    }
  }

  /** The task of {@code a} was removed: a start asked for before that and not made yet does not bring its id back. */
  static void removed(List<Activity> a) {
    REMOVED.addAll(a);
    synchronized (AppTasks.class) {
      REQUESTED.clear();  // with an activity of the task left (finishAndRemoveTask of one above it), attached finds that one
    }
  }

  /** No task yet, as in a new process: a standby's warm-up had an activity of its own, and the launch it becomes is the first. */
  static synchronized void reset() {
    current = FIRST;
    started = false;
    base = null;
    baseClass = null;
    excluded = 0;
    BY_RECORD.clear();
    BORDERS.clear();
    REQUESTED.clear();
    ASKERS.clear();
    UPS.clear();
    ANSWERS.clear();
    REMOVED.clear();
  }

  /** Runs {@code r}, whose activities replace the task's own and stay in it (the process-death command). Main thread. */
  static void rebuild(Runnable r) {
    rebuilding = true;
    try {
      r.run();
    } finally {
      rebuilding = false;
    }
  }

  /** The task that setExcludeFromRecents(true) was called for, or 0: the flag shows in taskInfo's baseIntent. */
  private static volatile int excluded;

  /** What task ID, with ROOT at its bottom, was started with (Task.getBaseIntent), or about that: {@link #base} is not kept for each desktop task. */
  private static synchronized Intent startedWith(int id, Activity root) {
    return base != null && id == current && !DesktopIpc.active ? base : root.getIntent();
  }

  /** The task's activities that are not finishing, bottom first. Any thread. */
  static List<Activity> activities() {
    return activities(null);
  }

  /** The same, with {@code caller} also while it finishes, in its place. */
  private static List<Activity> activities(Activity caller) {
    boolean test = TestActivities.testRun();
    List<Activity> out = new ArrayList<>(test ? TestActivities.withWindows(caller) : Host.activities(caller));
    out.removeIf(a -> !listed(a, caller));
    for (Activity a : launched()) if ((inTask(a) || test && a == caller) && !out.contains(a)) out.add(a);  // (in a test run's onCreate it has no window)
    return out;
  }

  private static boolean listed(Activity a, Activity caller) {
    return a != null && (a == caller || inTask(a));
  }

  /** The activities that a device would have in {@code a}'s task ({@link Border}), bottom first, and {@code a} also while it finishes. */
  private static List<Activity> withTaskOf(Activity a) {
    DesktopTasks desktop = TestActivities.testRun() ? null : Host.desktop();
    int id = of(a);
    List<Activity> all = desktop == null ? activities(a) : slotActivities(desktop.slotByTaskId(id), a);
    boolean leaves = Glasses.leaves(a), glasses = leaves || Glasses.has(a);  // their activities are a task of their own, in Glasses' order
    if (glasses && !TestActivities.testRun()) all = Glasses.activities(a);
    all.removeIf(x -> of(x) != id || Glasses.has(x) != glasses && !(leaves && x == a));
    if (desktop == null) {  // whose slots are tasks
      Border own = border(a);
      all.removeIf(x -> border(x) != own);
    }
    return all.contains(a) ? all : new ArrayList<>(List.of(a));
  }

  /**
   * Activity.finishAffinity: {@code a} and those below it in its task, down to the first of another affinity, as the
   * system's ActivityRecord.finishIfSameAffinity. Any thread: they end on the main one.
   */
  static void finishAffinity(Activity a) {
    finishAffinity(a, new Throwable("Activity.finishAffinity()"));
  }

  private static void finishAffinity(Activity caller, Throwable by) {
    if (!Looper.getMainLooper().isCurrentThread()) {
      onMain(() -> finishAffinity(caller, by));
      return;
    }
    Activity a = TestActivities.ShadowSimActivity.ending(caller);
    if (AppProcesses.on && AppProcesses.other()) {
      AppProcesses.tellTask(ASK_AFFINITY, a);  // the default one has the task whole
      end(a, List.of(a), by);
      return;
    }
    List<Activity> all = withTaskOf(a), ending = new ArrayList<>();
    String affinity = affinity(a);
    for (int i = all.indexOf(a); i >= 0 && Objects.equals(affinity, affinity(all.get(i))); i--) ending.add(all.get(i));
    end(a, ending, by);
  }

  /** Activity.finishAndRemoveTask: {@code a}, and all over it when it is its task's root, which ends with it then. Any thread, as {@link #finishAffinity}. */
  static void finishAndRemoveTask(Activity a) {
    finishAndRemoveTask(a, new Throwable("Activity.finishAndRemoveTask()"));
  }

  private static void finishAndRemoveTask(Activity caller, Throwable by) {
    if (!Looper.getMainLooper().isCurrentThread()) {
      onMain(() -> finishAndRemoveTask(caller, by));
      return;
    }
    Activity a = TestActivities.ShadowSimActivity.ending(caller);
    List<Activity> ending = List.of(a);
    if (a.isFinishing()) {
      // It is no root any more, so the others stay.
    } else if (AppProcesses.on && AppProcesses.other()) {
      AppProcesses.tellTask(ASK_REMOVE_ROOT, a);
    } else {
      List<Activity> all = withTaskOf(a);
      if (all.get(0) == a) {
        ending = all;
        Collections.reverse(ending);
      }
    }
    removed(ending);
    end(a, ending, by);
  }

  /**
   * Activity.navigateUpTo: {@code a} and those below it end, down to the one that {@code up} names, as it was started (an
   * alias by its own name). {@code up} is then started for that one ({@link Up}). False when it is not below: then only
   * {@code a} ends. As the system's Task.navigateUpTo. Any thread: the answer comes at once, and the activities end on the main one.
   */
  static boolean navigateUpTo(Activity caller, Intent up) {
    Throwable by = new Throwable("Activity.navigateUpTo()");
    if (!AppProcesses.on || !AppProcesses.other()) {
      if (Looper.getMainLooper().isCurrentThread()) return navigateUpTo(caller, up, by);
      Activity now = now(caller);
      boolean found = parent(withTaskOf(now), now, up) != null;
      onMain(() -> navigateUpTo(caller, up, by));
      return found;
    }
    Activity a = TestActivities.ShadowSimActivity.ending(caller);
    boolean found = AppProcesses.navigateUp(a, up);
    end(a, List.of(a), by);
    return found;
  }

  private static boolean navigateUpTo(Activity caller, Intent up, Throwable by) {
    Activity a = TestActivities.ShadowSimActivity.ending(caller);
    List<Activity> all = withTaskOf(a), ending = new ArrayList<>();
    Activity parent = parent(all, a, up);
    int at = all.indexOf(a), last = parent == null ? at : all.indexOf(parent) + 1;
    for (int i = at; i >= last; i--) ending.add(all.get(i));
    if (parent == null || !TestActivities.testRun()) end(a, ending, by);
    if (parent == null) return false;
    ActivityInfo info = up.resolveActivityInfo(a.getPackageManager(), 0);
    Up start = new Up(parent, info, up.getFlags(), by);
    if (TestActivities.testRun()) {
      for (Activity x : ending) ((TestActivities.ShadowSimActivity) Shadow.extract(x)).ended(by, x == a);
      onMain(() -> ActivityController.whenSettled(() -> TestActivities.ShadowSimInstrumentation.up(start, up, info, ending)));
      return true;
    }
    goingUp = start;
    try {
      if (a instanceof AwayActivity away) away.starts(up, 0);
      else ReflectionHelpers.<android.app.Instrumentation>getField(a, "mInstrumentation").execStartActivity(a, null, null, a, up, -1, null);
    } finally {
      goingUp = null;
    }
    return true;
  }

  /** The nearest below {@code a} in {@code all}, bottom first, that {@code up} names; null for none. */
  private static Activity parent(List<Activity> all, Activity a, Intent up) {
    for (int i = all.indexOf(a) - 1; i >= 0; i--) {
      Activity x = all.get(i);
      ComponentName started = x instanceof AwayActivity ? x.getIntent().getComponent() : x.getComponentName();
      if (up.getComponent().equals(started)) return x;
    }
    return null;
  }

  /** Another process's activity, {@code a} its stand-in, goes up with this result. Whether {@code up} names one below it. Any thread. */
  static boolean askedUp(AwayActivity a, Intent up, int code, Intent result) {
    boolean found = parent(withTaskOf(a), a, up) != null;
    onMain(() -> {
      Throwable by = new Throwable("Activity.navigateUpTo()");
      if (!found) return;  // its own process says that it finished
      a.finished(code, result);
      navigateUpTo(a, up, by);
    });
    return found;
  }

  /** {@code ending}, top first, finish at once, so none of them comes up in between. {@code caller}, one of them, asked for it. */
  private static void end(Activity caller, List<Activity> ending, Throwable by) {
    if (caller instanceof AwayActivity && ending.size() == 1) return;  // its own process says that it finished, and with what result
    for (Activity a : ending) ((TestActivities.ShadowSimActivity) Shadow.extract(a)).ended(by, a == caller);
    DesktopTasks desktop = Host.desktop();
    if (desktop != null) desktop.changed = true;
    if (!TestActivities.testRun()) return;  // Host's loop takes finishing activities off its stack
    onMain(() -> ending.forEach(TestActivities::finished));
  }

  /** An activity was made for {@code intent}: with navigateUpTo, it takes the parent's place. */
  static void made(Intent intent) {
    Up up = up(intent);
    Activity parent = up == null ? null : up.parent();
    if (parent != null && !parent.isFinishing()) endOther(parent, up.by);
  }

  /** {@code a} finishes for another that asked for it. */
  static void endOther(Activity a, Throwable by) {
    ((TestActivities.ShadowSimActivity) Shadow.extract(a)).ended(by, false);
  }

  private static String affinity(Activity a) {
    return affinity(a, info(a));
  }

  private static String affinity(Activity a, ActivityInfo info) {
    return info == null ? a.getPackageName() : info.taskAffinity;
  }

  /** What the manifest says of it, an alias's activity included; null for a test's own, which no manifest names. */
  private static ActivityInfo info(Activity a) {
    try {
      return RuntimeEnvironment.getApplication().getPackageManager()
          .getActivityInfo(new ComponentName(a.getPackageName(), AwayActivity.className(a)), PackageManager.MATCH_DISABLED_COMPONENTS);
    } catch (PackageManager.NameNotFoundException e) {
      return null;
    }
  }

  private static boolean inTask(Activity a) {
    return a != null && !a.isFinishing() && !a.isDestroyed() && !a.isChild() && !REMOVED.contains(a);
  }

  /** ActivityThread's activities, which an activity joins before its onCreate. Read again when another thread changes them meanwhile. */
  private static List<Activity> launched() {
    Map<?, ?> records = ReflectionHelpers.getField(RuntimeEnvironment.getActivityThread(), "mActivities");
    for (int i = 0; i < 5; i++) {
      List<Activity> out = new ArrayList<>();
      try {
        for (Object r : records.values()) {
          if (r != null) out.add(ReflectionHelpers.getField(r, "activity"));
        }
        return out;
      } catch (RuntimeException e) {  // ConcurrentModificationException, or an array that grew
        Thread.yield();
      }
    }
    return List.of();
  }

  /** The task, or nothing while no activity is alive. */
  static List<ActivityManager.AppTask> get() {
    return get(null);
  }

  /** Tasks visible to {@code callingPkg}: in desktop mode, one AppTask per non-empty TaskSlot owned by {@code callingPkg}. */
  static List<ActivityManager.AppTask> get(String callingPkg) {
    DesktopTasks desktop = Host.desktop();
    if (desktop != null && !TestActivities.testRun()) {
      String pkg = callingPkg != null ? callingPkg : RuntimeEnvironment.getApplication().getPackageName();
      List<ActivityManager.AppTask> out = new ArrayList<>();
      for (DesktopTasks.TaskSlot slot : desktop.slotsForOwner(pkg)) {
        if (!slotActivities(slot).isEmpty()) out.add(new ActivityManager.AppTask(new Task(slot.taskId)));
      }
      return out;
    }
    if (DesktopIpc.active && !TestActivities.testRun()) {
      String pkg = callingPkg != null ? callingPkg : RuntimeEnvironment.getApplication().getPackageName();
      Set<Integer> ids = new java.util.LinkedHashSet<>();
      for (Activity a : activities()) {
        if (pkg.equals(a.getPackageName())) ids.add(of(a));
      }
      List<ActivityManager.AppTask> out = new ArrayList<>(ids.size());
      for (int tid : ids) out.add(new ActivityManager.AppTask(new Task(tid)));
      return out;
    }
    List<ActivityManager.AppTask> out = new ArrayList<>();
    if (!activities().isEmpty()) out.add(new ActivityManager.AppTask(new Task(id())));
    return out;
  }

  /** Non-finishing activities in {@code slot}, bottom first. Any thread. */
  private static List<Activity> slotActivities(DesktopTasks.TaskSlot slot) {
    return slotActivities(slot, null);
  }

  /** The same, with {@code caller} also while it finishes. */
  private static List<Activity> slotActivities(DesktopTasks.TaskSlot slot, Activity caller) {
    List<Activity> out = new ArrayList<>();
    if (slot == null) return out;
    Object[] topFirst = {};
    for (int tries = 0; tries < 5; tries++) {
      try {
        topFirst = slot.stack.toArray();
        break;
      } catch (RuntimeException e) {
        Thread.yield();
      }
    }
    for (int i = topFirst.length - 1; i >= 0; i--) {
      if (topFirst[i] instanceof org.robolectric.android.controller.ActivityController<?> c) {
        Activity a = (Activity) c.get();
        if (listed(a, caller)) out.add(a);
      }
    }
    return out;
  }

  /** Finishes every activity in a desktop task (for {@code task close ID}). Main thread. */
  static boolean finishTask(int id) {
    DesktopTasks desktop = Host.desktop();
    if (desktop == null) return false;
    DesktopTasks.TaskSlot slot = desktop.slotByTaskId(id);
    List<Activity> removed = slotActivities(slot);
    if (slot == null || removed.isEmpty()) return false;
    REMOVED.addAll(removed);
    finishNow(removed, new Throwable("task close " + id));
    desktop.changed = true;
    return true;
  }

  private static void finishNow(List<Activity> removed, Throwable by) {
    List<Activity> all = new ArrayList<>(removed);
    all.removeIf(a -> a.isFinishing() || a.isDestroyed());
    for (Activity a : all) {
      Exits.finishing(a, by);
      Bundles.finishing(a);
      ReflectionHelpers.setField(Activity.class, a, "mFinished", true);
    }
  }

  /** The task's activities, bottom first, if it is still task {@code id}; as the system's, an error for one that has gone. */
  private static List<Activity> activities(int id) {
    List<Activity> all = activities();
    if (DesktopIpc.active && !TestActivities.testRun()) {
      List<Activity> matched = new ArrayList<>();
      for (Activity a : all) {
        if (of(a) == id) matched.add(a);
      }
      if (matched.isEmpty()) throw new IllegalArgumentException("Unable to find task ID " + id);
      return matched;
    }
    if (all.isEmpty() || of(all.get(0)) != id) throw new IllegalArgumentException("Unable to find task ID " + id);
    return all;
  }

  private static ActivityManager.RecentTaskInfo info(int id) {
    DesktopTasks desktop = Host.desktop();
    if (desktop != null && !TestActivities.testRun()) {
      DesktopTasks.TaskSlot slot = desktop.slotByTaskId(id);
      List<Activity> all = slotActivities(slot);
      if (slot == null || all.isEmpty()) throw new IllegalArgumentException("Unable to find task ID " + id);
      Activity root = all.get(0);
      Activity top = all.get(all.size() - 1);
      ActivityManager.RecentTaskInfo t = new ActivityManager.RecentTaskInfo();
      t.taskId = t.id = t.persistentId = id;
      t.isRunning = true;
      t.numActivities = all.size();
      t.baseActivity = root.getComponentName();
      t.topActivity = top.getComponentName();
      Intent started = slot.baseIntent != null ? slot.baseIntent : root.getIntent();
      t.baseIntent = started == null ? new Intent() : started.cloneFilter();
      if (started != null) t.baseIntent.setFlags(started.getFlags());
      if (t.baseIntent.getComponent() == null) t.baseIntent.setComponent(root.getComponentName());
      if (slot.excludedFromRecents) t.baseIntent.addFlags(Intent.FLAG_ACTIVITY_EXCLUDE_FROM_RECENTS);
      else t.baseIntent.setFlags(t.baseIntent.getFlags() & ~Intent.FLAG_ACTIVITY_EXCLUDE_FROM_RECENTS);
      ActivityManager.TaskDescription d = ReflectionHelpers.getField(top, "mTaskDescription");
      t.taskDescription = d == null ? new ActivityManager.TaskDescription() : new ActivityManager.TaskDescription(d);
      t.isVisible = t.isVisibleRequested = !Host.isStopped(top);
      t.lastActiveTime = android.os.SystemClock.elapsedRealtime();
      t.topActivityInfo = ReflectionHelpers.getField(top, "mActivityInfo");
      return t;
    }
    List<Activity> all = activities(id);
    Activity root = all.get(0);
    Activity top = all.get(all.size() - 1);
    ActivityManager.RecentTaskInfo t = new ActivityManager.RecentTaskInfo();
    t.taskId = t.id = t.persistentId = id;
    t.isRunning = true;
    t.numActivities = all.size();
    t.baseActivity = root.getComponentName();
    t.topActivity = top.getComponentName();
    Intent started = startedWith(id, root);
    t.baseIntent = started == null ? new Intent() : started.cloneFilter();  // without its extras, as the system's
    if (started != null) t.baseIntent.setFlags(started.getFlags());
    if (t.baseIntent.getComponent() == null) t.baseIntent.setComponent(root.getComponentName());
    if (excluded == id) t.baseIntent.addFlags(Intent.FLAG_ACTIVITY_EXCLUDE_FROM_RECENTS);
    ActivityManager.TaskDescription d = ReflectionHelpers.getField(top, "mTaskDescription");
    t.taskDescription = d == null ? new ActivityManager.TaskDescription() : new ActivityManager.TaskDescription(d);
    t.isVisible = t.isVisibleRequested = !Host.isStopped(top);
    t.lastActiveTime = android.os.SystemClock.elapsedRealtime();
    t.topActivityInfo = ReflectionHelpers.getField(top, "mActivityInfo");
    return t;
  }

  /** What another process of the app's asks of the task ({@link AppProcesses#tellTask}): the last two for an activity of its own. */
  static final int ASK_FRONT = 0, ASK_REMOVE = 1, ASK_AFFINITY = 2, ASK_REMOVE_ROOT = 3;

  /** Another process of the app's asks {@code what}, {@code a} the stand-in of its activity, or null. Main thread. */
  static void asked(int what, Activity a) {
    switch (what) {
      case ASK_FRONT -> Host.taskToFront();
      case ASK_REMOVE -> {
        if (!activities().isEmpty()) new Task(id()).finishAndRemoveTask();
      }
      case ASK_AFFINITY -> {
        if (a != null) finishAffinity(a);
      }
      case ASK_REMOVE_ROOT -> {
        if (a != null) finishAndRemoveTask(a);
      }
      default -> throw new IllegalArgumentException("task " + what);
    }
  }

  private static void onMain(Runnable r) {
    new Handler(Looper.getMainLooper()).post(r);
  }

  /** The system's side of an AppTask; what changes the stack is done on the main thread after the call returns, as there. */
  private static final class Task implements IAppTask {
    private final IBinder token = new Binder();
    /** The task this handle is for: once it has gone, a new one is another task. */
    private final int id;

    Task(int id) {
      this.id = id;
    }

    @Override
    public IBinder asBinder() {
      return token;
    }

    @Override
    public void finishAndRemoveTask() {
      Throwable by = new Throwable("AppTask.finishAndRemoveTask()");
      DesktopTasks desktop = Host.desktop();
      if (desktop != null && !TestActivities.testRun()) {
        DesktopTasks.TaskSlot slot = desktop.slotByTaskId(id);
        List<Activity> removed = slotActivities(slot);
        if (slot == null || removed.isEmpty()) throw new IllegalArgumentException("Unable to find task ID " + id);
        REMOVED.addAll(removed);
        onMain(() -> {
          finishNow(removed, by);
          desktop.changed = true;
        });
        return;
      }
      List<Activity> removed = activities(id);
      if (AppProcesses.on && AppProcesses.other()) AppProcesses.tellTask(ASK_REMOVE, null);  // with those of the other processes
      removed(removed);  // the system removes the task in the call: gone from getAppTasks at once
      onMain(() -> {
        List<Activity> all = new ArrayList<>(removed);
        all.removeIf(a -> a.isFinishing() || a.isDestroyed());
        // The system destroys them: no call to an app's own finish(). All are finishing before the first goes, so none is shown.
        for (Activity a : all) {
          Exits.finishing(a, by);
          Bundles.finishing(a);
          ReflectionHelpers.setField(Activity.class, a, "mFinished", true);
        }
        if (!TestActivities.testRun()) return;  // Host's loop takes finishing activities off its stack
        for (int i = all.size() - 1; i >= 0; i--) TestActivities.finished(all.get(i));
      });
    }

    @Override
    public ActivityManager.RecentTaskInfo getTaskInfo() {
      return info(id);
    }

    @Override
    public void moveToFront(IApplicationThread thread, String callingPackage) {
      if (AppProcesses.on && AppProcesses.other()) {
        AppProcesses.tellTask(ASK_FRONT, null);
        return;
      }
      onMain(() -> {
        if (TestActivities.testRun()) TestActivities.taskToFront();
        else if (Host.desktop() != null) Host.focusDesktopTask(id);
        else Host.taskToFront();
      });
    }

    @Override
    public void setExcludeFromRecents(boolean exclude) {
      DesktopTasks desktop = Host.desktop();
      if (desktop != null && !TestActivities.testRun()) {
        DesktopTasks.TaskSlot slot = desktop.slotByTaskId(id);
        if (slot != null) {
          slot.excludedFromRecents = exclude;
          if (Looper.getMainLooper().isCurrentThread()) desktop.notifyShellTasks();
          else onMain(desktop::notifyShellTasks);
        }
        return;
      }
      excluded = exclude ? id : 0;
    }

    // Not simulated: the request is dropped, its callback never called.
    @Override
    public void moveTaskTo(int displayId, Rect bounds, IRemoteCallback callback, String callingPackage) {}

    @Override
    public void requestWindowingLayer(int layer, IRemoteCallback callback) {}

    @Override
    public int startActivity(IBinder whoThread, String callingPackage, String callingFeatureId, Intent intent, String resolvedType, Bundle options) {
      throw new UnsupportedOperationException("ShadowAppTask.startActivity starts it");
    }
  }

  /** An AppTask over {@link Task}; one a test made (ShadowAppTask.newInstance(), which has no system side) stays Robolectric's. */
  @Implements(ActivityManager.AppTask.class)
  public static class ShadowSimAppTask extends ShadowAppTask {
    @RealObject private ActivityManager.AppTask real;

    private IAppTask task() {
      return ReflectionHelpers.getField(real, "mAppTaskImpl");
    }

    @Implementation
    @Override
    protected void finishAndRemoveTask() {
      super.finishAndRemoveTask();
      if (task() instanceof Task t) t.finishAndRemoveTask();
    }

    @Implementation
    @Override
    protected ActivityManager.RecentTaskInfo getTaskInfo() {
      ActivityManager.RecentTaskInfo set = super.getTaskInfo();
      return set == null && task() instanceof Task t ? t.getTaskInfo() : set;
    }

    @Implementation
    @Override
    protected void moveToFront() {
      super.moveToFront();
      if (task() instanceof Task t) t.moveToFront(null, null);
    }

    @Implementation
    @Override
    protected void setExcludeFromRecents(boolean exclude) {
      super.setExcludeFromRecents(exclude);
      if (task() instanceof Task t) t.setExcludeFromRecents(exclude);
    }
  }
}

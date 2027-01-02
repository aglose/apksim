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
import java.util.ArrayList;
import java.util.Collections;
import java.util.List;
import java.util.Map;
import java.util.Objects;
import java.util.Set;
import java.util.WeakHashMap;
import java.util.function.Supplier;
import org.robolectric.RuntimeEnvironment;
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
  static void requested(Intent intent, Context who) {
    Host.recordDesktopCaller(intent, who);
    Integer task = null;
    if (!activities().isEmpty()) {
      task = id();
    } else if (who instanceof Activity a && (intent.getFlags() & Intent.FLAG_ACTIVITY_NEW_TASK) == 0) {
      while (a.getParent() != null) a = a.getParent();
      if (!a.isDestroyed() && !REMOVED.contains(a)) task = of(a);
    }
    synchronized (AppTasks.class) {
      if (task == null) REQUESTED.remove(intent); else REQUESTED.put(intent, task);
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

  /** Makes, with {@code make}, the activity that {@code intent} starts: it goes to the task settled when the app asked. Main thread. */
  static <T> T start(Intent intent, Supplier<T> make) {
    synchronized (AppTasks.class) {
      starting = REQUESTED.get(intent);
    }
    try {
      return make.get();
    } finally {
      starting = null;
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
    REQUESTED.clear();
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

  /** The same, with {@code caller} also while it finishes. */
  private static List<Activity> activities(Activity caller) {
    List<Activity> out = new ArrayList<>(TestActivities.testRun() ? TestActivities.withWindows(caller) : Host.activities());
    out.removeIf(a -> !listed(a, caller));
    for (Activity a : launched()) if (listed(a, caller) && !out.contains(a)) out.add(a);
    return out;
  }

  private static boolean listed(Activity a, Activity caller) {
    return a != null && (a == caller || inTask(a));
  }

  /** The activities of {@code a}'s task, bottom first, and {@code a} also while it finishes. */
  private static List<Activity> withTaskOf(Activity a) {
    DesktopTasks desktop = TestActivities.testRun() ? null : Host.desktop();
    int id = of(a);
    List<Activity> all = desktop == null ? activities(a) : slotActivities(desktop.slotByTaskId(id), a);
    boolean glasses = Glasses.has(a);  // their activities are a task of their own, in Glasses' order
    if (glasses && !TestActivities.testRun()) all = Glasses.activities();
    all.removeIf(x -> of(x) != id || Glasses.has(x) != glasses);
    int at = all.indexOf(a), from = 0, to = all.size();
    if (at < 0) return new ArrayList<>(List.of(a));
    // apksim's home screen with the widgets is no part of the app's task.
    for (int i = 0; i < all.size(); i++) {
      if (i == at || !WidgetScreen.HOME.equals(all.get(i).getClass().getName())) continue;
      if (i < at) from = i + 1;
      else to = Math.min(to, i);
    }
    return new ArrayList<>(all.subList(from, to));
  }

  /**
   * Activity.finishAffinity: {@code a} and those below it in its task, down to the first of another affinity, as the
   * system's ActivityRecord.finishIfSameAffinity. Main thread.
   */
  static void finishAffinity(Activity a) {
    Throwable by = new Throwable("Activity.finishAffinity()");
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

  /** Activity.finishAndRemoveTask: {@code a}, and all over it when it is its task's root, which ends with it then. Main thread. */
  static void finishAndRemoveTask(Activity a) {
    Throwable by = new Throwable("Activity.finishAndRemoveTask()");
    List<Activity> ending = List.of(a);
    if (AppProcesses.on && AppProcesses.other()) {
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

  /** {@code ending}, top first, finish at once, so none of them comes up in between. {@code caller}, one of them, asked for it. */
  private static void end(Activity caller, List<Activity> ending, Throwable by) {
    if (caller instanceof AwayActivity && ending.size() == 1) return;  // its own process says that it finished, and with what result
    for (Activity a : ending) ((TestActivities.ShadowSimActivity) Shadow.extract(a)).ended(by, a == caller);
    DesktopTasks desktop = Host.desktop();
    if (desktop != null) desktop.changed = true;
    if (!TestActivities.testRun()) return;  // Host's loop takes finishing activities off its stack
    onMain(() -> ending.forEach(TestActivities::finished));
  }

  /** {@code a} finishes for another that asked for it. */
  static void endOther(Activity a, Throwable by) {
    ((TestActivities.ShadowSimActivity) Shadow.extract(a)).ended(by, false);
  }

  private static String affinity(Activity a) {
    try {
      return a.getPackageManager().getActivityInfo(new ComponentName(a.getPackageName(), AwayActivity.className(a)), PackageManager.MATCH_DISABLED_COMPONENTS).taskAffinity;
    } catch (PackageManager.NameNotFoundException e) {  // a test's own, which no manifest names
      return a.getPackageName();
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

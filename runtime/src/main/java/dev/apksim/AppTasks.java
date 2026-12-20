package dev.apksim;

import android.app.Activity;
import android.app.ActivityManager;
import android.app.IAppTask;
import android.app.IApplicationThread;
import android.content.Intent;
import android.graphics.Rect;
import android.os.Binder;
import android.os.Bundle;
import android.os.Handler;
import android.os.IBinder;
import android.os.IRemoteCallback;
import android.os.Looper;
import java.lang.ref.WeakReference;
import java.util.ArrayList;
import java.util.List;
import java.util.Map;
import org.robolectric.RuntimeEnvironment;
import org.robolectric.annotation.Implementation;
import org.robolectric.annotation.Implements;
import org.robolectric.annotation.RealObject;
import org.robolectric.shadows.ShadowAppTask;
import org.robolectric.util.ReflectionHelpers;

/**
 * The app's one task, as ActivityManager.getAppTasks() gives it ({@link ShadowSimActivityManager}): its id is the one
 * Activity.getTaskId() and `dumpsys activity` say, its info comes from the activities alive now (Host's stack in a
 * running instance, those with a window in a test run, and one whose onCreate is running, where an app calls
 * setExcludeFromRecents), and its calls act on them. There is no Recents screen: once the last activity has finished there is no task,
 * where a device keeps an entry until it is removed.
 */
final class AppTasks {
  private AppTasks() {}

  /** Every activity here is in this task (Dumpsys prints the same id). */
  static final int ID = 1;

  /** The root activity whose task setExcludeFromRecents(true) was called for: the flag shows in taskInfo's baseIntent. */
  private static volatile WeakReference<Activity> excluded;

  /** The task's activities that are not finishing, bottom first. Any thread. */
  static List<Activity> activities() {
    List<Activity> out = new ArrayList<>(TestActivities.testRun() ? TestActivities.withWindows() : Host.activities());
    out.removeIf(a -> !inTask(a));
    for (Activity a : launched()) if (inTask(a) && !out.contains(a)) out.add(a);
    return out;
  }

  private static boolean inTask(Activity a) {
    return a != null && !a.isFinishing() && !a.isDestroyed() && !a.isChild();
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
    List<ActivityManager.AppTask> out = new ArrayList<>();
    if (!activities().isEmpty()) out.add(new ActivityManager.AppTask(new Task()));
    return out;
  }

  private static ActivityManager.RecentTaskInfo info() {
    List<Activity> all = activities();
    if (all.isEmpty()) throw new IllegalArgumentException("Unable to find task ID " + ID);  // as the system's
    Activity root = all.get(0);
    Activity top = all.get(all.size() - 1);
    ActivityManager.RecentTaskInfo t = new ActivityManager.RecentTaskInfo();
    t.taskId = t.id = t.persistentId = ID;
    t.isRunning = true;
    t.numActivities = all.size();
    t.baseActivity = root.getComponentName();
    t.topActivity = top.getComponentName();
    Intent started = root.getIntent();
    t.baseIntent = started == null ? new Intent() : started.cloneFilter();  // without its extras, as the system's
    if (started != null) t.baseIntent.setFlags(started.getFlags());
    if (t.baseIntent.getComponent() == null) t.baseIntent.setComponent(root.getComponentName());
    WeakReference<Activity> ex = excluded;
    if (ex != null && ex.get() == root) t.baseIntent.addFlags(Intent.FLAG_ACTIVITY_EXCLUDE_FROM_RECENTS);
    ActivityManager.TaskDescription d = ReflectionHelpers.getField(top, "mTaskDescription");
    t.taskDescription = d == null ? new ActivityManager.TaskDescription() : new ActivityManager.TaskDescription(d);
    t.isVisible = t.isVisibleRequested = !Host.isStopped(top);
    t.lastActiveTime = android.os.SystemClock.elapsedRealtime();
    t.topActivityInfo = ReflectionHelpers.getField(top, "mActivityInfo");
    return t;
  }

  private static void onMain(Runnable r) {
    new Handler(Looper.getMainLooper()).post(r);
  }

  /** The system's side of an AppTask; what changes the stack is done on the main thread after the call returns, as there. */
  private static final class Task implements IAppTask {
    private final IBinder token = new Binder();

    @Override
    public IBinder asBinder() {
      return token;
    }

    @Override
    public void finishAndRemoveTask() {
      Throwable by = new Throwable("AppTask.finishAndRemoveTask()");
      if (activities().isEmpty()) throw new IllegalArgumentException("Unable to find task ID " + ID);
      onMain(() -> {
        List<Activity> all = activities();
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
      return info();
    }

    @Override
    public void moveToFront(IApplicationThread thread, String callingPackage) {
      onMain(() -> {
        if (TestActivities.testRun()) TestActivities.taskToFront();
        else Host.taskToFront();
      });
    }

    @Override
    public void setExcludeFromRecents(boolean exclude) {
      List<Activity> all = activities();
      excluded = exclude && !all.isEmpty() ? new WeakReference<>(all.get(0)) : null;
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

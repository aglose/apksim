package dev.apksim;

import android.app.Activity;
import android.app.ActivityManager;
import android.app.Application;
import android.content.Context;
import android.content.Intent;
import android.content.pm.ConfigurationInfo;
import android.content.res.Configuration;
import android.content.res.Resources;
import android.graphics.Bitmap;
import android.os.Handler;
import android.os.Process;
import android.util.Size;
import java.util.ArrayList;
import java.util.List;
import org.robolectric.RuntimeEnvironment;
import org.robolectric.annotation.Implementation;
import org.robolectric.annotation.Implements;
import org.robolectric.annotation.RealObject;
import org.robolectric.shadows.ShadowActivityManager;
import org.robolectric.util.ReflectionHelpers;

/**
 * What a device's ActivityManager knows and Robolectric answers with zeros or nothing: the memory (an app divided
 * availMem by totalMem 0), the GLES version and input devices of getDeviceConfigurationInfo (reqGlEsVersion 0: "OpenGL
 * ES not supported"), the app's task ({@link AppTasks}) and how important its process is. Each is worked out in the
 * call; what a test set through ShadowActivityManager wins.
 */
@Implements(ActivityManager.class)
public class ShadowSimActivityManager extends ShadowActivityManager {
  @RealObject private ActivityManager real;
  private static final long MB = 1L << 20;
  // A phone sold with 8 GB: what the kernel leaves of it, what the system and other apps use, what the launcher and
  // low-memory killer keep. The host's own memory is not shown: an app on a 64 GB Mac must not pick tablet-sized caches.
  private static final long ADVERTISED = 8192 * MB;
  private static final long TOTAL = 7600 * MB;
  private static final long OTHERS = 3000 * MB;
  private static final long CACHED = 2600 * MB;
  private static final long THRESHOLD = 216 * MB;

  @Implementation(minSdk = 34, methodName = "getMemoryInfo")
  @Override
  protected void getMemoryInfoU(ActivityManager.MemoryInfo out) {
    if (ReflectionHelpers.getStaticField(ShadowActivityManager.class, "memoryInfo") != null) {
      super.getMemoryInfoU(out);
      return;
    }
    long[] memory = memory();
    out.advertisedMem = ADVERTISED;
    out.totalMem = memory[0];
    out.availMem = memory[1];
    out.freeMem = memory[2];  // without what could be reclaimed
    out.threshold = THRESHOLD;
    out.lowMemory = false;
  }

  /** One entry per requested pid. Approximate this process with the used heap also charged in memory(). */
  @Implementation
  protected android.os.Debug.MemoryInfo[] getProcessMemoryInfo(int[] pids) {
    android.os.Debug.MemoryInfo[] result = new android.os.Debug.MemoryInfo[pids.length];
    Runtime runtime = Runtime.getRuntime();
    int heapKb = (int) Math.min(Integer.MAX_VALUE, (runtime.totalMemory() - runtime.freeMemory()) / 1024);
    int self = android.os.Process.myPid();
    for (int i = 0; i < pids.length; i++) {
      result[i] = new android.os.Debug.MemoryInfo();
      if (pids[i] == self) result[i].dalvikPss = heapKb;
    }
    return result;
  }

  /** The device's memory in bytes: all of it, what an app could have, and what is free. /proc/meminfo's too (DevicePaths). */
  static long[] memory() {
    Runtime r = Runtime.getRuntime();
    long available = Math.max(2 * THRESHOLD, TOTAL - OTHERS - (r.totalMemory() - r.freeMemory()));
    return new long[] {TOTAL, available, Math.max(THRESHOLD, available - CACHED)};
  }

  /** As ActivityTaskManagerService fills it: from the device's configuration, and the GLES version gl/ gives (3.0). */
  @Implementation
  @Override
  protected ConfigurationInfo getDeviceConfigurationInfo() {
    if (ReflectionHelpers.getField(this, "configurationInfo") != null) return super.getDeviceConfigurationInfo();
    Configuration c = Device.configuration();
    ConfigurationInfo info = new ConfigurationInfo();
    info.reqTouchScreen = c.touchscreen;
    info.reqKeyboardType = c.keyboard;
    info.reqNavigation = c.navigation;
    if (c.navigation == Configuration.NAVIGATION_DPAD || c.navigation == Configuration.NAVIGATION_TRACKBALL) {
      info.reqInputFeatures |= ConfigurationInfo.INPUT_FEATURE_FIVE_WAY_NAV;
    }
    if (c.keyboard != Configuration.KEYBOARD_UNDEFINED && c.keyboard != Configuration.KEYBOARD_NOKEYS) {
      info.reqInputFeatures |= ConfigurationInfo.INPUT_FEATURE_HARD_KEYBOARD;
    }
    info.reqGlEsVersion = 0x00030000;
    return info;
  }

  @Implementation
  @Override
  protected void __constructor__(Context context, Handler handler) {
    super.__constructor__(context, handler);
    if (context == null || "android".equals(context.getPackageName())) return;
    String name = ShadowSimProcess.startingProcessName();
    if (name != null && !name.isEmpty()) nameProcess(name);
  }

  /**
   * Robolectric's entry says FOREGROUND for good. In a running instance this process's entry follows the app
   * (Host.processState), while sibling processes keep their reported
   * importance and process state. A new entry each time, as on a device.
   */
  @Implementation
  @Override
  protected List<ActivityManager.RunningAppProcessInfo> getRunningAppProcesses() {
    List<ActivityManager.RunningAppProcessInfo> all = super.getRunningAppProcesses();
    // Null for an ActivityManager that a library kept from an earlier test: the app would not be running.
    if (all == null) all = own();
    if (all == null || TestActivities.testRun()) return all;
    List<ActivityManager.RunningAppProcessInfo> now = new ArrayList<>();
    for (ActivityManager.RunningAppProcessInfo p : all) {
      ActivityManager.RunningAppProcessInfo copy = copyOf(p);
      if (p.pid == Process.myPid()) follow(copy);
      now.add(copy);
    }
    return now;
  }

  private static List<ActivityManager.RunningAppProcessInfo> own() {
    Application app = RuntimeEnvironment.getApplication();
    if (app == null) return null;
    ActivityManager.RunningAppProcessInfo only = new ActivityManager.RunningAppProcessInfo(
        app.getApplicationInfo().processName, Process.myPid(), new String[] {app.getPackageName()});
    only.uid = Process.myUid();
    only.importance = ActivityManager.RunningAppProcessInfo.IMPORTANCE_FOREGROUND;
    return new ArrayList<>(List.of(only));  // the caller's to change, as the others
  }

  private static ActivityManager.RunningAppProcessInfo copyOf(ActivityManager.RunningAppProcessInfo p) {
    ActivityManager.RunningAppProcessInfo copy = new ActivityManager.RunningAppProcessInfo(
        p.processName, p.pid, p.pkgList == null ? null : p.pkgList.clone());
    copy.uid = p.uid;
    copy.pkgDeps = p.pkgDeps == null ? null : p.pkgDeps.clone();
    copy.flags = p.flags;
    copy.lastTrimLevel = p.lastTrimLevel;
    copy.importance = p.importance;
    copy.lru = p.lru;
    copy.importanceReasonCode = p.importanceReasonCode;
    copy.importanceReasonPid = p.importanceReasonPid;
    copy.importanceReasonComponent = p.importanceReasonComponent;
    copy.importanceReasonImportance = p.importanceReasonImportance;
    copy.processState = p.processState;
    copy.isFocused = p.isFocused;
    copy.lastActivityTime = p.lastActivityTime;
    return copy;
  }

  @Implementation
  protected static void getMyMemoryState(ActivityManager.RunningAppProcessInfo out) {
    ShadowActivityManager.getMyMemoryState(out);
    if (!TestActivities.testRun()) follow(out);
  }

  private static void follow(ActivityManager.RunningAppProcessInfo p) {
    p.processState = Host.processState();
    p.importance = ActivityManager.RunningAppProcessInfo.procStateToImportance(p.processState);
  }

  /** The app's process in Robolectric's own list, which the calls above answer from. */
  static void nameProcess(String name) {
    List<ActivityManager.RunningAppProcessInfo> all = ReflectionHelpers.getStaticField(ShadowActivityManager.class, "processes");
    for (ActivityManager.RunningAppProcessInfo p : all) {
      if (p.pid == Process.myPid()) p.processName = name;
    }
  }

  @Implementation
  @Override
  protected List<ActivityManager.AppTask> getAppTasks() {
    List<ActivityManager.AppTask> set = super.getAppTasks();
    if (!set.isEmpty()) return set;
    Context ctx = ReflectionHelpers.getField(this, "context");
    if (ctx == null && real != null) ctx = ReflectionHelpers.getField(real, "mContext");
    return AppTasks.get(ctx == null ? null : ctx.getPackageName());
  }

  /** The system's own dimensions for it (192 dp square on a phone). */
  @Implementation
  protected Size getAppTaskThumbnailSize() {
    Resources r = Resources.getSystem();
    return new Size(r.getDimensionPixelSize(com.android.internal.R.dimen.thumbnail_width),
        r.getDimensionPixelSize(com.android.internal.R.dimen.thumbnail_height));
  }

  /** There are no Recents to add an entry to: -1, the documented "the add failed". */
  @Implementation
  protected int addAppTask(Activity activity, Intent intent, ActivityManager.TaskDescription description, Bitmap thumbnail) {
    return -1;
  }
}

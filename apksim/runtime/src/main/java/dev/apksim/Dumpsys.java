package dev.apksim;

import static org.robolectric.Shadows.shadowOf;

import android.app.Activity;
import android.app.Application;
import android.app.Notification;
import android.app.NotificationManager;
import android.app.job.JobInfo;
import android.content.pm.ApplicationInfo;
import android.content.pm.PackageInfo;
import android.content.pm.PackageManager;
import android.os.Bundle;
import android.os.SystemClock;
import android.service.notification.StatusBarNotification;
import java.time.Instant;
import java.time.ZoneId;
import java.time.format.DateTimeFormatter;
import java.util.ArrayDeque;
import java.util.ArrayList;
import java.util.List;
import java.util.Locale;
import org.robolectric.android.controller.ActivityController;
import org.robolectric.shadows.ShadowAlarmManager;

/**
 * `adb shell dumpsys SERVICE`, in the layout of Android's own dumps where tools parse them (ActivityRecord, Window,
 * Package, Alarm, JOB and NotificationRecord lines), built from state this process keeps: Host's activity stack, its
 * windows, the package manager, the alarm manager, the job scheduler and the notification manager. Only what that state
 * holds is printed; a device's other sections (battery stats, per-uid policy, ...) are not.
 */
final class Dumpsys {
  private static final String[] ALARM_TYPES = {"RTC_WAKEUP", "RTC", "ELAPSED_REALTIME_WAKEUP", "ELAPSED_REALTIME"};
  private static final int UID = 10100;

  private Dumpsys() {}

  /** Host's `stack` command: the stack from the top, "Class=state; ...". */
  static String stackLine(ArrayDeque<ActivityController<? extends Activity>> stack) {
    List<String> out = new ArrayList<>();
    for (ActivityController<? extends Activity> c : stack) {
      Activity a = c.get();
      String state = ViewTree.flag(a, "mFinished") ? "finishing" : ViewTree.flag(a, "mResumed") ? "resumed"
          : ViewTree.flag(a, "mStopped") ? "stopped" : "paused";
      out.add(AwayActivity.className(a) + "=" + state);
    }
    return out.isEmpty() ? "none" : String.join("; ", out);
  }

  /** The component as a dump prints it: short ("/.Main") when the class is in the package. */
  static String component(String pkg, String cls) {
    return pkg + "/" + (cls.startsWith(pkg + ".") ? cls.substring(pkg.length()) : cls);
  }

  private static String hash(Object o) {
    return Integer.toHexString(o.hashCode());  // stable keys only (strings, ids): the same thing keeps its id across dumps
  }

  private static String record(String pkg, String cls, int hash) {
    return "ActivityRecord{" + Integer.toHexString(hash) + " u0 " + component(pkg, cls) + " t" + AppTasks.id() + "}";
  }

  /** The stack's entries as {class, state} from the top. */
  private static List<String[]> entries() throws InterruptedException {
    String line = AdbShell.control("stack");
    List<String[]> out = new ArrayList<>();
    if (line.equals("none") || line.startsWith("error")) return out;
    for (String e : line.split("; ")) {
      int eq = e.lastIndexOf('=');
      if (eq > 0) out.add(new String[] {e.substring(0, eq), e.substring(eq + 1)});
    }
    return out;
  }

  private static String state(String s) {
    return switch (s) {
      case "resumed" -> "RESUMED";
      case "stopped" -> "STOPPED";
      case "finishing" -> "FINISHING";
      default -> "PAUSED";
    };
  }

  /** dumpsys display: the one display, its rotation and its rate, under the names scripts grep for. */
  static String display(Application app) {
    android.view.Display d = app.getSystemService(android.view.WindowManager.class).getDefaultDisplay();
    android.util.DisplayMetrics m = app.getResources().getDisplayMetrics();
    return "DISPLAY MANAGER (dumpsys display)\n\nDisplay Devices: size=1\n"
        + "  mActiveModeId=1\n  mActiveRenderFrameRate=" + d.getRefreshRate() + "\n"
        + "  mCurrentOrientation=" + d.getRotation() + "\n\nLogical Displays: size=1\n  Display 0:\n    mDisplayId=0\n"
        + "    mBaseDisplayInfo=DisplayInfo{\"" + d.getName() + "\", displayId 0, real " + m.widthPixels + " x " + m.heightPixels
        + ", rotation " + d.getRotation() + ", density " + m.densityDpi + "}\n";
  }

  /** dumpsys gfxinfo: the frames of every window together ({@link FrameTimes}); `framestats` has no row per frame here. */
  static String graphics(Application app, String pkg) {
    float rate = app.getSystemService(android.view.WindowManager.class).getDefaultDisplay().getRefreshRate();
    long uptime = SystemClock.uptimeMillis();
    return "Applications Graphics Acceleration Info:\nUptime: " + uptime + " Realtime: " + SystemClock.elapsedRealtime()
        + "\n\n** Graphics info for pid " + ProcessHandle.current().pid() + " [" + pkg + "] **\n\n" + FrameTimes.summary(uptime, rate) + "\n";
  }

  /** dumpsys meminfo: this process as `stats` counts it ({@link Footprint}), so the JVM and the framework are in it. */
  static String memory(String pkg) {
    Runtime rt = Runtime.getRuntime();
    long total = Footprint.bytes() >> 10;
    long java = rt.totalMemory() - rt.freeMemory() >> 10;
    if (total <= 0) total = java;
    return "Applications Memory Usage (in Kilobytes):\nUptime: " + SystemClock.uptimeMillis() + " Realtime: " + SystemClock.elapsedRealtime()
        + "\n\n** MEMINFO in pid " + ProcessHandle.current().pid() + " [" + pkg + "] **\n\n App Summary\n"
        + String.format(Locale.ROOT, "%29s\n%29s\n", "Pss(KB)", "------")
        + String.format(Locale.ROOT, "%20s %8d\n%20s %8d\n\n%20s %8d\n", "Java Heap:", java, "Private Other:", Math.max(0, total - java), "TOTAL PSS:", total);
  }

  /** dumpsys activity activities | top. */
  static String activities(String pkg, boolean top) throws InterruptedException {
    List<String[]> st = entries();
    StringBuilder b = new StringBuilder();
    long pid = ProcessHandle.current().pid();
    String resumed = null;
    for (int i = 0; i < st.size(); i++) {
      if (st.get(i)[1].equals("resumed")) {
        resumed = record(pkg, st.get(i)[0], st.get(i)[0].hashCode());
        break;
      }
    }
    boolean visible = !st.isEmpty() && !st.get(0)[1].equals("stopped");  // Home and lock stop every activity
    if (top) {
      if (!st.isEmpty()) {
        b.append("TASK ").append(pkg).append(" id=").append(AppTasks.id()).append(" userId=0\n");
        b.append("  ACTIVITY ").append(component(pkg, st.get(0)[0])).append(' ').append(Integer.toHexString(st.get(0)[0].hashCode()))
            .append(" pid=").append(pid).append('\n');
      }
    } else {
      b.append("ACTIVITY MANAGER ACTIVITIES (dumpsys activity activities)\n");
      b.append("Display #0 (activities from top to bottom):\n");
      if (!st.isEmpty()) {
        b.append("  * Task{").append(Integer.toHexString(pkg.hashCode())).append(" #").append(AppTasks.id()).append(" type=standard A=").append(UID).append(':').append(pkg)
            .append(" U=0 visible=" + visible + " mode=fullscreen translucent=false sz=").append(st.size()).append("}\n");
        for (int i = 0; i < st.size(); i++) {
          String[] e = st.get(i);
          b.append("    * Hist  #").append(st.size() - 1 - i).append(": ").append(record(pkg, e[0], e[0].hashCode())).append('\n');
          b.append("        packageName=").append(pkg).append(" processName=").append(pkg).append('\n');
          b.append("        launchedFromUid=2000 launchedFromPackage=com.android.shell userId=0\n");
          b.append("        state=").append(state(e[1])).append(" stopped=").append(e[1].equals("stopped")).append(" delayedResume=false\n");
        }
      }
    }
    // None resumed (the app is in the background): a device prints null.
    b.append("  mResumedActivity: ").append(resumed).append('\n');
    b.append("  ResumedActivity: ").append(resumed).append('\n');
    b.append("  topResumedActivity=").append(resumed).append('\n');
    return b.toString();
  }

  /** dumpsys window [windows]: the app's windows as `windows` lists them, then the focus lines. */
  static String windows(String pkg) throws InterruptedException {
    List<String[]> st = entries();
    String act = st.isEmpty() ? null : st.get(0)[0];
    StringBuilder b = new StringBuilder("WINDOW MANAGER WINDOWS (dumpsys window windows)\n");
    List<String> lines = new ArrayList<>(List.of(AdbShell.control("windows").split("; ")));
    java.util.Collections.reverse(lines);  // a device lists the top window first
    String focused = null;
    String resumed = null;
    int n = 0;
    for (String w : lines) {
      java.util.regex.Matcher m = java.util.regex.Pattern.compile("(\\S+?)@(-?\\d+),(-?\\d+) (\\d+)x(\\d+)(.*)").matcher(w.strip());
      if (!m.matches()) continue;
      String rest = m.group(6);
      java.util.regex.Matcher owner = java.util.regex.Pattern.compile(" (\\S+)\\{[^}]*\\}\\s*$").matcher(rest);
      String name = owner.find() ? owner.group(1) : act;
      if (name == null) name = m.group(1);
      String title = name.startsWith(".") ? pkg + "/" + pkg + name : name.contains(".") ? pkg + "/" + name : pkg + "/" + m.group(1);
      int x = Integer.parseInt(m.group(2));
      int y = Integer.parseInt(m.group(3));
      int wd = Integer.parseInt(m.group(4));
      int ht = Integer.parseInt(m.group(5));
      boolean visible = !rest.contains(" invisible") && !rest.contains(" gone");
      String win = "Window{" + Integer.toHexString(title.hashCode()) + " u0 " + title + "}";
      b.append("  Window #").append(n++).append(' ').append(win).append(":\n");
      b.append("    mDisplayId=0 rootTaskId=1 mSession=Session{").append(hash(title)).append(" ").append(ProcessHandle.current().pid()).append(":u0a")
          .append(UID - 10000).append("} mClient=android.view.ViewRootImpl$W@").append(hash(title + w)).append('\n');
      b.append("    mOwnerUid=").append(UID).append(" mShowToOwnerOnly=true package=").append(pkg).append(" appop=NONE\n");
      b.append("    mAttrs=WM.LayoutParams{(0,0)(fillxfill) sim={adjust=pan} ty=BASE_APPLICATION fmt=TRANSLUCENT wanim=0x1030001}\n");
      b.append("    Requested w=").append(wd).append(" h=").append(ht).append(" mLayoutSeq=1\n");
      b.append("    mHasSurface=").append(visible).append(" isReadyForDisplay()=").append(visible).append(" mWindowRemovalAllowed=false\n");
      b.append("    mFrame=[").append(x).append(',').append(y).append("][").append(x + wd).append(',').append(y + ht).append("]\n");
      if (rest.contains(" focused") && focused == null) focused = win;
      if (rest.contains("{resumed") && resumed == null) resumed = win;  // no window focus when the window is hidden (headless)
    }
    if (focused == null) focused = resumed;
    if (focused != null) b.append("  mCurrentFocus=").append(focused).append('\n');
    else if (act != null) b.append("  mCurrentFocus=null\n");
    // Not a stopped one: behind the home or lock screen a device names the launcher, and tools take this for the app in front.
    boolean front = act != null && !st.get(0)[1].equals("stopped");
    if (act != null) b.append("  mFocusedApp=").append(front ? record(pkg, act, act.hashCode()) : "null").append('\n');
    return b.toString();
  }

  /** dumpsys package [PKG]: the app or an installed adb companion. */
  static String pkg(String name, Application app) {
    String pkg = app.getPackageName();
    if (name != null && !name.equals(pkg)) {
      Packages.Installed p = Packages.get(name);
      if (p == null) return "Unable to find package: " + name + "\n";
      return "  Package [" + name + "] (" + hash(name) + "):\n    versionCode=" + p.versionCode()
          + "\n    versionName=" + p.versionName() + "\n";
    }
    PackageManager pm = app.getPackageManager();
    PackageInfo pi;
    try {
      pi = pm.getPackageInfo(pkg, PackageManager.GET_PERMISSIONS);
    } catch (PackageManager.NameNotFoundException e) {
      return "Unable to find package: " + pkg + "\n";
    }
    ApplicationInfo ai = pi.applicationInfo;
    StringBuilder b = new StringBuilder();
    if (name == null) b.append("Packages:\n");
    b.append("  Package [").append(pkg).append("] (").append(hash(pkg)).append("):\n");
    b.append("    userId=").append(UID).append('\n');
    b.append("    pkg=Package{").append(hash(pkg)).append(' ').append(pkg).append("}\n");
    b.append("    codePath=").append(ai == null ? "" : String.valueOf(ai.sourceDir)).append('\n');
    b.append("    versionCode=").append(pi.getLongVersionCode()).append(" minSdk=").append(ai == null ? 0 : ai.minSdkVersion)
        .append(" targetSdk=").append(ai == null ? 0 : ai.targetSdkVersion).append('\n');
    b.append("    versionName=").append(pi.versionName).append('\n');
    List<String> flags = new ArrayList<>();
    if (ai != null) {
      if ((ai.flags & ApplicationInfo.FLAG_DEBUGGABLE) != 0) flags.add("DEBUGGABLE");
      if ((ai.flags & ApplicationInfo.FLAG_HAS_CODE) != 0) flags.add("HAS_CODE");
      if ((ai.flags & ApplicationInfo.FLAG_ALLOW_CLEAR_USER_DATA) != 0) flags.add("ALLOW_CLEAR_USER_DATA");
      if ((ai.flags & ApplicationInfo.FLAG_ALLOW_BACKUP) != 0) flags.add("ALLOW_BACKUP");
    }
    b.append("    flags=[ ").append(String.join(" ", flags)).append(" ]\n");
    b.append("    firstInstallTime=").append(time(pi.firstInstallTime)).append('\n');
    b.append("    lastUpdateTime=").append(time(pi.lastUpdateTime)).append('\n');
    String[] req = pi.requestedPermissions == null ? new String[0] : pi.requestedPermissions;
    b.append("    requested permissions:\n");
    for (String p : req) b.append("      ").append(p).append('\n');
    b.append("    install permissions:\n");
    List<String> runtime = new ArrayList<>();
    for (String p : req) {
      boolean granted = app.checkSelfPermission(p) == PackageManager.PERMISSION_GRANTED;
      if (isRuntime(pm, p)) runtime.add("        " + p + ": granted=" + granted + ", flags=[ ]\n");
      else b.append("      ").append(p).append(": granted=").append(granted).append('\n');
    }
    b.append("    User 0: ceDataInode=0 installed=true hidden=false suspended=false distractionFlags=0 stopped=false notLaunched=false enabled=0\n");
    b.append("      runtime permissions:\n");
    for (String r : runtime) b.append(r);
    return b.toString();
  }

  private static boolean isRuntime(PackageManager pm, String p) {
    try {
      return (pm.getPermissionInfo(p, 0).getProtection() & android.content.pm.PermissionInfo.PROTECTION_DANGEROUS) != 0;
    } catch (PackageManager.NameNotFoundException | RuntimeException e) {
      return false;
    }
  }

  private static String time(long ms) {
    return DateTimeFormatter.ofPattern("yyyy-MM-dd HH:mm:ss", Locale.ROOT).format(Instant.ofEpochMilli(ms).atZone(ZoneId.systemDefault()));
  }

  /** dumpsys alarm: what the alarm manager holds, one batch per alarm. */
  static String alarms(Application app, String pkg) {
    android.app.AlarmManager am = app.getSystemService(android.app.AlarmManager.class);
    List<ShadowAlarmManager.ScheduledAlarm> all = shadowOf(am).getScheduledAlarms();
    long wall = System.currentTimeMillis();
    long elapsed = SystemClock.elapsedRealtime();
    StringBuilder b = new StringBuilder("Current Alarm Manager state:\n");
    b.append("  nowRTC=").append(wall).append("=").append(time(wall)).append(" nowELAPSED=").append(elapsed).append('\n');
    b.append("  Pending alarm batches: ").append(all.size()).append('\n');
    int i = 0;
    for (ShadowAlarmManager.ScheduledAlarm s : all) {
      boolean rtc = s.getType() <= 1;
      long when = s.getTriggerAtMs();
      long whenElapsed = rtc ? elapsed + (when - wall) : when;
      b.append("  Batch{").append(hash(s.getType() + ":" + s.getTriggerAtMs())).append(" num=1 start=").append(whenElapsed).append(" end=").append(whenElapsed).append(" flgs=0x0}:\n");
      String type = ALARM_TYPES[Math.max(0, Math.min(3, s.getType()))];
      b.append("    ").append(type).append(" #").append(i++).append(": Alarm{").append(hash(s.getType() + ":" + s.getTriggerAtMs())).append(" type ").append(s.getType())
          .append(" origWhen ").append(when).append(" whenElapsed ").append(whenElapsed).append(" package ").append(pkg).append("}\n");
      b.append("      tag=*alarm*:").append(s.getTag() == null ? pkg : s.getTag()).append(" type=").append(s.getType()).append(" origWhen=").append(when)
          .append(" window=").append(s.getWindowLengthMs()).append(" repeatInterval=").append(Math.max(0, s.getIntervalMs()))
          .append(" count=0 flags=0x").append(Integer.toHexString(s.isAllowWhileIdle() ? 4 : 0)).append('\n');
      if (s.operation != null) b.append("      operation=").append(s.operation).append('\n');
    }
    return b.toString();
  }

  /** Two jobs can have one number, in namespaces of their own. */
  private static BackgroundWork.JobKey key(ShadowSimJobScheduler.PendingJob pj) {
    return new BackgroundWork.JobKey(pj.pkg(), pj.namespace(), pj.job().getId());
  }

  /** dumpsys jobscheduler: the registered jobs; running is those BackgroundWork has started. */
  static String jobs(Application app, java.util.Set<BackgroundWork.JobKey> running) {
    List<ShadowSimJobScheduler.PendingJob> all = ShadowSimJobScheduler.allPendingJobs();
    StringBuilder b = new StringBuilder("Current JobScheduler state:\n\n");
    b.append("Registered jobs:\n");
    for (ShadowSimJobScheduler.PendingJob pj : all) {
      JobInfo j = pj.job();
      String jobPkg = pj.pkg();
      int jobUid = DesktopIpc.active ? DesktopIpc.uidOf(jobPkg) : UID;
      if (jobUid < 10000) jobUid = UID;
      String svc = component(jobPkg, j.getService().getClassName());
      b.append("  JOB #u0a").append(jobUid - 10000).append('/').append(j.getId()).append(": ").append(hash("job" + j.getId())).append(' ').append(svc).append('\n');
      b.append("    u0a").append(jobUid - 10000).append(" tag=*job*/").append(svc).append('\n');
      b.append("    Source: uid=u0a").append(jobUid - 10000).append(" user=0 pkg=").append(jobPkg).append('\n');
      b.append("    JobInfo:\n");
      b.append("      Service: ").append(svc).append('\n');
      if (pj.namespace() != null) b.append("      Namespace: ").append(pj.namespace()).append('\n');
      if (j.isPeriodic()) b.append("      PERIODIC: interval=").append(j.getIntervalMillis()).append("ms flex=").append(j.getFlexMillis()).append("ms\n");
      b.append("      Requires: charging=").append(j.isRequireCharging()).append(" batteryNotLow=").append(j.isRequireBatteryNotLow())
          .append(" deviceIdle=").append(j.isRequireDeviceIdle()).append('\n');
      if (j.getMinLatencyMillis() > 0) b.append("      Minimum latency: ").append(j.getMinLatencyMillis()).append("ms\n");
      if (j.getMaxExecutionDelayMillis() > 0) b.append("      Max execution delay: ").append(j.getMaxExecutionDelayMillis()).append("ms\n");
      b.append("      Network type: ").append(j.getNetworkType()).append('\n');
      b.append("      Backoff: policy=").append(j.getBackoffPolicy()).append(" initial=").append(j.getInitialBackoffMillis()).append("ms\n");
      b.append("      Has early constraint: ").append(j.hasEarlyConstraint()).append('\n');
      b.append("      Has late constraint: ").append(j.hasLateConstraint()).append('\n');
      b.append("    Required constraints:").append(j.isRequireCharging() ? " CHARGING" : "").append(j.isRequireDeviceIdle() ? " IDLE" : "").append('\n');
      b.append("    Tracking:").append(running.contains(key(pj)) ? " RUNNING" : "").append('\n');
    }
    b.append('\n').append("Active jobs:\n");
    for (ShadowSimJobScheduler.PendingJob pj : all) {
      JobInfo j = pj.job();
      if (running.contains(key(pj))) {
        String jobPkg = pj.pkg();
        int jobUid = DesktopIpc.active ? DesktopIpc.uidOf(jobPkg) : UID;
        if (jobUid < 10000) jobUid = UID;
        b.append("  JOB #u0a").append(jobUid - 10000).append('/').append(j.getId()).append(": ").append(hash("job" + j.getId())).append(' ')
            .append(component(jobPkg, j.getService().getClassName())).append('\n');
      }
    }
    return b.toString();
  }

  /** dumpsys notification: NotificationRecord entries for the active notifications. */
  static String notifications(Application app, String pkg) {
    NotificationManager nm = app.getSystemService(NotificationManager.class);
    StatusBarNotification[] all = nm.getActiveNotifications();
    StringBuilder b = new StringBuilder("Current Notification Manager state:\n");
    b.append("  Notification List:\n");
    for (StatusBarNotification sbn : all) {
      Notification n = sbn.getNotification();
      android.app.NotificationChannel ch = n.getChannelId() == null ? null : nm.getNotificationChannel(n.getChannelId());
      int importance = ch != null ? ch.getImportance() : 3;
      b.append("    NotificationRecord(0x").append(hash(sbn.getKey())).append(": pkg=").append(pkg).append(" user=UserHandle{0} id=").append(sbn.getId())
          .append(" tag=").append(sbn.getTag()).append(" importance=").append(importance).append(" key=").append(sbn.getKey())
          .append(": Notification(channel=").append(n.getChannelId()).append(" pri=").append(n.priority).append(" contentView=null vibrate=null sound=null defaults=0x")
          .append(Integer.toHexString(n.defaults)).append(" flags=0x").append(Integer.toHexString(n.flags)).append(" color=0x")
          .append(String.format("%08x", n.color)).append(" vis=PRIVATE))\n");
      b.append("      uid=").append(sbn.getUid()).append(" userId=0\n");
      b.append("      opPkg=").append(pkg).append('\n');
      b.append("      icon=").append(n.getSmallIcon()).append('\n');
      b.append("      flags=0x").append(Integer.toHexString(n.flags)).append('\n');
      b.append("      extras={\n");
      Bundle x = n.extras;
      if (x != null) {
        for (String k : new java.util.TreeSet<>(x.keySet())) {
          Object v = x.get(k);
          b.append("        ").append(k).append("=").append(v == null ? "null" : v.getClass().getSimpleName() + " (" + String.valueOf(v).replace("\n", "\\n") + ")").append('\n');
        }
      }
      b.append("      }\n");
      b.append("      postTime=").append(sbn.getPostTime()).append('\n');
    }
    b.append("  mEnabled=true\n");
    return b.toString();
  }
}

package dev.apksim;

import android.os.Process;
import android.os.SystemClock;
import org.robolectric.annotation.Implementation;
import org.robolectric.annotation.Implements;
import org.robolectric.shadows.ShadowProcess;

/**
 * android.os.Process as the app's own process is: its pid is this process's (as getpid() in native code says; Robolectric's
 * is 0), its start times are the launch's, and its CPU time is what the process has used.
 */
@Implements(Process.class)
public class ShadowSimProcess extends ShadowProcess {
  private static volatile String startingProcessName;

  /** Process name seeded before any app code runs, used by {@link ShadowSimActivityThread} before {@code mBoundApplication} exists. */
  static String startingProcessName() {
    return startingProcessName;
  }

  static void resetSim() {
    startingProcessName = null;
  }

  /**
   * Before the Application is made, at each launch and each test's setup: after a reset (a standby's, the last test's),
   * which puts them back to 0, and before the first permission is granted, as Robolectric keeps those by pid.
   * The process has its name (Process.myProcessName, Application.getProcessName, ActivityThread, /proc) before any code
   * of the app's runs: its Application's static initializer and constructor, and its AppComponentFactory.
   * ShadowSimActivityThread and ShadowSimApplication.callAttach keep the bound application in step with the installed package.
   */
  static void starting(org.robolectric.manifest.AndroidManifest manifest) {
    // Seed before Process.setStartTimes, while the app has not posted any deadlines.
    if (HostOs.MAC && Boolean.getBoolean("apksim.nativeUptime") && !TestActivities.testRun()) NativeUptime.seed();
    ShadowProcess.setPid((int) ProcessHandle.current().pid());
    long elapsed = SystemClock.elapsedRealtime();
    long uptime = SystemClock.uptimeMillis();
    Process.setStartTimes(elapsed, uptime, elapsed, uptime);
    startingProcessName = null;
    String pkg = manifest == null ? null : manifest.getPackageName();
    if (pkg == null || pkg.isEmpty()) return;
    String name = manifest.getProcessName();
    if (name == null || name.isEmpty()) name = pkg;
    if (name.startsWith(":")) name = pkg + name;
    if (AppProcesses.on) {
      if (AppProcesses.uid() >= 0) ShadowProcess.setUid(AppProcesses.uid());
      name = AppProcesses.name(name);
    }
    startingProcessName = name;
    ShadowProcess.setProcessName(name);
    DevicePaths.processStarts(name);
  }

  /**
   * The calling thread's id: the kernel's, as Os.gettid and native code's gettid give it and /proc/self/task lists it
   * ({@link DevicePaths#threadId}). Robolectric's is the number Java gave the thread, which nothing else knows.
   */
  @Implementation
  protected static int myTid() {
    int tid = DevicePaths.threadId();
    return tid != 0 ? tid : (int) Thread.currentThread().threadId();
  }

  /** Robolectric keeps priorities by thread id, and asks its own myTid for the calling thread's. */
  @Implementation
  protected static void setThreadPriority(int priority) {
    setThreadPriority(myTid(), priority);
  }

  /** One outside -20 to 19 is the nearest there is, as the kernel takes it (THREAD_PRIORITY_LOWEST + LESS_FAVORABLE is 20): Robolectric's throws. */
  @Implementation
  protected static void setThreadPriority(int tid, int priority) {
    ShadowProcess.setThreadPriority(tid == 0 ? myTid() : tid, Math.max(-20, Math.min(19, priority)));
  }

  @Implementation
  protected static int getThreadPriority(int tid) {
    return ShadowProcess.getThreadPriority(tid == 0 ? myTid() : tid);
  }

  /**
   * The process's CPU time. It includes the JVM's start, and a warm launch's its standby's: what an app measures with it
   * is the difference between two readings.
   */
  @Implementation
  protected static long getElapsedCpuTime() {
    return ProcessHandle.current().info().totalCpuDuration().map(java.time.Duration::toMillis).orElse(0L);
  }
}

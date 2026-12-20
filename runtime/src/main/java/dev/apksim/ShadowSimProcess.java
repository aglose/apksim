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
  /**
   * Before the Application is made, at each launch and each test's setup: after a reset (a standby's, the last test's),
   * which puts them back to 0, and before the first permission is granted, as Robolectric keeps those by pid.
   */
  static void starting() {
    ShadowProcess.setPid((int) ProcessHandle.current().pid());
    long elapsed = SystemClock.elapsedRealtime();
    long uptime = SystemClock.uptimeMillis();
    Process.setStartTimes(elapsed, uptime, elapsed, uptime);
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

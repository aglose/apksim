package dev.apksim.processes;

import android.app.job.JobParameters;
import android.app.job.JobService;
import android.os.Process;

/** A job of the default process's that runs in {@code :remote}: it says where, and ends a little later. */
public class RemoteJob extends JobService {
  static volatile String ran = "none";
  private static final java.util.concurrent.atomic.AtomicInteger runs = new java.util.concurrent.atomic.AtomicInteger();

  @Override
  public boolean onStartJob(JobParameters p) {
    String text = p.getExtras().getString("text");
    ran = App.getProcessName() + " " + text + " " + runs.incrementAndGet();
    if ("fails once".equals(text) && !getFileStreamPath("failed").exists()) {
      try {
        getFileStreamPath("failed").createNewFile();
      } catch (java.io.IOException e) {
        ran = e.toString();
      }
      throw new IllegalStateException("as asked");
    }
    if ("ends its process".equals(text)) {
      java.io.File before = getFileStreamPath("ended");
      try {
        if (before.createNewFile()) Process.killProcess(Process.myPid());
      } catch (java.io.IOException e) {
        ran = e.toString();
      }
      before.delete();
    }
    new Thread(() -> {
      if ("slow".equals(text)) android.os.SystemClock.sleep(1000);
      if ("holds".equals(text)) android.os.SystemClock.sleep(8000);
      jobFinished(p, false);
      if ("ends after".equals(text)) Process.killProcess(Process.myPid());
    }).start();
    return true;
  }

  @Override public boolean onStopJob(JobParameters p) { return false; }
}

package dev.apksim.processes;

import android.app.job.JobParameters;
import android.app.job.JobService;
import android.app.job.JobWorkItem;
import android.os.Process;

/** A job of the default process's that runs in {@code :remote}: it says where, and ends a little later. */
public class RemoteJob extends JobService {
  static volatile String ran = "none";
  static volatile String events = "";
  private boolean observed;
  private static boolean retrying;
  private static final java.util.concurrent.atomic.AtomicInteger runs = new java.util.concurrent.atomic.AtomicInteger();

  @Override
  public boolean onStartJob(JobParameters p) {
    String text = p.getExtras().getString("text");
    ran = App.getProcessName() + " " + text + " " + runs.incrementAndGet();
    if ("content".equals(text)) {
      events = java.util.Arrays.toString(p.getTriggeredContentUris()) + " "
          + java.util.Arrays.toString(p.getTriggeredContentAuthorities()) + " " + p.isOverrideDeadlineExpired();
      return false;
    }
    if ("deadline".equals(text)) {
      events = "expired " + p.isOverrideDeadlineExpired();
      return false;
    }
    if ("connectivity".equals(text) && retrying) {
      events += " retry " + java.util.Arrays.toString(p.getTriggeredContentUris());
      return false;
    }
    if ("original".equals(text) || "replacement".equals(text) || "connectivity".equals(text)) {
      observed = true;
      events += " start " + text;
      return true;
    }
    if ("work".equals(text)) {
      new Thread(() -> drain(p)).start();
      return true;
    }
    if ("takes one".equals(text)) {
      new Thread(() -> takeOne(p)).start();
      return true;
    }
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

  static final java.util.concurrent.Semaphore finish = new java.util.concurrent.Semaphore(0);

  /** Completes one item and finishes when asked, whatever is left. */
  private void takeOne(JobParameters p) {
    JobWorkItem item = p.dequeueWork();
    deliveries += " " + (item == null ? "none" : item.getIntent().getAction());
    if (item != null) p.completeWork(item);
    finish.acquireUninterruptibly();
    jobFinished(p, false);
  }

  static final java.util.concurrent.CountDownLatch added = new java.util.concurrent.CountDownLatch(1);
  static volatile String deliveries = "";
  private static JobWorkItem previous;

  private void drain(JobParameters p) {
    try {
      deliveries += " start";
      JobWorkItem item;
      while ((item = p.dequeueWork()) != null) {
        String action = item.getIntent().getAction();
        deliveries += " " + action + item.getIntent().getIntExtra("value", -1) + "/" + item.getDeliveryCount();
        if ("retry".equals(action) && item.getDeliveryCount() == 1) {
          previous = item;
          if (p.dequeueWork() != null) throw new AssertionError("unexpected work");
          deliveries += " waiting";
          if (!added.await(15, java.util.concurrent.TimeUnit.SECONDS)) throw new AssertionError("no more work");
          continue;
        }
        if ("retry".equals(action) && previous != null) {
          try {
            p.completeWork(previous);
            throw new AssertionError("completed a previous delivery");
          } catch (IllegalArgumentException expected) { }
          previous = null;
        }
        p.completeWork(item);
        try {
          p.completeWork(item);
          throw new AssertionError("completed twice");
        } catch (IllegalArgumentException expected) { }
        if ("late".equals(action)) {
          jobFinished(p, true); // retry the unfinished first item before work still in the queue
          return;
        }
      }
    } catch (Throwable t) {
      deliveries += " failed " + t;
      jobFinished(p, false);
    }
  }

  @Override public boolean onStopJob(JobParameters p) {
    if (!observed) return false;
    retrying = p.getStopReason() == JobParameters.STOP_REASON_CONSTRAINT_CONNECTIVITY;
    events += " stop " + p.getExtras().getString("text") + "/" + p.getStopReason();
    return true;
  }

  @Override public void onDestroy() {
    if (observed) events += " destroyed";
    super.onDestroy();
  }
}

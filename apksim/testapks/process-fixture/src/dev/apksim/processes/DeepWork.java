package dev.apksim.processes;

import android.app.Notification;
import android.app.NotificationChannel;
import android.app.NotificationChannelGroup;
import android.app.NotificationManager;
import android.app.job.JobInfo;
import android.app.job.JobScheduler;
import android.app.job.JobWorkItem;
import android.content.ComponentName;
import android.content.Intent;
import android.os.PersistableBundle;

/** A late process gets the current posts. A remote JobService drains the scheduling process's queue. */
public class DeepWork extends Deep {
  private IRemote bind(Class<?> service) throws Exception {
    Link link = new Link();
    bindService(new Intent(this, service), link, BIND_AUTO_CREATE);
    return IRemote.Stub.asInterface(link.binder());
  }

  private JobWorkItem item(String action, int value) {
    return new JobWorkItem(new Intent(action).putExtra("value", value));
  }

  private boolean finished(JobScheduler jobs) throws InterruptedException {
    for (int i = 0; i < 500 && jobs.getPendingJob(42) != null; i++) Thread.sleep(50);
    return jobs.getPendingJob(42) == null;
  }

  private JobInfo.Builder job(String text) {
    PersistableBundle extras = new PersistableBundle();
    extras.putString("text", text);
    return new JobInfo.Builder(42, new ComponentName(this, RemoteJob.class)).setExtras(extras);
  }

  private void events(IRemote remote, String label, String expected) {
    same(label, expected, () -> {
      String seen = "";
      for (int i = 0; i < 150; i++) {
        seen = remote.ask("job events");
        if (seen.equals(expected)) break;
        Thread.sleep(50);
      }
      return seen;
    });
  }

  @Override void checks() throws Exception {
    NotificationManager manager = getSystemService(NotificationManager.class);
    manager.createNotificationChannelGroup(new NotificationChannelGroup("group", "Group"));
    for (String id : new String[]{"gone", "grouped", "keep"}) {
      NotificationChannel channel = new NotificationChannel(id, id, NotificationManager.IMPORTANCE_LOW);
      if (id.equals("grouped")) channel.setGroup("group");
      manager.createNotificationChannel(channel);
      manager.notify(id, 7, new Notification.Builder(this, id).setSmallIcon(android.R.drawable.ic_media_play)
          .setContentTitle(id).build());
    }
    same("each channel has a post", "[7 gone, 7 grouped, 7 keep]", () -> RemoteService.notifications(this));
    manager.deleteNotificationChannel("gone");
    manager.deleteNotificationChannelGroup("group");
    IRemote third = bind(ThirdService.class);
    same("a new process sees only the surviving post at startup", "[7 keep]", () -> third.ask("notifications at start"));

    IRemote remote = bind(RemoteService.class);
    JobScheduler jobs = getSystemService(JobScheduler.class).forNamespace("work");
    JobInfo info = job("work").setBackoffCriteria(10_000, JobInfo.BACKOFF_POLICY_LINEAR).build();
    jobs.enqueue(info, item("retry", 1));
    String first = " start retry1/1 waiting";
    same("the first delivery stays active while the queue is empty", first, () -> {
      String seen = "";
      for (int i = 0; i < 100; i++) {
        seen = remote.ask("deliveries");
        if (seen.endsWith(" waiting") || seen.contains("failed") || seen.length() > first.length()) break;
        Thread.sleep(50);
      }
      return seen;
    });
    if (!first.equals(remote.ask("deliveries"))) {
      jobs.cancel(42);
      return;
    }
    jobs.enqueue(info, item("late", 2));
    jobs.enqueue(info, item("last", 3));
    remote.ask("added");
    same("draining the queue ends the job", true, () -> finished(jobs));
    String retried = first + " late2/1 start retry1/2 last3/1";
    same("same run sees late work, retry delivers only unfinished work in order", retried, () -> remote.ask("deliveries"));

    jobs.enqueue(info, item("once", 4));
    same("a new job with the same id completes", true, () -> finished(jobs));
    same("successful work runs once", retried + " start once4/1", () -> remote.ask("deliveries"));

    String uri = "content://dev.apksim.processes.changes/job";
    jobs.schedule(job("content").addTriggerContentUri(new JobInfo.TriggerContentUri(android.net.Uri.parse(uri), 0)).build());
    App.notifyChange(this, "job");
    same("a triggered remote job finishes", true, () -> finished(jobs));
    events(remote, "the triggering URI and authority reach the service", "[" + uri + "] [dev.apksim.processes.changes] false");

    jobs.schedule(job("deadline").setRequiresDeviceIdle(true).setOverrideDeadline(50).build());
    same("a deadline overrides idle in another process", true, () -> finished(jobs));
    events(remote, "the remote service sees deadline expiry", "expired true");

    jobs.schedule(job("original").build());
    String original = "expired true start original";
    events(remote, "the job starts before replacement", original);
    jobs.schedule(job("replacement").build());
    String replaced = original + " stop original/1 destroyed start replacement";
    events(remote, "replacement stops only the original run", replaced);
    jobs.cancel(42);
    String cancelled = replaced + " stop replacement/1 destroyed";
    events(remote, "cancellation stops and releases the replacement", cancelled);
    same("a requested retry cannot revive a cancelled job", true, () -> jobs.getPendingJob(42) == null);

    jobs.schedule(job("connectivity").setRequiredNetworkType(JobInfo.NETWORK_TYPE_ANY)
        .addTriggerContentUri(new JobInfo.TriggerContentUri(android.net.Uri.parse(uri), 0))
        .setBackoffCriteria(10_000, JobInfo.BACKOFF_POLICY_LINEAR).build());
    App.notifyChange(this, "job");
    String online = cancelled + " start connectivity";
    events(remote, "network job ready for disconnect", online);
    events(remote, "connectivity loss stops and releases the service", online + " stop connectivity/7 destroyed");
    same("the service requested a retry when disconnected", true, () -> {
      for (int i = 0; i < 150 && jobs.getPendingJobReason(42) == JobScheduler.PENDING_JOB_REASON_EXECUTING; i++) Thread.sleep(50);
      return jobs.getPendingJobReason(42) == JobScheduler.PENDING_JOB_REASON_CONSTRAINT_CONNECTIVITY;
    });
    same("reconnection retries without another content change", true, () -> finished(jobs));
    events(remote, "the retry has the original trigger", online + " stop connectivity/7 destroyed retry [" + uri + "]");
    jobs.cancel(42);
  }
}

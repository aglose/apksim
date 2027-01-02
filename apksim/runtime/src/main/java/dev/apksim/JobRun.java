package dev.apksim;

import static org.robolectric.Shadows.shadowOf;

import android.app.Notification;
import android.app.Service;
import android.app.job.IJobCallback;
import android.app.job.IJobService;
import android.app.job.JobInfo;
import android.app.job.JobParameters;
import android.app.job.JobService;
import android.app.job.JobWorkItem;
import android.content.Intent;
import android.os.IBinder;
import android.os.RemoteException;
import org.robolectric.android.controller.ServiceController;

/**
 * One run of a job, JobServiceContext's part: the callback its JobParameters carry. A JobService is called directly. Any
 * other service is started through the binder its onBind returns, all a device's scheduler ever uses: androidx's
 * JobIntentService is a plain Service with a JobServiceEngine. The engine calls back from the app's worker threads.
 *
 * <p>The job ends when the app says so (jobFinished, onStartJob answering false), or when it asks for more work, there is
 * none, and all it took is completed.
 */
final class JobRun extends IJobCallback.Stub {
  final ServiceController<? extends Service> service;
  private final int id;
  final ShadowSimJobScheduler.Work work;
  private volatile boolean finished;
  private JobParameters params;
  private IJobService remote;
  AppProcesses.JobQueue queue;

  JobRun(int id, ShadowSimJobScheduler.Work work, ServiceController<? extends Service> service) {
    this.id = id;
    this.work = work;
    this.service = service;
    work.run = this;
  }

  /** On the main thread, the service created. */
  void start(JobInfo j, String namespace) {
    try {
      startService(j, namespace);
    } catch (RemoteException e) {
      throw new IllegalStateException(e);
    }
  }

  void stop() {
    if (service.get() instanceof JobService s) s.onStopJob(params);
    else if (remote != null) {
      try {
        remote.stopJob(params);
      } catch (RemoteException ignored) {
        // The service is going away.
      }
    }
  }

  private void startService(JobInfo j, String namespace) throws RemoteException {
    params = new JobParameters(this, namespace, id, j.getExtras(), j.getTransientExtras(), j.getClipData(), 0, false,
        j.isExpedited(), j.isUserInitiated(), null, null, null);
    if (service.get() instanceof JobService s) {
      if (!s.onStartJob(params)) finish();
      return;
    }
    IBinder binder = service.get().onBind(new Intent().setComponent(j.getService()));
    if (binder == null) throw new IllegalStateException("onBind of " + j.getService().getShortClassName() + " returned null");
    remote = IJobService.Stub.asInterface(binder);
    remote.startJob(params);
  }

  boolean isFinished() {
    return finished || work.drained || service.get() instanceof JobService s && shadowOf(s).getIsJobFinished();  // Robolectric keeps its jobFinished
  }

  void finish() {
    finished = true;
  }

  @Override
  public JobWorkItem dequeueWork(int jobId) throws RemoteException {
    if (queue != null) return isFinished() ? null : queue.take(this);  // as take(Work) does here: the scheduler hears of the end later
    return ShadowSimJobScheduler.take(work);
  }

  @Override
  public boolean completeWork(int jobId, int workId) throws RemoteException {
    if (queue != null) return queue.complete(workId);
    return ShadowSimJobScheduler.complete(work, workId);
  }

  @Override
  public void acknowledgeStartMessage(int jobId, boolean ongoing) {
    if (!ongoing) finish();
  }

  @Override
  public void jobFinished(int jobId, boolean reschedule) {
    finish();
  }

  @Override public void acknowledgeStopMessage(int jobId, boolean reschedule) {}
  @Override public void acknowledgeGetTransferredDownloadBytesMessage(int jobId, int workId, long bytes) {}
  @Override public void acknowledgeGetTransferredUploadBytesMessage(int jobId, int workId, long bytes) {}
  @Override public void handleAbandonedJob(int jobId) {}
  @Override public void updateEstimatedNetworkBytes(int jobId, JobWorkItem item, long down, long up) {}
  @Override public void updateTransferredNetworkBytes(int jobId, JobWorkItem item, long down, long up) {}
  @Override public void setNotification(int jobId, int id, Notification notification, int policy) {}

  // Robolectric's instrumented Binder has this, which javac does not see (as LaunchBroadcasts').
  @Override
  public Object $$robo$getData() {
    try {
      return android.os.Binder.class.getField("__robo_data__").get(this);
    } catch (ReflectiveOperationException e) {
      throw new IllegalStateException(e);
    }
  }
}

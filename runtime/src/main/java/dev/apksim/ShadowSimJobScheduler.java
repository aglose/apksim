package dev.apksim;

import android.app.job.JobInfo;
import android.app.job.JobWorkItem;
import org.robolectric.annotation.Implementation;
import org.robolectric.annotation.Implements;
import org.robolectric.shadows.ShadowJobScheduler;

/**
 * JobSchedulerService's cap on an app's jobs. Its MAX_JOBS_PER_APP is 150, but it compares the jobs already there with
 * {@code >} before it adds the new one, so an app gets 151; after that every schedule is refused, one that would
 * replace a job of the same id too. Work added to a job whose JobInfo is unchanged is not a new schedule.
 */
@Implements(className = "android.app.JobSchedulerImpl", isInAndroidSdk = false)
public class ShadowSimJobScheduler extends ShadowJobScheduler.ShadowJobSchedulerImpl {
  private static final int MAX_JOBS_PER_APP = 150;

  @Implementation
  @Override
  public int schedule(JobInfo job) {
    if (SystemLimits.ON && getAllPendingJobs().size() > MAX_JOBS_PER_APP) {
      throw new IllegalStateException("Apps may not schedule more than " + MAX_JOBS_PER_APP + " distinct jobs");
    }
    return super.schedule(job);
  }

  @Implementation
  @Override
  public int enqueue(JobInfo job, JobWorkItem work) {
    JobInfo same = getPendingJob(job.getId());
    return job.equals(same) ? super.schedule(job) : schedule(job);
  }
}

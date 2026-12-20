package dev.apksim;

import android.app.JobSchedulerImpl;
import android.app.job.JobInfo;
import android.app.job.JobScheduler;
import android.app.job.JobWorkItem;
import android.util.ArrayMap;
import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import org.robolectric.annotation.Implementation;
import org.robolectric.annotation.Implements;
import org.robolectric.annotation.RealObject;
import org.robolectric.shadows.ShadowJobScheduler;

/**
 * JobSchedulerService's one list of the app's jobs, by namespace (JobScheduler.forNamespace): every context's scheduler
 * sees the same jobs, where Robolectric gives each scheduler object its own.
 *
 * <p>And its cap on an app's jobs. MAX_JOBS_PER_APP is 150, but the service compares the jobs already there with
 * {@code >} before it adds the new one, so an app gets 151; after that every schedule is refused, one that would
 * replace a job of the same id too. Work added to a job whose JobInfo is unchanged is not a new schedule.
 */
@Implements(className = "android.app.JobSchedulerImpl", isInAndroidSdk = false)
public class ShadowSimJobScheduler extends ShadowJobScheduler.ShadowJobSchedulerImpl {
  private static final int MAX_JOBS_PER_APP = 150;
  private static final Map<String, Map<Integer, JobInfo>> JOBS = new LinkedHashMap<>();  // guarded by itself; null: no namespace

  @RealObject private JobSchedulerImpl real;

  /** Between tests (SimTestEnvironment.resetState). */
  static void reset() {
    synchronized (JOBS) {
      JOBS.clear();
    }
  }

  @Implementation
  @Override
  public int schedule(JobInfo job) {
    synchronized (JOBS) {
      int count = 0;
      for (Map<Integer, JobInfo> m : JOBS.values()) count += m.size();
      if (SystemLimits.ON && count > MAX_JOBS_PER_APP) {
        throw new IllegalStateException("Apps may not schedule more than " + MAX_JOBS_PER_APP + " distinct jobs");
      }
    }
    return add(job);
  }

  /** Robolectric's answer (a test can make jobs fail), and the job in the shared list if it was taken. */
  private int add(JobInfo job) {
    int result = super.schedule(job);
    if (result == JobScheduler.RESULT_SUCCESS) {
      synchronized (JOBS) {
        JOBS.computeIfAbsent(real.getNamespace(), n -> new LinkedHashMap<>()).put(job.getId(), job);
      }
    }
    return result;
  }

  @Implementation
  @Override
  public int enqueue(JobInfo job, JobWorkItem work) {
    JobInfo same = getPendingJob(job.getId());
    return job.equals(same) ? add(job) : schedule(job);
  }

  @Implementation
  @Override
  public void cancel(int id) {
    super.cancel(id);
    synchronized (JOBS) {
      Map<Integer, JobInfo> mine = JOBS.get(real.getNamespace());
      if (mine != null && mine.remove(id) != null && mine.isEmpty()) JOBS.remove(real.getNamespace());
    }
  }

  @Implementation
  @Override
  public void cancelAll() {
    super.cancelAll();
    synchronized (JOBS) {
      JOBS.remove(real.getNamespace());
    }
  }

  @Implementation
  protected void cancelInAllNamespaces() {
    super.cancelAll();
    reset();
  }

  @Implementation
  @Override
  public List<JobInfo> getAllPendingJobs() {
    synchronized (JOBS) {
      Map<Integer, JobInfo> mine = JOBS.get(real.getNamespace());
      return mine == null ? new ArrayList<>() : new ArrayList<>(mine.values());
    }
  }

  @Implementation
  protected Map<String, List<JobInfo>> getPendingJobsInAllNamespaces() {
    Map<String, List<JobInfo>> all = new ArrayMap<>();
    synchronized (JOBS) {
      JOBS.forEach((namespace, jobs) -> all.put(namespace, new ArrayList<>(jobs.values())));
    }
    return all;
  }

  @Implementation
  @Override
  public JobInfo getPendingJob(int id) {
    synchronized (JOBS) {
      Map<Integer, JobInfo> mine = JOBS.get(real.getNamespace());
      return mine == null ? null : mine.get(id);
    }
  }
}

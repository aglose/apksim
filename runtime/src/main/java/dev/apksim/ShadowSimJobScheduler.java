package dev.apksim;

import android.app.JobSchedulerImpl;
import android.app.job.JobInfo;
import android.app.job.JobScheduler;
import android.app.job.JobWorkItem;
import android.content.Context;
import android.util.ArrayMap;
import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import org.robolectric.RuntimeEnvironment;
import org.robolectric.annotation.Implementation;
import org.robolectric.annotation.Implements;
import org.robolectric.annotation.RealObject;
import org.robolectric.shadows.ShadowJobScheduler;
import org.robolectric.util.ReflectionHelpers;

/**
 * JobSchedulerService's list of each package's jobs, scoped by {@code (packageName, namespace)}
 * ({@link JobScheduler#forNamespace}): every context of a package sees that package's jobs while keeping distinct
 * packages in shared-JVM desktop mode isolated, each with its own {@code null} default namespace and full named
 * namespace support.
 *
 * <p>And its cap on an app's jobs. MAX_JOBS_PER_APP is 150 per package, but the service compares the jobs already
 * there with {@code >} before it adds the new one, so an app gets 151; after that every schedule is refused, one that
 * would replace a job of the same id too. Work added to a job whose JobInfo is unchanged is not a new schedule.
 */
@Implements(className = "android.app.JobSchedulerImpl", isInAndroidSdk = false)
public class ShadowSimJobScheduler extends ShadowJobScheduler.ShadowJobSchedulerImpl {
  private static final int MAX_JOBS_PER_APP = 150;

  record JobScope(String pkg, String namespace) {}

  record PendingJob(String pkg, String namespace, JobInfo job) {}

  private static final Map<JobScope, Map<Integer, JobInfo>> JOBS = new LinkedHashMap<>();  // guarded by itself

  @RealObject private JobSchedulerImpl real;

  /** Between tests (SimTestEnvironment.resetState). */
  static void reset() {
    synchronized (JOBS) {
      JOBS.clear();
    }
  }

  private String pkg() {
    Context ctx = ReflectionHelpers.getField(real, "mContext");
    if (ctx != null && ctx.getPackageName() != null) return ctx.getPackageName();
    return RuntimeEnvironment.getApplication().getPackageName();
  }

  private JobScope scope() {
    return new JobScope(pkg(), real.getNamespace());
  }

  @Implementation
  @Override
  public int schedule(JobInfo job) {
    String myPkg = pkg();
    synchronized (JOBS) {
      int count = 0;
      for (Map.Entry<JobScope, Map<Integer, JobInfo>> e : JOBS.entrySet()) {
        if (myPkg.equals(e.getKey().pkg())) count += e.getValue().size();
      }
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
      JobScope s = scope();
      synchronized (JOBS) {
        JOBS.computeIfAbsent(s, k -> new LinkedHashMap<>()).put(job.getId(), job);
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
    JobScope s = scope();
    synchronized (JOBS) {
      Map<Integer, JobInfo> mine = JOBS.get(s);
      if (mine != null && mine.remove(id) != null && mine.isEmpty()) JOBS.remove(s);
    }
  }

  @Implementation
  @Override
  public void cancelAll() {
    super.cancelAll();
    JobScope s = scope();
    synchronized (JOBS) {
      JOBS.remove(s);
    }
  }

  @Implementation
  protected void cancelInAllNamespaces() {
    super.cancelAll();
    cancelForPackage(pkg());
  }

  @Implementation
  @Override
  public List<JobInfo> getAllPendingJobs() {
    JobScope s = scope();
    synchronized (JOBS) {
      Map<Integer, JobInfo> mine = JOBS.get(s);
      return mine == null ? new ArrayList<>() : new ArrayList<>(mine.values());
    }
  }

  @Implementation
  protected Map<String, List<JobInfo>> getPendingJobsInAllNamespaces() {
    String myPkg = pkg();
    Map<String, List<JobInfo>> all = new ArrayMap<>();
    synchronized (JOBS) {
      for (Map.Entry<JobScope, Map<Integer, JobInfo>> e : JOBS.entrySet()) {
        if (myPkg.equals(e.getKey().pkg())) {
          all.put(e.getKey().namespace(), new ArrayList<>(e.getValue().values()));
        }
      }
    }
    return all;
  }

  @Implementation
  @Override
  public JobInfo getPendingJob(int id) {
    JobScope s = scope();
    synchronized (JOBS) {
      Map<Integer, JobInfo> mine = JOBS.get(s);
      return mine == null ? null : mine.get(id);
    }
  }

  // ---------------------------------------------------------------- runtime / BackgroundWork helpers

  static List<PendingJob> allPendingJobs() {
    List<PendingJob> out = new ArrayList<>();
    synchronized (JOBS) {
      for (Map.Entry<JobScope, Map<Integer, JobInfo>> e : JOBS.entrySet()) {
        JobScope s = e.getKey();
        for (JobInfo j : e.getValue().values()) {
          out.add(new PendingJob(s.pkg(), s.namespace(), j));
        }
      }
    }
    return out;
  }

  static JobInfo getPendingJob(String pkg, String namespace, int id) {
    synchronized (JOBS) {
      Map<Integer, JobInfo> m = JOBS.get(new JobScope(pkg, namespace));
      return m == null ? null : m.get(id);
    }
  }

  static void cancel(String pkg, String namespace, int id) {
    JobScope s = new JobScope(pkg, namespace);
    synchronized (JOBS) {
      Map<Integer, JobInfo> m = JOBS.get(s);
      if (m != null && m.remove(id) != null && m.isEmpty()) JOBS.remove(s);
    }
  }

  static void cancelForPackage(String pkg) {
    if (pkg == null) return;
    synchronized (JOBS) {
      JOBS.keySet().removeIf(s -> pkg.equals(s.pkg()));
    }
  }
}

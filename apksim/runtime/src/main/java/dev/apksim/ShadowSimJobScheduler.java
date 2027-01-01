package dev.apksim;

import android.app.JobSchedulerImpl;
import android.app.job.JobInfo;
import android.app.job.JobScheduler;
import android.app.job.JobWorkItem;
import android.os.Parcel;
import android.content.Context;
import android.util.ArrayMap;
import java.util.ArrayDeque;
import java.util.ArrayList;
import java.util.Deque;
import java.util.HashMap;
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

  private static final Map<JobScope, Map<Integer, Work>> WORK = new HashMap<>();  // guarded by JOBS
  private static int lastWorkId;

  @RealObject private JobSchedulerImpl real;

  /** Between tests (SimTestEnvironment.resetState). */
  static void reset() {
    synchronized (JOBS) {
      JOBS.clear();
      WORK.values().forEach(m -> m.values().forEach(Work::end));
      WORK.clear();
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
    synchronized (JOBS) {
      settle(job.getId());
      int result = checked(job);
      if (result == JobScheduler.RESULT_SUCCESS) replaceWork(job.getId());
      return result;
    }
  }

  private int checked(JobInfo job) {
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
    JobWorkItem copy;  // first: one that cannot be written schedules nothing
    Parcel data = Parcel.obtain();
    try {
      work.writeToParcel(data, 0);
      data.setDataPosition(0);
      copy = JobWorkItem.CREATOR.createFromParcel(data);
    } finally {
      data.recycle();
    }
    synchronized (JOBS) {  // with ended(): the work joins the job, or finds it gone and starts it anew
      settle(job.getId());
      // An equal job stays the one it is, and its JobInfo too: another one in the list means that it was replaced (workOf).
      int result = job.equals(getPendingJob(job.getId())) ? super.schedule(job) : schedule(job);
      if (result == JobScheduler.RESULT_SUCCESS) {
        copy.setWorkId(++lastWorkId);
        work(scope(), job.getId()).waiting.add(copy);
      }
      return result;
    }
  }

  /**
   * The work of one job as it was last scheduled: what waits, and what its run took and has not completed. A run keeps
   * the one it started with, so a run whose job was cancelled or replaced meanwhile gets nothing of the new job's.
   */
  static final class Work {
    private final Deque<JobWorkItem> waiting = new ArrayDeque<>();
    private final Map<Integer, JobWorkItem> taken = new LinkedHashMap<>();
    volatile boolean drained;  // its run is over: it found no more, or said so in another process (over)
    volatile boolean gone;  // its job is over, was cancelled or replaced
    volatile JobRun run;  // the last that started with it

    private void end() {
      waiting.clear();
      taken.clear();
      gone = true;
    }
  }

  /** The work of a job that is about to run; null when it was cancelled or replaced since it was listed, as what is there now is another job's. */
  static Work workOf(PendingJob pj) {
    synchronized (JOBS) {
      int id = pj.job().getId();
      return getPendingJob(pj.pkg(), pj.namespace(), id) == pj.job() ? work(new JobScope(pj.pkg(), pj.namespace()), id) : null;
    }
  }

  /** The run of a job in another process said that it has finished. BackgroundWork hears it later, and work that comes before is not this run's (settle). */
  static void over(Work work) {
    synchronized (JOBS) {
      work.drained = true;
    }
  }

  private static Work work(JobScope scope, int id) {
    return WORK.computeIfAbsent(scope, n -> new HashMap<>()).computeIfAbsent(id, i -> new Work());
  }

  /** Ends the job whose run is over: BackgroundWork sees that only at its next turn, and what comes now is another job's. */
  private void settle(int id) {
    Map<Integer, Work> mine = WORK.get(scope());
    Work work = mine == null ? null : mine.get(id);
    if (work != null && (work.drained || work.run != null && work.run.isFinished())) ended(scope(), id, work);
  }

  /** A new job in place of the one with its id gets that one's work, what a run holds first (JobStatus.stopTrackingJobLocked). */
  private void replaceWork(int id) {
    JobScope scope = scope();
    Map<Integer, Work> mine = WORK.get(scope);
    Work old = mine == null ? null : mine.remove(id);
    if (old == null) return;
    Work next = work(scope, id);
    next.waiting.addAll(old.taken.values());
    next.waiting.addAll(old.waiting);
    old.end();
  }

  private static void dropWork(JobScope scope, int id) {
    Map<Integer, Work> mine = WORK.get(scope);
    Work old = mine == null ? null : mine.remove(id);
    if (old != null) old.end();
  }

  static void retry(Work work) {
    synchronized (JOBS) {
      var held = new ArrayDeque<>(work.taken.values());
      while (!held.isEmpty()) work.waiting.addFirst(held.removeLast());
      work.taken.clear();
      work.drained = false;
    }
  }

  /** The next item for a run, delivered once more; null when none waits, which ends a run that holds none. */
  static JobWorkItem take(Work work) {
    synchronized (JOBS) {
      if (work.drained || work.run != null && work.run.isFinished()) return null;
      JobWorkItem item = work.waiting.poll();
      if (item == null) {
        if (work.taken.isEmpty()) work.drained = true;  // here, so that no work can come in between
        return null;
      }
      item.bumpDeliveryCount();
      work.taken.put(item.getWorkId(), item);
      return item;
    }
  }

  /** Whether the run held that item; also true once its job is gone, so that the app does not crash, as on a device. */
  static boolean complete(Work work, int workId) {
    synchronized (JOBS) {
      return work.gone || work.taken.remove(workId) != null;
    }
  }

  /**
   * The end of the run of a job, which goes with its work, completed or not (JobSchedulerService.onJobCompletedLocked). A
   * periodic job stays, without that work, and so does one scheduled anew during the run or since.
   */
  static void ended(JobScope scope, int id, Work work) {
    synchronized (JOBS) {
      if (work.gone) return;
      JobInfo j = getPendingJob(scope.pkg(), scope.namespace(), id);
      if (j != null && !j.isPeriodic()) cancel(scope.pkg(), scope.namespace(), id);
      else dropWork(scope, id);
    }
  }

  @Implementation
  @Override
  public void cancel(int id) {
    super.cancel(id);
    cancel(pkg(), real.getNamespace(), id);
  }

  @Implementation
  @Override
  public void cancelAll() {
    super.cancelAll();
    JobScope s = scope();
    synchronized (JOBS) {
      JOBS.remove(s);
      Map<Integer, Work> mine = WORK.remove(s);
      if (mine != null) mine.values().forEach(Work::end);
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
      dropWork(s, id);
      Map<Integer, JobInfo> m = JOBS.get(s);
      if (m != null && m.remove(id) != null && m.isEmpty()) JOBS.remove(s);
    }
  }

  static void cancelForPackage(String pkg) {
    if (pkg == null) return;
    synchronized (JOBS) {
      WORK.entrySet().removeIf(e -> {
        if (!pkg.equals(e.getKey().pkg())) return false;
        e.getValue().values().forEach(Work::end);
        return true;
      });
      JOBS.keySet().removeIf(s -> pkg.equals(s.pkg()));
    }
  }
}

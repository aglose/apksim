package dev.apksim;

import static org.robolectric.Shadows.shadowOf;

import android.app.Application;
import android.app.Service;
import android.app.job.JobInfo;
import android.app.job.JobParameters;
import android.app.job.JobScheduler;
import android.app.job.JobService;
import android.content.ComponentName;
import android.content.Intent;
import android.content.pm.ResolveInfo;
import android.os.SystemClock;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.HashSet;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.concurrent.ConcurrentHashMap;
import org.robolectric.Robolectric;
import org.robolectric.RuntimeEnvironment;
import org.robolectric.android.controller.ServiceController;
import org.robolectric.shadows.ShadowAlarmManager;

/**
 * Work that runs outside activities, which Robolectric records and a device's system server would run: started
 * services (startService, startForegroundService), JobScheduler jobs (and so WorkManager's SystemJobService), and
 * alarms (on the elapsedRealtime clock Robolectric fires them itself once {@link #enableAlarms} is on, on the wall clock
 * TimeZones.ShadowSimAlarmManager does). Jobs run when their delay has passed; network and battery constraints count as
 * met, charging and idle ones wait for `jobs run ID`.
 */
final class BackgroundWork {
  private final Application app;
  private final Map<ComponentName, ServiceController<? extends Service>> services = new HashMap<>();  // started
  /** Those and the ones about to be, as startService and stopService left them, from any thread. */
  private final Set<ComponentName> asked = ConcurrentHashMap.newKeySet();
  /** How many starts of each have not run yet. */
  private final Map<ComponentName, Integer> queued = new ConcurrentHashMap<>();
  private final Map<Integer, Long> firstSeen = new HashMap<>();  // job id -> uptime it was first seen
  private final Map<Integer, Long> lastRun = new HashMap<>();
  private final Map<Integer, ServiceController<? extends Service>> runningJobs = new HashMap<>();
  /** Jobs of this process's scheduler that run in the process their service declares (--processes declared). */
  private final Set<Integer> runningAway = new HashSet<>();
  /** The reverse: another process's jobs that run here, and what to call once each has finished. */
  private final Map<ServiceController<? extends Service>, Runnable> forOthers = new ConcurrentHashMap<>();
  /** How often in a row a job's process ended before the job did. */
  private final Map<Integer, Integer> failures = new HashMap<>();
  private int startId;

  private BackgroundWork(Application app) {
    this.app = app;
  }

  private static BackgroundWork current;

  static synchronized BackgroundWork of(Application app) {
    if (current == null || current.app != app) current = new BackgroundWork(app);
    return current;
  }

  /** Whether anything asked for it yet: a service was started, or a command read it. */
  static synchronized boolean used(Application app) {
    return current != null && current.app == app;
  }

  /** Before the app runs: Robolectric then fires alarms itself when the clock reaches them. */
  static void enableAlarms() {
    ShadowAlarmManager.setAutoSchedule(true);
  }

  private final Map<String, ServiceController<? extends Service>> bound = new HashMap<>();

  /**
   * Makes bindService(intent) connect to this app service, created now and kept: Robolectric connects a binding only
   * to a binder registered for it. In-process, the binder is the service's own object, as with a local service. (Not
   * the instance BoundServices keeps: an app that also starts its messaging service then has two.)
   */
  void bindable(Intent intent, ComponentName c) {
    if (bound.containsKey(c.getClassName())) return;
    try {
      Class<? extends Service> cls = Class.forName(c.getClassName(), true, app.getClassLoader()).asSubclass(Service.class);
      ServiceController<? extends Service> s = Robolectric.buildService(cls, intent).create();
      android.os.IBinder binder = s.get().onBind(intent);
      shadowOf(app).setComponentNameAndServiceForBindServiceForIntent(intent, c, binder);
      bound.put(c.getClassName(), s);
    } catch (ReflectiveOperationException | RuntimeException e) {
      System.err.println("[apksim] cannot bind " + c.getShortClassName() + ": " + e);
    }
  }

  void tick() {
    if (!services.isEmpty()) BoundServices.of(app).inOrder(this::stoppedThemselves);
    if (LazySystemServices.isLoaded("jobscheduler")) runJobs(-1);
    for (var c : List.copyOf(forOthers.keySet())) {
      if (!shadowOf((JobService) c.get()).getIsJobFinished()) continue;
      Runnable done = forOthers.remove(c);
      if (done != null) ended(c, done);
    }
  }

  /**
   * The app's startService and stopService, on the main looper after the call returns, as on a device, and so in the order
   * they were made with bindService and unbindService: startService then unbindService in one method keeps the service.
   */
  static void startService(Intent intent) {
    BackgroundWork w = of(RuntimeEnvironment.getApplication());
    Intent si = new Intent(intent);
    ComponentName c = w.resolve(si);
    if (c != null) {
      w.asked.add(c);
      w.queued.merge(c, 1, Integer::sum);
    }
    BoundServices.of(w.app).inOrder(() -> w.start(si));
  }

  /** Whether the service was started, which is what a device answers. */
  static boolean stopService(Intent intent) {
    BackgroundWork w = of(RuntimeEnvironment.getApplication());
    ComponentName c = w.resolve(intent);
    if (c == null) return false;
    boolean started = w.asked.remove(c);
    BoundServices.of(w.app).inOrder(() -> {
      if (w.services.remove(c) != null) w.stopped(c);
    });
    return started;
  }

  private ComponentName resolve(Intent si) {
    if (si.getComponent() != null) return si.getComponent();
    ResolveInfo r = app.getPackageManager().resolveService(si, 0);
    return r == null || r.serviceInfo == null ? null : new ComponentName(r.serviceInfo.packageName, r.serviceInfo.name);
  }

  private void start(Intent si) {
    shadowOf(app).getNextStartedService();  // Robolectric's record of it
    stoppedThemselves();
    ComponentName c = resolve(si);
    if (c == null) {
      System.err.println("[apksim] no service for " + si);
      return;
    }
    queued.computeIfPresent(c, (k, n) -> n > 1 ? n - 1 : null);
    if (!c.getPackageName().equals(app.getPackageName())) {
      asked.remove(c);
      System.err.println("[apksim] service outside the app, ignored: " + c.flattenToShortString());
      return;
    }
    try {
      Class<? extends Service> cls = Class.forName(c.getClassName(), true, app.getClassLoader()).asSubclass(Service.class);
      ServiceController<? extends Service> s = BoundServices.of(app).start(c, cls, si);
      if (services.put(c, s) == null) {
        System.err.println("[apksim] service started: " + c.getShortClassName());
      }
      BoundServices.of(app).connect(c);  // a binding without BIND_AUTO_CREATE was waiting for it
      s.withIntent(si).startCommand(0, ++startId);
    } catch (ReflectiveOperationException | RuntimeException e) {
      System.err.println("[apksim] service " + c.getShortClassName() + " failed to start: " + e);
      if (!services.containsKey(c)) asked.remove(c);
    }
  }

  private void stoppedThemselves() {
    for (ComponentName c : List.copyOf(services.keySet())) {
      if (!shadowOf(services.get(c).get()).isStoppedBySelf()) continue;
      services.remove(c);
      if (!queued.containsKey(c)) asked.remove(c);
      stopped(c);
    }
  }

  private void stopped(ComponentName c) {
    BoundServices.of(app).stopped(c);
    System.err.println("[apksim] service stopped: " + c.getClassName());
  }

  /** Runs due jobs, or with force >= 0 that job now whatever its constraints. */
  private String runJobs(int force) {
    JobScheduler js = app.getSystemService(JobScheduler.class);
    long now = SystemClock.uptimeMillis();
    String result = force >= 0 ? Answers.failed(NO_JOB + force) : null;
    // Copies: a service made or destroyed runs what waits for the main looper, and that can be a job here (see run, endedAway).
    for (var e : Map.copyOf(runningJobs).entrySet()) {
      if (!shadowOf((JobService) e.getValue().get()).getIsJobFinished()) continue;
      runningJobs.remove(e.getKey());
      finished(js, e.getKey(), e.getValue());
    }
    for (JobInfo j : js.getAllPendingJobs()) {
      if (AppProcesses.on && js.getPendingJob(j.getId()) != j) continue;  // over, or replaced, since the list was made
      if (runningJobs.containsKey(j.getId()) || runningAway.contains(j.getId())) continue;
      long seen = firstSeen.computeIfAbsent(j.getId(), id -> now);
      Long last = lastRun.get(j.getId());
      boolean due = j.isPeriodic() ? last == null || now - last >= j.getIntervalMillis() : last == null && now - seen >= j.getMinLatencyMillis();
      boolean waits = j.isRequireCharging() || j.isRequireDeviceIdle();
      if (j.getId() != force && (!due || waits)) continue;
      String ran = run(js, j);
      if (force < 0 || j.getId() == force) result = ran;  // not another job's that was due as well
    }
    return result;
  }

  private String run(JobScheduler js, JobInfo j) {
    if (AppProcesses.on && AppProcesses.runJob(j, done -> endedAway(js, j, done))) {
      lastRun.put(j.getId(), SystemClock.uptimeMillis());
      runningAway.add(j.getId());
      return "ran job " + j.getId();
    }
    try {
      ServiceController<? extends Service> c = create(j);
      lastRun.put(j.getId(), SystemClock.uptimeMillis());
      if (startJob(c, j)) {
        runningJobs.put(j.getId(), c);
      } else {
        finished(js, j.getId(), c);
      }
      return "ran job " + j.getId();
    } catch (ReflectiveOperationException | RuntimeException e) {
      System.err.println("[apksim] job " + j.getId() + " failed: " + e);
      return Answers.failed("job " + j.getId() + " failed: " + e);
    }
  }

  private ServiceController<? extends Service> create(JobInfo j) throws ReflectiveOperationException {
    Class<? extends Service> cls = Class.forName(j.getService().getClassName(), true, app.getClassLoader()).asSubclass(Service.class);
    return Robolectric.buildService(cls).create();
  }

  /** onStartJob: whether the job goes on after it. */
  private static boolean startJob(ServiceController<? extends Service> c, JobInfo j) {
    JobParameters p = new JobParameters(null, null, j.getId(), j.getExtras(), j.getTransientExtras(), j.getClipData(), 0, false,
        j.isExpedited(), j.isUserInitiated(), null, null, null);
    System.err.println("[apksim] job " + j.getId() + " runs in " + j.getService().getShortClassName());
    return ((JobService) c.get()).onStartJob(p);
  }

  /** A job of another process's scheduler whose service this one declares; DONE once it has finished. Main thread. */
  static void runForAnother(JobInfo j, Runnable done) {
    BackgroundWork w = of(RuntimeEnvironment.getApplication());
    try {
      ServiceController<? extends Service> c = w.create(j);
      if (startJob(c, j)) w.forOthers.put(c, done);
      else ended(c, done);
    } catch (ReflectiveOperationException | RuntimeException e) {
      System.err.println("[apksim] job " + j.getId() + " failed: " + e);
      done.run();
    }
  }

  private static void ended(ServiceController<? extends Service> c, Runnable done) {
    done.run();  // first: onDestroy may end the process
    c.destroy();
    SystemLimits.destroyed(c.get());
  }

  /** This process is about to end: the jobs of others that called jobFinished, which on a device has reached the system by then. */
  static synchronized void tellFinished() {
    if (current == null) return;
    for (var c : List.copyOf(current.forOthers.keySet())) {
      if (!shadowOf((JobService) c.get()).getIsJobFinished()) continue;
      Runnable done = current.forOthers.remove(c);
      if (done != null) done.run();
    }
  }

  private void endedAway(JobScheduler js, JobInfo j, boolean finished) {
    int id = j.getId();
    runningAway.remove(id);
    if (js.getPendingJob(id) != j) {  // cancelled meanwhile, or another job by now, which has yet to run
      firstSeen.remove(id);
      lastRun.remove(id);
      failures.remove(id);
    } else if (finished) {
      failures.remove(id);
      finished(js, id);
    } else {
      // As JobSchedulerService.getRescheduleJobForFailureLocked.
      int n = failures.merge(id, 1, Integer::sum);
      long wait = j.getInitialBackoffMillis();
      wait = j.getBackoffPolicy() == JobInfo.BACKOFF_POLICY_LINEAR ? wait * n : (long) Math.scalb((double) wait, n - 1);
      long again = SystemClock.uptimeMillis() + Math.min(wait, JobInfo.MAX_BACKOFF_DELAY_MILLIS);
      if (j.isPeriodic()) {
        lastRun.put(id, again - j.getIntervalMillis());
      } else {
        lastRun.remove(id);
        firstSeen.put(id, again - j.getMinLatencyMillis());
      }
    }
  }

  private void finished(JobScheduler js, int id, ServiceController<? extends Service> c) {
    c.destroy();
    SystemLimits.destroyed(c.get());
    finished(js, id);
  }

  private void finished(JobScheduler js, int id) {
    JobInfo j = js.getPendingJob(id);
    if (j != null && !j.isPeriodic()) {
      js.cancel(id);  // a one-off job is done once it finishes
      firstSeen.remove(id);
      lastRun.remove(id);
    }
    System.err.println("[apksim] job " + id + " finished");
  }

  /** jobs | jobs run ID | services | alarms: this process's, and with --processes declared the others' after them. */
  String run(String[] a) {
    String here = runHere(a);
    if (!AppProcesses.on) return here;
    if (a.length == 1) {
      List<String> all = new ArrayList<>(here.equals("none") ? List.of() : List.of(here));
      for (var e : AppProcesses.work(a, null).entrySet()) {
        if (e.getValue().text().equals("none")) continue;
        for (String one : e.getValue().text().split(" ; ")) all.add("[" + e.getKey() + "] " + one);
      }
      return all.isEmpty() ? "none" : String.join(" ; ", all);
    }
    String id = a[a.length - 1];
    if (!here.equals(NO_JOB + id)) return here;  // it ran here, or cannot
    // Only one's: two processes may each have a job with this id.
    for (var e : AppProcesses.work(new String[] {"jobs"}, null).entrySet()) {
      if (!(" ; " + e.getValue().text()).contains(" ; " + id + ": ")) continue;
      AppProcesses.Answer r = AppProcesses.work(a, e.getKey()).get(e.getKey());
      if (r == null) continue;
      String answer = "[" + e.getKey() + "] " + r.text();
      return r.failed() ? Answers.failed(answer) : answer;
    }
    return Answers.failed(here);
  }

  private static final String NO_JOB = "no pending job ";

  String runHere(String[] a) {
    switch (a[0]) {
      case "jobs" -> {
        if (a.length > 2 && a[1].equals("run")) return runJobs(Integer.parseInt(a[2]));
        if (a.length > 1) return Answers.failed("usage: jobs [run ID]");
        List<String> out = new ArrayList<>();
        for (JobInfo j : app.getSystemService(JobScheduler.class).getAllPendingJobs()) {
          out.add(j.getId() + ": " + j.getService().getShortClassName() + (j.isPeriodic() ? " every " + j.getIntervalMillis() / 1000 + " s" : "")
              + (j.isRequireCharging() || j.isRequireDeviceIdle() ? " (waits for charging/idle)" : "")
              + (runningJobs.containsKey(j.getId()) || runningAway.contains(j.getId()) ? " running" : ""));
        }
        return out.isEmpty() ? "none" : String.join(" ; ", out);
      }
      case "services" -> {
        return services.isEmpty() ? "none" : services.keySet().stream().map(ComponentName::getClassName).collect(java.util.stream.Collectors.joining(", "));
      }
      default -> {
        List<String> out = new ArrayList<>();
        android.app.AlarmManager am = app.getSystemService(android.app.AlarmManager.class);
        for (ShadowAlarmManager.ScheduledAlarm s : shadowOf(am).getScheduledAlarms()) {
          out.add("type " + s.getType() + " at " + s.getTriggerAtMs() + (s.getIntervalMs() > 0 ? " every " + s.getIntervalMs() + " ms" : ""));
        }
        return out.isEmpty() ? "none" : String.join(" ; ", out);
      }
    }
  }
}

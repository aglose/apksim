package dev.apksim;

import static org.robolectric.Shadows.shadowOf;

import android.app.Application;
import android.app.Service;
import android.app.job.JobInfo;
import android.content.ComponentName;
import android.content.Intent;
import android.content.pm.ResolveInfo;
import android.os.SystemClock;
import java.util.ArrayList;
import java.util.Collections;
import java.util.HashMap;
import java.util.LinkedHashMap;
import java.util.HashSet;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.concurrent.ConcurrentHashMap;
import java.util.function.Consumer;
import org.robolectric.Robolectric;
import org.robolectric.RuntimeEnvironment;
import org.robolectric.android.controller.ServiceController;
import org.robolectric.shadows.ShadowAlarmManager;

/**
 * Work that runs outside activities, which Robolectric records and a device's system server would run: started
 * services (startService, startForegroundService), JobScheduler jobs (and so WorkManager's SystemJobService), and
 * alarms (on the elapsedRealtime clock Robolectric fires them itself once {@link #enableAlarms} is on, on the wall clock
 * TimeZones.ShadowSimAlarmManager does). Jobs run when their delay has passed; network and battery constraints count as
 * met, charging and idle ones wait for `jobs run [PKG] ID`.
 */
final class BackgroundWork {
  record JobKey(String pkg, String namespace, int id) {}

  private final Application app;
  private final Map<ComponentName, ServiceController<? extends Service>> services = new HashMap<>();  // started
  /** Those and the ones about to be, as startService and stopService left them, from any thread. */
  private final Set<ComponentName> asked = ConcurrentHashMap.newKeySet();
  /** How many starts of each have not run yet. */
  private final Map<ComponentName, Integer> queued = new ConcurrentHashMap<>();
  private final Map<JobKey, Long> firstSeen = new HashMap<>();  // job key -> uptime it was first seen
  private final Map<JobKey, Long> lastRun = new HashMap<>();
  private final Map<JobKey, JobRun> runningJobs = new HashMap<>();
  /** Jobs of this process's scheduler that run in the process their service declares (--processes declared). */
  private final Set<JobKey> runningAway = new HashSet<>();
  /** The reverse: another process's jobs that run here, and what to call once each has finished. */
  private final Map<JobRun, Consumer<Boolean>> forOthers = Collections.synchronizedMap(new LinkedHashMap<>());
  /** How often in a row JOB's process ended before the job did: another job with its id starts anew. */
  private record Failures(JobInfo job, int count) {}
  private final Map<JobKey, Failures> failures = new HashMap<>();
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

  /** The services this made that still run: jobs, and what {@link #bindable} keeps. Main thread. */
  static synchronized List<Service> running(Application app) {
    List<Service> l = new ArrayList<>();
    if (!used(app)) return l;
    for (ServiceController<? extends Service> s : current.bound.values()) l.add(s.get());
    for (JobRun j : current.runningJobs.values()) l.add(j.service.get());
    for (JobRun j : List.copyOf(current.forOthers.keySet())) l.add(j.service.get());  // jobs of another process
    return l;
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
    if (DesktopIpc.active || LazySystemServices.isLoaded("jobscheduler")) runJobs(null, -1);
    for (var c : List.copyOf(forOthers.keySet())) {
      if (!c.isFinished()) continue;
      Consumer<Boolean> done = forOthers.remove(c);
      if (done != null) ended(c.service, done);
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

  /** Stops and removes any running or tracked jobs belonging to {@code pkg} (crash/teardown). */
  static void cancelForPackage(String pkg) {
    if (pkg == null) return;
    BackgroundWork w;
    synchronized (BackgroundWork.class) {
      w = current;
    }
    if (w == null) return;
    List<JobKey> mine = new ArrayList<>();
    for (JobKey k : w.runningJobs.keySet()) {
      if (pkg.equals(k.pkg())) mine.add(k);
    }
    for (JobKey k : mine) {
      JobRun run = w.runningJobs.remove(k);
      if (run != null) {
        var c = run.service;
        try {
          DesktopIpc.withPackage(pkg, () -> {
            run.stop();
            c.destroy();
          });
        } catch (Throwable ignored) {
          // Best-effort cleanup on crash teardown.
        }
        SystemLimits.destroyed(c.get());
      }
    }
    w.firstSeen.keySet().removeIf(k -> pkg.equals(k.pkg()));
    w.lastRun.keySet().removeIf(k -> pkg.equals(k.pkg()));
  }

  /** Runs due jobs across primary and registered desktop guests, or with forceId >= 0 that job immediately. */
  private String runJobs(String forcePkg, int forceId) {
    long now = SystemClock.uptimeMillis();
    String result = forceId >= 0 ? NO_JOB + (forcePkg != null ? forcePkg + " " : "") + forceId : null;
    boolean failure = forceId >= 0;
    // Copies: a service made or destroyed runs what waits for the main looper, and that can be a job here (see runJob, endedAway).
    for (var e : new HashMap<>(runningJobs).entrySet()) {
      if (!e.getValue().isFinished() || !runningJobs.remove(e.getKey(), e.getValue())) continue;
      finished(e.getKey(), e.getValue());
    }
    for (ShadowSimJobScheduler.PendingJob pj : ShadowSimJobScheduler.allPendingJobs()) {
      JobInfo j = pj.job();
      JobKey key = new JobKey(pj.pkg(), pj.namespace(), j.getId());
      // Over, or replaced, since the list was made.
      if (ShadowSimJobScheduler.getPendingJob(key.pkg(), key.namespace(), key.id()) != j) continue;
      if (runningJobs.containsKey(key) || runningAway.contains(key)) continue;
      Failures failed = failures.get(key);
      if (failed != null && failed.job() != j) {
        firstSeen.remove(key);
        lastRun.remove(key);
        failures.remove(key);
      }
      long seen = firstSeen.computeIfAbsent(key, k -> now);
      Long last = lastRun.get(key);
      boolean due = j.isPeriodic() ? last == null || now - last >= j.getIntervalMillis() : last == null && now - seen >= j.getMinLatencyMillis();
      boolean waits = j.isRequireCharging() || j.isRequireDeviceIdle();
      boolean forced = forceId >= 0 && j.getId() == forceId && (forcePkg == null || forcePkg.equals(pj.pkg()));
      if (!forced && (!due || waits)) continue;
      var work = ShadowSimJobScheduler.workOf(pj);
      if (work == null) continue;  // replaced by another thread just now
      String ran = runJob(key, j, work);
      if (forceId >= 0 && !forced) continue;  // another job's, that was due as well
      result = ran;
      failure = Answers.isFailed(ran);
    }
    return failure ? Answers.failed(result) : result;  // marked last: Answers keeps only the latest, which may be another job's
  }

  private String runJob(JobKey key, JobInfo j, ShadowSimJobScheduler.Work work) {
    if (AppProcesses.on && AppProcesses.runJob(j, key.namespace(), work, done -> endedAway(key, j, work, done))) {
      lastRun.put(key, SystemClock.uptimeMillis());
      runningAway.add(key);
      return "ran job " + j.getId();
    }
    try {
      String primaryPkg = app.getPackageName();
      boolean guest = DesktopIpc.active && !key.pkg().equals(primaryPkg);
      ServiceController<? extends Service> c;
      if (guest) {
        c = DesktopServices.createService(key.pkg(), j.getService().getClassName(), null);
      } else {
        c = create(j);
      }
      JobRun run = new JobRun(key.id(), work, c);
      lastRun.put(key, SystemClock.uptimeMillis());
      System.err.println("[apksim] job " + j.getId() + " runs in " + key.pkg() + "/" + j.getService().getShortClassName());
      if (DesktopIpc.active) DesktopIpc.withPackage(key.pkg(), () -> { run.start(j, key.namespace()); });
      else run.start(j, key.namespace());
      if (run.isFinished()) finished(key, run);
      else runningJobs.put(key, run);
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

  /** A job of another process's scheduler whose service this one declares; DONE once it has finished, with false when it did not start. Main thread. */
  static void runForAnother(JobInfo j, String namespace, AppProcesses.JobQueue queue, Consumer<Boolean> done) {
    BackgroundWork w = of(RuntimeEnvironment.getApplication());
    ServiceController<? extends Service> c = null;
    JobRun run = null;
    try {
      c = w.create(j);
      run = new JobRun(j.getId(), new ShadowSimJobScheduler.Work(), c);
      run.queue = queue;
      // Before it starts: a thread it makes may finish it and end the process before onStartJob is back (tellFinished).
      w.forOthers.put(run, done);
      run.start(j, namespace);
      if (run.isFinished() && w.forOthers.remove(run) != null) ended(c, done);
    } catch (ReflectiveOperationException | RuntimeException e) {
      System.err.println("[apksim] job " + j.getId() + " failed: " + e);
      if (run != null) w.forOthers.remove(run);
      done.accept(false);
      if (c != null) destroyed(c);
    }
  }

  private static void ended(ServiceController<? extends Service> c, Consumer<Boolean> done) {
    done.accept(true);  // first: onDestroy may end the process
    destroyed(c);
  }

  private static void destroyed(ServiceController<? extends Service> c) {
    try {
      c.destroy();
    } catch (RuntimeException e) {
      System.err.println("[apksim] service " + c.get().getClass().getName() + " failed to end: " + e);
    }
    SystemLimits.destroyed(c.get());
  }

  /** This process is about to end: the jobs of others that called jobFinished, which on a device has reached the system by then. */
  static synchronized void tellFinished() {
    if (current == null) return;
    for (var c : List.copyOf(current.forOthers.keySet())) {
      if (!c.isFinished()) continue;
      Consumer<Boolean> done = current.forOthers.remove(c);
      if (done != null) done.accept(true);
    }
  }

  private void endedAway(JobKey key, JobInfo j, ShadowSimJobScheduler.Work work, boolean finished) {
    runningAway.remove(key);
    // Work that came after the run's end took its place (settle): a periodic job then goes on, and is not due again at once.
    boolean goesOn = j.isPeriodic() && ShadowSimJobScheduler.getPendingJob(key.pkg(), key.namespace(), key.id()) == j;
    if (work.gone && !goesOn) {  // cancelled meanwhile, or another job by now, which has yet to run
      firstSeen.remove(key);
      lastRun.remove(key);
      failures.remove(key);
    } else if (finished || work.gone || work.drained) {  // (over, even if its process then died before it said so)
      failures.remove(key);
      finished(key, work);
    } else {
      ShadowSimJobScheduler.retry(work);
      // As JobSchedulerService.getRescheduleJobForFailureLocked.
      Failures before = failures.get(key);
      int n = before == null ? 1 : before.count() + 1;
      failures.put(key, new Failures(j, n));
      long wait = j.getInitialBackoffMillis();
      wait = j.getBackoffPolicy() == JobInfo.BACKOFF_POLICY_LINEAR ? wait * n : (long) Math.scalb((double) wait, n - 1);
      long again = SystemClock.uptimeMillis() + Math.min(wait, JobInfo.MAX_BACKOFF_DELAY_MILLIS);
      if (j.isPeriodic()) {
        lastRun.put(key, again - j.getIntervalMillis());
      } else {
        lastRun.remove(key);
        firstSeen.put(key, again - j.getMinLatencyMillis());
      }
    }
  }

  private void finished(JobKey key, JobRun run) {
    ServiceController<? extends Service> c = run.service;
    if (DesktopIpc.active) DesktopIpc.withPackage(key.pkg(), () -> { c.destroy(); });
    else c.destroy();
    SystemLimits.destroyed(c.get());
    finished(key, run.work);
  }

  private void finished(JobKey key, ShadowSimJobScheduler.Work work) {
    var scope = new ShadowSimJobScheduler.JobScope(key.pkg(), key.namespace());
    ShadowSimJobScheduler.ended(scope, key.id(), work);
    JobInfo j = ShadowSimJobScheduler.getPendingJob(key.pkg(), key.namespace(), key.id());
    if (j == null || !j.isPeriodic()) {
      firstSeen.remove(key);
      lastRun.remove(key);
    }
    System.err.println("[apksim] job " + key.id() + " finished");
  }

  /** jobs | jobs run [PKG] ID | services | alarms: this process's, and with --processes declared the others' after them. */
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
    if (!here.equals(NO_JOB + String.join(" ", List.of(a).subList(2, a.length)))) return here;  // it ran here, or cannot
    // Only one's: two processes may each have a job with this id.
    for (var e : AppProcesses.work(new String[] {"jobs"}, null).entrySet()) {
      String theirs = " ; " + e.getValue().text();
      if (!theirs.contains(" ; " + id + ": ") && !theirs.contains("] " + id + ": ")) continue;  // [namespace] ID
      AppProcesses.Answer r = AppProcesses.work(a, e.getKey()).get(e.getKey());
      if (r == null) continue;
      String answer = "[" + e.getKey() + "] " + r.text();
      return r.failed() ? Answers.failed(answer) : answer;
    }
    return Answers.failed(here);
  }

  /** The jobs of this process's app that have started, in their service's process or here. */
  Set<JobKey> runningKeys() {
    Set<JobKey> keys = new HashSet<>(runningJobs.keySet());
    keys.addAll(runningAway);
    return keys;
  }

  private static final String NO_JOB = "no pending job ";

  String runHere(String[] a) {
    switch (a[0]) {
      case "jobs" -> {
        if (a.length == 3 && a[1].equals("run")) return runJobs(null, Integer.parseInt(a[2]));
        if (a.length == 4 && a[1].equals("run")) return runJobs(a[2], Integer.parseInt(a[3]));
        if (a.length > 1) return Answers.failed("usage: jobs [run [PKG] ID]");
        List<String> out = new ArrayList<>();
        String primaryPkg = app.getPackageName();
        for (ShadowSimJobScheduler.PendingJob pj : ShadowSimJobScheduler.allPendingJobs()) {
          JobInfo j = pj.job();
          JobKey key = new JobKey(pj.pkg(), pj.namespace(), j.getId());
          String prefix = (DesktopIpc.active && !pj.pkg().equals(primaryPkg) ? pj.pkg() + "/" : "")
              + (pj.namespace() != null ? "[" + pj.namespace() + "] " : "");
          out.add(prefix + j.getId() + ": " + j.getService().getShortClassName()
              + (j.isPeriodic() ? " every " + j.getIntervalMillis() / 1000 + " s" : "")
              + (j.isRequireCharging() || j.isRequireDeviceIdle() ? " (waits for charging/idle)" : "")
              + (runningJobs.containsKey(key) || runningAway.contains(key) ? " running" : ""));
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

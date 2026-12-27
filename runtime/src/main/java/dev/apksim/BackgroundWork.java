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
  private final Map<JobKey, ServiceController<? extends Service>> runningJobs = new HashMap<>();
  private final Map<JobKey, JobParameters> runningParams = new HashMap<>();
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
    if (DesktopIpc.active || LazySystemServices.isLoaded("jobscheduler")) runJobs(null, -1);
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
      ServiceController<? extends Service> c = w.runningJobs.remove(k);
      JobParameters p = w.runningParams.remove(k);
      if (c != null) {
        try {
          DesktopIpc.withPackage(pkg, () -> {
            if (p != null) ((JobService) c.get()).onStopJob(p);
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
    String result = forceId >= 0
        ? Answers.failed("no pending job " + (forcePkg != null ? forcePkg + " " : "") + forceId) : null;
    runningJobs.entrySet().removeIf(e -> {
      if (!shadowOf((JobService) e.getValue().get()).getIsJobFinished()) return false;
      runningParams.remove(e.getKey());
      finished(e.getKey(), e.getValue());
      return true;
    });
    for (ShadowSimJobScheduler.PendingJob pj : ShadowSimJobScheduler.allPendingJobs()) {
      JobInfo j = pj.job();
      JobKey key = new JobKey(pj.pkg(), pj.namespace(), j.getId());
      if (runningJobs.containsKey(key)) continue;
      long seen = firstSeen.computeIfAbsent(key, k -> now);
      Long last = lastRun.get(key);
      boolean due = j.isPeriodic() ? last == null || now - last >= j.getIntervalMillis() : last == null && now - seen >= j.getMinLatencyMillis();
      boolean waits = j.isRequireCharging() || j.isRequireDeviceIdle();
      boolean forced = forceId >= 0 && j.getId() == forceId && (forcePkg == null || forcePkg.equals(pj.pkg()));
      if (!forced && (!due || waits)) continue;
      String ran = runJob(key, j);
      if (forceId < 0 || forced) result = ran;  // not another job's that was due as well
    }
    return result;
  }

  private String runJob(JobKey key, JobInfo j) {
    try {
      String primaryPkg = app.getPackageName();
      boolean guest = DesktopIpc.active && !key.pkg().equals(primaryPkg);
      ServiceController<? extends Service> c;
      if (guest) {
        c = DesktopServices.createService(key.pkg(), j.getService().getClassName(), null);
      } else {
        Class<? extends Service> cls = Class.forName(j.getService().getClassName(), true, app.getClassLoader()).asSubclass(Service.class);
        c = Robolectric.buildService(cls).create();
      }
      JobParameters p = new JobParameters(null, null, j.getId(), j.getExtras(), j.getTransientExtras(), j.getClipData(), 0, false,
          j.isExpedited(), j.isUserInitiated(), null, null, null);
      lastRun.put(key, SystemClock.uptimeMillis());
      System.err.println("[apksim] job " + j.getId() + " runs in " + key.pkg() + "/" + j.getService().getShortClassName());
      boolean more;
      if (DesktopIpc.active) {
        boolean[] out = new boolean[1];
        DesktopIpc.withPackage(key.pkg(), () -> {
          out[0] = ((JobService) c.get()).onStartJob(p);
        });
        more = out[0];
      } else {
        more = ((JobService) c.get()).onStartJob(p);
      }
      if (more) {
        runningJobs.put(key, c);
        runningParams.put(key, p);
      } else {
        finished(key, c);
      }
      return "ran job " + j.getId();
    } catch (ReflectiveOperationException | RuntimeException e) {
      System.err.println("[apksim] job " + j.getId() + " failed: " + e);
      return Answers.failed("job " + j.getId() + " failed: " + e);
    }
  }

  private void finished(JobKey key, ServiceController<? extends Service> c) {
    if (DesktopIpc.active) DesktopIpc.withPackage(key.pkg(), () -> { c.destroy(); });
    else c.destroy();
    SystemLimits.destroyed(c.get());
    JobInfo j = ShadowSimJobScheduler.getPendingJob(key.pkg(), key.namespace(), key.id());
    if (j != null && !j.isPeriodic()) {
      ShadowSimJobScheduler.cancel(key.pkg(), key.namespace(), key.id());
      if (key.pkg().equals(app.getPackageName()) && key.namespace() == null) {
        app.getSystemService(JobScheduler.class).cancel(key.id());  // keep Robolectric's primary scheduler map in sync
      }
      firstSeen.remove(key);
      lastRun.remove(key);
    }
    System.err.println("[apksim] job " + key.id() + " finished");
  }

  /** jobs | jobs run [PKG] ID | services | alarms */
  String run(String[] a) {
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
              + (runningJobs.containsKey(key) ? " running" : ""));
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

package dev.apksim;

import android.content.Context;
import android.content.Intent;
import java.time.ZoneId;
import java.util.TimeZone;
import org.robolectric.RuntimeEnvironment;
import org.robolectric.annotation.Implementation;
import org.robolectric.annotation.Implements;
import org.robolectric.shadows.ShadowAlarmManager;
import org.robolectric.util.ReflectionHelpers;

/**
 * The device's time zone: `--timezone ZONE` (-Dapksim.timezone) at each setup, before the Application exists, and the
 * `timezone ZONE` command while the app runs. Every zone source an app reads gets it: the JDK's default (java.util,
 * java.time), android.icu's, and the `user.timezone` property, which Joda-Time's DateTimeZone.getDefault() reads before
 * the JDK's default (it was left at the host's zone, so Joda dates were the host's). A change while the app runs is
 * broadcast as ACTION_TIMEZONE_CHANGED, as a device does: libraries that keep a default of their own (joda-time-android)
 * listen for it.
 */
final class TimeZones {
  private TimeZones() {}

  /**
   * The zone and `user.timezone` the JVM had before any change, for a test after one whose `timezone` changed it. The
   * zone itself, not its ID: the JVM takes legacy IDs (`-Duser.timezone=PST`) that ZoneId.of rejects.
   */
  private static TimeZone hostZone;
  private static String hostProperty;
  private static boolean changed;

  /** At each setup: the launch's zone; with no --timezone, the host's again only if a test's command changed it. */
  static synchronized void applyLaunchZone() {
    String zone = System.getProperty("apksim.timezone");
    if (zone != null) {
      set(parse(zone));
    } else if (changed) {
      set(hostZone);
      if (hostProperty == null) System.clearProperty("user.timezone");
      else System.setProperty("user.timezone", hostProperty);
    }
    changed = false;
  }

  /**
   * A zone named by the user (`--timezone`, `timezone ZONE`): any ID the JDK knows, and an unknown one is an error,
   * where TimeZone.getTimeZone would quietly give GMT. A device's zone is always a tz database ID, so the JDK's own
   * short aliases (PST, IST, JST: not in that database) become the region they stand for (America/Los_Angeles), with
   * the same rules: apps look the broadcast's ID, getprop's and user.timezone up in their own tz data (Joda's forID
   * threw for PST). EST, MST and HST are tz database zones and stay as they are.
   */
  static TimeZone parse(String id) {
    ZoneId zone = ZoneId.of(id, ZoneId.SHORT_IDS);  // throws for an unknown ID
    if (!(zone instanceof java.time.ZoneOffset) && !zone.getId().equals(id) && ZoneId.SHORT_IDS.containsKey(id)) {
      return TimeZone.getTimeZone(zone);
    }
    TimeZone tz = TimeZone.getTimeZone(id);
    return tz.getID().equals(id) ? tz : TimeZone.getTimeZone(zone);
  }

  /** `timezone ZONE` while the app runs (or in a test): the new zone, and the broadcast a device sends for it. */
  static synchronized String change(Context app, String zone) {
    TimeZone tz = parse(zone);
    set(tz);
    changed = true;
    if (app != null) {
      app.sendBroadcast(new Intent(Intent.ACTION_TIMEZONE_CHANGED).putExtra(Intent.EXTRA_TIMEZONE, tz.getID())
          .addFlags(Intent.FLAG_RECEIVER_REPLACE_PENDING | Intent.FLAG_RECEIVER_INCLUDE_BACKGROUND));
    }
    return describe();
  }

  /** The zone the app sees, and android.icu's when it differs. */
  static String describe() {
    String icu = android.icu.util.TimeZone.getDefault().getID();
    String jdk = TimeZone.getDefault().getID();
    return jdk.equals(icu) ? jdk : jdk + " (android.icu: " + icu + ")";
  }

  /**
   * ICU keeps the zone it first worked out, and a standby may have formatted a date before the launch named one, so
   * its cached zone is dropped too and taken again from the JDK's. Called inside the sandbox: ICU's classes are
   * framework classes.
   */
  private static void set(TimeZone tz) {
    if (hostZone == null) {
      hostZone = TimeZone.getDefault();  // a copy
      hostProperty = System.getProperty("user.timezone");
    }
    TimeZone.setDefault(tz);
    System.setProperty("user.timezone", tz.getID());
    android.icu.util.TimeZone.setICUDefault(null);
    SimWindow.setTimeZone(tz.getID());
  }

  /**
   * AlarmManager.setTimeZone as the system server runs it: any ID the JDK knows becomes the device's zone, as the
   * `timezone` command does (ACTION_TIMEZONE_CHANGED included). The framework's own check asks libcore's zone database,
   * which is not here, so every ID was "not an Olson ID" and a setup wizard's zone picker crashed the app. An unknown
   * ID throws IllegalArgumentException, as on a device.
   */
  @Implements(android.app.AlarmManager.class)
  public static class ShadowSimAlarmManager extends ShadowAlarmManager {
    /** Shared monitor for {@link #first}, {@link #sharedAlarms}, {@link #nextWallClockAt}, and alarm mutations. */
    private static final Object LOCK = new Object();

    /**
     * The first alarm manager of a running instance. The others (each context that asks for the service gets one) share
     * its alarms: Robolectric keeps a list per manager, but an app's alarms are its own whichever context set them, so
     * setting one again replaces it and any context can cancel it.
     */
    private static volatile ShadowSimAlarmManager first;

    /**
     * The shared {@code ShadowAlarmManager.scheduledAlarms} queue of {@link #first}, cached once so recomputing
     * {@link #nextWallClockAt} and checking due alarms never copies the queue or reflects on every call.
     */
    private static volatile java.util.Collection<? extends ScheduledAlarm> sharedAlarms;

    /**
     * Earliest trigger time (ms since epoch) of any scheduled wall-clock (RTC / RTC_WAKEUP) alarm, or
     * {@link Long#MAX_VALUE} when none is scheduled. Read lock-free on every turn of {@link Host}'s loop so frames
     * with no due wall-clock alarm allocate nothing.
     */
    private static volatile long nextWallClockAt = Long.MAX_VALUE;

    /** Nesting depth of {@link #runSet} / {@link #reset} under {@link #LOCK}, suppressing intermediate recomputes. */
    private static int inSet;

    public ShadowSimAlarmManager() {
      if (TestActivities.testRun()) return;
      synchronized (LOCK) {
        if (first == null) {
          sharedAlarms = ReflectionHelpers.getField(this, "scheduledAlarms");
          first = this;
        } else {
          ReflectionHelpers.setField(ShadowAlarmManager.class, this, "scheduledAlarms", sharedAlarms);
        }
      }
    }

    /** Clears shared alarm state between tests or after standby warm-up (SimRunner.resetState, if loaded). */
    static void resetSim() {
      synchronized (LOCK) {
        first = null;
        sharedAlarms = null;
        nextWallClockAt = Long.MAX_VALUE;
        inSet = 0;
      }
    }

    /**
     * Fires the alarms set for a time of day (RTC, RTC_WAKEUP, setAlarmClock) that the clock the app sees has reached,
     * earliest first, from Host's loop: a `clock` command makes them due, as setting the time does on a device.
     * Robolectric posts every alarm at its time minus elapsedRealtime; one counted from 1970 was decades away and never
     * fired.
     */
    static void fireWallClockAlarms() {
      long next = nextWallClockAt;
      if (next == Long.MAX_VALUE || SimClock.currentTimeMillis() < next) return;
      synchronized (LOCK) {
        ShadowSimAlarmManager manager = first;
        java.util.Collection<? extends ScheduledAlarm> alarms = sharedAlarms;
        if (manager == null || alarms == null) {
          nextWallClockAt = Long.MAX_VALUE;
          return;
        }
        long now = SimClock.currentTimeMillis();
        if (nextWallClockAt == Long.MAX_VALUE || now < nextWallClockAt) return;
        try {
          for (ScheduledAlarm a : wallClockAlarmsByLocked(now)) {
            synchronized (alarms) {
              if (!alarms.contains(a)) continue;  // cancelled or removed on a listener's executor thread
              ScheduledAlarm due = a;
              long last = lastPassed(a.getType(), a.getTriggerAtMs(), a.getIntervalMs());
              if (last != a.getTriggerAtMs()) {
                manager.reset(a, last);
                due = findReplacementLocked(a);
                if (due == null || !alarms.contains(due)) continue;
              }
              ScheduledAlarm fire = due;
              Crashes.app(() -> manager.fireAlarm(fire));
            }
          }
        } finally {
          recomputeNextWallClockLocked();
        }
      }
    }

    /** Whether one of them is due within ms: `settle` waits for it, as for a message on the main looper. */
    static boolean wallClockAlarmWithin(long ms) {
      long next = nextWallClockAt;
      if (next == Long.MAX_VALUE) return false;
      if (SimClock.frozen() != null) ms = 0;  // it reaches none that is still ahead
      long now = SimClock.currentTimeMillis();
      long horizon = ms > 0 && now > Long.MAX_VALUE - ms ? Long.MAX_VALUE : now + ms;
      if (next > horizon) return false;
      synchronized (LOCK) {
        recomputeNextWallClockLocked();
        long updated = nextWallClockAt;
        return updated != Long.MAX_VALUE && updated <= horizon;
      }
    }

    private static java.util.List<ScheduledAlarm> wallClockAlarmsByLocked(long time) {
      java.util.Collection<? extends ScheduledAlarm> alarms = sharedAlarms;
      if (alarms == null) return java.util.List.of();
      java.util.List<ScheduledAlarm> due = new java.util.ArrayList<>();
      synchronized (alarms) {
        for (ScheduledAlarm a : alarms) {
          if (wallClock(a.getType()) && a.getTriggerAtMs() <= time) due.add(a);
        }
      }
      java.util.Collections.sort(due);
      return due;
    }

    private static ScheduledAlarm findReplacementLocked(ScheduledAlarm a) {
      java.util.Collection<? extends ScheduledAlarm> alarms = sharedAlarms;
      if (alarms == null) return null;
      synchronized (alarms) {
        for (ScheduledAlarm s : alarms) {
          if (a.operation != null ? s.operation == a.operation
              : (a.onAlarmListener != null && s.onAlarmListener == a.onAlarmListener)) {
            return s;
          }
        }
      }
      return null;
    }

    private static void recomputeNextWallClockLocked() {
      java.util.Collection<? extends ScheduledAlarm> alarms = sharedAlarms;
      if (alarms == null) {
        nextWallClockAt = Long.MAX_VALUE;
        return;
      }
      long earliest = Long.MAX_VALUE;
      synchronized (alarms) {
        for (ScheduledAlarm a : alarms) {
          if (wallClock(a.getType()) && a.getTriggerAtMs() < earliest) earliest = a.getTriggerAtMs();
        }
      }
      nextWallClockAt = earliest;
    }

    private static boolean wallClock(int type) {
      return type == android.app.AlarmManager.RTC || type == android.app.AlarmManager.RTC_WAKEUP;
    }

    private void reset(ScheduledAlarm a, long triggerAtMs) {
      inSet++;
      try {
        if (a.operation != null) {
          super.set(a.getType(), triggerAtMs, a.getWindowLengthMs(), a.getIntervalMs(), a.operation, a.getWorkSource());
        } else if (a.onAlarmListener != null) {
          super.set(a.getType(), triggerAtMs, a.getWindowLengthMs(), a.getIntervalMs(),
              a.getTag(), a.onAlarmListener, a.handler, a.getWorkSource());
        }
      } finally {
        inSet--;
      }
    }

    /**
     * The last of a repeating wall-clock alarm's times that has passed: AlarmManagerService delivers one alarm for all
     * it missed. Negative triggers clamp to 0 (as AlarmManagerService does, avoiding signed overflow). A start near
     * 1970 ("now") would also be due at once in Robolectric's own schedule, and fire twice.
     */
    private static long lastPassed(int type, long triggerAtMs, long intervalMs) {
      if (TestActivities.testRun() || !wallClock(type) || intervalMs <= 0) return triggerAtMs;
      long start = Math.max(0L, triggerAtMs);
      long now = SimClock.currentTimeMillis();
      if (now <= start) return start;
      long late = now - start;
      if (late < intervalMs) return start;
      return start + (late / intervalMs) * intervalMs;
    }

    private void runSet(Runnable call) {
      synchronized (LOCK) {
        checkLimit();
        inSet++;
        try {
          call.run();
        } finally {
          inSet--;
          recomputeNextWallClockLocked();
        }
      }
    }

    @Implementation
    @Override
    protected void setTimeZone(String timeZone) {
      if (timeZone == null || timeZone.isEmpty()) return;  // AlarmManager ignores an empty ID
      try {
        parse(timeZone);
      } catch (java.time.DateTimeException e) {
        throw new IllegalArgumentException("Timezone: " + timeZone + " is not an Olson ID");
      }
      change(RuntimeEnvironment.getApplication(), timeZone);
    }

    /**
     * As AlarmManagerService: always for an app targeting below 31; else with USE_EXACT_ALARM (an install-time
     * permission, from target 33) or the SCHEDULE_EXACT_ALARM access a user gives, an app op that starts granted only
     * for an app that asks for it and targets below 33. {@code ShadowAlarmManager.setCanScheduleExactAlarms(true)} wins;
     * its {@code false} is also Robolectric's initial value, so to take the access away a test sets the app op.
     */
    @Implementation(minSdk = 31)
    @Override
    protected boolean canScheduleExactAlarms() {
      if (super.canScheduleExactAlarms()) return true;
      android.app.Application app = RuntimeEnvironment.getApplication();
      int target = app.getApplicationInfo().targetSdkVersion;
      if (target < 31) return true;
      if (target >= 33 && app.checkSelfPermission("android.permission.USE_EXACT_ALARM")
          == android.content.pm.PackageManager.PERMISSION_GRANTED) return true;
      if (!requests(app, "android.permission.SCHEDULE_EXACT_ALARM")) return false;
      Integer op = AppOpModes.set(app, "android:schedule_exact_alarm");
      if (op == null || op == android.app.AppOpsManager.MODE_DEFAULT) return target < 33;
      return op == android.app.AppOpsManager.MODE_ALLOWED;
    }

    private static boolean requests(android.app.Application app, String permission) {
      try {
        String[] all = app.getPackageManager().getPackageInfo(app.getPackageName(),
            android.content.pm.PackageManager.GET_PERMISSIONS).requestedPermissions;
        return all != null && java.util.Arrays.asList(all).contains(permission);
      } catch (android.content.pm.PackageManager.NameNotFoundException e) {
        return false;
      }
    }

    private static final int MAX_ALARMS_PER_UID = 500;

    /**
     * AlarmManagerService's cap: an app with 500 alarms may set no more, not even one that would replace an alarm it
     * has (the service counts before it looks for it). Every call that sets one asks first.
     */
    private void checkLimit() {
      if (!SystemLimits.ON || getScheduledAlarms().size() < MAX_ALARMS_PER_UID) return;
      throw new IllegalStateException("Maximum limit of concurrent alarms " + MAX_ALARMS_PER_UID + " reached for uid: "
          + android.os.UserHandle.formatUid(android.os.Process.myUid()) + ", callingPackage: "
          + RuntimeEnvironment.getApplication().getPackageName());
    }

    @Implementation
    @Override
    protected void set(int type, long triggerAtMs, android.app.PendingIntent operation) {
      runSet(() -> super.set(type, triggerAtMs, operation));
    }

    @Implementation
    @Override
    protected void set(int type, long triggerAtMs, String tag, android.app.AlarmManager.OnAlarmListener listener, android.os.Handler handler) {
      runSet(() -> super.set(type, triggerAtMs, tag, listener, handler));
    }

    @Implementation
    @Override
    protected void setRepeating(int type, long triggerAtMs, long intervalMs, android.app.PendingIntent operation) {
      runSet(() -> super.setRepeating(type, lastPassed(type, triggerAtMs, intervalMs), intervalMs, operation));
    }

    @Implementation
    @Override
    protected void setWindow(int type, long windowStartMs, long windowLengthMs, android.app.PendingIntent operation) {
      runSet(() -> super.setWindow(type, windowStartMs, windowLengthMs, operation));
    }

    @Implementation
    @Override
    protected void setWindow(int type, long windowStartMs, long windowLengthMs, String tag, android.app.AlarmManager.OnAlarmListener listener, android.os.Handler handler) {
      runSet(() -> super.setWindow(type, windowStartMs, windowLengthMs, tag, listener, handler));
    }

    @Implementation(minSdk = 34)
    @Override
    protected void setWindow(int type, long windowStartMs, long windowLengthMs, String tag, java.util.concurrent.Executor executor, android.app.AlarmManager.OnAlarmListener listener) {
      runSet(() -> super.setWindow(type, windowStartMs, windowLengthMs, tag, executor, listener));
    }

    @Implementation(minSdk = 34)
    @Override
    protected void setWindow(int type, long windowStartMs, long windowLengthMs, String tag, java.util.concurrent.Executor executor, android.os.WorkSource workSource, android.app.AlarmManager.OnAlarmListener listener) {
      runSet(() -> super.setWindow(type, windowStartMs, windowLengthMs, tag, executor, workSource, listener));
    }

    @Implementation(minSdk = 31)
    @Override
    protected void setPrioritized(int type, long windowStartMs, long windowLengthMs, String tag, java.util.concurrent.Executor executor, android.app.AlarmManager.OnAlarmListener listener) {
      runSet(() -> super.setPrioritized(type, windowStartMs, windowLengthMs, tag, executor, listener));
    }

    @Implementation
    @Override
    protected void setExact(int type, long triggerAtMs, android.app.PendingIntent operation) {
      runSet(() -> super.setExact(type, triggerAtMs, operation));
    }

    @Implementation
    @Override
    protected void setExact(int type, long triggerAtTime, String tag, android.app.AlarmManager.OnAlarmListener listener, android.os.Handler targetHandler) {
      runSet(() -> super.setExact(type, triggerAtTime, tag, listener, targetHandler));
    }

    @Implementation
    @Override
    protected void setAlarmClock(android.app.AlarmManager.AlarmClockInfo info, android.app.PendingIntent operation) {
      runSet(() -> super.setAlarmClock(info, operation));
    }

    @Implementation
    @Override
    protected void set(int type, long triggerAtMs, long windowLengthMs, long intervalMs, android.app.PendingIntent operation, android.os.WorkSource workSource) {
      runSet(() -> super.set(type, lastPassed(type, triggerAtMs, intervalMs), windowLengthMs, intervalMs, operation, workSource));
    }

    @Implementation
    @Override
    protected void set(int type, long triggerAtMs, long windowLengthMs, long intervalMs, String tag, android.app.AlarmManager.OnAlarmListener listener, android.os.Handler targetHandler, android.os.WorkSource workSource) {
      runSet(() -> super.set(type, lastPassed(type, triggerAtMs, intervalMs), windowLengthMs, intervalMs, tag, listener, targetHandler, workSource));
    }

    @Implementation
    @Override
    protected void set(int type, long triggerAtMs, long windowLengthMs, long intervalMs, android.app.AlarmManager.OnAlarmListener listener, android.os.Handler targetHandler, android.os.WorkSource workSource) {
      runSet(() -> super.set(type, lastPassed(type, triggerAtMs, intervalMs), windowLengthMs, intervalMs, listener, targetHandler, workSource));
    }

    @Implementation(minSdk = 31)
    @Override
    protected void setExact(int type, long triggerAtMs, String tag, java.util.concurrent.Executor executor, android.os.WorkSource workSource, android.app.AlarmManager.OnAlarmListener listener) {
      runSet(() -> super.setExact(type, triggerAtMs, tag, executor, workSource, listener));
    }

    @Implementation
    @Override
    protected void setInexactRepeating(int type, long triggerAtMs, long intervalMillis, android.app.PendingIntent operation) {
      runSet(() -> super.setInexactRepeating(type, lastPassed(type, triggerAtMs, intervalMillis), intervalMillis, operation));
    }

    @Implementation
    @Override
    protected void setAndAllowWhileIdle(int type, long triggerAtMs, android.app.PendingIntent operation) {
      runSet(() -> super.setAndAllowWhileIdle(type, triggerAtMs, operation));
    }

    @Implementation
    @Override
    protected void setExactAndAllowWhileIdle(int type, long triggerAtMs, android.app.PendingIntent operation) {
      runSet(() -> super.setExactAndAllowWhileIdle(type, triggerAtMs, operation));
    }

    @Implementation(minSdk = 34)
    @Override
    protected void setExactAndAllowWhileIdle(int type, long triggerAtMs, String tag, java.util.concurrent.Executor executor, android.os.WorkSource workSource, android.app.AlarmManager.OnAlarmListener listener) {
      runSet(() -> super.setExactAndAllowWhileIdle(type, triggerAtMs, tag, executor, workSource, listener));
    }

    /** Android 17 public 5-arg overload calls setImpl directly; Robolectric 4.18.1 shadows only the 6-arg WorkSource one. */
    @Implementation(minSdk = 37)
    protected void setExactAndAllowWhileIdle(
        int type,
        long triggerAtMillis,
        String tag,
        java.util.concurrent.Executor executor,
        android.app.AlarmManager.OnAlarmListener listener) {
      java.util.Objects.requireNonNull(tag);
      java.util.Objects.requireNonNull(executor);
      java.util.Objects.requireNonNull(listener);
      setExactAndAllowWhileIdle(type, triggerAtMillis, tag, executor, null, listener);
    }

    @Implementation
    @Override
    protected void cancel(android.app.PendingIntent operation) {
      synchronized (LOCK) {
        try {
          super.cancel(operation);
        } finally {
          if (inSet == 0) recomputeNextWallClockLocked();
        }
      }
    }

    @Implementation
    @Override
    protected void cancel(android.app.AlarmManager.OnAlarmListener listener) {
      synchronized (LOCK) {
        try {
          super.cancel(listener);
        } finally {
          if (inSet == 0) recomputeNextWallClockLocked();
        }
      }
    }

    @Implementation(minSdk = 34)
    @Override
    protected void cancelAll() {
      synchronized (LOCK) {
        try {
          super.cancelAll();
        } finally {
          if (inSet == 0) recomputeNextWallClockLocked();
        }
      }
    }

    @Deprecated
    @Override
    public ScheduledAlarm getNextScheduledAlarm() {
      synchronized (LOCK) {
        try {
          return super.getNextScheduledAlarm();
        } finally {
          recomputeNextWallClockLocked();
        }
      }
    }

    @Override
    public void fireAlarm(ScheduledAlarm alarm) {
      synchronized (LOCK) {
        try {
          super.fireAlarm(alarm);
        } finally {
          recomputeNextWallClockLocked();
        }
      }
    }
  }
}

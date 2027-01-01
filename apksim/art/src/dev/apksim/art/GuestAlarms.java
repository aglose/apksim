package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import java.util.LinkedHashMap;
import java.util.Map;

/** AlarmManager: alarms live as long as this launch and fire on the guest's own queues, never through the host OS. */
final class GuestAlarms {
  static final String MANAGER = "Landroid/app/AlarmManager;", INFO = "Landroid/app/AlarmManager$AlarmClockInfo;";
  private static final String P = PendingIntents.TYPE, LISTENER = "Landroid/app/AlarmManager$OnAlarmListener;", S = "Ljava/lang/String;";
  private static final long MINUTE = 60_000;

  private record Clock(long trigger, Obj show) {}
  private record Details(String tag, long window, int flags) {}
  private record Alarm(Obj task, Obj clock, int type, long trigger, long every, Details details) {}

  private final Map<Object, Alarm> scheduled = new LinkedHashMap<>();
  private final Vm vm;
  private GuestAlarms(Vm vm) { this.vm = vm; }

  static GuestAlarms of(Vm vm) { return vm.state(GuestAlarms.class, GuestAlarms::new); }

  // Listeners are told apart by identity, PendingIntents by their token.
  private static Object key(Object target) {
    return target instanceof Obj o && o.data instanceof PendingIntents.Token t ? t : new IdentityKey(target);
  }
  private record IdentityKey(Object value) {
    @Override public boolean equals(Object o) { return o instanceof IdentityKey k && k.value == value; }
    @Override public int hashCode() { return System.identityHashCode(value); }
  }

  synchronized void cancel(Object target) {
    Alarm previous = scheduled.remove(key(target));
    if (previous != null) vm.framework.loopers.remove(previous.task, previous.task);
  }

  boolean exact() {
    var manifest = vm.framework.manifest;
    if (manifest == null || manifest.requests("android.permission.USE_EXACT_ALARM") || manifest.targetSdk() < 31) return true;
    // Granted at install below target 33. From there a fresh install starts without it.
    return manifest.requests("android.permission.SCHEDULE_EXACT_ALARM");
  }

  private synchronized void schedule(Object target, int type, long trigger, long every, Obj clock, Object queue, boolean executor,
      Details details) {
    if (type < 0 || type > 3) throw new Vm.Thrown(new IllegalArgumentException("Invalid alarm type " + type));
    if (scheduled.size() >= 500)
      throw new Vm.Thrown(new IllegalStateException("Maximum limit of concurrent alarms 500 reached for uid " + Processes.uid(vm)));
    cancel(target);
    long now = type < 2 ? vm.currentTimeMillis() : vm.framework.now();
    Obj[] task = new Obj[1];
    task[0] = Tasks.of(() -> {
      synchronized (this) {
        Alarm alarm = scheduled.get(key(target));
        if (alarm == null || alarm.task != task[0]) return;
        if (every <= 0) scheduled.remove(key(target));
        else {
          long next = (type < 2 ? vm.currentTimeMillis() : vm.framework.now()) + every;
          scheduled.put(key(target), new Alarm(task[0], clock, type, next, every, details));
          if (!held(type)) vm.framework.loopers.post(task[0], task[0], every);
        }
      }
      if (target instanceof Obj o && o.data instanceof PendingIntents.Token) PendingIntents.of(vm).send(o, 0, null, null, null, false);
      else {
        Runnable tell = () -> vm.call(target, "onAlarm", "()V");
        if (executor) Tasks.execute(vm, queue, tell);
        else Tasks.post(vm, queue, tell);
      }
    });
    scheduled.put(key(target), new Alarm(task[0], clock, type, trigger, every, details));
    if (trigger <= now || !held(type)) vm.framework.loopers.post(task[0], task[0], Math.max(0, trigger - now));
  }

  /** A frozen wall clock reaches no time of day, so an alarm for one waits for the `clock` command. */
  private boolean held(int type) { return type < 2 && vm.clockFrozen(); }

  /** The `clock` command: the alarms for a time of day are due when the clock the app sees now gets there, as on a device. */
  synchronized void clockChanged() {
    long now = vm.currentTimeMillis();
    for (Alarm a : scheduled.values()) {
      if (a.type >= 2) continue;
      vm.framework.loopers.remove(a.task, a.task);
      if (a.trigger <= now || !held(a.type)) vm.framework.loopers.post(a.task, a.task, Math.max(0, a.trigger - now));
    }
  }

  // As in Restarts.alarmLine, only a one-time activity alarm close to the exit
  // signals a restart. Of several activities (getActivities) it is the one on top. ART can relaunch the app's own launcher only.
  synchronized boolean restarts(java.util.function.Predicate<Component> launcher) {
    long wall = vm.currentTimeMillis(), elapsed = vm.framework.now();
    for (var entry : scheduled.entrySet()) {
      Alarm a = entry.getValue();
      if (a.every != 0 || !(entry.getKey() instanceof PendingIntents.Token token)
          || !token.key.kind().startsWith("getActivit") || token.canceled) continue;
      long now = a.type < 2 ? wall : elapsed;
      if (a.trigger >= now - 1000 && a.trigger <= now + 5000
          && launcher.test(token.key.filters().get(token.key.filters().size() - 1).component())) return true;
    }
    return false;
  }

  synchronized String describe() {
    java.util.StringJoiner all = new java.util.StringJoiner(" ; ");
    for (Alarm a : scheduled.values()) all.add("type " + a.type + " at " + a.trigger + (a.every > 0 ? " every " + a.every + " ms" : ""));
    return all.toString();
  }

  synchronized String dumpsys() {
    StringBuilder out = new StringBuilder("Pending alarms:\n");
    for (Alarm a : scheduled.values()) {
      out.append("  ").append(vm.framework.context.pkg).append(" type=").append(a.type).append(" when=").append(a.trigger);
      if (a.details.tag != null) out.append(" tag=").append(a.details.tag);
      out.append(" window=").append(a.details.window).append(" flags=0x").append(Integer.toHexString(a.details.flags)).append('\n');
    }
    return out.toString();
  }

  private synchronized Obj nextClock() {
    Obj earliest = null;
    for (Alarm alarm : scheduled.values())
      if (alarm.clock != null && (earliest == null || ((Clock) alarm.clock.data).trigger < ((Clock) earliest.data).trigger)) earliest = alarm.clock;
    return earliest;
  }

  private void requireExact() {
    if (!exact()) throw new Vm.Thrown(new SecurityException("Caller " + vm.framework.context.pkg
        + " needs to hold android.permission.SCHEDULE_EXACT_ALARM or android.permission.USE_EXACT_ALARM to set exact alarms."));
  }

  private static Obj pending(Object target) {
    if (target == null) throw new Vm.Thrown(new IllegalArgumentException("Invalid alarm operation: null"));
    return (Obj) target;
  }

  static Object call(Vm vm, String owner, String method, Obj self, Object[] a) {
    if (self == null) return Platform.MISSING;
    GuestAlarms all = of(vm);
    if (owner.equals(INFO)) {
      return switch (method) {
        case "<init>(J" + P + ")V" -> { self.data = new Clock((long) a[0], (Obj) a[1]); yield null; }
        case "getTriggerTime()J" -> ((Clock) self.data).trigger;
        case "getShowIntent()" + P -> ((Clock) self.data).show;
        default -> Platform.MISSING;
      };
    }
    int flags = method.contains("AndAllowWhileIdle(") ? 4 : 0;
    switch (method) {
      case "canScheduleExactAlarms()Z" -> { return all.exact() ? 1 : 0; }
      case "getNextAlarmClock()" + INFO -> { return all.nextClock(); }
      case "cancel(" + P + ")V", "cancel(" + LISTENER + ")V" -> {
        if (a[0] == null) throw new Vm.Thrown(new NullPointerException("cancel() called with a null " + (method.contains("Pending") ? "PendingIntent" : "OnAlarmListener")));
        all.cancel(a[0]);
      }
      case "cancelAll()V" -> {
        synchronized (all) {
          for (Alarm alarm : all.scheduled.values()) vm.framework.loopers.remove(alarm.task, alarm.task);
          all.scheduled.clear();
        }
      }
      case "setAlarmClock(" + INFO + P + ")V" -> {
        all.requireExact();
        Obj info = (Obj) a[0];
        all.schedule(pending(a[1]), 0, ((Clock) info.data).trigger, 0, info, null, false, new Details(null, 0, 0));
      }
      case "setExact(IJ" + P + ")V", "setExactAndAllowWhileIdle(IJ" + P + ")V" -> {
        all.requireExact();
        all.schedule(pending(a[2]), (int) a[0], (long) a[1], 0, null, null, false, new Details(null, 0, flags));
      }
      case "setExactAndAllowWhileIdle(IJ" + S + "Ljava/util/concurrent/Executor;" + LISTENER + ")V" -> {
        if (a[2] == null || a[3] == null || a[4] == null) throw new Vm.Thrown(new NullPointerException());
        all.schedule(a[4], (int) a[0], (long) a[1], 0, null, a[3], true, new Details((String) a[2], 0, flags));
      }
      // Inexact alarms may run any time in their window. This one runs them at its start.
      case "set(IJ" + P + ")V", "setAndAllowWhileIdle(IJ" + P + ")V" ->
          all.schedule(pending(a[2]), (int) a[0], (long) a[1], 0, null, null, false, new Details(null, -1, flags));
      case "setWindow(IJJ" + P + ")V" ->
          all.schedule(pending(a[3]), (int) a[0], (long) a[1], 0, null, null, false, new Details(null, (long) a[2], 0));
      case "setRepeating(IJJ" + P + ")V", "setInexactRepeating(IJJ" + P + ")V" ->
          all.schedule(pending(a[3]), (int) a[0], (long) a[1], Math.max(MINUTE, (long) a[2]), null, null, false, new Details(null, -1, 0));
      case "set(IJ" + S + LISTENER + "Landroid/os/Handler;)V", "setExact(IJ" + S + LISTENER + "Landroid/os/Handler;)V" ->
          all.schedule(a[3], (int) a[0], (long) a[1], 0, null, a[4], false, new Details((String) a[2], method.startsWith("setExact(") ? 0 : -1, 0));
      case "setWindow(IJJ" + S + LISTENER + "Landroid/os/Handler;)V" ->
          all.schedule(a[4], (int) a[0], (long) a[1], 0, null, a[5], false, new Details((String) a[3], (long) a[2], 0));
      case "setWindow(IJJ" + S + "Ljava/util/concurrent/Executor;" + LISTENER + ")V" ->
          all.schedule(a[5], (int) a[0], (long) a[1], 0, null, a[4], true, new Details((String) a[3], (long) a[2], 0));
      default -> { return Platform.MISSING; } // setTime and setTimeZone need permissions no app is granted
    }
    return null;
  }
}

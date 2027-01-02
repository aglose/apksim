package dev.apksim.art;

import dev.apksim.ArtManifest;
import dev.apksim.art.Vm.Obj;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.Set;

/** The app's process as Android describes it: ActivityManager, Process, Debug, wake locks, app ops and standby. */
final class Processes {
  static final String MANAGER = "Landroid/app/ActivityManager;", MEMORY = "Landroid/app/ActivityManager$MemoryInfo;";
  static final String PROCESS = "Landroid/os/Process;", LOCK = "Landroid/os/PowerManager$WakeLock;", OPS = "Landroid/app/AppOpsManager;";
  static final String USER = "Landroid/os/UserHandle;", USAGE = "Landroid/app/usage/UsageStatsManager;", DEBUG = "Landroid/os/Debug;";
  static final String POWER = "Landroid/os/PowerManager;";
  private static final String THERMAL = "Landroid/os/PowerManager$OnThermalStatusChangedListener;";
  static final String BATTERY = "Landroid/os/BatteryManager;";
  static final String TASK = "Landroid/app/ActivityManager$TaskDescription;";
  private static final String INFO = "Landroid/app/ActivityManager$RunningAppProcessInfo;", S = "Ljava/lang/String;", LIST = "Ljava/util/List;";
  private static final long MB = 1L << 20;
  static final int UID = 10000;

  private final long started = System.nanoTime() / 1_000_000;
  private byte[] summary;

  private Processes() {}

  long started() { return started; }

  static Processes of(Vm vm) { return vm.state(Processes.class, key -> new Processes()); }

  /** The current process's name: secondary process name if spawned by ArtProcesses, else app's default process. */
  static String name(Vm vm) {
    if (vm.processes != null) return vm.processes.processName();
    ArtManifest manifest = vm.framework.manifest;
    return manifest == null || manifest.appInfo() == null ? vm.framework.context.pkg : manifest.appInfo().process();
  }

  static int uid(Vm vm) { return vm.processes != null ? vm.processes.uid() : UID; }

  static int pid() { return (int) ProcessHandle.current().pid(); }

  static int localImportance(Vm vm) {
    if (vm.processes != null) {
      Screen top = vm.framework.stack.peek();
      if (vm.processes.isOther()) return top == null ? 300 : top.started && top.resumed ? 100 : 400;
      if (top != null && top.remote != null) return 400;
    }
    if (vm.framework.behind.locked && vm.framework.behind.away && !vm.framework.behind.home) return 325; // IMPORTANCE_TOP_SLEEPING
    if (vm.framework.behind.away || vm.framework.stack.isEmpty()) return 400; // IMPORTANCE_CACHED
    return 100; // IMPORTANCE_FOREGROUND
  }

  private static final class Lock {
    int count;
    boolean counted = true, held;
    long until;
  }

  private static Obj tasks(Vm vm, String type) {
    Obj info = vm.allocate(type);
    var screens = vm.framework.stack;
    Screen top = screens.peek(), base = screens.peekLast();
    if (top != null) {
      Beans.set(info, "topActivity", Component.peer(new Component(vm.framework.context.pkg, top.info.name())));
      Beans.set(info, "baseActivity", Component.peer(new Component(vm.framework.context.pkg, base.info.name())));
      Beans.set(info, "baseIntent", Intents.copy(top.task.base));
      Beans.set(info, "isRunning", 1);
      Beans.set(info, "isVisible", 1);
      Beans.set(info, "numActivities", screens.size());
      Beans.set(info, "numRunning", screens.size());
      Beans.set(info, "id", top.task.id);
      Beans.set(info, "taskId", top.task.id);
    }
    return info;
  }

  private static Object manager(Vm vm, String method, Object[] a) {
    AndroidContext context = vm.framework.context;
    switch (method) {
      case "isLowRamDevice()Z", "isBackgroundRestricted()Z", "isRunningInTestHarness()Z", "isRunningInUserTestHarness()Z", "isUserAMonkey()Z",
           "isInLockTaskMode()Z", "getLockTaskModeState()I" -> { return 0; }
      case "isLowMemoryKillReportSupported()Z" -> { return 1; }
      case "getMemoryClass()I", "getLargeMemoryClass()I" -> { return (int) (Runtime.getRuntime().maxMemory() >>> 20); }
      case "getLauncherLargeIconDensity()I" -> { return 480; }
      case "getLauncherLargeIconSize()I" -> { return 96; }
      case "getDeviceConfigurationInfo()Landroid/content/pm/ConfigurationInfo;" -> {
        return Beans.make(vm, "Landroid/content/pm/ConfigurationInfo;", "reqTouchScreen", vm.framework.tv ? 1 : 3, "reqKeyboardType", 1,
            "reqNavigation", vm.framework.tv ? 2 : 1, "reqInputFeatures", 3, "reqGlEsVersion", SoftwareEgl.ES_MAJOR << 16);
      }
      case "getRunningAppProcesses()" + LIST -> {
        if (vm.processes != null) return vm.processes.runningProcesses();
        return new ArrayList<>(List.of(Beans.make(vm, INFO, "pid", pid(), "uid", uid(vm), "processName", name(vm),
            "pkgList", new String[]{context.pkg}, "importance", localImportance(vm))));
      }
      case "getMyMemoryState(" + INFO + ")V" -> {
        Obj info = (Obj) a[0];
        Beans.set(info, "importance", localImportance(vm));
        Beans.set(info, "processName", name(vm));
        Beans.set(info, "pid", pid());
        Beans.set(info, "uid", uid(vm));
        return null;
      }
      case "getMemoryInfo(" + MEMORY + ")V" -> {
        // Same 8 GiB phone and heap accounting as ShadowSimActivityManager on the default engine.
        Runtime heap = Runtime.getRuntime();
        long available = Math.max(432 * MB, 4600 * MB - (heap.totalMemory() - heap.freeMemory()));
        ((Obj) a[0]).fields = new HashMap<>(Map.of("advertisedMem", 8192 * MB, "totalMem", 7600 * MB,
            "availMem", available, "freeMem", Math.max(216 * MB, available - 2600 * MB),
            "threshold", 216 * MB, "lowMemory", 0));
        return null;
      }
      case "getProcessMemoryInfo([I)[Landroid/os/Debug$MemoryInfo;" -> {
        int[] pids = (int[]) a[0];
        Object all = Interpreter.newArray(vm, "[Landroid/os/Debug$MemoryInfo;", pids.length);
        int mine = pid(), used = heapKiB();
        for (int i = 0; i < pids.length; i++) {
          Obj entry = vm.allocate("Landroid/os/Debug$MemoryInfo;");
          memory(entry, pids[i] == mine ? used : 0);
          Interpreter.arrayPut(vm, all, i, entry);
        }
        return all;
      }
      // Every run is a fresh install: no earlier process of this app has ended.
      case "getHistoricalProcessExitReasons(" + S + "II)" + LIST, "getHistoricalProcessStartReasons(I)" + LIST -> { return new ArrayList<>(); }
      case "getProcessesInErrorState()" + LIST -> { return null; }
      case "setProcessStateSummary([B)V" -> {
        if (a[0] != null && ((byte[]) a[0]).length > 128) throw new Vm.Thrown(new IllegalArgumentException("Data is too long"));
        of(vm).summary = a[0] == null ? null : ((byte[]) a[0]).clone();
        return null;
      }
      case "getRunningServices(I)" + LIST -> { return Services.of(vm).infos((int) a[0]); }
      case "moveTaskToFront(II)V", "moveTaskToFront(IILandroid/os/Bundle;)V" -> {
        AppTask task = AppTask.current(vm.framework);
        if (task != null && (int) a[0] == task.id) vm.framework.loopers.postMain(vm.framework.behind::front); // the app's one task
        return null;
      }
      case "getRunningTasks(I)" + LIST -> { return new ArrayList<>(List.of(tasks(vm, "Landroid/app/ActivityManager$RunningTaskInfo;"))); }
      case "getRecentTasks(II)" + LIST -> { return new ArrayList<>(List.of(tasks(vm, "Landroid/app/ActivityManager$RecentTaskInfo;"))); }
      case "getAppTasks()" + LIST -> { return AppTask.handles(vm); }
      case "killBackgroundProcesses(" + S + ")V" -> { return null; } // only this app's foreground process exists, which it spares
      case "isActivityStartAllowedOnDisplay(Landroid/content/Context;ILandroid/content/Intent;)Z" -> { return (int) a[1] == 0 ? 1 : 0; }
      case "getAppTaskThumbnailSize()Landroid/util/Size;" -> {
        Obj size = vm.allocate("Landroid/util/Size;");
        vm.call(size, "<init>", "(II)V", vm.framework.width / 4, vm.framework.height / 4);
        return size;
      }
    }
    return Platform.MISSING;
  }

  private static int heapKiB() {
    Runtime heap = Runtime.getRuntime();
    return (int) (heap.totalMemory() - heap.freeMemory() >> 10);
  }

  private static void memory(Obj info, int used) {
    Beans.set(info, "dalvikPss", used);
    Beans.set(info, "dalvikPrivateDirty", used);
    Beans.set(info, "totalPss", used);
    Beans.set(info, "totalPrivateDirty", used);
  }

  private static Object process(Vm vm, String method, Object[] a) {
    switch (method) {
      case "getStartElapsedRealtime()J", "getStartUptimeMillis()J", "getStartRequestedElapsedRealtime()J", "getStartRequestedUptimeMillis()J" -> {
        return of(vm).started;
      }
      case "getElapsedCpuTime()J" -> { return ProcessHandle.current().info().totalCpuDuration().map(d -> d.toMillis()).orElse(0L); }
      case "is64Bit()Z", "supportsProcesses()Z" -> { return 1; }
      case "isIsolated()Z", "isSdkSandbox()Z" -> { return 0; }
      case "isApplicationUid(I)Z" -> { return (int) a[0] % 100000 >= 10000 && (int) a[0] % 100000 <= 19999 ? 1 : 0; }
      case "myPid()I" -> { return pid(); }
      case "myTid()I" -> { return vm.threads.tid(); }
      case "myUid()I" -> { return uid(vm); }
      case "myUserHandle()" + USER -> { return vm.framework.context.instance(USER); }
      case "myProcessName()" + S -> { return name(vm); }
      case "getUidForName(" + S + ")I", "getGidForName(" + S + ")I" -> {
        return switch ((String) a[0]) { case "root" -> 0; case "system" -> 1000; case "shell" -> 2000; case "u0_a0" -> UID; default -> -1; };
      }
      case "setThreadPriority(I)V", "setThreadPriority(II)V", "getThreadPriority(I)I" -> {
        boolean set = method.startsWith("set");
        int tid = set && a.length == 1 ? 0 : (int) a[0];
        GuestThreads.State state = tid == 0 ? (GuestThreads.State) vm.threads.current().data : vm.threads.findByTid(tid);
        if (state == null) throw new Vm.Thrown(new IllegalArgumentException("unknown tid"));
        if (!set) return state.nice;
        state.nice = Math.max(-20, Math.min(19, (int) a[a.length - 1]));
        return null;
      }
      case "killProcess(I)V", "sendSignal(II)V" -> {
        int signal = a.length == 1 ? 9 : (int) a[1];
        int targetPid = (int) a[0];
        if (signal == 0) return null;
        if (targetPid != pid()) {
          if (vm.processes != null && (signal == 9 || signal == 15)) {
            vm.processes.kill(targetPid);
          }
          return null;
        }
        if (signal != 9 && signal != 15) return Platform.MISSING;
        if (vm.processes != null) vm.processes.sendPending();
        return vm.call(vm.runtime, "halt", "(I)V", 128 + signal);
      }
    }
    return Platform.MISSING;
  }

  private static Object debug(String method, Object[] a) {
    Runtime heap = Runtime.getRuntime();
    if (method.equals("getRuntimeStat(Ljava/lang/String;)Ljava/lang/String;")) return ((java.util.Map<?, ?>) DeviceFacts.debug("getRuntimeStats()")).get(a[0]);
    if (method.equals("getRuntimeStats()Ljava/util/Map;") || method.endsWith("()I") && DeviceFacts.debug(method) != Platform.MISSING) return DeviceFacts.debug(method);
    return switch (method) {
      case "isDebuggerConnected()Z", "waitingForDebugger()Z", "getThreadAllocCount()I", "getThreadAllocSize()I",
           "getGlobalAllocCount()I", "getGlobalAllocSize()I", "getGlobalFreedCount()I", "getGlobalFreedSize()I" -> 0;
      // The engine has no separate native heap to report: bitmaps and buffers live in this process's one heap.
      case "getNativeHeapSize()J" -> heap.totalMemory();
      case "getNativeHeapAllocatedSize()J" -> heap.totalMemory() - heap.freeMemory();
      case "getNativeHeapFreeSize()J" -> heap.freeMemory();
      case "getPss()J", "getRss()J" -> heap.totalMemory() - heap.freeMemory() >> 10;
      case "threadCpuTimeNanos()J" -> ArmLooper.clock(3);
      case "attachJvmtiAgent(Ljava/lang/String;Ljava/lang/String;Ljava/lang/ClassLoader;)V" -> GuestMocks.agent((String) a[0]) ? null : Platform.MISSING;
      case "getMemoryInfo(Landroid/os/Debug$MemoryInfo;)V" -> { memory((Obj) a[0], heapKiB()); yield null; }
      default -> Platform.MISSING;
    };
  }

  private static Object lock(Vm vm, String method, Obj self, Object[] a) {
    Lock lock;
    synchronized (self) {
      if (!(self.data instanceof Lock)) self.data = new Lock();
      lock = (Lock) self.data;
    }
    synchronized (lock) {
      long now = vm.framework.now();
      if (lock.until != 0 && now >= lock.until) { lock.count = 0; lock.held = false; lock.until = 0; } // acquire(timeout) ran out
      switch (method) {
        case "acquire()V", "acquire(J)V" -> {
          lock.count++;
          lock.held = true;
          lock.until = a.length == 0 ? 0 : now + (long) a[0];
        }
        case "release()V", "release(I)V" -> {
          if (lock.count > 0) lock.count--;
          else if (lock.counted) throw new Vm.Thrown(new RuntimeException("WakeLock under-locked"));
          if (lock.count == 0 || !lock.counted) { lock.held = false; lock.count = 0; lock.until = 0; }
        }
        case "isHeld()Z" -> { return lock.held ? 1 : 0; }
        case "setReferenceCounted(Z)V" -> lock.counted = (int) a[0] != 0;
        case "setWorkSource(Landroid/os/WorkSource;)V" -> {} // battery accounting, which an app cannot read
        default -> { return Platform.MISSING; }
      }
      return null;
    }
  }

  private static final Set<String> NO_OP = Set.of("android.permission.INTERNET", "android.permission.WAKE_LOCK", "android.permission.ACCESS_NETWORK_STATE");

  private static Object ops(Vm vm, String method, Object[] a) {
    String name = method.substring(0, method.indexOf('('));
    switch (name) {
      case "permissionToOp" -> {
        String permission = (String) a[0];
        return permission == null || !permission.startsWith("android.permission.") || NO_OP.contains(permission) ? null
            : "android:" + switch (permission.substring(19)) {
              case "ACCESS_COARSE_LOCATION" -> "coarse_location";
              case "ACCESS_FINE_LOCATION" -> "fine_location";
              case "POST_NOTIFICATIONS" -> "post_notification";
              case "SYSTEM_ALERT_WINDOW" -> "system_alert_window";
              case "PACKAGE_USAGE_STATS" -> "get_usage_stats";
              default -> permission.substring(19).toLowerCase(java.util.Locale.ROOT);
            };
      }
      case "startWatchingMode", "stopWatchingMode", "startWatchingActive", "stopWatchingActive" -> { return null; } // modes never change here
      case "setOnOpNotedCallback" -> { return null; } // no operation of this device notes private data
      case "finishOp", "finishProxyOp" -> { return null; }
      case "isOpActive" -> { return 0; }
      case "checkPackage" -> {
        if (vm.framework.context.pkg.equals(a[1]) && (int) a[0] == UID) return null;
        throw new Vm.Thrown(new SecurityException("Package " + a[1] + " does not belong to " + a[0]));
      }
    }
    if (!method.endsWith(")I") || !(a[0] instanceof String op)) return Platform.MISSING;
    boolean quiet = name.endsWith("NoThrow") || name.endsWith("Raw");
    int mode = mode(vm, op, a);
    if (mode == 2 && !quiet) throw new Vm.Thrown(new SecurityException("Not allowed: " + op));
    return mode;
  }

  /** MODE_ALLOWED for a permission the app holds, MODE_IGNORED without it, MODE_DEFAULT for settings nobody has changed. */
  private static int mode(Vm vm, String op, Object[] a) {
    AndroidContext context = vm.framework.context;
    for (int i = 1; i < a.length; i++) if (a[i] instanceof Integer uid && uid != UID) return 2;
    return switch (op) {
      case "android:post_notification" -> context.permission(AndroidContext.NOTIFY) == 0 ? 0 : 1;
      case "android:get_usage_stats", "android:system_alert_window", "android:write_settings", "android:request_install_packages",
           "android:manage_external_storage", "android:manage_media", "android:schedule_exact_alarm" -> 3;
      case "android:picture_in_picture", "android:run_in_background", "android:run_any_in_background", "android:audio_media_volume" -> 0;
      default -> context.permission("android.permission." + op.substring(op.indexOf(':') + 1).toUpperCase(java.util.Locale.ROOT)) == 0 ? 0 : 1;
    };
  }

  static Object call(Vm vm, String owner, String method, Obj self, Object[] a) {
    switch (owner) {
      case MANAGER -> { return manager(vm, method, a); }
      case MEMORY -> { return method.equals("<init>()V") ? null : Platform.MISSING; }
      case PROCESS -> { return process(vm, method, a); }
      case POWER -> {
        switch (method) {
          case "isPowerSaveMode()Z" -> { return ArtBattery.of(vm).saver() ? 1 : 0; }
          case "getCurrentThermalStatus()I" -> { return Thermal.of(vm).status(); }
          case "getThermalHeadroom(I)F" -> { return Float.floatToRawIntBits(Thermal.of(vm).headroom()); }
          case "getThermalHeadroomThresholds()Ljava/util/Map;" -> { return Thermal.thresholds(); }
          case "addThermalStatusListener(" + THERMAL + ")V",
               "addThermalStatusListener(Ljava/util/concurrent/Executor;" + THERMAL + ")V" -> {
            Object listener = a[a.length - 1];
            if (listener == null || a[0] == null) throw new Vm.Thrown(new NullPointerException());
            Thermal.of(vm).add(a.length == 1 ? null : a[0], listener);
            return null;
          }
          case "removeThermalStatusListener(" + THERMAL + ")V" -> {
            if (a[0] == null) throw new Vm.Thrown(new NullPointerException());
            Thermal.of(vm).remove(a[0]);
            return null;
          }
        }
      }
      case LOCK -> { return self == null ? Platform.MISSING : lock(vm, method, self, a); }
      case OPS -> { return ops(vm, method, a); }
      case DEBUG -> { return debug(method, a); }
      case TASK -> {
        if (method.startsWith("<init>") && method.endsWith("I)V") && a.length == 3 && (int) a[2] != 0 && (int) a[2] >>> 24 != 255)
          throw Platform.error(vm, "Ljava/lang/RuntimeException;", "A TaskDescription's primary color should be opaque");
      }
      case "Landroid/app/ActivityManager$AppTask;" -> {
        AppTask task = (AppTask) self.data;
        if (task == null || task != AppTask.current(vm.framework))
          throw new Vm.Thrown(new IllegalArgumentException("Unable to find task ID " + (task == null ? -1 : task.id)));
        switch (method) {
          case "finishAndRemoveTask()V" -> { task.remove(vm.framework); return null; }
          case "getTaskInfo()Landroid/app/ActivityManager$RecentTaskInfo;" -> { return tasks(vm, "Landroid/app/ActivityManager$RecentTaskInfo;"); }
          case "moveToFront()V" -> { vm.framework.loopers.postMain(vm.framework.behind::front); return null; }
          case "setExcludeFromRecents(Z)V" -> { task.exclude((int) a[0] != 0); return null; }
          case "startActivity(Landroid/content/Context;Landroid/content/Intent;Landroid/os/Bundle;)V" -> {
            return vm.call(a[0], "startActivity", "(Landroid/content/Intent;Landroid/os/Bundle;)V", a[1], a[2]);
          }
        }
      }
      case USER -> {
        switch (method) {
          case "getUserHandleForUid(I)" + USER -> {
            int user = (int) a[0] / 100000;
            if (user == 0) return vm.framework.context.instance(USER);
            Obj other = vm.allocate(USER);
            other.data = user;
            return other;
          }
          case "writeToParcel(" + USER + Parcels.TYPE + ")V" -> {
            Parcels p = Parcels.of(a[1]);
            p.writeInt(a[0] == null ? -10000 : ((Obj) a[0]).data instanceof Integer id ? id : 0);
            return null;
          }
          case "readFromParcel(" + Parcels.TYPE + ")" + USER -> {
            int u = Parcels.of(a[0]).readInt();
            return u == -10000 ? null : vm.callStatic(USER, "getUserHandleForUid", "(I)" + USER, u * 100000);
          }
          case "hashCode()I" -> { return self.data instanceof Integer id ? id : 0; }
          case "equals(Ljava/lang/Object;)Z" -> {
            return a[0] instanceof Obj o && o.type.equals(USER) && java.util.Objects.equals(o.data, self.data) ? 1 : 0;
          }
          case "toString()" + S -> { return "UserHandle{" + (self.data instanceof Integer id ? id : 0) + "}"; }
          case "describeContents()I" -> { return 0; }
        }
      }
      case USAGE -> {
        // The app is in use, and nothing recorded how it was used before.
        switch (method) {
          case "getAppStandbyBucket()I" -> { return 10; }
          case "isAppInactive(" + S + ")Z" -> { return 0; }
          case "queryUsageStats(IJJ)" + LIST, "queryConfigurations(IJJ)" + LIST, "queryEventStats(IJJ)" + LIST -> { return new ArrayList<>(); }
          case "queryAndAggregateUsageStats(JJ)Ljava/util/Map;" -> { return new HashMap<>(); }
          case "queryEvents(JJ)Landroid/app/usage/UsageEvents;", "queryEventsForSelf(JJ)Landroid/app/usage/UsageEvents;" -> {
            return vm.allocate("Landroid/app/usage/UsageEvents;");
          }
        }
      }
      case BATTERY -> {
        switch (method) {
          case "getIntProperty(I)I" -> {
            Long value = ArtBattery.of(vm).property((int) a[0]);
            return value != null ? value.intValue() : vm.framework.targetSdk() < 28 ? 0 : Integer.MIN_VALUE;
          }
          case "getLongProperty(I)J" -> {
            Long value = ArtBattery.of(vm).property((int) a[0]);
            return value != null ? value : Long.MIN_VALUE;
          }
          case "isCharging()Z" -> { return ArtBattery.of(vm).charging() ? 1 : 0; }
          case "getStringProperty(I)" + S -> { return null; }
        }
      }
    }
    return Platform.MISSING;
  }
}

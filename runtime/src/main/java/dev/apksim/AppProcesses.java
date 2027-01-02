package dev.apksim;

import android.app.ActivityManager;
import android.app.Application;
import android.app.PendingIntent;
import android.app.job.JobInfo;
import android.app.job.JobWorkItem;
import android.content.BroadcastReceiver;
import android.content.ComponentName;
import android.content.Context;
import android.content.Intent;
import android.content.ServiceConnection;
import android.content.pm.ActivityInfo;
import android.content.pm.PackageInfo;
import android.content.pm.PackageManager;
import android.content.pm.ProviderInfo;
import android.content.pm.ResolveInfo;
import android.content.pm.ServiceInfo;
import android.net.Uri;
import android.os.Binder;
import android.os.Bundle;
import android.os.Handler;
import android.os.IBinder;
import android.os.Looper;
import android.os.Parcel;
import android.os.Parcelable;
import android.os.RemoteException;
import android.os.SystemClock;
import java.io.BufferedReader;
import java.io.IOException;
import java.io.InputStreamReader;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.HashMap;
import java.util.IdentityHashMap;
import java.util.LinkedHashMap;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Map;
import java.util.Properties;
import java.util.Set;
import java.util.concurrent.CompletableFuture;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.Executor;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.Future;
import java.util.concurrent.ScheduledExecutorService;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.atomic.AtomicBoolean;
import java.util.concurrent.atomic.AtomicInteger;
import java.util.function.Consumer;
import java.util.function.Predicate;
import org.robolectric.RuntimeEnvironment;
import org.robolectric.Shadows;
import org.robolectric.annotation.Implementation;
import org.robolectric.annotation.Implements;
import org.robolectric.shadow.api.Shadow;
import org.robolectric.shadows.ApksimResults;
import org.robolectric.shadows.ShadowActivity;
import org.robolectric.shadows.ShadowApplication;
import org.robolectric.shadows.ShadowPendingIntent;
import org.robolectric.util.ReflectionHelpers;

/**
 * An app's other processes ({@code android:process}), with {@code --processes declared} (docs/internals/app-processes.md;
 * issue 877). Each process the manifest names is an apksim instance of its own, headless, started
 * the first time something calls into it, as a device starts one. It has the app's data slot, uid and permissions, and
 * its own Application, statics, native libraries and pid.
 *
 * <p>The app's default process, the launch's, starts the others and is where they find each other. Every process hands
 * out a {@link Node}, a binder over {@link RemoteBinders}, whose calls are what ActivityThread takes from the system on
 * a device: bind and start a service, publish a provider, deliver a broadcast. A component of this process is handled as
 * it always was; one of another process goes to that process's node.
 *
 * <p>Off (the default), {@link #on} is false and each hook is that one check.
 */
final class AppProcesses {
  /** Whether the app's processes are apart: this is one of them. Set once, before any code of the app's. */
  static volatile boolean on;

  /** What a process the default one started is told: null in the default process. */
  private record Told(String name, Path data, String slot, int uid, String endpoint, int handle, List<String> permissions) {}

  private static volatile Told told;

  /** How long a process may take to start, a cold JVM on a busy machine included. */
  private static final long START_MS = 60_000;
  /** A service's process that ends is started again for its bindings after this, as ActiveServices does. */
  private static final long RESTART_MS = 1_000;
  /** Unless it ended this often within {@link #LOOP_MS}: then the bindings stay disconnected. */
  private static final int LOOP = 4;
  private static final long LOOP_MS = 60_000;

  private AppProcesses() {}

  // ---------------------------------------------------------------- this process

  /** From Main, once the launch's options are set. False when this process was to be another's and cannot. */
  static boolean launch() {
    String file = System.getProperty("apksim.process");
    if (file == null) {
      on = "declared".equals(System.getProperty("apksim.processes")) && System.getProperty("apksim.instrument") == null
          && !BeamSandbox.ON;
      String network = System.getProperty("apksim.network", ""), unmatched = System.getProperty("apksim.networkUnmatched", "");
      if (on && (network.startsWith("record:") || unmatched.startsWith("fetch:"))) {
        System.err.println("[apksim] --processes declared cannot record the network: each process would write the file");
        return false;
      }
      SimKeyStore.shared = on;
      return true;
    }
    Path f = Path.of(file);
    Properties p = new Properties();
    try (var in = Files.newBufferedReader(f)) {
      p.load(in);
    } catch (IOException e) {
      System.err.println("[apksim] --process is for apksim's own use: " + e);
      return false;
    }
    try {
      Files.deleteIfExists(f);  // it names the binder endpoint's key
    } catch (IOException e) {
      // In the starting process's scratch folder, which goes with it.
    }
    if (p.containsKey("splits")) System.setProperty("apksim.splits", p.getProperty("splits"));
    System.setProperty("apksim.clockOffset", p.getProperty("clock"));
    if (p.containsKey("frozen")) System.setProperty("apksim.clock", p.getProperty("frozen"));
    ProcessDevice.take(p);
    String permissions = p.getProperty("permissions");
    told = new Told(p.getProperty("name"), Path.of(p.getProperty("data")), p.getProperty("slot"),
        Integer.parseInt(p.getProperty("uid")), p.getProperty("endpoint"), Integer.parseInt(p.getProperty("handle")),
        permissions.isEmpty() ? List.of() : List.of(permissions.split(",")));
    SimKeyStore.shared = true;
    return on = true;
  }

  /** Whether this is a process the app's default one started. */
  static boolean other() {
    return told != null;
  }

  /** This process's name: DEFAULT_NAME, the application's, in the default process. */
  static String name(String defaultName) {
    Told t = told;
    return t == null ? defaultName : t.name;
  }

  /** The app's uid, or -1 in the default process, whose own is the app's. */
  static int uid() {
    Told t = told;
    return t == null ? -1 : t.uid;
  }

  /** The data slot of the app's default process, which holds its lock; null in that process. */
  static Path data() {
    Told t = told;
    return t == null ? null : t.data;
  }

  static String slot() {
    return told.slot;
  }

  private static Application app() {
    return RuntimeEnvironment.getApplication();
  }

  static String defaultName() {
    String p = app().getApplicationInfo().processName;
    return p != null ? p : app().getPackageName();
  }

  static String self() {
    return name(defaultName());
  }

  /**
   * Before Application.onCreate, once this process's providers are up, as a device publishes them then: this process
   * can be called from here on. A service it is asked for waits for the main thread, and so for onCreate.
   */
  static void ready() {
    PROVIDERS.complete(null);
    Told t = told;
    if (t == null) return;
    ProcessDevice.ready();
    Inspect.ownRevisions();
    try {
      attachTo(t);
    } catch (RemoteException e) {
      throw new IllegalStateException("the app's default process is gone", e);
    }
  }

  private static void attachTo(Told t) throws RemoteException {
    Parcel data = request();
    data.writeString(t.name);
    data.writeInt(android.os.Process.myPid());
    data.writeStrongBinder(node());
    Parcel reply = call(hub(), ATTACH, data);
    synchronized (ProcessNotifications.ORDER) {  // another thread may be in the middle of a change, not yet pending
      for (int n = reply.readInt(); n > 0; n--) ProcessNotifications.apply(ProcessNotifications.Change.read(reply), defaultName());
    }
    ProcessClipboard.take(reply);
    reply.recycle();
    ProcessClipboard.follow();
  }

  private static IBinder hub;

  /** In a process of the app's other than the default one: the default one's node. From the app's first line on. */
  private static synchronized IBinder hub() throws RemoteException {
    if (hub != null) return hub;
    try {
      IBinder b = RemoteBinders.get(told.endpoint, told.handle);
      b.linkToDeath(() -> Runtime.getRuntime().halt(0), 0);  // the app's default process is gone, and its slot's lock
      return hub = b;
    } catch (IOException e) {
      throw new android.os.DeadObjectException(e.toString());
    }
  }

  /** Done once this process has its own data slot, and so may start another: before its providers are made. */
  private static final CompletableFuture<Void> SLOT = new CompletableFuture<>();
  /** Done once this process's providers are made. */
  private static final CompletableFuture<Void> PROVIDERS = new CompletableFuture<>();

  static void slotTaken() {
    SLOT.complete(null);
  }

  /** The permissions the app holds now, in a process that starts: the user may have granted some since the launch. */
  static void grantPermissions(Application app) {
    Told t = told;
    if (t != null) permissions(app, t.permissions);
  }

  private static void permissions(Application app, List<String> granted) {
    List<String> denied = new ArrayList<>(requested(app));
    denied.removeAll(granted);
    Shadows.shadowOf(app).grantPermissions(granted.toArray(new String[0]));
    Shadows.shadowOf(app).denyPermissions(denied.toArray(new String[0]));
  }

  private static List<String> requested(Application app) {
    try {
      PackageInfo pi = app.getPackageManager().getPackageInfo(app.getPackageName(), PackageManager.GET_PERMISSIONS);
      return pi.requestedPermissions == null ? List.of() : List.of(pi.requestedPermissions);
    } catch (PackageManager.NameNotFoundException e) {
      return List.of();
    }
  }

  private static List<String> granted(Application app) {
    List<String> l = new ArrayList<>();
    for (String p : requested(app)) if (app.checkSelfPermission(p) == PackageManager.PERMISSION_GRANTED) l.add(p);
    return l;
  }

  // ---------------------------------------------------------------- the default process: starting the others

  /** Another process of the app, as the default one knows it. */
  private static final class Other {
    final String name;
    final CompletableFuture<IBinder> node = new CompletableFuture<>();
    volatile int pid;
    volatile Process jvm;
    /** Another of the app's processes killed it. */
    volatile boolean killed;
    /** What it ended with, once {@link #status} has asked. */
    private Integer status;
    /** Of what it changed before it attached, for it to have then; guarded by ProcessNotifications.ORDER. */
    final List<ProcessNotifications.Change> acks = new ArrayList<>();
    /** The last of the device's changes it started with (ProcessDevice). */
    volatile int changes;

    Other(String name) {
      this.name = name;
    }

    /** What it ended with, which can come a little after its binder's end; 0 when that is not known, or it was killed. */
    synchronized int status() {
      if (status != null) return status;
      status = 0;
      try {
        if (killed) return status;
        if (jvm != null && jvm.waitFor(pid == 0 ? 0 : 2000, TimeUnit.MILLISECONDS)) status = jvm.exitValue();
        else if (pid == 0) status = 1;  // it never came up
      } catch (InterruptedException e) {
        Thread.currentThread().interrupt();
      }
      return status;
    }
  }

  private static final Map<String, Other> OTHERS = new LinkedHashMap<>();
  /** The last of each name that has ended. */
  private static final Map<String, Other> ENDS = new ConcurrentHashMap<>();

  /** The status process NAME last ended with, 0 for none. */
  static int status(String name) {
    Other o = ENDS.get(name);
    return o == null ? 0 : o.status();
  }

  /** The status the process NAME that had NODE ended with, 0 while it runs. */
  static int status(String name, IBinder node) {
    Other o = ENDS.get(name);
    return o == null || o.node.isCompletedExceptionally() || o.node.getNow(null) != node ? 0 : o.status();
  }

  /** The node of process NAME, started if START and it does not run; null when it does not run or could not start. */
  private static IBinder started(String name, boolean start) {
    Other o;
    boolean mine = false;
    synchronized (OTHERS) {
      o = OTHERS.get(name);
      if (o == null) {
        if (!start) return null;
        OTHERS.put(name, o = new Other(name));
        mine = true;
      }
    }
    Other other = o;
    if (mine) {
      try {
        SLOT.get(START_MS, TimeUnit.MILLISECONDS);  // (a call from attachBaseContext comes before it)
        start(other);
      } catch (Exception e) {
        other.node.completeExceptionally(e);
      }
    } else if (!start && !other.node.isDone()) {
      return null;
    }
    try {
      return other.node.get(START_MS, TimeUnit.MILLISECONDS);
    } catch (InterruptedException e) {
      Thread.currentThread().interrupt();
      return null;
    } catch (Exception e) {
      if (mine) System.err.println("[apksim] process " + name + " did not start: " + (e.getCause() != null ? e.getCause() : e));
      gone(other);
      return null;
    }
  }

  /**
   * The launch's options that say what the device and the app are, which each of the app's processes shares. Not where
   * the launch is controlled from, what it records or what it starts; nor what the data slot has once the default
   * process has set it up ({@code health.N}, {@code sdcard.N}). A new option of the first kind goes here.
   */
  private static final Set<String> SHARED = Set.of("device", "fold", "deviceKind", "deviceProfile", "skinShape", "skin",
      "skinsDir", "skinsShared", "appearance", "locale", "timezone", "fontScale", "permissions", "serial", "features",
      "skipLibraries", "bluetooth", "wifi", "cellular", "wifiSignal", "animScale", "nativeFallthrough", "logcat", "classCache",
      "baselineProfile", "compatTable", "providerFailures", "networkProfile", "networkHost", "networkTrust", "debugInfo",
      "crashes", "vpn", "network", "networkMatch", "networkUnmatched", "networkIgnoreQuery", "networkIgnoreHeader", "networkLoose",
      "networkReplayTiming", "networkReplayMark", "networkRedact", "audio", "mute", "virtualAudio", "aaudio", "video", "camera",
      "cameraSizes", "mic", "location", "sensors", "ble", "biometricsEnrolled", "biometricsAutoMatch", "moveSharedData",
      "firstInstallTime", "systemLimits", "anrTimeout", "noAutofill", "statusBar", "navBar", "maxFps", "windowExtensions", "touchMode", "webview", "experimental.gmsLocation", "gles", "gles.dir", "gles.sdk", "gles.installed",
      "snapshot", "uiInspect", "noGpu", "gpuBitmaps", "cpuLayerEffects", "agslCpu", "caretBlink", "realViewAnimations", "uiVectorAnimations");  // what is drawn, and how
  private static final List<String> SHARED_GROUPS = List.of("apksim.build.", "apksim.setting.", "apksim.ble.", "apksim.sysfs.");

  private static void start(Other o) throws IOException {
    long t0 = System.nanoTime();
    Application app = app();
    Properties p = new Properties();
    p.setProperty("name", o.name);
    p.setProperty("data", Host.dataDir().toString());
    p.setProperty("slot", Storage.heldSlot());
    p.setProperty("uid", String.valueOf(android.os.Process.myUid()));
    p.setProperty("endpoint", RemoteBinders.endpoint());
    p.setProperty("handle", String.valueOf(RemoteBinders.export(node())));
    p.setProperty("clock", String.valueOf(SimClock.offset()));  // as it runs now, not --clock's instant again
    if (SimClock.frozen() != null) p.setProperty("frozen", SimClock.frozen());
    p.setProperty("permissions", String.join(",", granted(app)));
    o.changes = ProcessDevice.startsWith(p);
    if (System.getProperty("apksim.splits") != null) p.setProperty("splits", System.getProperty("apksim.splits"));
    // Not on the command line, which any user of the machine can read: the endpoint's key is in it.
    Path file = Files.createTempFile(Storage.scratch(), "process", ".properties");
    try (var out = Files.newBufferedWriter(file)) {
      p.store(out, null);
    }
    List<String> cmd = new ArrayList<>(List.of(System.getProperty("apksim.root") + "/apksim", "--no-defaults", "--headless",
        "--no-activity", "--no-relaunch-on-exit", "--process", file.toString()));
    if (Boolean.getBoolean("apksim.noNetwork")) cmd.add("--no-network");
    for (String k : System.getProperties().stringPropertyNames()) {
      if (k.startsWith("apksim.") && SHARED.contains(k.substring(7)) || SHARED_GROUPS.stream().anyMatch(k::startsWith)) {
        cmd.add("--jvm");
        cmd.add("-D" + k + "=" + System.getProperty(k));
      }
    }
    for (Map.Entry<String, String> e : SysProps.all().entrySet()) {  // as they are now, setprop's too
      cmd.add("--prop");
      cmd.add(e.getKey() + "=" + e.getValue());
    }
    cmd.add(System.getProperty("apksim.apk"));
    ProcessBuilder b = new ProcessBuilder(cmd).redirectErrorStream(true)
        .redirectInput(ProcessBuilder.Redirect.from(new java.io.File("/dev/null")));
    b.environment().put("APKSIM_DEVICE_PROFILE", "");  // what the default device profile says is in the options above
    if (!endsWithThis) {
      endsWithThis = true;
      // Each ends by itself when this one's binder does; one still starting may not have asked for that yet.
      Standby.onHalt(() -> {
        synchronized (OTHERS) {
          for (Other each : OTHERS.values()) if (each.jvm != null) each.jvm.destroy();
        }
      });
    }
    Process jvm = o.jvm = b.start();
    String mark = "[" + shortName(app, o.name) + "] ";
    Thread t = new Thread(() -> {
      try (BufferedReader r = new BufferedReader(new InputStreamReader(jvm.getInputStream(), StandardCharsets.UTF_8))) {
        for (String line; (line = r.readLine()) != null; ) System.err.println(mark + line);
      } catch (IOException e) {
        // It has ended.
      }
    }, "apksim-process-output");
    t.setDaemon(true);
    t.start();
    jvm.onExit().thenRun(() -> {
      o.node.completeExceptionally(new IOException("it ended with status " + jvm.exitValue()));
      gone(o);
    });
    o.node.thenRun(() -> System.err.println("[apksim] process " + o.name + " started, pid " + o.pid + ", "
        + (System.nanoTime() - t0) / 1_000_000 + " ms"));
  }

  private static volatile boolean endsWithThis;

  private static String shortName(Application app, String name) {
    String pkg = app.getPackageName();
    return name.startsWith(pkg + ":") ? name.substring(pkg.length()) : name;
  }

  private static void gone(Other o) {
    synchronized (OTHERS) {
      if (!OTHERS.remove(o.name, o)) return;
      ENDS.put(o.name, o);
    }
    o.status();  // before it is made to end
    if (o.jvm != null) o.jvm.destroyForcibly();
    if (o.node.isDone() && !o.node.isCompletedExceptionally()) AwayActivity.ended(o.node.join());
    if (o.pid == 0) return;
    System.err.println("[apksim] process " + o.name + " ended, pid " + o.pid);
    ProcessNotifications.ended(o.name);
    tellRunning();
  }

  /** Whether another process of the app runs now (asked of the default one). */
  static boolean anyOther() {
    return !running("").isEmpty();
  }

  /** The nodes of the processes that run now, but for the one named EXCEPT. */
  private static Map<String, IBinder> running(String except) {
    Map<String, IBinder> l = new LinkedHashMap<>();
    synchronized (OTHERS) {
      for (Other o : OTHERS.values()) {
        if (!o.name.equals(except) && o.node.isDone() && !o.node.isCompletedExceptionally()) l.put(o.name, o.node.join());
      }
    }
    return l;
  }

  /** ActivityManager.getRunningAppProcesses() in each process: the ones that run now. */
  private static void tellRunning() {
    synchronized (TELLING) {  // two at once would let the older list arrive last
      publishedState = Host.processState();
      publishedStates = AwayActivity.states;
      tellRunningNow();
    }
  }

  /** The default process's activity-manager state may have changed (home, lock, resume, activity stack). */
  static void processStateChanged() {
    if (!on || other()) return;
    synchronized (TELLING) {
      int state = Host.processState();
      Map<String, Integer> states = AwayActivity.states;
      if (state == publishedState && states.equals(publishedStates)) return;
      publishedState = state;
      publishedStates = states;
      if (running(null).isEmpty()) return;
      tellRunningNow();
    }
  }

  private static final Object TELLING = new Object();
  private static int publishedState = -1;
  private static Map<String, Integer> publishedStates = Map.of();

  private static void tellRunningNow() {
    List<String> names = new ArrayList<>(List.of(self()));
    List<Integer> pids = new ArrayList<>(List.of(android.os.Process.myPid()));
    List<Integer> in = new ArrayList<>(List.of(publishedState));
    synchronized (OTHERS) {
      for (Other o : OTHERS.values()) {
        if (o.pid == 0) continue;
        names.add(o.name);
        pids.add(o.pid);
        in.add(publishedStates.getOrDefault(o.name, ActivityManager.PROCESS_STATE_SERVICE));
      }
    }
    int[] ids = pids.stream().mapToInt(Integer::intValue).toArray();
    int[] states = in.stream().mapToInt(Integer::intValue).toArray();
    setRunning(names, ids, states);
    for (var e : running(null).entrySet()) {
      later(e.getKey(), () -> {
        Parcel data = request();
        data.writeStringList(names);
        data.writeIntArray(ids);
        data.writeIntArray(states);
        call(e.getValue(), RUNNING, data).recycle();
      });
    }
  }

  private static volatile Map<Integer, String> pids = Map.of();

  private static void setRunning(List<String> names, int[] ids, int[] states) {
    Application app = app();
    Map<Integer, String> now = new HashMap<>();
    List<ActivityManager.RunningAppProcessInfo> l = new ArrayList<>();
    for (int i = 0; i < ids.length; i++) {
      now.put(ids[i], names.get(i));
      var info = new ActivityManager.RunningAppProcessInfo(names.get(i), ids[i], new String[] {app.getPackageName()});
      info.uid = android.os.Process.myUid();
      info.processState = states[i];
      info.importance = ActivityManager.RunningAppProcessInfo.procStateToImportance(info.processState);
      l.add(info);
    }
    pids = now;
    Shadows.shadowOf(app.getSystemService(ActivityManager.class)).setProcesses(l);
    List<Bound> waiting;
    synchronized (BOUND) {
      waiting = new ArrayList<>(BOUND);
    }
    for (Bound b : waiting) if (names.contains(b.to.process)) b.bindIfWaiting();
  }

  /** The app's permissions changed (the user answered, or a command): in the default process, which asks the user. */
  static void permissionsChanged() {
    if (!on || other()) return;
    for (var e : running(null).entrySet()) tellPermissions(e.getKey(), e.getValue());
  }

  private static void tellPermissions(String process, IBinder node) {
    later(process, () -> {
      Parcel data = request();
      data.writeStringList(granted(app()));  // as they are when this goes out
      call(node, PERMISSIONS, data).recycle();
    });
  }

  // ---------------------------------------------------------------- notifications

  /**
   * A change to the app's notifications made in this process: to the default one, which passes it on, or to the others.
   * False when it is too large to go.
   */
  static boolean tellNotifications(ProcessNotifications.Change c) {
    if (!other()) {
      passOn(c, self());
      return true;
    }
    Parcel data = notifications(c, self());
    if (data == null) return false;
    later(defaultName(), () -> call(hub(), NOTIFICATIONS, data).recycle());
    return true;
  }

  /** With ProcessNotifications.ORDER held: what tells FROM that its change is in the order, now or once it has attached. */
  private static void acknowledge(ProcessNotifications.Change c, String from) {
    IBinder source = running(null).get(from);
    if (source != null) {
      tellNotifications(from, source, c, self());
      return;
    }
    synchronized (OTHERS) {
      Other o = OTHERS.get(from);
      if (o != null) o.acks.add(c);
    }
  }

  /** With ProcessNotifications.ORDER held, as is where a process that attaches is given what there is. */
  private static void passOn(ProcessNotifications.Change c, String from) {
    for (var e : running(from).entrySet()) tellNotifications(e.getKey(), e.getValue(), c, from);
  }

  /** A Parcel's size past which a notification stays in its process: a frame over RemoteBinders.MAX_FRAME ends the connection. */
  private static final int MAX_NOTIFICATION = 8 << 20;

  private static void tellNotifications(String process, IBinder node, ProcessNotifications.Change c, String from) {
    Parcel data = notifications(c, from);
    if (data == null) return;
    later(process, () -> call(node, NOTIFICATIONS, data).recycle());
  }

  /** Written at once: the app may change the notification it posted. Null when it is too large. */
  private static Parcel notifications(ProcessNotifications.Change c, String from) {
    Parcel data = request();
    data.writeString(from);
    c.write(data);
    if (data.dataSize() <= MAX_NOTIFICATION) return data;
    System.err.println("[apksim] notification " + c.id() + " is too large for the app's other processes: " + data.dataSize() + " bytes");
    data.recycle();
    return null;
  }

  /** Those that fit, after their count. */
  private static void writeAll(List<ProcessNotifications.Change> l, Parcel reply) {
    int at = reply.dataPosition(), n = 0;
    reply.writeInt(0);
    for (ProcessNotifications.Change c : l) {
      Parcel one = Parcel.obtain();
      c.write(one);
      boolean fits = reply.dataSize() + one.dataSize() <= MAX_NOTIFICATION;
      one.recycle();
      if (!fits) continue;
      c.write(reply);
      n++;
    }
    int end = reply.dataPosition();
    reply.setDataPosition(at);
    reply.writeInt(n);
    reply.setDataPosition(end);
  }

  // ---------------------------------------------------------------- the device, content observers

  /** Every other process that runs is told C ({@link ProcessDevice}, which keeps the order). */
  static void tellDevice(String[] c) {
    for (var e : running(null).entrySet()) tellDevice(e.getKey(), e.getValue(), c);
  }

  /** What is on the clipboard here ({@link ProcessClipboard}, which is locked): to the default process, or to all others. */
  static void tellClipboard() {
    if (other()) {
      Parcel data = clipboard();
      if (data == null) return;
      later(defaultName(), () -> call(hub(), CLIPBOARD, data).recycle());
      return;
    }
    for (var e : running(null).entrySet()) {
      Parcel data = clipboard();
      if (data == null) return;
      later(e.getKey(), () -> call(e.getValue(), CLIPBOARD, data).recycle());
    }
  }

  /** Null when what is on it is too large. */
  private static Parcel clipboard() {
    Parcel data = request();
    if (ProcessClipboard.write(data)) return data;
    data.recycle();
    return null;
  }

  static void tellDevice(String process, IBinder node, String[] c) {
    later(process, () -> {
      Parcel data = request();
      data.writeStringArray(c);
      call(node, DEVICE, data).recycle();
    });
  }

  /** The one this thread is telling the observers here of, for another process: an observer may make changes of its own. */
  private static final ThreadLocal<Uri> TOLD = new ThreadLocal<>();

  /** ContentResolver.notifyChange in this process: for the others' observers, through the default one. */
  static void tellObservers(Uri uri, int flags) {
    // Each process has settings of its own, kept alike by ProcessDevice, and tells its observers itself.
    if (uri == null || TOLD.get() == uri || "settings".equals(uri.getAuthority())) return;
    if (!other()) {
      observers(uri, flags, self());
      return;
    }
    later(defaultName(), () -> call(hub(), OBSERVERS, observed(uri, flags, self())).recycle());
  }

  private static void observers(Uri uri, int flags, String from) {
    for (var e : running(from).entrySet()) {
      later(e.getKey(), () -> call(e.getValue(), OBSERVERS, observed(uri, flags, from)).recycle());
    }
  }

  private static Parcel observed(Uri uri, int flags, String from) {
    Parcel data = request();
    data.writeString(from);
    data.writeTypedObject(uri, 0);
    data.writeInt(flags);
    return data;
  }

  // ---------------------------------------------------------------- calls to another process

  /** The node of process NAME, whichever process this is; null when START is false and it does not run, or it cannot. */
  private static IBinder node(String name, boolean start) throws RemoteException {
    if (!other()) return started(name, start);
    IBinder hub = hub();
    if (name.equals(defaultName())) return hub;
    Parcel data = request();
    data.writeString(name);
    data.writeInt(start ? 1 : 0);
    Parcel reply = call(hub, PROCESS, data);
    try {
      return reply.readStrongBinder();
    } finally {
      reply.recycle();
    }
  }

  /** What this process asks of another, one after the other and off the calling thread: starting it may take seconds. */
  private static final Map<String, ExecutorService> CALLS = new HashMap<>();

  private interface Call {
    void run() throws RemoteException;
  }

  private static ExecutorService calls(String process) {
    synchronized (CALLS) {
      return CALLS.computeIfAbsent(process, n -> Executors.newSingleThreadExecutor(r -> daemon(r, "apksim-to-" + n)));
    }
  }

  private static void later(String process, Call c) {
    calls(process).execute(() -> {
      try {
        c.run();
      } catch (RemoteException | RuntimeException x) {
        System.err.println("[apksim] a call to process " + process + " failed: " + x);
      }
    });
  }

  /**
   * This process is about to end itself: what it asked of the others goes out first, as on a device, where startActivity,
   * startService and sendBroadcast are the system's before they return.
   */
  static void sendPending() {
    if (!other()) return;
    ending = true;
    send(List.of(BackgroundWork::tellFinished, AppProcesses::forwardActivities, Host::awayFinishing), null);
  }

  /** WHAT, and all that waits to go to process TO, or to any for null. */
  private static void send(List<Runnable> what, String to) {
    // Any thread may end the process, with the main one in the middle of a change to what these read: it ends all the same.
    for (Runnable each : what) {
      try {
        each.run();
      } catch (RuntimeException e) {
        System.err.println("[apksim] not all that this process asked of the others went out before the end: " + e);
      }
    }
    List<ExecutorService> all;
    synchronized (CALLS) {
      all = to == null ? new ArrayList<>(CALLS.values()) : List.of(calls(to));
    }
    long end = System.nanoTime() + 2_000_000_000L;
    for (ExecutorService e : all) {
      try {
        e.submit(() -> {}).get(Math.max(1, end - System.nanoTime()), TimeUnit.NANOSECONDS);
      } catch (Exception x) {
        // It ends all the same.
      }
    }
  }

  private static Thread daemon(Runnable r, String name) {
    Thread t = new Thread(r, name);
    t.setDaemon(true);
    return t;
  }

  static Intent intent(Parcel p) {
    Intent i = p.readTypedObject(Intent.CREATOR);
    if (i != null) i.setExtrasClassLoader(app().getClassLoader());
    return i;
  }

  /** What one of the app's processes asks: another app (`--peer`) that has the binder is refused. */
  private static void enforceOwn(Parcel data) {
    data.enforceInterface(DESCRIPTOR);
    int uid = Binder.getCallingUid();
    if (uid != android.os.Process.myUid()) throw new SecurityException("uid " + uid + " is not one of the app's processes");
  }

  private static Parcel request() {
    Parcel p = Parcel.obtain();
    p.writeInterfaceToken(DESCRIPTOR);
    return p;
  }

  /** A call and its reply, past the exception header; recycles DATA. */
  private static Parcel call(IBinder b, int code, Parcel data) throws RemoteException {
    Parcel reply = Parcel.obtain();
    try {
      b.transact(code, data, reply, 0);
      reply.setDataPosition(0);
      reply.readException();
      return reply;
    } catch (RemoteException | RuntimeException e) {
      reply.recycle();
      throw e;
    } finally {
      data.recycle();
    }
  }

  // ---------------------------------------------------------------- services

  /** A service of the app's that another of its processes runs, and which; null for any other. */
  private record Away(ComponentName name, String process) {}

  private static Away away(Intent intent) {
    Application app = app();
    ServiceInfo s;
    try {
      if (intent.getComponent() != null) {
        s = app.getPackageManager().getServiceInfo(intent.getComponent(), 0);
      } else {
        ResolveInfo r = app.getPackageManager().resolveService(intent, 0);
        s = r == null ? null : r.serviceInfo;
      }
    } catch (PackageManager.NameNotFoundException | RuntimeException e) {
      return null;
    }
    if (s == null || !app.getPackageName().equals(s.packageName) || s.processName == null || s.processName.equals(self())) return null;
    return new Away(new ComponentName(s.packageName, s.name), s.processName);
  }

  /** startService for a service of another process: false when it is not one. */
  static boolean startService(Intent intent) {
    Away a = away(intent);
    if (a == null) return false;
    Intent out = new Intent(intent).setComponent(a.name);
    later(a.process, () -> {
      IBinder node = node(a.process, true);
      if (node == null) return;
      Parcel data = request();
      data.writeTypedObject(out, 0);
      call(node, START, data).recycle();
    });
    return true;
  }

  /** stopService: null when it is not a service of another process, else whether it ran. */
  static Boolean stopService(Intent intent) {
    Away a = away(intent);
    if (a == null) return null;
    Intent out = new Intent(intent).setComponent(a.name);
    try {
      // After the calls before it: a startService just made is still on its way.
      var stopped = calls(a.process).submit(() -> {
        IBinder node = node(a.process, false);
        if (node == null) return false;
        Parcel data = request();
        data.writeTypedObject(out, 0);
        Parcel reply = call(node, STOP, data);
        try {
          return reply.readInt() != 0;
        } finally {
          reply.recycle();
        }
      });
      // In attachBaseContext no process starts yet, and this thread is the one that gets to where they do.
      if (!other() && !SLOT.isDone()) return true;
      return stopped.get(START_MS, TimeUnit.MILLISECONDS);
    } catch (InterruptedException e) {
      Thread.currentThread().interrupt();
      return false;
    } catch (Exception e) {
      return false;  // it ended meanwhile, and its services with it
    }
  }

  /** One job that runs in another process: over when that says so ({@link JobEnds}), or ends. DONE is told once, on the main thread. */
  private static final class JobRun implements IBinder.DeathRecipient {
    final int number;
    private final Consumer<Boolean> done;
    private IBinder process;

    final ShadowSimJobScheduler.Work work;

    JobRun(int number, ShadowSimJobScheduler.Work work, Consumer<Boolean> done) {
      this.work = work;
      this.number = number;
      this.done = done;
    }

    void end(boolean finished) {
      synchronized (this) {
        if (JOB_RUNS.remove(number) == null) return;
        if (process != null) process.unlinkToDeath(this, 0);
      }
      if (finished) ShadowSimJobScheduler.over(work);  // before the service's process has its answer, and DONE its turn
      new Handler(Looper.getMainLooper()).post(() -> done.accept(finished));
    }

    synchronized void runsIn(IBinder process) throws RemoteException {
      process.linkToDeath(this, 0);
      this.process = process;
    }

    @Override public void binderDied() { end(false); }
  }

  private static final Map<Integer, JobRun> JOB_RUNS = new ConcurrentHashMap<>();
  private static final AtomicInteger JOB_NUMBER = new AtomicInteger();

  /** The scheduler owns the queue, including items enqueued after the service started. */
  record JobQueue(IBinder scheduler, int number) {
    JobWorkItem take(dev.apksim.JobRun run) throws RemoteException {
      Parcel data = request();
      data.writeInt(number);
      Parcel reply = call(scheduler, TAKE, data);
      try {
        JobWorkItem item = reply.readTypedObject(JobWorkItem.CREATOR);
        if (reply.readBoolean()) run.finish();
        return item;
      } finally {
        reply.recycle();
      }
    }

    boolean complete(int id) throws RemoteException {
      Parcel data = request();
      data.writeInt(number);
      data.writeInt(id);
      Parcel reply = call(scheduler, COMPLETE, data);
      try {
        return reply.readBoolean();
      } finally {
        reply.recycle();
      }
    }
  }

  /** What a job's process calls with the run's number. One for all: a binder another process was given is kept for good. */
  private static final class JobEnds extends Binder {
    static final JobEnds ONE = new JobEnds();

    @Override
    protected boolean onTransact(int code, Parcel data, Parcel reply, int flags) throws RemoteException {
      if (code != ENDED && code != TAKE && code != COMPLETE) return super.onTransact(code, data, reply, flags);
      enforceOwn(data);
      JobRun run = JOB_RUNS.get(data.readInt());
      reply.writeNoException();
      if (code == TAKE) {
        reply.writeTypedObject(run == null ? null : ShadowSimJobScheduler.take(run.work), 0);
        reply.writeBoolean(run == null || run.work.drained || run.work.gone);
      } else if (code == COMPLETE) {
        reply.writeBoolean(run == null || ShadowSimJobScheduler.complete(run.work, data.readInt()));
      } else if (run != null) {
        run.end(data.readInt() != 0);
      }
      return true;
    }
  }

  /**
   * Runs JOB, which is due here and was scheduled in NAMESPACE (null: the default one), in the process its service
   * declares: false when that is this one. DONE hears on the main thread that it has finished, or false that its process
   * ended first or did not start, or that the job did not.
   */
  static boolean runJob(JobInfo job, String namespace, ShadowSimJobScheduler.Work work, Consumer<Boolean> done) {
    Away a = away(new Intent().setComponent(job.getService()));
    if (a == null) return false;
    JobRun run = new JobRun(JOB_NUMBER.incrementAndGet(), work, done);
    JOB_RUNS.put(run.number, run);
    calls(a.process).execute(() -> {
      try {
        IBinder node = node(a.process, true);
        if (node == null) throw new RemoteException("process " + a.process + " does not run");
        run.runsIn(node);
        Parcel data = request();
        data.writeTypedObject(job, 0);
        data.writeString(namespace);
        data.writeStrongBinder(JobEnds.ONE);
        data.writeInt(run.number);
        call(node, JOB, data).recycle();
      } catch (RemoteException | RuntimeException e) {
        System.err.println("[apksim] job " + job.getId() + " did not run: " + e);
        run.end(false);
      }
    });
    return true;
  }

  private static final int WORK_MS = 2_000;

  /** Another process's answer: {@link Answers} marks a failure for one thread only. */
  record Answer(String text, boolean failed) {}

  /**
   * What the `jobs`, `services` or `alarms` command A answers in each other process that runs, or in the one named ONLY, by
   * the name to show for it. One whose main thread is busy for two seconds answers that. In the default process.
   */
  static Map<String, Answer> work(String[] a, String only) {
    Map<String, Answer> l = new LinkedHashMap<>();
    if (other()) return l;
    Map<String, Future<Answer>> asked = new LinkedHashMap<>();
    for (var e : running(null).entrySet()) {
      if (only != null && !only.equals(shortName(app(), e.getKey()))) continue;
      asked.put(e.getKey(), ASKING.submit(() -> {
        Parcel data = request();
        data.writeStringArray(a);
        Parcel reply = call(e.getValue(), WORK, data);
        try {
          boolean failed = reply.readInt() != 0;
          return new Answer(reply.readString(), failed);
        } finally {
          reply.recycle();
        }
      }));
    }
    for (var e : asked.entrySet()) {
      try {
        l.put(shortName(app(), e.getKey()), e.getValue().get(2 * WORK_MS, TimeUnit.MILLISECONDS));
      } catch (Exception x) {
        System.err.println("[apksim] process " + e.getKey() + " did not say its " + a[0] + ": " + x);
      }
    }
    return l;
  }

  private static final ExecutorService ASKING = Executors.newCachedThreadPool(r -> daemon(r, "apksim-asks-processes"));

  /**
   * One bindService to a service of another process: the binder that process calls back on. As LoadedApk's
   * ServiceDispatcher and ActiveServices do, the process ending is onServiceDisconnected, and a binding with
   * BIND_AUTO_CREATE starts it again and is connected to the new one's service. One without it starts nothing, and is
   * connected once something else has the process and the service up.
   */
  private static final class Bound extends Binder {
    final ServiceConnection connection;
    final Executor executor;
    final Intent intent;
    final int flags;
    final Away to;
    /** What its connection was last given by each service, over all its bindings; guarded by itself. */
    private Map<ComponentName, IBinder> active = new HashMap<>();
    private IBinder service;
    private IBinder node;
    private boolean forgotten;
    /** The service was destroyed under this binding, which nothing connects again. */
    private boolean dead;
    private final List<Long> ended = new ArrayList<>();

    Bound(ServiceConnection connection, Executor executor, Intent intent, int flags, Away to) {
      this.connection = connection;
      this.executor = executor;
      this.intent = intent;
      this.flags = flags;
      this.to = to;
    }

    void bind() {
      later(to.process, () -> {
        synchronized (this) {
          if (forgotten || node != null) return;
        }
        IBinder n = node(to.process, (flags & Context.BIND_AUTO_CREATE) != 0);
        if (n == null) return;
        synchronized (this) {
          node = n;
        }
        try {
          n.linkToDeath(() -> died(n), 0);
          Parcel data = request();
          data.writeTypedObject(intent, 0);
          data.writeInt(flags);
          data.writeStrongBinder(this);
          call(n, BIND, data).recycle();
        } catch (RemoteException e) {
          died(n);
        }
      });
    }

    synchronized void bindIfWaiting() {
      if (!forgotten && !dead && node == null) bind();
    }

    @Override
    protected boolean onTransact(int code, Parcel data, Parcel reply, int flags) throws RemoteException {
      if (code != CONNECTED && code != DISCONNECTED && code != DIED) return super.onTransact(code, data, reply, flags);
      enforceOwn(data);
      IBinder b = code == CONNECTED ? data.readStrongBinder() : null;
      synchronized (this) {
        if (forgotten) return true;
        if (b != null) {
          service = b;
          tell(() -> {
            IBinder old;
            synchronized (active) {
              old = active.put(to.name, b);
            }
            if (old == b) return;  // another binding of this connection has told it
            if (old != null) connection.onServiceDisconnected(to.name);
            connection.onServiceConnected(to.name, b);
          }, b);
        } else if (code == CONNECTED) {
          tell(() -> connection.onNullBinding(to.name), null);
        } else {
          disconnected();
          if (code == DIED) {  // the service was destroyed: a new one is only for a new binding
            dead = true;
            tell(() -> connection.onBindingDied(to.name), null);
          }
        }
      }
      reply.writeNoException();
      return true;
    }

    private synchronized void disconnected() {
      IBinder lost = service;
      if (lost == null) return;
      service = null;
      tell(() -> {
        synchronized (active) {
          if (!active.remove(to.name, lost)) return;
        }
        connection.onServiceDisconnected(to.name);
      }, null);
    }

    private synchronized void died(IBinder which) {
      if (which != node || forgotten) return;
      node = null;
      disconnected();
      if (dead || (flags & Context.BIND_AUTO_CREATE) == 0) return;
      long now = System.nanoTime();
      ended.removeIf(t -> now - t > LOOP_MS * 1_000_000);
      ended.add(now);
      if (ended.size() >= LOOP) {
        System.err.println("[apksim] process " + to.process + " ended " + LOOP + " times in " + LOOP_MS / 1000
            + " s: " + to.name.flattenToShortString() + " is not bound again");
        return;
      }
      TIMER.schedule(this::bind, RESTART_MS, TimeUnit.MILLISECONDS);
    }

    /** Calls the app back, unless it has unbound by then, or (for a connect) the service has gone. */
    private void tell(Runnable r, IBinder b) {
      Runnable once = () -> {
        synchronized (this) {
          if (forgotten || b != null && b != service) return;
        }
        r.run();
      };
      if (executor != null) executor.execute(once);
      else new Handler(Looper.getMainLooper()).post(once);
    }

    void unbind() {
      synchronized (this) {
        forgotten = true;
      }
      later(to.process, () -> {
        IBinder n;
        synchronized (this) {
          n = node;
        }
        if (n == null || !n.isBinderAlive()) return;
        Parcel data = request();
        data.writeStrongBinder(this);
        call(n, UNBIND, data).recycle();
      });
    }
  }

  private static final ScheduledExecutorService TIMER = Executors.newSingleThreadScheduledExecutor(r -> daemon(r, "apksim-processes"));
  private static final List<Bound> BOUND = new ArrayList<>();

  /** bindService for a service of another process: false when it is not one. */
  static boolean bind(Intent intent, int flags, Executor executor, ServiceConnection connection) {
    Away a = away(intent);
    if (a == null) return false;
    Bound b = new Bound(connection, executor, new Intent(intent).setComponent(a.name), flags, a);
    synchronized (BOUND) {
      for (Bound other : BOUND) if (other.connection == connection) b.active = other.active;
      BOUND.add(b);
    }
    b.bind();
    return true;
  }

  /** Unbinds every such binding of a connection; false if it has none. */
  static boolean unbind(ServiceConnection connection) {
    List<Bound> gone = new ArrayList<>();
    synchronized (BOUND) {
      BOUND.removeIf(b -> b.connection == connection && gone.add(b));
    }
    gone.forEach(Bound::unbind);
    return !gone.isEmpty();
  }

  /** The service's side: the binding made here for another process's {@link Bound}, whose binder CLIENT is. */
  private static final Map<IBinder, ServiceConnection> SERVED = new IdentityHashMap<>();

  private static void serve(Intent intent, int flags, IBinder client) throws RemoteException {
    ServiceConnection c = new ServiceConnection() {
      private void tell(int code, IBinder service) {
        later("clients", () -> {  // off the main thread, which may not wait for another process
          Parcel data = request();
          if (code == CONNECTED) data.writeStrongBinder(service);
          call(client, code, data).recycle();
        });
      }

      @Override
      public void onServiceConnected(ComponentName name, IBinder service) {
        tell(CONNECTED, service);
      }

      @Override
      public void onNullBinding(ComponentName name) {
        tell(CONNECTED, null);
      }

      @Override
      public void onServiceDisconnected(ComponentName name) {
        tell(DISCONNECTED, null);
      }

      @Override
      public void onBindingDied(ComponentName name) {
        tell(DIED, null);
      }
    };
    synchronized (SERVED) {
      SERVED.put(client, c);
    }
    client.linkToDeath(() -> unserve(client), 0);
    app().bindService(intent, c, flags);
  }

  private static void unserve(IBinder client) {
    ServiceConnection c;
    synchronized (SERVED) {
      c = SERVED.remove(client);
    }
    if (c != null) app().unbindService(c);
  }

  // ---------------------------------------------------------------- providers

  /** This process's provider for AUTHORITY, for another: once its providers are made, or it would be made twice. */
  private static IBinder ownProvider(String authority) {
    try {
      PROVIDERS.get(START_MS / 3, TimeUnit.MILLISECONDS);
    } catch (Exception e) {
      return null;  // as ActivityManager's own wait for a provider ends
    }
    return RemoteProviders.own(app(), authority);
  }

  /** Whether INFO is made in this process: its own providers, and an {@code android:multiprocess} one on first use. */
  static boolean providedHere(ProviderInfo info, String defaultName) {
    return info.processName == null || info.processName.equals(name(defaultName));
  }

  /** The binder of another process's provider for AUTHORITY, waiting for the process to start; null when it cannot. */
  static IBinder provider(String process, String authority) {
    try {
      IBinder node = node(process, true);
      if (node == null) return null;
      Parcel data = request();
      data.writeString(authority);
      Parcel reply = call(node, PROVIDER, data);
      try {
        return reply.readStrongBinder();
      } finally {
        reply.recycle();
      }
    } catch (RemoteException e) {
      return null;
    }
  }

  // ---------------------------------------------------------------- broadcasts

  /**
   * A broadcast this process sent, after its own receivers have it: to the app's other running processes, and to those
   * with a manifest receiver for it, which it starts. Not one of the system's, which every process sends itself, and an
   * ordered one arrives as a plain one. SHELL: from `am broadcast` or `--broadcast`, which stand for the system and so
   * reach a manifest receiver whatever the action.
   */
  static void broadcast(Intent intent, String permission, boolean shell) {
    String action = intent.getAction();
    boolean explicit = intent.getComponent() != null || intent.getPackage() != null;
    if (!shell && !explicit && action != null && action.startsWith("android.")) return;
    String to = intent.getComponent() != null ? intent.getComponent().getPackageName() : intent.getPackage();
    if (to != null && !to.equals(app().getPackageName())) return;
    Intent out = new Intent(intent);
    if (!other()) {
      route(out, permission, self(), shell);
      return;
    }
    later(defaultName(), () -> {
      Parcel data = request();
      data.writeTypedObject(out, 0);
      data.writeString(permission);
      data.writeString(self());
      call(hub(), ROUTE, data).recycle();
    });
  }

  private static void route(Intent intent, String permission, String from, boolean shell) {
    if (!from.equals(self())) receive(intent, permission, shell);
    Set<String> to = new LinkedHashSet<>(running(from).keySet());
    // As the device's broadcast queue: a manifest receiver gets an implicit broadcast only below target 26.
    boolean explicit = intent.getComponent() != null || intent.getPackage() != null;
    if (explicit || shell || app().getApplicationInfo().targetSdkVersion < 26) {
      for (ResolveInfo r : app().getPackageManager().queryBroadcastReceivers(intent, 0)) {
        if (r.activityInfo == null || !app().getPackageName().equals(r.activityInfo.packageName)) continue;
        String p = r.activityInfo.processName;
        if (p != null && !p.equals(self()) && !p.equals(from)) to.add(p);
      }
    }
    for (String process : to) hand(process, intent, permission, shell, -1, null);
  }

  private static void hand(String process, Intent intent, String permission, boolean shell, int uid, String sender) {
    later(process, () -> {
      IBinder node = started(process, true);
      if (node == null) return;
      Parcel data = request();
      data.writeTypedObject(intent, 0);
      data.writeString(permission);
      data.writeInt(shell ? 1 : 0);
      data.writeInt(uid);
      data.writeString(sender);
      call(node, BROADCAST, data).recycle();
    });
  }

  /**
   * Another app's broadcast, of SENDER with UID (`system broadcast`, which only the default process is given): to the
   * exported manifest receivers of the others, by name. HELD: whether the sender has a permission. How many it is for.
   */
  static int fromPeer(Intent intent, int uid, String sender, Predicate<String> held) {
    boolean explicit = intent.getComponent() != null || intent.getPackage() != null;
    if (other() || !explicit && app().getApplicationInfo().targetSdkVersion >= 26) return 0;
    int n = 0;
    for (ResolveInfo r : app().getPackageManager().queryBroadcastReceivers(intent, 0)) {
      ActivityInfo a = r.activityInfo;
      if (a == null || !app().getPackageName().equals(a.packageName) || a.processName == null || a.processName.equals(self())) continue;
      if (!a.exported || a.permission != null && !held.test(a.permission)) continue;
      hand(a.processName, new Intent(intent).setComponent(new ComponentName(a.packageName, a.name)), null, false, uid, sender);
      n++;
    }
    return n;
  }

  /** A broadcast of another of the app's processes, for this one's receivers: exported or not, as the app sent it. */
  private static void receive(Intent intent, String permission, boolean shell) {
    receive(intent, permission, shell, android.os.Process.myUid(), app().getPackageName());
  }

  private static void receive(Intent intent, String permission, boolean shell, int uid, String sender) {
    Application app = app();
    PackageManager pm = app.getPackageManager();
    String pkg = app.getPackageName();
    if (permission != null && pm.checkPermission(permission, pkg) != PackageManager.PERMISSION_GRANTED) return;
    boolean explicit = intent.getComponent() != null || intent.getPackage() != null;
    boolean implicitToManifest = shell || app.getApplicationInfo().targetSdkVersion < 26;
    Set<String> manifest = RemoteBroadcasts.manifestReceivers(app).keySet();
    if (!sender.equals(pkg)) {
      // Another app's, which the default process let through to a receiver of the manifest's: not to one of its class that
      // the app registers itself, exported or not. The manifest's are registered first.
      String to = intent.getComponent().getClassName();
      for (ShadowApplication.Wrapper w : Shadows.shadowOf(app).getRegisteredReceivers()) {
        if (!to.equals(w.broadcastReceiver.getClass().getName())) continue;
        RemoteBroadcasts.deliver(w, new Intent(intent), uid, sender);
        return;
      }
      return;
    }
    for (ShadowApplication.Wrapper w : Shadows.shadowOf(app).getRegisteredReceivers()) {
      BroadcastReceiver r = w.broadcastReceiver;
      String cls = r.getClass().getName();
      if (manifest.contains(cls) && !explicit && !implicitToManifest) continue;
      if (intent.getComponent() != null) {
        if (!intent.getComponent().getClassName().equals(cls)) continue;
      } else if (w.intentFilter.match(intent.getAction(), intent.getType(), intent.getScheme(), intent.getData(),
          intent.getCategories(), "apksim") < 0) {
        continue;
      }
      if (w.broadcastPermission != null && pm.checkPermission(w.broadcastPermission, pkg) != PackageManager.PERMISSION_GRANTED) continue;
      RemoteBroadcasts.deliver(w, new Intent(intent), uid, sender);
    }
  }

  /**
   * A broadcast PendingIntent (an alarm's, a notification's button), which Robolectric hands to this process's receivers.
   * And any PendingIntent in a Parcel: Robolectric writes its number in a list of this process's, which is no
   * PendingIntent, or a wrong one, in another. What it was made of goes with it, and the other process makes it again.
   */
  @Implements(PendingIntent.class)
  public static class ShadowSimPendingIntent extends ShadowPendingIntent {
    @Implementation
    @Override
    protected void send(Context context, int code, Intent fill, PendingIntent.OnFinished onFinished, Handler handler,
        String permission, Bundle options) throws PendingIntent.CanceledException {
      Intent out = null;
      if (on && isBroadcastIntent()) {
        out = new Intent(getSavedIntent());
        if (fill != null && !isImmutable()) out.fillIn(fill, 0);
      }
      if (isActivityIntent()) AppTasks.sent(null, () -> super.send(context, code, fill, onFinished, handler, permission, options));
      else super.send(context, code, fill, onFinished, handler, permission, options);
      if (out != null) broadcast(out, permission, false);
    }

    @Implementation
    protected static void __staticInitializer__() {
      ShadowPendingIntent.__staticInitializer__();
      // Whether ON is set yet or not: a warm launch may load the class before it knows.
      ReflectionHelpers.setStaticField(PendingIntent.class, "CREATOR", new Parcelable.Creator<PendingIntent>() {
        @Override
        public PendingIntent createFromParcel(Parcel in) {
          return readPendingIntentOrNullFromParcel(in);
        }

        @Override
        public PendingIntent[] newArray(int size) {
          return new PendingIntent[size];
        }
      });
    }

    @Implementation
    @Override
    protected void writeToParcel(Parcel out, int flags) {
      super.writeToParcel(out, flags);
      if (on) describe(this, out);
    }

    @Implementation
    public static void writePendingIntentOrNullToParcel(PendingIntent sender, Parcel out) {
      ShadowPendingIntent.writePendingIntentOrNullToParcel(sender, out);
      if (on && sender != null) describe(Shadow.extract(sender), out);
    }

    /** Before what `describe` adds: without it the PendingIntent is of an app (`--peer`) without --processes declared. */
    private static final int DESCRIBED = 0x61705049;

    private static void describe(ShadowPendingIntent s, Parcel out) {
      out.writeInt(DESCRIBED);
      out.writeInt(android.os.Process.myPid());
      out.writeInt(s.isActivityIntent() ? 0 : s.isBroadcastIntent() ? 1 : s.isForegroundServiceIntent() ? 2 : 3);
      out.writeInt(s.getRequestCode());
      out.writeInt(s.getFlags());
      out.writeTypedArray(s.getSavedIntents(), 0);
    }

    @Implementation
    public static PendingIntent readPendingIntentOrNullFromParcel(Parcel in) {
      if (!on && !SystemLink.linked()) return ShadowPendingIntent.readPendingIntentOrNullFromParcel(in);
      int start = in.dataPosition();
      if (in.readInt() < 0) return null;
      int number = in.dataPosition();
      if (!described(in)) {
        if (on) {  // this app's all have the mark: another app's, whose number may be one of this process's own here
          in.setDataPosition(number);
          return null;
        }
        in.setDataPosition(start);
        return ShadowPendingIntent.readPendingIntentOrNullFromParcel(in);
      }
      boolean mine = in.readInt() == android.os.Process.myPid();
      int kind = in.readInt(), code = in.readInt(), flags = in.readInt();
      Intent[] intents = in.createTypedArray(Intent.CREATOR);
      if (!mine && !on) return null;  // another app's: its number says nothing here
      if (mine) {
        int end = in.dataPosition();
        in.setDataPosition(start);
        PendingIntent p = ShadowPendingIntent.readPendingIntentOrNullFromParcel(in);
        in.setDataPosition(end);
        return p;
      }
      Application app = app();
      for (Intent i : intents) i.setExtrasClassLoader(app.getClassLoader());
      // The one with this code and intent is the same one on a device, whichever process has it. It takes the extras
      // this Parcel has, so a copy sent back after its creator changed them brings the old ones.
      flags = flags & (PendingIntent.FLAG_IMMUTABLE | PendingIntent.FLAG_MUTABLE | PendingIntent.FLAG_ONE_SHOT)
          | PendingIntent.FLAG_UPDATE_CURRENT;
      return switch (kind) {
        case 0 -> PendingIntent.getActivities(app, code, intents, flags);
        case 1 -> PendingIntent.getBroadcast(app, code, intents[0], flags);
        case 2 -> PendingIntent.getForegroundService(app, code, intents[0], flags);
        default -> PendingIntent.getService(app, code, intents[0], flags);
      };
    }
  }

  /** Reads the mark of a described PendingIntent. The Parcel may end here, or go on with what is no number, which Robolectric's refuses to read as one. */
  private static boolean described(Parcel in) {
    if (in.dataAvail() < 4) return false;
    try {
      return in.readInt() == ShadowSimPendingIntent.DESCRIBED;
    } catch (AssertionError | RuntimeException e) {
      return false;
    }
  }

  /** Whether a manifest receiver runs in this process: PROCESS as the manifest has it, DEFAULT_NAME the application's. */
  static boolean receivesHere(String process, String pkg, String defaultName) {
    String full = process == null || process.isEmpty() ? defaultName : process.startsWith(":") ? pkg + process : process;
    return full.equals(name(defaultName));
  }

  // ---------------------------------------------------------------- activities, and the processes' ends

  /** In a process other than the default one: hands over the activities the app has started since the last call. */
  static synchronized void forwardActivities() {
    for (ApksimResults.Start start : ApksimResults.started()) {
      ShadowActivity.IntentForResult s = start.start();
      if (PackageManager.ACTION_REQUEST_PERMISSIONS.equals(s.intent.getAction())) continue;  // Permissions answers it here
      Parcel data = request();
      data.writeTypedObject(s.intent, 0);
      data.writeInt(Host.awayAsking());
      data.writeInt(s.requestCode < 0 ? 0 : Host.awayRequest(s));
      later(defaultName(), () -> call(hub(), ACTIVITY, data).recycle());
    }
  }

  /** An activity another process of the app started, with the stand-in for the one that asked (0: none, as a service) and its request there. */
  private static void startActivity(Intent intent, int asking, int request) {
    AwayActivity a = AwayActivity.of(asking);
    if (a != null) a.starts(intent, request);
    else app().startActivity(new Intent(intent).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK));
  }

  /** In the default process: the process activity C runs in when that is another one, else null. */
  static String awayActivity(ComponentName c) {
    if (!on || other() || c == null || c.getClassName().equals(Restarts.PHOENIX)) return null;
    try {
      String p = app().getPackageManager().getActivityInfo(c, 0).processName;
      return p == null || p.equals(defaultName()) ? null : p;
    } catch (PackageManager.NameNotFoundException e) {
      return null;
    }
  }

  interface Writes {
    void to(Parcel data);
  }

  /** Between an activity's stand-in ({@link AwayActivity}) and the process it runs in; PROCESS null: to the default one. */
  static void tellAway(String process, int what, int token, Writes more) {
    later(process == null ? defaultName() : process, startOrCall(process, what, token, away(what, token, more)));
  }

  /** A call about the task in another process, one of AppTasks.ASK_*, and the activity here that it is of: the default process has the task whole. */
  static void tellTask(int what, android.app.Activity a) {
    forwardActivities();  // what was started before
    tellAway(null, AwayActivities.TASK, a == null ? 0 : AwayActivities.token(TestActivities.controller(a)), d -> d.writeInt(what));
  }

  /** Activity.navigateUpTo of A, an activity here, with the result it has. Whether UP names one below it, which the default process knows. */
  static boolean navigateUp(android.app.Activity a, Intent up) {
    forwardActivities();  // what was started before
    org.robolectric.shadows.ShadowActivity s = org.robolectric.Shadows.shadowOf(a);
    Parcel data = request();
    data.writeInt(AwayActivities.token(TestActivities.controller(a)));
    data.writeTypedObject(up, 0);
    data.writeInt(s.getResultCode());
    data.writeTypedObject(s.getResultIntent(), 0);
    var found = new java.util.concurrent.CompletableFuture<Boolean>();
    later(defaultName(), () -> {  // behind those starts
      try {
        Parcel reply = call(hub(), NAVIGATE_UP, data);
        found.complete(reply.readInt() != 0);
        reply.recycle();
      } finally {
        found.complete(false);
      }
    });
    return found.join();
  }

  private static Call startOrCall(String process, int what, int token, Parcel data) {
    return what == AwayActivities.START ? () -> startAway(process, token, data) : awayCall(process, data, token);
  }

  private static Parcel away(int what, int token, Writes more) {
    Parcel data = request();
    data.writeInt(what);
    data.writeInt(token);
    more.to(data);  // now: the app may change an intent afterwards
    return data;
  }

  private static Call awayCall(String process, Parcel data, int token) {
    return () -> {
      if (process == null) {
        call(hub(), SCREEN, data).recycle();
        return;
      }
      AwayActivity a = AwayActivity.of(token);
      IBinder to = a != null ? a.node : node(process, false);  // a FINISH: its stand-in is no more
      if (to != null && to.isBinderAlive()) call(to, SCREEN, data).recycle();
    };
  }

  /** Starts the activity TOKEN's stand-in is for. One that finds its process ending is started in the next. */
  private static void startAway(String process, int token, Parcel start) throws RemoteException {
    AwayActivity a = AwayActivity.of(token);
    if (a == null) {
      start.recycle();
      return;
    }
    try {
      for (int tries = 0; tries < 2; tries++) {
        IBinder to = node(process, true);
        if (to == null) return;
        try {
          Parcel data = Parcel.obtain();  // call recycles it, and there may be a second try
          data.appendFrom(start, 0, start.dataSize());
          call(to, SCREEN, data).recycle();
          a.node = to;
          return;
        } catch (android.os.DeadObjectException e) {
          dead(process, to);
        }
      }
    } finally {
      start.recycle();
      IBinder in = a.node;
      if (in != null && !in.isBinderAlive()) dead(process, in);
      // It did not start, or gone() was there before it had its node.
      if (in == null || !in.isBinderAlive() || !running(null).containsValue(in)) a.ended();
    }
  }

  /** NODE, process NAME's, is dead, whether its connection's end is known yet or not. */
  private static void dead(String name, IBinder node) {
    Other o;
    synchronized (OTHERS) {
      o = OTHERS.get(name);
    }
    if (o != null && o.node.getNow(null) == node) gone(o);
  }

  /** A frame of this process's for the default one, back once that has taken it. */
  static void showAway(int token, String file, int index, int w, int h, int[] takes, int[] below, int flags) {
    try {
      Parcel data = request();
      data.writeInt(AwayActivities.FRAME);
      data.writeInt(token);
      data.writeString(file);
      data.writeInt(index);
      data.writeInt(w);
      data.writeInt(h);
      data.writeIntArray(takes);
      data.writeIntArray(below);
      data.writeInt(flags);
      call(hub(), SCREEN, data).recycle();
    } catch (RemoteException | RuntimeException e) {
      System.err.println("[apksim] a frame did not reach the app's default process: " + e);
    }
  }

  /** Whether this process, another than the default one, is about to end. */
  private static volatile boolean ending;

  private static void screen(Handler main, int what, int token, Parcel data) {
    if (other()) {
      // It would end with this process: the caller finds that dead and starts the activity in the next one.
      while (ending && what == AwayActivities.START) SystemClock.sleep(1000);
      AwayActivities.ask(what, token, data);
      return;
    }
    switch (what) {
      case AwayActivities.FRAME -> AwayActivity.frame(token, data.readString(), data.readInt(), data.readInt(), data.readInt(), data.createIntArray(), data.createIntArray(), data.readInt());
      case AwayActivities.PAUSED -> AwayActivity.paused(token, data.readInt());
      case AwayActivities.FINISHED -> {
        int code = data.readInt();
        Intent result = intent(data);
        main.post(() -> {
          AwayActivity a = AwayActivity.of(token);
          if (a != null) a.finished(code, result);
        });
      }
      case AwayActivities.PERMISSIONS -> {
        int number = data.readInt();
        String[] permissions = data.createStringArray();
        main.post(() -> {
          AwayActivity a = AwayActivity.of(token);
          if (a != null) Permissions.askedBy(a, number, permissions);
        });
      }
      case AwayActivities.BARS -> {
        int[] asked = data.createIntArray();
        main.post(() -> {
          AwayActivity a = AwayActivity.of(token);
          if (a != null) SystemBars.ask(a.getWindow().getDecorView(), asked);
        });
      }
      case AwayActivities.ANSWER -> {
        int number = data.readInt();
        String reply = data.readString();
        boolean failed = data.readInt() != 0;
        main.post(() -> AwayCommands.answered(number, reply, failed));
      }
      case AwayActivities.BACK -> main.post(() -> {
        AwayActivity a = AwayActivity.of(token);
        if (a != null) Host.awayBack(a);
      });
      case AwayActivities.TASK -> {
        int ask = data.readInt();
        main.post(() -> AppTasks.asked(ask, AwayActivity.of(token)));
      }
      default -> throw new IllegalArgumentException("screen " + what);
    }
  }

  /** Process.killProcess of another of the app's processes: false when PID is none of them. */
  static boolean kill(int pid) {
    if (!pids.containsKey(pid) || pid == android.os.Process.myPid()) return false;
    if (!other()) return killed(pid, null);
    // What it has asked for by now is the system's on a device: a helper that starts the app again starts first and kills then.
    if (defaultName().equals(pids.get(pid))) send(List.of(AppProcesses::forwardActivities, Host::awayFinishing), defaultName());
    try {
      Parcel data = request();
      data.writeInt(pid);
      data.writeString(Restarts.pending());
      call(hub(), KILL, data).recycle();
    } catch (RemoteException e) {
      // The default process was the one: this one goes with it.
    }
    return true;
  }

  /** START: what the process that asks for it started right before, or null. */
  private static boolean killed(int pid, String start) {
    if (pid == android.os.Process.myPid()) {
      // Right behind the starts another process asked for, which the main thread has yet to take. One may have come up by
      // then, and START makes it a restart (Restarts) all the same. At once if that thread is stuck.
      var once = new AtomicBoolean();
      var taken = new CountDownLatch(1);
      Runnable end = () -> {
        taken.countDown();
        if (!once.compareAndSet(false, true)) return;
        if (start != null) Restarts.pending(start);
        android.os.Process.killProcess(pid);
      };
      new Handler(Looper.getMainLooper()).post(end);
      try {
        taken.await(1, TimeUnit.SECONDS);
      } catch (InterruptedException e) {
        Thread.currentThread().interrupt();
      }
      end.run();
      return true;
    }
    Other killed = null;
    synchronized (OTHERS) {
      for (Other o : OTHERS.values()) if (o.pid == pid) killed = o;
    }
    if (killed == null) return false;
    killed.killed = true;
    // The process itself, not only what started it: a standby's client is not the standby.
    ProcessHandle.of(pid).ifPresent(ProcessHandle::destroyForcibly);
    gone(killed);  // now: what is asked of the process next is for a new one
    return true;
  }

  // ---------------------------------------------------------------- the binder each process hands out

  private static final String DESCRIPTOR = "dev.apksim.IAppProcess";
  private static final int BIND = 1, UNBIND = 2, START = 3, STOP = 4, PROVIDER = 5, BROADCAST = 6, RUNNING = 7, PERMISSIONS = 8,
      NOTIFICATIONS = 9, DEVICE = 10, OBSERVERS = 11, JOB = 12, WORK = 13, SCREEN = 14, CLIPBOARD = 15, NAVIGATE_UP = 16;
  /** The default process's alone. */
  private static final int ATTACH = 20, PROCESS = 21, ROUTE = 22, ACTIVITY = 23, KILL = 24;
  /** To a {@link Bound}. */
  private static final int CONNECTED = 40, DISCONNECTED = 41, DIED = 42;
  /** To a {@link JobEnds}. */
  private static final int ENDED = 50, TAKE = 51, COMPLETE = 52;

  private static Node node;

  private static synchronized Node node() {
    if (node == null) node = new Node();
    return node;
  }

  /** What another process of the app may ask of this one, on a binder thread. */
  private static final class Node extends Binder {
    @Override
    protected boolean onTransact(int code, Parcel data, Parcel reply, int flags) throws RemoteException {
      if (code == INTERFACE_TRANSACTION) {
        reply.writeString(DESCRIPTOR);
        return true;
      }
      if (code >= ATTACH && other()) return false;
      enforceOwn(data);
      Application app = app();
      Handler main = new Handler(Looper.getMainLooper());
      switch (code) {
        case BIND -> {
          Intent intent = intent(data);
          int bindFlags = data.readInt();
          serve(intent, bindFlags, data.readStrongBinder());
          reply.writeNoException();
        }
        case UNBIND -> {
          unserve(data.readStrongBinder());
          reply.writeNoException();
        }
        case START -> {
          BackgroundWork.startService(intent(data));
          reply.writeNoException();
        }
        case STOP -> {
          boolean ran = BackgroundWork.stopService(intent(data));
          reply.writeNoException();
          reply.writeInt(ran ? 1 : 0);
        }
        case PROVIDER -> {
          IBinder b = ownProvider(data.readString());
          reply.writeNoException();
          reply.writeStrongBinder(b);
        }
        case BROADCAST -> {
          Intent intent = intent(data);
          String permission = data.readString();
          boolean shell = data.readInt() != 0;
          int uid = data.readInt();
          String sender = data.readString();
          if (sender == null) main.post(() -> receive(intent, permission, shell));
          else main.post(() -> receive(intent, permission, shell, uid, sender));
          reply.writeNoException();
        }
        case RUNNING -> {
          setRunning(data.createStringArrayList(), data.createIntArray(), data.createIntArray());
          reply.writeNoException();
        }
        case PERMISSIONS -> {
          permissions(app, data.createStringArrayList());
          reply.writeNoException();
        }
        case NOTIFICATIONS -> {
          String from = data.readString();
          var change = ProcessNotifications.Change.read(data);
          ProcessNotifications.onMain(() -> {
            synchronized (ProcessNotifications.ORDER) {
              ProcessNotifications.apply(change, from);
              if (other()) return;
              passOn(change, from);
              acknowledge(ProcessNotifications.ack(change), from);
            }
          });
          reply.writeNoException();
        }
        case DEVICE -> {
          ProcessDevice.apply(data.createStringArray());
          reply.writeNoException();
        }
        case CLIPBOARD -> {
          Parcel copy = Parcel.obtain();  // for the main thread, once this one's is gone
          copy.appendFrom(data, data.dataPosition(), data.dataAvail());
          copy.setDataPosition(0);
          main.post(() -> {
            ProcessClipboard.take(copy);
            copy.recycle();
          });
          reply.writeNoException();
        }
        case OBSERVERS -> {
          String from = data.readString();
          Uri uri = data.readTypedObject(Uri.CREATOR);
          int notifyFlags = data.readInt();
          reply.writeNoException();
          TOLD.set(uri);
          try {
            app.getContentResolver().notifyChange(uri, null, notifyFlags);
          } finally {
            TOLD.remove();
          }
          if (!other()) observers(uri, notifyFlags, from);
        }
        case JOB -> {
          JobInfo job = data.readTypedObject(JobInfo.CREATOR);
          String namespace = data.readString();
          IBinder ends = data.readStrongBinder();
          int number = data.readInt();
          main.post(() -> BackgroundWork.runForAnother(job, namespace, new JobQueue(ends, number), finished -> later(defaultName(), () -> {
            Parcel run = request();
            run.writeInt(number);
            run.writeInt(finished ? 1 : 0);
            call(ends, ENDED, run).recycle();
          })));
          reply.writeNoException();
        }
        case WORK -> {
          String[] command = data.createStringArray();
          var answer = new CompletableFuture<Answer>();
          main.post(() -> {
            String r = BackgroundWork.of(app).runHere(command);
            answer.complete(new Answer(r, Answers.isFailed(r)));
          });
          Answer r = answer.completeOnTimeout(new Answer("busy", true), WORK_MS, TimeUnit.MILLISECONDS).join();
          reply.writeNoException();
          reply.writeInt(r.failed ? 1 : 0);
          reply.writeString(r.text);
        }
        case SCREEN -> {
          screen(main, data.readInt(), data.readInt(), data);
          reply.writeNoException();
        }
        case NAVIGATE_UP -> {
          AwayActivity a = AwayActivity.of(data.readInt());
          boolean found = a != null && AppTasks.askedUp(a, intent(data), data.readInt(), intent(data));
          reply.writeNoException();
          reply.writeInt(found ? 1 : 0);
        }
        case ATTACH -> {
          var notifications = attach(data.readString(), data.readInt(), data.readStrongBinder());
          reply.writeNoException();
          writeAll(notifications, reply);
          ProcessClipboard.write(reply);
        }
        case PROCESS -> {
          IBinder b = started(data.readString(), data.readInt() != 0);
          reply.writeNoException();
          reply.writeStrongBinder(b);
        }
        case ROUTE -> {
          Intent intent = intent(data);
          String permission = data.readString(), from = data.readString();
          main.post(() -> route(intent, permission, from, false));
          reply.writeNoException();
        }
        case ACTIVITY -> {
          Intent intent = intent(data);
          int asking = data.readInt(), request = data.readInt();
          main.post(() -> startActivity(intent, asking, request));
          reply.writeNoException();
        }
        case KILL -> {
          killed(data.readInt(), data.readString());
          reply.writeNoException();
        }
        default -> {
          return super.onTransact(code, data, reply, flags);
        }
      }
      return true;
    }
  }

  private static List<ProcessNotifications.Change> attach(String name, int pid, IBinder theirs) throws RemoteException {
    Other o;
    synchronized (OTHERS) {
      o = OTHERS.get(name);
    }
    if (o == null) throw new IllegalStateException("no process " + name + " was started");
    o.pid = pid;
    theirs.linkToDeath(() -> gone(o), 0);
    List<ProcessNotifications.Change> notifications;
    synchronized (ProcessNotifications.ORDER) {  // a change from here on is sent to it, one before is in these
      notifications = new ArrayList<>(o.acks);  // first: it takes what follows only for what it has no change of its own to
      notifications.addAll(ProcessNotifications.all());
      ProcessDevice.attached(name, theirs, o.changes, () -> o.node.complete(theirs));
    }
    ProcessClipboard.follow();
    tellPermissions(name, theirs);  // it began with those of when it was started, and one may have changed since
    tellRunning();
    return notifications;
  }
}

package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import java.net.ConnectException;
import java.net.InetSocketAddress;
import java.net.UnknownHostException;
import java.util.List;

/** ConnectivityManager on and off the network (its callbacks are in the java-core fixture), and what JobInfo reports and refuses. */
public final class JobsTest {
  private static final String BUILDER = Jobs.BUILDER, INFO = Jobs.INFO;

  private static void expect(Object expected, Object actual) {
    if (!java.util.Objects.equals(expected, actual)) throw new AssertionError("expected " + expected + ", got " + actual);
  }

  // A simulated network is visible to Android even when the launch forbids every host connection.
  private static void blockedLaunch() throws Exception {
    Vm vm = new Vm(List.of(), "blocked");
    var profile = Connectivity.Profile.ONLINE.blockedLaunch();
    profile.initialize(vm);
    vm.framework.launch("Landroid/app/Activity;");
    Object manager = vm.framework.context.instance(Connectivity.MANAGER);
    Object wifi = vm.framework.context.instance(Connectivity.WIFI);
    Object network = vm.call(manager, "getActiveNetwork", "()" + Connectivity.NETWORK);
    expect(true, network != null);
    expect(0, vm.call(manager, "isActiveNetworkMetered", "()Z"));
    expect(1, vm.call(wifi, "isWifiEnabled", "()Z"));
    expect("1\n", DeviceSettings.shell(vm, List.of("settings", "get", "global", "wifi_on")));
    Connectivity.command(vm, "wifi signal -71");
    Object caps = vm.call(manager, "getNetworkCapabilities", "(Landroid/net/Network;)Landroid/net/NetworkCapabilities;", network);
    expect(-71, vm.call(caps, "getSignalStrength", "()I"));
    expect(1, vm.call(caps, "hasTransport", "(I)Z", 1));
    Connectivity.command(vm, "reconnect");
    expect(false, vm.networkAllowed);
    expect(false, vm.network);
    expect(false, Connectivity.online(vm));
    expect(false, Connectivity.track(vm, new Object()));
    Obj builder = vm.construct(BUILDER, "(ILandroid/content/ComponentName;)V", 7, Component.peer(new Component("blocked", "blocked.Work")));
    vm.call(builder, "setRequiredNetworkType", "(I)" + BUILDER, 1);
    Obj scheduler = vm.allocate(Jobs.SCHEDULER);
    expect(1, vm.call(scheduler, "schedule", "(" + INFO + ")I", vm.call(builder, "build", "()" + INFO)));
    expect(6, vm.call(scheduler, "getPendingJobReason", "(I)I", 7)); // still waiting for network access
    try { GuestNet.addresses(vm, "blocked.invalid"); throw new AssertionError("allowed DNS"); }
    catch (UnknownHostException expected) { }
    try (GuestSocket socket = new GuestSocket(vm)) {
      socket.connect(InetSocketAddress.createUnresolved("blocked.invalid", 443));
      throw new AssertionError("allowed TCP");
    } catch (ConnectException expected) {
      expect(true, expected.getMessage().contains("ENETUNREACH"));
    }
    Connectivity.command(vm, "offline");
    expect(null, Connectivity.active(vm));
    expect(null, vm.call(manager, "getNetworkCapabilities", "(Landroid/net/Network;)Landroid/net/NetworkCapabilities;", network));
    expect(true, Connectivity.command(vm, "online").startsWith("error: --no-network"));
    expect(null, Connectivity.active(vm));
    expect(false, vm.network);

    // A restart creates a fresh guest from the launch profile, including its traffic restriction.
    Vm next = new Vm(List.of(), "blocked");
    profile.initialize(next);
    expect(true, Connectivity.active(next) != null);
    expect(false, next.network);
    expect(false, next.networkAllowed);
  }

  private static void networkTypes(Vm vm) {
    String network = "Landroid/net/NetworkRequest;";
    Obj builder = vm.construct(BUILDER, "(I" + Component.TYPE + ")V", 9, Component.peer(new Component("fixture", "fixture.Work")));
    for (int type : new int[]{1, 2, 3, 4, 0}) {
      vm.call(builder, "setRequiredNetworkType", "(I)" + BUILDER, type);
      Object job = vm.call(builder, "build", "()" + INFO);
      Object request = vm.call(job, "getRequiredNetwork", "()" + network);
      if (type == 0) expect(null, request);
      else {
        expect(1, vm.call(request, "hasCapability", "(I)Z", 12)); // internet
        expect(1, vm.call(request, "hasCapability", "(I)Z", 16)); // validated
        expect(type == 2 ? 1 : 0, vm.call(request, "hasCapability", "(I)Z", 11));
        expect(type == 3 ? 1 : 0, vm.call(request, "hasCapability", "(I)Z", 18));
        expect(type == 4 ? 1 : 0, vm.call(request, "hasTransport", "(I)Z", 0));
      }
      vm.call(builder, "setRequiredNetwork", "(" + network + ")" + BUILDER, request);
      expect(type, vm.call(vm.call(builder, "build", "()" + INFO), "getNetworkType", "()I"));
    }
  }

  public static void main(String[] args) throws Exception {
    blockedLaunch();
    Vm vm = new Vm(List.of(), "fixture");
    vm.framework.launch("Landroid/app/Activity;");
    networkTypes(vm);
    Obj manager = (Obj) vm.call(vm.framework.app, "getSystemService", "(Ljava/lang/String;)Ljava/lang/Object;", "connectivity");
    Object network = vm.call(manager, "getActiveNetwork", "()" + Connectivity.NETWORK);
    Object can = vm.call(manager, "getNetworkCapabilities", "(" + Connectivity.NETWORK + ")" + "Landroid/net/NetworkCapabilities;", network);
    expect(1, vm.call(can, "hasCapability", "(I)Z", 12));
    expect(1, vm.call(can, "hasTransport", "(I)Z", 1));
    expect(0, vm.call(can, "hasTransport", "(I)Z", 0));
    expect(0, vm.call(manager, "isActiveNetworkMetered", "()Z"));
    Obj wifi = vm.framework.context.instance(Connectivity.WIFI);
    Object original = vm.call(wifi, "getConnectionInfo", "()Landroid/net/wifi/WifiInfo;");
    expect(-50, vm.call(original, "getRssi", "()I"));
    Connectivity.command(vm, "wifi signal level 2");
    expect(-71, vm.call(vm.call(wifi, "getConnectionInfo", "()Landroid/net/wifi/WifiInfo;"), "getRssi", "()I"));
    expect(-50, vm.call(original, "getRssi", "()I")); // existing objects are snapshots
    expect(true, Connectivity.command(vm, "wifi signal level 5").startsWith("error:"));
    java.net.Socket socket = new java.net.Socket(); // unconnected, never contacts a host
    expect(true, Connectivity.track(vm, socket));
    Connectivity.command(vm, "cellular on");
    expect(false, socket.isClosed()); // Wi-Fi still default
    expect(2, ((Object[]) vm.call(manager, "getAllNetworks", "()[Landroid/net/Network;")).length);
    expect(network, Connectivity.active(vm));
    Connectivity.command(vm, "wifi off");
    expect(true, socket.isClosed());
    Object mobile = Connectivity.active(vm);
    expect(1, vm.call(manager, "isActiveNetworkMetered", "()Z"));
    expect(0, vm.call(wifi, "isWifiEnabled", "()Z"));
    Object cell = vm.call(manager, "getNetworkCapabilities", "(Landroid/net/Network;)Landroid/net/NetworkCapabilities;", mobile);
    expect(1, vm.call(cell, "hasTransport", "(I)Z", 0));
    expect(0, vm.call(cell, "hasCapability", "(I)Z", 11));
    Connectivity.command(vm, "offline");
    expect(false, vm.network);
    Connectivity.command(vm, "airplane-off");
    expect(mobile, Connectivity.active(vm));
    Connectivity.command(vm, "mobile off");
    Connectivity.command(vm, "online");
    expect(false, vm.network); // both radios remain off
    expect(null, vm.call(manager, "getActiveNetwork", "()" + Connectivity.NETWORK));
    expect(null, vm.call(manager, "getActiveNetworkInfo", "()" + "Landroid/net/NetworkInfo;"));

    Obj builder = vm.construct(BUILDER, "(ILandroid/content/ComponentName;)V", 7, Component.peer(new Component("fixture", "fixture.Work")));
    vm.call(builder, "setRequiresCharging", "(Z)" + BUILDER, 1);
    vm.call(builder, "setRequiredNetworkType", "(I)" + BUILDER, 1);
    vm.call(builder, "setPeriodic", "(J)" + BUILDER, 1000L);
    Object info = vm.call(builder, "build", "()" + INFO);
    expect(1, vm.call(info, "isRequireCharging", "()Z"));
    expect(900_000L, vm.call(info, "getIntervalMillis", "()J"));
    expect(30_000L, vm.call(info, "getInitialBackoffMillis", "()J"));
    Obj scheduler = vm.allocate(Jobs.SCHEDULER);
    expect(1, vm.call(scheduler, "schedule", "(" + INFO + ")I", info));
    expect(6, vm.call(scheduler, "getPendingJobReason", "(I)I", 7)); // the network it asked for
    Connectivity.command(vm, "wifi on");
    expect(true, vm.network);
    expect(9, vm.call(scheduler, "getPendingJobReason", "(I)I", 7));
    vm.call(scheduler, "cancel", "(I)V", 7);
    expect(null, vm.call(scheduler, "getPendingJob", "(I)" + INFO, 7));
    vm.call(builder, "setMinimumLatency", "(J)" + BUILDER, 5L);
    try {
      vm.call(builder, "build", "()" + INFO);
      throw new AssertionError("a periodic job took a latency");
    } catch (Vm.Thrown expected) { }
    Vm paused = new Vm(List.of(), "paused");
    Connectivity.Profile.OFFLINE.initialize(paused);
    paused.framework.launch("Landroid/app/Activity;");
    expect(false, Connectivity.online(paused));
    expect(null, Connectivity.active(paused));
    expect(false, Connectivity.track(paused, new Object()));
    expect(true, Connectivity.radios(paused).airplane());
    Connectivity.command(paused, "online");
    expect(true, Connectivity.online(paused));
    expect(1, Connectivity.radios(paused).transport());
    expect(true, Connectivity.active(paused) != null);

    Vm offline = new Vm(List.of(), "offline");
    Connectivity.Profile.BLOCKED.initialize(offline);
    expect(true, Connectivity.radios(offline).airplane());
    expect(true, Connectivity.radios(offline).wifi());
    expect(null, Connectivity.active(offline));
    for (String command : List.of("wifi on", "mobile toggle", "airplane-off", "online")) {
      expect(true, Connectivity.command(offline, command).startsWith("error:"));
      expect(false, offline.network);
      expect(null, Connectivity.active(offline));
    }
    jobInfoEquality(vm);
    workQueueLifecycle();
    System.out.println("job and connectivity checks passed");
  }

  private static Obj buildJob(Vm vm, String pkg, int id, String name, long minLatency, long periodicMs, int networkType) {
    Obj builder = vm.construct(BUILDER, "(I" + Component.TYPE + ")V", id,
        Component.peer(new Component(pkg, "android.app.job.JobService")));
    Obj extras = vm.construct(Extras.PERSISTABLE);
    vm.call(extras, "putString", "(Ljava/lang/String;Ljava/lang/String;)V", "name", name);
    vm.call(builder, "setExtras", "(" + Extras.PERSISTABLE + ")" + BUILDER, extras);
    if (periodicMs > 0) vm.call(builder, "setPeriodic", "(J)" + BUILDER, periodicMs);
    else if (minLatency > 0) vm.call(builder, "setMinimumLatency", "(J)" + BUILDER, minLatency);
    else vm.call(builder, "setOverrideDeadline", "(J)" + BUILDER, 0L);
    if (networkType > 0) vm.call(builder, "setRequiredNetworkType", "(I)" + BUILDER, networkType);
    return (Obj) vm.call(builder, "build", "()" + INFO);
  }

  private static Obj workItem(Vm vm, String action) {
    Obj intent = vm.construct(Intents.TYPE, "(Ljava/lang/String;)V", action);
    return vm.construct(Jobs.ITEM, "(" + Intents.TYPE + ")V", intent);
  }

  private static void drainMain(Vm vm, long[] now) {
    for (int i = 0; i < 200 && vm.framework.loopers.dispatch(now[0]); i++) {}
  }

  private static void expectIllegal(Runnable action, String message) {
    try {
      action.run();
      throw new AssertionError("expected IllegalArgumentException: " + message);
    } catch (Vm.Thrown expected) {
      if (!(expected.value instanceof IllegalArgumentException)) throw expected;
    }
  }

  private static void jobInfoEquality(Vm vm) {
    Obj svc = Component.peer(new Component("fixture", "fixture.Work"));
    Obj svcCopy = Component.peer(new Component("fixture", "fixture.Work"));
    Obj b1 = vm.construct(BUILDER, "(I" + Component.TYPE + ")V", 11, svc);
    Obj b2 = vm.construct(BUILDER, "(I" + Component.TYPE + ")V", 11, svcCopy);
    Obj e1 = vm.construct(Extras.PERSISTABLE);
    Obj e2 = vm.construct(Extras.PERSISTABLE);
    vm.call(e1, "putString", "(Ljava/lang/String;Ljava/lang/String;)V", "k", "v");
    vm.call(e2, "putString", "(Ljava/lang/String;Ljava/lang/String;)V", "k", "v");
    vm.call(b1, "setExtras", "(" + Extras.PERSISTABLE + ")" + BUILDER, e1);
    vm.call(b2, "setExtras", "(" + Extras.PERSISTABLE + ")" + BUILDER, e2);
    vm.call(b1, "setRequiredNetworkType", "(I)" + BUILDER, 1);
    vm.call(b2, "setRequiredNetworkType", "(I)" + BUILDER, 1);
    Obj t1 = vm.construct(Jobs.TRIGGER, "(" + GuestUri.TYPE + "I)V", GuestUri.parse("content://fixture/a"), 1);
    Obj t2 = vm.construct(Jobs.TRIGGER, "(" + GuestUri.TYPE + "I)V", GuestUri.parse("content://fixture/a"), 1);
    Obj t3 = vm.construct(Jobs.TRIGGER, "(" + GuestUri.TYPE + "I)V", GuestUri.parse("content://fixture/a"), 0);
    expect(1, vm.call(t1, "equals", "(Ljava/lang/Object;)Z", t2));
    expect(vm.call(t1, "hashCode", "()I"), vm.call(t2, "hashCode", "()I"));
    expect(0, vm.call(t1, "equals", "(Ljava/lang/Object;)Z", t3));
    vm.call(b1, "addTriggerContentUri", "(" + Jobs.TRIGGER + ")" + BUILDER, t1);
    vm.call(b2, "addTriggerContentUri", "(" + Jobs.TRIGGER + ")" + BUILDER, t2);
    Obj j1 = (Obj) vm.call(b1, "build", "()" + INFO);
    Obj j2 = (Obj) vm.call(b2, "build", "()" + INFO);
    expect(1, vm.call(j1, "equals", "(Ljava/lang/Object;)Z", j2));
    expect(vm.call(j1, "hashCode", "()I"), vm.call(j2, "hashCode", "()I"));
    // Mutating the bundle after build() must not mutate the built JobInfo.
    vm.call(e1, "putString", "(Ljava/lang/String;Ljava/lang/String;)V", "k", "changed");
    Obj j3 = (Obj) vm.call(b1, "build", "()" + INFO);
    expect(1, vm.call(j1, "equals", "(Ljava/lang/Object;)Z", j2));
    expect(0, vm.call(j1, "equals", "(Ljava/lang/Object;)Z", j3));
    // Unset vs empty Extras compare equal, even after getExtras() lazily allocates one.
    Obj plain1 = (Obj) vm.call(vm.construct(BUILDER, "(I" + Component.TYPE + ")V", 12, svc), "build", "()" + INFO);
    Obj plain2 = (Obj) vm.call(vm.construct(BUILDER, "(I" + Component.TYPE + ")V", 12, svcCopy), "build", "()" + INFO);
    vm.call(plain1, "getExtras", "()" + Extras.PERSISTABLE);
    expect(1, vm.call(plain1, "equals", "(Ljava/lang/Object;)Z", plain2));
    // Changing latency or periodic interval produces an unequal JobInfo.
    Obj lat = vm.construct(BUILDER, "(I" + Component.TYPE + ")V", 12, svc);
    vm.call(lat, "setMinimumLatency", "(J)" + BUILDER, 50L);
    expect(0, vm.call(plain1, "equals", "(Ljava/lang/Object;)Z", vm.call(lat, "build", "()" + INFO)));
  }

  private static void workQueueLifecycle() throws Exception {
    dev.apksim.ArtManifest manifest = Apk.read(java.nio.file.Path.of("testapks/focus-fixture/focus-fixture.apk")).manifest();
    String pkg = manifest.packageName();
    manifest.startTag("service", java.util.Map.of("android:name", "android.app.job.JobService",
        "android:permission", "android.permission.BIND_JOB_SERVICE"));
    manifest.endTag("service");
    Vm vm = new Vm(List.of(), pkg);
    vm.framework.manifest = manifest;
    long[] now = {1_000L};
    vm.framework.clock = () -> now[0];
    vm.framework.launch("Landroid/app/Activity;");
    Obj scheduler = vm.allocate(Jobs.SCHEDULER);
    Obj service = Services.of(vm).hold("android.app.job.JobService");

    // 1) Mirror JobsActivity.kt "Interrupt" (rules 1, 2, 3): LEFT, CANCELLED, REPLACED, REPLACES, NOT_YET_RUN.
    final int LEFT = 73, CANCELLED = 74, REPLACED = 75, REPLACES = 76, NOT_YET_RUN = 77;
    var interrupted = new java.util.concurrent.CopyOnWriteArrayList<String>();
    var stopReasons = new java.util.concurrent.CopyOnWriteArrayList<String>();
    var errors = new java.util.concurrent.CopyOnWriteArrayList<Throwable>();
    var workers = new java.util.concurrent.CopyOnWriteArrayList<Thread>();

    service.data = new Dynamic.Target() {
      @Override public boolean matches(String key) {
        return key.startsWith("onStartJob(") || key.startsWith("onStopJob(");
      }
      @Override public Object call(Vm g, String key, Object[] words) {
        Obj params = (Obj) words[1];
        int id = (int) g.call(params, "getJobId", "()I");
        if (key.startsWith("onStopJob(")) {
          stopReasons.add(id + ":" + g.call(params, "getStopReason", "()I"));
          return 0;
        }
        if (id == REPLACES) {
          g.call(scheduler, "schedule", "(" + INFO + ")I", buildJob(g, pkg, NOT_YET_RUN, "-new", 0, 0, 0));
          return 0;
        }
        Thread t = new Thread(() -> {
          try {
            while (true) {
              Obj w = (Obj) g.call(params, "dequeueWork", "()" + Jobs.ITEM);
              if (w == null) break;
              Obj intent = (Obj) g.call(w, "getIntent", "()" + Intents.TYPE);
              String action = (String) g.call(intent, "getAction", "()Ljava/lang/String;");
              int count = (int) g.call(w, "getDeliveryCount", "()I");
              Obj extras = (Obj) g.call(params, "getExtras", "()" + Extras.PERSISTABLE);
              String name = (String) g.call(extras, "getString", "(Ljava/lang/String;)Ljava/lang/String;", "name");
              interrupted.add(action + name + "#" + count);
              if ("f".equals(action)) {
                g.call(service, "jobFinished", "(" + Jobs.PARAMS + "Z)V", params, 0);
                // completeWork after jobFinished returns cleanly (rule 3 sibling).
                g.call(params, "completeWork", "(" + Jobs.ITEM + ")V", w);
                g.call(scheduler, "enqueue", "(" + INFO + Jobs.ITEM + ")I", buildJob(g, pkg, LEFT, "", 0, 0, 0), workItem(g, "k"));
                return;
              }
              if ("g".equals(action)) {
                g.call(scheduler, "cancel", "(I)V", CANCELLED);
                g.call(scheduler, "enqueue", "(" + INFO + Jobs.ITEM + ")I", buildJob(g, pkg, CANCELLED, "", 0, 0, 0), workItem(g, "h"));
              }
              if ("i".equals(action) && count == 1) {
                g.call(scheduler, "schedule", "(" + INFO + ")I", buildJob(g, pkg, REPLACED, "", 0, 0, 0));
              }
              g.call(params, "completeWork", "(" + Jobs.ITEM + ")V", w);
            }
          } catch (Throwable err) {
            errors.add(err);
          }
        });
        workers.add(t);
        t.start();
        return 1;
      }
    };

    vm.call(scheduler, "enqueue", "(" + INFO + Jobs.ITEM + ")I", buildJob(vm, pkg, LEFT, "", 0, 0, 0), workItem(vm, "f"));
    vm.call(scheduler, "enqueue", "(" + INFO + Jobs.ITEM + ")I", buildJob(vm, pkg, LEFT, "", 0, 0, 0), workItem(vm, "never"));
    vm.call(scheduler, "enqueue", "(" + INFO + Jobs.ITEM + ")I", buildJob(vm, pkg, CANCELLED, "", 0, 0, 0), workItem(vm, "g"));
    vm.call(scheduler, "enqueue", "(" + INFO + Jobs.ITEM + ")I", buildJob(vm, pkg, REPLACED, "", 0, 0, 0), workItem(vm, "i"));
    vm.call(scheduler, "schedule", "(" + INFO + ")I", buildJob(vm, pkg, REPLACES, "", 0, 0, 0));
    vm.call(scheduler, "enqueue", "(" + INFO + Jobs.ITEM + ")I", buildJob(vm, pkg, NOT_YET_RUN, "-old", 0, 0, 0), workItem(vm, "l"));

    for (int i = 0; i < 400; i++) {
      drainMain(vm, now);
      if (((List<?>) vm.call(scheduler, "getAllPendingJobs", "()Ljava/util/List;")).isEmpty() && workers.size() >= 6) {
        boolean anyAlive = false;
        for (Thread t : workers) anyAlive |= t.isAlive();
        if (!anyAlive) break;
      }
      Thread.sleep(5);
    }
    for (Thread t : workers) t.join(5000);
    drainMain(vm, now);
    expect(List.of(), errors);
    var sorted = new java.util.ArrayList<>(interrupted);
    java.util.Collections.sort(sorted);
    expect("f#1 g#1 h#1 i#1 i#2 k#1 l-new#1", String.join(" ", sorted));
    expect(true, stopReasons.contains(CANCELLED + ":1"));
    expect(true, stopReasons.contains(REPLACED + ":1"));

    // 2) Synchronous single-threaded scenarios covering all 4 rules + siblings deterministically.
    var log = new java.util.ArrayList<String>();
    var activeParams = new java.util.HashMap<Integer, Obj>();
    boolean[] stopRetry = {true};
    boolean[] startReturn = {true};

    service.data = new Dynamic.Target() {
      @Override public boolean matches(String key) {
        return key.startsWith("onStartJob(") || key.startsWith("onStopJob(");
      }
      @Override public Object call(Vm g, String key, Object[] words) {
        Obj params = (Obj) words[1];
        int id = (int) g.call(params, "getJobId", "()I");
        Obj extras = (Obj) g.call(params, "getExtras", "()" + Extras.PERSISTABLE);
        String name = (String) g.call(extras, "getString", "(Ljava/lang/String;)Ljava/lang/String;", "name");
        if (key.startsWith("onStopJob(")) {
          log.add("stop:" + id + name + ":" + g.call(params, "getStopReason", "()I"));
          return stopRetry[0] ? 1 : 0;
        }
        log.add("start:" + id + name);
        activeParams.put(id, params);
        return startReturn[0] ? 1 : 0;
      }
    };

    // 2a) Rule 1: periodic job drops remaining work on jobFinished(false), keeps next 24h window, and later enqueue joins without running immediately.
    long day = 24 * 3_600_000L;
    Obj daily = buildJob(vm, pkg, 10, "", 0, day, 0);
    vm.call(scheduler, "enqueue", "(" + INFO + Jobs.ITEM + ")I", daily, workItem(vm, "one"));
    vm.call(scheduler, "enqueue", "(" + INFO + Jobs.ITEM + ")I", daily, workItem(vm, "left"));
    drainMain(vm, now);
    Obj p10 = activeParams.get(10);
    Obj w10 = (Obj) vm.call(p10, "dequeueWork", "()" + Jobs.ITEM);
    expect("one", vm.call(vm.call(w10, "getIntent", "()" + Intents.TYPE), "getAction", "()Ljava/lang/String;"));
    vm.call(p10, "completeWork", "(" + Jobs.ITEM + ")V", w10);
    vm.call(service, "jobFinished", "(" + Jobs.PARAMS + "Z)V", p10, 0);
    vm.call(scheduler, "enqueue", "(" + INFO + Jobs.ITEM + ")I", daily, workItem(vm, "after"));
    now[0] += 5_000L;
    drainMain(vm, now);
    expect(List.of("start:10"), log); // did NOT run again immediately
    expect(true, vm.call(scheduler, "getPendingJob", "(I)" + INFO, 10) != null);
    now[0] += day;
    drainMain(vm, now);
    expect(List.of("start:10", "start:10"), log);
    Obj p10b = activeParams.get(10);
    Obj w10b = (Obj) vm.call(p10b, "dequeueWork", "()" + Jobs.ITEM);
    expect("after", vm.call(vm.call(w10b, "getIntent", "()" + Intents.TYPE), "getAction", "()Ljava/lang/String;"));
    expect(1, vm.call(w10b, "getDeliveryCount", "()I"));
    vm.call(p10b, "completeWork", "(" + Jobs.ITEM + ")V", w10b);
    expect(null, vm.call(p10b, "dequeueWork", "()" + Jobs.ITEM)); // drained
    vm.call(scheduler, "cancel", "(I)V", 10);
    log.clear();

    // 2b) Rule 1 sibling: onStartJob returning false drops remaining enqueued work and removes the job.
    startReturn[0] = false;
    vm.call(scheduler, "enqueue", "(" + INFO + Jobs.ITEM + ")I", buildJob(vm, pkg, 11, "", 0, 0, 0), workItem(vm, "dropped"));
    drainMain(vm, now);
    expect(null, vm.call(scheduler, "getPendingJob", "(I)" + INFO, 11));
    startReturn[0] = true;
    log.clear();

    // 2c) Rule 2: schedule replaces running job carrying BOTH out (first, count+1) and waiting work, and old run's completeWork returns cleanly.
    vm.call(scheduler, "enqueue", "(" + INFO + Jobs.ITEM + ")I", buildJob(vm, pkg, 20, "-v1", 0, 0, 0), workItem(vm, "done"));
    vm.call(scheduler, "enqueue", "(" + INFO + Jobs.ITEM + ")I", buildJob(vm, pkg, 20, "-v1", 0, 0, 0), workItem(vm, "out"));
    vm.call(scheduler, "enqueue", "(" + INFO + Jobs.ITEM + ")I", buildJob(vm, pkg, 20, "-v1", 0, 0, 0), workItem(vm, "wait"));
    drainMain(vm, now);
    Obj p20 = activeParams.get(20);
    Obj done20 = (Obj) vm.call(p20, "dequeueWork", "()" + Jobs.ITEM);
    Obj out20 = (Obj) vm.call(p20, "dequeueWork", "()" + Jobs.ITEM);
    vm.call(p20, "completeWork", "(" + Jobs.ITEM + ")V", done20);
    // Negative sibling checks while active: duplicate completion and un-dequeued item throw IllegalArgumentException.
    expectIllegal(() -> vm.call(p20, "completeWork", "(" + Jobs.ITEM + ")V", done20), "duplicate completeWork");
    expectIllegal(() -> vm.call(p20, "completeWork", "(" + Jobs.ITEM + ")V", workItem(vm, "never")), "non-dequeued completeWork");
    // Replace running job 20 via schedule() without an item.
    vm.call(scheduler, "schedule", "(" + INFO + ")I", buildJob(vm, pkg, 20, "-v2", 0, 0, 0));
    // Rule 3: old run calling completeWork and dequeueWork after replacement does not throw and sees null.
    vm.call(p20, "completeWork", "(" + Jobs.ITEM + ")V", out20);
    expect(null, vm.call(p20, "dequeueWork", "()" + Jobs.ITEM));
    drainMain(vm, now);
    expect(List.of("start:20-v1", "stop:20-v1:1", "start:20-v2"), log);
    Obj p20b = activeParams.get(20);
    Obj r1 = (Obj) vm.call(p20b, "dequeueWork", "()" + Jobs.ITEM);
    expect("out", vm.call(vm.call(r1, "getIntent", "()" + Intents.TYPE), "getAction", "()Ljava/lang/String;"));
    expect(2, vm.call(r1, "getDeliveryCount", "()I"));
    vm.call(p20b, "completeWork", "(" + Jobs.ITEM + ")V", r1);
    Obj r2 = (Obj) vm.call(p20b, "dequeueWork", "()" + Jobs.ITEM);
    expect("wait", vm.call(vm.call(r2, "getIntent", "()" + Intents.TYPE), "getAction", "()Ljava/lang/String;"));
    expect(1, vm.call(r2, "getDeliveryCount", "()I"));
    vm.call(p20b, "completeWork", "(" + Jobs.ITEM + ")V", r2);
    expect(null, vm.call(p20b, "dequeueWork", "()" + Jobs.ITEM)); // drains and finishes synchronously
    expect(null, vm.call(scheduler, "getPendingJob", "(I)" + INFO, 20));
    // Immediate enqueue after drain starts a fresh job instead of joining the drained one.
    vm.call(scheduler, "enqueue", "(" + INFO + Jobs.ITEM + ")I", buildJob(vm, pkg, 20, "-v3", 0, 0, 0), workItem(vm, "fresh"));
    drainMain(vm, now);
    Obj p20c = activeParams.get(20);
    Obj r3 = (Obj) vm.call(p20c, "dequeueWork", "()" + Jobs.ITEM);
    expect("fresh", vm.call(vm.call(r3, "getIntent", "()" + Intents.TYPE), "getAction", "()Ljava/lang/String;"));
    vm.call(p20c, "completeWork", "(" + Jobs.ITEM + ")V", r3);
    expect(null, vm.call(p20c, "dequeueWork", "()" + Jobs.ITEM));
    log.clear();

    // 2d) Rule 4: enqueue with changed JobInfo replaces pending and running jobs while carrying work; equal JobInfo joins; Intent is copied on enqueue.
    Obj mutableIntent = vm.construct(Intents.TYPE, "(Ljava/lang/String;)V", "m");
    Obj itemM = vm.construct(Jobs.ITEM, "(" + Intents.TYPE + ")V", mutableIntent);
    vm.call(scheduler, "enqueue", "(" + INFO + Jobs.ITEM + ")I", buildJob(vm, pkg, 30, "-v1", 50, 0, 0), itemM);
    vm.call(mutableIntent, "setAction", "(Ljava/lang/String;)" + Intents.TYPE, "mutated");
    Obj infoV2 = buildJob(vm, pkg, 30, "-v2", 50, 0, 0);
    vm.call(scheduler, "enqueue", "(" + INFO + Jobs.ITEM + ")I", infoV2, workItem(vm, "n"));
    expect(infoV2, vm.call(scheduler, "getPendingJob", "(I)" + INFO, 30));
    // Unchanged JobInfo (new equal instance) joins without replacing.
    Obj infoV2Equal = buildJob(vm, pkg, 30, "-v2", 50, 0, 0);
    vm.call(scheduler, "enqueue", "(" + INFO + Jobs.ITEM + ")I", infoV2Equal, workItem(vm, "o"));
    expect(infoV2, vm.call(scheduler, "getPendingJob", "(I)" + INFO, 30));
    now[0] += 50L;
    drainMain(vm, now);
    expect(List.of("start:30-v2"), log);
    Obj p30 = activeParams.get(30);
    Obj wM = (Obj) vm.call(p30, "dequeueWork", "()" + Jobs.ITEM);
    expect("m", vm.call(vm.call(wM, "getIntent", "()" + Intents.TYPE), "getAction", "()Ljava/lang/String;"));
    // Enqueue with changed JobInfo while job 30 is running with wM out and n, o waiting.
    vm.call(scheduler, "enqueue", "(" + INFO + Jobs.ITEM + ")I", buildJob(vm, pkg, 30, "-v3", 0, 0, 0), workItem(vm, "p"));
    vm.call(p30, "completeWork", "(" + Jobs.ITEM + ")V", wM); // rule 3: returns cleanly
    drainMain(vm, now);
    expect(List.of("start:30-v2", "stop:30-v2:1", "start:30-v3"), log);
    Obj p30b = activeParams.get(30);
    for (String want : List.of("m#2", "n#1", "o#1", "p#1")) {
      Obj wi = (Obj) vm.call(p30b, "dequeueWork", "()" + Jobs.ITEM);
      String got = vm.call(vm.call(wi, "getIntent", "()" + Intents.TYPE), "getAction", "()Ljava/lang/String;")
          + "#" + vm.call(wi, "getDeliveryCount", "()I");
      expect(want, got);
      vm.call(p30b, "completeWork", "(" + Jobs.ITEM + ")V", wi);
    }
    expect(null, vm.call(p30b, "dequeueWork", "()" + Jobs.ITEM));
    log.clear();

    // 2e) Sibling: jobFinished(params, true) retries after backoff with uncompleted work first; stale delivery from prior run throws.
    Obj retryInfo = buildJob(vm, pkg, 40, "", 0, 0, 0);
    vm.call(scheduler, "enqueue", "(" + INFO + Jobs.ITEM + ")I", retryInfo, workItem(vm, "r1"));
    vm.call(scheduler, "enqueue", "(" + INFO + Jobs.ITEM + ")I", retryInfo, workItem(vm, "r2"));
    drainMain(vm, now);
    Obj p40 = activeParams.get(40);
    Obj r1First = (Obj) vm.call(p40, "dequeueWork", "()" + Jobs.ITEM);
    vm.call(service, "jobFinished", "(" + Jobs.PARAMS + "Z)V", p40, 1);
    now[0] += 30_000L;
    drainMain(vm, now);
    Obj p40b = activeParams.get(40);
    Obj r1Second = (Obj) vm.call(p40b, "dequeueWork", "()" + Jobs.ITEM);
    expect("r1", vm.call(vm.call(r1Second, "getIntent", "()" + Intents.TYPE), "getAction", "()Ljava/lang/String;"));
    expect(2, vm.call(r1Second, "getDeliveryCount", "()I"));
    expectIllegal(() -> vm.call(p40b, "completeWork", "(" + Jobs.ITEM + ")V", r1First), "stale delivery after retry");
    vm.call(p40b, "completeWork", "(" + Jobs.ITEM + ")V", r1Second);
    Obj r2First = (Obj) vm.call(p40b, "dequeueWork", "()" + Jobs.ITEM);
    expect("r2", vm.call(vm.call(r2First, "getIntent", "()" + Intents.TYPE), "getAction", "()Ljava/lang/String;"));
    expect(1, vm.call(r2First, "getDeliveryCount", "()I"));
    vm.call(p40b, "completeWork", "(" + Jobs.ITEM + ")V", r2First);
    expect(null, vm.call(p40b, "dequeueWork", "()" + Jobs.ITEM));
    log.clear();

    // 2f) Sibling: connectivity loss onStopJob returning true retries with work; returning false drops remaining work.
    Obj netInfo = buildJob(vm, pkg, 50, "", 0, 0, 1);
    vm.call(scheduler, "enqueue", "(" + INFO + Jobs.ITEM + ")I", netInfo, workItem(vm, "n1"));
    vm.call(scheduler, "enqueue", "(" + INFO + Jobs.ITEM + ")I", netInfo, workItem(vm, "n2"));
    drainMain(vm, now);
    Obj p50 = activeParams.get(50);
    Obj n1a = (Obj) vm.call(p50, "dequeueWork", "()" + Jobs.ITEM);
    stopRetry[0] = true;
    Connectivity.command(vm, "offline");
    drainMain(vm, now);
    expect(List.of("start:50", "stop:50:7"), log);
    vm.call(p50, "completeWork", "(" + Jobs.ITEM + ")V", n1a); // stopped run returns cleanly
    Connectivity.command(vm, "online");
    now[0] += 30_000L;
    drainMain(vm, now);
    Obj p50b = activeParams.get(50);
    Obj n1b = (Obj) vm.call(p50b, "dequeueWork", "()" + Jobs.ITEM);
    expect("n1", vm.call(vm.call(n1b, "getIntent", "()" + Intents.TYPE), "getAction", "()Ljava/lang/String;"));
    expect(2, vm.call(n1b, "getDeliveryCount", "()I"));
    stopRetry[0] = false;
    Connectivity.command(vm, "offline");
    drainMain(vm, now);
    expect(null, vm.call(scheduler, "getPendingJob", "(I)" + INFO, 50)); // onStopJob(false) dropped n1 and n2
    Connectivity.command(vm, "online");
    now[0] += 30_000L;
    drainMain(vm, now);
    expect(List.of("start:50", "stop:50:7", "start:50", "stop:50:7"), log);
    log.clear();

    // 2g) Sibling: remote job runner does not call remote dequeue/complete after jobFinished or stopForAnother.
    int[] remoteCalls = {0};
    Jobs.Remote remote = new Jobs.Remote() {
      @Override public Jobs.Dequeued dequeue() { remoteCalls[0]++; return new Jobs.Dequeued(null, true); }
      @Override public boolean complete(int delivery) { remoteCalls[0]++; return false; }
      @Override public void end(boolean success) {}
    };
    Obj remoteParams = Jobs.of(vm).runForAnother(buildJob(vm, pkg, 60, "-r", 0, 0, 0), null, new Jobs.Triggered(List.of(), 0), remote);
    vm.call(service, "jobFinished", "(" + Jobs.PARAMS + "Z)V", remoteParams, 0);
    expect(null, vm.call(remoteParams, "dequeueWork", "()" + Jobs.ITEM));
    vm.call(remoteParams, "completeWork", "(" + Jobs.ITEM + ")V", workItem(vm, "late"));
    expect(0, remoteCalls[0]);
    Obj remoteParams2 = Jobs.of(vm).runForAnother(buildJob(vm, pkg, 61, "-r", 0, 0, 0), null, new Jobs.Triggered(List.of(), 0), remote);
    Jobs.of(vm).stopForAnother(remoteParams2, Jobs.CANCELLED);
    expect(null, vm.call(remoteParams2, "dequeueWork", "()" + Jobs.ITEM));
    vm.call(remoteParams2, "completeWork", "(" + Jobs.ITEM + ")V", workItem(vm, "late"));
    expect(0, remoteCalls[0]);
  }
}

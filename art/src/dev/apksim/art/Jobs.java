package dev.apksim.art;

import dev.apksim.ArtManifest.Info;
import dev.apksim.ArtManifest.Kind;
import dev.apksim.art.Vm.Obj;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.Objects;

/**
 * JobScheduler for the app's own jobs while it runs. The simulated phone is charging, awake and has free storage, and
 * waits for the requested network. A change of radio reconsiders the jobs that could not run before.
 */
final class Jobs {
  static final String PREFIX = "Landroid/app/job/";
  static final String SCHEDULER = PREFIX + "JobScheduler;", SERVICE = PREFIX + "JobService;", INFO = PREFIX + "JobInfo;", BUILDER = PREFIX + "JobInfo$Builder;";
  static final String ENGINE = PREFIX + "JobServiceEngine;", LOCAL = PREFIX + "JobServiceEngine$Local;";
  static final String TRIGGER = PREFIX + "JobInfo$TriggerContentUri;", PARAMS = PREFIX + "JobParameters;", ITEM = PREFIX + "JobWorkItem;";
  private static final long MIN_PERIOD = 900_000, MIN_FLEX = 300_000, MAX_BACKOFF = 18_000_000;
  static final int CANCELLED = 1; // JobParameters.STOP_REASON_CANCELLED_BY_APP

  // The triggering URIs belong to this invocation. Another change may already be waiting for the next.
  record Triggered(List<Obj> uris, int expired) {
    void apply(Obj params) {
      Beans.set(params, "uris", uris);
      Beans.set(params, "expired", expired);
    }

    void write(Parcels data) {
      data.writeInt(expired);
      data.writeStrings(uris.stream().map(uri -> GuestUri.of(uri).text()).toArray(String[]::new));
    }

    static Triggered read(Vm vm, Parcels data) {
      int expired = data.readInt();
      return new Triggered(java.util.Arrays.stream(data.readStrings(vm)).map(GuestUri::parse).toList(), expired);
    }
  }

  interface Remote {
    Dequeued dequeue();
    boolean complete(int delivery);
    void end(boolean success);
  }

  // An empty queue ends the run only when no previously delivered item is still outstanding.
  record Dequeued(Obj item, boolean drained) {
    void write(Vm vm, Parcels p) {
      p.writeInt(drained ? 1 : 0);
      p.writeInt(item == null ? 0 : number(item, "delivery"));
      if (item == null) return;
      p.writeInt(number(item, "deliveries"));
      p.writeBundleObj(vm, (Obj) get(item, "Extras", null));
      p.writeInt(item.data == null ? 0 : 1);
      if (item.data != null) Parcels.write(vm, Intents.TYPE, (Obj) item.data, p, 0);
    }

    /** The delivered Intent owns a duplicate of each descriptor. Retire the reply's copies now. */
    static Dequeued takeReply(Vm vm, Parcels reply) {
      try (reply) { return reply.readReply(() -> read(vm, reply)); }
    }

    private static Dequeued read(Vm vm, Parcels p) {
      boolean drained = p.readInt() != 0;
      int delivery = p.readInt();
      if (delivery == 0) return new Dequeued(null, drained);
      Obj item = Beans.make(vm, ITEM, "delivery", delivery, "deliveries", p.readInt(),
          "Extras", p.readBundleObj(vm, Extras.PERSISTABLE));
      if (p.readInt() != 0) item.data = p.readPlatform(vm, Intents.TYPE);
      return new Dequeued(item, false);
    }
  }

  private record Key(String namespace, int id) {}
  private static final class Job {
    final Key key;
    final Obj info;
    final Remote remote;
    long earliest, latest;
    int failures;
    java.util.function.IntConsumer stopRemote;
    Obj alarm, params, service, runner; // runner: the service itself, or the binder of its JobServiceEngine
    final List<Obj> uris = new ArrayList<>(), work = new ArrayList<>();
    final Map<Integer, Obj> dispatched = new LinkedHashMap<>();
    Job(Key key, Obj info) { this(key, info, null); }
    Job(Key key, Obj info, Remote remote) { this.key = key; this.info = info; this.remote = remote; }
  }

  private final Vm vm;
  private int nextDelivery;
  private final Map<Key, Job> pending = new HashMap<>();

  private Jobs(Vm vm) { this.vm = vm; }

  static Jobs of(Vm vm) { return vm.state(Jobs.class, Jobs::new); }

  // ---- What a job asks for ----

  private static Object get(Obj o, String name, Object otherwise) {
    synchronized (o) { return o.fields == null ? otherwise : o.fields.getOrDefault(name, otherwise); }
  }
  private static int number(Obj o, String name) { return (int) get(o, name, 0); }
  private static long time(Obj o, String name) { return (long) get(o, name, 0L); }
  private static List<Obj> triggeringUris(Obj params) { return (List<Obj>) get(params, "uris", List.of()); }
  private static List<?> triggers(Obj info) { return (List<?>) get(info, "triggers", List.of()); }
  private static long interval(Obj info) { return Math.max(time(info, "interval"), MIN_PERIOD); }
  private static long flex(Obj info) { return Math.min(interval(info), Math.max(Math.max(time(info, "flex"), interval(info) / 20), MIN_FLEX)); }
  private static String service(Obj info) { return ((Component) ((Obj) get(info, "service", null)).data).name(); }

  private static RuntimeException illegal(String why) { return new Vm.Thrown(new IllegalArgumentException(why)); }

  private Object builder(String method, Obj self, Object[] a) {
    String name = method.substring(0, method.indexOf('('));
    switch (method.substring(0, method.indexOf(')') + 1)) {
      case "<init>(ILandroid/content/ComponentName;)" -> {
        Beans.set(self, "id", a[0]);
        Beans.set(self, "service", Objects.requireNonNull(a[1]));
        return null;
      }
      case "addTriggerContentUri(" + TRIGGER + ")" -> {
        List<Object> all = new ArrayList<>(triggers(self));
        all.add(a[0]);
        Beans.set(self, "triggers", all);
      }
      case "setPeriodic(J)" -> { Beans.set(self, "periodic", 1); Beans.set(self, "interval", a[0]); Beans.set(self, "flex", a[0]); }
      case "setPeriodic(JJ)" -> { Beans.set(self, "periodic", 1); Beans.set(self, "interval", a[0]); Beans.set(self, "flex", a[1]); }
      case "setBackoffCriteria(JI)" -> { Beans.set(self, "backoff", a[0]); Beans.set(self, "backoffPolicy", a[1]); }
      case "setClipData(Landroid/content/ClipData;I)" -> { Beans.set(self, "ClipData", a[0]); Beans.set(self, "ClipGrantFlags", a[1]); }
      case "setEstimatedNetworkBytes(JJ)" -> { Beans.set(self, "down", a[0]); Beans.set(self, "up", a[1]); }
      case "addDebugTag(Ljava/lang/String;)", "removeDebugTag(Ljava/lang/String;)", "setTraceTag(Ljava/lang/String;)" -> {} // for the system's own traces
      case "build()" -> { return build(self); }
      default -> {
        if (a.length != 1 || !name.startsWith("set") || !method.endsWith(")" + BUILDER)) return Platform.MISSING;
        Beans.set(self, name.substring(3), a[0]);
        if (name.equals("setRequiredNetwork")) Beans.set(self, "RequiredNetworkType", networkType(a[0]));
        if (name.equals("setRequiredNetworkType")) Beans.set(self, "RequiredNetwork", requiredNetwork((int) a[0]));
      }
    }
    return self;
  }

  /** Translate the older NETWORK_TYPE_* constants into the request both the scheduler and the app see. */
  private Obj requiredNetwork(int type) {
    if (type == 0) return null;
    String builder = "Landroid/net/NetworkRequest$Builder;";
    Obj request = vm.construct(builder);
    vm.call(request, "addCapability", "(I)" + builder, 12); // INTERNET
    vm.call(request, "addCapability", "(I)" + builder, 16); // VALIDATED
    vm.call(request, "removeCapability", "(I)" + builder, 15); // NOT_VPN
    vm.call(request, "removeCapability", "(I)" + builder, 13); // NOT_RESTRICTED
    switch (type) {
      case 2 -> vm.call(request, "addCapability", "(I)" + builder, 11); // NOT_METERED
      case 3 -> vm.call(request, "addCapability", "(I)" + builder, 18); // NOT_ROAMING
      case 4 -> vm.call(request, "addTransportType", "(I)" + builder, 0); // CELLULAR
    }
    return (Obj) vm.call(request, "build", "()Landroid/net/NetworkRequest;");
  }

  private int networkType(Object request) {
    if (request == null) return 0;
    if ((int) vm.call(request, "hasCapability", "(I)Z", 11) != 0) return 2;
    if ((int) vm.call(request, "hasCapability", "(I)Z", 18) != 0) return 3;
    return (int) vm.call(request, "hasTransport", "(I)Z", 0) != 0 ? 4 : 1;
  }

  private Obj build(Obj self) {
    if (number(self, "periodic") != 0) {
      if (time(self, "OverrideDeadline") != 0) throw illegal("Can't call setOverrideDeadline() on a periodic job.");
      if (time(self, "MinimumLatency") != 0) throw illegal("Can't call setMinimumLatency() on a periodic job");
      if (!triggers(self).isEmpty()) throw illegal("Can't call addTriggerContentUri() on a periodic job");
    }
    if (number(self, "Persisted") != 0 && !triggers(self).isEmpty()) throw illegal("Can't call addTriggerContentUri() on a persisted job");
    if (number(self, "RequiresDeviceIdle") != 0 && self.fields.containsKey("backoffPolicy"))
      throw illegal("An idle mode job will not respect any back-off policy, so calling setBackoffCriteria with setRequiresDeviceIdle is an error.");
    return Beans.copy(vm, self, INFO);
  }

  private Object info(String method, Obj self) {
    return switch (method.substring(0, method.indexOf('('))) {
      case "getId" -> number(self, "id");
      case "getService" -> get(self, "service", null);
      case "getExtras" -> bundle(self, "Extras", Extras.PERSISTABLE);
      case "getTransientExtras" -> bundle(self, "TransientExtras", Extras.BUNDLE);
      case "getClipData" -> get(self, "ClipData", null);
      case "getClipGrantFlags" -> number(self, "ClipGrantFlags");
      case "getPriority" -> number(self, "Expedited") != 0 || number(self, "UserInitiated") != 0 ? 500 : (int) get(self, "Priority", 300);
      case "isRequireCharging" -> number(self, "RequiresCharging");
      case "isRequireBatteryNotLow" -> number(self, "RequiresBatteryNotLow");
      case "isRequireDeviceIdle" -> number(self, "RequiresDeviceIdle");
      case "isRequireStorageNotLow" -> number(self, "RequiresStorageNotLow");
      case "getNetworkType" -> number(self, "RequiredNetworkType");
      case "getRequiredNetwork" -> get(self, "RequiredNetwork", null);
      case "getEstimatedNetworkDownloadBytes" -> get(self, "down", -1L);
      case "getEstimatedNetworkUploadBytes" -> get(self, "up", -1L);
      case "getMinimumNetworkChunkBytes" -> get(self, "MinimumNetworkChunkBytes", -1L);
      case "getMinLatencyMillis" -> time(self, "MinimumLatency");
      case "getMaxExecutionDelayMillis" -> time(self, "OverrideDeadline");
      case "getTriggerContentUpdateDelay" -> get(self, "TriggerContentUpdateDelay", -1L);
      case "getTriggerContentMaxDelay" -> get(self, "TriggerContentMaxDelay", -1L);
      case "getTriggerContentUris" -> {
        List<?> all = triggers(self);
        if (all.isEmpty()) yield null;
        Object result = Interpreter.newArray(vm, "[" + TRIGGER, all.size());
        for (int i = 0; i < all.size(); i++) Interpreter.arrayPut(vm, result, i, all.get(i));
        yield result;
      }
      case "isPeriodic" -> number(self, "periodic");
      case "getIntervalMillis" -> number(self, "periodic") == 0 ? 0L : interval(self);
      case "getFlexMillis" -> number(self, "periodic") == 0 ? 0L : flex(self);
      case "isPersisted" -> number(self, "Persisted");
      case "isExpedited" -> number(self, "Expedited");
      case "isUserInitiated" -> number(self, "UserInitiated");
      case "isPrefetch" -> number(self, "Prefetch");
      case "isImportantWhileForeground" -> number(self, "ImportantWhileForeground");
      case "getInitialBackoffMillis" -> Math.max(10_000L, (long) get(self, "backoff", 30_000L));
      case "getBackoffPolicy" -> (int) get(self, "backoffPolicy", 1);
      default -> Platform.MISSING;
    };
  }

  private Object bundle(Obj self, String name, String type) {
    Object known = get(self, name, null);
    if (known == null) Beans.set(self, name, known = vm.construct(type));
    return known;
  }

  // ---- When it runs ----

  private synchronized int schedule(Obj info, String namespace, Obj item) {
    String name = service(info);
    var manifest = vm.framework.manifest;
    if (manifest != null) {
      Obj component = (Obj) get(info, "service", null);
      Info service = manifest.packageName().equals(((Component) component.data).pkg()) ? manifest.component(Kind.SERVICE, name) : null;
      if (service == null || !service.enabled()) throw illegal("No such service " + component);
      if (!"android.permission.BIND_JOB_SERVICE".equals(service.attribute("permission")))
        throw illegal("Scheduled service " + component + " does not require android.permission.BIND_JOB_SERVICE permission");
    }
    Key key = new Key(namespace, number(info, "id"));
    Job old = pending.get(key);
    if (item != null && old != null) { // enqueue() joins a job that is already there
      old.work.add(item);
      return 1;
    }
    // JobScheduler checks the count before scheduling, including a replacement, across namespaces.
    if (pending.size() > 150)
      throw new Vm.Thrown(new IllegalStateException("Apps may not schedule more than 150 distinct jobs"));
    cancel(key);
    Job job = new Job(key, info);
    if (item != null) job.work.add(item);
    long now = vm.framework.now();
    if (number(info, "periodic") != 0) window(job, now);
    else {
      job.earliest = now + time(info, "MinimumLatency");
      job.latest = time(info, "OverrideDeadline") > 0 ? now + time(info, "OverrideDeadline") : Long.MAX_VALUE;
    }
    pending.put(key, job);
    consider(job);
    return 1;
  }

  /** A periodic job runs once in the last FLEX of each interval. */
  private static void window(Job job, long start) {
    job.latest = start + interval(job.info);
    job.earliest = job.latest - flex(job.info);
  }

  private Obj network(Obj info) {
    int type = number(info, "RequiredNetworkType");
    if (type == 0 || !Connectivity.online(vm)) return null;
    Object request = get(info, "RequiredNetwork", null);
    var radios = Connectivity.radios(vm);
    for (String transport : new String[]{"WIFI", "MOBILE"}) {
      boolean wifi = transport.equals("WIFI");
      if (wifi ? !radios.wifi() : !radios.mobile()) continue;
      Obj candidate = (Obj) vm.callField(Connectivity.MANAGER, transport, Connectivity.NETWORK);
      if (request == null) return candidate;
      String capabilities = "Landroid/net/NetworkCapabilities;";
      Object details = vm.call(vm.framework.context.instance(Connectivity.MANAGER), "capabilities", "(" + Connectivity.NETWORK + ")" + capabilities, candidate);
      if ((int) vm.call(request, "canBeSatisfiedBy", "(" + capabilities + ")Z", details) != 0) return candidate;
    }
    return null;
  }

  private boolean networkMet(Obj info) {
    return number(info, "RequiredNetworkType") == 0 || network(info) != null;
  }

  synchronized void networkChanged() {
    for (Job job : pending.values()) {
      if (number(job.info, "RequiredNetworkType") == 0) continue;
      if (job.params == null) consider(job);
      else if (!networkMet(job.info)) {
        Obj params = job.params;
        vm.framework.loopers.postMain(() -> {
          Obj runner, service;
          synchronized (this) {
            if (job.params != params || pending.get(job.key) != job || networkMet(job.info)) return;
            runner = job.runner;
            service = job.service;
            Beans.set(params, "stopReason", 7); // STOP_REASON_CONSTRAINT_CONNECTIVITY
          }
          if (job.stopRemote != null) {
            job.stopRemote.accept(7); // The service reports its retry decision through end().
            return;
          }
          boolean retry = runner != null && (int) vm.call(runner, runner == service ? "onStopJob" : "stop", "(" + PARAMS + ")Z", params) != 0;
          finished(params, retry);
        });
      }
    }
  }

  private boolean met(Obj info) {
    return networkMet(info) && number(info, "RequiresDeviceIdle") == 0;
  }

  private synchronized void consider(Job job) {
    if (pending.get(job.key) != job || job.params != null) return;
    if (job.alarm != null) vm.framework.loopers.remove(job.alarm, job.alarm);
    job.alarm = null;
    long now = vm.framework.now();
    boolean waits = !triggers(job.info).isEmpty() && job.uris.isEmpty();
    long at = waits || !met(job.info) ? job.latest : job.earliest;
    if (at == Long.MAX_VALUE) return; // until content or a constraint changes
    Obj task = Tasks.of(() -> run(job));
    job.alarm = task;
    vm.framework.loopers.post(task, task, Math.max(0, at - now));
  }

  /** Content that a job waits for has changed. */
  synchronized void changed(Obj uri) {
    for (Job job : pending.values()) {
      if (triggers(job.info).stream().noneMatch(t -> ((GuestContent.Registration) ((Obj) t).data).matches((GuestUri) uri.data))) continue;
      job.uris.add(uri);
      job.earliest = Math.max(job.earliest, vm.framework.now() + Math.max(0L, (long) get(job.info, "TriggerContentUpdateDelay", 0L)));
      if (job.params == null) consider(job);
    }
  }

  private void run(Job job) {
    Obj params, service;
    Triggered triggered;
    synchronized (this) {
      if (pending.get(job.key) != job || job.params != null) return;
      job.alarm = null;
      params = job.params = vm.allocate(PARAMS);
      params.data = job;
      triggered = new Triggered(List.copyOf(job.uris),
          number(job.info, "periodic") == 0 && vm.framework.now() >= job.latest && !met(job.info) ? 1 : 0);
      triggered.apply(params);
      job.uris.clear();
    }
    if (vm.processes != null) {
      job.stopRemote = vm.processes.runJob(job.info, job.key.namespace, params, triggered);
      if (job.stopRemote != null) return;
    }
    service = Services.of(vm).hold(service(job.info));
    synchronized (this) { job.service = service; }
    boolean own = vm.assignable(service.type, SERVICE);
    Obj runner = own ? service : (Obj) vm.call(service, "onBind", "(" + Intents.TYPE + ")Landroid/os/IBinder;", vm.construct(Intents.TYPE));
    if (runner == null || !own && !vm.assignable(runner.type, LOCAL)) { finished(params, false); return; } // a phone gives up on such a service too
    synchronized (this) { job.runner = runner; }
    if ((int) vm.call(runner, own ? "onStartJob" : "start", "(" + PARAMS + ")Z", params) == 0) finished(params, false);
  }

  /** Runs a job scheduled in another process on this process's JobService; catches startup exceptions to trigger backoff. */
  Obj runForAnother(Obj jobInfo, String namespace, Triggered triggered, Remote remote) {
    Key key = new Key(namespace, number(jobInfo, "id"));
    Job job = new Job(key, jobInfo, remote);
    Obj params = job.params = vm.allocate(PARAMS);
    params.data = job;
    triggered.apply(params);
    Obj service;
    try {
      service = Services.of(vm).hold(service(jobInfo));
      job.service = service;
      boolean own = vm.assignable(service.type, SERVICE);
      Obj runner = own ? service : (Obj) vm.call(service, "onBind", "(" + Intents.TYPE + ")Landroid/os/IBinder;", vm.construct(Intents.TYPE));
      if (runner == null || !own && !vm.assignable(runner.type, LOCAL)) {
        finished(params, false);
        return params;
      }
      job.runner = runner;
      int keep = (int) vm.call(runner, own ? "onStartJob" : "start", "(" + PARAMS + ")Z", params);
      if (keep == 0) finished(params, false);
    } catch (Throwable t) {
      System.err.println("[apksim] remote job " + key.id + " threw on start: " + t);
      finished(params, true);
    }
    return params;
  }

  /** Runs on the service main looper. Only one of a stop and a racing jobFinished can end the run. */
  void stopForAnother(Obj params, int reason) {
    Job job = (Job) params.data;
    Obj runner, service;
    synchronized (this) {
      if (job.params != params) return;
      service = job.service;
      runner = job.runner;
      job.params = job.service = job.runner = null;
      Beans.set(params, "stopReason", reason);
    }
    boolean retry = true;
    try {
      retry = (int) vm.call(runner, runner == service ? "onStopJob" : "stop", "(" + PARAMS + ")Z", params) != 0;
    } catch (Throwable t) {
      System.err.println("[apksim] remote job " + job.key.id + " threw on stop: " + t);
    } finally {
      job.remote.end(reason == CANCELLED || !retry);
      Services.of(vm).release(service);
    }
  }

  /** The job says it is done, from any thread. */
  void finished(Obj params, boolean again) {
    Job job = (Job) params.data;
    if (job.remote != null) {
      Obj service;
      synchronized (this) {
        if (job.params != params) return;
        service = job.service;
        job.params = job.service = job.runner = null;
      }
      // Publish the completion before jobFinished returns. The app may immediately kill its own process,
      // which flushes outgoing calls but cannot wait for another turn of the main looper.
      job.remote.end(!again);
      if (service != null) vm.framework.loopers.postMain(() -> Services.of(vm).release(service));
      return;
    }
    Obj service;
    synchronized (this) {
      if (job.params != params) return;
      service = job.service;
      job.params = job.service = job.runner = null;
      job.stopRemote = null;
      if (pending.get(job.key) == job) {
        // Only unacknowledged deliveries return to the front, including after the service process dies.
        if (again) {
          job.work.addAll(0, job.dispatched.values());
          // Preserve the interrupted trigger ahead of changes that arrived during this run.
          // Otherwise reconnecting after backoff still waits for a new content change.
          job.uris.addAll(0, triggeringUris(params));
        }
        job.dispatched.clear();
        if (again) retry(job);
        else if (number(job.info, "periodic") != 0) { job.failures = 0; window(job, Math.max(job.latest, vm.framework.now())); consider(job); }
        else if (!job.work.isEmpty()) { job.earliest = 0; consider(job); }
        else pending.remove(job.key);
      }
    }
    if (service != null) Services.of(vm).release(service);
  }

  synchronized String describe() {
    if (pending.isEmpty()) return "";
    String pkg = vm.framework.context.pkg;
    StringBuilder sb = new StringBuilder();
    for (Job j : pending.values()) {
      if (sb.length() > 0) sb.append('\n');
      String svc = service(j.info);
      if (svc.startsWith(pkg + ".")) svc = svc.substring(pkg.length());
      sb.append(j.key.id).append(": ").append(svc);
      if (j.key.namespace != null) sb.append(" [").append(j.key.namespace).append(']');
      if (j.params != null) sb.append(" running");
    }
    return sb.toString();
  }

  String runNow(int id) {
    Job found = null;
    synchronized (this) {
      for (Job j : pending.values()) if (j.key.id == id) { found = j; break; }
    }
    if (found == null) return null;
    Job target = found;
    vm.framework.loopers.postMain(() -> run(target));
    return "ran job " + id;
  }

  synchronized String dumpsys() {
    StringBuilder sb = new StringBuilder();
    for (Job j : pending.values()) {
      sb.append("  JOB #").append(j.key.id).append('\n');
      if (j.key.namespace != null) sb.append("    Namespace: ").append(j.key.namespace).append('\n');
      sb.append("    Service: ").append(vm.framework.context.pkg).append('/').append(service(j.info)).append('\n');
      if (j.params != null) sb.append("    Tracking: RUNNING\n");
    }
    return sb.toString();
  }

  private void retry(Job job) {
    long first = Math.max(10_000L, (long) get(job.info, "backoff", 30_000L));
    int n = ++job.failures;
    long wait = (int) get(job.info, "backoffPolicy", 1) == 0 ? first * n : first << Math.min(n - 1, 20);
    job.earliest = vm.framework.now() + Math.min(wait, MAX_BACKOFF);
    job.latest = Long.MAX_VALUE;
    consider(job);
  }

  private synchronized void cancel(Key key) {
    Job job = pending.remove(key);
    if (job == null) return;
    if (job.alarm != null) vm.framework.loopers.remove(job.alarm, job.alarm);
    Obj params = job.params;
    if (params == null) return;
    vm.framework.loopers.postMain(() -> {
      Obj service, runner;
      synchronized (this) {
        if (job.params != params) return;
        service = job.service;
        runner = job.runner;
        Beans.set(params, "stopReason", CANCELLED);
        job.params = null;
      }
      if (job.stopRemote != null) {
        job.stopRemote.accept(CANCELLED);
        job.stopRemote = null;
        return;
      }
      if (service == null) return;
      if (runner != null) vm.call(runner, runner == service ? "onStopJob" : "stop", "(" + PARAMS + ")Z", params);
      Services.of(vm).release(service);
    });
  }

  private synchronized List<Job> in(Object namespace) {
    return pending.values().stream().filter(j -> Objects.equals(j.key.namespace, namespace)).toList();
  }

  // ---- The platform's classes ----

  static Object call(Vm vm, String owner, String method, Obj self, Object[] a) {
    Jobs all = of(vm);
    return switch (owner) {
      case BUILDER -> all.builder(method, self, a);
      case INFO -> self == null ? switch (method) {
        case "getMinPeriodMillis()J" -> MIN_PERIOD;
        case "getMinFlexMillis()J" -> MIN_FLEX;
        default -> Platform.MISSING;
      } : all.info(method, self);
      case TRIGGER -> all.trigger(method, self, a);
      case PARAMS -> all.params(method, self, a);
      case SERVICE -> all.service(method, self, a);
      case ITEM -> all.item(method, self, a);
      default -> all.scheduler(method, self, a);
    };
  }

  private Object trigger(String method, Obj self, Object[] a) {
    switch (method) {
      case "<init>(Landroid/net/Uri;I)V" -> {
        self.data = new GuestContent.Registration((GuestUri) ((Obj) Objects.requireNonNull(a[0])).data, ((int) a[1] & 1) != 0, (Obj) a[0]);
        return null;
      }
      case "getUri()Landroid/net/Uri;" -> { return ((GuestContent.Registration) self.data).observer(); }
      case "getFlags()I" -> { return ((GuestContent.Registration) self.data).descendants() ? 1 : 0; }
    }
    return Platform.MISSING;
  }

  private Object item(String method, Obj self, Object[] a) {
    switch (method) {
      case "<init>(Landroid/content/Intent;)V" -> { self.data = a[0]; return null; }
      case "getIntent()Landroid/content/Intent;" -> { return self.data; }
      case "getDeliveryCount()I" -> { return number(self, "deliveries"); }
      case "getExtras()" + Extras.PERSISTABLE -> { return bundle(self, "Extras", Extras.PERSISTABLE); }
    }
    return Platform.MISSING;
  }

  private Object scheduler(String method, Obj self, Object[] a) {
    String namespace = self == null ? null : (String) self.data;
    switch (method) {
      case "forNamespace(Ljava/lang/String;)" + SCHEDULER -> {
        if (!(a[0] instanceof String ns) || ns.isBlank()) throw illegal("empty namespace");
        Obj scheduler = vm.allocate(SCHEDULER);
        scheduler.data = ns.trim();
        return scheduler;
      }
      case "getNamespace()Ljava/lang/String;" -> { return namespace; }
      case "schedule(" + INFO + ")I" -> { return schedule((Obj) a[0], namespace, null); }
      case "enqueue(" + INFO + ITEM + ")I" -> { return schedule((Obj) a[0], namespace, (Obj) Objects.requireNonNull(a[1])); }
      case "getPendingJobsInAllNamespaces()Ljava/util/Map;" -> {
        java.util.Map<Object, Object> all = new java.util.HashMap<>();
        for (Job j : List.copyOf(pending.values())) ((List<Object>) all.computeIfAbsent(j.key.namespace, key -> new ArrayList<>())).add(j.info);
        return all;
      }
      case "getAllPendingJobs()Ljava/util/List;" -> { return new ArrayList<>(in(namespace).stream().map(j -> j.info).toList()); }
      case "getPendingJob(I)" + INFO -> {
        synchronized (this) { Job job = pending.get(new Key(namespace, (int) a[0])); return job == null ? null : job.info; }
      }
      case "getPendingJobReason(I)I" -> { // UNDEFINED, INVALID_JOB_ID, EXECUTING, CONSTRAINT_CONNECTIVITY, _DEVICE_IDLE, _CONTENT_TRIGGER, _MINIMUM_LATENCY
        Job job;
        synchronized (this) { job = pending.get(new Key(namespace, (int) a[0])); }
        if (job == null) return -2;
        if (job.params != null) return -1;
        if (!networkMet(job.info)) return 6;
        if (number(job.info, "RequiresDeviceIdle") != 0) return 8;
        if (!triggers(job.info).isEmpty() && job.uris.isEmpty()) return 7;
        return vm.framework.now() < job.earliest ? 9 : 0;
      }
      case "cancel(I)V" -> { cancel(new Key(namespace, (int) a[0])); return null; }
      case "cancelAll()V" -> { for (Job job : in(namespace)) cancel(job.key); return null; }
      case "cancelInAllNamespaces()V" -> {
        synchronized (this) { for (Key key : List.copyOf(pending.keySet())) cancel(key); }
        return null;
      }
      case "canRunUserInitiatedJobs()Z" -> {
        return vm.framework.manifest == null || vm.framework.manifest.requests("android.permission.RUN_USER_INITIATED_JOBS") ? 1 : 0;
      }
    }
    return Platform.MISSING;
  }

  // The scheduling process owns both queues. A callback from a replaced or cancelled run cannot touch either.
  synchronized Dequeued dequeue(Obj params) {
    Job job = (Job) params.data;
    if (job.params != params || pending.get(job.key) != job) return new Dequeued(null, true);
    if (job.work.isEmpty()) return new Dequeued(null, job.dispatched.isEmpty());
    // A caller can enqueue the same object twice. Each delivery needs its own identity and count.
    Obj item = Beans.copy(vm, job.work.remove(0), ITEM);
    Beans.set(item, "deliveries", number(item, "deliveries") + 1);
    Beans.set(item, "delivery", ++nextDelivery);
    job.dispatched.put(nextDelivery, item);
    return new Dequeued(item, false);
  }

  synchronized boolean complete(Obj params, int delivery) {
    Job job = (Job) params.data;
    return job.params == params && pending.get(job.key) == job && job.dispatched.remove(delivery) != null;
  }

  private Object params(String method, Obj self, Object[] a) {
    Job job = (Job) self.data;
    List<Obj> uris = triggeringUris(self);
    switch (method.substring(0, method.indexOf('('))) {
      case "getJobId" -> { return job.key.id; }
      case "getJobNamespace" -> { return job.key.namespace; }
      case "getExtras" -> { return info("getExtras()", job.info); }
      case "getTransientExtras" -> { return info("getTransientExtras()", job.info); }
      case "getClipData" -> { return info("getClipData()", job.info); }
      case "getClipGrantFlags" -> { return info("getClipGrantFlags()", job.info); }
      case "isExpeditedJob" -> { return number(job.info, "Expedited"); }
      case "isUserInitiatedJob" -> { return number(job.info, "UserInitiated"); }
      case "isOverrideDeadlineExpired" -> { return number(self, "expired"); }
      case "getStopReason" -> { return number(self, "stopReason"); }
      case "getNetwork" -> { return network(job.info); }
      case "getTriggeredContentAuthorities" -> {
        return uris.isEmpty() ? null : uris.stream().map(u -> GuestUri.of(u).authority()).distinct().toArray(String[]::new);
      }
      case "getTriggeredContentUris" -> {
        if (uris.isEmpty()) return null;
        Object result = Interpreter.newArray(vm, "[" + Extras.URI_TYPE, uris.size());
        for (int i = 0; i < uris.size(); i++) Interpreter.arrayPut(vm, result, i, uris.get(i));
        return result;
      }
      case "dequeueWork" -> {
        Dequeued next = job.remote == null ? dequeue(self) : job.remote.dequeue();
        if (next.drained) vm.framework.loopers.postMain(() -> finished(self, false));
        return next.item;
      }
      case "completeWork" -> {
        int delivery = number((Obj) Objects.requireNonNull(a[0]), "delivery");
        boolean active = job.remote == null ? complete(self, delivery) : job.remote.complete(delivery);
        if (!active) throw illegal("Given work is not active: " + a[0]);
        return null;
      }
    }
    return Platform.MISSING;
  }

  private Object service(String method, Obj self, Object[] a) {
    switch (method) {
      case "<init>()V", "onNetworkChanged(" + PARAMS + ")V" -> { return null; }
      case "jobFinished(" + PARAMS + "Z)V" -> {
        Obj params = (Obj) Objects.requireNonNull(a[0]);
        boolean again = (int) a[1] != 0;
        if (params.data instanceof Job job && job.remote != null) finished(params, again);
        else vm.framework.loopers.postMain(() -> finished(params, again));
        return null;
      }
    }
    return Platform.MISSING;
  }
}

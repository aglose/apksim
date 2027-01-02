package dev.apksim.art;

import dev.apksim.ArtManifest.Info;
import dev.apksim.ArtManifest.Kind;
import dev.apksim.BinderLink;
import dev.apksim.art.Vm.Obj;
import java.awt.image.BufferedImage;
import java.io.*;
import java.lang.management.ManagementFactory;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.nio.charset.StandardCharsets;
import java.nio.file.Path;
import java.security.*;
import java.security.cert.Certificate;
import java.security.cert.CertificateFactory;
import java.security.spec.PKCS8EncodedKeySpec;
import java.time.Instant;
import java.util.*;
import java.util.concurrent.*;
import java.util.concurrent.atomic.AtomicInteger;
import java.util.concurrent.atomic.AtomicLong;
import java.util.concurrent.locks.LockSupport;
import java.util.function.Consumer;
import javax.crypto.SecretKey;
import javax.crypto.spec.SecretKeySpec;

/**
 * Multi-process coordinator for {@code --engine art --processes declared}.
 * Inactive ({@code vm.processes == null}) by default so single-process launches pay zero overhead.
 */
final class ArtProcesses implements AutoCloseable {
  private static final String DESCRIPTOR = "dev.apksim.IArtProcess";
  private static final String TRANSACT = "transact(I" + Parcels.TYPE + Parcels.TYPE + "I)Z";
  private static final long START_MS = 60_000;
  private static final long RESTART_MS = 1_000;
  private static final int LOOP = 4;
  private static final long LOOP_MS = 60_000;
  private static final int MAX_NOTIFICATION = 8 << 20;

  // Node transaction codes.
  private static final int BIND = 1, UNBIND = 2, START = 3, STOP = 4, PROVIDER = 5, BROADCAST = 6,
      RUNNING = 7, PERMISSIONS = 8, NOTIFICATIONS = 9, DEVICE = 10, OBSERVERS = 11, JOB = 12, WORK = 13,
      CALLBACK = 14, STOP_JOB = 15, SCREEN = 16, PICTURE_ROWS = 17, CLIP_CHANGED = 18, POLICY = 19;
  // Hub-only transaction codes.
  private static final int ATTACH = 20, PROCESS = 21, ROUTE = 22, ACTIVITY = 23, KILL = 24,
      FS_OP = 25, KS_OP = 26, NEXT_NOTIFICATION = 27, SCREEN_EVENT = 28, CLIP = 29, UP = 30;
  // Bound callback codes.
  private static final int CONNECTED = Services.CONNECTED, DISCONNECTED = Services.DISCONNECTED, DIED = Services.DIED;
  // Job callbacks to the scheduling process.
  private static final int ENDED = 50, DEQUEUE = 51, COMPLETE = 52;
  // ProviderStub codes.
  private static final int P_CALL = 60, P_QUERY = 61, P_INSERT = 62, P_BULK_INSERT = 63, P_UPDATE = 64,
      P_DELETE = 65, P_GET_TYPE = 66, P_STREAM_TYPES = 67, P_CANON = 68, P_UNCANON = 69, P_REFRESH = 70,
      P_OPEN_FILE = 71, P_OPEN_ASSET = 72, P_OPEN_TYPED = 73, P_APPLY_BATCH = 74;

  // KeyStore RPC sub-operations.
  static final int KS_ALIASES = 1, KS_GET = 2, KS_PUT = 3, KS_DELETE = 4, KS_CONTAINS = 5, KS_SIZE = 6;

  /** What a child process receives through its private stdin pipe. */
  record Told(String name, int uid, String endpoint, int handle, String clock,
              List<String> permissions, String policy, String timezone, float animScale,
              Map<String, String> settings, String networkProfile, String locale,
              int nightMode, float fontScale) {}

  /** Spawned child process tracked by the hub. */
  private static final class Other {
    final String name;
    final CompletableFuture<Obj> node = new CompletableFuture<>();
    volatile int pid;
    volatile int importance = 300;
    volatile Process jvm;
    final List<NotifChange> acks = new ArrayList<>();
    final Deque<NotifChange> snapshot = new ArrayDeque<>();
    Other(String name) { this.name = name; }
  }

  /** Away component destination. */
  record Away(String className, String process) {}

  private final Vm vm;
  final ArtBinders binders;
  final ProcessFiles files;
  private final Told told; // null in default (hub) process
  private final Path apkPath;
  private final List<String> childBaseFlags;
  private final CompletableFuture<Void> providersReady = new CompletableFuture<>();
  private volatile Obj hubBinder;
  private volatile Obj nodeBinder;
  private volatile Obj jobCallbackBinder;
  private volatile boolean closed;

  // Hub state: child processes and running process info.
  private final Map<String, Other> others = new LinkedHashMap<>();
  // A lost Binder connection removes a process from 'others' before the OS has necessarily reaped it.
  private final Set<Process> children = ConcurrentHashMap.newKeySet();
  private final Object shutdown = new Object();
  private final Thread shutdownHook;
  private final Object tellingLock = new Object();
  private int publishedState = -1;
  private volatile List<ProcessEntry> runningList;
  private volatile Map<Integer, String> knownPids = Map.of();

  private record ProcessEntry(String name, int pid, int importance) {}

  // Per-process ordered async call executors.
  private final Map<String, ExecutorService> callQueues = new HashMap<>();
  private final ScheduledExecutorService timer = Executors.newSingleThreadScheduledExecutor(r -> daemon(r, "apksim-processes"));
  private final ExecutorService asking = Executors.newCachedThreadPool(r -> daemon(r, "apksim-asks-processes"));
  private final Queue<Runnable> asked = new ConcurrentLinkedQueue<>();  // of the hub's main thread: onHub
  private volatile Thread waits;  // the hub's main thread, in awaitChild

  // Service bindings (client side & server side).
  private final List<Bound> bounds = new ArrayList<>();
  // Each new binding uses a fresh number on the process binder. Exporting a binder per bind would retain the
  // ServiceConnection (and often its Activity) forever, even after unbind.
  private final AtomicInteger nextBinding = new AtomicInteger();
  private final Map<Integer, Bound> callbacks = new ConcurrentHashMap<>();
  private record Client(Obj node, int id) {}
  private final Map<Client, ServedBinding> served = new ConcurrentHashMap<>();

  // Remote provider binder cache: authority -> (process, binder).
  private final Map<String, Obj> remoteProviders = new ConcurrentHashMap<>();
  private final Map<String, Obj> exportedProviders = new ConcurrentHashMap<>();

  // Jobs running in remote processes.
  private final Map<Integer, JobRun> jobRuns = new ConcurrentHashMap<>();
  private final Map<Client, ServedJob> servedJobs = new ConcurrentHashMap<>();
  private final AtomicInteger nextJobRun = new AtomicInteger();

  // Notification ordering & state.
  private final Object notifLock = new Object();
  private final AtomicLong localNotifSeq = new AtomicLong();
  private final Map<String, Long> pendingLocalNotif = new HashMap<>(); // "kind|key" -> seq
  private final Map<String, NotifChange> hubNotifs = new LinkedHashMap<>(); // "1|key" -> post
  private final Map<String, String> hubNotifOwners = new HashMap<>(); // key -> owner process
  private final Set<String> hubForegroundKeys = new HashSet<>(); // foreground notification keys
  private final Map<String, NotifChange> hubChannels = new LinkedHashMap<>(); // id -> channel
  private final Map<String, NotifChange> hubGroups = new LinkedHashMap<>(); // id -> group
  private final ThreadLocal<Boolean> applyingRemoteNotif = ThreadLocal.withInitial(() -> Boolean.FALSE);

  // ContentObserver cycle guard.
  private final ThreadLocal<String> toldObserverUri = new ThreadLocal<>();

  // Device state history (hub only).
  private final Object deviceLock = new Object();
  private final Map<String, String[]> deviceState = new LinkedHashMap<>(); // the last change of each kind, under deviceLock

  private ArtProcesses(Vm vm, Told told, Path apkPath, List<String> childBaseFlags) {
    this.vm = vm;
    this.told = told;
    this.apkPath = apkPath;
    this.childBaseFlags = childBaseFlags;
    this.binders = new ArtBinders(vm);
    this.files = new ProcessFiles(vm, this);
    String self = processName();
    this.runningList = List.of(new ProcessEntry(self, Processes.pid(), told != null ? 300 : 100));
    this.knownPids = Map.of(Processes.pid(), self);
    vm.framework.context.preferenceFiles = true;
    if (told != null) {
      shutdownHook = null;
      vm.followClock(told.clock);
      if (told.timezone != null && !told.timezone.isEmpty()) TimeZone.setDefault(TimeZone.getTimeZone(told.timezone));
      vm.framework.animScale = told.animScale;
      if (!told.settings.isEmpty()) DeviceSettings.putAll(vm, told.settings);
      vm.framework.context.permissions.setGranted(told.permissions);
      vm.framework.prompts.follow(told.policy);
    } else {
      shutdownHook = new Thread(this::close, "apksim-processes-end");
      Runtime.getRuntime().addShutdownHook(shutdownHook); // --timeout, a crash, a signal
    }
  }

  /** For the app's default process. Not made for an app whose manifest names no other. */
  static ArtProcesses createHub(Vm vm, Path apkPath, List<String> childBaseFlags) {
    return new ArtProcesses(vm, null, apkPath, childBaseFlags);
  }

  /** The launcher's private pipe closes even if it dies during startup. No endpoint key goes on disk or in argv. */
  static ArtProcesses createChild(Vm vm, Path apkPath) throws IOException {
    // A failed startup can exit before connecting, or race the parent's death callback.
    if (System.getProperty("apksim.art.binderOwner") != null)
      Runtime.getRuntime().addShutdownHook(new Thread(ArtBinders::parentLost, "apksim-binder-end"));
    Properties p = new Properties();
    try (var in = new BufferedInputStream(System.in)) { p.load(in); }
    if (ProcessHandle.current().parent().map(ProcessHandle::pid).orElse(-1L) != Long.parseLong(p.getProperty("parent")))
      throw new IOException("the app's default process has ended");
    String perms = p.getProperty("permissions", "");
    List<String> permList = perms.isEmpty() ? List.of() : Arrays.asList(perms.split(","));
    Map<String, String> settings = new LinkedHashMap<>();
    for (String k : p.stringPropertyNames()) {
      if (k.startsWith("setting.")) settings.put(k.substring(8), p.getProperty(k));
    }
    Told told = new Told(
        p.getProperty("name"),
        Integer.parseInt(p.getProperty("uid", "10000")),
        p.getProperty("endpoint"),
        Integer.parseInt(p.getProperty("handle")),
        p.getProperty("clock", "0"),
        permList,
        p.getProperty("policy", "ask"),
        p.getProperty("timezone", ""),
        Float.parseFloat(p.getProperty("animScale", "1.0")),
        settings,
        p.getProperty("networkProfile", "online"),
        p.getProperty("locale", "en-US"),
        Integer.parseInt(p.getProperty("nightMode", "1")),
        Float.parseFloat(p.getProperty("fontScale", "1.0")));
    vm.framework.windows.captureChild = Boolean.parseBoolean(p.getProperty("capture"));
    ArtProcesses ap = new ArtProcesses(vm, told, apkPath, List.of());
    // Connect to hub immediately so early provider/attachBaseContext calls work and hub death halts us.
    ap.hub();
    return ap;
  }

  boolean isOther() { return told != null; }
  Told told() { return told; }

  String defaultName() {
    var m = vm.framework.manifest;
    return m == null || m.appInfo() == null ? vm.framework.context.pkg : m.appInfo().process();
  }

  String processName() { return told != null ? told.name : defaultName(); }
  int uid() { return told != null ? told.uid : Processes.UID; }

  private String shortName(String name) {
    String pkg = vm.framework.context.pkg;
    return name.startsWith(pkg + ":") ? name.substring(pkg.length()) : name;
  }

  /** Called right after Providers.start() and before Application.onCreate(). */
  void ready() {
    providersReady.complete(null);
    if (told == null) return;
    try {
      attachToHub();
    } catch (Throwable e) {
      System.err.println("[apksim] art process " + told.name + " could not attach to hub: " + e);
      haltChild(1);
    }
  }

  private void attachToHub() {
    Parcels data = request();
    data.writeString(told.name);
    data.writeInt(Processes.pid());
    data.writeBinder(node());
    Parcels reply = call(hub(), ATTACH, data);
    // 1. Running processes snapshot.
    String[] names = reply.readStrings(vm);
    int[] pids = reply.readInts(vm);
    int[] importances = reply.readInts(vm);
    if (names != null && pids != null && importances != null) {
      updateRunningList(names, pids, importances);
    }
    // 2. Pull each change separately. Together even three eligible posts can exceed a Binder frame.
    // The main looper applies later changes only once this initial snapshot is in place.
    int n = reply.readInt();
    for (int i = 0; i < n; i++) {
      NotifChange c;
      try (Parcels next = request()) {
        next.writeString(told.name);
        try (Parcels post = call(hub(), NEXT_NOTIFICATION, next)) {
          c = post.readReply(() -> NotifChange.read(vm, post));
        }
      } catch (Vm.Thrown failure) {
        // The hub removed this entry before serializing it. A closed attachment or failed
        // decode invalidates only that entry. Losing the hub itself still aborts startup.
        if (vm.isInstance(failure.value, "Landroid/os/DeadObjectException;")) throw failure;
        System.err.println("[apksim] skipping an undeliverable notification during attach: " + failure);
        continue;
      }
      synchronized (notifLock) { applyNotifLocal(c, defaultName()); }
    }
    // 3. What was done to the device since the launch.
    int devCount = reply.readInt();
    List<String[]> replay = new ArrayList<>();
    for (int i = 0; i < devCount; i++) {
      String[] parts = reply.readStrings(vm);
      if (parts != null) replay.add(parts);
    }
    for (String[] cmd : replay) applyDeviceCommand(cmd);
  }

  private static void haltChild(int status) {
    try { ArtBinders.parentLost(); }
    finally { Runtime.getRuntime().halt(status); }
  }

  private synchronized Obj hub() {
    if (hubBinder != null) return hubBinder;
    try {
      Obj b = binders.get(told.endpoint, told.handle);
      if (b.data instanceof ArtBinders.Proxy proxy) {
        proxy.linkHostDeath(() -> haltChild(0));
      }
      return hubBinder = b;
    } catch (IOException e) {
      throw Platform.error(vm, "Landroid/os/DeadObjectException;", e.toString());
    }
  }

  private synchronized Obj node() {
    if (nodeBinder != null) return nodeBinder;
    return nodeBinder = binder(this::onNodeTransact);
  }

  private interface Served { void call(int code, Parcels data, Parcels reply); }

  /** A binder of this process that ENGINE answers for. Only a process of the app may call it. */
  private Obj binder(Served engine) {
    Obj b = vm.allocate(Binders.BINDER);
    b.data = new Dynamic.Target() {
      @Override public boolean matches(String key) { return key.equals(TRANSACT); }
      @Override public Object call(Vm vm, String key, Object[] words) {
        Parcels data = Parcels.of(words[2]), reply = words[3] == null ? new Parcels() : Parcels.of(words[3]);
        data.setPosition(0);
        enforceOwn(data);
        engine.call((int) words[1], data, reply);
        reply.setPosition(0);
        return 1;
      }
    };
    return b;
  }

  private static Thread daemon(Runnable r, String name) {
    Thread t = new Thread(r, name);
    t.setDaemon(true);
    return t;
  }

  private ExecutorService queue(String process) {
    synchronized (callQueues) {
      if (closed) throw new RejectedExecutionException("process coordinator closed");
      return callQueues.computeIfAbsent(process, n -> Executors.newSingleThreadExecutor(r -> daemon(r, "apksim-to-" + n)));
    }
  }

  private void later(String process, Runnable task) {
    if (closed) return;
    try {
      queue(process).execute(() -> {
        try { task.run(); }
        catch (Throwable t) {
          if (!closed) System.err.println("[apksim] art call to process " + process + " failed: " + t);
        }
      });
    } catch (RejectedExecutionException ignored) {}
  }

  void sendPending() {
    if (told == null) return;
    // A self-kill may interrupt finish() before the main queue can destroy the activity.
    if (vm.threads.isMain()) for (Screen s : vm.framework.stack)
      if (s.finishing && s.processId != 0) event(s, true);
    List<ExecutorService> all;
    synchronized (callQueues) { all = new ArrayList<>(callQueues.values()); }
    long deadline = System.nanoTime() + TimeUnit.SECONDS.toNanos(2);
    for (ExecutorService e : all) {
      try { e.submit(() -> {}).get(Math.max(1, deadline - System.nanoTime()), TimeUnit.NANOSECONDS); }
      catch (Exception ignored) {}
    }
  }

  /** The shutdown hook, watchdog and main thread can all get here at once. Wait for the first to finish. */
  @Override public void close() {
    synchronized (shutdown) {
      if (closed) return;
      closed = true;
      timer.shutdownNow();
      asking.shutdownNow();
      synchronized (callQueues) {
        // Keep the stopped queues for finishGuest, even if the watchdog closed us first.
        for (ExecutorService e : callQueues.values()) {
          for (Runnable pending : e.shutdownNow()) if (pending instanceof Future<?> f) f.cancel(false);
        }
      }
      List<Process> ending;
      synchronized (others) { ending = List.copyOf(children); } // paired with the closed check in spawn
      for (Process p : ending) p.destroyForcibly();
      binders.close(); // loss of the parent connection also halts the child
      boolean interrupted = false;
      for (Process p : ending) {
        for (int attempt = 0; p.isAlive() && attempt < 2; attempt++) {
          p.destroyForcibly();
          long until = System.nanoTime() + TimeUnit.SECONDS.toNanos(2);
          while (p.isAlive() && System.nanoTime() < until) {
            try { p.waitFor(Math.max(1, until - System.nanoTime()), TimeUnit.NANOSECONDS); }
            catch (InterruptedException e) { interrupted = true; }
          }
        }
        if (p.isAlive()) System.err.println("[apksim] child process " + p.pid() + " did not exit");
      }
      // A test worker can run hundreds of independent guests in one JVM. A registered
      // shutdown hook holds the entire guest alive after its last test.
      if (shutdownHook != null) {
        try { Runtime.getRuntime().removeShutdownHook(shutdownHook); }
        catch (IllegalStateException ignored) {} // JVM shutdown already in progress
      }
      if (interrupted) Thread.currentThread().interrupt();
    }
  }

  /** Never replace the saved slot while another JVM can still be writing its databases. */
  void beforeSave() throws IOException { stopAndCheck("save ART slot"); }

  /** Do not reuse a worker while a previous guest's child or callback can still run. */
  void finishGuest() throws IOException {
    // The last movie frame still needs the children's display lists.
    vm.framework.windows.flushMovie();
    binders.interruptCallbacks();
    stopAndCheck("finish ART test");
    long deadline = System.nanoTime() + TimeUnit.SECONDS.toNanos(2);
    try {
      if (!binders.awaitCallbacks(deadline)) throw new IOException("ART test Binder callbacks did not stop");
      List<ExecutorService> queues = new ArrayList<>(callQueues.values()); // frozen by close()
      queues.add(timer);
      queues.add(asking);
      for (ExecutorService queue : queues) {
        if (!queue.awaitTermination(deadline - System.nanoTime(), TimeUnit.NANOSECONDS))
          throw new IOException("ART test process callbacks did not stop");
      }
    } catch (InterruptedException e) {
      Thread.currentThread().interrupt();
      throw new IOException("interrupted while waiting for ART test callbacks", e);
    }
  }

  private void stopAndCheck(String operation) throws IOException {
    close();
    for (Process p : children) if (p.isAlive())
      throw new IOException("cannot " + operation + " while child process " + p.pid() + " is running");
  }

  // ---------------------------------------------------------------- Parcel helpers

  private static Parcels request() {
    Parcels p = new Parcels();
    p.writeInt(0); p.writeInt(-1); p.writeInt(0x53595354);
    p.writeString(DESCRIPTOR);
    return p;
  }

  private void enforceOwn(Parcels data) {
    data.readInt(); data.readInt(); data.readInt();
    if (!DESCRIPTOR.equals(data.readString())) throw new Vm.Thrown(new SecurityException("bad interface"));
    int callerUid = (int) Binders.call(vm, Binders.BINDER, "getCallingUid()I", null, new Object[0]);
    if (callerUid != uid()) throw new Vm.Thrown(new SecurityException("uid " + callerUid + " is not one of the app's processes"));
  }

  private Parcels call(Obj target, int code, Parcels data) {
    Parcels reply = new Parcels();
    try {
      if (target.data instanceof ArtBinders.Proxy proxy) {
        proxy.transact(code, data, reply, 0);
      } else {
        vm.call(target, "transact", "(I" + Parcels.TYPE + Parcels.TYPE + "I)Z",
            code, Parcels.peer(vm, data), Parcels.peer(vm, reply), 0);
      }
      reply.setPosition(0);
      reply.readExceptionCheck(vm);
      return reply;
    } catch (RuntimeException | Error failure) {
      reply.close();
      throw failure;
    }
  }

  // ---------------------------------------------------------------- spawning child processes

  // A cold JVM or an activity callback can take longer than the hub's turn budget. Only suspend
  // the hub's main thread timer for the bounded wait. The child's own watchdog stays armed.
  private <T> T awaitChild(CompletableFuture<T> answer, long timeoutMs)
      throws InterruptedException, ExecutionException, TimeoutException {
    if (told != null || !vm.threads.isMain() || answer.isDone()) return answer.get(timeoutMs, TimeUnit.MILLISECONDS);
    ArtWatchdog timer = vm.watchdog;
    Thread main = Thread.currentThread(), before = waits;  // what is served here may wait for a process too
    long end = System.nanoTime() + TimeUnit.MILLISECONDS.toNanos(timeoutMs);
    if (timer != null) timer.hold();
    try {
      answer.whenComplete((value, failure) -> LockSupport.unpark(main));
      while (true) {
        waits = main;  // before it looks: who asks after that wakes it
        serveAsked();
        long left = end - System.nanoTime();
        if (answer.isDone() || left <= 0) return answer.get(0, TimeUnit.MILLISECONDS);
        if (Thread.interrupted()) throw new InterruptedException();
        LockSupport.parkNanos(this, left);
      }
    } finally {
      waits = before;
      if (timer != null) timer.release();
    }
  }

  /**
   * What the other processes ask of the hub's main thread, in their order. It does them also while it waits for one of
   * them (a tap, a callback), as that one may wait for its answer in turn: they then come where an activity of this
   * process would have asked, in its callback.
   */
  private void onHub(Runnable task) {
    asked.add(task);
    LockSupport.unpark(waits);
    vm.framework.loopers.postMain(() -> { if (asked.remove(task)) task.run(); });
  }

  /** While the main thread waits. What fails is not of what it waits for, and fails on a turn of its own. */
  private void serveAsked() {
    for (Runnable task; (task = asked.poll()) != null; ) {
      try { task.run(); }
      catch (RuntimeException | Error e) { vm.framework.loopers.postMain(() -> { throw e; }); }
    }
  }

  private static <T> CompletableFuture<T> submit(Executor to, Callable<T> task) {
    CompletableFuture<T> answer = new CompletableFuture<>();
    to.execute(new FutureTask<>(task) {  // which close() cancels when it never ran
      @Override protected void done() {
        try { answer.complete(get()); }
        catch (ExecutionException e) { answer.completeExceptionally(e.getCause()); }
        catch (CancellationException | InterruptedException e) { answer.cancel(false); }
      }
    });
    return answer;
  }

  /** Whether an activity has its parent, as the process that knows says it: false when it does not in this time. */
  private static boolean said(CompletableFuture<Boolean> found, int seconds) {
    try { return found.get(seconds, TimeUnit.SECONDS); }
    catch (InterruptedException e) { Thread.currentThread().interrupt(); }
    catch (ExecutionException | TimeoutException e) { System.err.println("[apksim] navigateUpTo in another process: " + e); }
    return false;
  }

  private Obj started(String name, boolean start) {
    if (closed) return null;
    Other o, dead;
    boolean mine = false;
    synchronized (others) { dead = others.get(name); }
    // One that has just ended, which nobody has said yet: the next is started, as Android does.
    if (dead != null && dead.node.isDone() && !dead.node.isCompletedExceptionally()
        && dead.node.join().data instanceof ArtBinders.Proxy proxy && !proxy.isAlive()) gone(dead);
    synchronized (others) {
      o = others.get(name);
      if (o == null) {
        if (!start) return null;
        others.put(name, o = new Other(name));
        mine = true;
      }
    }
    Other other = o;
    if (mine) {
      try {
        spawn(other);
      } catch (Throwable e) {
        other.node.completeExceptionally(e);
      }
    } else if (!start && !other.node.isDone()) {
      return null;
    }
    try {
      return awaitChild(other.node, START_MS);
    } catch (InterruptedException e) {
      Thread.currentThread().interrupt();
      return null;
    } catch (Exception e) {
      if (mine && !closed) System.err.println("[apksim] process " + name + " did not start: " + (e.getCause() != null ? e.getCause() : e));
      gone(other);
      return null;
    }
  }

  // The listener belongs to the hub. Children inherit the setting without opening an adb transport.
  static Map<String, String> childSettings(Vm vm) {
    Map<String, String> settings = DeviceSettings.snapshot(vm);
    if (AdbListeners.enabled(vm)) settings.putIfAbsent("global.adb_enabled", "1");
    return settings;
  }

  // java -jar applies the manifest's Add-Exports without listing them in the VM arguments.
  // A child runs with -cp, so give the raw adapters the same exports explicitly.
  static void addChildExports(List<String> cmd) {
    for (String pkg : List.of("jdk.internal.misc", "jdk.internal.access", "sun.security.pkcs", "sun.security.x509", "sun.nio.ch")) {
      String option = "--add-exports=java.base/" + pkg + "=ALL-UNNAMED";
      if (!cmd.contains(option)) cmd.add(option);
    }
  }

  private void spawn(Other o) throws IOException {
    long t0 = System.nanoTime();
    Properties p = new Properties();
    p.setProperty("name", o.name);
    p.setProperty("uid", String.valueOf(uid()));
    p.setProperty("endpoint", binders.endpoint());
    p.setProperty("handle", String.valueOf(binders.export(node())));
    p.setProperty("clock", vm.clockState());
    p.setProperty("capture", Boolean.toString(vm.movies != null));
    p.setProperty("permissions", String.join(",", vm.framework.context.permissions.granted()));
    p.setProperty("policy", vm.framework.prompts.childPolicy());
    p.setProperty("timezone", TimeZone.getDefault().getID());
    p.setProperty("animScale", Float.toString(vm.framework.animScale));
    p.setProperty("locale", Configs.of(vm).locale().toLanguageTag());
    p.setProperty("nightMode", Integer.toString(vm.framework.context.nightMode));
    p.setProperty("fontScale", Float.toString(vm.framework.fontScale));
    p.setProperty("networkProfile", currentNetworkProfile());
    for (var e : childSettings(vm).entrySet()) {
      p.setProperty("setting." + e.getKey(), e.getValue());
    }
    p.setProperty("parent", Long.toString(ProcessHandle.current().pid()));
    List<String> cmd = new ArrayList<>();
    String javaBin = ProcessHandle.current().info().command().orElseGet(() -> {
      boolean win = System.getProperty("os.name", "").toLowerCase(Locale.ROOT).contains("win");
      return Path.of(System.getProperty("java.home"), "bin", win ? "java.exe" : "java").toString();
    });
    cmd.add(javaBin);
    for (String arg : ManagementFactory.getRuntimeMXBean().getInputArguments()) {
      if (arg.startsWith("-agentlib:") || arg.startsWith("-Xrunjdwp") || arg.startsWith("-Dapksim.art.exitStats")
          || arg.startsWith("-Dapksim.process")) continue;
      cmd.add(arg);
    }
    addChildExports(cmd);
    String cp = System.getProperty("java.class.path");
    cmd.add("-cp");
    cmd.add(cp);
    cmd.add("dev.apksim.art.Main");
    cmd.add("--engine");
    cmd.add("art");
    cmd.add("--headless");
    cmd.add("--no-activity");
    cmd.add("--device");
    cmd.add(vm.framework.profile.name());
    cmd.add("--locale");
    cmd.add(Configs.of(vm).locale().toLanguageTag());
    cmd.add("--appearance");
    cmd.add(vm.framework.context.nightMode == 2 ? "dark" : "light");
    cmd.add("--font-scale");
    cmd.add(Float.toString(vm.framework.fontScale));
    cmd.add("--process");
    cmd.add("-");
    cmd.addAll(childBaseFlags);
    cmd.add(apkPath.toAbsolutePath().toString());
    ProcessBuilder pb = new ProcessBuilder(cmd).redirectErrorStream(true);
    Process jvm;
    synchronized (others) {
      if (closed || others.get(o.name) != o) throw new IOException("process launch cancelled");
      jvm = o.jvm = pb.start();
      children.add(jvm);
    }
    String mark = "[" + shortName(o.name) + "] ";
    Thread reader = daemon(() -> {
      try (BufferedReader r = new BufferedReader(new InputStreamReader(jvm.getInputStream(), StandardCharsets.UTF_8))) {
        for (String line; (line = r.readLine()) != null; ) System.err.println(mark + line);
      } catch (IOException ignored) {}
    }, "apksim-process-output");
    reader.start();
    jvm.onExit().thenRun(() -> {
      children.remove(jvm);
      o.node.completeExceptionally(new IOException("process " + o.name + " exited with " + jvm.exitValue()));
      gone(o);
    });
    o.node.thenRun(() -> System.err.println("[apksim] process " + o.name + " started, pid " + o.pid + ", "
        + (System.nanoTime() - t0) / 1_000_000 + " ms"));
    try (var out = new BufferedOutputStream(jvm.getOutputStream())) { p.store(out, null); }
  }

  private String currentNetworkProfile() {
    if (!vm.networkAllowed) return "offline";
    if (!Connectivity.online(vm)) return "offline";
    return Connectivity.profile(vm).spec();
  }

  private void gone(Other o) {
    synchronized (others) {
      if (!others.remove(o.name, o)) return;
    }
    if (o.jvm != null) o.jvm.destroyForcibly();
    if (o.jvm != null) files.gone((int) o.jvm.pid()); // it can open files before it attaches
    if (o.pid == 0 || closed) return;
    // onExit can run on the common pool. Keep file cleanup above unconditional, but
    // don't deliver any more guest notifications once the worker is retiring this guest.
    binders.callback(() -> notifyGone(o));
  }

  private void notifyGone(Other o) {
    System.err.println("[apksim] process " + o.name + " ended, pid " + o.pid);
    vm.framework.loopers.postMain(() -> {
      for (Screen s : vm.framework.stack) if (s.remote != null && s.remote == o.node.getNow(null)) {
        s.remoteEnded = true;
        s.finish();
      }
    });
    // Clean up foreground notifications owned by this process.
    List<NotifChange> removed = new ArrayList<>();
    synchronized (notifLock) {
      for (Iterator<String> it = hubForegroundKeys.iterator(); it.hasNext(); ) {
        String key = it.next();
        if (o.name.equals(hubNotifOwners.get(key))) {
          it.remove();
          hubNotifs.remove(key);
          hubNotifOwners.remove(key);
          removed.add(new NotifChange(2, key, 0, null, null, null));
        }
      }
      for (NotifChange c : removed) {
        applyNotifLocal(c, o.name);
        passOnNotif(c, o.name);
      }
    }
    tellRunning();
  }

  private Map<String, Obj> runningOthers(String except) {
    Map<String, Obj> map = new LinkedHashMap<>();
    synchronized (others) {
      for (Other o : others.values()) {
        if (!o.name.equals(except) && o.node.isDone() && !o.node.isCompletedExceptionally()) {
          map.put(o.name, o.node.join());
        }
      }
    }
    return map;
  }

  private Obj nodeOf(String name, boolean start) {
    if (name.equals(processName())) return node();
    if (told == null) return started(name, start);
    if (name.equals(defaultName())) return hub();
    Parcels data = request();
    data.writeString(name);
    data.writeInt(start ? 1 : 0);
    Parcels reply = call(hub(), PROCESS, data);
    return reply.readBinder(vm);
  }

  // ---------------------------------------------------------------- running processes & importance

  // Only the hub main thread walks the activity stack. Binder threads read the published values.
  private Map<String, Integer> activityStates = Map.of();

  void processStateChanged() {
    if (told != null || closed) return;
    synchronized (tellingLock) {
      int state = Processes.localImportance(vm);
      Map<String, Integer> states = new HashMap<>();
      for (Screen s : vm.framework.stack) if (s.remote != null)
        states.merge(s.info.process(), s.started ? 100 : 400, Math::min);
      if (state == publishedState && activityStates.equals(states)) return;
      activityStates = states;
      synchronized (others) {
        for (Other o : others.values()) o.importance = states.getOrDefault(o.name, 300);
      }
      publishedState = state;
      if (runningOthers(null).isEmpty()) {
        updateRunningList(new String[]{defaultName()}, new int[]{Processes.pid()}, new int[]{state});
        return;
      }
      tellRunningLocked(state);
    }
  }

  private void tellRunning() {
    synchronized (tellingLock) {
      int state = Processes.localImportance(vm);
      publishedState = state;
      tellRunningLocked(state);
    }
  }

  private void tellRunningLocked(int defaultImportance) {
    List<String> names = new ArrayList<>();
    List<Integer> pids = new ArrayList<>();
    List<Integer> imps = new ArrayList<>();
    names.add(defaultName());
    pids.add(Processes.pid());
    imps.add(defaultImportance);
    synchronized (others) {
      for (Other o : others.values()) {
        if (o.pid == 0) continue;
        names.add(o.name);
        pids.add(o.pid);
        imps.add(o.importance);
      }
    }
    String[] nameArr = names.toArray(String[]::new);
    int[] pidArr = pids.stream().mapToInt(Integer::intValue).toArray();
    int[] impArr = imps.stream().mapToInt(Integer::intValue).toArray();
    updateRunningList(nameArr, pidArr, impArr);
    for (var e : runningOthers(null).entrySet()) {
      later(e.getKey(), () -> {
        Parcels data = request();
        data.writeStrings(nameArr);
        data.writeInts(pidArr);
        data.writeInts(impArr);
        call(e.getValue(), RUNNING, data);
      });
    }
  }

  private void updateRunningList(String[] names, int[] pids, int[] imps) {
    List<ProcessEntry> list = new ArrayList<>(names.length);
    Map<Integer, String> map = new HashMap<>();
    Set<String> present = new HashSet<>();
    for (int i = 0; i < names.length; i++) {
      list.add(new ProcessEntry(names[i], pids[i], imps[i]));
      map.put(pids[i], names[i]);
      present.add(names[i]);
    }
    runningList = list;
    knownPids = map;
    List<Bound> waiting;
    synchronized (bounds) { waiting = new ArrayList<>(bounds); }
    for (Bound b : waiting) if (present.contains(b.to.process)) b.bindIfWaiting();
  }

  Map<Integer, String> pids() { return knownPids; }

  ArrayList<Object> runningProcesses() {
    String pkg = vm.framework.context.pkg;
    ArrayList<Object> out = new ArrayList<>();
    for (ProcessEntry e : runningList) {
      out.add(Beans.make(vm, "Landroid/app/ActivityManager$RunningAppProcessInfo;",
          "pid", e.pid, "uid", uid(), "processName", e.name,
          "pkgList", new String[]{pkg}, "importance", e.importance));
    }
    return out;
  }

  void kill(int pid) {
    if (!knownPids.containsKey(pid) || pid == Processes.pid()) return;
    if (told != null) {
      try {
        Parcels data = request();
        data.writeInt(pid);
        call(hub(), KILL, data);
      } catch (Throwable ignored) {}
      return;
    }
    killLocal(pid);
  }

  private void killLocal(int pid) {
    if (pid == Processes.pid()) {
      Runtime.getRuntime().halt(137);
      return;
    }
    Other target;
    synchronized (others) {
      target = others.values().stream().filter(o -> o.pid == pid).findFirst().orElse(null);
    }
    // Retire the Binder before the caller can start another activity in this process.
    if (target != null) gone(target);
  }

  // ---------------------------------------------------------------- permissions

  void permissionsChanged() {
    if (closed) return;
    String[] granted = vm.framework.context.permissions.granted().toArray(String[]::new);
    if (told != null) {
      try (Parcels data = request()) {
        data.writeStrings(granted);
        call(hub(), PERMISSIONS, data).close();
      }
      return;
    }
    for (var e : runningOthers(null).entrySet()) {
      later(e.getKey(), () -> {
        try (Parcels data = request()) {
          data.writeStrings(granted);
          call(e.getValue(), PERMISSIONS, data).close();
        }
      });
    }
  }

  /** The default process keeps the policy, whichever one's activity is in front, and the others follow. */
  void policyChanged() {
    if (closed || told != null) return;
    String policy = vm.framework.prompts.childPolicy();
    for (var e : runningOthers(null).entrySet()) {
      later(e.getKey(), () -> {
        try (Parcels data = request()) {
          data.writeString(policy);
          call(e.getValue(), POLICY, data).close();
        }
      });
    }
  }

  // ---------------------------------------------------------------- services

  Away awayService(Obj intent) {
    Intents i = Intents.of(intent);
    if (i.component == null && i.packageName == null) return null;
    var found = Packages.resolve(vm, intent, Kind.SERVICE, 0);
    if (found.isEmpty()) return null;
    Info info = found.get(0).info();
    String target = info.process();
    if (target.equals(processName())) return null;
    return new Away(info.name(), target);
  }

  Obj startService(Obj intent, boolean foreground) {
    Away a = awayService(intent);
    if (a == null) return null;
    Obj copy = Intents.copy(intent);
    Intents.of(copy).component = new Component(vm.framework.context.pkg, a.className);
    later(a.process, () -> {
      Obj n = nodeOf(a.process, true);
      if (n == null) return;
      try (Parcels data = request()) {
        Parcels.write(vm, Intents.TYPE, copy, data, 0);
        data.writeInt(foreground ? 1 : 0);
        call(n, START, data).close();
      }
    });
    return Component.peer(new Component(vm.framework.context.pkg, a.className));
  }

  Boolean stopService(Obj intent) {
    Away a = awayService(intent);
    if (a == null) return null;
    try {
      CompletableFuture<Boolean> f = submit(queue(a.process), () -> {
        Obj n = nodeOf(a.process, false);
        if (n == null) return false;
        try (Parcels data = request()) {
          // Stop has no Intent recipient to own a descriptor carried by the caller's extras.
          data.writeString(a.className);
          try (Parcels reply = call(n, STOP, data)) { return reply.readInt() != 0; }
        }
      });
      return awaitChild(f, START_MS);
    } catch (InterruptedException e) {
      Thread.currentThread().interrupt();
      return false;
    } catch (Exception e) {
      return false;
    }
  }

  boolean bindService(Obj intent, Object connection, long flags, Object executor) {
    Away a = awayService(intent);
    if (a == null) return false;
    Obj copy = Intents.copy(intent);
    Intents.of(copy).component = new Component(vm.framework.context.pkg, a.className);
    Bound b = new Bound(connection, executor, copy, (int) flags, a);
    synchronized (bounds) {
      for (Bound other : bounds) if (other.connection == connection) b.active = other.active;
      bounds.add(b);
    }
    b.bind();
    return true;
  }

  boolean unbindService(Object connection) {
    List<Bound> gone = new ArrayList<>();
    synchronized (bounds) {
      bounds.removeIf(b -> {
        if (b.connection == connection) { gone.add(b); return true; }
        return false;
      });
    }
    for (Bound b : gone) b.unbind();
    return !gone.isEmpty();
  }

  private final class Bound {
    final Object connection, executor;
    final Obj intent;
    final int flags;
    final Away to;
    private int registration;
    private Runnable onDeath;
    Map<String, Obj> active = new HashMap<>();
    private Obj service;
    private Obj node;
    private boolean forgotten, dead;
    private final List<Long> ended = new ArrayList<>();

    Bound(Object connection, Object executor, Obj intent, int flags, Away to) {
      this.connection = connection;
      this.executor = executor;
      this.intent = intent;
      this.flags = flags;
      this.to = to;
    }

    void bind() {
      later(to.process, () -> {
        synchronized (this) {
          if (forgotten || dead || node != null) return;
        }
        Obj n = nodeOf(to.process, (flags & 1) != 0); // BIND_AUTO_CREATE = 1
        if (n == null) return;
        int id = nextBinding.incrementAndGet();
        Runnable watch = () -> died(n);
        synchronized (this) {
          if (forgotten || dead) return;
          node = n;
          registration = id;
          callbacks.put(id, this);
          onDeath = watch;
          if (n.data instanceof ArtBinders.Proxy proxy) proxy.linkHostDeath(watch);
        }
        try {
          try (Parcels data = request()) {
            Parcels.write(vm, Intents.TYPE, intent, data, 0);
            data.writeInt(flags);
            data.writeBinder(node());
            data.writeInt(id);
            call(n, BIND, data).close();
          }
        } catch (Throwable e) {
          died(n);
        }
      });
    }

    synchronized void bindIfWaiting() {
      if (!forgotten && !dead && node == null) bind();
    }

    private void onCallback(int id, int code, Parcels data) {
      Obj b = code == CONNECTED ? data.readBinder(vm) : null;
      Obj name = Component.peer(new Component(vm.framework.context.pkg, to.className));
      String one = "(" + Component.TYPE + ")V";
      synchronized (this) {
        if (forgotten || node == null || registration != id) return;
        if (b != null) {
          service = b;
          tell(() -> {
            Obj old;
            synchronized (active) { old = active.put(to.className, b); }
            if (old == b) return;
            if (old != null) vm.call(connection, "onServiceDisconnected", one, name);
            vm.call(connection, "onServiceConnected", "(" + Component.TYPE + Binders.IBINDER + ")V", name, b);
          }, b);
        } else if (code == Services.NULL) {
          tell(() -> {
            if (vm.hasMethod(connection, "onNullBinding", one)) vm.call(connection, "onNullBinding", one, name);
          }, null);
        } else {
          disconnected();
          if (code == DIED) {
            dead = true;
            tell(() -> {
              if (vm.hasMethod(connection, "onBindingDied", one)) vm.call(connection, "onBindingDied", one, name);
            }, null);
          }
        }
      }
    }

    private synchronized void disconnected() {
      Obj lost = service;
      if (lost == null) return;
      service = null;
      Obj name = Component.peer(new Component(vm.framework.context.pkg, to.className));
      tell(() -> {
        synchronized (active) {
          if (active.get(to.className) != lost) return;
          active.remove(to.className);
        }
        vm.call(connection, "onServiceDisconnected", "(" + Component.TYPE + ")V", name);
      }, null);
    }

    private synchronized void died(Obj which) {
      if (which != node || forgotten) return;
      callbacks.remove(registration);
      if (node.data instanceof ArtBinders.Proxy proxy) proxy.unlinkHostDeath(onDeath);
      node = null;
      disconnected();
      if (dead || (flags & 1) == 0 || closed) return;
      long now = System.nanoTime();
      ended.removeIf(t -> now - t > LOOP_MS * 1_000_000L);
      ended.add(now);
      if (ended.size() >= LOOP) {
        System.err.println("[apksim] process " + to.process + " ended " + LOOP + " times in " + LOOP_MS / 1000
            + " s: " + to.className + " is not bound again");
        return;
      }
      try { timer.schedule(this::bind, RESTART_MS, TimeUnit.MILLISECONDS); }
      catch (RejectedExecutionException ignored) {}
    }

    private void tell(Runnable r, Obj b) {
      Runnable once = () -> {
        synchronized (this) {
          if (forgotten || (b != null && b != service)) return;
        }
        r.run();
      };
      Tasks.execute(vm, executor, once);
    }

    synchronized void unbind() {
      forgotten = true;
      Obj n = node;
      if (n == null) return;
      int id = registration;
      callbacks.remove(id);
      if (n.data instanceof ArtBinders.Proxy proxy) proxy.unlinkHostDeath(onDeath);
      later(to.process, () -> {
        if (n.data instanceof ArtBinders.Proxy p && !p.isAlive()) return;
        Parcels data = request();
        data.writeBinder(node());
        data.writeInt(id);
        call(n, UNBIND, data);
      });
    }
  }

  private final class ServedBinding implements Services.Listener, Runnable {
    final Client client;
    ServedBinding(Client client) { this.client = client; }

    @Override public void heard(int event, Object binder) {
      later("clients", () -> {
        if (served.get(client) != this) return;
        Parcels data = request();
        data.writeInt(client.id);
        data.writeInt(event);
        if (event == CONNECTED) data.writeBinder((Obj) binder);
        call(client.node, CALLBACK, data);
      });
    }

    @Override public void run() {
      if (!served.remove(client, this)) return;
      if (client.node.data instanceof ArtBinders.Proxy proxy) proxy.unlinkHostDeath(this);
      Services.of(vm).unbindLocal(this);
    }
  }

  private void serveBind(Obj intent, int flags, Client client) {
    ServedBinding conn = new ServedBinding(client);
    served.put(client, conn);
    Services.of(vm).bindLocal(intent, conn, flags, null);
    if (client.node.data instanceof ArtBinders.Proxy proxy) proxy.linkHostDeath(conn);
  }

  // ---------------------------------------------------------------- providers

  /** Gets (and caches while alive) the remote provider binder for AUTHORITY in PROCESS. */
  Obj remoteProvider(String process, String authority) {
    Obj cached = remoteProviders.get(authority);
    if (cached != null && (!(cached.data instanceof ArtBinders.Proxy p) || p.isAlive())) return cached;
    Obj stub;
    try { stub = askProvider(process, authority); }
    catch (Vm.Thrown e) { // it ended meanwhile: asked again, of a new one
      if (!vm.isInstance(e.value, "Landroid/os/DeadObjectException;")) throw e;
      stub = askProvider(process, authority);
    }
    if (stub != null) remoteProviders.put(authority, stub);
    return stub;
  }

  private Obj askProvider(String process, String authority) {
    Obj n = nodeOf(process, true);
    if (n == null) return null;
    Parcels data = request();
    data.writeString(authority);
    return call(n, PROVIDER, data).readBinder(vm);
  }

  private Obj ownProviderStub(String authority) {
    // Wait for local providers to finish starting if we're still initializing (unless called reentrantly on main).
    if (!vm.threads.isMain()) {
      try { providersReady.get(START_MS / 3, TimeUnit.MILLISECONDS); }
      catch (Exception e) { return null; }
    }
    return exportedProviders.computeIfAbsent(authority, auth -> {
      Obj provider = Providers.findLocal(vm, auth);
      if (provider == null) return null;
      return binder((code, data, reply) -> serveProvider(provider, code, data, reply));
    });
  }

  private void serveProvider(Obj provider, int code, Parcels data, Parcels reply) {
    String S = "Ljava/lang/String;", U = GuestUri.TYPE, B = Extras.BUNDLE;
    try {
      switch (code) {
        case P_CALL -> {
          String auth = data.readString(), method = data.readString(), arg = data.readString();
          Obj extras = data.readBundleObj(vm, B);
          Obj res = (Obj) vm.call(provider, "call", "(" + S + S + S + B + ")" + B, auth, method, arg, extras);
          reply.writeInt(0);
          reply.writeBundleObj(vm, res);
        }
        case P_QUERY -> {
          Obj uri = (Obj) data.readPlatform(vm, U);
          String[] proj = data.readStrings(vm);
          boolean hasBundle = data.readInt() != 0;
          Object cursor;
          if (hasBundle) {
            Obj queryArgs = data.readBundleObj(vm, B);
            cursor = vm.call(provider, "query", "(" + U + "[" + S + B + "Landroid/os/CancellationSignal;)Landroid/database/Cursor;", uri, proj, queryArgs, null);
          } else {
            String sel = data.readString();
            String[] selArgs = data.readStrings(vm);
            String sort = data.readString();
            cursor = vm.call(provider, "query", "(" + U + "[" + S + S + "[" + S + S + "Landroid/os/CancellationSignal;)Landroid/database/Cursor;", uri, proj, sel, selArgs, sort, null);
          }
          reply.writeInt(0);
          writeCursor(cursor, reply);
        }
        case P_INSERT -> {
          Obj uri = (Obj) data.readPlatform(vm, U);
          Obj values = (Obj) data.readPlatform(vm, GuestValues.TYPE);
          Obj res = (Obj) vm.call(provider, "insert", "(" + U + GuestValues.TYPE + B + ")" + U, uri, values, data.readBundleObj(vm, B));
          reply.writeInt(0);
          reply.writeInt(res == null ? 0 : 1);
          if (res != null) Parcels.write(vm, U, res, reply, 0);
        }
        case P_BULK_INSERT -> {
          Obj uri = (Obj) data.readPlatform(vm, U);
          int n = data.readInt();
          Object arr = Interpreter.newArray(vm, "[" + GuestValues.TYPE, n);
          for (int i = 0; i < n; i++) Interpreter.arrayPut(vm, arr, i, data.readPlatform(vm, GuestValues.TYPE));
          int count = (int) vm.call(provider, "bulkInsert", "(" + U + "[" + GuestValues.TYPE + ")I", uri, arr);
          reply.writeInt(0);
          reply.writeInt(count);
        }
        case P_UPDATE -> {
          Obj uri = (Obj) data.readPlatform(vm, U);
          Obj values = (Obj) data.readPlatform(vm, GuestValues.TYPE);
          int count = data.readInt() != 0
              ? (int) vm.call(provider, "update", "(" + U + GuestValues.TYPE + B + ")I", uri, values, data.readBundleObj(vm, B))
              : (int) vm.call(provider, "update", "(" + U + GuestValues.TYPE + S + "[" + S + ")I", uri, values, data.readString(), data.readStrings(vm));
          reply.writeInt(0);
          reply.writeInt(count);
        }
        case P_DELETE -> {
          Obj uri = (Obj) data.readPlatform(vm, U);
          int count = data.readInt() != 0
              ? (int) vm.call(provider, "delete", "(" + U + B + ")I", uri, data.readBundleObj(vm, B))
              : (int) vm.call(provider, "delete", "(" + U + S + "[" + S + ")I", uri, data.readString(), data.readStrings(vm));
          reply.writeInt(0);
          reply.writeInt(count);
        }
        case P_GET_TYPE -> {
          Obj uri = (Obj) data.readPlatform(vm, U);
          String type = (String) vm.call(provider, "getType", "(" + U + ")" + S, uri);
          reply.writeInt(0);
          reply.writeString(type);
        }
        case P_STREAM_TYPES -> {
          Obj uri = (Obj) data.readPlatform(vm, U);
          String filter = data.readString();
          String[] types = (String[]) vm.call(provider, "getStreamTypes", "(" + U + S + ")[" + S, uri, filter);
          reply.writeInt(0);
          reply.writeStrings(types);
        }
        case P_CANON, P_UNCANON -> {
          Obj uri = (Obj) data.readPlatform(vm, U);
          Obj res = (Obj) vm.call(provider, code == P_CANON ? "canonicalize" : "uncanonicalize", "(" + U + ")" + U, uri);
          reply.writeInt(0);
          reply.writeInt(res == null ? 0 : 1);
          if (res != null) Parcels.write(vm, U, res, reply, 0);
        }
        case P_REFRESH -> {
          Obj uri = (Obj) data.readPlatform(vm, U);
          Obj extras = data.readBundleObj(vm, B);
          int ok = (int) vm.call(provider, "refresh", "(" + U + B + "Landroid/os/CancellationSignal;)Z", uri, extras, null);
          reply.writeInt(0);
          reply.writeInt(ok);
        }
        case P_OPEN_FILE -> {
          Obj uri = (Obj) data.readPlatform(vm, U);
          String mode = data.readString();
          Obj pfd = (Obj) vm.call(provider, "openFile", "(" + U + S + ")" + Descriptors.PFD, uri, mode);
          reply.writeInt(0);
          reply.writeInt(pfd == null ? 0 : 1);
          if (pfd != null) Parcels.write(vm, Descriptors.PFD, pfd, reply, 1);
        }
        case P_OPEN_ASSET -> {
          Obj uri = (Obj) data.readPlatform(vm, U);
          String mode = data.readString();
          Obj afd = (Obj) vm.call(provider, "openAssetFile", "(" + U + S + ")" + Descriptors.ASSET, uri, mode);
          reply.writeInt(0);
          reply.writeInt(afd == null ? 0 : 1);
          if (afd != null) Parcels.write(vm, Descriptors.ASSET, afd, reply, 1);
        }
        case P_OPEN_TYPED -> {
          Obj uri = (Obj) data.readPlatform(vm, U);
          String mime = data.readString();
          Obj opts = data.readBundleObj(vm, B);
          Obj afd = (Obj) vm.call(provider, "openTypedAssetFile", "(" + U + S + B + ")" + Descriptors.ASSET, uri, mime, opts);
          reply.writeInt(0);
          reply.writeInt(afd == null ? 0 : 1);
          if (afd != null) Parcels.write(vm, Descriptors.ASSET, afd, reply, 1);
        }
        case P_APPLY_BATCH -> {
          String auth = data.readString();
          int n = data.readInt();
          ArrayList<Object> ops = new ArrayList<>(n);
          for (int i = 0; i < n; i++) ops.add(data.readParcelable(vm, null, null));
          Object[] results = (Object[]) vm.call(provider, "applyBatch", "(" + S + "Ljava/util/ArrayList;)[Landroid/content/ContentProviderResult;", auth, ops);
          reply.writeInt(0);
          reply.writeInt(results == null ? -1 : results.length);
          if (results != null) for (Object r : results) reply.writeParcelable(vm, r, 0);
        }
        default -> throw new IllegalArgumentException("unknown provider code " + code);
      }
    } catch (Vm.Thrown t) {
      reply.setPosition(0);
      if (t.value instanceof FileNotFoundException fnf) {
        reply.writeInt(-100);
        reply.writeString(fnf.getMessage());
      } else {
        try { reply.writeExceptionObj(vm, t.value); }
        catch (Vm.Thrown unencodable) {
          reply.setPosition(0);
          reply.writeInt(-5); // IllegalStateException
          reply.writeString(t.getMessage());
          reply.writeInt(0);
        }
      }
    }
  }

  private void writeCursor(Object cursor, Parcels reply) {
    if (cursor == null) { reply.writeInt(0); return; }
    try {
      reply.writeInt(1);
      Object rawNames = vm.call(cursor, "getColumnNames", "()[Ljava/lang/String;");
      String[] names = rawNames instanceof String[] s ? s : Arrays.copyOf((Object[]) rawNames, ((Object[]) rawNames).length, String[].class);
      reply.writeStrings(names);
      int count = (int) vm.call(cursor, "getCount", "()I");
      reply.writeInt(count);
      for (int r = 0; r < count; r++) {
        vm.call(cursor, "moveToPosition", "(I)Z", r);
        for (int c = 0; c < names.length; c++) {
          int type = (int) vm.call(cursor, "getType", "(I)I", c);
          reply.writeInt(type);
          switch (type) {
            case 0 -> {}
            case 1 -> reply.writeLong((long) vm.call(cursor, "getLong", "(I)J", c));
            case 2 -> reply.writeLong((long) vm.call(cursor, "getDouble", "(I)D", c));
            case 3 -> reply.writeString((String) vm.call(cursor, "getString", "(I)Ljava/lang/String;", c));
            case 4 -> reply.writeRawBytes((byte[]) vm.call(cursor, "getBlob", "(I)[B", c));
          }
        }
      }
      Obj extras = (Obj) vm.call(cursor, "getExtras", "()" + Extras.BUNDLE);
      reply.writeBundleObj(vm, extras);
    } finally {
      try { vm.call(cursor, "close", "()V"); } catch (Throwable ignored) {}
    }
  }

  private Obj readCursor(Parcels reply) {
    if (reply.readInt() == 0) return null;
    String[] names = reply.readStrings(vm);
    int count = reply.readInt();
    List<Object[]> rows = new ArrayList<>(count);
    for (int r = 0; r < count; r++) {
      Object[] row = new Object[names.length];
      for (int c = 0; c < names.length; c++) {
        int type = reply.readInt();
        row[c] = switch (type) {
          case 1 -> reply.readLong();
          case 2 -> Double.longBitsToDouble(reply.readLong());
          case 3 -> reply.readString();
          case 4 -> reply.readRawBytes();
          default -> null;
        };
      }
      rows.add(row);
    }
    Obj cursor = Cursors.of(names, rows);
    Obj extras = reply.readBundleObj(vm, Extras.BUNDLE);
    if (extras != null) vm.call(cursor, "setExtras", "(" + Extras.BUNDLE + ")V", extras);
    return cursor;
  }

  private void callProvider(Obj stub, int code, Parcels data, Parcels reply) {
    ((ArtBinders.Proxy) stub.data).transact(code, data, reply, 0);
    reply.setPosition(0);
    int exc = reply.readInt();
    if (exc == -100) throw new Vm.Thrown(new FileNotFoundException(reply.readString()));
    if (exc != 0) {
      reply.setPosition(0);
      reply.readExceptionCheck(vm);
    }
  }

  private void writeSelection(Parcels data, Object[] args, int at) {
    if (args.length == at + 1) {
      data.writeInt(1);
      data.writeBundleObj(vm, (Obj) args[at]);
    } else {
      data.writeInt(0);
      data.writeString((String) args[at]);
      Object[] values = (Object[]) args[at + 1];
      data.writeStrings(values == null ? null : Arrays.copyOf(values, values.length, String[].class));
    }
  }

  /** Executes a ContentResolver/ContentProviderClient operation against a remote provider binder. */
  Object invokeRemoteProvider(Obj stub, String name, Object[] a) {
    // Reading a descriptor gives the guest a separate copy. Both temporary Parcels still own theirs.
    try (Parcels data = request(); Parcels reply = new Parcels()) {
      return reply.readReply(() -> invokeRemoteProvider(stub, name, a, data, reply));
    }
  }

  private Object invokeRemoteProvider(Obj stub, String name, Object[] a, Parcels data, Parcels reply) {
    String U = GuestUri.TYPE, B = Extras.BUNDLE;
    switch (name) {
      case "call" -> {
        String authority = a[0] instanceof String s ? s : GuestUri.of(a[0]).authority();
        data.writeString(authority);
        data.writeString((String) a[1]);
        data.writeString((String) a[2]);
        data.writeBundleObj(vm, (Obj) a[3]);
        callProvider(stub, P_CALL, data, reply);
        return reply.readBundleObj(vm, B);
      }
      case "query" -> {
        Parcels.write(vm, U, (Obj) a[0], data, 0);
        data.writeStrings(a[1] == null ? null : Arrays.copyOf((Object[]) a[1], ((Object[]) a[1]).length, String[].class));
        if (a.length == 4) {
          data.writeInt(1);
          data.writeBundleObj(vm, (Obj) a[2]);
        } else {
          data.writeInt(0);
          data.writeString((String) a[2]);
          data.writeStrings(a[3] == null ? null : Arrays.copyOf((Object[]) a[3], ((Object[]) a[3]).length, String[].class));
          data.writeString((String) a[4]);
        }
        callProvider(stub, P_QUERY, data, reply);
        return readCursor(reply);
      }
      case "insert" -> {
        Parcels.write(vm, U, (Obj) a[0], data, 0);
        Parcels.write(vm, GuestValues.TYPE, (Obj) a[1], data, 0);
        data.writeBundleObj(vm, a.length == 3 ? (Obj) a[2] : null);
        callProvider(stub, P_INSERT, data, reply);
        return reply.readInt() == 0 ? null : reply.readPlatform(vm, U);
      }
      case "bulkInsert" -> {
        Parcels.write(vm, U, (Obj) a[0], data, 0);
        Object[] rows = (Object[]) a[1];
        data.writeInt(rows.length);
        for (Object row : rows) Parcels.write(vm, GuestValues.TYPE, (Obj) row, data, 0);
        callProvider(stub, P_BULK_INSERT, data, reply);
        return reply.readInt();
      }
      case "update" -> {
        Parcels.write(vm, U, (Obj) a[0], data, 0);
        Parcels.write(vm, GuestValues.TYPE, (Obj) a[1], data, 0);
        writeSelection(data, a, 2);
        callProvider(stub, P_UPDATE, data, reply);
        return reply.readInt();
      }
      case "delete" -> {
        Parcels.write(vm, U, (Obj) a[0], data, 0);
        writeSelection(data, a, 1);
        callProvider(stub, P_DELETE, data, reply);
        return reply.readInt();
      }
      case "getType" -> {
        Parcels.write(vm, U, (Obj) a[0], data, 0);
        callProvider(stub, P_GET_TYPE, data, reply);
        return reply.readString();
      }
      case "getStreamTypes" -> {
        Parcels.write(vm, U, (Obj) a[0], data, 0);
        data.writeString((String) a[1]);
        callProvider(stub, P_STREAM_TYPES, data, reply);
        return reply.readStrings(vm);
      }
      case "canonicalize", "uncanonicalize" -> {
        Parcels.write(vm, U, (Obj) a[0], data, 0);
        callProvider(stub, name.equals("canonicalize") ? P_CANON : P_UNCANON, data, reply);
        return reply.readInt() == 0 ? null : reply.readPlatform(vm, U);
      }
      case "refresh" -> {
        Parcels.write(vm, U, (Obj) a[0], data, 0);
        data.writeBundleObj(vm, (Obj) a[1]);
        callProvider(stub, P_REFRESH, data, reply);
        return reply.readInt();
      }
      case "openFile" -> {
        Parcels.write(vm, U, (Obj) a[0], data, 0);
        data.writeString((String) a[1]);
        callProvider(stub, P_OPEN_FILE, data, reply);
        return reply.readInt() == 0 ? null : reply.readPlatform(vm, Descriptors.PFD);
      }
      case "openAssetFile" -> {
        Parcels.write(vm, U, (Obj) a[0], data, 0);
        data.writeString((String) a[1]);
        callProvider(stub, P_OPEN_ASSET, data, reply);
        return reply.readInt() == 0 ? null : reply.readPlatform(vm, Descriptors.ASSET);
      }
      case "openTypedAssetFile", "openTypedAssetFileDescriptor" -> {
        Parcels.write(vm, U, (Obj) a[0], data, 0);
        data.writeString((String) a[1]);
        data.writeBundleObj(vm, (Obj) a[2]);
        callProvider(stub, P_OPEN_TYPED, data, reply);
        return reply.readInt() == 0 ? null : reply.readPlatform(vm, Descriptors.ASSET);
      }
      case "applyBatch" -> {
        String auth = (String) a[0];
        List<?> ops = Beans.list(vm, a[1]);
        data.writeString(auth);
        data.writeInt(ops.size());
        for (Object op : ops) data.writeParcelable(vm, op, 0);
        callProvider(stub, P_APPLY_BATCH, data, reply);
        int count = reply.readInt();
        if (count < 0) return null;
        Object out = Interpreter.newArray(vm, "[Landroid/content/ContentProviderResult;", count);
        for (int i = 0; i < count; i++) Interpreter.arrayPut(vm, out, i, reply.readParcelable(vm, null, null));
        return out;
      }
      default -> { return Platform.MISSING; }
    }
  }

  // ---------------------------------------------------------------- broadcasts

  void broadcast(Obj intent, String permission, boolean shell) {
    Intents i = Intents.of(intent);
    boolean explicit = i.component != null || i.packageName != null;
    if (!shell && !explicit && i.action != null && i.action.startsWith("android.")) return;
    String toPkg = i.component != null ? i.component.pkg() : i.packageName;
    if (toPkg != null && !toPkg.equals(vm.framework.context.pkg)) return;
    Obj copy = Intents.copy(intent);
    if (told == null) {
      routeBroadcast(copy, permission, processName(), shell);
      return;
    }
    later(defaultName(), () -> {
      try (Parcels data = request()) {
        Parcels.write(vm, Intents.TYPE, copy, data, 0);
        data.writeString(permission);
        data.writeString(processName());
        data.writeInt(shell ? 1 : 0);
        call(hub(), ROUTE, data).close();
      }
    });
  }

  private void routeBroadcast(Obj intent, String permission, String from, boolean shell) {
    if (!from.equals(processName())) {
      vm.framework.loopers.postMain(() -> Broadcasts.of(vm).receiveRemote(intent, permission, shell, uid(), vm.framework.context.pkg, false));
    }
    Set<String> targets = new LinkedHashSet<>(runningOthers(from).keySet());
    Intents i = Intents.of(intent);
    boolean explicit = i.component != null || i.packageName != null;
    if (explicit || shell || vm.framework.targetSdk() < 26) {
      for (var found : Packages.resolve(vm, intent, Kind.RECEIVER, 0)) {
        String p = found.info().process();
        if (!p.equals(processName()) && !p.equals(from)) targets.add(p);
      }
    }
    for (String proc : targets) handBroadcast(proc, intent, permission, shell, -1, null, false);
  }

  private void handBroadcast(String process, Obj intent, String permission, boolean shell, int senderUid, String senderPkg, boolean manifestOnly) {
    Obj copy = Intents.copy(intent);
    later(process, () -> {
      Obj n = started(process, true);
      if (n == null) return;
      try (Parcels data = request()) {
        Parcels.write(vm, Intents.TYPE, copy, data, 0);
        data.writeString(permission);
        data.writeInt(shell ? 1 : 0);
        data.writeInt(senderUid);
        data.writeString(senderPkg);
        data.writeInt(manifestOnly ? 1 : 0);
        call(n, BROADCAST, data).close();
      }
    });
  }

  /** Handles {@code system broadcast BASE64} from a peer app (matching Robolectric's SystemLink/AppProcesses.fromPeer). */
  int peerBroadcast(byte[] parcelBytes) {
    if (told != null) return 0;
    Parcels p = new Parcels();
    p.restoreRaw(parcelBytes, Map.of());
    Obj intent = (Obj) p.readPlatform(vm, Intents.TYPE);
    Intents i = Intents.of(intent);
    String senderPkg = i.extras == null ? null : (String) i.extras.values.remove("dev.apksim.system.senderPackage");
    Object uidObj = i.extras == null ? null : i.extras.values.remove("dev.apksim.system.senderUid");
    int senderUid = uidObj instanceof Integer u ? u : -1;
    boolean explicit = i.component != null || i.packageName != null;
    if (!explicit && vm.framework.targetSdk() >= 26) return 0;
    int count = 0;
    for (var found : Packages.resolve(vm, intent, Kind.RECEIVER, 0)) {
      Info info = found.info();
      if (!info.exported()) continue;
      String reqPerm = info.attribute("permission");
      if (reqPerm != null) continue; // peer does not hold guarded permission
      Obj targeted = Intents.copy(intent);
      Intents.of(targeted).component = new Component(vm.framework.context.pkg, info.name());
      if (info.process().equals(processName())) {
        vm.framework.loopers.postMain(() -> Broadcasts.of(vm).receiveRemote(targeted, null, false, senderUid, senderPkg, true));
      } else {
        handBroadcast(info.process(), targeted, null, false, senderUid, senderPkg, true);
      }
      count++;
    }
    return count;
  }

  // ---------------------------------------------------------------- activities

  // The hub owns task order and request codes. Only the child constructs the guest Activity.
  // Each launch gets a new id, preserved across recreation and never reused after process death.
  private int nextScreen;
  int creatingScreen;
  private static final Set<String> UI = Set.of("back", "backgesture", "key", "tap-text",
      "hover", "type", "type64", "paste", "keyboard", "ui", "nodes", "insets",
      "viewtree", "recreate", "permission", "pick", "pick-device", "clear-text", "windows", "a11y", "config", "display", "touchmode", "ambient");

  boolean away(Info info) {
    // AppRestarts recognizes ProcessPhoenix by the original PID on the default stack.
    return told == null && info != null && !info.process().equals(defaultName())
        && !info.name().equals("com.jakewharton.processphoenix.PhoenixActivity");
  }

  private Screen findScreen(int id) {
    if (id != 0) for (Screen s : vm.framework.stack) if (s.processId == id) return s;
    return null;
  }

  void launch(Screen s) {
    s.processId = ++nextScreen;
    s.remote = started(s.info.process(), true);
    if (s.remote == null) {
      s.remoteEnded = true;
      s.started = s.resumed = false;
      s.finish();
      return;
    }
    Object state = exchange(s, "launch", null, s.intent, 0, 0);
    s.remoteTransparent = "transparent".equals(state);
  }

  String control(Screen s, String verb, String line) {
    if (!UI.contains(verb) && !(verb.equals("bars") && line.trim().equals("bars"))) return null;
    if (line.length() > BinderLink.MAX_TEXT)  // from a test: the control port takes no line this long
      return "error: too long for the activity's process: " + line.length() + " characters";
    return (String) exchange(s, "control", line, null, 0, 0);
  }

  void screen(Screen s, String op, Obj intent, int request, int result) {
    exchange(s, op, null, intent, request, result);
  }

  private record ActivityCrash(String message) {}

  private Object exchange(Screen s, String op, String line, Obj intent, int request, int result) {
    // Serialize with preceding device changes. Do not retain a Parcel beyond the transaction.
    try {
      Object answer = awaitChild(submit(queue(s.info.process()), () -> {
        try (Parcels data = request()) {
          data.writeInt(s.processId);
          data.writeString(op);
          data.writeString(line);
          data.writeInt(request);
          data.writeInt(result);
          data.writeInt(intent == null ? 0 : 1);
          if (intent != null) Parcels.write(vm, Intents.TYPE, intent, data, 0);
          try (Parcels reply = call(s.remote, SCREEN, data)) {
            String failure = reply.readString();
            if (failure != null) return new ActivityCrash(failure);
            if (!op.equals("picture")) return reply.readString();
            return readPicture(s.remote, reply);
          }
        }
      }), 30_000);
      if (!(answer instanceof ActivityCrash crash)) return answer;
      String message = "process " + s.info.process() + " crashed: " + crash.message();
      Other child;
      synchronized (others) { child = others.get(s.info.process()); }
      if (child != null && child.node.getNow(null) == s.remote) gone(child);
      if (vm.framework.stack.stream().allMatch(entry -> entry.remote == s.remote))
        throw new Vm.Thrown(new IllegalStateException(message));
      System.err.println("[apksim] " + message);
    } catch (InterruptedException e) {
      Thread.currentThread().interrupt();
    } catch (ExecutionException | TimeoutException e) {
      System.err.println("[apksim] remote activity " + op + " failed: " + e);
    }
    // A result sent immediately before exit is already on the main queue. Let it win.
    vm.framework.loopers.postMain(() -> {
      if (vm.framework.stack.contains(s)) {
        s.remoteEnded = true;
        s.finish();
      }
    });
    return op.equals("picture") ? null : "error: activity process unavailable";
  }

  private BufferedImage readPicture(Obj remote, Parcels reply) {
    int width = reply.readInt(), height = reply.readInt();
    if (width == 0) return null;
    BufferedImage image = Scratch.image(width, height);
    for (int y = 0; y < height;) {
      byte[] pixels;
      if (y == 0) pixels = reply.readRawBytes();
      else try (Parcels next = request()) {
        next.writeInt(y);
        try (Parcels part = call(remote, PICTURE_ROWS, next)) { pixels = part.readRawBytes(); }
      }
      int count = Math.min(height - y, (1 << 20) / width);
      if (pixels == null || pixels.length != count * width * 4) throw new IllegalStateException("incomplete screen");
      ByteBuffer.wrap(pixels).order(ByteOrder.nativeOrder()).asIntBuffer().get(Bitmaps.pixels(image), y * width, count * width);
      y += count;
    }
    return image;
  }

  BufferedImage picture(Screen s, boolean movie) {
    return (BufferedImage) exchange(s, "picture", null, null, movie ? 1 : 0, 0);
  }

  boolean pointer(Screen s, int action, long down, long at, int[] ids, float[] xs, float[] ys) {
    StringBuilder points = new StringBuilder().append(down).append(' ').append(at);
    for (int i = 0; i < ids.length; i++) points.append(' ').append(ids[i]).append(' ').append(xs[i]).append(' ').append(ys[i]);
    return "hit".equals(exchange(s, "pointer", points.toString(), null, action, ids.length));
  }

  boolean wheel(Screen s, float x, float y, float h, float v) {
    return "hit".equals(exchange(s, "wheel", x + " " + y + " " + h + " " + v, null, 0, 0));
  }

  boolean busy(Screen s, int horizon) {
    return "busy".equals(exchange(s, "idle", null, null, horizon, 0));
  }

  // Only the hub requests frames, serially. Keep each reply below Binder's limit even on a tablet.
  private BufferedImage picture;

  private synchronized void rows(Parcels reply, int y) {
    int width = picture.getWidth();
    int count = Math.min(picture.getHeight() - y, (1 << 20) / width);
    // Both Scratch images are tightly packed premultiplied ARGB on this machine.
    byte[] pixels = new byte[width * count * 4];
    ByteBuffer.wrap(pixels).order(ByteOrder.nativeOrder()).asIntBuffer().put(Bitmaps.pixels(picture), y * width, count * width);
    reply.writeRawBytes(pixels);
    if (y + count == picture.getHeight()) {
      Scratch.done(picture);
      picture = null;
    }
  }

  private void requireHub() {
    if (told == null || (int) Binders.call(vm, Binders.BINDER, "getCallingPid()I", null, new Object[0])
        != ProcessHandle.current().parent().orElseThrow().pid()) throw new Vm.Thrown(new SecurityException("only the hub controls screens"));
  }

  private void serveScreen(Parcels data, Parcels reply) {
    requireHub();
    int id = data.readInt();
    String op = data.readString(), line = data.readString();
    int request = data.readInt(), result = data.readInt();
    Obj intent = data.readInt() == 0 ? null : (Obj) data.readPlatform(vm, Intents.TYPE);
    Framework fw = vm.framework;
    FutureTask<Object> task = new FutureTask<>(() -> {
      Screen s = findScreen(id);
      if (op.equals("launch")) {
        Info info = fw.manifest.component(Kind.ACTIVITY, Intents.of(intent).component.name());
        if (info == null || !info.process().equals(processName())) throw new IllegalArgumentException("wrong process");
        creatingScreen = id;
        try { fw.start(new Framework.Start(intent, info, -1, null), null, null, null); }
        finally { creatingScreen = 0; }
        Screen made = findScreen(id);
        if (made != null && made.translucent()) return "transparent";
      } else if (s == null) {
        return op.equals("picture") ? null : "error: activity ended";
      } else switch (op) {
        case "control" -> {
          if (s != fw.stack.peek()) return "error: activity changed";
          return fw.command(line);
        }
        case "picture" -> {
          if (request == 0) fw.tick();
          return fw.windows.layer(s, request != 0);
        }
        case "idle" -> {
          return fw.held || fw.dirty || fw.nextSettleDelay() <= request
              || vm.nativeWebView && dev.apksim.webview.Mac.loading() ? "busy" : "idle";
        }
        case "wheel" -> {
          String[] a = line.split(" ");
          return fw.windows.wheelTo(s, Float.parseFloat(a[0]), Float.parseFloat(a[1]),
              Float.parseFloat(a[2]), Float.parseFloat(a[3])) ? "hit" : "miss";
        }
        case "pointer" -> {
          String[] fields = line.split(" ");
          int[] ids = new int[result];
          float[] xs = new float[result], ys = new float[result];
          for (int i = 0; i < result; i++) {
            ids[i] = Integer.parseInt(fields[2 + i * 3]);
            xs[i] = Float.parseFloat(fields[3 + i * 3]);
            ys[i] = Float.parseFloat(fields[4 + i * 3]);
          }
          return fw.windows.pointerTo(s, request, Long.parseLong(fields[0]), Long.parseLong(fields[1]), ids, xs, ys)
              ? "hit" : "miss";
        }
        case "pause" -> fw.pause(s);
        case "stop" -> fw.stop(s);
        case "start" -> fw.restart(s);
        case "resume" -> {
          fw.toFront(s);
          fw.restart(s);
          if (!s.resumed) fw.resume(s);
          fw.dirty = true;
        }
        case "intent" -> {
          if (request != 0) {  // else it stays behind the lock screen, and its results wait
            fw.restart(s);
            fw.deliver(s);  // what waited for it comes before the intent
          }
          vm.call(s.activity, "onNewIntent", "(" + Intents.TYPE + ")V", intent);
        }
        case "result" -> fw.answer(s, new Framework.Result(request, result, intent));
        case "destroy" -> { s.processId = 0; s.finish(); }
        default -> throw new IllegalArgumentException(op);
      }
      return "ok";
    });
    fw.loopers.postMain(task);
    try {
      Object value;
      try { value = task.get(25, TimeUnit.SECONDS); }
      catch (ExecutionException failed) {
        if (!(failed.getCause() instanceof Vm.Thrown guest)) throw failed;
        reply.writeInt(0);
        reply.writeString(guest.getMessage() + "\n" + fw.stackTrace(guest.value));
        return;
      }
      reply.writeInt(0);
      reply.writeString(null);
      if (op.equals("picture")) {
        synchronized (this) {
          if (picture != null) Scratch.done(picture); // the previous transfer was interrupted
          picture = (BufferedImage) value;
          reply.writeInt(picture == null ? 0 : picture.getWidth());
          reply.writeInt(picture == null ? 0 : picture.getHeight());
          if (picture != null) rows(reply, 0);
        }
      } else {
        String answer = (String) value;
        if (answer != null && answer.length() > BinderLink.MAX_TEXT)
          answer = "error: the answer of the activity's process is too long: " + answer.length() + " characters";
        reply.writeString(answer);
      }
    } catch (Exception failure) {
      task.cancel(false);
      throw new IllegalStateException("activity " + op, failure);
    }
  }

  void event(Screen s, boolean finished) {
    int id = s.processId;
    if (id == 0 || told == null) return;
    boolean transparent = !finished && s.translucent();
    later(defaultName(), () -> {
      try (Parcels data = request()) {
        data.writeInt(id);
        data.writeInt(finished ? 1 : transparent ? 2 : 0);
        if (finished) {
          data.writeInt(s.result);
          data.writeInt(s.resultData == null ? 0 : 1);
          if (s.resultData != null) Parcels.write(vm, Intents.TYPE, s.resultData, data, 0);
        }
        call(hub(), SCREEN_EVENT, data).close();
      }
    });
  }

  /** Activity.navigateUpTo of FROM, a screen here, with the result it has. Whether INTENT names one below it, which the default process knows. */
  boolean upInHub(Obj intent, Screen from) {
    var found = new CompletableFuture<Boolean>();
    later(defaultName(), () -> {  // behind what was started before
      try (Parcels data = request()) {
        data.writeInt(from.processId);
        data.writeInt(from.result);
        data.writeInt(from.resultData == null ? 0 : 1);
        if (from.resultData != null) Parcels.write(vm, Intents.TYPE, from.resultData, data, 0);
        Parcels.write(vm, Intents.TYPE, intent, data, 0);
        try (Parcels reply = call(hub(), UP, data)) { found.complete(reply.readInt() != 0); }
      } finally {
        found.complete(false);
      }
    });
    return !closed && said(found, 30);
  }

  void startActivityInHub(Obj intent, Screen from, int request) {
    Obj copy = Intents.copy(intent);
    int id = from == null ? 0 : from.processId;
    if (id == 0) Intents.of(copy).flags |= 0x10000000;
    later(defaultName(), () -> {
      try (Parcels data = request()) {
        data.writeInt(id);
        data.writeInt(request);
        Parcels.write(vm, Intents.TYPE, copy, data, 0);
        call(hub(), ACTIVITY, data).close();
      }
    });
  }

  // ---------------------------------------------------------------- notifications

  private record NotifChange(int kind, String key, long ackSeq, Obj sbn, Obj channel, Obj group) {
    String slotKey() {
      return switch (kind) {
        case 1, 2 -> "n|" + key;
        case 3 -> "all|";
        case 4, 5 -> "c|" + key;
        case 6, 7 -> "g|" + key;
        default -> kind + "|" + key;
      };
    }

    void write(Vm vm, Parcels p) {
      p.writeInt(kind);
      p.writeString(key);
      p.writeLong(ackSeq);
      p.writeInt(sbn == null ? 0 : 1);
      if (sbn != null) vm.call(sbn, "writeToParcel", "(" + Parcels.TYPE + "I)V", Parcels.peer(vm, p), 0);
      p.writeInt(channel == null ? 0 : 1);
      if (channel != null) vm.call(channel, "writeToParcel", "(" + Parcels.TYPE + "I)V", Parcels.peer(vm, p), 0);
      p.writeInt(group == null ? 0 : 1);
      if (group != null) vm.call(group, "writeToParcel", "(" + Parcels.TYPE + "I)V", Parcels.peer(vm, p), 0);
    }

    static NotifChange read(Vm vm, Parcels p) {
      int kind = p.readInt();
      String key = p.readString();
      long ackSeq = p.readLong();
      Obj sbn = p.readInt() == 0 ? null : readKitParcelable(vm, "Landroid/service/notification/StatusBarNotification;", p);
      Obj ch = p.readInt() == 0 ? null : readKitParcelable(vm, "Landroid/app/NotificationChannel;", p);
      Obj grp = p.readInt() == 0 ? null : readKitParcelable(vm, "Landroid/app/NotificationChannelGroup;", p);
      return new NotifChange(kind, key, ackSeq, sbn, ch, grp);
    }

    private static Obj readKitParcelable(Vm vm, String type, Parcels p) {
      Obj creator = (Obj) vm.definition(type).staticValue("CREATOR");
      return (Obj) vm.call(creator, "createFromParcel", "(" + Parcels.TYPE + ")Ljava/lang/Object;", Parcels.peer(vm, p));
    }
  }

  /** Called from KitNatives when NotificationManager mutates state locally. */
  void onLocalNotification(int kind, String key, Obj sbn, Obj channel, Obj group) {
    if (Boolean.TRUE.equals(applyingRemoteNotif.get()) || closed) return;
    long seq = told == null ? 0 : localNotifSeq.incrementAndGet();
    NotifChange c = new NotifChange(kind, key, seq, sbn, channel, group);
    // Check before recording, even when no other process is listening yet. An oversized replacement
    // stays local, but peers must forget the old version of the post.
    try (Parcels checked = notifParcel(c, processName())) {
      if (checked == null || !fitsNotificationFrame(checked)) {
        if (kind == 1) onLocalNotification(2, key, null, null, null);
        return;
      }
      if (told == null) {
        synchronized (notifLock) {
          recordHubNotif(c, processName());
          passOnNotif(c, processName());
        }
      } else {
        synchronized (notifLock) { pendingLocalNotif.put(c.slotKey(), seq); }
        sendNotif(defaultName(), null, c, processName());
      }
    }
  }

  private void recordHubNotif(NotifChange change, String from) {
    // Without its number, which would make it an answer to the process that starts later and is given it.
    NotifChange c = new NotifChange(change.kind, change.key, 0, change.sbn, change.channel, change.group);
    switch (c.kind) {
      case 1 -> {
        hubNotifs.put(c.key, c);
        hubNotifOwners.put(c.key, from);
        if (c.sbn != null) {
          Obj notif = (Obj) vm.call(c.sbn, "getNotification", "()Landroid/app/Notification;");
          int flags = (int) vm.get(dev.apksim.dex.DexFile.fieldRef("Landroid/app/Notification;", "I", "flags"), notif);
          if ((flags & 0x40) != 0) hubForegroundKeys.add(c.key);
          else hubForegroundKeys.remove(c.key);
        }
      }
      case 2 -> {
        hubNotifs.remove(c.key);
        hubNotifOwners.remove(c.key);
        hubForegroundKeys.remove(c.key);
      }
      case 3 -> {
        for (Iterator<String> it = hubNotifs.keySet().iterator(); it.hasNext(); ) {
          String k = it.next();
          if (!hubForegroundKeys.contains(k)) {
            it.remove();
            hubNotifOwners.remove(k);
          }
        }
      }
      case 4 -> hubChannels.put(c.key, c);
      case 5 -> {
        hubChannels.remove(c.key);
        // Match NotificationManager.remoteApply so the next process gets the same posts as running ones.
        for (Iterator<NotifChange> it = hubNotifs.values().iterator(); it.hasNext(); ) {
          NotifChange post = it.next();
          Obj notif = (Obj) vm.call(post.sbn, "getNotification", "()Landroid/app/Notification;");
          if (c.key.equals(vm.call(notif, "getChannelId", "()Ljava/lang/String;"))) {
            it.remove();
            hubNotifOwners.remove(post.key);
            hubForegroundKeys.remove(post.key);
          }
        }
      }
      case 6 -> hubGroups.put(c.key, c);
      case 7 -> hubGroups.remove(c.key);
    }
  }

  private void passOnNotif(NotifChange c, String from) {
    NotifChange wire = new NotifChange(c.kind, c.key, 0, c.sbn, c.channel, c.group);
    for (var e : runningOthers(from).entrySet()) {
      sendNotif(e.getKey(), e.getValue(), wire, from);
    }
  }

  private void ackNotif(NotifChange c, String from) {
    if (c.ackSeq == 0 || from.equals(defaultName())) return;
    NotifChange ack = new NotifChange(c.kind, c.key, c.ackSeq, null, null, null);
    Obj target = runningOthers(null).get(from);
    if (target != null) {
      sendNotif(from, target, ack, defaultName());
      return;
    }
    synchronized (others) {
      Other o = others.get(from);
      if (o != null) o.acks.add(ack);
    }
  }

  // The side table carries PendingIntents and bitmaps outside rawSize(). Check before either
  // recording a post or expecting an acknowledgement from the hub.
  boolean fitsNotificationFrame(Parcels data) {
    if (data.sideObjects().isEmpty()) return true;
    try {
      if (binders.frameSize(data) <= BinderLink.MAX_FRAME) return true;
      System.err.println("[apksim] encoded notification exceeds the Binder frame limit");
    } catch (Vm.Thrown failure) {
      if (!Parcels.exceedsLimit(failure)) throw failure;
      System.err.println("[apksim] nested notification data exceeds the Parcel limit");
    } catch (IOException e) {
      System.err.println("[apksim] cannot forward notification: " + e);
    }
    return false;
  }

  private void sendNotif(String name, Obj target, NotifChange c, String from) {
    later(name, () -> {
      boolean sent = false;
      try (Parcels data = notifParcel(c, from)) {
        if (data == null) return;
        call(target == null ? hub() : target, NOTIFICATIONS, data).close();
        sent = true;
      } finally {
        // A queued send can still fail, e.g. if a side object changed after the size check.
        // Never clear a newer post's pending acknowledgement or enqueue a deletion behind it.
        if (!sent) {
          if (told != null) synchronized (notifLock) { pendingLocalNotif.remove(c.slotKey(), c.ackSeq); }
          if (c.kind == 1 && c.sbn != null) {
            NotifChange remove = new NotifChange(2, c.key, 0, null, null, null);
            try (Parcels data = notifParcel(remove, from)) {
              if (data != null) call(target == null ? hub() : target, NOTIFICATIONS, data).close();
            }
          }
        }
      }
    });
  }

  private Parcels notifParcel(NotifChange c, String from) {
    Parcels data = request();
    try {
      data.writeString(from);
      c.write(vm, data);
      if (data.rawSize() <= MAX_NOTIFICATION) return data;
    } catch (RuntimeException | Error failure) {
      if (!Parcels.exceedsLimit(failure)) {
        data.close();
        throw failure;
      }
    }
    System.err.println("[apksim] notification " + c.key + " is too large for other processes");
    data.close();
    return null;
  }

  private void applyNotifLocal(NotifChange c, String from) {
    // In a child process: an ACK clears pendingLocalNotif if seq matches; remote updates wait while pending.
    if (told != null) {
      if (c.ackSeq > 0) {
        Long pending = pendingLocalNotif.get(c.slotKey());
        if (pending != null && pending == c.ackSeq) pendingLocalNotif.remove(c.slotKey());
        return;
      }
      if (pendingLocalNotif.containsKey(c.slotKey())) return;
    }
    applyingRemoteNotif.set(Boolean.TRUE);
    try {
      vm.callStatic("Landroid/app/NotificationManager;", "remoteApply",
          "(ILjava/lang/String;Landroid/service/notification/StatusBarNotification;Landroid/app/NotificationChannel;Landroid/app/NotificationChannelGroup;)V",
          c.kind, c.key, c.sbn, c.channel, c.group);
    } finally {
      applyingRemoteNotif.set(Boolean.FALSE);
    }
  }

  // ---------------------------------------------------------------- ContentObserver sync

  void tellObservers(Obj uriObj, int flags) {
    if (uriObj == null || closed) return;
    GuestUri uri = GuestUri.of(uriObj);
    if (uri == null || "settings".equals(uri.authority())) return;
    String text = uri.text();
    if (text.equals(toldObserverUri.get())) return;
    if (told == null) {
      forwardObservers(text, flags, processName());
      return;
    }
    later(defaultName(), () -> {
      Parcels data = request();
      data.writeString(processName());
      data.writeString(text);
      data.writeInt(flags);
      call(hub(), OBSERVERS, data);
    });
  }

  private void forwardObservers(String uriText, int flags, String from) {
    for (var e : runningOthers(from).entrySet()) {
      later(e.getKey(), () -> {
        Parcels data = request();
        data.writeString(from);
        data.writeString(uriText);
        data.writeInt(flags);
        call(e.getValue(), OBSERVERS, data);
      });
    }
  }

  // ---------------------------------------------------------------- jobs across processes

  private synchronized Obj jobCallback() {
    if (jobCallbackBinder != null) return jobCallbackBinder;
    return jobCallbackBinder = binder((code, data, reply) -> {
      JobRun run = jobRuns.get(data.readInt());
      reply.writeInt(0);
      switch (code) {
        case ENDED -> { if (run != null) run.end(data.readInt() != 0); }
        case DEQUEUE -> {
          Jobs.Dequeued next = run == null ? new Jobs.Dequeued(null, false) : Jobs.of(vm).dequeue(run.params);
          next.write(vm, reply);
        }
        case COMPLETE -> reply.writeInt(run == null || Jobs.of(vm).complete(run.params, data.readInt()) ? 1 : 0);
        default -> throw new IllegalArgumentException("unknown job callback " + code);
      }
    });
  }

  private final class JobRun {
    final int id;
    final Obj params;
    final String target;
    private Obj destination; // set on the ordered queue for target before any stop can run
    private ArtBinders.Proxy watched;
    private final Runnable onDeath = () -> end(false);

    JobRun(int id, Obj params, String target) { this.id = id; this.params = params; this.target = target; }

    void stop(int reason) {
      later(target, () -> {
        if (jobRuns.get(id) != this) return;
        try (Parcels data = request()) {
          data.writeBinder(jobCallback());
          data.writeInt(id);
          data.writeInt(reason);
          call(destination, STOP_JOB, data).close();
          if (reason == Jobs.CANCELLED) end(true);
        } catch (Throwable e) {
          end(false);
        }
      });
    }

    void watch(Obj node) {
      destination = node;
      if (node.data instanceof ArtBinders.Proxy proxy) {
        synchronized (this) { watched = proxy; }
        proxy.linkHostDeath(onDeath);
      }
    }

    void end(boolean finished) {
      ArtBinders.Proxy p;
      synchronized (this) {
        if (jobRuns.remove(id) == null) return;
        p = watched;
        watched = null;
      }
      if (p != null) p.unlinkHostDeath(onDeath);
      Jobs.of(vm).finished(params, !finished);
    }
  }

  java.util.function.IntConsumer runJob(Obj jobInfo, String namespace, Obj params, Jobs.Triggered triggered) {
    Obj svcComp = (Obj) Beans.value(jobInfo, "service", Component.TYPE);
    if (svcComp == null) return null;
    Component comp = Component.of(svcComp);
    Info info = vm.framework.manifest == null ? null : vm.framework.manifest.component(Kind.SERVICE, comp.name());
    if (info == null || info.process().equals(processName())) return null;
    String target = info.process();
    JobRun run = new JobRun(nextJobRun.incrementAndGet(), params, target);
    jobRuns.put(run.id, run);
    Obj callback = jobCallback();
    later(target, () -> {
      try {
        Obj n = nodeOf(target, true);
        if (n == null) throw new IOException("process " + target + " did not start");
        run.watch(n);
        try (Parcels data = request()) {
          Parcels.write(vm, Jobs.INFO, jobInfo, data, 0);
          data.writeString(namespace);
          data.writeBinder(callback);
          data.writeInt(run.id);
          triggered.write(data);
          call(n, JOB, data).close();
        }
      } catch (Throwable e) {
        System.err.println("[apksim] job did not run in " + target + ": " + e);
        run.end(false);
      }
    });
    return run::stop;
  }

  // A job id or namespace alone cannot distinguish replacements or two different schedulers.
  private final class ServedJob implements Jobs.Remote {
    final Client client;
    private Obj params;
    private final Runnable onDeath = () -> vm.framework.loopers.postMain(() -> stop(Jobs.CANCELLED));

    ServedJob(Client client) { this.client = client; }

    void start(Obj info, String namespace, Jobs.Triggered triggered) {
      servedJobs.put(client, this);
      if (client.node.data instanceof ArtBinders.Proxy proxy) proxy.linkHostDeath(onDeath);
      params = Jobs.of(vm).runForAnother(info, namespace, triggered, this);
    }

    void stop(int reason) {
      if (servedJobs.get(client) == this) Jobs.of(vm).stopForAnother(params, reason);
    }

    private Parcels requestRun() {
      Parcels p = request();
      p.writeInt(client.id);
      return p;
    }

    @Override public Jobs.Dequeued dequeue() {
      try (Parcels p = requestRun()) {
        return Jobs.Dequeued.takeReply(vm, call(client.node, DEQUEUE, p));
      }
    }

    @Override public boolean complete(int delivery) {
      try (Parcels p = requestRun()) {
        p.writeInt(delivery);
        try (Parcels reply = call(client.node, COMPLETE, p)) { return reply.readInt() != 0; }
      }
    }

    @Override public void end(boolean success) {
      if (!servedJobs.remove(client, this)) return;
      if (client.node.data instanceof ArtBinders.Proxy proxy) proxy.unlinkHostDeath(onDeath);
      later(defaultName(), () -> {
        try (Parcels p = requestRun()) {
          p.writeInt(success ? 1 : 0);
          call(client.node, ENDED, p).close();
        }
      });
    }
  }

  /** Runs a control command like {@code jobs} or {@code jobs run ID} in the other processes. */
  Map<String, String> queryWork(String[] args) {
    Map<String, String> out = new LinkedHashMap<>();
    if (told != null || closed) return out;
    Map<String, CompletableFuture<String>> replies = new LinkedHashMap<>();
    for (var e : runningOthers(null).entrySet()) {
      replies.put(e.getKey(), submit(asking, () -> {
        Parcels data = request();
        data.writeStrings(args);
        Parcels reply = call(e.getValue(), WORK, data);
        return reply.readString();
      }));
    }
    for (var e : replies.entrySet()) {
      try { out.put(shortName(e.getKey()), awaitChild(e.getValue(), 4_000)); }
      catch (Exception ignored) {}
    }
    return out;
  }

  // ---------------------------------------------------------------- device state sync

  /** The default process ran a control command that changes the device: the others do too, and those that start later. */
  void deviceChanged(String verb, String arg, String reply) {
    if (told != null || closed) return;
    String[] c = forOthers(verb, arg.trim().split("\\s+"), reply);
    if (c != null) deviceChanged(c);
  }

  /** WORDS as {@link DeviceSettings#shell} took them. */
  void settingChanged(List<String> words) {
    if (told != null || closed) return;
    // A delete restores the hub's default, including when this command is replayed at child startup.
    if (words.equals(List.of("settings", "delete", "global", "adb_enabled")) && AdbListeners.enabled(vm))
      deviceChanged(new String[]{"settings", "put", "global", "adb_enabled", "1"});
    else deviceChanged(words.toArray(String[]::new));
  }

  private void deviceChanged(String[] c) {
    synchronized (deviceLock) {
      String kind = switch (c[0]) {
        case "biometrics" -> switch (c[1]) {
          case "hardware" -> "biometrics hardware";
          case "lockout", "reset" -> "biometrics lockout";
          default -> "biometrics";
        };
        case "network" -> c[1].equals("reconnect") ? null : c[1].matches("wifi|cellular") ? "network " + c[1] + c.length : "network";
        case "sensor" -> c[1].equals("shake") ? null : "sensor " + c[1] + (c.length == 3 && c[2].matches("on|off") ? " there" : "");
        case "settings" -> "settings " + c[2] + " " + c[3];
        case "bluetooth" -> c.length > 2 ? null : c[0]; // a later process is told of the devices as they are then
        default -> c[0];
      };
      if (kind != null) {
        if (kind.equals("biometrics") && c[1].equals("unenroll")) deviceState.remove("biometrics lockout");
        deviceState.remove(kind);
        deviceState.put(kind, c);
      }
      for (var e : runningOthers(null).entrySet()) {
        later(e.getKey(), () -> {
          Parcels data = request();
          data.writeStrings(c);
          call(e.getValue(), DEVICE, data);
        });
      }
    }
  }

  /** What the others are told: nothing in it depends on the state before it, as `toggle` does. Null for a question. */
  private String[] forOthers(String verb, String[] a, String reply) {
    switch (verb) {
      case "rotate", "device", "fold" -> {
        if (verb.equals("device") && a[0].isEmpty()) return null;
        return new String[]{"display", vm.framework.profile.name(), Integer.toString(vm.framework.rotation),
            Float.toString(ArtFold.of(vm).angle())};
      }
      case "appearance" -> { return new String[]{verb, vm.framework.context.nightMode == 2 ? "dark" : "light"}; }
      case "locale" -> { return new String[]{verb, Configs.of(vm).locale().toLanguageTag()}; }
      case "fontscale" -> { return new String[]{verb, Float.toString(vm.framework.fontScale)}; }
      case "timezone" -> { return new String[]{verb, TimeZone.getDefault().getID()}; }
      case "animscale" -> { return new String[]{verb, Float.toString(vm.framework.animScale)}; }
      case "clock" -> { return new String[]{verb, vm.clockState()}; }
    }
    if (verb.equals("battery")) return a[0].isEmpty() ? null : reply.replaceAll("[:%,]", "").split(" "); // the answer names all of it
    if (verb.equals("debug")) return new String[]{verb, "rtl", vm.framework.forcedRtl() ? "on" : "off"};
    if (a[0].isEmpty() || a[0].equals("status") && !verb.equals("bars")) return null;
    if (verb.equals("biometrics")) {
      if (a[0].matches("enroll|unenroll|auto|toggle")) return new String[]{verb, switch (Biometrics.of(vm).mode()) {
        case "auto" -> "auto";
        case "enrolled" -> "enroll";
        default -> "unenroll";
      }};
      if (!a[0].matches("hardware|lockout|reset")) return null; // prompt replies are local
    }
    if (verb.equals("bluetooth") && a[0].matches("devices|rfcomm")) return null;
    if (verb.equals("bluetooth") && !a[0].matches("connect|pair|disconnect|forget|battery")) return new String[]{verb, reply.contains("(on)") ? "on" : "off"};
    if (verb.equals("network")) {
      var radios = Connectivity.radios(vm);
      switch (a[0]) {
        case "unmatched", "failures", "rule", "exchanges", "detail", "save" -> { return null; } // each process's own
        case "airplane-off" -> { return new String[]{verb, Connectivity.profile(vm).spec()}; } // the conditions it restored
        case "wifi", "cellular", "mobile", "data" -> {
          if (a.length < 2) return null;
          boolean wifi = a[0].equals("wifi");
          return wifi && a[1].equals("signal") ? new String[]{verb, "wifi", "signal", Integer.toString(radios.signal())}
              : new String[]{verb, wifi ? "wifi" : "cellular", (wifi ? radios.wifi() : radios.mobile()) ? "on" : "off"};
        }
      }
    }
    if (verb.equals("sensor") && (a[0].equals("list") || a.length < 2 && !a[0].matches("shake|reset"))) return null;
    if (verb.equals("sensor") && a[0].equals("steps")) return ("sensor " + reply).split(" "); // steps +N answers "steps TOTAL"
    String[] all = new String[a.length + 1];
    all[0] = verb;
    System.arraycopy(a, 0, all, 1, a.length);
    return all;
  }

  private void applyDeviceCommand(String[] c) {
    if (c == null || c.length < 2) return;
    String arg = String.join(" ", Arrays.asList(c).subList(1, c.length));
    System.err.println("[apksim] control " + c[0] + " " + arg);
    vm.framework.loopers.postMain(() -> {
      try {
        String reply = "";
        switch (c[0]) {
          case "display" -> {
            Framework fw = vm.framework;
            if (!fw.profile.name().equals(c[1])) DisplayControls.command(fw, "device", c[1]);
            ArtFold fold = ArtFold.of(vm);
            if (fold.profileFor(c[1]) != null && fold.angle() != Float.parseFloat(c[3])) fold.command(vm, "angle " + c[3]);
            DisplayControls.command(fw, "rotate", Integer.toString(Integer.parseInt(c[2]) * 90));
          }
          case "bars" -> reply = ArtSystemBars.of(vm).command(vm, arg);
          case "clock" -> {
            vm.followClock(arg);
            GuestAlarms.of(vm).clockChanged();
          }
          case "timezone" -> Commands.applyTimezone(vm, arg);
          case "animscale" -> vm.framework.animScale = Float.parseFloat(arg);
          case "settings" -> DeviceSettings.shell(vm, Arrays.asList(c));
          default -> reply = Commands.device(vm, c[0], arg);
        }
        if (reply.startsWith("error:")) System.err.println("[apksim] control " + c[0] + " failed: " + reply);
      } catch (IOException | RuntimeException e) {
        System.err.println("[apksim] control " + c[0] + " failed: " + e);
      }
    });
  }

  /** Asks the default process for one of {@link ProcessFiles}' operations. */
  Parcels askFiles(Consumer<Parcels> writer) {
    Parcels data = request();
    writer.accept(data);
    return call(hub(), FS_OP, data);
  }

  // ---------------------------------------------------------------- the clipboard, which the default process holds

  Obj clip() {
    try (Parcels data = request()) {
      data.writeInt(0);
      try (Parcels reply = call(hub(), CLIP, data)) { return readClip(reply); }
    } catch (Vm.Thrown e) { // more than a transaction holds
      System.err.println("[apksim] art: the clipboard did not reach this process: " + e.getMessage());
      return null;
    }
  }
  void setClip(Obj clip) {
    try (Parcels data = request()) {
      data.writeInt(1);
      writeClip(data, clip);
      call(hub(), CLIP, data).close();
    } catch (Vm.Thrown e) { // more than a transaction holds
      System.err.println("[apksim] art: the copy did not reach the clipboard: " + e.getMessage());
    }
  }
  private void writeClip(Parcels to, Obj clip) {
    to.writeInt(clip == null ? 0 : 1);
    if (clip != null) Parcels.write(vm, Clips.CLIP, clip, to, 0);
  }
  private Obj readClip(Parcels from) { return from.readInt() == 0 ? null : (Obj) from.readPlatform(vm, Clips.CLIP); }
  void clipChanged() {
    for (var e : runningOthers(null).entrySet()) later(e.getKey(), () -> {
      try (Parcels data = request()) { call(e.getValue(), CLIP_CHANGED, data).close(); }
    });
  }

  // ---------------------------------------------------------------- shared AndroidKeyStore RPC

  Parcels ksRpc(int op, Consumer<Parcels> writer) {
    Parcels data = request();
    data.writeInt(op);
    writer.accept(data);
    return call(hub(), KS_OP, data);
  }

  private void serveKeyStore(Parcels data, Parcels reply) {
    int op = data.readInt();
    AndroidKeys keys = AndroidKeys.of(vm);
    try {
      switch (op) {
        case KS_ALIASES -> {
          String[] aliases = new TreeSet<>(keys.entries.keySet()).toArray(String[]::new);
          reply.writeInt(0);
          reply.writeStrings(aliases);
        }
        case KS_CONTAINS -> {
          boolean has = keys.entries.containsKey(data.readString());
          reply.writeInt(0);
          reply.writeInt(has ? 1 : 0);
        }
        case KS_SIZE -> {
          reply.writeInt(0);
          reply.writeInt(keys.entries.size());
        }
        case KS_DELETE -> {
          keys.entries.remove(data.readString());
          reply.writeInt(0);
        }
        case KS_GET -> {
          AndroidKeys.Entry e = keys.entries.get(data.readString());
          reply.writeInt(0);
          if (e == null) { reply.writeInt(0); return; }
          reply.writeInt(1);
          writeKeyEntry(e, reply);
        }
        case KS_PUT -> {
          String alias = data.readString();
          AndroidKeys.Entry e = readKeyEntry(data);
          keys.entries.put(alias, e);
          reply.writeInt(0);
        }
        default -> throw new IllegalArgumentException("unknown keystore op " + op);
      }
    } catch (Exception e) {
      reply.setPosition(0);
      reply.writeInt(-5);
      reply.writeString(e.getMessage());
      reply.writeInt(0);
    }
  }

  static void writeKeyEntry(AndroidKeys.Entry e, Parcels p) throws Exception {
    p.writeLong(e.created() == null ? System.currentTimeMillis() : e.created().getTime());
    p.writeInt(e.origin());
    if (e.key() == null) {
      p.writeInt(0);
    } else {
      p.writeInt(e.key() instanceof SecretKey ? 1 : 2);
      p.writeString(e.key().getAlgorithm());
      p.writeRawBytes(e.key().getEncoded());
    }
    if (e.chain() == null) {
      p.writeInt(-1);
    } else {
      p.writeInt(e.chain().length);
      for (Certificate c : e.chain()) p.writeRawBytes(c.getEncoded());
    }
    if (e.trusted() == null) {
      p.writeInt(0);
    } else {
      p.writeInt(1);
      p.writeRawBytes(e.trusted().getEncoded());
    }
  }

  static AndroidKeys.Entry readKeyEntry(Parcels p) throws Exception {
    Date created = new Date(p.readLong());
    int origin = p.readInt();
    int keyKind = p.readInt();
    Key key = null;
    if (keyKind != 0) {
      String alg = p.readString();
      byte[] enc = p.readRawBytes();
      key = keyKind == 1 ? new SecretKeySpec(enc, alg)
          : KeyFactory.getInstance(alg).generatePrivate(new PKCS8EncodedKeySpec(enc));
    }
    int chainLen = p.readInt();
    Certificate[] chain = null;
    CertificateFactory cf = CertificateFactory.getInstance("X.509");
    if (chainLen >= 0) {
      chain = new Certificate[chainLen];
      for (int i = 0; i < chainLen; i++) chain[i] = cf.generateCertificate(new ByteArrayInputStream(p.readRawBytes()));
    }
    Certificate trusted = p.readInt() == 0 ? null : cf.generateCertificate(new ByteArrayInputStream(p.readRawBytes()));
    return new AndroidKeys.Entry(key, chain, trusted, created, null, origin);
  }

  // ---------------------------------------------------------------- Node transaction handler

  private void onNodeTransact(int code, Parcels data, Parcels reply) {
    if (code >= ATTACH && told != null) throw new Vm.Thrown(new IllegalArgumentException("only the default process does that"));
    switch (code) {
      case BIND -> {
        Obj intent = (Obj) data.readPlatform(vm, Intents.TYPE);
        int bindFlags = data.readInt();
        serveBind(intent, bindFlags, new Client(data.readBinder(vm), data.readInt()));
        reply.writeInt(0);
      }
      case UNBIND -> {
        ServedBinding conn = served.get(new Client(data.readBinder(vm), data.readInt()));
        if (conn != null) conn.run();
        reply.writeInt(0);
      }
      case CALLBACK -> {
        int id = data.readInt();
        Bound bound = callbacks.get(id);
        if (bound != null) bound.onCallback(id, data.readInt(), data);
        reply.writeInt(0);
      }
      case START -> {
        Obj intent = (Obj) data.readPlatform(vm, Intents.TYPE);
        boolean fg = data.readInt() != 0;
        Services.of(vm).startFromRemote(intent, fg);
        reply.writeInt(0);
      }
      case STOP -> {
        Obj intent = Intents.explicit(vm.framework.context.pkg, data.readString());
        boolean ran = Services.of(vm).stopLocal(intent);
        reply.writeInt(0);
        reply.writeInt(ran ? 1 : 0);
      }
      case PROVIDER -> {
        Obj stub = ownProviderStub(data.readString());
        reply.writeInt(0);
        reply.writeBinder(stub);
      }
      case BROADCAST -> {
        Obj intent = (Obj) data.readPlatform(vm, Intents.TYPE);
        String permission = data.readString();
        boolean shell = data.readInt() != 0;
        int senderUid = data.readInt();
        String senderPkg = data.readString();
        boolean manifestOnly = data.readInt() != 0;
        int u = senderPkg == null ? uid() : senderUid;
        String pkg = senderPkg == null ? vm.framework.context.pkg : senderPkg;
        vm.framework.loopers.postMain(() -> Broadcasts.of(vm).receiveRemote(intent, permission, shell, u, pkg, manifestOnly));
        reply.writeInt(0);
      }
      case RUNNING -> {
        String[] names = data.readStrings(vm);
        int[] pids = data.readInts(vm);
        int[] imps = data.readInts(vm);
        if (names != null && pids != null && imps != null) updateRunningList(names, pids, imps);
        reply.writeInt(0);
      }
      case PERMISSIONS -> {
        String[] granted = data.readStrings(vm);
        List<String> names = granted == null ? List.of() : Arrays.asList(granted);
        Permissions permissions = vm.framework.context.permissions;
        if (!permissions.granted().equals(names)) {
          permissions.setGranted(names);
          if (told == null) permissionsChanged();
        }
        reply.writeInt(0);
      }
      case POLICY -> {
        String policy = data.readString();
        if (told != null) vm.framework.loopers.postMain(() -> vm.framework.prompts.follow(policy));
        reply.writeInt(0);
      }
      case NOTIFICATIONS -> {
        String from = data.readString();
        NotifChange c = NotifChange.read(vm, data);
        vm.framework.loopers.postMain(() -> {
          synchronized (notifLock) {
            if (told == null) {
              recordHubNotif(c, from);
              applyNotifLocal(c, from);
              passOnNotif(c, from);
              ackNotif(c, from);
            } else {
              applyNotifLocal(c, from);
            }
          }
        });
        reply.writeInt(0);
      }
      case DEVICE -> {
        String[] cmd = data.readStrings(vm);
        applyDeviceCommand(cmd);
        reply.writeInt(0);
      }
      case CLIP_CHANGED -> {
        Clips.changed(vm);
        reply.writeInt(0);
      }
      case OBSERVERS -> {
        String from = data.readString();
        String uriText = data.readString();
        int notifyFlags = data.readInt();
        reply.writeInt(0);
        vm.framework.loopers.postMain(() -> {
          toldObserverUri.set(uriText);
          try {
            vm.framework.context.content.notifyFromRemote(vm, GuestUri.parse(uriText), notifyFlags);
          } finally {
            toldObserverUri.remove();
          }
          if (told == null) forwardObservers(uriText, notifyFlags, from);
        });
      }
      case JOB -> {
        Obj jobInfo = (Obj) data.readPlatform(vm, Jobs.INFO);
        String namespace = data.readString();
        Client client = new Client(data.readBinder(vm), data.readInt());
        Jobs.Triggered triggered = Jobs.Triggered.read(vm, data);
        vm.framework.loopers.postMain(() -> new ServedJob(client).start(jobInfo, namespace, triggered));
        reply.writeInt(0);
      }
      case STOP_JOB -> {
        Client client = new Client(data.readBinder(vm), data.readInt());
        int reason = data.readInt();
        vm.framework.loopers.postMain(() -> {
          ServedJob run = servedJobs.get(client);
          if (run != null) run.stop(reason);
        });
        reply.writeInt(0);
      }
      case WORK -> {
        String[] args = data.readStrings(vm);
        CompletableFuture<String> ans = new CompletableFuture<>();
        vm.framework.loopers.postMain(() -> {
          try { ans.complete(runWorkLocal(args)); }
          catch (Throwable t) { ans.complete("error: " + t.getMessage()); }
        });
        String text = ans.completeOnTimeout("busy", 2, TimeUnit.SECONDS).join();
        reply.writeInt(0);
        reply.writeString(text);
      }
      case NEXT_NOTIFICATION -> {
        String name = data.readString();
        int pid = (int) Binders.call(vm, Binders.BINDER, "getCallingPid()I", null, new Object[0]);
        Other o;
        synchronized (others) { o = others.get(name); }
        if (o == null || o.pid == 0 || o.pid != pid)
          throw new Vm.Thrown(new IllegalStateException("no attached process " + name));
        NotifChange c;
        synchronized (notifLock) { c = o.snapshot.removeFirst(); }
        reply.writeInt(0);
        c.write(vm, reply);
      }
      case ATTACH -> {
        String name = data.readString();
        int childPid = data.readInt();
        Obj theirs = data.readBinder(vm);
        handleAttach(name, childPid, theirs, reply);
      }
      case PROCESS -> {
        Obj b = started(data.readString(), data.readInt() != 0);
        reply.writeInt(0);
        reply.writeBinder(b);
      }
      case ROUTE -> {
        Obj intent = (Obj) data.readPlatform(vm, Intents.TYPE);
        String perm = data.readString(), from = data.readString();
        boolean shell = data.readInt() != 0;
        vm.framework.loopers.postMain(() -> routeBroadcast(intent, perm, from, shell));
        reply.writeInt(0);
      }
      case SCREEN -> serveScreen(data, reply);
      case PICTURE_ROWS -> {
        requireHub();
        reply.writeInt(0);
        rows(reply, data.readInt());
      }
      case SCREEN_EVENT -> {
        int id = data.readInt();
        int state = data.readInt();
        boolean ended = state == 1;
        int result = ended ? data.readInt() : 0;
        Obj intent = ended && data.readInt() != 0 ? (Obj) data.readPlatform(vm, Intents.TYPE) : null;
        onHub(() -> {
          Screen s = findScreen(id);
          if (s == null) return;
          if (ended) {
            s.remoteEnded = true;
            s.result = result;
            s.resultData = intent;
            s.finish();
          } else {
            s.remoteTransparent = state == 2;
            vm.framework.dirty = true;
          }
        });
        reply.writeInt(0);
      }
      case ACTIVITY -> {
        int id = data.readInt(), request = data.readInt();
        Obj intent = (Obj) data.readPlatform(vm, Intents.TYPE);
        onHub(() -> {
          Screen from = findScreen(id);
          Launches.start(vm, from == null ? null : from.activity, intent, request);
        });
        reply.writeInt(0);
      }
      case UP -> {
        int id = data.readInt(), result = data.readInt();
        Obj answer = data.readInt() != 0 ? (Obj) data.readPlatform(vm, Intents.TYPE) : null;
        Obj intent = (Obj) data.readPlatform(vm, Intents.TYPE);
        var found = new CompletableFuture<Boolean>();
        onHub(() -> {
          try {
            Screen from = findScreen(id);
            if (from == null) return;
            from.result = result;
            from.resultData = answer;
            var to = Packages.resolve(vm, intent, Kind.ACTIVITY, 0);
            boolean up = !to.isEmpty() && Launches.up(vm, from, intent, to.get(0).info());
            if (up) from.remoteEnded = true;  // it ends by itself
            found.complete(up);
          } finally {
            found.complete(false);
          }
        });
        boolean up = said(found, 25);
        reply.writeInt(0);
        reply.writeInt(up ? 1 : 0);
      }
      case KILL -> {
        killLocal(data.readInt());
        reply.writeInt(0);
      }
      case FS_OP -> {
        reply.writeInt(0);
        files.serve(data, reply, (int) Binders.call(vm, Binders.BINDER, "getCallingPid()I", null, new Object[0]));
      }
      case KS_OP -> serveKeyStore(data, reply);
      case CLIP -> {
        if (data.readInt() != 0) Clips.set(vm, readClip(data));
        reply.writeInt(0);
        writeClip(reply, Clips.current(vm));
      }
      default -> throw new Vm.Thrown(new IllegalArgumentException("call " + code));
    }
  }

  private void handleAttach(String name, int childPid, Obj theirs, Parcels reply) {
    Other o;
    synchronized (others) { o = others.get(name); }
    if (o == null || o.jvm == null || o.jvm.pid() != childPid)
      throw new Vm.Thrown(new IllegalStateException("no matching process " + name + " was started"));
    o.pid = childPid;
    if (theirs.data instanceof ArtBinders.Proxy proxy) {
      proxy.linkHostDeath(() -> gone(o));
    }
    Deque<NotifChange> snap = o.snapshot;
    List<String[]> replay = new ArrayList<>();
    synchronized (notifLock) {
      snap.clear();
      snap.addAll(o.acks);
      o.acks.clear();
      snap.addAll(hubGroups.values());
      snap.addAll(hubChannels.values());
      snap.addAll(hubNotifs.values());
      synchronized (deviceLock) {
        replay.addAll(deviceState.values());
        replay.addAll(Bluetooth.classic(vm).devices.states());
        o.node.complete(theirs); // a later change is sent to it
      }
    }
    // Prepare running list snapshot (including this newly attached child).
    String[] nameArr;
    int[] pidArr, impArr;
    synchronized (tellingLock) {
      int defImp = Processes.localImportance(vm);
      publishedState = defImp;
      List<String> names = new ArrayList<>();
      List<Integer> pids = new ArrayList<>();
      List<Integer> imps = new ArrayList<>();
      names.add(defaultName());
      pids.add(Processes.pid());
      imps.add(defImp);
      synchronized (others) {
        for (Other each : others.values()) {
          if (each.pid == 0) continue;
          names.add(each.name);
          pids.add(each.pid);
          imps.add(each.importance);
        }
      }
      nameArr = names.toArray(String[]::new);
      pidArr = pids.stream().mapToInt(Integer::intValue).toArray();
      impArr = imps.stream().mapToInt(Integer::intValue).toArray();
      updateRunningList(nameArr, pidArr, impArr);
    }
    // Broadcast updated running list & permissions to all peers asynchronously.
    tellRunning();
    permissionsChanged();
    policyChanged();  // since it was started
    reply.writeInt(0);
    reply.writeStrings(nameArr);
    reply.writeInts(pidArr);
    reply.writeInts(impArr);
    reply.writeInt(snap.size());
    reply.writeInt(replay.size());
    for (String[] cmd : replay) reply.writeStrings(cmd);
  }

  private String runWorkLocal(String[] args) {
    if (args == null || args.length == 0) return "";
    return switch (args[0]) {
      case "jobs" -> {
        if (args.length >= 3 && args[1].equals("run")) yield Jobs.of(vm).runNow(Integer.parseInt(args[2]));
        yield Jobs.of(vm).describe();
      }
      case "services" -> Services.of(vm).describe();
      case "alarms" -> GuestAlarms.of(vm).describe();
      case "memory" -> AppCommands.memory(vm.framework, args.length < 2 ? "" : args[1]);
      default -> "";
    };
  }
}

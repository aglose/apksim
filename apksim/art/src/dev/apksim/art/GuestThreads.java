package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import java.io.Closeable;
import java.io.IOException;
import java.net.SocketException;
import java.util.*;
import java.util.concurrent.*;
import java.util.concurrent.atomic.AtomicInteger;
import java.util.concurrent.atomic.AtomicLong;
import java.util.concurrent.atomic.AtomicReference;
import java.util.concurrent.locks.LockSupport;

/** Guest Thread identities never expose a host Thread. Workers are real, daemon host threads and the
 * limit is shared by application threads, loopers and pool workers belonging to this VM. Only detached,
 * interpreted pthreads beyond their own budget are virtual. */
final class GuestThreads implements AutoCloseable {
  private static final String TIMER = "Ljava/util/Timer;";
  private static final String PARK = "Ljava/util/concurrent/locks/LockSupport;";
  static final String THREAD = "Ljava/lang/Thread;";
  // A phone's limit is far higher (tens of thousands). This one stops a runaway app from exhausting the host.
  static final int MAX_WORKERS = 512;
  // Detached pthreads are real threads up to here, so that a fan-out of them leaves slots for Java threads and loopers.
  static final int MAX_DETACHED = MAX_WORKERS / 2;
  // A parked virtual thread gives up its carrier. Bound guest stacks and live identities too.
  static final int MAX_TOTAL = 2 * MAX_WORKERS;
  private static final ThreadFactory VIRTUAL = virtualFactory();

  // Compile and run on Java 17 as well as JDKs with Thread.ofVirtual().
  private static ThreadFactory virtualFactory() {
    if (Runtime.version().feature() < 21) return null;
    try {
      var builder = Thread.class.getMethod("ofVirtual");
      return (ThreadFactory) builder.getReturnType().getMethod("factory").invoke(builder.invoke(null));
    } catch (ReflectiveOperationException | SecurityException unavailable) { return null; }
  }

  private final Vm vm;
  private final Obj main = new Obj(THREAD);
  private final Thread primary = Thread.currentThread();
  private final ThreadLocal<Obj> current = new ThreadLocal<>();
  private final AtomicInteger poolNumber = new AtomicInteger();
  private static final String GROUP = "Ljava/lang/ThreadGroup;";
  private Obj group;
  private final Map<Thread, Obj> attached = new IdentityHashMap<>();
  private final Set<Thread> live = new HashSet<>();
  private final Map<Thread, Obj> virtual = new IdentityHashMap<>(); // guarded by live
  // Guarded by live. A Timer starts its own thread outside our thread factory.
  private final Set<Timer> timers = new HashSet<>();
  private final Set<Thread> timerCalls = new HashSet<>();
  private final Set<ExecutorService> pools = Collections.newSetFromMap(new WeakHashMap<>());
  /** What holds a port of the host, guarded by pools. It closes with this guest, as a process's does, or the next could not have the port. */
  private final Set<Closeable> ports = Collections.newSetFromMap(new WeakHashMap<>());
  private final AtomicReference<Throwable> failure = new AtomicReference<>();
  private final AtomicInteger sequence = new AtomicInteger();
  private final AtomicLong ids = new AtomicLong();
  private volatile Object handler;
  volatile boolean closed;

  static final class State {
    // A guest context loader is metadata only. Never install it on a host thread.
    volatile Object loader;
    Object group;
    final long id;
    volatile int tid;
    volatile String name;
    volatile int priority = Thread.NORM_PRIORITY;
    int nice; // android.os.Process priority is independent of Java's 1..10 scale. Never renice the host.
    volatile Thread host;
    volatile Object handler;
    volatile boolean daemon;
    volatile boolean ended;
    Object target, looper;
    Map<Local, Object> locals;
    State(long id, String name) { this.id = id; this.name = name; }
  }

  GuestThreads(Vm vm) {
    this.vm = vm;
    State initial = new State(ids.incrementAndGet(), "main");
    initial.host = primary;
    main.data = initial;
  }

  Obj main() { return main; }
  boolean isMain() { return Thread.currentThread() == primary; }
  // Android starts the app looper on the process leader. HotSpot starts Java main on a
  // separate thread. Keep the kernel TID of each Linux worker for native interoperability.
  private static final boolean HOST_TIDS = System.getProperty("os.name").equals("Linux");

  static int kernelTid() {
    if (HOST_TIDS) {
      try {
        return Integer.parseInt(java.nio.file.Files.readSymbolicLink(java.nio.file.Path.of("/proc/thread-self"))
            .getFileName().toString());
      } catch (java.io.IOException | NumberFormatException ignored) {}
    }
    return 0;
  }

  int tid() {
    return tidOf(current());
  }

  int tidOf(Obj thread) {
    int pid = (int) ProcessHandle.current().pid();
    if (thread == main) return pid;
    State state = (State) thread.data;
    if (state.tid == 0) synchronized (state) {
      if (state.tid == 0 && (thread == current.get() || state.host == Thread.currentThread())) state.tid = kernelTid();
      if (state.tid == 0) {
        // A Mac's guest IDs count down from Linux's PID_MAX_LIMIT (obfuscated code writes a zero as
        // myTid() >> 22), far above macOS's process IDs. On Linux a thread nobody has an ID of yet gets
        // one above that range, as the kernel may give any in it to another. Both leave space for a CPU
        // clock's low three bits and sign bit, and a futex owner has room for them.
        int id = (HOST_TIDS ? 0x0fffffff : (1 << 22) - 1) - Math.toIntExact(state.id);
        state.tid = id <= pid ? id - 1 : id;
      }
    }
    return state.tid;
  }

  List<Obj> liveThreads() {
    List<Obj> out = new ArrayList<>();
    out.add(main);
    synchronized (live) {
      for (Thread t : live) {
        if (t instanceof Worker w && w.self.data instanceof State st && !st.ended && t.isAlive()) out.add(w.self);
      }
      for (var e : virtual.entrySet()) if (e.getKey().isAlive()) out.add(e.getValue());
    }
    synchronized (attached) {
      for (var e : attached.entrySet()) {
        if (e.getKey().isAlive() && e.getValue().data instanceof State st && !st.ended && !out.contains(e.getValue())) {
          out.add(e.getValue());
        }
      }
    }
    return out;
  }

  State findByTid(int tid) {
    if (tid <= 0) return null;
    if (tid == (int) ProcessHandle.current().pid()) return (State) main.data;
    for (Obj t : liveThreads()) {
      if (tidOf(t) == tid) return (State) t.data;
    }
    return null;
  }

  Obj current() {
    if (isMain()) return main;
    Obj self = current.get();
    if (self != null) return self;
    // A callback on an external thread (for example, a JNI attachment). Keep
    // its guest state in this VM, never in a long-lived host thread's locals.
    return attach(Thread.currentThread());
  }

  private Obj attach(Thread thread) {
    synchronized (attached) {
      Obj self = attached.get(thread);
      if (self != null) return self;
      attached.keySet().removeIf(t -> !t.isAlive());
      State state = new State(ids.incrementAndGet(), thread.getName());
      state.daemon = thread.isDaemon();
      state.host = thread;
      if (thread == Thread.currentThread()) state.tid = kernelTid();  // as in body(): before anybody else lists it
      self = new Obj(THREAD);
      self.data = state;
      attached.put(thread, self);
      return self;
    }
  }

  boolean active() { synchronized (live) { return !live.isEmpty() || !virtual.isEmpty() || !timerCalls.isEmpty(); } }
  void checkFailure() {
    Throwable t = failure.get();
    if (t instanceof RuntimeException r) throw r;
    if (t instanceof Error e) throw e;
    if (t != null) throw new Vm.Thrown(t);
  }

  void track(ExecutorService pool) {
    synchronized (pools) {
      if (closed) throw new RejectedExecutionException("guest VM has closed");
      pools.add(pool);
    }
  }

  void track(Closeable port) throws IOException {
    synchronized (pools) {
      if (!closed) { ports.add(port); return; }
    }
    port.close();
    throw new SocketException("guest VM has closed");
  }

  @Override public void close() {
    closed = true;
    ArmRuntime arm = vm.natives.started();
    if (arm != null) arm.mem.closed = true;
    vm.jit.close();
    List<ExecutorService> snapshot;
    List<Closeable> held;
    synchronized (pools) {
      snapshot = List.copyOf(pools);
      held = List.copyOf(ports);
    }
    for (Closeable port : held) {
      try { port.close(); } catch (IOException ignored) {}
    }
    for (var pool : snapshot) {
      pool.shutdownNow();
      // The JDK's cleaner has one of a single thread, and by its thread factory this guest, until shutdown() itself is called.
      pool.shutdown();
    }
    List<Thread> threads;
    synchronized (live) {
      for (Timer timer : timers) timer.cancel();
      timers.clear();
      threads = new ArrayList<>(live);
      threads.addAll(virtual.keySet());
      threads.addAll(timerCalls);
    }
    for (Thread thread : threads) thread.interrupt();
    // Let interrupted calls unwind before closing per-VM resources. A blocked native
    // call or a guest lock cycle must not prevent the host from shutting down.
    long deadline = System.nanoTime() + TimeUnit.SECONDS.toNanos(1);
    for (Thread thread : threads) {
      if (thread == Thread.currentThread()) continue;
      long left = deadline - System.nanoTime();
      if (left <= 0) break;
      try { TimeUnit.NANOSECONDS.timedJoin(thread, left); }
      catch (InterruptedException e) { Thread.currentThread().interrupt(); break; }
    }
    if (vm.instrumentation != null) Descriptors.of(vm).closeTestFiles();
    vm.natives.detach();
    if (arm != null && arm.host != null) arm.host.close();
    ((State) main.data).locals = null;
    synchronized (attached) { attached.clear(); }
  }

  static boolean managed(Object data) {
    return data instanceof State || data instanceof Local || data instanceof Group;
  }

  static boolean handles(String type) {
    return type.equals(TIMER) || type.equals(PARK) || type.equals(THREAD) || type.equals(GROUP) || type.equals("Ljava/lang/ThreadLocal;")
        || type.equals("Ljava/lang/InheritableThreadLocal;");
  }

  /** A worker's host thread knows its guest identity. */
  private static class Worker extends Thread {
    final Obj self;
    boolean detached; // counts towards MAX_DETACHED, guarded by live
    Worker(Obj self, Runnable body, String name) { super(body, name); this.self = self; }
  }

  /** The host thread to give to the library, e.g. what a guest ThreadFactory returned to a pool. */
  Thread host(Obj self) {
    State state = (State) self.data;
    synchronized (state) {
      return state.host != null ? state.host : worker(self, () -> vm.call(self, "run", "()V"));
    }
  }

  /** The thread's host, once started. */
  Thread running(Obj self) { return ((State) self.data).host; }

  /** Called on the worker itself when allocating its ARM CPU. */
  boolean virtualWorker() {
    Thread host = Thread.currentThread();
    if (host instanceof Worker) return false;
    synchronized (live) { return virtual.containsKey(host); }
  }

  Obj guest(Thread host) {
    if (host == primary) return main;
    if (host instanceof Worker w) return w.self;
    if (host == Thread.currentThread()) return current();
    synchronized (live) {
      Obj peer = virtual.get(host);
      if (peer != null) return peer;
    }
    return attach(host);
  }

  /** Executors.defaultThreadFactory(): guest threads named and flagged as Android's. */
  ThreadFactory factory() {
    int pool = poolNumber.incrementAndGet();
    AtomicInteger count = new AtomicInteger();
    return task -> {
      Obj thread = new Obj(THREAD);
      State state = init(thread, "pool-" + pool + "-thread-" + count.incrementAndGet(), null);
      state.daemon = false;
      state.priority = Thread.NORM_PRIORITY;
      return worker(thread, task);
    };
  }

  /** A service worker belongs to the VM. Its first caller is not its parent, and init() could
   * run the caller's InheritableThreadLocal.childValue while a service lock is held. */
  Thread serviceWorker(String name, Runnable task) {
    Obj thread = new Obj(THREAD);
    thread.data = new State(ids.incrementAndGet(), name);
    return worker(thread, task);
  }

  /** An unsupported call inside a pool or another callback the library would keep to itself. */

  /** Library threads (Timer, ForkJoinPool) run guest code without a guest worker around them. */
  void uncaught(Thread thread, Throwable t) { report(guest(thread), t); }

  /** The calling thread, one that native code made, ends with an exception. */
  void died(Throwable t) { report(current(), t); }

  State init(Obj self, String name, Object target) {
    State state = new State(ids.incrementAndGet(), name == null ? "Thread-" + sequence.incrementAndGet() : name);
    state.target = target;
    State parent = (State) current().data;
    state.priority = parent.priority;
    state.nice = parent.nice;
    state.daemon = parent.daemon;
    state.group = parent.group;
    // InheritableThreadLocal captures values at construction, even when a different
    // thread later calls start(). Never install guest callbacks in host thread locals.
    if (parent.locals != null) {
      for (var item : new IdentityHashMap<>(parent.locals).entrySet()) {
        Local key = item.getKey();
        if (key.inherit) {
          Object child = vm.call(key.peer, "childValue", "(Ljava/lang/Object;)Ljava/lang/Object;", item.getValue());
          if (state.locals == null) state.locals = new WeakHashMap<>();
          state.locals.put(key, child);
        }
      }
    }
    self.data = state;
    return state;
  }

  private void report(Obj self, Throwable t) {
    if (closed) return;
    try { t = vm.bridge.toGuest(t); } catch (Error engine) { t = engine; }
    Object callback = ((State) self.data).handler;
    if (callback == null) callback = handler;
    if (callback != null && t instanceof Vm.Thrown thrown) {
      try {
        vm.call(callback, "uncaughtException", "(Ljava/lang/Thread;Ljava/lang/Throwable;)V", self, thrown.value);
        return;
      } catch (Throwable e) {
        t = e;
      }
    }
    fail(t);
  }

  /** What ends the app when its main thread does not come to ask, or null. */
  volatile java.util.function.Consumer<Throwable> fatal;

  void fail(Throwable t) {
    if (closed || !failure.compareAndSet(null, t)) return;
    vm.wakeMain();
    java.util.function.Consumer<Throwable> end = fatal;
    if (end == null) return;
    Thread watch = new Thread(() -> {
      try { Thread.sleep(500); } catch (InterruptedException e) { return; }
      if (!closed) end.accept(t);
    }, "apksim-art-failure");
    watch.setDaemon(true);
    watch.start();
  }

  private Runnable body(Obj self, State state, Runnable task) {
    return () -> {
      current.set(self);
      Thread host = Thread.currentThread();
      boolean pooled;
      synchronized (live) { pooled = host instanceof Worker && !live.contains(host); }
      // A library pool starts its threads without Worker.start(). They have a number and a /proc folder too.
      if (pooled) {
        tidOf(self);  // its own, before anybody lists it: on Linux only the thread itself can ask for the kernel's
        synchronized (attached) { attached.put(host, self); }
      }
      try { task.run(); }
      catch (Throwable t) { report(self, t); }
      finally {
        state.target = null;
        state.locals = null;
        try { vm.natives.detach(); }
        finally {
          // Native thread destructors can still use EGL. Drop both bindings before join returns.
          vm.framework.graphics.egl.releaseThread();
          vm.framework.graphics.legacyEgl.releaseThread();
          current.remove();
          synchronized (live) {
            if (Thread.currentThread() instanceof Worker) live.remove(Thread.currentThread());
            else virtual.remove(Thread.currentThread());
          }
          if (pooled) synchronized (attached) { attached.remove(host); }
          ended(self, state);
        }
      }
    };
  }

  private boolean full(boolean platform) {
    int workers = live.size() + timers.size();
    return (platform && workers >= MAX_WORKERS) || workers + virtual.size() >= MAX_TOTAL;
  }

  /** Under the lock of live. */
  private boolean detachedFits() {
    int detached = 0;
    for (Thread t : live) if (t instanceof Worker w && w.detached) detached++;
    return detached < MAX_DETACHED && !full(true);
  }

  /** Only interpreted, detached pthreads: native execution always needs a stable OS thread. These get one too while there
   * is room, as a render thread (native_app_glue's, for example) is detached. The rest are virtual. */
  void startDetached(Obj self, Runnable task) {
    synchronized (live) {
      if (VIRTUAL == null || detachedFits()) {
        Worker thread = (Worker) worker(self, task);
        thread.detached = true;
        thread.start();
        return;
      }
    }
    State state = (State) self.data;
    // Pick a portable TID before starting. A carrier's kernel TID can change at every park.
    tidOf(self);
    Thread thread = VIRTUAL.newThread(body(self, state, task));
    thread.setName("apksim-art-pthread-" + sequence.incrementAndGet());
    synchronized (state) {
      if (state.host != null) throw new IllegalThreadStateException();
      state.host = thread;
    }
    synchronized (live) {
      if (closed) throw new RejectedExecutionException("guest VM has closed");
      if (full(false)) throw new RejectedExecutionException("too many guest threads");
      virtual.put(thread, self);
      try { thread.start(); }
      catch (Throwable t) { virtual.remove(thread); throw t; }
    }
  }

  /** Executor workers go through the same reservation at start, including guest ThreadFactory results. */
  Thread worker(Obj self, Runnable task) {
    State state = (State) self.data;
    synchronized (state) {
      if (state.host != null) throw new IllegalThreadStateException();
      Thread host = new Worker(self, body(self, state, task), "apksim-art-worker-" + sequence.incrementAndGet()) {
        @Override public synchronized void start() {
          synchronized (live) {
            if (closed) throw new RejectedExecutionException("guest VM has closed");
            if (full(true)) throw new OutOfMemoryError("pthread_create failed: apksim runs at most " + MAX_WORKERS + " app threads");
            if (getState() != Thread.State.NEW) throw new IllegalThreadStateException();
            live.add(this);
            try { super.start(); }
            catch (Throwable t) { live.remove(this); throw t; }
          }
        }
      };
      host.setDaemon(true);
      state.host = host;
      return host;
    }
  }

  /**
   * A thread that ends wakes whoever waits on its Thread object (Thread.join's documentation). The host does so for its
   * own object only, and its thread still counts as alive here.
   */
  private void ended(Obj self, State state) {
    state.ended = true;
    // Without a monitor nobody waits. Who makes one from here on sees that the thread has ended.
    if (self.monitor == null) return;
    vm.monitors.enter(self);
    try { self.monitor.changed().signalAll(); }
    finally { vm.monitors.exit(self); }
  }

  private static boolean isAlive(State state) {
    Thread host = state.host;
    return host != null && !state.ended && host.isAlive();
  }

  // Keep the guest key weak, using this identity-only peer. A subclass of
  // ThreadLocal may override equals and hashCode. Storage must never call either.
  private static final class Local {
    final Obj peer;
    final boolean inherit;
    final Object supplier; // of ThreadLocal.withInitial
    Local(Obj peer, boolean inherit, Object supplier) { this.peer = peer; this.inherit = inherit; this.supplier = supplier; }
  }

  // A task can already have left the JDK queue when cancel() runs. Admit its callback
  // under the same lock as shutdown, or let shutdown interrupt and join it.
  boolean enterTimer() {
    synchronized (live) {
      if (closed) return false;
      timerCalls.add(Thread.currentThread());
      return true;
    }
  }

  void leaveTimer() {
    synchronized (live) { timerCalls.remove(Thread.currentThread()); }
  }

  private TimerTask task(Object[] args) { return (TimerTask) vm.bridge.toHost(args[0], TimerTask.class); }
  private Date date(Object[] args) { return (Date) vm.bridge.toHost(args[1], Date.class); }

  private Object timer(Obj self, String key, Object[] args) {
    if (key.startsWith("<init>")) {
      synchronized (live) {
        if (closed) throw new RejectedExecutionException("guest VM has closed");
        if (full(true)) throw new OutOfMemoryError("too many guest threads");
        String name = key.startsWith("<init>(Ljava/lang/String;") ? (String) args[0]
            : "apksim-art-timer-" + sequence.incrementAndGet();
        Timer timer = new Timer(name, true);
        // The JDK owns this thread. Bind failures to this guest even in a test worker
        // with no process-wide handler. Epoch zero precedes any guest schedule.
        timer.schedule(new TimerTask() {
          @Override public void run() {
            Thread.currentThread().setUncaughtExceptionHandler(GuestThreads.this::uncaught);
          }
        }, new Date(0));
        timers.add(timer);
        self.data = timer;
      }
      return null;
    }
    Timer timer = (Timer) self.data;
    if (key.equals("cancel()V")) {
      timer.cancel();
      synchronized (live) { timers.remove(timer); }
      return null;
    }
    if (key.equals("purge()I")) return timer.purge();
    switch (key) {
      case "schedule(Ljava/util/TimerTask;J)V" -> timer.schedule(task(args), (long) args[1]);
      case "schedule(Ljava/util/TimerTask;JJ)V" -> timer.schedule(task(args), (long) args[1], (long) args[2]);
      case "scheduleAtFixedRate(Ljava/util/TimerTask;JJ)V" -> timer.scheduleAtFixedRate(task(args), (long) args[1], (long) args[2]);
      case "schedule(Ljava/util/TimerTask;Ljava/util/Date;)V" -> timer.schedule(task(args), date(args));
      case "schedule(Ljava/util/TimerTask;Ljava/util/Date;J)V" -> timer.schedule(task(args), date(args), (long) args[2]);
      case "scheduleAtFixedRate(Ljava/util/TimerTask;Ljava/util/Date;J)V" -> timer.scheduleAtFixedRate(task(args), date(args), (long) args[2]);
      default -> throw new UnsupportedOperationException(TIMER + "." + key);
    }
    return null;
  }

  Object invoke(String owner, Object receiver, String key, Object[] args) {
    if (owner.equals(TIMER)) return timer((Obj) receiver, key, args);
    if (owner.equals(PARK)) {
      // Coroutine workers clear the shutdown interrupt and immediately park again.
      // Stop before re-entering the host wait once this VM has been discarded.
      if (closed && key.startsWith("park")) throw new UnsupportedOperationException("guest VM has closed");
      // Guest threads have one host thread each. Never give the guest a host Thread or blocker.
      switch (key) {
        case "unpark(Ljava/lang/Thread;)V":
          if (args[0] != null) LockSupport.unpark(((State) ((Obj) args[0]).data).host);
          break;
        case "getBlocker(Ljava/lang/Thread;)Ljava/lang/Object;": return LockSupport.getBlocker(((State) ((Obj) Objects.requireNonNull(args[0])).data).host);
        case "park()V": LockSupport.park(); break;
        case "park(Ljava/lang/Object;)V": LockSupport.park(args[0]); break;
        case "parkNanos(J)V": LockSupport.parkNanos((long) args[0]); break;
        case "parkNanos(Ljava/lang/Object;J)V": LockSupport.parkNanos(args[0], (long) args[1]); break;
        case "parkUntil(J)V": LockSupport.parkUntil((long) args[0]); break;
        case "parkUntil(Ljava/lang/Object;J)V": LockSupport.parkUntil(args[0], (long) args[1]); break;
        default: throw new UnsupportedOperationException(owner + "." + key);
      }
      return null;
    }
    if (owner.equals(THREAD)) return invokeThread((Obj) receiver, key, args);
    if (owner.equals("Ljava/lang/ThreadLocal;") || owner.equals("Ljava/lang/InheritableThreadLocal;")) {
      if (receiver == null && key.equals("withInitial(Ljava/util/function/Supplier;)Ljava/lang/ThreadLocal;")) {
        Obj made = new Obj("Ljava/lang/ThreadLocal;");
        made.data = new Local(made, false, Objects.requireNonNull(args[0]));
        return made;
      }
      Obj obj = (Obj) receiver;
      State self = (State) current().data;
      Local local = (Local) obj.data;
      switch (key) {
        case "<init>()V": obj.data = new Local(obj, owner.contains("Inheritable"), null); return null;
        case "initialValue()Ljava/lang/Object;": return local.supplier == null ? null : vm.call(local.supplier, "get", "()Ljava/lang/Object;");
        case "childValue(Ljava/lang/Object;)Ljava/lang/Object;": return args[0];
        case "get()Ljava/lang/Object;":
          if (self.locals == null) self.locals = new WeakHashMap<>();
          if (!self.locals.containsKey(local)) self.locals.put(local, vm.call(obj, "initialValue", "()Ljava/lang/Object;"));
          return self.locals.get(local);
        case "remove()V":
          if (self.locals != null) self.locals.remove(local);
          return null;
        case "set(Ljava/lang/Object;)V":
          if (self.locals == null) self.locals = new WeakHashMap<>();
          self.locals.put(local, args[0]);
          return null;
        default: throw new UnsupportedOperationException(owner + "." + key);
      }
    }
    return threadGroup((Obj) receiver, key, args);
  }

  private static final class Group {
    final String name;
    final Obj parent;
    int maxPriority = Thread.MAX_PRIORITY;
    boolean daemon;
    Group(String name, Obj parent) { this.name = name; this.parent = parent; }
  }

  private synchronized Obj mainGroup() {
    if (group == null) {
      Obj system = new Obj(GROUP);
      system.data = new Group("system", null);
      group = new Obj(GROUP);
      group.data = new Group("main", system);
    }
    return group;
  }

  private Object groupOf(State state) { return state.group == null ? mainGroup() : state.group; }

  /** What every thread of the app is doing, for a run that did not finish. */
  void dump(java.io.PrintStream out) {
    for (Obj t : alive(null)) {
      StackTraceElement[] trace = (StackTraceElement[]) vm.stackTrace(t);
      if (trace.length == 0) continue;
      out.println("\"" + ((State) t.data).name + "\"");
      for (StackTraceElement e : trace) out.println("\tat " + e);
    }
  }

  /**
   * JUnit's FailOnTimeout interrupts the thread of a test that ran out of time and leaves it. One that ignores
   * interrupts for 10 s more ends the process on the default engine. This says where it is, or null if none is left.
   */
  String stuckTimeoutThread() {
    List<Thread> snapshot;
    synchronized (live) { snapshot = List.copyOf(live); }
    for (Thread t : snapshot) {
      if (!(t instanceof Worker w && w.self.data instanceof State state && "Time-limited test".equals(state.name))) continue;
      try {
        for (int second = 0; second < 10 && t.isAlive(); second++) {
          t.interrupt();
          t.join(1000);
        }
      } catch (InterruptedException e) {
        Thread.currentThread().interrupt();
        return null;
      }
      if (!t.isAlive()) continue;
      StringBuilder b = new StringBuilder("[apksim] test still running 10 s after its timeout, ignoring interrupts; "
          + "ending the process (on a device its thread would be abandoned). It is at:\n");
      for (StackTraceElement f : (StackTraceElement[]) vm.stackTrace(w.self)) b.append("\tat ").append(f).append('\n');
      return b.toString();
    }
    return null;
  }

  private List<Obj> alive(Object wanted) {
    List<Obj> found = new ArrayList<>();
    if (wanted == null || groupOf((State) main.data) == wanted) found.add(main);
    synchronized (live) {
      for (Thread t : live) if (t instanceof Worker w && (wanted == null || groupOf((State) w.self.data) == wanted)) found.add(w.self);
      for (Obj self : virtual.values()) if (wanted == null || groupOf((State) self.data) == wanted) found.add(self);
    }
    synchronized (attached) {  // a pool's (body)
      for (Thread t : attached.keySet()) if (t instanceof Worker w && (wanted == null || groupOf((State) w.self.data) == wanted)) found.add(w.self);
    }
    return found;
  }

  /** The groups below one that have a thread running in them or below them, as Android counts them. */
  private List<Obj> groups(Obj top) {
    List<Obj> found = new ArrayList<>();
    for (Obj t : alive(null)) {
      List<Obj> line = new ArrayList<>();
      for (Obj o = (Obj) groupOf((State) t.data); o != null && o != top; o = ((Group) o.data).parent) line.add(0, o);
      Obj highest = line.isEmpty() ? null : ((Group) line.get(0).data).parent;
      if (highest == top) for (Obj o : line) if (!found.contains(o)) found.add(o);
    }
    return found;
  }

  private Object threadGroup(Obj self, String key, Object[] a) {
    switch (key) {
      case "<init>(Ljava/lang/String;)V": self.data = new Group((String) a[0], (Obj) groupOf((State) current().data)); return null;
      case "<init>(Ljava/lang/ThreadGroup;Ljava/lang/String;)V": self.data = new Group((String) a[1], (Obj) Objects.requireNonNull(a[0])); return null;
    }
    if (self == null || !(self.data instanceof Group g)) throw new UnsupportedOperationException(GROUP + "." + key);
    switch (key) {
      case "getName()Ljava/lang/String;": return g.name;
      case "getParent()Ljava/lang/ThreadGroup;": return g.parent;
      case "getMaxPriority()I": return g.maxPriority;
      case "setMaxPriority(I)V": g.maxPriority = (int) a[0]; return null;
      case "isDaemon()Z": return g.daemon ? 1 : 0;
      case "setDaemon(Z)V": g.daemon = (int) a[0] != 0; return null;
      case "checkAccess()V": return null;
      case "activeCount()I": return alive(self).size();
      case "activeGroupCount()I": return groups(self).size();
      case "enumerate([Ljava/lang/ThreadGroup;)I": case "enumerate([Ljava/lang/ThreadGroup;Z)I":
        Object[] places = (Object[]) a[0];
        List<Obj> groups = groups(self);
        if (a.length > 1 && (int) a[1] == 0) groups.removeIf(o -> ((Group) o.data).parent != self);
        for (int i = 0; i < Math.min(groups.size(), places.length); i++) places[i] = groups.get(i);
        return Math.min(groups.size(), places.length);
      case "parentOf(Ljava/lang/ThreadGroup;)Z":
        for (Obj o = (Obj) a[0]; o != null; o = ((Group) o.data).parent) if (o == self) return 1;
        return 0;
      case "isDestroyed()Z": return 0; // Android destroys none
      case "destroy()V": return null;
      case "enumerate([Ljava/lang/Thread;)I": case "enumerate([Ljava/lang/Thread;Z)I":
        Object[] target = (Object[]) a[0];
        List<Obj> threads = alive(self);
        int count = Math.min(threads.size(), target.length);
        for (int i = 0; i < count; i++) target[i] = threads.get(i);
        return count;
      case "uncaughtException(Ljava/lang/Thread;Ljava/lang/Throwable;)V": report((Obj) a[0], new Vm.Thrown(a[1])); return null;
      default: throw new UnsupportedOperationException(GROUP + "." + key);
    }
  }

  Object invokeThread(Obj self, String key, Object[] a) {
    try {
      switch (key) {
        case "currentThread()Ljava/lang/Thread;": return current();
        case "holdsLock(Ljava/lang/Object;)Z": return vm.monitors.holds(Objects.requireNonNull(Interpreter.identity(a[0]))) ? 1 : 0;
        case "interrupted()Z": return Thread.interrupted() ? 1 : 0;
        case "sleep(J)V": Thread.sleep((long) a[0]); return null;
        case "sleep(JI)V": Thread.sleep((long) a[0], (int) a[1]); return null;
        case "sleep(Ljava/time/Duration;)V":
          // Thread.sleep(Duration) arrived after the interpreter's minimum JDK.
          if (a[0] == null) throw new Vm.Thrown(new NullPointerException());
          long ns = TimeUnit.NANOSECONDS.convert((java.time.Duration) a[0]);
          if (ns >= 0) Thread.sleep(ns / 1_000_000, (int) (ns % 1_000_000));
          return null;
        case "yield()V": Thread.yield(); return null;
        case "getDefaultUncaughtExceptionHandler()Ljava/lang/Thread$UncaughtExceptionHandler;": return handler;
        case "setDefaultUncaughtExceptionHandler(Ljava/lang/Thread$UncaughtExceptionHandler;)V": handler = a[0]; return null;
        case "<init>()V": init(self, null, null); return null;
        case "<init>(Ljava/lang/String;)V": init(self, (String) Objects.requireNonNull(a[0]), null); return null;
        case "<init>(Ljava/lang/Runnable;)V": init(self, null, a[0]); return null;
        case "<init>(Ljava/lang/Runnable;Ljava/lang/String;)V": init(self, (String) Objects.requireNonNull(a[1]), a[0]); return null;
        case "<init>(Ljava/lang/ThreadGroup;Ljava/lang/Runnable;Ljava/lang/String;JZ)V":
        case "<init>(Ljava/lang/ThreadGroup;Ljava/lang/Runnable;Ljava/lang/String;J)V":
        case "<init>(Ljava/lang/ThreadGroup;Ljava/lang/Runnable;Ljava/lang/String;)V":
          State grouped = init(self, (String) Objects.requireNonNull(a[2]), a[1]);
          if (a[0] != null) grouped.group = a[0];
          return null;
        case "<init>(Ljava/lang/ThreadGroup;Ljava/lang/Runnable;)V":
          State anonymous = init(self, null, a[1]);
          if (a[0] != null) anonymous.group = a[0];
          return null;
        case "<init>(Ljava/lang/ThreadGroup;Ljava/lang/String;)V":
          State named = init(self, (String) Objects.requireNonNull(a[1]), null);
          if (a[0] != null) named.group = a[0];
          return null;
        case "onSpinWait()V": Thread.onSpinWait(); return null;
        case "activeCount()I": return alive(groupOf((State) current().data)).size();
        case "getAllStackTraces()Ljava/util/Map;": {
          Map<Object, Object> traces = new HashMap<>();
          for (Obj t : alive(null)) traces.put(t, vm.call(t, "getStackTrace", "()[Ljava/lang/StackTraceElement;"));
          return traces;
        }
        case "dumpStack()V": vm.system.err.println("java.lang.Exception: Stack trace"); return null;
      }
      if (self == null || !(self.data instanceof State state)) throw new UnsupportedOperationException(THREAD + "." + key);
      Thread thread = state.host;
      switch (key) {
        case "setContextClassLoader(Ljava/lang/ClassLoader;)V": state.loader = a[0]; return null;
        case "getContextClassLoader()Ljava/lang/ClassLoader;": return state.loader == null ? vm.loaders.app() : state.loader;
        case "getName()Ljava/lang/String;": return state.name;
        case "setName(Ljava/lang/String;)V": state.name = (String) Objects.requireNonNull(a[0]); return null;
        case "getId()J": case "threadId()J": return state.id;
        case "isVirtual()Z": return 0;
        case "checkAccess()V": return null;
        case "getThreadGroup()Ljava/lang/ThreadGroup;": return thread != null && !isAlive(state) ? null : groupOf(state);
        case "getStackTrace()[Ljava/lang/StackTraceElement;": return vm.stackTrace(self);
        case "getState()Ljava/lang/Thread$State;": return thread == null ? Thread.State.NEW : state.ended ? Thread.State.TERMINATED : thread.getState();
        case "isAlive()Z": return isAlive(state) ? 1 : 0;
        case "isDaemon()Z": return state.daemon ? 1 : 0;
        case "setDaemon(Z)V":
          if (isAlive(state)) throw new IllegalThreadStateException();
          state.daemon = (int) a[0] != 0;
          return null;
        case "isInterrupted()Z": return thread != null && thread.isInterrupted() ? 1 : 0;
        case "interrupt()V": if (thread != null) thread.interrupt(); return null;
        case "getPriority()I": return state.priority;
        case "setPriority(I)V":
          if ((int) a[0] < 1 || (int) a[0] > 10) throw new IllegalArgumentException();
          state.priority = (int) a[0];
          return null;
        case "setUncaughtExceptionHandler(Ljava/lang/Thread$UncaughtExceptionHandler;)V": state.handler = a[0]; return null;
        case "getUncaughtExceptionHandler()Ljava/lang/Thread$UncaughtExceptionHandler;": return state.handler != null ? state.handler : thread != null && !isAlive(state) ? null : groupOf(state);
        case "join()V": if (thread != null) thread.join(); return null;
        case "join(J)V": if (thread != null) thread.join((long) a[0]); return null;
        case "join(JI)V": if (thread != null) thread.join((long) a[0], (int) a[1]); return null;
        case "start()V": worker(self, () -> vm.call(self, "run", "()V")).start(); return null;
        case "run()V": if (state.target != null) vm.call(state.target, "run", "()V"); return null;
        default: throw new UnsupportedOperationException(THREAD + "." + key);
      }
    } catch (InterruptedException | IllegalArgumentException | RejectedExecutionException e) {
      throw new Vm.Thrown(e);
    }
  }
}

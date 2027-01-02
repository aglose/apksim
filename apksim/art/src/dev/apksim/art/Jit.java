package dev.apksim.art;

import java.util.Collection;
import java.util.Collections;
import java.util.HashMap;
import java.util.HashSet;
import java.util.Map;
import java.util.Set;
import java.util.concurrent.ConcurrentLinkedQueue;
import java.util.concurrent.LinkedBlockingQueue;
import java.util.concurrent.atomic.AtomicInteger;
import java.util.concurrent.atomic.AtomicLong;

/**
 * Decides which DEX methods get compiled and does so on its own thread. The interpreter runs everything first: most
 * code of an app runs once, and a JVM class costs more memory than the DEX code it comes from.
 */
final class Jit {
  /** Instructions a method executes before it is worth compiling. 0 with -Dapksim.art.jit=false: never. */
  static final long THRESHOLD = Boolean.parseBoolean(System.getProperty("apksim.art.jit", "true"))
      ? Long.getLong("apksim.art.jitThreshold", 3000) : Long.MAX_VALUE;
  /**
   * The same from the first touch or key on. Compiling costs a launch more than it saves, as most of what runs then never
   * runs again, and an app that nobody touches needs no memory for it. Afterwards a scroll is what somebody waits for.
   */
  static final long USED = Math.min(THRESHOLD, Long.getLong("apksim.art.jitUsed", 2000));
  private static final boolean TRACE = Boolean.getBoolean("apksim.art.jitTrace");
  /** Checks want failures in the open and no races with a compiler thread. */
  private static final boolean SYNC = Boolean.getBoolean("apksim.art.jitSync");

  /** Code entered at one loop header. Without code: requested, or not possible. */
  record Osr(int pc, CallCode code, Osr next) {}

  private final Vm vm;
  private final LinkedBlockingQueue<Runnable> queue = new LinkedBlockingQueue<>();
  /** Methods that ran a while during the launch, compiled when nothing else is waiting. */
  private final ConcurrentLinkedQueue<DexMethod> later = new ConcurrentLinkedQueue<>();
  private volatile boolean used;
  private Thread[] threads;
  private final AtomicInteger methods = new AtomicInteger(), failed = new AtomicInteger();
  private final AtomicLong bytes = new AtomicLong(), nanos = new AtomicLong();

  Jit(Vm vm) { this.vm = vm; }

  CallCode adapt(CallTarget t) {
    synchronized (t) {
      if (t.entry != null) return t.entry;
      t.prepare();
      CallShapes.Shape shape = CallShapes.of(t.key(), t.receiver());
      if (shape == null) throw new IllegalArgumentException("too many arguments for compiled code: " + t);
      return t.entry = CallShapes.adapter(shape, t, vm);
    }
  }

  void hot(DexMethod m) {
    if (m.limit < 0) { ((DexMethod.Observed) m).left(); return; }
    synchronized (m) {
      if (m.limit == Long.MAX_VALUE) return;
      if (!used && m.count <= THRESHOLD) {
        m.limit = THRESHOLD;
        later.add(m);
        return;
      }
      m.limit = Long.MAX_VALUE;
    }
    request(() -> compile(m, -1));
  }

  /** Makes the direct code of a call to the library, which until then goes the general way. */
  void host(MethodLink link, Object receiver) {
    request(() -> {
      try { link.host(receiver); }
      catch (RuntimeException | LinkageError e) {
        if (SYNC) throw e;
        failed.incrementAndGet(); // the call keeps going the general way
        if (TRACE) e.printStackTrace();
      }
    });
  }

  /** In a test run: the calls that have direct code. */
  private final Set<MethodLink> hosted = Collections.newSetFromMap(new java.util.concurrent.ConcurrentHashMap<>());

  /** Notes a call that is about to get direct code. False when a mock has to be asked first. */
  boolean hosts(MethodLink link) {
    if (vm.instrumentation == null) return true;
    hosted.add(link);
    return !vm.mocks.asks(link.key);
  }

  /** Mocks may answer more calls than before: those lose their direct code. A link's lock orders this with host. */
  void unhost() {
    for (MethodLink link : hosted) if (vm.mocks.asks(link.key)) { hosted.remove(link); link.unhost(); }
  }

  /** Somebody uses the app. A test has a guest of its own and is soon over. */
  void used() {
    if (used || vm.instrumentation != null) return;
    used = true;
    if (later.isEmpty()) return;
    start();
    for (int i = 0; i < threads.length; i++) queue.add(IDLE); // wakes a compiler thread that waits
  }

  private static final Runnable IDLE = () -> {};

  /** The next method that a launch left behind, unless it was compiled meanwhile. */
  private Runnable left() {
    if (!used) return null;
    for (DexMethod m; (m = later.poll()) != null; ) synchronized (m) {
      if (m.limit == Long.MAX_VALUE) continue;
      m.limit = Long.MAX_VALUE;
      DexMethod next = m;
      return () -> compile(next, -1);
    }
    return null;
  }

  /** Code that can take over an interpreted invocation which is about to run the loop header at pc. */
  CallCode osr(DexMethod m, int pc) {
    if (THRESHOLD == Long.MAX_VALUE || m.limit < 0) return null;
    synchronized (m) {
      for (Osr o = m.osr; o != null; o = o.next) if (o.pc == pc) return o.code;
      m.osr = new Osr(pc, null, m.osr);
    }
    request(() -> compile(m, pc));
    return null;
  }

  private void request(Runnable r) {
    if (SYNC) { r.run(); return; }
    start();
    queue.add(r);
  }

  private void start() {
    synchronized (queue) {
      if (threads == null) {
        int count = Math.min(2, Math.max(1, Runtime.getRuntime().availableProcessors() / 2));
        threads = new Thread[count];
        for (int i = 0; i < count; i++) {
          Thread t = new Thread(this::work, count == 1 ? "apksim-art-compiler" : "apksim-art-compiler-" + (i + 1));
          t.setDaemon(true);
          t.start();
          threads[i] = t;
        }
      }
    }
  }

  private void work() {
    try {
      while (!vm.threads.closed) {
        Runnable r = queue.poll();
        if (r == null) r = left();
        if (r == null) r = queue.take();
        r.run();
      }
    } catch (InterruptedException e) {
      // Closed.
    }
  }

  void close() {
    synchronized (queue) {
      if (threads != null) for (Thread t : threads) t.interrupt();
    }
  }

  // The class being defined takes its constants from here in its initializer, on the defining thread.
  private static final ThreadLocal<Object[]> HANDOFF = new ThreadLocal<>();

  static Object[] take() {
    Object[] constants = HANDOFF.get();
    HANDOFF.remove();
    return constants;
  }

  /** osr: the loop header to enter at, or -1. */
  private void compile(DexMethod m, int osr) {
    long start = System.nanoTime();
    CallCode code;
    JitMethod compiler;
    try {
      compiler = JitMethod.of(vm, m, osr);
      byte[] file = compiler.file();
      HANDOFF.set(compiler.constants());
      code = CallShapes.instance(file);
      code.vm = vm;
      if (osr < 0 || !compiler.inlined().isEmpty()) vm.stack.compiled(code.getClass(), osr < 0 ? m : null, compiler.inlined());
      bytes.addAndGet(file.length);
      methods.incrementAndGet();
      if (TRACE) System.err.printf("[jit] %s = %s%s %d units, %d bytes, %.2f ms%n", code.getClass().getName(), m, osr < 0 ? "" : " at " + osr,
          m.insns().length - 1, file.length, (System.nanoTime() - start) / 1e6);
    } catch (RuntimeException | LinkageError e) {
      // Whatever a compile fails with, the method stays interpreted and the compiler thread goes on.
      if (SYNC && !(e instanceof JitMethod.Unsupported) && !(e instanceof IllegalStateException)) throw e;
      failed.incrementAndGet();
      if (TRACE) System.err.println("[jit] " + m + " stays interpreted: " + e.getMessage());
      return;
    } finally {
      nanos.addAndGet(System.nanoTime() - start);
    }
    if (vm.instrumentation == null) { install(m, osr, code); return; }
    synchronized (takers) { // until the code is in place, or replaced() could miss it
      // Code of a method that was mocked meanwhile must not go on in its callers.
      for (DexMethod d : compiler.taken()) if (d.advised != null) {
        synchronized (m) { again(m); }
        return;
      }
      for (DexMethod d : compiler.taken()) takers.computeIfAbsent(d, k -> new HashSet<>()).add(m);
      install(m, osr, code);
    }
  }

  /** The method is interpreted until it is hot once more. */
  private static void again(DexMethod m) {
    m.osr = null;
    m.limit = m.count + THRESHOLD;
  }

  private static void install(DexMethod m, int osr, CallCode code) {
    synchronized (m) {
      if (osr >= 0) { m.osr = new Osr(osr, code, m.osr); return; }
      if (m.advised != null) { m.own = code; return; }
      // Adapters made for callers stay valid: they reach the method through run() and invoke().
      m.compiled = code;
      m.entry = code;
    }
  }

  /** In a test run: the compiled methods that have a method's code in them. */
  private final Map<DexMethod, Set<DexMethod>> takers = new HashMap<>();

  /** A mocking library put a question ahead of these methods, or took it away. */
  void replaced(Collection<DexMethod> methods) {
    Set<DexMethod> stale = new HashSet<>();
    synchronized (takers) {
      for (DexMethod m : methods) {
        Set<DexMethod> in = takers.remove(m);
        if (in != null) stale.addAll(in);
      }
    }
    // Their own code is right: only what calls them by a copy is not. It is interpreted again, and compiled when it is hot.
    for (DexMethod m : stale) synchronized (m) {
      again(m);
      m.own = null;
      // One that is asked about keeps its question. When both were mocked at once this is still its code, copy and all.
      if (m.compiled != null && (m.advised == null || m.compiled.target != m)) m.compiled = null;
      m.prepare();
      m.entry = CallShapes.adapter(CallShapes.of(m.key, !m.isStatic()), m, vm);
    }
    for (DexMethod m : methods) synchronized (m) {
      CallShapes.Shape shape = CallShapes.of(m.key, !m.isStatic());
      m.prepare();
      CallCode code = CallShapes.adapter(shape, m, vm);
      if (m.advised != null) {
        if (m.own == null && !(m.compiled != null && m.compiled.target == m)) m.own = m.compiled;
        m.compiled = m.entry = code; // DexMethod.run asks
      } else {
        m.compiled = m.own;
        m.entry = m.own == null ? code : m.own;
        m.own = null;
      }
    }
  }

  String stats() {
    return " jitMethods=" + methods.get() + " jitFailed=" + failed.get() + " jitClassKb=" + bytes.get() / 1024 + " jitMs=" + nanos.get() / 1_000_000;
  }
}

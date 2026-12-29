package dev.apksim.art;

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
  private static final boolean TRACE = Boolean.getBoolean("apksim.art.jitTrace");
  /** Checks want failures in the open and no races with a compiler thread. */
  private static final boolean SYNC = Boolean.getBoolean("apksim.art.jitSync");

  /** Code entered at one loop header. Without code: requested, or not possible. */
  record Osr(int pc, CallCode code, Osr next) {}

  private record Request(DexMethod method, int osr) {}

  private final Vm vm;
  private final LinkedBlockingQueue<Request> queue = new LinkedBlockingQueue<>();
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
      m.limit = Long.MAX_VALUE;
    }
    request(new Request(m, -1));
  }

  /** Code that can take over an interpreted invocation which is about to run the loop header at pc. */
  CallCode osr(DexMethod m, int pc) {
    if (THRESHOLD == Long.MAX_VALUE || m.limit < 0) return null;
    synchronized (m) {
      for (Osr o = m.osr; o != null; o = o.next) if (o.pc == pc) return o.code;
      m.osr = new Osr(pc, null, m.osr);
    }
    request(new Request(m, pc));
    return null;
  }

  private void request(Request r) {
    if (SYNC) { compile(r); return; }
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
    queue.add(r);
  }

  private void work() {
    try {
      while (!vm.threads.closed) compile(queue.take());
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

  private void compile(Request r) {
    DexMethod m = r.method;
    long start = System.nanoTime();
    CallCode code;
    try {
      JitMethod compiler = new JitMethod(vm, m, r.osr);
      byte[] file = compiler.emit();
      HANDOFF.set(compiler.constants());
      code = CallShapes.instance(file);
      code.vm = vm;
      bytes.addAndGet(file.length);
      methods.incrementAndGet();
      if (TRACE) System.err.printf("[jit] %s%s %d units, %d bytes, %.2f ms%n", m, r.osr < 0 ? "" : " at " + r.osr,
          m.insns.length - 1, file.length, (System.nanoTime() - start) / 1e6);
    } catch (JitMethod.Unsupported | IllegalStateException e) {
      failed.incrementAndGet();
      if (TRACE) System.err.println("[jit] " + m + " stays interpreted: " + e.getMessage());
      return;
    } finally {
      nanos.addAndGet(System.nanoTime() - start);
    }
    if (r.osr >= 0) synchronized (m) {
      m.osr = new Osr(r.osr, code, m.osr);
      return;
    }
    vm.stack.compiled(code.getClass(), m);
    synchronized (m) {
      // Adapters made for callers stay valid: they reach the method through run() and invoke().
      m.compiled = code;
      m.entry = code;
    }
  }

  String stats() {
    return " jitMethods=" + methods.get() + " jitFailed=" + failed.get() + " jitClassKb=" + bytes.get() / 1024 + " jitMs=" + nanos.get() / 1_000_000;
  }
}

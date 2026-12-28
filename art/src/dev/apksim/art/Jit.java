package dev.apksim.art;

import java.util.concurrent.LinkedBlockingQueue;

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
  private Thread thread;
  private int methods, failed;
  private long bytes, nanos;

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
    if (m.limit < 0) { ((TestCoverage.Covered) m).left(); return; }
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
      if (thread == null) {
        thread = new Thread(this::work, "apksim-art-compiler");
        thread.setDaemon(true);
        thread.start();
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
    synchronized (queue) { if (thread != null) thread.interrupt(); }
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
      bytes += file.length;
      methods++;
      if (TRACE) System.err.printf("[jit] %s%s %d units, %d bytes, %.2f ms%n", m, r.osr < 0 ? "" : " at " + r.osr,
          m.insns.length - 1, file.length, (System.nanoTime() - start) / 1e6);
    } catch (JitMethod.Unsupported | IllegalStateException e) {
      failed++;
      if (TRACE) System.err.println("[jit] " + m + " stays interpreted: " + e.getMessage());
      return;
    } finally {
      nanos += System.nanoTime() - start;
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
    return " jitMethods=" + methods + " jitFailed=" + failed + " jitClassKb=" + bytes / 1024 + " jitMs=" + nanos / 1_000_000;
  }
}

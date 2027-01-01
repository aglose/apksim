package dev.apksim.art;

import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.util.ArrayDeque;
import java.util.HashMap;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.atomic.AtomicInteger;

/** Signals that one guest thread sends another, as garbage collectors do to stop the rest and read their registers.
 *
 * A thread in guest code runs the handler itself, between two regions of code. A thread that waits in a system call,
 * or runs Java, cannot: another host thread runs the handler for it, on its guest stack and with its registers, and
 * the thread does not get back into guest code until the handler has returned. No host signal is involved: a bad
 * access by guest code is an exception, which becomes a SIGSEGV if the guest has a handler for it. */
final class ArmSignals {
  static final long ART_MASK = 1L << 2 | 1L << 9 | 1L << 12; // SIGQUIT, SIGUSR1, SIGPIPE
  static final int RT_MIN = 42; // Android 16 reserves 32 through 41 for bionic
  static final long NEVER = 1L << 8 | 1L << 18 | 0x3ffL << 31; // SIGKILL, SIGSTOP and bionic's
  /** Where a thread is: in guest code, elsewhere, or elsewhere while a handler runs in its place. */
  private static final int GUEST = 0, OUT = 1, HANDLED = 2;

  interface Event {
    void write(ArmMemory mem, long info);
    /** The same in a struct signalfd_siginfo, whose layout is another one. */
    void record(ByteBuffer out);
  }
  record ThreadEvent(int code, long value) implements Event {
    public void write(ArmMemory mem, long info) {
      mem.write(info + 8, 4, code);
      mem.write(info + 16, 4, ProcessHandle.current().pid());
      mem.write(info + 20, 4, 10000);
      mem.write(info + 24, 8, value);
    }
    public void record(ByteBuffer out) {
      out.putInt(8, code).putInt(12, (int) ProcessHandle.current().pid()).putInt(16, 10000);
      out.putInt(44, (int) value).putLong(48, value);
    }
  }
  private static final Event TKILL = new ThreadEvent(-6, 0);
  record TimerEvent(int id, int overrun, long value) implements Event {
    public void write(ArmMemory mem, long info) {
      mem.write(info + 8, 4, -2); // SI_TIMER
      mem.write(info + 16, 4, id);
      mem.write(info + 20, 4, overrun);
      mem.write(info + 24, 8, value);
    }
    public void record(ByteBuffer out) {
      out.putInt(8, -2).putInt(24, id).putInt(32, overrun).putInt(44, (int) value).putLong(48, value);
    }
  }
  record PipeEvent(int fd, boolean input) implements Event {
    public void write(ArmMemory mem, long info) {
      mem.write(info + 8, 4, input ? 1 : 2); // POLL_IN, POLL_OUT
      mem.write(info + 16, 8, input ? 0x41 : 0x104); // readable or writable
      mem.write(info + 24, 4, fd);
    }
    public void record(ByteBuffer out) { out.putInt(8, input ? 1 : 2).putInt(20, fd).putInt(28, input ? 0x41 : 0x104); }
  }

  static final class Inbox {
    private final AtomicInteger phase = new AtomicInteger(OUT);
    /** One bit for each signal to deliver. Guest code reads it between regions. */
    volatile long pending;
    private HashMap<Integer, ArrayDeque<Event>> events;
    private int waiting; // the waiting thread consumes its own signals
  }

  final ArmRuntime rt;
  final ArmSignalFd descriptors;
  private final AtomicInteger queued = new AtomicInteger();
  private final ConcurrentHashMap<Long, ArmRuntime.State> live = new ConcurrentHashMap<>();
  // Until the first signal between threads the phases are plain stores, which cost a system call nothing.
  private volatile boolean on;

  ArmSignals(ArmRuntime rt) {
    this.rt = rt;
    descriptors = new ArmSignalFd(rt);
  }

  void started(ArmRuntime.State state) { live.put(state.threadId, state); }
  void finished(ArmRuntime.State state) {
    // An outstanding notification can be using this thread's guest stack.
    // Do not release that storage while its handler is running.
    Inbox box = state.inbox;
    boolean interrupted = false;
    synchronized (box) {
      while (box.phase.get() == HANDLED) {
        try { box.wait(); }
        catch (InterruptedException e) { interrupted = true; }
      }
      live.remove(state.threadId);
      if (box.events != null) {
        for (var queue : box.events.values()) queued.addAndGet(-queue.size());
        box.events.clear();
        box.pending = 0;
      }
    }
    if (interrupted) Thread.currentThread().interrupt();
    rt.libc.time.threadEnded(state.threadId);
  }

  void leave(ArmRuntime.State state) {
    Inbox box = state.inbox;
    if (!on) { box.phase.setPlain(OUT); return; }
    box.phase.set(OUT);
    if (box.pending != 0) kick(state);
  }

  void enter(ArmRuntime.State state) {
    Inbox box = state.inbox;
    if (!on) { box.phase.setPlain(GUEST); return; }
    if (box.phase.compareAndSet(OUT, GUEST)) return;
    synchronized (box) {
      while (!box.phase.compareAndSet(OUT, GUEST)) pause(box);
    }
  }

  private void pause(Inbox box) { pause(box, 100_000_000); }

  private void pause(Inbox box, long nanos) {
    if (rt.vm.threads.closed) throw new java.util.concurrent.CancellationException("guest VM has closed");
    try { TimeUnit.NANOSECONDS.timedWait(box, Math.min(nanos, 100_000_000)); }
    catch (InterruptedException ignored) { if (rt.vm.threads.closed) throw new java.util.concurrent.CancellationException("guest VM has closed"); }
    rt.vm.threads.checkFailure();
  }

  long pthread(int tid) {
    for (ArmRuntime.State s : live.values()) if (s.tid == tid) return s.threadId;
    return 0;
  }

  /** The thread with this TLS, which a handler on another host thread has as well. */
  ArmRuntime.State thread(long tls) {
    for (ArmRuntime.State s : live.values()) if (s.tls == tls) return s;
    return null;
  }

  /** What waits for this thread to unblock it. A signalfd shows these alone: any other is its handler's. */
  static long blocked(ArmRuntime.State state) { return state.inbox.pending & state.signalMask; }

  /** Takes the first blocked signal of a set as a struct signalfd_siginfo. Null if there is none. */
  byte[] record(ArmRuntime.State state, long set) {
    Inbox box = state.inbox;
    int signal;
    Event event;
    synchronized (box) {
      long matching = blocked(state) & set;
      if (matching == 0) return null;
      signal = Long.numberOfTrailingZeros(matching) + 1;
      event = take(box, signal);
    }
    ByteBuffer out = ByteBuffer.allocate(ArmSignalFd.RECORD).order(ByteOrder.LITTLE_ENDIAN);
    out.putInt(0, signal);
    event.record(out);
    return out.array();
  }

  /** pthread_kill and tgkill of another thread. Returns an errno. */
  int send(long thread, int tid, int signal) {
    return send(thread == 0 ? pthread(tid) : thread, signal, null);
  }

  int send(long thread, int signal, Event event) {
    ArmRuntime.State target = live.get(thread);
    if (target == null) return 3; // ESRCH
    if (signal < 0 || signal > 64) return 22;
    if (signal == 0) return 0;
    if (!on) {
      on = true;
      // A thread that is about to wait may just have stored its phase the plain way. Let that become visible.
      try { TimeUnit.MILLISECONDS.sleep(5); } catch (InterruptedException e) { Thread.currentThread().interrupt(); }
    }
    Inbox box = target.inbox;
    boolean added = false, waits;
    synchronized (box) {
      if (rt.vm.threads.closed || live.get(thread) != target) return 3;
      long bit = 1L << signal - 1;
      // Standard signals coalesce with the first siginfo. Thread-directed real-time signals queue in order.
      if ((box.pending & bit) == 0 || signal >= 32 && (event == null || event instanceof ThreadEvent)) {
        if (queued.incrementAndGet() > 8192) {
          queued.decrementAndGet();
          return 11; // EAGAIN
        }
        if (box.events == null) box.events = new HashMap<>();
        box.events.computeIfAbsent(signal, n -> new ArrayDeque<>()).add(event == null ? TKILL : event);
        box.pending |= bit;
        added = true;
      }
      box.notifyAll();
      waits = box.waiting != 0;
    }
    // Without the inbox's lock: a reader takes it while it holds the looper's.
    if (added) descriptors.sent();
    if (!waits) kick(target);
    return 0;
  }

  private Event take(Inbox box, int signal) {
    synchronized (box) {
      var queue = box.events.get(signal);
      Event event = queue.remove();
      if (queue.isEmpty()) box.pending &= ~(1L << signal - 1);
      queued.decrementAndGet();
      return event;
    }
  }

  /** sigwait, sigwaitinfo and sigtimedwait share the queue used for handler delivery. */
  int await(ArmRuntime.State state, long set, long info, long timeout) {
    long deadline = 0;
    if (timeout != 0) {
      long seconds = rt.mem.read(timeout, 8), ns = rt.mem.read(timeout + 8, 8);
      if (seconds < 0 || ns < 0 || ns >= 1_000_000_000) return -22;
      deadline = System.nanoTime() + Math.min(seconds, 1_000_000_000) * 1_000_000_000L + ns;
    }
    Inbox box = state.inbox;
    synchronized (box) {
      box.waiting++;
      try {
        while (true) {
          long matching = box.pending & set & ~NEVER;
          if (matching != 0) {
            int signal = Long.numberOfTrailingZeros(matching) + 1;
            Event event = take(box, signal);
            if (info != 0) {
              rt.mem.fill(info, 128, 0);
              rt.mem.write(info, 4, signal);
              event.write(rt.mem, info);
            }
            return signal;
          }
          if (interrupting(state, state.signalMask)) return -4; // EINTR, delivered on return to guest code
          long left = timeout == 0 ? Long.MAX_VALUE : deadline - System.nanoTime();
          if (left <= 0) return -11;
          pause(box, left);
        }
      } finally { box.waiting--; }
    }
  }

  private static long ready(ArmRuntime.State s, long mask) { return s.inbox.pending & ~mask; }

  static boolean ignored(int signal, long handler) {
    return handler == 1 || handler == 0 && (signal == 17 || signal == 18 || signal == 23 || signal == 28);
  }

  /** With the inbox locked, discard ignored signals outside the wait set that would otherwise interrupt the wait. */
  private boolean interrupting(ArmRuntime.State state, long mask) {
    for (long ready; (ready = ready(state, mask)) != 0; ) {
      int signal = Long.numberOfTrailingZeros(ready) + 1;
      long handler = ByteBuffer.wrap(rt.libc.registered(signal)).order(ByteOrder.LITTLE_ENDIAN).getLong(8);
      if (!ignored(signal, handler)) return true;
      take(state.inbox, signal);
    }
    return false;
  }

  private void kick(ArmRuntime.State target) {
    Inbox box = target.inbox;
    synchronized (box) {
      if (rt.vm.threads.closed || live.get(target.threadId) != target || box.waiting != 0 || ready(target, target.signalMask) == 0
          || !box.phase.compareAndSet(OUT, HANDLED)) return;
    }
    try {
      Thread helper = new Thread(() -> {
        boolean active = rt.vm.threads.enterTimer();
        try {
          if (!active) return;
          ArmCpu at = target.current;
          deliver(target, at, at == null ? 0 : at.x[30], target.signalMask);
        } catch (Throwable e) { rt.vm.threads.fail(e); }
        finally {
          if (active) rt.vm.threads.leaveTimer();
          synchronized (box) { box.phase.set(OUT); box.notifyAll(); }
          kick(target); // one that arrived after the last look
        }
      }, "apksim-arm-signal");
      helper.setDaemon(true);
      helper.start();
    } catch (RuntimeException | Error e) {
      synchronized (box) { box.phase.set(OUT); box.notifyAll(); }
      throw e;
    }
  }

  /** From the loop between regions of guest code: the thread takes its own signals. */
  long here(ArmCpu cpu, long pc) {
    ArmRuntime.State state = cpu.state;
    for (long ready; (ready = ready(state, state.signalMask)) != 0; ) {
      int signal = Long.numberOfTrailingZeros(ready) + 1;
      pc = run(state, cpu, pc, signal, null, take(state.inbox, signal));
    }
    return pc;
  }

  /** A handler already owns delivery, possibly on a helper. Keep its TLS and live stack, without entering guest mode again. */
  void raise(ArmCpu cpu, int signal) {
    run(cpu.state, cpu, cpu.x[30], signal, null, TKILL);
  }

  /** A bad access by the guest's own code. Its handler for SIGSEGV may go on somewhere else, as Go's does with a nil pointer. */
  long fault(ArmCpu cpu, long pc, ArmMemory.Fault fault) {
    ArmRuntime.State state = cpu.state;
    if ((state.signalMask & 1L << SEGV - 1) != 0 || ByteBuffer.wrap(rt.libc.registered(SEGV)).order(ByteOrder.LITTLE_ENDIAN).getLong(8) >>> 1 == 0)
      throw fault;
    return run(state, cpu, pc, SEGV, fault, null);
  }

  private static final int SEGV = 11;

  private boolean deliver(ArmRuntime.State target, ArmCpu at, long pc, long mask) {
    boolean any = false;
    Inbox box = target.inbox;
    while (true) {
      int signal;
      Event event;
      synchronized (box) {
        // A system call can enter sigwait after the helper started. Only one may claim the event.
        long ready = ready(target, mask);
        if (box.waiting != 0 || ready == 0) return any;
        signal = Long.numberOfTrailingZeros(ready) + 1;
        event = take(box, signal);
      }
      run(target, at, pc, signal, null, event);
      any = true;
    }
  }

  /** Runs the handler and gives the address to go on from: what it left in the saved registers is in the thread's now. */
  private long run(ArmRuntime.State target, ArmCpu at, long pc, int signal, ArmMemory.Fault fault, Event event) {
    ByteBuffer action = ByteBuffer.wrap(rt.libc.registered(signal)).order(ByteOrder.LITTLE_ENDIAN);
    int flags = action.getInt(0);
    long handler = action.getLong(8);
    if (ignored(signal, handler)) return pc;
    if (handler == 0) throw new IllegalStateException("ARM64 signal " + signal + " to a thread without a handler for it");
    ArmMemory mem = rt.mem;
    long sp = at == null ? target.stackTop() : at.x[31];
    long top = target.signalTop(sp, flags);
    long context = top - 4560 & -16, info = context - 128;
    if (target.onSignalStack(top) && !target.onSignalStack(info)) throw new StackOverflowError("ARM64 signal stack");
    mem.fill(info, 128 + 464 + 528 + 16, 0);
    mem.write(info, 4, signal);
    if (fault != null) {
      mem.write(info + 8, 4, 1); // SEGV_MAPERR
      mem.write(info + 16, 8, fault.address);
      mem.write(context + 176, 8, fault.address);
    } else {
      event.write(mem, info);
    }
    mem.write(context + 40, 8, target.signalMask);
    if (at != null) for (int i = 0; i < 31; i++) mem.write(context + 184 + 8L * i, 8, at.x[i]);
    mem.write(context + 432, 8, sp);
    mem.write(context + 440, 8, pc);
    if (at != null) {
      mem.write(context + 448, 8, (long) at.nzcv() << 28);
      mem.write(context + 464, 4, 0x46508001); // FPSIMD_MAGIC
      mem.write(context + 468, 4, 528);
      for (int i = 0; i < 32; i++) {
        mem.write(context + 480 + 16L * i, 8, at.v[i]);
        mem.write(context + 488 + 16L * i, 8, at.hi[i]);
      }
    }
    ArmCpu cpu = new ArmCpu(mem);
    cpu.tls = target.tls;
    cpu.state = target;
    cpu.handler = true;
    cpu.x[0] = signal;
    cpu.x[1] = info;
    cpu.x[2] = context;
    cpu.x[31] = info;
    long mask = target.signalMask, error = mem.read(target.tls + 96, 4);
    target.signalMask = mask | action.getLong(16) | ((flags & 0x40000000) != 0 ? 0 : 1L << signal - 1); // SA_NODEFER
    try { cpu.run(handler, rt.trap); }
    finally {
      target.signalMask = mask;
      mem.write(target.tls + 96, 4, error);
    }
    // A thread that waits is somewhere in a C function, whose registers no handler could change to any effect.
    if (at == null || (!at.handler && target.inbox.phase.get() == HANDLED)) return pc;
    for (int i = 0; i < 31; i++) at.x[i] = mem.read(context + 184 + 8L * i, 8);
    at.x[31] = mem.read(context + 432, 8);
    at.kind = ArmOps.RAW;
    at.fa = mem.read(context + 448, 8) >>> 28 & 15;
    return mem.read(context + 440, 8);
  }

  /** sigsuspend: wait with another mask until a handler has run. */
  long suspend(ArmCpu cpu, long mask) {
    ArmRuntime.State state = cpu.state;
    Inbox box = state.inbox;
    synchronized (box) {
      box.waiting++;
      try { while (!interrupting(state, mask)) pause(box); }
      finally { box.waiting--; }
    }
    long before = state.signalMask;
    state.signalMask = mask;
    try { deliver(state, cpu, cpu.x[30], mask); } finally { state.signalMask = before; }
    return -1;
  }
}

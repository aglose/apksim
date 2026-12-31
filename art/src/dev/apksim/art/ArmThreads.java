package dev.apksim.art;

import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.RejectedExecutionException;
import java.util.concurrent.Semaphore;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.locks.Lock;
import java.util.concurrent.locks.ReentrantReadWriteLock;

/** pthread entry points share the VM's worker limit, exception reporting and shutdown. */
final class ArmThreads {
  private final ArmRuntime rt;
  private final ConcurrentHashMap<Long, Worker> workers = new ConcurrentHashMap<>();
  private final ConcurrentHashMap<Long, Semaphore> semaphores = new ConcurrentHashMap<>();

  private final ConcurrentHashMap<Long, ReentrantReadWriteLock> rwlocks = new ConcurrentHashMap<>();

  long rwlock(String name, long address, long arg) {
    rt.mem.read(address, 4);
    if (name.equals("pthread_rwlock_init") || name.equals("pthread_rwlock_destroy")) {
      ReentrantReadWriteLock lock = rwlocks.get(address);
      if (lock != null && (lock.isWriteLocked() || lock.getReadLockCount() != 0 || lock.hasQueuedThreads())) return 16;
      if (name.equals("pthread_rwlock_init")) {
        if (arg != 0 && rt.mem.read(arg, 8) != 0) return 95; // only default, process-private attributes
        rt.mem.put(address, new byte[56]); // Android LP64 pthread_rwlock_t
      }
      rwlocks.remove(address);
      return 0;
    }
    if (name.equals("pthread_rwlock_unlock")) {
      ReentrantReadWriteLock lock = rwlocks.get(address);
      if (lock == null) return 1;
      if (lock.isWriteLockedByCurrentThread()) lock.writeLock().unlock();
      else if (lock.getReadHoldCount() != 0) lock.readLock().unlock();
      else return 1;
      return 0;
    }
    // PTHREAD_RWLOCK_INITIALIZER is all zeroes. Read locks can be recursive. A writer
    // cannot recurse or upgrade its own read lock, even though a Java lock can reenter.
    ReentrantReadWriteLock lock = rwlocks.computeIfAbsent(address, ignored -> new ReentrantReadWriteLock());
    boolean write = name.endsWith("wrlock"), attempt = name.contains("_try");
    if (lock.isWriteLockedByCurrentThread() || write && lock.getReadHoldCount() != 0) return attempt ? 16 : 35;
    Lock side = write ? lock.writeLock() : lock.readLock();
    try {
      if (attempt) return side.tryLock() ? 0 : 16;
      if (name.contains("_timed") && arg != 0) {
        long deadline = rt.libc.looper.timespec(arg);
        if (deadline < 0) return 22;
        return side.tryLock(deadline - ArmLooper.clock(0), TimeUnit.NANOSECONDS) ? 0 : 110;
      }
      side.lockInterruptibly();
      return 0;
    } catch (InterruptedException e) { Thread.currentThread().interrupt(); return 4; }
  }

  private static final class Worker {
    final Vm.Obj peer = new Vm.Obj(GuestThreads.THREAD);
    Thread thread;
    long result;
    volatile boolean detached;
    boolean done;
  }

  /** pthread_exit unwinds the thread's own guest frames. */
  private static final class Exit extends RuntimeException {
    final long value;
    Exit(long value) { super(null, null, false, false); this.value = value; }
  }

  ArmThreads(ArmRuntime rt) { this.rt = rt; }

  private long create(long out, long attr, long function, long arg, long signalMask) {
    if (workers.size() >= GuestThreads.MAX_TOTAL) return 11;
    long stack = attr == 0 ? 0 : rt.mem.read(attr + 16, 8);
    long base = attr == 0 ? 0 : rt.mem.read(attr + 8, 8);
    if (base != 0) {
      if (stack < 16384 || stack > 8 << 20 || base < 65536 || base > ArmMemory.SPACE - stack
          || !rt.mem.mapped(base, base + stack)) return 22;
    } else stack = stack == 0 ? ArmRuntime.STACK : Math.max(65536, Math.min(stack, 8 << 20));
    Worker w = new Worker();
    w.detached = attr != 0 && (rt.mem.read(attr, 4) & 1) != 0;
    GuestThreads threads = rt.vm.threads;
    threads.init(w.peer, null, null);
    ArmRuntime.State state = rt.new State(base, (int) stack);
    state.signalMask = signalMask;
    state.nativeThread = true;
    state.child = rt.state().child; // dlopen stays in the creating namespace
    long id = state.threadId;
    boolean started = false;
    try {
      rt.mem.write(out, 8, id);
      Runnable task = () -> {
        rt.attach(state);
        try { w.result = rt.function(function, arg); }
        catch (Exit e) { w.result = e.value; }
        finally {
          synchronized (w) {
            w.done = true;
            if (w.detached) workers.remove(id, w);
          }
        }
      };
      boolean detached = w.detached && rt.host == null;
      if (!detached) w.thread = threads.worker(w.peer, task);
      workers.put(id, w);
      rt.signals.started(state);
      try {
        if (detached) threads.startDetached(w.peer, task);
        else w.thread.start();
      }
      catch (OutOfMemoryError limit) { return 11; } // pthread_create reports EAGAIN at the VM's worker limit
      started = true;
      return 0;
    } catch (RejectedExecutionException e) { return 11; }
    finally {
      if (!started) {
        workers.remove(id, w);
        rt.signals.finished(state);
        rt.mem.free(state.tls);
      }
    }
  }

  private int tid(long pthread, ArmRuntime.State state) {
    if (pthread == state.threadId) return state.tid;
    Worker w = workers.get(pthread);
    Vm.Obj peer = w == null ? rt.peerOf(pthread) : w.peer;
    if (peer == null || ((GuestThreads.State) peer.data).ended) return -1;
    return rt.vm.threads.tidOf(peer);
  }

  private long fail(long tls, int error) {
    rt.mem.write(tls + 96, 4, error);
    return -1;
  }

  long call(String name, long[] x, ArmRuntime.State state) {
    long tls = state.tls;
    long a = x[0], b = x[1], c = x[2];
    switch (name) {
      case "pthread_attr_init": rt.mem.put(a, new byte[56]); return 0;
      case "pthread_getattr_np":
        if (a != state.threadId) return 3;
        rt.mem.put(b, new byte[56]);
        Worker current = workers.get(a);
        if (current != null && current.detached) rt.mem.write(b, 4, 1);
        rt.mem.write(b + 8, 8, state.stackBase);
        rt.mem.write(b + 16, 8, state.stack);
        return 0;
      case "pthread_attr_getguardsize": rt.mem.write(b, 8, 4096); return 0;
      case "pthread_attr_getstacksize": {
        long size = rt.mem.read(a + 16, 8);
        rt.mem.write(b, 8, size == 0 ? ArmRuntime.STACK : size);
        return 0;
      }
      case "pthread_exit": rt.libc.sync.cleanup(state); throw new Exit(a);
      // Every guest thread runs under the default policy, whatever the app asks the scheduler for.
      case "pthread_getschedparam": rt.mem.write(b, 4, 0); rt.mem.write(c, 4, 0); return 0;
      case "pthread_setschedparam": return b == 0 ? 0 : 1;
      case "pthread_attr_setschedpolicy": case "pthread_attr_setschedparam": case "pthread_attr_setscope": return 0;
      case "pthread_getname_np": {
        Worker w = workers.get(a);
        Vm.Obj peer = a == state.threadId ? rt.vm.threads.current() : w != null ? w.peer : rt.peerOf(a);
        if (peer == null) return 3;
        byte[] text = java.util.Arrays.copyOf(((GuestThreads.State) peer.data).name.getBytes(java.nio.charset.StandardCharsets.UTF_8), 16);
        text[15] = 0;
        if (c < 16) return 34;
        rt.mem.put(b, text);
        return 0;
      }
      case "pthread_getcpuclockid": {
        int tid = tid(a, state);
        if (tid <= 0) return 3;
        rt.mem.write(b, 4, ArmTime.threadClock(tid));
        return 0;
      }
      case "pthread_attr_getstack":
        rt.mem.write(b, 8, rt.mem.read(a + 8, 8));
        rt.mem.write(c, 8, rt.mem.read(a + 16, 8));
        return 0;
      case "pthread_attr_setstack":
        if (b == 0 || c < 16384) return 22;
        rt.mem.write(a + 8, 8, b);
        rt.mem.write(a + 16, 8, c);
        return 0;
      case "pthread_attr_destroy": rt.mem.read(a, 4); return 0;
      case "pthread_attr_getdetachstate":
        rt.mem.write(b, 4, rt.mem.read(a, 4) & 1);
        return 0;
      case "pthread_attr_setdetachstate":
        if (b != 0 && b != 1) return 22;
        rt.mem.write(a, 4, rt.mem.read(a, 4) & ~1L | b);
        return 0;
      case "pthread_attr_setstacksize":
        if (b < 16384) return 22;
        rt.mem.write(a + 16, 8, b); // interpreter stacks have their own hard ceiling
        return 0;
      case "pthread_create": return create(a, b, c, x[3], state.signalMask);
      case "pthread_setname_np": {
        Worker w = workers.get(a);
        Vm.Obj peer = a == state.threadId ? rt.vm.threads.current() : w != null ? w.peer : rt.peerOf(a);
        if (peer == null) return 3;
        String text = rt.mem.string(b, 1024);
        if (text.length() >= 16) return 34;
        ((GuestThreads.State) peer.data).name = text;
        return 0;
      }
      case "pthread_gettid_np": return tid(a, state);
      case "pthread_detach": case "pthread_join": {
        Worker w = workers.get(a);
        if (w == null) return 3;
        synchronized (w) {
          if (w.detached) return 22;
          if (name.equals("pthread_detach")) {
            w.detached = true;
            if (w.done) workers.remove(a, w);
            return 0;
          }
        }
        if (a == state.threadId) return 35;
        try { w.thread.join(); }
        catch (InterruptedException e) { Thread.currentThread().interrupt(); return 4; }
        if (!workers.remove(a, w)) return 3;
        if (b != 0) rt.mem.write(b, 8, w.result);
        return 0;
      }
      case "sem_init":
        rt.mem.read(a, 4);
        if (b != 0 || Long.compareUnsigned(c, 0x3fffffffL) > 0) return fail(tls, 22);
        semaphores.put(a, new Semaphore((int) c));
        return 0;
      case "sem_wait": case "sem_trywait": case "sem_post": case "sem_destroy": case "sem_getvalue":
      case "sem_timedwait": case "sem_timedwait_monotonic_np": case "sem_clockwait": {
        Semaphore s = semaphores.get(a);
        if (s == null) return fail(tls, 22);
        if (name.equals("sem_destroy")) semaphores.remove(a);
        else if (name.equals("sem_post")) {
          if (s.availablePermits() >= 0x3fffffff) return fail(tls, 75); // EOVERFLOW
          s.release();
        }
        else if (name.equals("sem_getvalue")) rt.mem.write(b, 4, s.availablePermits());
        else if (name.equals("sem_trywait")) return s.tryAcquire() ? 0 : fail(tls, 11);
        else if (name.equals("sem_wait")) try {
          while (!s.tryAcquire(100, TimeUnit.MILLISECONDS)) rt.vm.threads.checkFailure();
        } catch (InterruptedException e) { Thread.currentThread().interrupt(); return fail(tls, 4); }
        else try {
          boolean explicit = name.equals("sem_clockwait");
          int clock = explicit ? (int) b : name.equals("sem_timedwait_monotonic_np") ? 1 : 0;
          if (clock != 0 && clock != 1) return fail(tls, 22);
          if (s.tryAcquire()) return 0;
          long ns = rt.libc.looper.timespec(explicit ? c : b);
          if (ns < 0) return fail(tls, 22);
          return s.tryAcquire(ns - ArmLooper.clock(clock), TimeUnit.NANOSECONDS) ? 0 : fail(tls, 110);
        } catch (InterruptedException e) { Thread.currentThread().interrupt(); return fail(tls, 4); }
        return 0;
      }
      default: throw new UnsupportedOperationException("ARM64 thread " + name);
    }
  }
}

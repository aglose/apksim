package dev.apksim.art;

import java.util.ArrayDeque;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.HashMap;
import java.util.List;
import java.util.concurrent.CancellationException;
import java.util.concurrent.locks.LockSupport;

/**
 * Futexes, and the pthread mutexes, condition variables, keys and once blocks made of them. Their state is in the
 * guest's own words, so the static initializers work and nothing has to be freed.
 */
final class ArmSync {
  private static final class Waiter {
    final long address;
    final int mask;
    final Thread thread = Thread.currentThread();
    volatile boolean woken;
    Waiter(long address, int mask) { this.address = address; this.mask = mask; }
  }

  @SuppressWarnings("unchecked")
  private final ArrayList<Waiter>[] buckets = new ArrayList[256];
  private final ArmRuntime rt;
  private final ArmMemory mem;

  ArmSync(ArmRuntime rt) {
    this.rt = rt;
    mem = rt.mem;
    Arrays.setAll(buckets, i -> new ArrayList<>(2));
  }

  private ArrayList<Waiter> bucket(long address) { return buckets[(int) (address >>> 2 ^ address >>> 10) & 255]; }

  /** 0 once woken, -11 if the word has changed, -110 at the deadline (System.nanoTime, or Long.MAX_VALUE). */
  int await(long address, int value, long deadline, int mask) {
    Waiter w = new Waiter(address, mask);
    ArrayList<Waiter> list = bucket(address);
    synchronized (list) {
      if ((int) mem.acquire(address, 4) != value) return -11;
      list.add(w);
    }
    boolean interrupted = false;
    try {
      while (!w.woken) {
        // The main thread also looks for a failure of a worker, which may be the one to wake it.
        long left = deadline == Long.MAX_VALUE ? Long.MAX_VALUE : deadline - System.nanoTime();
        if (left <= 0) return -110;
        if (rt.vm.threads.closed) throw new CancellationException("guest VM has closed");
        park(left);
        if (Thread.interrupted()) interrupted = true; // Java's interrupt is not a signal
        if (!w.woken && rt.vm.threads.isMain()) rt.vm.threads.checkFailure();
      }
      return 0;
    } finally {
      if (!w.woken) synchronized (list) { list.remove(w); }
      if (interrupted) w.thread.interrupt();
    }
  }

  int wake(long address, int count, int mask) {
    int n = 0;
    ArrayList<Waiter> list = bucket(address);
    synchronized (list) {
      for (int i = 0; i < list.size() && n < count;) {
        Waiter w = list.get(i);
        if (w.address != address || (w.mask & mask) == 0) { i++; continue; }
        list.remove(i);
        w.woken = true;
        LockSupport.unpark(w.thread);
        n++;
      }
    }
    return n;
  }

  private void park(long left) {
    int depth = mem.idle.pause();
    try { LockSupport.parkNanos(this, Math.min(left, 100_000_000)); }
    finally { mem.idle.resume(depth); }
  }

  // The owner is in guest memory. Only a contended PI word needs a queue. As on
  // the Mac shim, waiters are FIFO and no host thread changes priority.
  private static final int LOCK_PI = 6, UNLOCK_PI = 7, TRYLOCK_PI = 8, LOCK_PI2 = 13;
  private static final int WAIT_REQUEUE_PI = 11, CMP_REQUEUE_PI = 12;
  private static final int WAITERS = 0x80000000, OWNER_DIED = 0x40000000, TID_MASK = 0x3fffffff;
  private static final class PiWaiter {
    final Thread thread = Thread.currentThread();
    final int tid;
    final Object target;
    PiQueue queue; // null while waiting on the condition word
    volatile boolean acquired;
    PiWaiter(int tid, Object target) { this.tid = tid; this.target = target; }
  }
  private static final class PiQueue {
    int owner;
    final ArrayDeque<PiWaiter> waiting = new ArrayDeque<>();
    PiQueue(int owner) { this.owner = owner; }
  }
  private final HashMap<Object, PiQueue> pi = new HashMap<>();
  // Guard both maps with pi, so a timeout or an unlock sees either side of a move, never a gap.
  private final HashMap<Object, ArrayDeque<PiWaiter>> conditions = new HashMap<>();

  // With pi held, publish the new owner before waking it. Even the last
  // waiter must unlock by syscall, as the kernel leaves WAITERS set.
  private boolean handoff(long address, int word, Object key, PiQueue queue, boolean died) {
    PiWaiter next = queue == null ? null : queue.waiting.getFirst();
    int to = next == null ? 0 : next.tid | WAITERS | (died ? OWNER_DIED : 0);
    if ((int) mem.cas(address, 4, word, to) != word) return false;
    if (next != null) {
      queue.owner = next.tid;
      queue.waiting.removeFirst();
      if (queue.waiting.isEmpty()) pi.remove(key);
      next.acquired = true;
      if (!died) LockSupport.unpark(next.thread);
    }
    return true;
  }

  private int piFutex(long address, int op, int command, long timeout, int self) {
    if (rt.host != null || (op & 256) != 0 && command != LOCK_PI2) return -38;
    // LOCK_PI takes an absolute realtime deadline. LOCK_PI2 defaults to monotonic.
    int clock = command == LOCK_PI || (op & 256) != 0 ? 0 : 1;
    long until = command == LOCK_PI || command == LOCK_PI2 ? deadline(timeout, clock) : Long.MAX_VALUE;
    if (until == -1) return -22;
    Object key = mem.futexKey(address, (op & 128) != 0);
    PiQueue queue;
    PiWaiter waiter;
    synchronized (pi) {
      queue = pi.get(key);
      for (;;) {
        int word = (int) mem.acquire(address, 4), owner = word & TID_MASK;
        if (queue != null && (queue.owner != owner || (word & WAITERS) == 0)) return -22;
        if (command == UNLOCK_PI) { // including a lock taken by guest compare-and-swap
          if (owner != self) return -1;
          if (handoff(address, word, key, queue, false)) return 0;
          continue;
        }
        if (owner == self) return -35;
        if (owner == 0) {
          if ((int) mem.cas(address, 4, word, self | (word & OWNER_DIED)) == word) return 0;
          continue;
        }
        // Make a fast-path unlock fail even if this caller gives up.
        if ((int) mem.cas(address, 4, word, word | WAITERS) != word) continue;
        if (queue == null && rt.signals.pthread(owner) == 0) return -3;
        if (command == TRYLOCK_PI) return -11;
        if (queue == null) pi.put(key, queue = new PiQueue(owner));
        waiter = new PiWaiter(self, key);
        waiter.queue = queue;
        queue.waiting.addLast(waiter);
        break;
      }
    }

    return waitForPi(address, waiter, null, until);
  }

  private int waitForPi(long address, PiWaiter waiter, Object source, long until) {
    boolean interrupted = false;
    try {
      while (!waiter.acquired) {
        long left = until == Long.MAX_VALUE ? Long.MAX_VALUE : until - System.nanoTime();
        if (left <= 0) break;
        if (rt.vm.threads.closed) throw new CancellationException("guest VM has closed");
        park(left);
        if (Thread.interrupted()) interrupted = true;
        if (waiter.acquired) break;
        if (rt.vm.threads.isMain()) rt.vm.threads.checkFailure();
        synchronized (pi) {
          if (waiter.acquired) break;
          PiQueue queue = waiter.queue;
          if (queue == null) continue;
          int word = (int) mem.acquire(address, 4);
          if ((word & TID_MASK) != queue.owner || (word & WAITERS) == 0) return -22;
          // A departed owner leaves the lock to the oldest queued waiter.
          if (queue.waiting.peekFirst() == waiter && rt.signals.pthread(queue.owner) == 0)
            handoff(address, word, waiter.target, queue, true);
        }
      }
    } finally {
      // A timeout races the unlock. Whichever removes this waiter first wins.
      if (!waiter.acquired) synchronized (pi) {
        if (!waiter.acquired) {
          PiQueue queue = waiter.queue;
          if (queue != null) {
            if (queue.waiting.remove(waiter) && queue.waiting.isEmpty()) pi.remove(waiter.target);
          } else {
            var waiting = conditions.get(source);
            waiting.remove(waiter);
            if (waiting.isEmpty()) conditions.remove(source);
          }
        }
      }
      if (interrupted) waiter.thread.interrupt();
    }
    return waiter.acquired ? 0 : -110;
  }

  private int requeuePi(long address, int op, int command, int value, long arg, long lock, int compare, int self) {
    boolean wait = command == WAIT_REQUEUE_PI;
    if (rt.host != null || !wait && (op & 256) != 0) return -38;
    if ((lock & 3) != 0 || !wait && (value != 1 || (int) arg < 0)) return -22;
    if (lock == 0) return -14;
    boolean local = (op & 128) != 0;
    Object source = mem.futexKey(address, local), target = mem.futexKey(lock, local);
    if (source.equals(target)) return -22;
    if (wait) {
      // One absolute deadline covers the condition and the subsequent wait for the lock.
      long until = deadline(arg, (op & 256) == 0 ? 1 : 0);
      if (until == -1) return -22;
      PiWaiter waiter = new PiWaiter(self, target);
      synchronized (pi) {
        if ((int) mem.acquire(address, 4) != value) return -11;
        conditions.computeIfAbsent(source, k -> new ArrayDeque<>()).addLast(waiter);
      }
      return waitForPi(lock, waiter, source, until);
    }
    synchronized (pi) {
      if ((int) mem.acquire(address, 4) != compare) return -11;
      var waiting = conditions.get(source);
      if (waiting == null) return 0;
      int count = (int) Math.min(waiting.size(), 1L + (int) arg);
      PiQueue queue = pi.get(target);
      for (;;) {
        int word = (int) mem.acquire(lock, 4), owner = word & TID_MASK;
        if (queue != null && (queue.owner != owner || (word & WAITERS) == 0)) return -22;
        int checked = 0;
        for (PiWaiter w : waiting) {
          if (!target.equals(w.target)) return -22;
          if (owner == w.tid) return -35;
          if (++checked == count) break;
        }
        if (owner != 0 && queue == null && rt.signals.pthread(owner) == 0) return -3;
        // On a free lock the first waiter acquires it here, even before it runs again.
        // Otherwise all selected waiters join the existing FIFO, including the first.
        int to = owner == 0 ? waiting.getFirst().tid | (word & OWNER_DIED) : word;
        if (owner != 0 || (int) arg != 0) to |= WAITERS;
        if ((int) mem.cas(lock, 4, word, to) != word) continue;
        if (owner == 0) {
          PiWaiter first = waiting.removeFirst();
          first.acquired = true;
          LockSupport.unpark(first.thread);
        }
        for (int i = owner == 0 ? 1 : 0; i < count; i++) {
          if (queue == null) pi.put(target, queue = new PiQueue(to & TID_MASK));
          PiWaiter w = waiting.removeFirst();
          w.queue = queue;
          queue.waiting.addLast(w);
        }
        if (waiting.isEmpty()) conditions.remove(source);
        return count;
      }
    }
  }

  // WAIT, WAKE, REQUEUE, CMP_REQUEUE and the BITSET forms. A requeue wakes everyone, which is always allowed.
  long futex(long address, int op, int value, long timeout, long second, int mask, int self) {
    if ((address & 3) != 0) return -22;
    int command = op & ~(128 | 256);
    if (command == WAIT_REQUEUE_PI || command == CMP_REQUEUE_PI) {
      try { return requeuePi(address, op, command, value, timeout, second, mask, self); }
      catch (ArmMemory.Fault fault) { return -14; }
    }
    if (command != 9 && command != 10) mask = -1;
    if (mask == 0) return -22;
    switch (command) {
      case LOCK_PI, UNLOCK_PI, TRYLOCK_PI, LOCK_PI2: {
        try { return piFutex(address, op, command, timeout, self); }
        catch (ArmMemory.Fault fault) { return -14; }
      }
      case 1, 10: return wake(address, value, mask);
      case 3, 4: return wake(address, Integer.MAX_VALUE, -1);
      case 0, 9: {
        long deadline = Long.MAX_VALUE;
        if (timeout != 0) {
          long ns = rt.libc.looper.timespec(timeout);
          if (ns < 0) return -22;
          if (command == 9) ns -= ArmLooper.clock((op & 256) == 0 ? 1 : 0);
          deadline = System.nanoTime() + ns;
          if (deadline < 0) deadline = Long.MAX_VALUE;
        }
        return await(address, value, deadline, mask);
      }
      default: return -38;
    }
  }

  private int swap(long address, int value) {
    while (true) {
      int old = (int) mem.acquire(address, 4);
      if (mem.cas(address, 4, old, value) == old) return old;
    }
  }

  private int add(long address, int delta) {
    while (true) {
      int old = (int) mem.acquire(address, 4);
      if ((int) mem.cas(address, 4, old & 0xffffffffL, old + delta & 0xffffffffL) == old) return old;
    }
  }

  // pthread_mutex_t: Bionic's static initializers put the type in bits 14 and 15 of the first word. The next words
  // are ours: 0 free, 1 locked or 2 with waiters, then the owner's thread and how often it holds the lock again.
  private static final int RECURSIVE = 1, ERROR_CHECK = 2;

  private int type(long mutex) { return (int) mem.read(mutex, 4) >>> 14 & 3; }

  private int lock(long mutex, int self, long deadline, boolean attempt) {
    long word = mutex + 4;
    if (mem.cas(word, 4, 0, 1) != 0) {
      if ((int) mem.read(mutex + 8, 4) == self) {
        int type = type(mutex);
        if (type == RECURSIVE) { mem.write(mutex + 12, 4, mem.read(mutex + 12, 4) + 1); return 0; }
        if (attempt) return 16;
        if (type == ERROR_CHECK) return 35;
      }
      if (attempt) return 16;
      for (int i = 0; i < 40; i++) {
        if (mem.acquire(word, 4) == 0 && mem.cas(word, 4, 0, 1) == 0) { mem.write(mutex + 8, 4, self); return 0; }
        Thread.onSpinWait();
      }
      while (swap(word, 2) != 0) if (await(word, 2, deadline, -1) == -110) return 110;
    }
    mem.write(mutex + 8, 4, self);
    return 0;
  }

  private int unlock(long mutex, int self) {
    if ((int) mem.read(mutex + 8, 4) != self) {
      if (type(mutex) != 0 || mem.acquire(mutex + 4, 4) == 0) return 1;
    }
    long count = mem.read(mutex + 12, 4);
    if (count != 0) { mem.write(mutex + 12, 4, count - 1); return 0; }
    mem.write(mutex + 8, 4, 0);
    if (swap(mutex + 4, 0) == 2) wake(mutex + 4, 1, -1);
    return 0;
  }

  /** The nanoTime at an absolute guest time, or -1 if it is malformed. */
  private long deadline(long time, int clock) {
    if (time == 0) return Long.MAX_VALUE;
    long ns = rt.libc.looper.timespec(time);
    if (ns < 0) return -1;
    long at = System.nanoTime() + Math.max(0, ns - ArmLooper.clock(clock));
    return at < 0 ? Long.MAX_VALUE : at;
  }

  // pthread_cond_t: bit 0 is process-shared, bit 1 selects CLOCK_MONOTONIC (including Bionic's
  // static initializer). The next two words hold our sequence number and how many wait on it.
  private int await(long condition, long mutex, int self, long time, int clock) {
    if ((int) mem.read(mutex + 8, 4) != self) return 1;
    long deadline = deadline(time, clock);
    if (deadline == -1) return 22;
    add(condition + 8, 1);
    int sequence = (int) mem.acquire(condition + 4, 4);
    unlock(mutex, self);
    int result;
    try { result = await(condition + 4, sequence, deadline, -1); }
    finally {
      add(condition + 8, -1);
      lock(mutex, self, Long.MAX_VALUE, false);
    }
    return result == -110 ? 110 : 0;
  }

  private void signal(long condition, int count) {
    if (mem.acquire(condition + 8, 4) == 0) return;
    add(condition + 4, 1);
    wake(condition + 4, count, -1);
  }

  // Bionic links the caller's cleanup records in guest memory. Run the callbacks before pthread_exit
  // unwinds the frames that contain the records and, often, their arguments.
  private void pop(ArmRuntime.State s, long record, boolean execute) {
    s.cleanup = mem.read(record, 8);
    if (execute) rt.function(mem.read(record + 8, 8), mem.read(record + 16, 8));
  }

  void cleanup(ArmRuntime.State s) {
    while (s.cleanup != 0 && !rt.vm.threads.closed) pop(s, s.cleanup, true);
  }

  // Thread-specific data. A key keeps its number once deleted.
  private static final long DELETED = -1;
  private final List<Long> destructors = new ArrayList<>();

  /** What a thread leaves behind: C++ thread_local objects, then keys with destructors, as Bionic orders them. */
  void finish(ArmRuntime.State s) {
    while (s.atExit != null && !s.atExit.isEmpty()) {
      long[] call = s.atExit.remove(s.atExit.size() - 1);
      rt.function(call[0], call[1]);
    }
    for (int round = 0; round < 4; round++) {
      boolean again = false;
      for (int key = 1; key < s.specific.length; key++) {
        long value = s.specific[key], destructor;
        if (value == 0) continue;
        s.specific[key] = 0;
        synchronized (destructors) { destructor = destructors.get(key - 1); }
        if (destructor == 0 || destructor == DELETED) continue;
        rt.function(destructor, value);
        again = true;
      }
      if (!again) return;
    }
  }

  boolean has(String name) { return bind(name) != null; }

  ArmImport bind(String name) {
    ArmMemory m = mem;
    return switch (name) {
      case "pthread_mutex_lock" -> (cpu, s) -> lock(cpu.x[0], s.tid, Long.MAX_VALUE, false);
      case "pthread_mutex_unlock" -> (cpu, s) -> unlock(cpu.x[0], s.tid);
      case "pthread_mutex_trylock" -> (cpu, s) -> lock(cpu.x[0], s.tid, 0, true);
      case "pthread_mutex_timedlock" -> (cpu, s) -> {
        long deadline = deadline(cpu.x[1], 0);
        return deadline == -1 ? 22 : lock(cpu.x[0], s.tid, deadline, false);
      };
      case "pthread_mutex_init" -> (cpu, s) -> {
        m.fill(cpu.x[0], 40, 0);
        if (cpu.x[1] != 0) m.write(cpu.x[0], 4, (m.read(cpu.x[1], 4) & 3) << 14);
        return 0;
      };
      case "pthread_mutex_destroy" -> (cpu, s) -> m.acquire(cpu.x[0] + 4, 4) != 0 ? 16 : 0;
      case "pthread_mutexattr_init" -> (cpu, s) -> { m.write(cpu.x[0], 8, 0); return 0; };
      case "pthread_mutexattr_destroy", "pthread_condattr_destroy" -> (cpu, s) -> { m.read(cpu.x[0], 8); return 0; };
      case "pthread_mutexattr_settype" -> (cpu, s) -> {
        if (cpu.x[1] < 0 || cpu.x[1] > 2) return 22;
        m.write(cpu.x[0], 4, cpu.x[1]);
        return 0;
      };
      case "pthread_mutexattr_gettype" -> (cpu, s) -> { m.write(cpu.x[1], 4, m.read(cpu.x[0], 4) & 3); return 0; };
      case "pthread_mutexattr_setpshared", "pthread_condattr_setpshared" -> (cpu, s) ->
          cpu.x[1] == 0 || cpu.x[1] == 1 ? 0 : 22; // one process holds everything that could share it
      case "pthread_mutexattr_setprotocol" -> (cpu, s) -> cpu.x[1] == 0 || cpu.x[1] == 1 ? 0 : 22; // no priorities to inherit

      case "pthread_condattr_init" -> (cpu, s) -> { m.write(cpu.x[0], 8, 0); return 0; };
      case "pthread_condattr_setclock" -> (cpu, s) -> {
        if (cpu.x[1] != 0 && cpu.x[1] != 1) return 22;
        m.write(cpu.x[0], 4, cpu.x[1]);
        return 0;
      };
      case "pthread_condattr_getclock" -> (cpu, s) -> { m.write(cpu.x[1], 4, m.read(cpu.x[0], 4)); return 0; };
      case "pthread_cond_init" -> (cpu, s) -> {
        m.fill(cpu.x[0], 48, 0);
        if (cpu.x[1] != 0) m.write(cpu.x[0], 4, m.read(cpu.x[1], 4) << 1);
        return 0;
      };
      case "pthread_cond_destroy" -> (cpu, s) -> { m.read(cpu.x[0], 4); return 0; };
      case "pthread_cond_signal" -> (cpu, s) -> { signal(cpu.x[0], 1); return 0; };
      case "pthread_cond_broadcast" -> (cpu, s) -> { signal(cpu.x[0], Integer.MAX_VALUE); return 0; };
      case "pthread_cond_wait" -> (cpu, s) -> await(cpu.x[0], cpu.x[1], s.tid, 0, 0);
      case "pthread_cond_timedwait" -> (cpu, s) -> await(cpu.x[0], cpu.x[1], s.tid, cpu.x[2], (int) m.read(cpu.x[0], 4) >>> 1 & 1);
      case "pthread_cond_clockwait" -> (cpu, s) -> await(cpu.x[0], cpu.x[1], s.tid, cpu.x[3], (int) cpu.x[2]);
      case "pthread_cond_timedwait_monotonic_np" -> (cpu, s) -> await(cpu.x[0], cpu.x[1], s.tid, cpu.x[2], 1);

      case "pthread_once" -> (cpu, s) -> { // 0 new, 1 running, 2 done
        long word = cpu.x[0], function = cpu.x[1];
        while (true) {
          int state = (int) m.acquire(word, 4);
          if (state == 2) return 0;
          if (state == 1) { await(word, 1, Long.MAX_VALUE, -1); continue; }
          if (m.cas(word, 4, 0, 1) != 0) continue;
          boolean done = false;
          try {
            rt.function(function);
            done = true;
          } finally {
            m.release(word, 4, done ? 2 : 0);
            wake(word, Integer.MAX_VALUE, -1);
          }
          return 0;
        }
      };
      case "__pthread_cleanup_push" -> (cpu, s) -> {
        long record = cpu.x[0];
        m.write(record, 8, s.cleanup);
        m.write(record + 8, 8, cpu.x[1]);
        m.write(record + 16, 8, cpu.x[2]);
        s.cleanup = record;
        return 0;
      };
      case "__pthread_cleanup_pop" -> (cpu, s) -> { pop(s, cpu.x[0], (int) cpu.x[1] != 0); return 0; };
      case "pthread_key_create" -> (cpu, s) -> {
        synchronized (destructors) {
          if (destructors.size() >= 4096) return 11;
          destructors.add(cpu.x[1]);
          m.write(cpu.x[0], 4, destructors.size());
        }
        return 0;
      };
      case "pthread_key_delete" -> (cpu, s) -> {
        int key = (int) cpu.x[0];
        synchronized (destructors) {
          if (key < 1 || key > destructors.size() || destructors.get(key - 1) == DELETED) return 22;
          destructors.set(key - 1, DELETED);
        }
        return 0;
      };
      case "pthread_setspecific" -> (cpu, s) -> {
        int key = (int) cpu.x[0];
        if (key < 1 || key >= 4097) return 22;
        if (key >= s.specific.length) s.specific = Arrays.copyOf(s.specific, key + 16);
        s.specific[key] = cpu.x[1];
        return 0;
      };
      case "pthread_getspecific" -> (cpu, s) -> {
        int key = (int) cpu.x[0];
        return key > 0 && key < s.specific.length ? s.specific[key] : 0;
      };
      case "__cxa_thread_atexit_impl" -> (cpu, s) -> {
        if (s.atExit == null) s.atExit = new ArrayList<>();
        s.atExit.add(new long[]{cpu.x[0], cpu.x[1]});
        return 0;
      };
      default -> null;
    };
  }
}

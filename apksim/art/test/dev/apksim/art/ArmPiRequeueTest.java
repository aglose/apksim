package dev.apksim.art;

import java.nio.file.Path;
import java.util.List;
import java.util.concurrent.atomic.AtomicInteger;
import java.util.concurrent.locks.LockSupport;

/** The condition word and the PI lock can each have more than one guest address. */
final class ArmPiRequeueTest {
  private static final int LOCK = 6, UNLOCK = 7, WAIT = 11, MOVE = 12, PRIVATE = 128, REALTIME = 256;
  private final ArmRuntime rt;
  private final ArmMemory mem;
  private final ArmSync sync;

  static void run(Path apk) throws Exception {
    if (NativeWay.NATIVE) return;
    Vm vm = new Vm(List.of(), "test.requeue");
    try (var threads = vm.threads) {
      NativeWay.enable(vm, apk);
      new ArmPiRequeueTest(vm.natives.armRuntime()).run();
      threads.checkFailure();
    }
  }

  private ArmPiRequeueTest(ArmRuntime runtime) {
    rt = runtime;
    mem = rt.mem;
    sync = rt.libc.sync;
  }

  private static void check(long expected, long actual) {
    if (expected != actual) throw new AssertionError("expected " + expected + ", got " + actual);
  }

  private long futex(long address, int op, int value, long arg, long second, int compare) {
    return sync.futex(address, op, value, arg, second, compare, rt.state().tid);
  }

  private long deadline(int flag, int ms) {
    long time = mem.allocate(16), ns = ArmLooper.clock((flag & REALTIME) != 0 ? 0 : 1) + ms * 1_000_000L;
    mem.write(time, 8, ns / 1_000_000_000);
    mem.write(time + 8, 8, ns % 1_000_000_000);
    return time;
  }

  private Thread waiting(Runnable body) {
    Thread t = rt.vm.threads.serviceWorker("apksim-pi-requeue", body);
    t.start();
    long end = System.nanoTime() + 3_000_000_000L;
    while (LockSupport.getBlocker(t) != sync) {
      rt.vm.threads.checkFailure();
      if (!t.isAlive() || System.nanoTime() >= end) throw new AssertionError("waiter did not park");
      LockSupport.parkNanos(100_000);
    }
    return t;
  }

  private void join(Thread thread) throws Exception {
    thread.join(5000);
    rt.vm.threads.checkFailure();
    if (thread.isAlive()) throw new AssertionError("PI waiter failed to finish");
  }

  private void round(long seq, long alias, int flag) throws Exception {
    long lock = seq + 4, target = alias + 4;
    mem.write(seq, 8, 7);
    check(-11, futex(seq, WAIT | flag, 8, 0, lock, 0));
    check(-22, futex(seq, WAIT | flag, 7, 0, alias, 0));
    check(-22, futex(seq, MOVE | flag, 1, -1, lock, 7));
    check(-14, futex(seq, WAIT | flag, 7, 0, 0, 0));
    check(-110, futex(seq, WAIT | flag, 7, deadline(flag, -1), lock, 0));
    check(0, futex(seq, MOVE | flag, 1, 0, lock, 7));

    check(0, futex(target, LOCK | flag, 0, 0, 0, 0));
    AtomicInteger order = new AtomicInteger();
    Thread[] waiters = new Thread[3];
    for (int i = 0; i < waiters.length; i++) {
      int index = i, clock = i == 1 ? REALTIME : 0;
      waiters[i] = waiting(() -> {
        check(0, futex(seq, WAIT | flag | clock, 7, deadline(clock, 4000), lock, 0));
        check(rt.state().tid | 0x80000000L, mem.read(lock, 4));
        check(index, order.getAndIncrement());
        check(0, futex(lock, UNLOCK | flag, 0, 0, 0, 0));
      });
    }
    mem.write(alias, 4, 8);
    check(-11, futex(alias, MOVE | flag, 1, 0, target, 7));
    check(-22, futex(alias, MOVE | flag, 2, 0, target, 8));
    check(-22, futex(alias, MOVE | flag, 1, 0, target + 4, 8));
    check(1, futex(alias, MOVE | flag, 1, 0, target, 8));
    check(2, futex(alias, MOVE | flag, 1, Integer.MAX_VALUE, target, 8));
    check(0, order.get());
    check(rt.state().tid | 0x80000000L, mem.read(lock, 4));
    check(0, futex(target, UNLOCK | flag, 0, 0, 0, 0));
    for (Thread t : waiters) join(t);
    check(3, order.get());
    check(0, mem.read(lock, 4));

    // A free target is acquired as part of the move.
    Thread first = waiting(() -> {
      check(0, futex(seq, WAIT | flag, 8, deadline(0, 4000), lock, 0));
      check(rt.state().tid, mem.read(lock, 4) & 0x3fffffff);
      check(0, futex(lock, UNLOCK | flag, 0, 0, 0, 0));
    });
    check(1, futex(alias, MOVE | flag, 1, 0, target, 8));
    join(first);

    // A waiter which times out after the move is no longer a candidate for handoff.
    check(0, futex(target, LOCK | flag, 0, 0, 0, 0));
    Thread late = waiting(() -> check(-110, futex(seq, WAIT | flag, 8, deadline(0, 300), lock, 0)));
    check(1, futex(alias, MOVE | flag, 1, 0, target, 8));
    join(late);
    check(0, futex(target, UNLOCK | flag, 0, 0, 0, 0));
    check(0, mem.read(lock, 4));

    Thread survivor = waiting(() -> {
      check(0, futex(seq, WAIT | flag, 8, deadline(0, 4000), lock, 0));
      check(rt.state().tid | 0xc0000000L, mem.read(lock, 4));
      check(0, futex(lock, UNLOCK | flag, 0, 0, 0, 0));
    });
    Thread owner = rt.vm.threads.serviceWorker("apksim-pi-teller", () -> {
      check(0, futex(target, LOCK | flag, 0, 0, 0, 0));
      check(1, futex(alias, MOVE | flag, 1, 0, target, 8));
      // Return without unlocking. The moved waiter inherits the word with OWNER_DIED.
    });
    owner.start();
    join(owner);
    join(survivor);
    check(0, mem.read(lock, 4));
  }

  private void run() throws Exception {
    long seq = mem.allocate(16);
    round(seq, seq, PRIVATE);
    byte[] backing = new byte[8192];
    int rw = ArmMemory.READ | ArmMemory.WRITE;
    long first = mem.mapShared(backing, 0, 8192, rw, rw), second = mem.mapShared(backing, 4096, 4096, rw, rw);
    try { round(first + 4096, second, 0); }
    finally { mem.releaseShared(first); mem.releaseShared(second); }
  }
}

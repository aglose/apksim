package dev.apksim.art;

import java.util.HashSet;
import java.util.List;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.RejectedExecutionException;
import java.util.concurrent.TimeUnit;

/** Detached ARM workers share guest identity, shutdown and failure reporting with Java threads. */
public final class ArmDetachedTest {
  private static Vm.Obj peer(GuestThreads threads) {
    Vm.Obj self = new Vm.Obj(GuestThreads.THREAD);
    threads.init(self, null, null);
    return self;
  }

  private static void parked(GuestThreads threads, CountDownLatch ready, CountDownLatch done) {
    Vm.Obj self = peer(threads);
    threads.startDetached(self, () -> {
      if (threads.current() != self) throw new AssertionError("wrong guest peer");
      int tid = threads.tid();
      ready.countDown();
      try { done.await(); } catch (InterruptedException shutdown) { return; }
      if (tid != threads.tid()) throw new AssertionError("TID changed after parking");
    });
  }

  public static void main(String[] args) throws Exception {
    Vm vm = new Vm(List.of(), "fixture");
    try (var threads = vm.threads) {
      boolean modern = Runtime.version().feature() >= 21;
      int count = modern ? GuestThreads.MAX_TOTAL : 4;
      var ready = new CountDownLatch(count);
      var done = new CountDownLatch(1);
      parked(threads, ready, done);
      // Never exercise a large fan-out on platform threads, even on a newer JVM.
      if (modern) {
        var first = threads.liveThreads().get(1);
        if (!(boolean) Thread.class.getMethod("isVirtual").invoke(threads.running(first)))
          throw new AssertionError("expected a virtual thread");
      }
      for (int i = 1; i < count; i++) parked(threads, ready, done);
      if (!ready.await(10, TimeUnit.SECONDS)) throw new AssertionError("workers did not park");
      var all = threads.liveThreads();
      if (all.size() != count + 1) throw new AssertionError("missing guest workers");
      var ids = new HashSet<Integer>();
      for (Vm.Obj self : all) {
        if (!ids.add(threads.tidOf(self))) throw new AssertionError("duplicate TID");
        if (threads.guest(threads.running(self)) != self) throw new AssertionError("guest lookup");
      }
      if (modern) {
        try {
          parked(threads, ready, done);
          throw new AssertionError("exceeded the total worker limit");
        } catch (RejectedExecutionException expected) {}
      }
      done.countDown();
      for (Vm.Obj self : all) {
        if (self == threads.main()) continue;
        Thread worker = threads.running(self);
        worker.join(5000);
        if (worker.isAlive()) throw new AssertionError("worker did not exit");
      }
      threads.checkFailure();
      if (threads.active()) throw new AssertionError("finished worker still active");
      var last = new CountDownLatch(1);
      parked(threads, last, new CountDownLatch(1));
      if (!last.await(5, TimeUnit.SECONDS)) throw new AssertionError("slot not reused");
    }
    if (vm.threads.active()) throw new AssertionError("worker survived shutdown");
    System.out.println("Detached worker checks passed");
  }
}

package dev.apksim.art;

import java.nio.file.Path;
import java.util.HashSet;
import java.util.List;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.RejectedExecutionException;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.atomic.AtomicBoolean;

/** Detached ARM workers share guest identity, shutdown and failure reporting with Java threads. */
public final class ArmDetachedTest {
  // Java 17 has platform threads only. Never exercise a large fan-out there.
  private static final boolean MODERN = Runtime.version().feature() >= 21;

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

  private static boolean virtual(Thread host) throws ReflectiveOperationException {
    return MODERN && (boolean) Thread.class.getMethod("isVirtual").invoke(host);
  }

  private static long virtuals(GuestThreads threads) throws ReflectiveOperationException {
    long n = 0;
    for (Vm.Obj self : threads.liveThreads()) if (virtual(threads.running(self))) n++;
    return n;
  }

  private static void finish(GuestThreads threads, List<Vm.Obj> all) throws InterruptedException {
    for (Vm.Obj self : all) {
      if (self == threads.main()) continue;
      Thread worker = threads.running(self);
      worker.join(5000);
      if (worker.isAlive()) throw new AssertionError("worker did not exit");
    }
    threads.checkFailure();
    if (threads.active()) throw new AssertionError("finished worker still active");
  }

  private static void limits() throws Exception {
    Vm vm = new Vm(List.of(), "fixture");
    try (var threads = vm.threads) {
      int count = MODERN ? GuestThreads.MAX_TOTAL - 1 : 4;
      var ready = new CountDownLatch(count);
      var done = new CountDownLatch(1);
      for (int i = 0; i < count; i++) {
        parked(threads, ready, done);
        // An app's render thread is detached, and a GPU context belongs to an OS thread.
        if (i == 0 && virtuals(threads) != 0) throw new AssertionError("an ordinary detached worker is virtual");
      }
      if (!ready.await(20, TimeUnit.SECONDS)) throw new AssertionError("workers did not park");
      if (virtuals(threads) != Math.max(0, count - GuestThreads.MAX_DETACHED)) throw new AssertionError("platform budget");
      // Detached workers leave platform threads to Java threads and loopers.
      var ordinary = new CountDownLatch(1);
      Thread looper = threads.serviceWorker("ordinary", () -> {
        ordinary.countDown();
        try { done.await(); } catch (InterruptedException shutdown) {}
      });
      looper.start();
      if (!ordinary.await(5, TimeUnit.SECONDS) || virtual(looper)) throw new AssertionError("no room for an ordinary worker");
      var all = threads.liveThreads();
      if (all.size() != count + 2) throw new AssertionError("missing guest workers");
      var ids = new HashSet<Integer>();
      for (Vm.Obj self : all) {
        if (!ids.add(threads.tidOf(self))) throw new AssertionError("duplicate TID");
        if (threads.guest(threads.running(self)) != self) throw new AssertionError("guest lookup");
      }
      if (MODERN) {
        try {
          parked(threads, ready, done);
          throw new AssertionError("exceeded the total worker limit");
        } catch (RejectedExecutionException expected) {}
      }
      done.countDown();
      finish(threads, all);
      var last = new CountDownLatch(1);
      parked(threads, last, new CountDownLatch(1));
      if (!last.await(5, TimeUnit.SECONDS)) throw new AssertionError("slot not reused");
      if (virtuals(threads) != 0) throw new AssertionError("platform slot not reused");
    }
    if (vm.threads.active()) throw new AssertionError("worker survived shutdown");
  }

  /** A detached thread that releases busy peers must run even when every carrier would be busy. */
  private static void busy() throws Exception {
    if (!MODERN) return;
    int count = Math.min(GuestThreads.MAX_DETACHED - 1, Runtime.getRuntime().availableProcessors() + 1);
    Vm vm = new Vm(List.of(), "fixture");
    try (var threads = vm.threads) {
      var stop = new AtomicBoolean();
      var spinning = new CountDownLatch(count);
      try {
        for (int i = 0; i < count; i++) threads.startDetached(peer(threads), () -> {
          spinning.countDown();
          while (!stop.get()) Thread.onSpinWait();
        });
        if (!spinning.await(10, TimeUnit.SECONDS)) throw new AssertionError("busy peers never started");
        var next = new CountDownLatch(1);
        threads.startDetached(peer(threads), next::countDown);
        if (!next.await(5, TimeUnit.SECONDS)) throw new AssertionError("busy workers stopped another");
      } finally { stop.set(true); }
      finish(threads, threads.liveThreads());
    }
  }

  private static void check(long expected, long actual) {
    if (expected != actual) throw new AssertionError("expected " + expected + ", got " + actual);
  }

  /** The fan-out of NativeLoaderTest.threadAttributesReachTheThread through pthread_create. */
  private static void pthreads() throws Exception {
    Vm vm = new Vm(List.of(), "fixture");
    try (var threads = vm.threads) {
      vm.natives.enable(Path.of("testapks/view-fixture/view-fixture.apk"), GuestNatives.Mode.INTERPRET);
      ArmRuntime rt = vm.natives.armRuntime();
      ArmRuntime.State state = rt.state();
      ArmMemory mem = rt.mem;
      long attr = mem.allocate(56), sem = mem.allocate(16), out = mem.allocate(8), wait = rt.resolve("sem_wait");
      check(0, rt.function(rt.resolve("pthread_attr_init"), attr));
      check(0, rt.function(rt.resolve("pthread_attr_setdetachstate"), attr, 1));
      check(0, rt.function(rt.resolve("sem_init"), sem, 0, 0));
      int count = MODERN ? 600 : 4;
      long create = rt.resolve("pthread_create"), before = mem.used();
      for (int i = 0; i < count; i++) check(0, rt.function(create, out, attr, wait, sem));
      var all = threads.liveThreads();
      check(count + 1, all.size());
      check(Math.max(0, count - GuestThreads.MAX_DETACHED), virtuals(threads));
      check(22, rt.function(rt.resolve("pthread_join"), mem.read(out, 8), 0));
      for (int i = 0; i < count; i++) check(0, rt.function(rt.resolve("sem_post"), sem));
      finish(threads, all);
      check(before, mem.used());
      if (rt.state() != state) throw new AssertionError("caller's state");
    }
  }

  public static void main(String[] args) throws Exception {
    limits();
    busy();
    pthreads();
    System.out.println("Detached worker checks passed");
  }
}

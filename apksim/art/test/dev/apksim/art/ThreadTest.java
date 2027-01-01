package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import dev.apksim.dex.DexFile;
import java.nio.ByteBuffer;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.List;
import java.util.Set;
import java.util.concurrent.*;

public final class ThreadTest {
  private static final String THREAD = "Ljava/lang/Thread;";
  private static final String FUTURE = "Ljava/util/concurrent/Future;";

  private static Vm vm(String dex) throws Exception {
    byte[] bytes = Files.readAllBytes(Path.of("testapks/translator-fixture", dex));
    return new Vm(List.of(new DexFile(ByteBuffer.wrap(bytes))), "fixture");
  }

  private static void expect(Object expected, Object actual) {
    if (!expected.equals(actual)) throw new AssertionError("expected " + expected + ", got " + actual);
  }

  private static Obj task(Runnable work) {
    Obj task = new Obj("Ljava/lang/Runnable;");
    task.data = new Dynamic.Target() {
      public boolean matches(String key) { return key.equals("run()V"); }
      public Object call(Vm vm, String key, Object[] words) { work.run(); return null; }
    };
    return task;
  }

  private static Obj start(Vm vm, Runnable work) {
    Obj thread = vm.allocate(THREAD);
    vm.call(thread, "<init>", "(Ljava/lang/Runnable;Ljava/lang/String;)V", task(work), "worker");
    vm.call(thread, "start", "()V");
    return thread;
  }

  private static void join(Vm vm, Obj thread) {
    vm.call(thread, "join", "(J)V", 10000L);
    vm.threads.checkFailure();
    expect(0, vm.call(thread, "isAlive", "()Z"));
  }

  /** The framework's constants are one object each, whichever thread asks first. */
  private static void constants() throws Exception {
    Vm vm = vm("monitors-d8-debug.dex");
    ExecutorService pool = Executors.newFixedThreadPool(8);
    try {
      for (int i = 0; i < 3000; i++) {
        String name = "C" + i;
        var both = pool.invokeAll(java.util.Collections.nCopies(4, () -> vm.framework.graphics.constant("Landroid/text/Layout$Alignment;", name)));
        Object one = both.get(0).get();
        for (var f : both) if (f.get() != one) throw new AssertionError("two objects for " + name);
      }
    } finally { pool.shutdown(); }
  }

  // The checked-in D8 fixture uses Thread.start/join, synchronized methods, monitor-enter/exit,
  // wait, notifyAll, exceptions through two monitors, and four contending threads adding into one int[].
  private static void monitors() throws Exception {
    Vm vm = vm("monitors-d8-debug.dex");
    try (var workers = vm.threads) {
      for (String c : List.of("Many", "Nested", "Throws", "Long", "Methods")) {
        expect("", vm.callStatic("Lfixture/" + c + ";", "check", "()Ljava/lang/String;"));
        workers.checkFailure();
      }
      Slot wrong = vm.slot("Lfixture/Checks;", "wrong", "Ljava/util/concurrent/atomic/AtomicInteger;", null);
      expect(0, vm.call(wrong.get(), "get", "()I"));
    }
  }

  private static void contend() throws Exception {
    Vm vm = vm("fixture-d8-debug.dex");
    try (var workers = vm.threads) {
      Obj cache = vm.construct("Lfixture/SyncCache;");
      String type = "Ljava/util/concurrent/atomic/AtomicIntegerFieldUpdater;";
      Object updater = vm.callStatic(type, "newUpdater", "(Ljava/lang/Class;Ljava/lang/String;)" + type,
          vm.classObject(cache.type), "computed");
      Set<Thread> hosts = ConcurrentHashMap.newKeySet();
      Set<Object> literals = ConcurrentHashMap.newKeySet();
      CyclicBarrier start = new CyclicBarrier(6);
      Obj[] threads = new Obj[6];
      for (int i = 0; i < threads.length; i++) {
        threads[i] = start(vm, () -> {
          try { start.await(5, TimeUnit.SECONDS); }
          catch (Exception e) { throw new AssertionError(e); }
          hosts.add(Thread.currentThread());
          Object self = vm.callStatic(THREAD, "currentThread", "()Ljava/lang/Thread;");
          expect("worker", vm.call(self, "getName", "()Ljava/lang/String;"));
          // Concurrent first use must publish one class and one fully initialized static field.
          Slot slot = vm.slot("Lfixture/Shapes;", "LISTENERS", "Ljava/util/HashMap;", null);
          literals.add(slot.get());
          for (int j = 0; j < 3000; j++) vm.call(updater, "incrementAndGet", "(Ljava/lang/Object;)I", cache);
        });
      }
      for (Obj t : threads) join(vm, t);
      expect(6, hosts.size());
      expect(1, literals.size());
      expect(18000, vm.call(cache, "computed", "()I"));
      try {
        vm.call(threads[0], "start", "()V");
        throw new AssertionError("started twice");
      } catch (Vm.Thrown t) {
        if (!(t.value instanceof IllegalThreadStateException)) throw t;
      }
      workers.checkFailure();
    }
  }

  private static void durationSleep() {
    Vm vm = new Vm(List.of(), "fixture");
    String duration = "(Ljava/time/Duration;)V";
    try (var workers = vm.threads) {
      long start = System.nanoTime();
      vm.callStatic(THREAD, "sleep", duration, java.time.Duration.ofNanos(500_000));
      expect(true, System.nanoTime() - start >= 500_000);
      try {
        Thread.currentThread().interrupt();
        vm.callStatic(THREAD, "sleep", duration, java.time.Duration.ofNanos(-1));
        expect(true, Thread.currentThread().isInterrupted());
        vm.callStatic(THREAD, "sleep", duration, java.time.Duration.ZERO);
        throw new AssertionError("zero-duration sleep ignored an interrupt");
      } catch (Vm.Thrown t) {
        if (!(t.value instanceof InterruptedException)) throw t;
        expect(false, Thread.currentThread().isInterrupted());
      } finally { Thread.interrupted(); }
    }
  }

  private static void localsAndInterrupts() throws Exception {
    Vm vm = new Vm(List.of(), "fixture");
    try (var workers = vm.threads) {
      String setter = "(Ljava/lang/Object;)V", getter = "()Ljava/lang/Object;";
      Obj local = vm.construct("Ljava/lang/ThreadLocal;");
      Obj inherited = new Obj("Ljava/lang/InheritableThreadLocal;") {
        @Override public int hashCode() { throw new AssertionError("called user hashCode for a thread-local key"); }
        @Override public boolean equals(Object o) { throw new AssertionError("called user equals for a thread-local key"); }
      };
      vm.call(inherited, "<init>", "()V");
      vm.call(local, "set", setter, "private");
      vm.call(inherited, "set", setter, "initial");
      CountDownLatch sleeping = new CountDownLatch(1), caught = new CountDownLatch(1);
      Obj child = vm.allocate(THREAD);
      vm.call(child, "<init>", "(Ljava/lang/Runnable;)V", task(() -> {
        if (vm.call(local, "get", getter) != null) throw new AssertionError("thread local leaked");
        expect("initial", vm.call(inherited, "get", getter));
        vm.call(inherited, "set", setter, "child");
        sleeping.countDown();
        try {
          vm.callStatic(THREAD, "sleep", "(J)V", 10000L);
          throw new AssertionError("sleep was not interrupted");
        } catch (Vm.Thrown t) {
          if (!(t.value instanceof InterruptedException)) throw t;
          expect(0, vm.callStatic(THREAD, "interrupted", "()Z"));
          caught.countDown();
        }
      }));
      Object id = vm.call(child, "getId", "()J");
      vm.call(inherited, "set", setter, "changed");
      vm.call(child, "setPriority", "(I)V", 3);
      vm.call(child, "start", "()V");
      expect(true, sleeping.await(3, TimeUnit.SECONDS));
      expect(id, vm.call(child, "getId", "()J"));
      vm.call(child, "interrupt", "()V");
      join(vm, child);
      expect(id, vm.call(child, "getId", "()J"));
      expect(3, vm.call(child, "getPriority", "()I"));
      expect(0L, caught.getCount());
      expect("private", vm.call(local, "get", getter));
      expect("changed", vm.call(inherited, "get", getter));
      workers.checkFailure();
    }
  }

  private static void serviceLocals() throws Exception {
    var manifest = Apk.read(Path.of("testapks/platform-fixture/platform-fixture.apk")).manifest();
    String connect = "android.permission.BLUETOOTH_CONNECT";
    manifest.startTag("uses-permission", java.util.Map.of("android:name", connect));
    manifest.endTag("uses-permission");
    Vm vm = new Vm(List.of(), manifest.packageName());
    try (var workers = vm.threads) {
      vm.framework.manifest = manifest;
      vm.framework.context.permissions.answer(List.of(connect), true);
      expect("ok", Bluetooth.ble(vm, "add heart-rate"));
      Obj device = Bluetooth.device(vm, "C0:FF:EE:00:18:0D");

      Obj local = vm.construct("Ljava/lang/InheritableThreadLocal;");
      vm.call(local, "set", "(Ljava/lang/Object;)V", "parent");
      // Keep the storage key for get() while its peer answers childValue like a guest subclass.
      Obj key = new Obj(local.type);
      key.data = local.data;
      var calls = new java.util.concurrent.atomic.AtomicInteger();
      local.data = new Dynamic.Target() {
        public boolean matches(String method) { return method.startsWith("childValue("); }
        public Object call(Vm guest, String method, Object[] words) {
          calls.incrementAndGet();
          return words[1] + "-child";
        }
      };
      Callable<Object> read = () -> vm.call(key, "get", "()Ljava/lang/Object;");
      var child = new FutureTask<>(read);
      Thread thread = workers.factory().newThread(child);
      expect(1, calls.get());
      thread.start();
      expect("parent-child", child.get(3, TimeUnit.SECONDS));

      var callback = new FutureTask<>(read);
      Obj listener = vm.allocate(BleGatt.CALLBACK);
      listener.data = new Dynamic.Target() {
        public boolean matches(String method) { return method.startsWith("onConnectionStateChange("); }
        public Object call(Vm guest, String method, Object[] words) { callback.run(); return null; }
      };
      String context = "Landroid/content/Context;";
      Object gatt = vm.call(device, "connectGatt", "(" + context + "Z" + BleGatt.CALLBACK + ")" + BleGatt.GATT,
          vm.allocate(context), 0, listener);
      expect(1, calls.get());
      if (callback.get(3, TimeUnit.SECONDS) != null) throw new AssertionError("GATT inherited caller's local");
      vm.call(gatt, "close", "()V");
      workers.checkFailure();
    }
  }

  private static void mainQueue() {
    Vm vm = new Vm(List.of(), "fixture");
    try (var workers = vm.threads) {
      Loopers queue = vm.framework.loopers;
      var wakeups = new java.util.concurrent.atomic.AtomicInteger();
      vm.wakeup = wakeups::incrementAndGet;
      StringBuilder calls = new StringBuilder();
      Obj run = task(() -> {
        expect(workers.main(), workers.current());
        calls.append('x');
      });
      queue.runOnUiThread(run);
      expect("x", calls.toString());
      Obj ctx = vm.allocate("Landroid/content/Context;");
      Object executor = vm.call(ctx, "getMainExecutor", "()Ljava/util/concurrent/Executor;");
      vm.call(executor, "execute", "(Ljava/lang/Runnable;)V", run);
      expect(0, wakeups.get());
      join(vm, start(vm, () -> queue.runOnUiThread(run)));
      expect(1, wakeups.get());
      expect("x", calls.toString());
      expect(true, queue.dispatch(vm.framework.now()));
      expect(true, queue.dispatch(vm.framework.now()));
      expect(false, queue.dispatch(vm.framework.now()));
      expect("xxx", calls.toString());

      Object main = vm.callStatic(Loopers.LOOPER, "getMainLooper", "()" + Loopers.LOOPER);
      Obj handler = vm.allocate(Loopers.HANDLER);
      Obj callback = new Obj("Landroid/os/Handler$Callback;");
      callback.data = new Dynamic.Target() {
        public boolean matches(String key) { return key.equals("handleMessage(" + Loopers.MESSAGE + ")Z"); }
        public Object call(Vm vm, String key, Object[] words) {
          expect(handler, vm.call(words[1], "getTarget", "()" + Loopers.HANDLER));
          calls.append('m');
          return calls.length() == 4 ? 1 : 0;
        }
      };
      vm.call(handler, "<init>", "(" + Loopers.LOOPER + callback.type + ")V", main, callback);
      expect(main, vm.call(handler, "getLooper", "()" + Loopers.LOOPER));
      for (int i = 0; i < 2; i++) {
        expect(1, vm.call(handler, "sendEmptyMessage", "(I)Z", i));
        expect(true, queue.dispatch(vm.framework.now()));
      }
      expect("xxxmm", calls.toString());
    }
  }

  private static void waitNotify() throws Exception {
    Vm vm = new Vm(List.of(), "fixture");
    try (var workers = vm.threads) {
      Object lock = vm.construct("Ljava/lang/Object;");
      CountDownLatch waiting = new CountDownLatch(1), awake = new CountDownLatch(1);
      Obj worker = start(vm, () -> {
        vm.monitors.enter(lock);
        vm.monitors.enter(lock);
        try {
          waiting.countDown();
          vm.call(lock, "wait", "(J)V", 8000L);
          expect(1, vm.callStatic(THREAD, "holdsLock", "(Ljava/lang/Object;)Z", lock));
          awake.countDown();
        } finally {
          vm.monitors.exit(lock);
          vm.monitors.exit(lock);
        }
      });
      expect(true, waiting.await(3, TimeUnit.SECONDS));
      vm.monitors.enter(lock);
      try { vm.call(lock, "notify", "()V"); }
      finally { vm.monitors.exit(lock); }
      expect(true, awake.await(3, TimeUnit.SECONDS));
      join(vm, worker);
      try {
        vm.call(lock, "notifyAll", "()V");
        throw new AssertionError("notify without ownership");
      } catch (Vm.Thrown t) {
        if (!(t.value instanceof IllegalMonitorStateException)) throw t;
      }
      workers.checkFailure();
    }
  }

  private static void park() throws Exception {
    Vm vm = new Vm(List.of(), "fixture");
    try (var workers = vm.threads) {
      String support = "Ljava/util/concurrent/locks/LockSupport;";
      CountDownLatch ready = new CountDownLatch(1), done = new CountDownLatch(1);
      Obj thread = start(vm, () -> {
        ready.countDown();
        vm.callStatic(support, "parkNanos", "(Ljava/lang/Object;J)V", "blocker", TimeUnit.SECONDS.toNanos(10));
        done.countDown();
      });
      expect(true, ready.await(3, TimeUnit.SECONDS));
      vm.callStatic(support, "unpark", "(Ljava/lang/Thread;)V", thread);
      expect(true, done.await(3, TimeUnit.SECONDS));
      join(vm, thread);
    }
  }

  private static void pools() throws Exception {
    Vm vm = vm("fixture-d8-debug.dex");
    try (var workers = vm.threads) {
      String pool = "Lfixture/Pools;", text = "()Ljava/lang/String;";
      expect("4/4 1/1", vm.callStatic(pool, "subclass", text));
      expect("5/2 3/2", vm.callStatic(pool, "base", text));
      expect("4/2 calls 3", vm.callStatic(pool, "override", text));
      expect("3/2 3", vm.callStatic(pool, "throughInterface", text));
      expect("refused refused 3/2", vm.callStatic(pool, "refused", text));
      expect("ran", vm.callStatic(pool, "runsPastMaximum", text));

      Object exec = vm.callStatic("Ljava/util/concurrent/Executors;", "newFixedThreadPool",
          "(I)Ljava/util/concurrent/ExecutorService;", 2);
      CyclicBarrier both = new CyclicBarrier(2);
      Obj task = task(() -> {
        try { both.await(3, TimeUnit.SECONDS); }
        catch (Exception e) { throw new AssertionError(e); }
      });
      String submit = "(Ljava/lang/Runnable;Ljava/lang/Object;)" + FUTURE;
      Object a = vm.call(exec, "submit", submit, task, "a");
      Object b = vm.call(exec, "submit", submit, task, "b");
      expect("a", vm.call(a, "get", "()Ljava/lang/Object;"));
      expect("b", vm.call(b, "get", "()Ljava/lang/Object;"));
      vm.call(exec, "shutdown", "()V");
      expect(1, vm.call(exec, "awaitTermination", "(JLjava/util/concurrent/TimeUnit;)Z", 3L, TimeUnit.SECONDS));
      Object timer = vm.callStatic("Ljava/util/concurrent/Executors;", "newSingleThreadScheduledExecutor",
          "()Ljava/util/concurrent/ScheduledExecutorService;");
      String schedule = "(Ljava/lang/Runnable;JLjava/util/concurrent/TimeUnit;)Ljava/util/concurrent/ScheduledFuture;";
      CountDownLatch fired = new CountDownLatch(1);
      Object future = vm.call(timer, "schedule", schedule, task(fired::countDown), 5L, TimeUnit.MILLISECONDS);
      expect(true, fired.await(3, TimeUnit.SECONDS));
      vm.call(future, "get", "()Ljava/lang/Object;");
      Object pending = vm.call(timer, "schedule", schedule, task(() -> {
        throw new AssertionError("cancelled task ran");
      }), 1L, TimeUnit.HOURS);
      expect(1, vm.call(pending, "cancel", "(Z)Z", 0));
      expect(1, vm.call(pending, "isCancelled", "()Z"));
      vm.call(timer, "shutdown", "()V");
      workers.checkFailure();
    }
  }

  private static void timerFailure() throws Exception {
    Vm vm = vm("fixture-d8-debug.dex");
    try (var threads = vm.threads) {
      Obj timer = vm.allocate("Ljava/util/Timer;");
      Obj task = new Obj("Ljava/util/TimerTask;");
      var worker = new CompletableFuture<Thread>();
      task.data = new Dynamic.Target() {
        public boolean matches(String key) { return key.equals("run()V"); }
        public Object call(Vm guest, String key, Object[] words) {
          worker.complete(Thread.currentThread());
          throw new Vm.Thrown(new IllegalStateException("failed timer"));
        }
      };
      vm.call(timer, "<init>", "()V");
      vm.call(timer, "schedule", "(Ljava/util/TimerTask;Ljava/util/Date;)V", task, new java.util.Date(0));
      Thread thread = worker.get(3, TimeUnit.SECONDS);
      thread.join(3000);
      expect(false, thread.isAlive());
      try {
        threads.checkFailure();
        throw new AssertionError("lost a timer exception");
      } catch (Vm.Thrown failure) {
        expect("failed timer", ((IllegalStateException) failure.value).getMessage());
      }
    }
  }

  private static void timers() throws Exception {
    Vm vm = vm("fixture-d8-debug.dex");
    var started = new CountDownLatch(1);
    var stopped = new CountDownLatch(1);
    Obj timer = vm.allocate("Ljava/util/Timer;");
    Obj task = new Obj("Ljava/util/TimerTask;");
    task.data = new Dynamic.Target() {
      public boolean matches(String key) { return key.equals("run()V"); }
      public Object call(Vm guest, String key, Object[] words) {
        started.countDown();
        try { new CountDownLatch(1).await(); }
        catch (InterruptedException expected) { stopped.countDown(); }
        return null;
      }
    };
    try (var threads = vm.threads) {
      vm.call(timer, "<init>", "()V");
      vm.call(timer, "schedule", "(Ljava/util/TimerTask;J)V", task, 0L);
      expect(true, started.await(3, TimeUnit.SECONDS));
      expect(true, threads.active());
    }
    expect(0L, stopped.getCount());
    expect(false, vm.threads.active());
    expect(false, vm.threads.enterTimer());
    try {
      ((java.util.Timer) timer.data).schedule(new java.util.TimerTask() { public void run() {} }, 60000);
      throw new AssertionError("timer still accepts work after shutdown");
    } catch (IllegalStateException expected) {}
  }

  public static void main(String[] args) throws Exception {
    timerFailure();
    timers();
    constants();
    contend();
    durationSleep();
    localsAndInterrupts();
    serviceLocals();
    mainQueue();
    waitNotify();
    park();
    pools();
    monitors();
    System.out.println("ART thread checks passed");
  }
}

package dev.apksim.art;

import java.util.*;
import java.util.concurrent.*;

/**
 * Pools are the JDK's own. Only their threads differ: each worker is a guest thread, so Thread.currentThread(),
 * thread locals and uncaught exceptions work as in a thread the app started itself.
 */
final class GuestExecutors {
  private static final String PREFIX = "Ljava/util/concurrent/";
  private static final String FACTORY = PREFIX + "ThreadFactory;";
  // Android lets an app raise the core size before the maximum. The JDK refuses that order.
  private static final Map<ThreadPoolExecutor, Integer> MAXIMUM = Collections.synchronizedMap(new WeakHashMap<>());

  private static ThreadPoolExecutor pool(Vm vm, Object self) { return (ThreadPoolExecutor) vm.bridge.toHost(self, ThreadPoolExecutor.class); }

  private static Object track(Vm vm, Object pool) {
    vm.threads.track((ExecutorService) pool);
    return pool;
  }

  static void install(HostHooks.Table t) {
    String queue = "IIJLjava/util/concurrent/TimeUnit;Ljava/util/concurrent/BlockingQueue;", handler = PREFIX + "RejectedExecutionHandler;";
    for (String owner : new String[]{PREFIX + "ThreadPoolExecutor;", PREFIX + "ScheduledThreadPoolExecutor;"}) {
      Class<?> c = HostApi.type(owner);
      for (String args : owner.contains("Scheduled") ? new String[]{"I", "I" + FACTORY, "I" + handler, "I" + FACTORY + handler}
          : new String[]{queue, queue + FACTORY, queue + handler, queue + FACTORY + handler}) {
        String desc = "(" + args + ")V";
        Core.Op create = Core.library(c, owner, "<init>", desc);
        t.on(owner, "<init>" + desc, (vm, self, a) -> {
          create.call(vm, self, a);
          ThreadPoolExecutor pool = pool(vm, self);
          if (!args.contains(FACTORY)) pool.setThreadFactory(vm.threads.factory());
          track(vm, pool);
          return null;
        });
      }
      // Through the library's ops: a guest subclass may be calling super, and must not be asked again.
      Core.Op setCore = Core.library(c, owner, "setCorePoolSize", "(I)V"), setMaximum = Core.library(c, owner, "setMaximumPoolSize", "(I)V"),
          getMaximum = Core.library(c, owner, "getMaximumPoolSize", "()I");
      Object[] none = {};
      t.on(owner, "setCorePoolSize(I)V", (vm, self, a) -> {
        ThreadPoolExecutor pool = pool(vm, self);
        int size = (int) a[0];
        synchronized (pool) {
          int now = (int) getMaximum.call(vm, self, none), maximum = MAXIMUM.getOrDefault(pool, now);
          if (size > now) { MAXIMUM.put(pool, maximum); setMaximum.call(vm, self, a); }
          setCore.call(vm, self, a);
          if (size <= maximum && MAXIMUM.remove(pool) != null) setMaximum.call(vm, self, new Object[]{maximum});
        }
        return null;
      });
      t.on(owner, "setMaximumPoolSize(I)V", (vm, self, a) -> {
        ThreadPoolExecutor pool = pool(vm, self);
        synchronized (pool) { setMaximum.call(vm, self, a); MAXIMUM.remove(pool); }
        return null;
      });
      t.on(owner, "getMaximumPoolSize()I", (vm, self, a) -> {
        Integer own = MAXIMUM.get(pool(vm, self));
        return own != null ? own : getMaximum.call(vm, self, none);
      });
    }
    // Tasks in a list are the app's own objects. The pool calls each one.
    for (String owner : new String[]{"ExecutorService;", "AbstractExecutorService;", "ForkJoinPool;"})
      for (String name : new String[]{"invokeAll", "invokeAny"})
        for (String limit : new String[]{"", "JLjava/util/concurrent/TimeUnit;"}) {
          String desc = "(Ljava/util/Collection;" + limit + ")" + (name.equals("invokeAll") ? "Ljava/util/List;" : "Ljava/lang/Object;");
          Core.Op run = Core.library(HostApi.type(PREFIX + owner), PREFIX + owner, name, desc);
          t.on(PREFIX + owner, name + desc, (vm, self, a) -> {
            Object[] args = a.clone();
            args[0] = vm.bridge.elements(a[0], Callable.class);
            return run.call(vm, self, args);
          });
        }
    String factories = PREFIX + "Executors;", service = PREFIX + "ExecutorService;", timer = PREFIX + "ScheduledExecutorService;";
    t.on(factories, "newFixedThreadPool(I)" + service, (vm, self, a) -> track(vm, Executors.newFixedThreadPool((int) a[0], vm.threads.factory())));
    t.on(factories, "newCachedThreadPool()" + service, (vm, self, a) -> track(vm, Executors.newCachedThreadPool(vm.threads.factory())));
    t.on(factories, "newSingleThreadExecutor()" + service, (vm, self, a) -> track(vm, Executors.newSingleThreadExecutor(vm.threads.factory())));
    t.on(factories, "newScheduledThreadPool(I)" + timer, (vm, self, a) -> track(vm, Executors.newScheduledThreadPool((int) a[0], vm.threads.factory())));
    t.on(factories, "newSingleThreadScheduledExecutor()" + timer, (vm, self, a) -> track(vm, Executors.newSingleThreadScheduledExecutor(vm.threads.factory())));
    for (String key : new String[]{"newFixedThreadPool(I" + FACTORY + ")" + service, "newCachedThreadPool(" + FACTORY + ")" + service,
        "newSingleThreadExecutor(" + FACTORY + ")" + service, "newScheduledThreadPool(I" + FACTORY + ")" + timer,
        "newSingleThreadScheduledExecutor(" + FACTORY + ")" + timer, "newWorkStealingPool()" + service, "newWorkStealingPool(I)" + service}) {
      int at = key.indexOf('(');
      Core.Op create = Core.library(Executors.class, factories, key.substring(0, at), key.substring(at));
      t.on(factories, key, (vm, self, a) -> track(vm, create.call(vm, self, a)));
    }
    for (String name : new String[]{"defaultThreadFactory", "privilegedThreadFactory"})
      t.on(factories, name + "()" + FACTORY, (vm, self, a) -> vm.threads.factory());
  }

  private GuestExecutors() {}
}

package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import java.util.ArrayDeque;
import java.util.concurrent.CancellationException;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.TimeoutException;

/** android.os.AsyncTask: one background call with callbacks on the main thread. Tasks run one after another unless given an executor. */
final class AsyncTasks {
  static final String TYPE = "Landroid/os/AsyncTask;";
  private static final String EXECUTOR = "Ljava/util/concurrent/Executor;", O = "Ljava/lang/Object;", RUN = "Ljava/lang/Runnable;";

  private static final class State {
    int status;
    boolean cancelled, over;
    Object result;
    Thread worker;
    final CountDownLatch done = new CountDownLatch(1);
  }

  /** SERIAL_EXECUTOR: the next task starts on the pool when the one before it has ended. */
  private static final class Serial implements Dynamic.Target {
    private final ArrayDeque<Object> waiting = new ArrayDeque<>();
    private boolean busy;
    public boolean matches(String key) { return key.equals("execute(" + RUN + ")V"); }
    public Object call(Vm vm, String key, Object[] words) {
      synchronized (this) {
        waiting.add(Vm.ref(words[1]));
        if (busy) return null;
        busy = true;
      }
      next(vm);
      return null;
    }
    private void next(Vm vm) {
      Object task;
      synchronized (this) {
        task = waiting.poll();
        if (task == null) { busy = false; return; }
      }
      vm.call(of(vm).pool, "execute", "(" + RUN + ")V", Tasks.of(() -> {
        try { vm.call(task, "run", "()V"); }
        finally { next(vm); }
      }));
    }
  }

  private final Object pool;
  private final Obj serial = new Obj(EXECUTOR);

  private AsyncTasks(Vm vm) {
    pool = vm.callStatic("Ljava/util/concurrent/Executors;", "newCachedThreadPool", "()Ljava/util/concurrent/ExecutorService;");
    serial.data = new Serial();
  }
  private static AsyncTasks of(Vm vm) { return vm.state(AsyncTasks.class, AsyncTasks::new); }

  static Object field(Vm vm, String name) {
    return switch (name) {
      case "THREAD_POOL_EXECUTOR" -> of(vm).pool;
      case "SERIAL_EXECUTOR" -> of(vm).serial;
      default -> Platform.MISSING;
    };
  }

  private static Obj start(Vm vm, Obj self, Object executor, Object params) {
    State s = (State) self.data;
    if (s.status == 1) throw new Vm.Thrown(new IllegalStateException("Cannot execute task: the task is already running."));
    if (s.status == 2) throw new Vm.Thrown(new IllegalStateException(
        "Cannot execute task: the task has already been executed (a task can be executed only once)"));
    s.status = 1;
    vm.call(self, "onPreExecute", "()V");
    vm.call(executor, "execute", "(" + RUN + ")V", Tasks.of(() -> {
      synchronized (s) {
        if (s.cancelled) return; // cancel() has already told the main thread
        s.worker = Thread.currentThread();
      }
      Object result = vm.call(self, "doInBackground", "([" + O + ")" + O, params);
      synchronized (s) { s.worker = null; }
      finish(vm, self, s, result);
    }));
    return self;
  }

  private static void finish(Vm vm, Obj self, State s, Object result) {
    synchronized (s) {
      if (s.over) return;
      s.over = true;
      s.result = result;
    }
    s.done.countDown();
    vm.framework.loopers.postMain(() -> {
      if (s.cancelled) vm.call(self, "onCancelled", "(" + O + ")V", result);
      else vm.call(self, "onPostExecute", "(" + O + ")V", result);
      s.status = 2;
    });
  }

  private static Object await(State s, long time, Object unit) {
    try {
      if (unit == null) s.done.await();
      else if (!s.done.await(time, (TimeUnit) unit)) throw new Vm.Thrown(new TimeoutException());
    } catch (InterruptedException e) { throw new Vm.Thrown(e); }
    if (s.cancelled) throw new Vm.Thrown(new CancellationException());
    return s.result;
  }

  static Object call(Vm vm, String method, Obj self, Object[] a) {
    switch (method) {
      case "<init>()V", "<init>(Landroid/os/Handler;)V", "<init>(Landroid/os/Looper;)V" -> { self.data = new State(); return null; }
      case "execute(" + RUN + ")V" -> { vm.call(of(vm).serial, "execute", "(" + RUN + ")V", a[0]); return null; }
      case "execute([" + O + ")" + TYPE -> { return start(vm, self, of(vm).serial, a[0]); }
      case "executeOnExecutor(" + EXECUTOR + "[" + O + ")" + TYPE -> { return start(vm, self, a[0], a[1]); }
      case "onPreExecute()V", "onPostExecute(" + O + ")V", "onProgressUpdate([" + O + ")V", "onCancelled()V" -> { return null; }
      case "onCancelled(" + O + ")V" -> { vm.call(self, "onCancelled", "()V"); return null; }
    }
    if (self == null) return Platform.MISSING;
    State s = (State) self.data;
    switch (method) {
      case "publishProgress([" + O + ")V" -> {
        if (!s.cancelled) vm.framework.loopers.postMain(() -> vm.call(self, "onProgressUpdate", "([" + O + ")V", a[0]));
        return null;
      }
      case "isCancelled()Z" -> { return s.cancelled ? 1 : 0; }
      case "cancel(Z)Z" -> {
        boolean waiting;
        synchronized (s) {
          if (s.over || s.cancelled) return 0;
          s.cancelled = true;
          waiting = s.worker == null;
          if (!waiting && (int) a[0] != 0) s.worker.interrupt();
        }
        if (waiting) finish(vm, self, s, null);
        s.done.countDown(); // get() ends at once, also while the call still runs
        return 1;
      }
      case "get()" + O -> { return await(s, 0, null); }
      case "get(JLjava/util/concurrent/TimeUnit;)" + O -> { return await(s, (long) a[0], a[1]); }
      case "getStatus()Landroid/os/AsyncTask$Status;" -> {
        return vm.framework.graphics.constant("Landroid/os/AsyncTask$Status;", s.status == 0 ? "PENDING" : s.status == 1 ? "RUNNING" : "FINISHED");
      }
    }
    return Platform.MISSING;
  }
}

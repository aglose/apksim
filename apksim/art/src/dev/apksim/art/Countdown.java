package dev.apksim.art;

import dev.apksim.art.Vm.Obj;

/** A CountDownTimer posts on the looper of the constructing thread. Slow ticks skip missed intervals. */
final class Countdown implements Dynamic.Target {
  private final Framework app;
  private final Vm vm;
  private final Obj timer, handler = new Obj(Loopers.HANDLER);
  private Obj task;
  private final long duration, interval;
  private long deadline, generation;

  private Countdown(Vm vm, Obj timer, long duration, long interval) {
    this.vm = vm;
    app = vm.framework;
    this.timer = timer;
    this.duration = duration;
    this.interval = interval;
    if (interval <= 0) throw new Vm.Thrown(new IllegalArgumentException("nonpositive countdown interval"));
    app.loopers.invoke(Loopers.HANDLER, handler, "<init>()V", new Object[0]);
  }

  static Object invoke(Vm vm, Obj timer, String method, Object[] a) {
    if (method.equals("<init>(JJ)V")) {
      timer.data = new Countdown(vm, timer, (long) a[0], (long) a[1]);
      return null;
    }
    Countdown countdown = (Countdown) timer.data;
    return switch (method) {
      case "start()Landroid/os/CountDownTimer;" -> { countdown.restart(true); yield timer; }
      case "cancel()V" -> { countdown.restart(false); yield null; }
      default -> throw new UnsupportedOperationException("CountDownTimer." + method);
    };
  }

  private synchronized void restart(boolean start) {
    generation++;
    if (task != null) app.loopers.remove(handler, task);
    task = null;
    if (!start) return;
    deadline = app.now() + duration;
    if (duration <= 0) vm.call(timer, "onFinish", "()V");
    else {
      task = new Obj("Ljava/lang/Runnable;");
      task.data = this;
      app.loopers.post(handler, task, 0);
    }
  }

  public boolean matches(String key) { return key.equals("run()V"); }

  public synchronized Object call(Vm vm, String key, Object[] words) {
    if (words[0] != task) return null; // A cancellation may race with dequeue.
    long current = generation;
    long now = app.now(), left = deadline - now;
    if (left <= 0) vm.call(timer, "onFinish", "()V");
    else {
      vm.call(timer, "onTick", "(J)V", left);
      long elapsed = app.now() - now;
      long delay = Math.min(left - elapsed, interval - elapsed % interval);
      if (current == generation) app.loopers.post(handler, task, Math.max(0, delay));
    }
    return null;
  }
}

package dev.apksim.art;

import java.nio.file.Path;
import java.util.concurrent.*;
import java.util.regex.*;

/** Verify the app's own clocks and its worker-to-main handoff while the UI thread also sleeps. */
public final class TimerTest {
  public static void main(String[] args) throws Exception {
    Apk apk = Apk.read(Path.of(args[0]));
    // This activity calls finish() 300 ms after onCreate. Even if composing
    // the first frame runs long, the following turn must still finish cleanly.
    Vm exit = new Vm(apk.files(), apk.manifest().packageName());
    exit.resources.configure(Path.of(args[0]), "en-US");
    try (var workers = exit.threads) {
      var screen = exit.framework;
      screen.manifest = apk.manifest();
      screen.application(screen.manifest.application());
      long[] clock = {0};
      screen.clock = () -> clock[0] += 500;
      screen.launch(screen.manifest.activity("ExitActivity"));
      if (screen.finished() || screen.frames() == 0) throw new AssertionError("timer ran before first layout");
      screen.tick();
      if (!screen.finished()) throw new AssertionError("missed finish callback");
    }
    var manifest = apk.manifest();
    Vm vm = new Vm(apk.files(), manifest.packageName());
    Framework app = vm.framework;
    vm.resources.configure(Path.of(args[0]), "en-US");
    Semaphore wake = new Semaphore(0);
    vm.wakeup = wake::release;
    try (var workers = vm.threads) {
      app.manifest = manifest;
      app.application(manifest.application());
      app.launch(manifest.activity("TimerActivity"));
      for (String label : new String[]{"Sleep worker", "Sleep on main"}) {
        String result = app.command("tap-text " + label);
        if (!result.startsWith("tapped")) throw new AssertionError(label + " " + result);
      }
      // Other workers of the app wake the main thread too. The last wakeup has to be the one with the result.
      // Compose may draw the result a frame later, so a pending frame is waited for as the main loop waits for it.
      String nodes = app.nodes();
      long deadline = System.nanoTime() + TimeUnit.SECONDS.toNanos(20);
      boolean woken = false;
      while (!nodes.contains("20 x 100 ms took")) {
        long left = TimeUnit.NANOSECONDS.toMillis(deadline - System.nanoTime());
        if (left <= 0) throw new AssertionError("worker did not wake the UI");
        woken |= wake.tryAcquire(Math.min(app.nextDelay(), left), TimeUnit.MILLISECONDS);
        workers.checkFailure();
        app.tick();
        nodes = app.nodes();
      }
      if (!woken) throw new AssertionError("worker did not wake the UI");
      Matcher m = Pattern.compile("20 x 100 ms took (\\d+) ms of wall time, clock moved (\\d+) ms").matcher(nodes);
      if (!m.find() || Long.parseLong(m.group(1)) < 1950
          || Math.abs(Long.parseLong(m.group(1)) - Long.parseLong(m.group(2))) > 100
          || !nodes.contains("500 ms deadline after")) throw new AssertionError(nodes);
      // A job runs its service on the main thread once its latency is over, and is then gone.
      String owner = Jobs.BUILDER, service = manifest.packageName() + ".TripSyncJob", flag = "(Ljava/lang/String;Z)Z";
      var builder = vm.construct(owner, "(ILandroid/content/ComponentName;)V", 7, Component.peer(new Component(manifest.packageName(), service)));
      vm.call(builder, "setMinimumLatency", "(J)" + owner, 1L);
      var scheduler = vm.allocate(Jobs.SCHEDULER);
      vm.call(scheduler, "schedule", "(" + Jobs.INFO + ")I", vm.call(builder, "build", "()" + Jobs.INFO));
      // Other messages are due as well: give the queue the turns it needs.
      for (int i = 0; i < 1000 && vm.call(scheduler, "getPendingJob", "(I)" + Jobs.INFO, 7) != null; i++) { Thread.sleep(5); app.tick(); }
      var saved = vm.call(app.stack.peek().activity, "getSharedPreferences", "(Ljava/lang/String;I)Landroid/content/SharedPreferences;", "background", 0);
      if ((int) vm.call(saved, "getBoolean", flag, "job", 0) != 1 || vm.call(scheduler, "getPendingJob", "(I)" + Jobs.INFO, 7) != null)
        throw new AssertionError("the job did not run");
      var clock = app.clock;
      app.clock = () -> clock.getAsLong() + 61_000;
      for (int i = 0; i < 1000 && !app.nodes().contains("timer: finished after"); i++) { Thread.sleep(5); app.tick(); }
      if (!app.nodes().contains("timer: finished after")) throw new AssertionError(app.nodes());
      System.out.println("Timer and UI wakeup passed, " + m.group());
    }
  }
}

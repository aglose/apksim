package dev.apksim;

import dev.apksim.net.Backlog;
import dev.apksim.net.Net;
import dev.apksim.rec.Rec;
import java.nio.file.Path;
import java.util.ArrayDeque;
import java.util.LinkedHashMap;
import java.util.Map;
import java.util.Set;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.TimeUnit;

/** One disposable JVM per case. Only the real fatal handler should halt it with status 10. */
public final class CrashCapture {
  // Release each worker when the caller actually waits for it. A fixed delay could let a slow
  // caller save everything without waiting. The parent times out the whole child if it hangs.
  private static void untilWaiting(Thread caller, Class<?> owner, String method) {
    while (true) {
      if (caller.getState() == Thread.State.TIMED_WAITING) {
        for (StackTraceElement frame : caller.getStackTrace()) {
          if (frame.getClassName().equals(owner.getName()) && frame.getMethodName().equals(method)) return;
        }
      }
      java.util.concurrent.locks.LockSupport.parkNanos(1_000_000);
    }
  }

  private static void startSave(Thread caller) throws Exception {
    FlightRecorder recorder = new FlightRecorder(new android.app.Application(), new ArrayDeque<>(), null);
    CountDownLatch writing = new CountDownLatch(1);
    // Supply a device snapshot in place of Android's display and pause its serialization on the save worker.
    var device = new LinkedHashMap<String, Object>() {
      @Override public Set<Map.Entry<String, Object>> entrySet() {
        writing.countDown();
        untilWaiting(caller, FlightRecorder.class, "awaitSaves");
        return super.entrySet();
      }
    };
    device.put("name", "prior");
    var field = FlightRecorder.class.getDeclaredField("deviceNow");
    field.setAccessible(true);
    field.set(recorder, device);
    recorder.save(120, Path.of("prior.apkrec").toAbsolutePath().toString());
    if (!writing.await(5, TimeUnit.SECONDS)) throw new AssertionError("save worker did not start");
  }

  public static void main(String[] args) throws Exception {
    Thread caller = Thread.currentThread();
    boolean keep = args[0].equals("keep");
    if (args[0].equals("standalone")) System.setProperty("apksim.network", "record:out.har");
    else System.setProperty("apksim.rec", "net");
    System.setProperty("apksim.rec.crashId", "123456abcdef");
    System.setProperty("apksim.rec.crashDir", Path.of("").toAbsolutePath().toString());
    Net.configure();
    Rec.launch();
    if (args[0].equals("running")) startSave(caller);
    if (keep) System.setProperty("apksim.crashes", "log");
    else Backlog.queue(() -> untilWaiting(caller, Net.class, "drain"));
    Crashes.install();
    if (args[1].equals("interrupted")) caller.interrupt();
    Crashes.mainThreadDied(new IllegalStateException("synthetic failure"));
    if (!keep || !caller.isInterrupted()) throw new AssertionError("unexpected return or lost interrupt");
  }
}

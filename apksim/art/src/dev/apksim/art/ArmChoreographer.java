package dev.apksim.art;

import java.util.ArrayList;
import java.util.HashMap;
import java.util.List;
import java.util.Map;

/** Native frames use the guest's CLOCK_MONOTONIC even when a test skips Java uptime.
 * The looper monitor protects both the callbacks and pollOnce's decision to sleep. */
final class ArmChoreographer {
  private final ArmRuntime rt;
  private final ArmLooper looper;
  private final Loopers loops;
  private final Map<Long, Clock> clocks = new HashMap<>();

  ArmChoreographer(ArmRuntime rt, ArmLooper looper) {
    this.rt = rt;
    this.looper = looper;
    loops = rt.vm.framework.loopers;
  }

  private enum Kind { RATE, FRAME, VSYNC }
  private record Callback(Kind kind, long address, long data, long due) {}

  private final class Clock {
    final Vm.Obj queue;
    final Vm.Obj tick = Loopers.frameTask(this::dispatch);
    final List<Callback> callbacks = new ArrayList<>();
    long next = Long.MAX_VALUE;

    Clock(Vm.Obj queue) { this.queue = queue; }

    void schedule(long due) {
      if (due == next) return;
      next = due;
      looper.notifyAll(); // even a Java looper can be inside pollOnce
      if (queue == null) return;
      loops.remove(queue, tick);
      if (due != Long.MAX_VALUE) {
        long delay = Math.max(0, due - System.nanoTime());
        loops.postAtNanos(queue, tick, rt.vm.framework.nowNanos() + delay, true);
      }
    }

    void reschedule() {
      long due = Long.MAX_VALUE;
      for (Callback c : callbacks) due = Math.min(due, c.due);
      schedule(due);
    }

    void dispatch() {
      Runnable batch;
      synchronized (looper) {
        long now = System.nanoTime();
        if (now < next) {
          // A Java clock jump can make a tick due before the native clock reaches it.
          next = Long.MAX_VALUE;
          reschedule();
          return;
        }
        batch = take(now);
      }
      batch.run();
    }

    // Detach a whole frame before calling out. A callback may post again or enter pollOnce.
    Runnable take(long now) {
      long period = rt.vm.framework.frameNanos();
      long time = Math.max(next, now - Math.floorMod(now, period));
      List<Callback> batch = new ArrayList<>();
      callbacks.removeIf(c -> {
        if (c.due > time) return false;
        batch.add(c);
        return true;
      });
      reschedule();
      return () -> run(batch, time);
    }
  }

  private void run(List<Callback> batch, long time) {
    long period = rt.vm.framework.displayFrameNanos();
    for (Callback c : batch) if (c.kind == Kind.RATE) rt.function(c.address, period, c.data);
    for (Callback c : batch) {
      if (c.kind == Kind.FRAME) rt.function(c.address, time, c.data);
      if (c.kind == Kind.VSYNC) {
        // One timeline, valid for the duration of this callback only.
        rt.mem.idle.enter();
        try {
          long frame = rt.mem.allocate(16);
          try {
            rt.mem.write(frame, 8, time);
            rt.mem.write(frame + 8, 8, period);
            rt.function(c.address, frame, c.data);
          } finally { rt.mem.free(frame); }
        } finally { rt.mem.idle.leave(); }
      }
    }
  }

  void detach(long id) {
    Clock clock = clocks.remove(id);
    if (clock != null) clock.schedule(Long.MAX_VALUE);
  }

  long next(long id) {
    Clock clock = clocks.get(id);
    return clock == null ? Long.MAX_VALUE : clock.next;
  }

  Runnable take(long id, long now) { return clocks.get(id).take(now); }

  private long post(long[] x, Kind kind, long delayMs) {
    synchronized (looper) {
      Clock clock = clocks.get(x[0]);
      if (clock == null || x[1] == 0) return 0;
      long period = rt.vm.framework.frameNanos();
      long due = System.nanoTime() + delayMs * 1_000_000L;
      due += period - Math.floorMod(due, period);
      clock.callbacks.add(new Callback(kind, x[1], x[2], due));
      if (due < clock.next) clock.schedule(due);
      return 0;
    }
  }

  ArmImport bind(String name) {
    return switch (name) {
      case "AChoreographer_getInstance" -> (cpu, s) -> {
        synchronized (looper) {
          long id = looper.forThread(cpu.tls, false);
          if (id != 0) clocks.computeIfAbsent(id, ignored -> new Clock(loops.looper()));
          return id;
        }
      };
      case "AChoreographer_postFrameCallback", "AChoreographer_postFrameCallback64" ->
          (cpu, s) -> post(cpu.x, Kind.FRAME, 0);
      case "AChoreographer_postFrameCallbackDelayed" ->
          (cpu, s) -> post(cpu.x, Kind.FRAME, Math.min(0xffffffffL, Math.max(0, cpu.x[3])));
      case "AChoreographer_postFrameCallbackDelayed64" -> (cpu, s) -> post(cpu.x, Kind.FRAME, cpu.x[3] & 0xffffffffL);
      case "AChoreographer_postVsyncCallback" -> (cpu, s) -> post(cpu.x, Kind.VSYNC, 0);
      // The display has a single mode. A registration gets its initial rate once.
      case "AChoreographer_registerRefreshRateCallback" -> (cpu, s) -> post(cpu.x, Kind.RATE, 0);
      case "AChoreographer_unregisterRefreshRateCallback" -> (cpu, s) -> {
        synchronized (looper) {
          Clock clock = clocks.get(cpu.x[0]);
          if (clock != null && clock.callbacks.removeIf(c ->
              c.kind == Kind.RATE && c.address == cpu.x[1] && c.data == cpu.x[2])) clock.reschedule();
          return 0;
        }
      };
      case "AChoreographerFrameCallbackData_getFrameTimeNanos" -> (cpu, s) -> rt.mem.read(cpu.x[0], 8);
      case "AChoreographerFrameCallbackData_getFrameTimelinesLength" -> (cpu, s) -> 1;
      case "AChoreographerFrameCallbackData_getPreferredFrameTimelineIndex" -> (cpu, s) -> 0;
      case "AChoreographerFrameCallbackData_getFrameTimelineVsyncId",
           "AChoreographerFrameCallbackData_getFrameTimelineDeadlineNanos",
           "AChoreographerFrameCallbackData_getFrameTimelineExpectedPresentationTimeNanos" -> (cpu, s) -> {
        if (cpu.x[1] != 0) return -1;
        long time = rt.mem.read(cpu.x[0], 8), period = rt.mem.read(cpu.x[0] + 8, 8);
        if (name.endsWith("VsyncId")) return time / period;
        return time + period - (name.endsWith("DeadlineNanos") ? period / 8 : 0);
      };
      default -> null;
    };
  }
}

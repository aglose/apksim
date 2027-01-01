package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.List;
import java.util.Map;

/**
 * Choreographer: one instance for each looper, on the grid of the display's configured frame rate (default 120 Hz).
 * Callbacks posted for a frame all run in it with the same frame time. One posted while a frame runs waits for the next.
 */
final class FrameCallbacks {
  static final String CHOREOGRAPHER = "Landroid/view/Choreographer;";
  static final String DATA = "Landroid/view/Choreographer$FrameData;";
  static final String TIMELINE = "Landroid/view/Choreographer$FrameTimeline;";
  private static final long MS = 1_000_000;

  private record Callback(Object target, boolean vsync, long due) {}

  private final Map<Obj, Clock> clocks = new HashMap<>();
  /** Whether the main thread ran the callbacks of a frame since this was last cleared. */
  boolean ran;

  private final class Clock {
    final Vm vm;
    final Obj looper, peer = new Obj(CHOREOGRAPHER);
    final List<Callback> pending = new ArrayList<>();
    final Obj tick = Loopers.frameTask(this::frame);
    long scheduled = Long.MAX_VALUE, last;

    Clock(Vm vm, Obj looper) {
      this.vm = vm;
      this.looper = looper;
      peer.data = this;
    }

    // The next line of the nanosecond vsync grid after a time.
    synchronized void schedule() {
      long due = pending.stream().mapToLong(Callback::due).min().orElse(Long.MAX_VALUE);
      if (due == Long.MAX_VALUE) return;
      long frameNs = vm.framework.frameNanos();
      long now = vm.framework.nowNanos();
      long line = Math.max((Math.max(now, due) / frameNs + 1) * frameNs, last + frameNs);
      if (line < now || line >= scheduled) return;
      vm.framework.loopers.remove(looper, tick);
      scheduled = line;
      vm.framework.loopers.postAtNanos(looper, tick, line, true);
    }

    void frame() {
      List<Callback> run = new ArrayList<>();
      synchronized (this) {
        // Late callbacks still get the line they were due at, as long as it is the latest one.
        long frameNs = vm.framework.frameNanos();
        long now = vm.framework.nowNanos();
        if (now < scheduled) return; // the cap changed after this tick was dequeued
        last = Math.max(scheduled, now / frameNs * frameNs);
        scheduled = Long.MAX_VALUE;
        for (Callback c : pending) if (c.due <= last) run.add(c);
      }
      boolean trace = ArtTracer.enabled;
      if (trace) ArtTracer.beginSection("view", "Choreographer#doFrame");
      try {
        for (Callback c : run) {
          // An earlier callback of this frame may have removed it.
          synchronized (this) { if (!pending.remove(c)) continue; }
          if (!c.vsync) { vm.call(c.target, "doFrame", "(J)V", last); continue; }
          Obj data = new Obj(DATA);
          data.data = last;
          vm.call(c.target, "onVsync", "(" + DATA + ")V", data);
        }
      } finally {
        if (trace) ArtTracer.endSection("view");
      }
      if (vm.threads.isMain()) ran = true;
      schedule();
    }
  }

  void rateChanged() {
    synchronized (clocks) {
      for (Clock clock : clocks.values()) synchronized (clock) {
        if (clock.scheduled == Long.MAX_VALUE) continue;
        clock.vm.framework.loopers.remove(clock.looper, clock.tick);
        clock.scheduled = Long.MAX_VALUE;
        clock.schedule();
      }
    }
  }

  private Clock clock(Vm vm) {
    Obj looper = vm.framework.loopers.looper();
    if (looper == null) throw new Vm.Thrown(new IllegalStateException("The current thread must have a looper!"));
    synchronized (clocks) { return clocks.computeIfAbsent(looper, key -> new Clock(vm, looper)); }
  }

  /** Runs once in the next frame, for the engine's own use on the main thread. */
  void post(Vm vm, Object callback) {
    Clock clock = clock(vm);
    synchronized (clock) { clock.pending.add(new Callback(callback, false, vm.framework.nowNanos())); }
    clock.schedule();
  }

  Object invoke(Vm vm, Obj self, String method, Object[] a) {
    if (method.equals("getInstance()" + CHOREOGRAPHER)) return clock(vm).peer;
    switch (method) {
      case "postFrameCallback(Landroid/view/Choreographer$FrameCallback;)V",
           "postFrameCallbackDelayed(Landroid/view/Choreographer$FrameCallback;J)V",
           "postVsyncCallback(Landroid/view/Choreographer$VsyncCallback;)V" -> {
        if (a[0] == null) throw new Vm.Thrown(new IllegalArgumentException("callback must not be null"));
        Clock clock = (Clock) self.data;
        long delay = a.length == 1 ? 0 : Math.max(0, (long) a[1]);
        long now = vm.framework.nowNanos();
        long dueNs = delay > (Long.MAX_VALUE - now) / MS ? Long.MAX_VALUE : now + delay * MS;
        synchronized (clock) { clock.pending.add(new Callback(a[0], method.startsWith("postVsync"), dueNs)); }
        clock.schedule();
      }
      case "removeFrameCallback(Landroid/view/Choreographer$FrameCallback;)V",
           "removeVsyncCallback(Landroid/view/Choreographer$VsyncCallback;)V" -> {
        Clock clock = (Clock) self.data;
        boolean vsync = method.startsWith("removeVsync");
        synchronized (clock) { clock.pending.removeIf(c -> c.target == a[0] && c.vsync == vsync); }
      }
      case "getFrameTimeNanos()J", "getExpectedPresentationTimeNanos()J", "getDeadlineNanos()J" -> {
        return self.data instanceof Clock clock ? clock.last : self.data;
      }
      case "getVsyncId()J" -> { return (long) self.data / vm.framework.frameNanos(); }
      case "getFrameTimelines()[" + TIMELINE, "getPreferredFrameTimeline()" + TIMELINE -> {
        Obj timeline = new Obj(TIMELINE);
        timeline.data = (long) self.data + vm.framework.frameNanos();
        if (method.startsWith("getPreferred")) return timeline;
        Obj[] result = {timeline};
        vm.registerArray(result, "[" + TIMELINE);
        return result;
      }
      default -> throw new UnsupportedOperationException("Choreographer." + method);
    }
    return null;
  }
}

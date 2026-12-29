package dev.apksim.art;

import java.util.ArrayDeque;
import java.util.HashMap;
import java.util.Map;

/** NativeActivity input. Guest handles are opaque, and the looper lock protects the queue,
 * the readiness bit and the events a consumer owns until finishEvent. */
final class ArmInput {
  private final ArmMemory mem;
  private final ArmLooper looper;
  private final Map<Long, Queue> queues = new HashMap<>();
  private final Map<Long, Delivery> inFlight = new HashMap<>();
  private record Delivery(Queue queue, Object event) {}

  ArmInput(ArmMemory mem, ArmLooper looper) {
    this.mem = mem;
    this.looper = looper;
  }

  Queue create(Screen screen) {
    synchronized (looper) {
      Queue queue = new Queue(screen);
      queues.put(queue.handle, queue);
      return queue;
    }
  }

  final class Queue {
    final long handle = mem.allocate(8);
    private final Screen screen;
    private final ArmLooper.Signal signal = looper.new Signal();
    private final ArrayDeque<Object> pending = new ArrayDeque<>();
    private boolean closed;
    private int outstanding;

    private Queue(Screen screen) { this.screen = screen; }

    boolean offer(Object event) {
      synchronized (looper) {
        if (closed || pending.size() + outstanding >= 1024) return false;
        if (event instanceof Motion motion) pending.add(motion.copy());
        else if (event instanceof Keys key) pending.add(Keys.changeAction(screen.vm, key, key.action));
        else return false;
        signal.set(true);
        return true;
      }
    }

    private int take(long out) {
      if (out == 0) return -22;
      if (pending.isEmpty()) return -11;
      long address = mem.allocate(8);
      try { mem.write(out, 8, address); }
      catch (RuntimeException | Error failure) { mem.free(address); throw failure; }
      inFlight.put(address, new Delivery(this, pending.remove()));
      outstanding++;
      signal.set(!pending.isEmpty());
      return 0;
    }

    private void finish(long address, boolean handled) {
      Delivery delivery = inFlight.get(address);
      if (delivery == null || delivery.queue != this) return;
      inFlight.remove(address);
      outstanding--;
      mem.free(address);
      // An unhandled key still gets ordinary Activity dispatch, including back navigation.
      if (!handled && delivery.event instanceof Keys key) screen.fw.loopers.postMain(() -> {
        if (!closed && screen.resumed) screen.vm.call(screen.activity, "dispatchKeyEvent", "(" + Keys.TYPE + ")Z", key.peer);
      });
    }

    void close() {
      synchronized (looper) {
        if (closed) return;
        closed = true;
        queues.remove(handle);
        pending.clear();
        signal.close();
        inFlight.entrySet().removeIf(entry -> {
          if (entry.getValue().queue != this) return false;
          mem.free(entry.getKey());
          return true;
        });
        mem.free(handle);
      }
    }
  }

  ArmImport bind(String name) {
    return switch (name) {
      case "AInputQueue_attachLooper", "AInputQueue_detachLooper", "AInputQueue_hasEvents",
          "AInputQueue_getEvent", "AInputQueue_preDispatchEvent", "AInputQueue_finishEvent" ->
          (cpu, s) -> queue(name, cpu.x);
      case "AInputEvent_getType", "AInputEvent_getDeviceId", "AInputEvent_getSource",
          "AKeyEvent_getAction", "AKeyEvent_getFlags", "AKeyEvent_getKeyCode", "AKeyEvent_getScanCode",
          "AKeyEvent_getMetaState", "AKeyEvent_getRepeatCount", "AKeyEvent_getDownTime", "AKeyEvent_getEventTime",
          "AMotionEvent_getAction", "AMotionEvent_getFlags", "AMotionEvent_getMetaState", "AMotionEvent_getButtonState",
          "AMotionEvent_getActionButton", "AMotionEvent_getClassification", "AMotionEvent_getEdgeFlags",
          "AMotionEvent_getDownTime", "AMotionEvent_getEventTime", "AMotionEvent_getXOffset", "AMotionEvent_getYOffset",
          "AMotionEvent_getXPrecision", "AMotionEvent_getYPrecision", "AMotionEvent_getPointerCount", "AMotionEvent_getPointerId",
          "AMotionEvent_getToolType", "AMotionEvent_getRawX", "AMotionEvent_getRawY", "AMotionEvent_getX", "AMotionEvent_getY",
          "AMotionEvent_getPressure", "AMotionEvent_getSize", "AMotionEvent_getTouchMajor", "AMotionEvent_getTouchMinor",
          "AMotionEvent_getToolMajor", "AMotionEvent_getToolMinor", "AMotionEvent_getOrientation",
          "AMotionEvent_getAxisValue", "AMotionEvent_getHistorySize" -> (cpu, s) -> read(name, cpu);
      default -> null;
    };
  }

  private long queue(String name, long[] x) {
    synchronized (looper) {
      Queue q = queues.get(x[0]);
      if (q == null) return -22;
      switch (name) {
        case "AInputQueue_attachLooper" -> q.signal.attach(x[1], (int) x[2], x[3], x[4]);
        case "AInputQueue_detachLooper" -> q.signal.detach();
        case "AInputQueue_hasEvents" -> { return q.pending.isEmpty() ? 0 : 1; }
        case "AInputQueue_getEvent" -> { return q.take(x[1]); }
        case "AInputQueue_preDispatchEvent" -> { return 0; } // no native IME
        case "AInputQueue_finishEvent" -> q.finish(x[1], (int) x[2] != 0);
      }
      return 0;
    }
  }

  private long read(String name, ArmCpu cpu) {
    Delivery delivery;
    synchronized (looper) { delivery = inFlight.get(cpu.x[0]); }
    if (delivery == null) return 0;
    if (delivery.event instanceof Keys k) return switch (name) {
      case "AInputEvent_getType" -> 1;
      case "AInputEvent_getDeviceId" -> k.device;
      case "AInputEvent_getSource" -> k.source;
      case "AKeyEvent_getAction" -> k.action;
      case "AKeyEvent_getFlags" -> k.flags;
      case "AKeyEvent_getKeyCode" -> k.code;
      case "AKeyEvent_getScanCode" -> k.scan;
      case "AKeyEvent_getMetaState" -> k.meta;
      case "AKeyEvent_getRepeatCount" -> k.repeat;
      case "AKeyEvent_getDownTime" -> k.down * 1_000_000;
      case "AKeyEvent_getEventTime" -> k.when * 1_000_000;
      default -> 0;
    };
    Motion m = (Motion) delivery.event;
    int i = (int) cpu.x[1];
    return switch (name) {
      case "AInputEvent_getType" -> 2;
      case "AInputEvent_getDeviceId" -> m.device;
      case "AInputEvent_getSource" -> m.source;
      case "AMotionEvent_getAction" -> m.action;
      case "AMotionEvent_getFlags" -> m.flags;
      case "AMotionEvent_getMetaState" -> m.meta;
      case "AMotionEvent_getButtonState" -> m.buttons;
      case "AMotionEvent_getActionButton" -> m.actionButton;
      case "AMotionEvent_getClassification" -> m.getClassification();
      case "AMotionEvent_getEdgeFlags" -> m.edges;
      case "AMotionEvent_getDownTime" -> m.down * 1_000_000;
      case "AMotionEvent_getEventTime" -> m.getEventTimeNanos();
      case "AMotionEvent_getPointerCount" -> m.ids.length;
      case "AMotionEvent_getPointerId" -> i >= 0 && i < m.ids.length ? m.id(i) : -1;
      case "AMotionEvent_getToolType" -> m.tool;
      case "AMotionEvent_getHistorySize" -> 0; // injected events are not batched
      default -> ArmMath.result(cpu, coordinate(name, m, i, (int) cpu.x[2]), true);
    };
  }

  private static float coordinate(String name, Motion m, int i, int pointer) {
    return switch (name) {
      case "AMotionEvent_getXOffset" -> m.getX() - m.getRawX();
      case "AMotionEvent_getYOffset" -> m.getY() - m.getRawY();
      case "AMotionEvent_getXPrecision", "AMotionEvent_getYPrecision" -> 1;
      case "AMotionEvent_getAxisValue" -> pointer < 0 || pointer >= m.ids.length ? 0 : m.getAxisValue(i, pointer);
      default -> i < 0 || i >= m.ids.length ? 0 : switch (name) {
        case "AMotionEvent_getRawX" -> m.getRawX(i);
        case "AMotionEvent_getRawY" -> m.getRawY(i);
        case "AMotionEvent_getX" -> m.getX(i);
        case "AMotionEvent_getY" -> m.getY(i);
        case "AMotionEvent_getPressure" -> m.getPressure(i);
        case "AMotionEvent_getSize" -> m.getSize(i);
        case "AMotionEvent_getTouchMajor", "AMotionEvent_getTouchMinor", "AMotionEvent_getToolMajor", "AMotionEvent_getToolMinor" -> 20;
        default -> 0;
      };
    };
  }
}

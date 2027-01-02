package dev.apksim.art;

import dev.apksim.art.Vm.Obj;

/** GestureDetector and ScaleGestureDetector over the frame loop's clock. */
final class Gestures {
  private static final String EVENT = "(" + Motion.TYPE + ")Z", MOVE = "(" + Motion.TYPE + Motion.TYPE + "FF)Z";
  private Gestures() {}

  /** The listeners an app extends for the few callbacks it needs. The rest answer that nothing was used. */
  static final class Simple implements Hosts.Peer {
    Simple(Vm vm, Obj peer) {}
    boolean onSingleTapUp(Motion e) { return false; }
    void onLongPress(Motion e) {}
    boolean onScroll(Motion a, Motion b, float x, float y) { return false; }
    boolean onFling(Motion a, Motion b, float x, float y) { return false; }
    void onShowPress(Motion e) {}
    boolean onDown(Motion e) { return false; }
    boolean onDoubleTap(Motion e) { return false; }
    boolean onDoubleTapEvent(Motion e) { return false; }
    boolean onSingleTapConfirmed(Motion e) { return false; }
    boolean onContextClick(Motion e) { return false; }
  }
  static final class SimpleScale implements Hosts.Peer {
    SimpleScale(Vm vm, Obj peer) {}
    boolean onScale(Scale s) { return false; }
    boolean onScaleBegin(Scale s) { return true; }
    void onScaleEnd(Scale s) {}
  }

  static final class Detector implements Hosts.Peer {
    static final String TYPE = "Landroid/view/GestureDetector;";
    static final String SIMPLE = "Landroid/view/GestureDetector$SimpleOnGestureListener;";
    private final Vm vm;
    private Object listener, doubleTap, contextClick;
    private boolean longPress = true, inLongPress, inTap, inBigger, doubling, down, defer;
    private Motion.Velocity velocity;
    private Motion first, lastUp;
    private float focusX, focusY, startX, startY;
    private Object pressTimer, longTimer, tapTimer;
    Detector(Vm vm, Obj peer) { this.vm = vm; }

    private void start(Object listener) {
      if (listener == null) throw new Vm.Thrown(new NullPointerException("OnGestureListener must not be null"));
      this.listener = listener;
      if (vm.isInstance(listener, "Landroid/view/GestureDetector$OnDoubleTapListener;")) doubleTap = listener;
      if (vm.isInstance(listener, "Landroid/view/GestureDetector$OnContextClickListener;")) contextClick = listener;
    }
    void init(Obj context, Object listener) { start(listener); }
    void init(Obj context, Object listener, Obj handler) { start(listener); }
    void init(Obj context, Object listener, Obj handler, boolean unused) { start(listener); }
    void init(Object listener) { start(listener); }
    @Hosts.Sig("(Landroid/view/GestureDetector$OnGestureListener;Landroid/os/Handler;)") void init(Object listener, Obj handler) { start(listener); }
    void setOnDoubleTapListener(Object o) { doubleTap = o; }
    void setContextClickListener(Object o) { contextClick = o; }
    void setIsLongpressEnabled(boolean v) { longPress = v; }
    boolean isLongpressEnabled() { return longPress; }
    boolean onGenericMotionEvent(Motion e) { return false; }

    private boolean tell(Object to, String name, Motion e) { return (int) vm.call(to, name, EVENT, e.peer) != 0; }
    private void cancelTimers() { pressTimer = longTimer = tapTimer = null; }
    private void cancel() {
      cancelTimers();
      velocity = null;
      doubling = down = inTap = inBigger = defer = inLongPress = false;
    }

    boolean onTouchEvent(Motion e) {
      if (velocity == null) velocity = Motion.Velocity.obtain(vm);
      velocity.addMovement(e);
      int action = e.masked(), skip = action == 6 ? e.actionIndex() : -1, count = e.ids.length;
      float x = 0, y = 0;
      for (int i = 0; i < count; i++) if (i != skip) { x += e.x(i); y += e.y(i); }
      int div = skip < 0 ? count : count - 1;
      x /= div;
      y /= div;
      boolean handled = false;
      switch (action) {
        case 5 -> { focusX = startX = x; focusY = startY = y; cancelTimers(); doubling = inTap = inBigger = inLongPress = defer = false; }
        case 6 -> { focusX = startX = x; focusY = startY = y; }
        case 0 -> {
          if (doubleTap != null) {
            boolean pending = tapTimer != null;
            tapTimer = null;
            if (first != null && lastUp != null && pending && near(e)) {
              doubling = true;
              handled = tell(doubleTap, "onDoubleTap", first) | tell(doubleTap, "onDoubleTapEvent", e);
            } else timer(2, 300, e);
          }
          focusX = startX = x;
          focusY = startY = y;
          first = e.copy();
          inTap = inBigger = down = true;
          inLongPress = defer = false;
          if (longPress) timer(1, 500, first);
          timer(0, 100, first);
          handled |= tell(listener, "onDown", e);
        }
        case 2 -> {
          if (inLongPress) break;
          float sx = focusX - x, sy = focusY - y;
          if (doubling) handled = tell(doubleTap, "onDoubleTapEvent", e);
          else if (inTap) {
            float dx = x - startX, dy = y - startY, d = dx * dx + dy * dy;
            if (d > 16 * 16) {
              handled = scroll(e, sx, sy);
              focusX = x;
              focusY = y;
              inTap = false;
              cancelTimers();
            }
            if (d > 32 * 32) inBigger = false;
          } else if (Math.abs(sx) >= 1 || Math.abs(sy) >= 1) {
            handled = scroll(e, sx, sy);
            focusX = x;
            focusY = y;
          }
        }
        case 1 -> {
          down = false;
          Motion up = e.copy();
          if (doubling) handled = tell(doubleTap, "onDoubleTapEvent", e);
          else if (inLongPress) inLongPress = false;
          else if (inTap) {
            handled = tell(listener, "onSingleTapUp", e);
            if (defer && doubleTap != null) tell(doubleTap, "onSingleTapConfirmed", e);
          } else {
            velocity.computeCurrentVelocity(1000, 16000);
            float vx = velocity.getXVelocity(e.id(0)), vy = velocity.getYVelocity(e.id(0));
            if (Math.abs(vx) > 100 || Math.abs(vy) > 100)
              handled = (int) vm.call(listener, "onFling", MOVE, first == null ? null : first.peer, e.peer, Float.floatToIntBits(vx), Float.floatToIntBits(vy)) != 0;
          }
          lastUp = up;
          velocity = null;
          doubling = defer = false;
          pressTimer = longTimer = null;
        }
        case 3 -> cancel();
        default -> {}
      }
      return handled;
    }
    private boolean scroll(Motion e, float dx, float dy) {
      return (int) vm.call(listener, "onScroll", MOVE, first == null ? null : first.peer, e.peer, Float.floatToIntBits(dx), Float.floatToIntBits(dy)) != 0;
    }
    private boolean near(Motion e) {
      long gap = e.when - lastUp.when;
      float dx = first.x() - e.x(), dy = first.y() - e.y();
      return inBigger && gap <= 300 && gap >= 40 && dx * dx + dy * dy < 200 * 200;
    }
    private void timer(int kind, int delay, Motion e) {
      Object token = new Object();
      if (kind == 0) pressTimer = token; else if (kind == 1) longTimer = token; else tapTimer = token;
      vm.framework.loopers.postMain(() -> {
        if ((kind == 0 ? pressTimer : kind == 1 ? longTimer : tapTimer) != token) return;
        switch (kind) {
          case 0 -> { pressTimer = null; vm.call(listener, "onShowPress", "(" + Motion.TYPE + ")V", first.peer); }
          case 1 -> {
            tapTimer = longTimer = null;
            defer = false;
            inLongPress = true;
            vm.call(listener, "onLongPress", "(" + Motion.TYPE + ")V", first.peer);
          }
          default -> {
            tapTimer = null;
            if (doubleTap == null) return;
            if (!down) tell(doubleTap, "onSingleTapConfirmed", first); else defer = true;
          }
        }
      }, delay);
    }

    /** SimpleOnGestureListener: every callback declines. */
    static Object simple(String method) {
      return switch (method.substring(0, method.indexOf('('))) {
        case "<init>", "onLongPress", "onShowPress" -> null;
        case "onDown", "onSingleTapUp", "onFling", "onScroll", "onDoubleTap", "onDoubleTapEvent", "onSingleTapConfirmed", "onContextClick" -> 0;
        default -> throw new UnsupportedOperationException(SIMPLE + "." + method);
      };
    }
  }

  static final class Scale implements Hosts.Peer {
    static final String TYPE = "Landroid/view/ScaleGestureDetector;";
    static final String SIMPLE = "Landroid/view/ScaleGestureDetector$SimpleOnScaleGestureListener;";
    private final Vm vm;
    private final Obj peer;
    private Object listener;
    private float focusX, focusY, span, previous, initial, spanX, spanY, previousX, previousY;
    private boolean active, quick = true, stylus = true, quickMode;
    private long time, last;
    Scale(Vm vm, Obj peer) { this.vm = vm; this.peer = peer; }
    void init(Obj context, Object listener) { this.listener = listener; }
    void init(Obj context, Object listener, Obj handler) { this.listener = listener; }

    boolean onTouchEvent(Motion e) {
      time = e.when;
      int action = e.masked();
      boolean end = action == 1 || action == 3;
      if (action == 0 || end) {
        if (active) { tell("onScaleEnd", "(" + TYPE + ")V"); active = false; initial = 0; }
        if (end) return true;
      }
      boolean changed = action == 0 || action == 6 || action == 5;
      int skip = action == 6 ? e.actionIndex() : -1, n = e.ids.length, div = skip < 0 ? n : n - 1;
      float x = 0, y = 0;
      for (int i = 0; i < n; i++) if (i != skip) { x += e.x(i); y += e.y(i); }
      x /= div;
      y /= div;
      float devX = 0, devY = 0;
      for (int i = 0; i < n; i++) if (i != skip) { devX += Math.abs(e.x(i) - x); devY += Math.abs(e.y(i) - y); }
      float sx = devX / div * 2, sy = devY / div * 2, s = (float) Math.hypot(sx, sy);
      boolean was = active;
      focusX = x;
      focusY = y;
      int min = 54;
      if (active && (s < min || changed)) {
        tell("onScaleEnd", "(" + TYPE + ")V");
        active = false;
        initial = s;
      }
      if (changed) { spanX = previousX = sx; spanY = previousY = sy; initial = span = previous = s; }
      if (!active && s >= min && (was || Math.abs(s - initial) > 32)) {
        spanX = previousX = sx;
        spanY = previousY = sy;
        span = previous = s;
        last = time;
        active = (int) tell("onScaleBegin", "(" + TYPE + ")Z") != 0;
      }
      if (action == 2) {
        spanX = sx;
        spanY = sy;
        span = s;
        if (!active || (int) tell("onScale", "(" + TYPE + ")Z") != 0) {
          previousX = spanX;
          previousY = spanY;
          previous = span;
          last = time;
        }
      }
      return true;
    }
    private Object tell(String name, String desc) { return vm.call(listener, name, desc, peer); }
    boolean isInProgress() { return active; }
    float getFocusX() { return focusX; }
    float getFocusY() { return focusY; }
    float getCurrentSpan() { return span; }
    float getCurrentSpanX() { return spanX; }
    float getCurrentSpanY() { return spanY; }
    float getPreviousSpan() { return previous; }
    float getPreviousSpanX() { return previousX; }
    float getPreviousSpanY() { return previousY; }
    float getScaleFactor() { return previous > 0 ? span / previous : 1; }
    long getTimeDelta() { return time - last; }
    long getEventTime() { return time; }
    void setQuickScaleEnabled(boolean v) { quick = v; }
    boolean isQuickScaleEnabled() { return quick; }
    void setStylusScaleEnabled(boolean v) { stylus = v; }
    boolean isStylusScaleEnabled() { return stylus; }
    static Object simple(String method) {
      return switch (method.substring(0, method.indexOf('('))) {
        case "<init>", "onScaleEnd" -> null;
        case "onScale" -> 0;
        case "onScaleBegin" -> 1;
        default -> throw new UnsupportedOperationException(SIMPLE + "." + method);
      };
    }
  }
}

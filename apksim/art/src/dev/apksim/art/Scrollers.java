package dev.apksim.art;

import dev.apksim.art.Vm.Obj;

/** ViewConfiguration, OverScroller, Scroller and EdgeEffect, with the motion Android's lists have. */
final class Scrollers {
  private Scrollers() {}

  static void hosts() {
    Hosts.host("Landroid/view/ViewConfiguration;", Config.class);
    Hosts.host("Landroid/widget/OverScroller;", Over.class);
    Hosts.host("Landroid/widget/Scroller;", Over.class);
    Hosts.host("Landroid/widget/EdgeEffect;", Effect.class);
  }

  /** Values of a phone at density 2. Speeds are pixels a second. */
  static final class Config implements Hosts.Attached {
    private final Obj peer;
    Config(Vm vm, Obj peer) { this.peer = peer; }
    @Override public Obj peer() { return peer; }
    static Obj get(Vm vm, Obj context) {
      StrictModes.context(vm, context, false, "ViewConfiguration.get");
      Obj peer = vm.allocate("Landroid/view/ViewConfiguration;");
      peer.data = new Config(vm, peer);
      return peer;
    }
    void init() {}
    int getScaledTouchSlop() { return 16; }
    int getScaledPagingTouchSlop() { return 32; }
    int getScaledWindowTouchSlop() { return 32; }
    int getScaledHandwritingSlop() { return 4; }
    int getScaledHandwritingGestureLineMargin() { return 32; }
    int getDoubleTapTimeoutMillis() { return getDoubleTapTimeout(); }
    int getLongPressTimeoutMillis() { return getLongPressTimeout(); }
    int getMultiPressTimeoutMillis() { return getMultiPressTimeout(); }
    int getTapTimeoutMillis() { return getTapTimeout(); }
    int getTextCursorBlinkIntervalMillis() { return 500; }
    float getScrollFrictionAmount() { return getScrollFriction(); }
    int getScaledHoverSlop() { return 8; }
    int getScaledDoubleTapSlop() { return 200; }
    int getScaledEdgeSlop() { return 24; }
    int getScaledFadingEdgeLength() { return 24; }
    int getScaledScrollBarSize() { return 8; }
    int getScaledMinimumScrollbarTouchTarget() { return 96; }
    int getScaledMaximumFlingVelocity() { return 16000; }
    int getScaledMinimumFlingVelocity() { return 100; }
    int getScaledMaximumFlingVelocity(int device, int axis, int source) { return 16000; }
    int getScaledMinimumFlingVelocity(int device, int axis, int source) { return 100; }
    int getScaledOverscrollDistance() { return 0; }
    int getScaledOverflingDistance() { return 12; }
    int getScaledMinimumScalingSpan() { return 340; }
    int getScaledMaximumDrawingCacheSize() { return 822 * 1782 * 4; }
    float getScaledHorizontalScrollFactor() { return 128; }
    float getScaledVerticalScrollFactor() { return 128; }
    float getScaledAmbiguousGestureMultiplier() { return 2; }
    boolean hasPermanentMenuKey() { return false; }
    boolean shouldShowMenuShortcutsWhenKeyboardPresent() { return false; }
    static int getTouchSlop() { return 8; }
    static int getEdgeSlop() { return 12; }
    static int getWindowTouchSlop() { return 16; }
    static int getFadingEdgeLength() { return 12; }
    static int getScrollBarSize() { return 4; }
    static int getScrollBarFadeDuration() { return 250; }
    static int getScrollDefaultDelay() { return 300; }
    static int getPressedStateDuration() { return 64; }
    static int getLongPressTimeout() { return 400; }
    static int getKeyRepeatTimeout() { return 400; }
    static int getKeyRepeatDelay() { return 50; }
    static int getMultiPressTimeout() { return 300; }
    static int getTapTimeout() { return 100; }
    static int getDoubleTapTimeout() { return 300; }
    static int getJumpTapTimeout() { return 500; }
    static int getMinimumFlingVelocity() { return 50; }
    static int getMaximumFlingVelocity() { return 8000; }
    static int getMaximumDrawingCacheSize() { return 480 * 800 * 4; }
    static long getZoomControlsTimeout() { return 3000; }
    static long getGlobalActionKeyTimeout() { return 500; }
    static long getDefaultActionModeHideDuration() { return 2000; }
    static float getAmbiguousGestureMultiplier() { return 2; }
    static float getScrollFriction() { return .015f; }
  }

  /** One axis of a scroll: a timed move, a slowing fling, or the way back from past the end. */
  static final class Path {
    private static final double RATE = Math.log(.78) / Math.log(.9), INFLEXION = .35;
    private static final float[] CURVE = new float[101];
    static {
      // Distance over time of a Bezier curve with its control points at 0.175 and 0.35 of the way.
      double low = 0, p1 = .5 * INFLEXION, p2 = 1 - (1 - INFLEXION);
      for (int i = 0; i < 100; i++) {
        double alpha = i / 100.0, high = 1, x, t;
        while (true) {
          x = low + (high - low) / 2;
          double k = 3 * x * (1 - x);
          t = k * ((1 - x) * p1 + x * p2) + x * x * x;
          if (Math.abs(t - alpha) < 1e-5) { CURVE[i] = (float) (k * ((1 - x) * .5 + x) + x * x * x); break; }
          if (t > alpha) high = x; else low = x;
        }
      }
      CURVE[100] = 1;
    }
    int from, at, to, duration;
    private int min, max, over, kind; // 0 done, 1 scroll, 2 fling, 3 back
    private double distance, velocity;
    private int splineTime;
    private long start;
    float friction = .015f;
    boolean whole; // OverScroller drops the fraction of the way, Scroller rounds it

    boolean done() { return kind == 0; }
    void abort() { if (kind != 0) at = to; kind = 0; }
    void scroll(int from, int by, int duration, long now) {
      this.from = at = from;
      to = from + by;
      this.duration = duration;
      start = now;
      kind = 1;
    }
    boolean back(int from, int min, int max, long now) {
      at = this.from = from;
      if (from >= min && from <= max) { kind = 0; to = from; return false; }
      to = from < min ? min : max;
      velocity = 0;
      start = now;
      kind = 3;
      duration = (int) (1000 * Math.sqrt(2.0 * Math.abs(to - from) / 2000)) + 1;
      return true;
    }
    void fling(int from, double v, int min, int max, int over, long now) {
      this.from = at = from;
      this.min = min;
      this.max = max;
      this.over = over;
      if (from > max || from < min) { back(from, min, max, now); return; }
      start = now;
      velocity = v;
      kind = v == 0 ? 0 : 2;
      duration = splineTime = 0;
      to = from;
      if (v == 0) return;
      double pull = Math.log(INFLEXION * Math.abs(v) / (friction * 9.80665 * 39.37 * 320 * .84));
      splineTime = duration = (int) (1000 * Math.exp(pull / (RATE - 1)));
      distance = Math.signum(v) * friction * 9.80665 * 39.37 * 320 * .84 * Math.exp(RATE / (RATE - 1) * pull);
      long end = from + (whole ? (long) distance : Math.round(distance));
      distance = end - from;
      to = (int) Math.max(min, Math.min(max, end));
      if (to != end) duration = time(Math.abs((to - from) / distance));
    }
    // When the curve reaches a share of its distance.
    private int time(double share) {
      for (int i = 0; i < 100; i++) if (CURVE[i + 1] >= share)
        return (int) (splineTime * (i + (share - CURVE[i]) / Math.max(1e-6, CURVE[i + 1] - CURVE[i])) / 100);
      return splineTime;
    }
    float speed(long now) {
      if (kind != 2 || splineTime == 0) return 0;
      double t = Math.min(1, (double) (now - start) / splineTime);
      int i = Math.min(99, (int) (t * 100));
      return (float) ((CURVE[i + 1] - CURVE[i]) * 100 * distance / splineTime * 1000);
    }
    /** Move to the position for this time. */
    int step(long now) { return step(now, null, null); }
    int step(long now, Vm vm, Object interpolator) {
      if (kind == 0) return at;
      long elapsed = Math.max(0, now - start);
      if (elapsed >= duration) {
        float left = speed(now);
        at = to;
        boolean hit = kind == 2 && over > 0 && (to == min || to == max) && duration < splineTime;
        kind = 0;
        if (hit) {
          // Past the edge for a moment, then back.
          int out = (int) Math.min(over, Math.abs(left) * Math.abs(left) / 4000);
          if (out > 0) back(to + (left > 0 ? out : -out), min, max, now);
        }
        return at;
      }
      double t = (double) elapsed / duration;
      if (kind == 2) {
        double s = 100.0 * elapsed / splineTime;
        int i = Math.min(99, (int) s);
        at = from + (int) Math.round((CURVE[i] + (s - i) * (CURVE[i + 1] - CURVE[i])) * distance);
        at = Math.max(Math.min(from, to), Math.min(Math.max(from, to), at));
      } else {
        double w = interpolator == null ? viscous(t) : Float.intBitsToFloat((int) vm.call(interpolator, "getInterpolation", "(F)F", Float.floatToIntBits((float) t)));
        at = from + (int) Math.round((to - from) * w);
      }
      return at;
    }
    private static double viscous(double t) { return raw(t) / raw(1); }
    private static double raw(double t) { t *= 8; return t < 1 ? t - (1 - Math.exp(-t)) : .36787944117144233 + (1 - Math.exp(1 - t)) * (1 - .36787944117144233); }
  }

  static final class Over implements Hosts.Peer {
    private final Vm vm;
    private final Path x = new Path(), y = new Path();
    private Object interpolator;
    private int mode; // 1 scroll, 2 fling
    private long start;
    private final boolean plain;
    Over(Vm vm, Obj peer) { this.vm = vm; plain = Widget.platformType(vm, peer.type).endsWith("/Scroller;"); x.whole = y.whole = !plain; }
    void init(Obj context) {}
    void init(Obj context, Object interpolator) { this.interpolator = interpolator; }
    void init(Obj context, Object interpolator, boolean flywheel) { this.interpolator = interpolator; }
    void init(Obj context, Object interpolator, float bx, float by) { this.interpolator = interpolator; }
    void init(Obj context, Object interpolator, float bx, float by, boolean flywheel) { this.interpolator = interpolator; }
    private long now() { return vm.framework.now(); }
    boolean isFinished() { return x.done() && y.done(); }
    void forceFinished(boolean v) { if (v) x.kind = y.kind = 0; else { x.kind = y.kind = Math.max(1, mode); } }
    int getCurrX() { return x.at; }
    int getCurrY() { return y.at; }
    int getStartX() { return x.from; }
    int getStartY() { return y.from; }
    int getFinalX() { return x.to; }
    int getFinalY() { return y.to; }
    void setFinalX(int v) { x.to = v; if (x.done()) x.kind = 1; }
    void setFinalY(int v) { y.to = v; if (y.done()) y.kind = 1; }
    int getDuration() { return Math.max(x.duration, y.duration); }
    void extendDuration(int v) { int d = timePassed() + v; x.duration = y.duration = d; }
    int timePassed() { return (int) (now() - start); }
    float getCurrVelocity() { return (float) Math.hypot(x.speed(now()), y.speed(now())); }
    void setFriction(float v) { x.friction = y.friction = v; }
    boolean computeScrollOffset() {
      if (isFinished()) return false;
      long now = now();
      // A plain Scroller ends both axes together.
      x.step(now, vm, mode == 1 ? interpolator : null);
      y.step(now, vm, mode == 1 ? interpolator : null);
      return true;
    }
    void startScroll(int sx, int sy, int dx, int dy) { startScroll(sx, sy, dx, dy, 250); }
    void startScroll(int sx, int sy, int dx, int dy, int duration) {
      mode = 1;
      start = now();
      x.scroll(sx, dx, duration, start);
      y.scroll(sy, dy, duration, start);
    }
    boolean springBack(int sx, int sy, int minX, int maxX, int minY, int maxY) {
      mode = 2;
      start = now();
      boolean a = x.back(sx, minX, maxX, start), b = y.back(sy, minY, maxY, start);
      return a || b;
    }
    void fling(int sx, int sy, int vx, int vy, int minX, int maxX, int minY, int maxY) { fling(sx, sy, vx, vy, minX, maxX, minY, maxY, 0, 0); }
    void fling(int sx, int sy, int vx, int vy, int minX, int maxX, int minY, int maxY, int overX, int overY) {
      mode = 2;
      start = now();
      x.fling(sx, vx, minX, maxX, overX, start);
      y.fling(sy, vy, minY, maxY, overY, start);
    }
    void notifyHorizontalEdgeReached(int sx, int to, int over) { if (!x.done()) x.back(sx, to, to, now()); }
    void notifyVerticalEdgeReached(int sy, int to, int over) { if (!y.done()) y.back(sy, to, to, now()); }
    boolean isOverScrolled() { return x.kind == 3 || y.kind == 3; }
    boolean isScrollingInDirection(float vx, float vy) { return !isFinished() && Math.signum(vx) == Math.signum(x.to - x.from) && Math.signum(vy) == Math.signum(y.to - y.from); }
    void abortAnimation() { x.abort(); y.abort(); }
  }

  /** The glow at the end of a list: how far it is pulled, and its way back. */
  static final class Edge {
    int color = 0x66808080;
    private float pull, shown, cross = .5f;
    private long released;
    boolean idle() { return pull == 0 && shown == 0; }
    void pull(float by, float cross) { pull = Math.max(0, Math.min(1, pull + by)); this.cross = cross; shown = pull; released = 0; }
    void absorb(float speed, long now) { shown = Math.min(1, Math.abs(speed) / 8000); pull = 0; released = now; }
    void release(long now) { if (pull > 0) { shown = pull; pull = 0; released = now; } }
    void finish() { pull = shown = 0; }
    private float level(long now) {
      if (released == 0) return shown;
      float t = (now - released) / 600f;
      if (t >= 1) { shown = 0; released = 0; return 0; }
      return shown * (1 - t) * (1 - t);
    }
    /** Draw along the top edge of a box of this size. Returns whether another frame is due. */
    boolean glow(GuestCanvas c, int width, int height, long now) {
      float level = level(now);
      if (level <= 0) return false;
      double deep = Math.min(height, Math.min(height * .25, width * .5) * (.3 + .7 * Math.sqrt(level)));
      java.awt.geom.Ellipse2D oval = new java.awt.geom.Ellipse2D.Double(width * (cross - .5) * .3 - width * .15, -deep, width * 1.3, deep * 2);
      java.awt.geom.Area area = new java.awt.geom.Area(oval);
      area.intersect(new java.awt.geom.Area(new java.awt.Rectangle(0, 0, width, height)));
      int alpha = Math.round((color >>> 24 == 255 ? 77 : color >>> 24) * Math.min(1, level * 2));
      c.draw(area, new GuestCanvas.Ink(alpha << 24 | color & 0xffffff));
      return released != 0;
    }
    /** Axis 0 is left to right, 1 top to bottom. */
    boolean draw(GuestCanvas c, int axis, int sx, int sy, int width, int height, boolean end, long now) {
      if (idle()) return false;
      int count = c.save();
      try {
        c.concat(java.awt.geom.AffineTransform.getTranslateInstance(sx, sy));
        if (axis == 1) {
          if (end) { c.concat(java.awt.geom.AffineTransform.getTranslateInstance(width, height)); c.concat(java.awt.geom.AffineTransform.getRotateInstance(Math.PI)); }
          return glow(c, width, height, now);
        }
        if (end) { c.concat(java.awt.geom.AffineTransform.getTranslateInstance(width, 0)); c.concat(java.awt.geom.AffineTransform.getRotateInstance(Math.PI / 2)); }
        else { c.concat(java.awt.geom.AffineTransform.getTranslateInstance(0, height)); c.concat(java.awt.geom.AffineTransform.getRotateInstance(-Math.PI / 2)); }
        return glow(c, height, width, now);
      } finally { while (c.saveCount() > count) c.restore(); }
    }
  }

  static final class Effect implements Hosts.Peer {
    private final Vm vm;
    private final Edge edge = new Edge();
    private int width, height;
    private Obj blend;
    Effect(Vm vm, Obj peer) { this.vm = vm; }
    void init(Obj context) { init(context, null); }
    void init(Obj context, Obj set) {
      Themes.Resolved r = new Attrs(vm, context, set, 0, 0).get(A.colorEdgeEffect);
      if (r != null && r.value().type() >= 28) edge.color = r.value().data();
    }
    void setSize(int w, int h) { width = w; height = h; }
    boolean isFinished() { return edge.idle() || edge.level(vm.framework.now()) == 0; }
    void finish() { edge.finish(); }
    void onPull(float by) { onPull(by, .5f); }
    void onPull(float by, float cross) { edge.pull(by, cross); }
    float onPullDistance(float by, float cross) {
      float old = edge.pull, next = Math.max(0, Math.min(1, old + by));
      if (by < 0 && old == 0) return 0;
      edge.pull(by, cross);
      return next - old;
    }
    float getDistance() { return edge.pull; }
    void onRelease() { edge.release(vm.framework.now()); }
    void onAbsorb(int velocity) { edge.absorb(velocity, vm.framework.now()); }
    void setColor(int v) { edge.color = v; }
    int getColor() { return edge.color; }
    void setBlendMode(Obj v) { blend = v; }
    Obj getBlendMode() { return blend; }
    int getMaxHeight() { return (int) Math.min(height * .25, width * .5); }
    boolean draw(Obj canvas) { return edge.glow((GuestCanvas) canvas.data, width, height, vm.framework.now()); }
  }
}

package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import dev.apksim.webview.Mac;
import java.util.List;
import java.util.Locale;
import java.util.Map;

/** Touches, wheel and scrolling of one ART WebView, mirroring runtime's PageInput. */
final class WebInput {
  private static final int PAGE = 2, ELEMENT = 1;
  private static final int PAGE_OVERLAP = 24, SPEED_PER_SECOND = 480, LONGEST_MS = 750;

  private final Web web;
  private final Vm vm;

  int maxX, maxY;
  private int toldX, toldY, orders;
  private boolean telling;
  private Scrollers.Over scroller;
  private boolean elementFling, flingSent;
  private int flungX, flungY;
  private Finger finger, last;
  private float pageX = Float.NaN, pageY;
  int hitType;
  String hitExtra;

  WebInput(Web web) {
    this.web = web;
    this.vm = web.vm;
  }

  private static final class Finger {
    final int id;
    final float downX, downY;
    final Motion.Velocity velocity;
    float x, y, fromX, fromY, doneX, doneY;
    boolean tap = true, moved, several, taken, up, asking, flung, cancelled, longPressCancelled;
    int scrolls, axis;
    float vx, vy;
    Motion latest;

    Finger(Vm vm, Motion e) {
      id = e.id(0);
      downX = x = e.x(0);
      downY = y = e.y(0);
      velocity = Motion.Velocity.obtain(vm);
    }
  }

  void touch(Motion e) {
    int action = e.masked();
    if (action == 0) down(e);
    else if (finger == null) return;
    else if (action == 2) move(e);
    else if (action == 5) { // ACTION_POINTER_DOWN
      finger.several = true;
      notATap(finger);
      send(0, e, e.actionIndex(), false);
    } else if (action == 6) { // ACTION_POINTER_UP
      send(2, e, e.actionIndex(), false);
    } else if (action == 1) up(e);
    else if (action == 3) { // ACTION_CANCEL
      cancel(finger);
      for (int i = 0; i < e.ids.length; i++) send(3, e, i, false);
    }
  }

  private void down(Motion e) {
    if (finger != null) cancel(finger);
    if (last != null) last.flung = true;
    Finger f = finger = last = new Finger(vm, e);
    f.velocity.addMovement(e);
    if (stopFling()) f.tap = false;
    if (!web.focused) web.requestFocus();
    web.callPage(touchScript(0, e, 0, 0, 0, false), false, false, r -> {
      f.taken |= Boolean.TRUE.equals(r.get("p"));
      if (f.taken) f.longPressCancelled = true;
      if (r.get("h") instanceof List<?> h && h.size() >= 2) {
        hitType = h.get(0) instanceof Number num ? num.intValue() : 0;
        hitExtra = h.get(1) == null ? null : h.get(1).toString();
      }
    });
    vm.framework.loopers.postMain(() -> longPress(f), Scrollers.Config.getLongPressTimeout());
  }

  private void move(Motion e) {
    Finger f = finger;
    f.velocity.addMovement(e);
    int i = e.findPointerIndex(f.id);
    if (i >= 0) {
      f.x = e.x(i);
      f.y = e.y(i);
    }
    float dx = f.x - f.downX, dy = f.y - f.downY, far = (float) Math.hypot(dx, dy);
    int slop = Math.round(8 * web.density());
    if (!f.moved && far > slop) {
      f.moved = true;
      notATap(f);
      f.fromX = f.downX + dx * slop / far;
      f.fromY = f.downY + dy * slop / far;
    }
    if (!f.moved && !f.several) return;
    if (f.scrolls == PAGE) scrollPage(f);
    if (!f.asking) {
      ask(f, e);
      return;
    }
    f.latest = e.copy();
  }

  private void ask(Finger f, Motion e) {
    f.asking = true;
    float atX = f.x, atY = f.y;
    web.callPage(touchScript(1, e, 0, f.moved ? f.x - f.fromX : 0, f.moved ? f.y - f.fromY : 0, false), false, false, r -> {
      f.asking = false;
      if (f.cancelled) return;
      if (f.scrolls == 0) {
        f.scrolls = Web.intVal(r, "s", 0);
        f.axis = Web.intVal(r, "a", 0);
        if (f.scrolls == 0 && Boolean.TRUE.equals(r.get("p"))) {
          f.fromX = atX;
          f.fromY = atY;
        }
        if (f.scrolls == PAGE) scrollPage(f);
      }
      Motion next = f.latest;
      f.latest = null;
      if (next != null && !f.up) ask(f, next);
      if (f.up && f.scrolls != 0) fling(f);
    });
  }

  private void up(Motion e) {
    Finger f = finger;
    f.velocity.addMovement(e);
    int i = e.findPointerIndex(f.id);
    if (i >= 0) {
      f.x = e.x(i);
      f.y = e.y(i);
    } else {
      f.flung = true;
    }
    end(f);
    boolean tap = f.tap && !f.taken;
    if (f.moved) {
      if (f.scrolls == PAGE) scrollPage(f);
      web.callPage(touchScript(1, e, 0, f.x - f.fromX, f.y - f.fromY, false), false, false, r -> {
        if (f.cancelled) return;
        if (f.scrolls == 0) {
          f.scrolls = Web.intVal(r, "s", 0);
          f.axis = Web.intVal(r, "a", 0);
          if (f.scrolls == PAGE) scrollPage(f);
        }
        if (f.scrolls != 0) fling(f);
      });
    }
    String script = touchScript(2, e, 0, 0, 0, tap);
    if (tap) web.tapPage(script, f.x / web.density(), f.y / web.density());
    else web.callPage(script, false, true, r -> rest());
  }

  private void notATap(Finger f) {
    f.tap = false;
    f.longPressCancelled = true;
  }

  private void cancel(Finger f) {
    if (f == finger) end(f);
    f.cancelled = true;
  }

  private void end(Finger f) {
    f.longPressCancelled = true;
    f.up = true;
    f.velocity.computeCurrentVelocity(1000, 16000);
    f.vx = f.velocity.getXVelocity(f.id);
    f.vy = f.velocity.getYVelocity(f.id);
    f.velocity.recycle();
    f.latest = null;
    finger = null;
  }

  private void longPress(Finger f) {
    if (f.longPressCancelled || finger != f || !f.tap || f.taken) return;
    f.tap = false;
    if (web.vLongClick()) return;
    web.callPageText(script("longPress()"), false, false, r -> {});
  }

  private void send(int kind, Motion e, int index, boolean tap) {
    web.callPage(touchScript(kind, e, index, 0, 0, tap), false, false, r -> rest());
  }

  private String touchScript(int kind, Motion e, int index, float dx, float dy, boolean tap) {
    StringBuilder b = new StringBuilder("touch(").append(kind).append(',').append(e.id(index)).append(",[");
    for (int i = 0; i < e.ids.length; i++) {
      if (i > 0) b.append(',');
      b.append('[').append(e.id(i)).append(',').append(css(e.x(i))).append(',').append(css(e.y(i))).append(']');
    }
    return script(b.append("],").append(css(dx)).append(',').append(css(dy)).append(',').append(tap).append(')').toString());
  }

  private String css(float pixels) {
    return String.format(Locale.ROOT, "%.3f", pixels / web.density());
  }

  static String script(String call) {
    return "window." + Mac.PAGE_KEY + "?" + Mac.PAGE_KEY + "." + call + ":''";
  }

  void reset() {
    if (last != null) cancel(last);
    last = null;
    stopFling();
    maxX = maxY = toldX = toldY = orders = 0;
    pageX = Float.NaN;
    telling = false;
    hitType = 0;
    hitExtra = null;
  }

  // ---- scrolling ----

  private void scrollPage(Finger f) {
    float wantX = f.axis >= 2 ? 0 : f.fromX - f.x, wantY = f.axis % 2 == 1 ? 0 : f.fromY - f.y;
    int dx = Math.round(wantX - f.doneX), dy = Math.round(wantY - f.doneY);
    f.doneX += dx;
    f.doneY += dy;
    scrollBy(dx, dy, true);
  }

  private void scrollBy(int dx, int dy, boolean touch) {
    if (dx != 0 || dy != 0) web.overScrollBy(dx, dy, web.scrollX, web.scrollY, maxX, maxY, 0, 0, touch);
  }

  void overScrolled(int x, int y) {
    web.superScrollTo(clamp(x, maxX), clamp(y, maxY));
    follow();
  }

  void follow() {
    int x = clamp(web.scrollX, maxX), y = clamp(web.scrollY, maxY);
    if (telling || web.pageHandle() == null) return;
    if (x == toldX && y == toldY) {
      if (x != web.scrollX || y != web.scrollY) web.superScrollTo(x, y);
      return;
    }
    toldX = x;
    toldY = y;
    telling = true;
    web.callPageText("window.apksimScrollTo?apksimScrollTo(" + css(x) + "," + css(y) + "," + ++orders + "):''", true, false, r -> {
      telling = false;
      follow();
      int gap = r.indexOf(' ');
      if (telling || gap < 0) return;
      try {
        pageX = Float.parseFloat(r.substring(0, gap));
        pageY = Float.parseFloat(r.substring(gap + 1));
      } catch (NumberFormatException ignored) { return; }
      rest();
    });
  }

  private void rest() {
    if (Float.isNaN(pageX) || telling || finger != null || scroller != null && !scroller.isFinished()) return;
    if (web.scrollX == toldX && web.scrollY == toldY) at(pageX, pageY);
  }

  private void at(double cssX, double cssY) {
    float d = web.density();
    int x = clamp((int) Math.round(cssX * d), maxX), y = clamp((int) Math.round(cssY * d), maxY);
    if (Math.abs(x - web.scrollX) < d && Math.abs(y - web.scrollY) < d) return;
    toldX = x;
    toldY = y;
    if (scroller != null && !elementFling) scroller.forceFinished(true);
    web.superScrollTo(x, y);
  }

  void scrolled(Map<String, Object> m) {
    float d = web.density();
    maxX = (int) Math.floor(Web.doubleVal(m, "mx", 0) * d);
    maxY = (int) Math.floor(Web.doubleVal(m, "my", 0) * d);
    if (telling || Web.intVal(m, "n", 0) < orders) return;
    pageX = (float) Web.doubleVal(m, "x", 0);
    pageY = (float) Web.doubleVal(m, "y", 0);
    at(pageX, pageY);
  }

  private Scrollers.Over scroller() {
    if (scroller == null) {
      Obj peer = vm.allocate("Landroid/widget/OverScroller;");
      scroller = new Scrollers.Over(vm, peer);
      peer.data = scroller;
    }
    return scroller;
  }

  private void fling(Finger f) {
    if (f.flung) return;
    f.flung = true;
    int least = 100;
    int vx = f.axis >= 2 || Math.abs(f.vx) < least ? 0 : Math.round(-f.vx);
    int vy = f.axis % 2 == 1 || Math.abs(f.vy) < least ? 0 : Math.round(-f.vy);
    if (vx != 0 || vy != 0) fling(vx, vy, f.scrolls == ELEMENT);
  }

  private void fling(int vx, int vy, boolean element) {
    Scrollers.Over s = scroller();
    elementFling = element;
    flungX = flungY = 0;
    flingSent = false;
    if (element) {
      web.callPage(script("flingFrom()"), false, false, null);
      s.fling(0, 0, vx, vy, Integer.MIN_VALUE, Integer.MAX_VALUE, Integer.MIN_VALUE, Integer.MAX_VALUE);
    } else {
      s.fling(web.scrollX, web.scrollY, vx, vy, 0, maxX, 0, maxY);
    }
    web.postInvalidateOnAnimation();
  }

  private boolean stopFling() {
    if (scroller == null || scroller.isFinished()) return false;
    scroller.forceFinished(true);
    return true;
  }

  void computeScroll() {
    if (scroller == null || scroller.isFinished()) return;
    if (!scroller.computeScrollOffset()) {
      rest();
      return;
    }
    if (elementFling) {
      flungX = scroller.getCurrX();
      flungY = scroller.getCurrY();
      if (!flingSent) sendFling();
    } else {
      scrollBy(scroller.getCurrX() - web.scrollX, scroller.getCurrY() - web.scrollY, false);
    }
    web.postInvalidateOnAnimation();
  }

  private void sendFling() {
    int x = flungX, y = flungY;
    Scrollers.Over of = scroller;
    flingSent = true;
    web.callPageText(script("fling(" + css(x) + "," + css(y) + ")"), false, false, r -> {
      flingSent = false;
      if (scroller != of || !elementFling) return;
      if (r.equals("false") && !of.isFinished()) of.forceFinished(true);
      else if (x != flungX || y != flungY) sendFling();
    });
  }

  void flingScroll(int vx, int vy) { fling(vx, vy, false); }

  boolean page(boolean down, boolean toEnd) {
    int height = web.height, step = height > 2 * PAGE_OVERLAP ? height - PAGE_OVERLAP : height / 2;
    int x = web.scrollX, y = web.scrollY;
    int to = clamp(toEnd ? (down ? maxY : 0) : y + (down ? step : -step), maxY);
    if (to == y) return false;
    elementFling = false;
    scroller().startScroll(x, y, 0, to - y, Math.min(Math.abs(to - y) * 1000 / SPEED_PER_SECOND, LONGEST_MS));
    web.postInvalidateOnAnimation();
    return true;
  }

  boolean generic(Motion e) {
    if ((e.source & 0x2) == 0 || e.masked() != 8) return false;
    float dx = e.scrollX * 128f, dy = -e.scrollY * 128f;
    stopFling();
    web.callPageText(script("wheel(" + css(e.x()) + "," + css(e.y()) + "," + css(dx) + "," + css(dy) + ")"), false, false, r ->
        scrollBy(r.contains("x") ? Math.round(dx) : 0, r.contains("y") ? Math.round(dy) : 0, false));
    return true;
  }

  private static int clamp(int v, int max) { return Math.max(0, Math.min(max, v)); }
}

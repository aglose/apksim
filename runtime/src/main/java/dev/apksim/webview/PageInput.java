package dev.apksim.webview;

import android.view.MotionEvent;
import android.view.VelocityTracker;
import android.view.ViewConfiguration;
import android.webkit.WebView;
import android.widget.OverScroller;
import dev.apksim.KnownGaps;
import java.util.Locale;
import org.json.JSONArray;
import org.json.JSONObject;

/**
 * Touches, the wheel and scrolling of one WebView (internals/webview.md "Input"), as Chromium's gesture detector and
 * AwScrollOffsetManager do them. Every touch goes to the page first ({@link PageScripts#PAGE}); what it is to
 * Android, a tap, a long press, a scroll or a fling, is decided here by the app's clock and ViewConfiguration, and a scroll
 * begins when the page has answered that it leaves the finger to the browser.
 *
 * <p>The page's own scroll position is the View's (getScrollY, onScrollChanged, canScrollVertically). This side leads
 * while a finger or the app scrolls: the page is told where to be, and what it reports of an older order is not taken.
 * An element of the page with a scroll position of its own is scrolled in the page and never seen by the View.
 */
final class PageInput {
  private static final int PAGE = 2, ELEMENT = 1;  // what a finger scrolls, as PageScripts.PAGE says it
  /** AwScrollOffsetManager's: how much of a page stays in view, and how fast pageDown() goes there. */
  private static final int PAGE_OVERLAP = 24, SPEED_PER_SECOND = 480, LONGEST_MS = 750;

  private final SimWebView page;
  private final WebView view;
  private final WebView.PrivateAccess access;
  private final float density;
  private final ViewConfiguration config;

  private int maxX, maxY;    // how far the page can go, in the view's pixels
  private int toldX, toldY;  // where the page was last told to be, or said it is
  private int orders;        // scrolls the page was told; its reports name the last it has done
  private boolean telling;   // one is on its way: the next waits and is then the newest
  private OverScroller scroller;
  private boolean elementFling, flingSent;
  private int flungX, flungY;
  private Finger finger;     // on the view
  private Finger last;       // it, or the one before: the page may still have moves of it
  private float pageX = Float.NaN, pageY;  // where the page last said it is, in CSS pixels
  private WebView.HitTestResult hit = new WebView.HitTestResult();

  PageInput(SimWebView page, WebView view, WebView.PrivateAccess access, float density) {
    this.page = page;
    this.view = view;
    this.access = access;
    this.density = density;
    config = ViewConfiguration.get(view.getContext());
  }

  /** One gesture, from the first finger's DOWN to its UP. */
  private static final class Finger {
    final int id;
    final float downX, downY;
    final VelocityTracker velocity = VelocityTracker.obtain();
    float x, y;            // where it is
    float fromX, fromY;    // where a scroll counts from: the place it left the slop
    float doneX, doneY;    // how far of that the page's own scroll has gone
    boolean tap = true;    // it may still be one
    boolean moved, several, taken, up;
    boolean asking;        // a move is with the page
    boolean flung;         // or nothing of it may fling any more
    boolean cancelled;     // it ended without a lift: what the page answers from now on scrolls nothing
    int scrolls, axis;
    float vx, vy;          // of its UP, when the page had not answered yet
    MotionEvent latest;    // of the moves that came while one was with the page
    Runnable longPress;

    Finger(MotionEvent e) {
      id = e.getPointerId(0);
      downX = x = e.getX();
      downY = y = e.getY();
    }
  }

  // ---------------------------------------------------------------- touches

  void touch(MotionEvent e) {
    int action = e.getActionMasked();
    if (action == MotionEvent.ACTION_DOWN) down(e);
    else if (finger == null) return;
    else if (action == MotionEvent.ACTION_MOVE) move(e);
    else if (action == MotionEvent.ACTION_POINTER_DOWN) {
      finger.several = true;
      if (view.getSettings().supportZoom() && view.getSettings().getBuiltInZoomControls()) KnownGaps.used("webview-input", "two fingers on a page that zooms");
      notATap(finger);
      send(0, e, e.getActionIndex(), false);
    } else if (action == MotionEvent.ACTION_POINTER_UP) {
      send(2, e, e.getActionIndex(), false);
    } else if (action == MotionEvent.ACTION_UP) up(e);
    else if (action == MotionEvent.ACTION_CANCEL) {
      cancel(finger);
      for (int i = 0; i < e.getPointerCount(); i++) send(3, e, i, false);
    }
  }

  private void down(MotionEvent e) {
    if (finger != null) cancel(finger);
    if (last != null) last.flung = true;
    Finger f = finger = last = new Finger(e);
    f.velocity.addMovement(e);
    if (stopFling()) f.tap = false;  // the touch that stops a fling is no tap
    if (!view.hasFocus()) view.requestFocus();
    page.call(touchScript(0, e, 0, 0, 0, false), false, r -> {
      f.taken |= r.optBoolean("p");
      if (f.taken) cancelLongPress(f);
      JSONArray h = r.optJSONArray("h");
      if (h == null) return;
      hit = new WebView.HitTestResult();
      hit.setType(h.optInt(0));
      if (!h.isNull(1)) hit.setExtra(h.optString(1));
    });
    f.longPress = () -> longPress(f);
    page.handler.postDelayed(f.longPress, ViewConfiguration.getLongPressTimeout());
  }

  private void move(MotionEvent e) {
    Finger f = finger;
    f.velocity.addMovement(e);
    int i = e.findPointerIndex(f.id);
    if (i >= 0) {
      f.x = e.getX(i);
      f.y = e.getY(i);
    }
    float dx = f.x - f.downX, dy = f.y - f.downY, far = (float) Math.hypot(dx, dy);
    int slop = config.getScaledTouchSlop();
    if (!f.moved && far > slop) {
      f.moved = true;
      notATap(f);
      f.fromX = f.downX + dx * slop / far;  // or the page would jump by the slop as the scroll begins
      f.fromY = f.downY + dy * slop / far;
    }
    if (!f.moved && !f.several) return;  // Chromium keeps moves within the slop from the page
    if (f.scrolls == PAGE) scrollPage(f);
    if (!f.asking) {
      ask(f, e);
      return;
    }
    if (f.latest != null) f.latest.recycle();
    f.latest = MotionEvent.obtain(e);
  }

  private void ask(Finger f, MotionEvent e) {
    f.asking = true;
    float atX = f.x, atY = f.y;
    page.call(touchScript(1, e, 0, f.moved ? f.x - f.fromX : 0, f.moved ? f.y - f.fromY : 0, false), false, r -> {
      f.asking = false;
      if (f.cancelled) return;
      if (f.scrolls == 0) {
        f.scrolls = r.optInt("s");
        f.axis = r.optInt("a");
        if (f.scrolls == 0 && r.optBoolean("p")) {  // the page took this one: a scroll that comes later begins there
          f.fromX = atX;
          f.fromY = atY;
        }
        if (f.scrolls == PAGE) scrollPage(f);
      }
      MotionEvent next = f.latest;
      f.latest = null;
      if (next != null) {
        if (!f.up) ask(f, next);
        next.recycle();
      }
      if (f.up && f.scrolls != 0) fling(f);
    });
  }

  private void up(MotionEvent e) {
    Finger f = finger;
    f.velocity.addMovement(e);
    int i = e.findPointerIndex(f.id);
    if (i >= 0) {
      f.x = e.getX(i);
      f.y = e.getY(i);
    } else {
      f.flung = true;  // another finger's, put down later: this one lifted before, and has no speed any more
    }
    end(f);
    boolean tap = f.tap && !f.taken;
    if (f.moved) {
      if (f.scrolls == PAGE) scrollPage(f);
      page.call(touchScript(1, e, 0, f.x - f.fromX, f.y - f.fromY, false), false, r -> {
        if (f.cancelled) return;
        if (f.scrolls == 0) {
          f.scrolls = r.optInt("s");
          f.axis = r.optInt("a");
          if (f.scrolls == PAGE) scrollPage(f);
        }
        if (f.scrolls != 0) fling(f);
      });
    }
    String script = touchScript(2, e, 0, 0, 0, tap);
    if (tap) page.tap(script, f.x / density, f.y / density, r -> {
      if (r.has("g")) KnownGaps.used("webview-input", "<input type=" + r.optString("g") + "> in a page");
    });
    else page.call(script, true, r -> rest());  // a page that took the touch may act on its end
  }

  private void notATap(Finger f) {
    f.tap = false;
    cancelLongPress(f);
  }

  private void cancelLongPress(Finger f) {
    page.handler.removeCallbacks(f.longPress);
  }

  /** A parent took the gesture, or its document went: no more of it is a scroll or a fling. */
  private void cancel(Finger f) {
    if (f == finger) end(f);
    f.cancelled = true;
  }

  /** The finger has left the view. */
  private void end(Finger f) {
    cancelLongPress(f);
    f.up = true;
    f.velocity.computeCurrentVelocity(1000, config.getScaledMaximumFlingVelocity());
    f.vx = f.velocity.getXVelocity(f.id);
    f.vy = f.velocity.getYVelocity(f.id);
    f.velocity.recycle();
    if (f.latest != null) f.latest.recycle();
    f.latest = null;
    finger = null;
  }

  /** The app's OnLongClickListener or context menu first, as Chromium asks; else the page's contextmenu event. */
  private void longPress(Finger f) {
    if (finger != f || !f.tap || f.taken) return;
    f.tap = false;
    if (view.performLongClick()) return;
    page.callText(script("longPress()"), r -> {
      if (r.equals("text")) KnownGaps.used("webview-input", "a long press on a page's text");
    });
  }

  private void send(int kind, MotionEvent e, int index, boolean tap) {
    page.call(touchScript(kind, e, index, 0, 0, tap), false, r -> rest());
  }

  private String touchScript(int kind, MotionEvent e, int index, float dx, float dy, boolean tap) {
    StringBuilder b = new StringBuilder("touch(").append(kind).append(',').append(e.getPointerId(index)).append(",[");
    for (int i = 0; i < e.getPointerCount(); i++) {
      if (i > 0) b.append(',');
      b.append('[').append(e.getPointerId(i)).append(',').append(css(e.getX(i))).append(',').append(css(e.getY(i))).append(']');
    }
    return script(b.append("],").append(css(dx)).append(',').append(css(dy)).append(',').append(tap).append(')').toString());
  }

  private String css(float pixels) {
    return String.format(Locale.ROOT, "%.3f", pixels / density);
  }

  /** A call of the page's script, whatever document is there: an empty answer where there is none. */
  static String script(String call) {
    return "window." + PageScripts.KEY + "?" + PageScripts.KEY + "." + call + ":''";
  }

  WebView.HitTestResult hit() {
    return hit;
  }

  /** Another document, which begins at its top; or none. */
  void reset() {
    if (last != null) cancel(last);
    last = null;
    stopFling();
    maxX = maxY = toldX = toldY = orders = 0;
    pageX = Float.NaN;
    telling = false;
    hit = new WebView.HitTestResult();
  }

  // ---------------------------------------------------------------- scrolling

  private void scrollPage(Finger f) {
    float wantX = f.axis >= 2 ? 0 : f.fromX - f.x, wantY = f.axis % 2 == 1 ? 0 : f.fromY - f.y;
    int dx = Math.round(wantX - f.doneX), dy = Math.round(wantY - f.doneY);
    f.doneX += dx;
    f.doneY += dy;
    scrollBy(dx, dy, true);
  }

  /** Through View.overScrollBy, as Chromium does: apps override it and onOverScrolled. */
  private void scrollBy(int dx, int dy, boolean touch) {
    if (dx != 0 || dy != 0) access.overScrollBy(dx, dy, view.getScrollX(), view.getScrollY(), maxX, maxY, 0, 0, touch);
  }

  void overScrolled(int x, int y) {
    access.super_scrollTo(Math.clamp(x, 0, maxX), Math.clamp(y, 0, maxY));
    follow();
  }

  /** The page to where the View is: after a scroll, and before each drawing, for an app that overrides onScrollChanged. */
  void follow() {
    int x = Math.clamp(view.getScrollX(), 0, maxX), y = Math.clamp(view.getScrollY(), 0, maxY);
    if (telling || !page.there()) return;
    if (x == toldX && y == toldY) {
      if (x != view.getScrollX() || y != view.getScrollY()) access.super_scrollTo(x, y);  // scrollTo() past an end
      return;
    }
    toldX = x;
    toldY = y;
    telling = true;
    page.watch("window.apksimScrollTo?apksimScrollTo(" + css(x) + "," + css(y) + "," + ++orders + "):''", r -> {
      telling = false;
      follow();
      int gap = r.indexOf(' ');
      if (telling || gap < 0) return;
      pageX = Float.parseFloat(r.substring(0, gap));
      pageY = Float.parseFloat(r.substring(gap + 1));
      rest();
    });
  }

  /**
   * A page may go elsewhere than it was told (scroll-snap). The View follows it once nothing scrolls it any more: before, a
   * drag in short steps would be put back to its start by each of them.
   */
  private void rest() {
    if (Float.isNaN(pageX) || telling || finger != null || scroller != null && !scroller.isFinished()) return;
    if (view.getScrollX() == toldX && view.getScrollY() == toldY) at(pageX, pageY);
  }

  /** The page is there, in CSS pixels. */
  private void at(double cssX, double cssY) {
    int x = Math.clamp(Math.round(cssX * density), 0, maxX), y = Math.clamp(Math.round(cssY * density), 0, maxY);
    // The page's place is a whole CSS pixel, the View's any of its own: the same one.
    if (Math.abs(x - view.getScrollX()) < density && Math.abs(y - view.getScrollY()) < density) return;
    toldX = x;
    toldY = y;
    if (scroller != null && !elementFling) scroller.forceFinished(true);
    access.super_scrollTo(x, y);
  }

  /** The page's own report ({@link PageScripts#WATCH}), in CSS pixels. */
  void scrolled(JSONObject m) {
    maxX = (int) Math.floor(m.optDouble("mx") * density);
    maxY = !dev.apksim.HostOs.MAC && page.openHeight() && view.getHeight() > 0 && m.has("sh")
        ? Math.max(0, (int) Math.floor(m.optDouble("sh") * density) - view.getHeight())
        : (int) Math.floor(m.optDouble("my") * density);
    if (telling || m.optInt("n") < orders) return;  // from before it was told where to be
    pageX = (float) m.optDouble("x");
    pageY = (float) m.optDouble("y");
    at(pageX, pageY);
  }

  private void fling(Finger f) {
    if (f.flung) return;
    f.flung = true;
    int least = config.getScaledMinimumFlingVelocity();
    int vx = f.axis >= 2 || Math.abs(f.vx) < least ? 0 : Math.round(-f.vx), vy = f.axis % 2 == 1 || Math.abs(f.vy) < least ? 0 : Math.round(-f.vy);
    if (vx != 0 || vy != 0) fling(vx, vy, f.scrolls == ELEMENT);
  }

  private void fling(int vx, int vy, boolean element) {
    if (scroller == null) scroller = new OverScroller(view.getContext());
    elementFling = element;
    flungX = flungY = 0;
    flingSent = false;
    if (element) {
      page.call(script("flingFrom()"), false, r -> {});
      scroller.fling(0, 0, vx, vy, Integer.MIN_VALUE, Integer.MAX_VALUE, Integer.MIN_VALUE, Integer.MAX_VALUE);
    } else {
      scroller.fling(view.getScrollX(), view.getScrollY(), vx, vy, 0, maxX, 0, maxY);
    }
    view.postInvalidateOnAnimation();
  }

  private boolean stopFling() {
    if (scroller == null || scroller.isFinished()) return false;
    scroller.forceFinished(true);
    return true;
  }

  /** One frame of a fling, by the app's clock. */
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
      scrollBy(scroller.getCurrX() - view.getScrollX(), scroller.getCurrY() - view.getScrollY(), false);
    }
    view.postInvalidateOnAnimation();
  }

  private void sendFling() {
    int x = flungX, y = flungY;
    OverScroller of = scroller;
    flingSent = true;
    page.callText(script("fling(" + css(x) + "," + css(y) + ")"), r -> {
      flingSent = false;
      if (scroller != of || !elementFling) return;
      if (r.equals("false") && !of.isFinished()) of.forceFinished(true);  // at its end
      else if (x != flungX || y != flungY) sendFling();
    });
  }

  void flingScroll(int vx, int vy) {
    fling(vx, vy, false);
  }

  /** WebView.pageUp and pageDown: by a view's height less a little, or to the end. */
  boolean page(boolean down, boolean toEnd) {
    int height = view.getHeight(), step = height > 2 * PAGE_OVERLAP ? height - PAGE_OVERLAP : height / 2;
    int x = view.getScrollX(), y = view.getScrollY();
    int to = Math.clamp(toEnd ? (down ? maxY : 0) : y + (down ? step : -step), 0, maxY);
    if (to == y) return false;
    if (scroller == null) scroller = new OverScroller(view.getContext());
    elementFling = false;
    scroller.startScroll(x, y, 0, to - y, Math.min(Math.abs(to - y) * 1000 / SPEED_PER_SECOND, LONGEST_MS));
    view.postInvalidateOnAnimation();
    return true;
  }

  int maxX() {
    return maxX;
  }

  int maxY() {
    return maxY;
  }

  /** A mouse's wheel or a trackpad: a wheel event for the page, which scrolls unless the page prevents it. */
  boolean generic(MotionEvent e) {
    if (!e.isFromSource(android.view.InputDevice.SOURCE_CLASS_POINTER) || e.getActionMasked() != MotionEvent.ACTION_SCROLL) return false;
    float dx = e.getAxisValue(MotionEvent.AXIS_HSCROLL) * access.getHorizontalScrollFactor();
    float dy = -e.getAxisValue(MotionEvent.AXIS_VSCROLL) * access.getVerticalScrollFactor();
    stopFling();
    page.callText(script("wheel(" + css(e.getX()) + "," + css(e.getY()) + "," + css(dx) + "," + css(dy) + ")"), r -> {
      scrollBy(r.contains("x") ? Math.round(dx) : 0, r.contains("y") ? Math.round(dy) : 0, false);
    });
    return true;
  }
}

package dev.apksim.viewfixture;

import static dev.apksim.viewfixture.Facts.say;

import android.os.SystemClock;
import android.view.*;
import android.widget.*;
import java.util.ArrayList;
import java.util.List;

final class EventFacts {
  static final String[] ACTIONS = {"down", "up", "move", "cancel", "outside", "pdown", "pup"};
  static void run(Main c) {
    List<String> log = new ArrayList<>();
    class Child extends View {
      final String name; boolean takes;
      Child(String name, boolean takes) { super(c); this.name = name; this.takes = takes; }
      @Override public boolean onTouchEvent(MotionEvent e) { log.add(name + "." + ACTIONS[e.getActionMasked()] + Math.round(e.getX()) + "," + Math.round(e.getY())); return takes; }
    }
    class Parent extends FrameLayout {
      int steal = -1;
      Parent() { super(c); }
      @Override public boolean onInterceptTouchEvent(MotionEvent e) { log.add("P?" + ACTIONS[e.getActionMasked()]); return e.getActionMasked() == steal; }
      @Override public boolean onTouchEvent(MotionEvent e) { log.add("P." + ACTIONS[e.getActionMasked()]); return true; }
    }
    Parent p = new Parent();
    Child low = new Child("low", true), high = new Child("high", false);
    c.root.removeAllViews();
    c.root.addView(p, 400, 400);
    p.addView(low, new FrameLayout.LayoutParams(200, 200));
    p.addView(high, new FrameLayout.LayoutParams(100, 100));
    p.measure(View.MeasureSpec.makeMeasureSpec(400, View.MeasureSpec.EXACTLY), View.MeasureSpec.makeMeasureSpec(400, View.MeasureSpec.EXACTLY));
    p.layout(0, 0, 400, 400);
    say("touch.through", () -> { log.clear(); touch(p, 0, 50, 50); touch(p, 2, 60, 70); touch(p, 1, 60, 70); return log; });
    say("touch.stolen", () -> { log.clear(); p.steal = 2; touch(p, 0, 150, 50); touch(p, 2, 160, 70); touch(p, 2, 170, 80); touch(p, 1, 170, 80); return log; });
    say("touch.kept", () -> { log.clear(); touch(p, 0, 150, 50); p.requestDisallowInterceptTouchEvent(true); touch(p, 2, 160, 70); touch(p, 1, 160, 70); p.steal = -1; return log; });
    say("touch.outside", () -> { log.clear(); touch(p, 0, 350, 350); touch(p, 1, 350, 350); return log; });
    say("touch.offset", () -> { log.clear(); low.setTranslationX(100); low.setRotation(180); touch(p, 0, 250, 50); touch(p, 1, 250, 50); low.setTranslationX(0); low.setRotation(0); return log; });
    say("touch.scrolled", () -> { log.clear(); p.scrollTo(0, 50); touch(p, 0, 150, 60); touch(p, 1, 150, 60); p.scrollTo(0, 0); return log; });
    say("touch.pointers", () -> {
      log.clear();
      long t = SystemClock.uptimeMillis();
      MotionEvent.PointerProperties[] pp = {new MotionEvent.PointerProperties(), new MotionEvent.PointerProperties()};
      MotionEvent.PointerCoords[] pc = {new MotionEvent.PointerCoords(), new MotionEvent.PointerCoords()};
      pp[0].id = 0; pp[1].id = 3; pc[0].x = 150; pc[0].y = 20; pc[1].x = 160; pc[1].y = 150; pc[0].pressure = pc[1].pressure = 1;
      int[] actions = {0, 5 | 1 << 8, 2, 6, 1};
      StringBuilder s = new StringBuilder();
      for (int a : actions) { MotionEvent e = MotionEvent.obtain(t, t, a, a == 0 || a == 1 ? 1 : 2, pp, pc, 0, 0, 1, 1, 0, 0, InputDevice.SOURCE_TOUCHSCREEN, 0); s.append(e.getPointerCount()).append(e.getActionIndex()).append(e.findPointerIndex(3)).append(' '); p.dispatchTouchEvent(e); e.recycle(); }
      return s + "" + log;
    });
    say("click", () -> {
      log.clear();
      Button b = new Button(c);
      b.setOnClickListener(v -> log.add("click"));
      b.setOnLongClickListener(v -> { log.add("long"); return true; });
      b.setOnTouchListener((v, e) -> { log.add("t" + e.getActionMasked()); return false; });
      p.removeAllViews();
      p.addView(b, 100, 60);
      b.layout(0, 0, 100, 60);
      touch(p, 0, 10, 10);
      boolean pressed = b.isPressed();
      touch(p, 2, 300, 300);
      touch(p, 1, 300, 300);
      b.performClick(); b.performLongClick();
      return pressed + " " + b.isPressed() + " " + log;
    });
    say("gestures", () -> {
      log.clear();
      GestureDetector d = new GestureDetector(c, new GestureDetector.SimpleOnGestureListener() {
        @Override public boolean onDown(MotionEvent e) { log.add("down"); return true; }
        @Override public boolean onSingleTapUp(MotionEvent e) { log.add("up"); return true; }
        @Override public boolean onDoubleTap(MotionEvent e) { log.add("double"); return true; }
        @Override public boolean onScroll(MotionEvent a, MotionEvent b, float x, float y) { log.add("scroll" + Math.round(x) + "," + Math.round(y)); return true; }
        @Override public boolean onFling(MotionEvent a, MotionEvent b, float x, float y) { log.add("fling" + Math.round(x / 100) + "," + Math.round(y / 100)); return true; }
      });
      long t = 1000;
      int[][] ev = {{0, 0, 100, 100}, {20, 1, 100, 100}, {120, 0, 102, 100}, {140, 1, 102, 100}, {1000, 0, 100, 100}, {1010, 2, 140, 100}, {1020, 2, 180, 100}, {1030, 2, 220, 100}, {1040, 1, 220, 100}};
      long down = 0;
      for (int[] e : ev) { if (e[1] == 0) down = t + e[0]; MotionEvent m = MotionEvent.obtain(down, t + e[0], e[1], e[2], e[3], 0); d.onTouchEvent(m); m.recycle(); }
      return log;
    });
    say("velocity", () -> { VelocityTracker v = VelocityTracker.obtain(); for (int i = 0; i < 6; i++) v.addMovement(MotionEvent.obtain(0, i * 10, i == 0 ? 0 : 2, i * 20, i * -5, 0)); v.computeCurrentVelocity(1000); String s = Math.round(v.getXVelocity()) + "," + Math.round(v.getYVelocity()); v.computeCurrentVelocity(1000, 500); return s + " " + Math.round(v.getXVelocity()); });
    say("config", () -> { ViewConfiguration v = ViewConfiguration.get(c); return v.getScaledTouchSlop() + " " + v.getScaledPagingTouchSlop() + " " + v.getScaledMinimumFlingVelocity() + " " + v.getScaledMaximumFlingVelocity() + " " + ViewConfiguration.getLongPressTimeout() + " " + ViewConfiguration.getTapTimeout() + " " + ViewConfiguration.getDoubleTapTimeout() + " " + v.getScaledDoubleTapSlop() + " " + v.getScaledEdgeSlop() + " " + v.getScaledOverscrollDistance() + " " + v.getScaledScrollBarSize() + " " + v.getScaledVerticalScrollFactor(); });
    say("scroller", () -> { OverScroller s = new OverScroller(c); s.fling(0, 0, 0, 4000, 0, 0, 0, 100000); Scroller q = new Scroller(c); q.fling(0, 0, 0, 4000, 0, 0, 0, 100000); return s.getFinalY() + " " + q.getFinalY() + " " + q.getDuration(); });

    say("focus.search", () -> {
      p.removeAllViews();
      int[][] at = {{0, 0}, {150, 0}, {300, 0}, {0, 150}, {150, 150}, {300, 150}};
      Button[] b = new Button[6];
      for (int i = 0; i < 6; i++) { b[i] = new Button(c); b[i].setText("" + i); b[i].setFocusableInTouchMode(true); FrameLayout.LayoutParams q = new FrameLayout.LayoutParams(90, 90); q.leftMargin = at[i][0]; q.topMargin = at[i][1]; p.addView(b[i], q); b[i].layout(at[i][0], at[i][1], at[i][0] + 90, at[i][1] + 90); }
      b[1].setNextFocusDownId(View.generateViewId()); b[5].setId(b[1].getNextFocusDownId());
      StringBuilder s = new StringBuilder();
      for (int dir : new int[] {View.FOCUS_RIGHT, View.FOCUS_LEFT, View.FOCUS_DOWN, View.FOCUS_UP, View.FOCUS_FORWARD, View.FOCUS_BACKWARD}) { View n = FocusFinder.getInstance().findNextFocus(p, b[1], dir); s.append(n == null ? "-" : ((Button) n).getText()); }
      return s;
    });
    say("focus.change", () -> {
      p.removeAllViews();
      log.clear();
      EditText a = new EditText(c), b = new EditText(c);
      a.setOnFocusChangeListener((v, on) -> log.add("a" + on)); b.setOnFocusChangeListener((v, on) -> log.add("b" + on));
      p.addView(a, 200, 80); p.addView(b, new FrameLayout.LayoutParams(200, 80, Gravity.BOTTOM));
      a.layout(0, 0, 200, 80); b.layout(0, 320, 200, 400);
      a.requestFocus(); b.requestFocus();
      String s = (c.getCurrentFocus() == b) + " " + (p.getFocusedChild() == b) + p.hasFocus() + p.isFocused();
      b.setVisibility(View.GONE);
      b.clearFocus();
      return log + s;
    });
    say("keys.focused", () -> {
      p.removeAllViews();
      log.clear();
      View v = new View(c) {
        @Override public boolean onKeyDown(int k, KeyEvent e) { log.add("down" + k + (e.getRepeatCount() == 0 && k == 29 ? "t" : "")); if (k == 29) { e.startTracking(); return true; } return super.onKeyDown(k, e); }
        @Override public boolean onKeyUp(int k, KeyEvent e) { log.add("up" + k + e.isTracking() + e.isCanceled()); return super.onKeyUp(k, e); }
        @Override public boolean onKeyLongPress(int k, KeyEvent e) { log.add("long"); return true; }
      };
      v.setFocusable(true); v.setFocusableInTouchMode(true);
      v.setOnClickListener(x -> log.add("click"));
      p.addView(v, 50, 50);
      v.layout(0, 0, 50, 50);
      v.requestFocus();
      for (int k : new int[] {29, 66}) { c.dispatchKeyEvent(new KeyEvent(0, k)); if (k == 29) c.dispatchKeyEvent(KeyEvent.changeFlags(new KeyEvent(0, 0, 0, k, 1), KeyEvent.FLAG_LONG_PRESS)); c.dispatchKeyEvent(new KeyEvent(1, k)); }
      return log;
    });
    say("keymap", () -> { KeyEvent e = new KeyEvent(0, 0, 0, KeyEvent.KEYCODE_A, 0, KeyEvent.META_SHIFT_ON); return (char) e.getUnicodeChar() + " " + e.getDisplayLabel() + " " + KeyEvent.keyCodeToString(66) + " " + KeyEvent.keyCodeFromString("KEYCODE_ENTER") + " " + e.isShiftPressed() + e.isPrintingKey() + " " + KeyCharacterMap.load(-1).getEvents("aB".toCharArray()).length; });
  }
  static void touch(View v, int action, float x, float y) {
    long t = SystemClock.uptimeMillis();
    MotionEvent e = MotionEvent.obtain(t, t, action, x, y, 0);
    v.dispatchTouchEvent(e);
    e.recycle();
  }
}

package dev.apksim.art;

import dev.apksim.art.Vm.Obj;

/** ScrollView and HorizontalScrollView. */
final class Scroll extends Box.Frame {
  private final boolean across;
  private boolean fill, smooth = true, dragging, moving;
  private int pointer = -1, last;
  private Motion.Velocity velocity;
  private final Scrollers.Path fling = new Scrollers.Path();
  private final Scrollers.Edge near = new Scrollers.Edge(), far = new Scrollers.Edge();
  private Widget pendingFocus;
  private Integer restored;

  Scroll(Vm vm, Obj peer) {
    super(vm, peer);
    across = role.startsWith("Horizontal");
    focusable = true;
    descendantFocusability = 0x40000;
    skipDraw = false;
  }
  @Override int defaultStyle() { return across ? A.horizontalScrollViewStyle : A.scrollViewStyle; }
  @Override boolean shouldDelayChildPressedState() { return true; }
  @Override Object getAccessibilityClassName() { return across ? "android.widget.HorizontalScrollView" : "android.widget.ScrollView"; }
  @Override void styled(Attrs a) { super.styled(a); fill = a.b(A.fillViewport, false); }

  @Override void addView(View child, int index, Lp lp) {
    if (!children.isEmpty()) throw new Vm.Thrown(new IllegalStateException((across ? "HorizontalScrollView" : "ScrollView") + " can host only one direct child"));
    super.addView(child, index, lp);
  }
  private Widget child() { return children.isEmpty() || !(children.get(0) instanceof Widget w) ? null : w; }
  private int position() { return across ? scrollX : scrollY; }
  private int range() {
    Widget c = child();
    if (c == null) return 0;
    Lp.Margin m = c.lp instanceof Lp.Margin x ? x : null;
    int size = across ? c.width + (m == null ? 0 : m.leftMargin + m.rightMargin) : c.height + (m == null ? 0 : m.topMargin + m.bottomMargin);
    return Math.max(0, size - (across ? width - padLeft - padRight : height - padTop - padBottom));
  }
  boolean isFillViewport() { return fill; }
  void setFillViewport(boolean v) { if (v != fill) { fill = v; vRequestLayout(); } }
  boolean isSmoothScrollingEnabled() { return smooth; }
  void setSmoothScrollingEnabled(boolean v) { smooth = v; }
  int getMaxScrollAmount() { return (across ? width : height) / 2; }
  void setEdgeEffectColor(int v) { near.color = far.color = v; }
  void setTopEdgeEffectColor(int v) { near.color = v; }
  void setBottomEdgeEffectColor(int v) { far.color = v; }
  int getTopEdgeEffectColor() { return near.color; }
  int getBottomEdgeEffectColor() { return far.color; }

  @Override void measureChildWithMargins(View child, int w, int usedW, int h, int usedH) {
    if (!(child instanceof Widget c)) { super.measureChildWithMargins(child, w, usedW, h, usedH); return; }
    Lp.Margin lp = (Lp.Margin) c.lp;
    int mx = padLeft + padRight + lp.leftMargin + lp.rightMargin + usedW, my = padTop + padBottom + lp.topMargin + lp.bottomMargin + usedH;
    if (across) c.measure(Math.max(0, size(w) - mx), getChildMeasureSpec(h, my, lp.height));
    else c.measure(getChildMeasureSpec(w, mx, lp.width), Math.max(0, size(h) - my));
  }
  @Override void measureChild(View child, int w, int h) { if (child instanceof Widget c && c.lp instanceof Lp.Margin) measureChildWithMargins(child, w, 0, h, 0); else super.measureChild(child, w, h); }
  @Override void onMeasure(int ws, int hs) {
    super.onMeasure(ws, hs);
    Widget c = child();
    if (!fill || c == null || mode(across ? ws : hs) == 0) return;
    Lp.Margin lp = (Lp.Margin) c.lp;
    int mx = padLeft + padRight + lp.leftMargin + lp.rightMargin, my = padTop + padBottom + lp.topMargin + lp.bottomMargin;
    if (across) { int want = measuredWidth - mx; if (c.measuredWidth < want) c.measure(spec(want, EXACTLY), getChildMeasureSpec(hs, my, lp.height)); }
    else { int want = measuredHeight - my; if (c.measuredHeight < want) c.measure(getChildMeasureSpec(ws, mx, lp.width), spec(want, EXACTLY)); }
  }
  @Override void onLayout(boolean changed, int l, int t, int r, int b) {
    super.onLayout(changed, l, t, r, b);
    if (across && rtl() && child() != null) {
      // Content wider than the view starts from its right edge.
      Widget c = child();
      if (c.l < padLeft) c.offsetLeftAndRight(padLeft - c.l);
      if (!laidOut && restored == null) scrollX = range();
    }
    if (restored != null) { int to = restored; restored = null; if (across) scrollX = to; else scrollY = to; }
    if (pendingFocus != null && pendingFocus.attached) reveal(pendingFocus);
    pendingFocus = null;
    vScrollTo(scrollX, scrollY);
  }
  @Override void onSizeChanged(int w, int h, int ow, int oh) {
    super.onSizeChanged(w, h, ow, oh);
    // A keyboard that shrinks the view must not cover the field being edited.
    if (hasFocus() && attachedWin().focus instanceof Widget f && f != this && (across ? w < ow : h < oh)) pendingFocus = f;
  }

  @Override void scrollTo(int x, int y) {
    if (child() == null) return;
    x = across ? Math.max(0, Math.min(range(), x)) : Math.max(0, Math.min(Math.max(0, child().width - width + padLeft + padRight), x));
    y = across ? Math.max(0, Math.min(Math.max(0, child().height - height + padTop + padBottom), y)) : Math.max(0, Math.min(range(), y));
    super.scrollTo(x, y);
  }
  private void to(int v) { vScrollTo(across ? v : scrollX, across ? scrollY : v); }
  void smoothScrollBy(int dx, int dy) {
    int by = across ? dx : dy, end = Math.max(0, Math.min(range(), position() + by));
    if (!laidOut || end == position()) { to(end); return; }
    fling.scroll(position(), end - position(), 250, vm.framework.now());
    invalidate();
  }
  void smoothScrollTo(int x, int y) { smoothScrollBy(x - scrollX, y - scrollY); }
  void fling(int v) {
    if (child() == null) return;
    fling.fling(position(), v, 0, range(), 0, vm.framework.now());
    invalidate();
  }
  @Override void computeScroll() {
    if (fling.done()) return;
    int old = position();
    float speed = fling.speed(vm.framework.now());
    int next = fling.step(vm.framework.now());
    if (next != old) {
      to(next);
      if (position() != next || (position() == 0 || position() == range()) && Math.abs(speed) > 100 && canOver()) (next <= 0 ? near : far).absorb(speed, vm.framework.now());
    }
    if (fling.done()) stop(); else postInvalidateOnAnimation();
  }
  private void stop() { stopNestedScroll(); }
  private boolean canOver() { return overScrollMode == 0 || overScrollMode == 1 && range() > 0; }
  boolean pageScroll(int direction) { boolean down = direction == 130 || direction == 66; int page = across ? width : height; int old = position(); smoothScrollBy(across ? down ? page : -page : 0, across ? 0 : down ? page : -page); return down ? old < range() : old > 0; }
  boolean fullScroll(int direction) { boolean end = direction == 130 || direction == 66; int old = position(); int d = (end ? range() : 0) - old; smoothScrollBy(across ? d : 0, across ? 0 : d); return d != 0; }
  boolean arrowScroll(int direction) {
    View from = findFocus();
    if (from == this) from = null;
    View next = from == null ? attachedWin().nearest(this, null, direction) : attachedWin().nearest(this, from, direction);
    boolean end = direction == 130 || direction == 66;
    if (next instanceof Widget w && w != this && near(w)) { reveal(w); w.vRequestFocus(direction, null); return true; }
    int by = getMaxScrollAmount();
    by = end ? Math.min(by, range() - position()) : -Math.min(by, position());
    if (by == 0) return false;
    smoothScrollBy(across ? by : 0, across ? 0 : by);
    return true;
  }
  private int[] in(Widget w) {
    Obj rect = vm.construct(Rects.TYPE);
    w.getDrawingRect(rect);
    if (w != this) offsetDescendantRectToMyCoords(w, rect);
    return Rects.get(rect);
  }
  private boolean near(Widget w) { int[] r = in(w); int room = across ? width : height, a = across ? r[0] : r[1], z = across ? r[2] : r[3]; return z + room / 2 >= position() && a - room / 2 <= position() + room; }
  private int delta(int[] r) {
    int start = position(), size = across ? width : height, end = start + size, fade = across ? getHorizontalFadingEdgeLength() : getVerticalFadingEdgeLength();
    int a = across ? r[0] : r[1], z = across ? r[2] : r[3], content = across ? child().width : child().height;
    if (a > 0) start += fade;
    if (z < content) end -= fade;
    if (z > end && a > start) return Math.min(z - a > size ? a - start : z - end, content - (position() + size));
    if (a < start && z < end) return Math.max(z - a > size ? -(end - z) : -(start - a), -position());
    return 0;
  }
  int computeScrollDeltaToGetChildRectOnScreen(Obj rect) { return child() == null ? 0 : delta(Rects.get(rect)); }
  private void reveal(Widget w) {
    if (child() == null) return;
    Obj rect = vm.construct(Rects.TYPE);
    w.getDrawingRect(rect);
    offsetDescendantRectToMyCoords(w, rect);
    int by = delta(Rects.get(rect));
    if (by != 0) to(position() + by);
  }
  @Override void requestChildFocus(View child, View focused) {
    if (focused instanceof Widget w) { if (!forceLayout && !layoutRequested) reveal(w); else pendingFocus = w; }
    super.requestChildFocus(child, focused);
  }
  @Override boolean requestChildRectangleOnScreen(View child, Obj rect, boolean immediate) {
    Widget c = (Widget) child;
    int[] r = Rects.get(rect);
    r[0] += c.l - c.scrollX; r[2] += c.l - c.scrollX; r[1] += c.t - c.scrollY; r[3] += c.t - c.scrollY;
    Rects.set(rect, r[0], r[1], r[2], r[3]);
    int by = delta(r);
    if (by == 0) return false;
    if (immediate) to(position() + by); else smoothScrollBy(across ? by : 0, across ? 0 : by);
    return true;
  }

  private int coordinate(Motion e, int i) { return Math.round(across ? e.x(i) : e.y(i)); }
  @Override boolean onInterceptTouchEvent(Motion e) {
    if (e.masked() == 2 && dragging) return true;
    if (range() == 0 && position() == 0) return false;
    switch (e.masked()) {
      case 0 -> {
        Widget c = child();
        float x = e.x() + scrollX, y = e.y() + scrollY;
        if (c == null || !(x >= c.l && x < c.r && y >= c.t && y < c.b)) { dragging = false; return false; }
        last = coordinate(e, 0);
        pointer = e.id(0);
        tracker(true).addMovement(e);
        dragging = !fling.done();
        fling.abort();
        startNestedScroll(across ? 1 : 2);
      }
      case 2 -> {
        int i = e.findPointerIndex(pointer);
        if (i < 0) return false;
        int at = coordinate(e, i);
        if (Math.abs(at - last) > 16 && (nestedAxes & (across ? 1 : 2)) == 0) {
          dragging = true;
          last = at;
          tracker(false).addMovement(e);
          claim(true);
        }
      }
      case 1, 3 -> { dragging = false; pointer = -1; velocity = null; stop(); }
      case 6 -> up(e);
      default -> {}
    }
    return dragging;
  }
  private Motion.Velocity tracker(boolean fresh) { if (velocity == null || fresh) velocity = Motion.Velocity.obtain(vm); return velocity; }
  private void up(Motion e) {
    if (e.id(e.actionIndex()) != pointer) return;
    int i = e.actionIndex() == 0 ? 1 : 0;
    last = coordinate(e, i);
    pointer = e.id(i);
    tracker(true);
  }
  private int offset;
  @Override boolean onTouchEvent(Motion e) {
    tracker(false);
    Motion moved = e.copy();
    if (e.masked() == 0) offset = 0;
    moved.offsetLocation(across ? offset : 0, across ? 0 : offset);
    switch (e.masked()) {
      case 0 -> {
        if (child() == null) return false;
        if (!fling.done()) {
          claim(true);
          fling.abort();
        }
        last = coordinate(e, 0);
        pointer = e.id(0);
        startNestedScroll(across ? 1 : 2);
      }
      case 2 -> {
        int i = e.findPointerIndex(pointer);
        if (i < 0) return true;
        int at = coordinate(e, i), by = last - at;
        int[] used = new int[2], window = new int[2];
        if (dispatchNestedPreScroll(across ? by : 0, across ? 0 : by, used, window)) {
          by -= used[across ? 0 : 1];
          offset += window[across ? 0 : 1];
          last -= window[across ? 0 : 1];
        }
        if (!dragging && Math.abs(by) > 16) {
          claim(true);
          dragging = true;
          by += by > 0 ? -16 : 16;
        }
        if (dragging) {
          last = at - window[across ? 0 : 1];
          int old = position();
          to(old + by);
          int took = position() - old, left = by - took;
          if (dispatchNestedScroll(across ? took : 0, across ? 0 : took, across ? left : 0, across ? 0 : left, window)) {
            last -= window[across ? 0 : 1];
            offset += window[across ? 0 : 1];
          } else if (left != 0 && canOver()) {
            float cross = across ? 1 - e.y(i) / Math.max(1, height) : e.x(i) / Math.max(1, width);
            (left < 0 ? near : far).pull(Math.abs(left) / (float) Math.max(1, across ? width : height), cross);
            invalidate();
          }
        }
      }
      case 1 -> {
        if (dragging) {
          velocity.addMovement(moved);
          velocity.computeCurrentVelocity(1000, 16000);
          int v = Math.round(across ? velocity.getXVelocity(pointer) : velocity.getYVelocity(pointer));
          if (Math.abs(v) > 100) {
            boolean can = (position() > 0 || -v > 0) && (position() < range() || -v < 0);
            if (!dispatchNestedPreFling(across ? -v : 0, across ? 0 : -v)) {
              boolean consumed = dispatchNestedFling(across ? -v : 0, across ? 0 : -v, can);
              if (can && !consumed) {
                if (has("fling", "(I)V")) up("fling", "(I)V", -v); else fling(-v);
              }
            }
          }
          end();
        }
      }
      case 3 -> { if (dragging) end(); }
      case 5 -> { last = coordinate(e, e.actionIndex()); pointer = e.id(e.actionIndex()); }
      case 6 -> up(e);
      default -> {}
    }
    if (velocity != null) velocity.addMovement(moved);
    return true;
  }
  private void end() { dragging = false; pointer = -1; velocity = null; near.release(vm.framework.now()); far.release(vm.framework.now()); stop(); invalidate(); }
  @Override void requestDisallowInterceptTouchEvent(boolean v) { if (v) velocity = null; super.requestDisallowInterceptTouchEvent(v); }

  @Override boolean onGenericMotionEvent(Motion e) {
    if (e.masked() != 8) return false;
    float by = across ? e.scrollX != 0 ? e.scrollX : (e.meta & 1) != 0 ? -e.scrollY : 0 : -e.scrollY;
    int next = Math.max(0, Math.min(range(), position() + Math.round(by * 128)));
    if (next == position()) return false;
    to(next);
    return true;
  }
  @Override boolean dispatchKeyEvent(Keys e) { return super.dispatchKeyEvent(e) || executeKeyEvent(e); }
  boolean executeKeyEvent(Keys e) {
    if (e.action != 0 || range() == 0) return false;
    boolean alt = (e.meta & 2) != 0;
    return switch (e.code) {
      case 19, 20 -> !across && (alt ? fullScroll(e.code == 19 ? 33 : 130) : arrowScroll(e.code == 19 ? 33 : 130));
      case 21, 22 -> across && (alt ? fullScroll(e.code == 21 ? 17 : 66) : arrowScroll(e.code == 21 ? 17 : 66));
      case 92, 93 -> pageScroll(e.code == 92 ? across ? 17 : 33 : across ? 66 : 130);
      case 62 -> pageScroll((e.meta & 1) != 0 ? across ? 17 : 33 : across ? 66 : 130);
      case 122 -> fullScroll(across ? 17 : 33);
      case 123 -> fullScroll(across ? 66 : 130);
      default -> false;
    };
  }

  @Override int computeVerticalScrollRange() { return across ? super.computeVerticalScrollRange() : child() == null ? height - padTop - padBottom : Math.max(range() + height - padTop - padBottom, 0); }
  @Override int computeVerticalScrollExtent() { return across ? super.computeVerticalScrollExtent() : height - padTop - padBottom; }
  @Override int computeHorizontalScrollRange() { return !across ? super.computeHorizontalScrollRange() : child() == null ? width - padLeft - padRight : range() + width - padLeft - padRight; }
  @Override int computeHorizontalScrollExtent() { return !across ? super.computeHorizontalScrollExtent() : width - padLeft - padRight; }
  @Override int computeVerticalScrollOffset() { return Math.max(0, scrollY); }

  @Override void draw(Obj canvas) {
    super.draw(canvas);
    if (near.idle() && far.idle()) return;
    GuestCanvas c = (GuestCanvas) canvas.data;
    boolean more = near.draw(c, across ? 0 : 1, scrollX, scrollY, width, height, false, vm.framework.now());
    more |= far.draw(c, across ? 0 : 1, scrollX, scrollY, width, height, true, vm.framework.now());
    if (more) postInvalidateOnAnimation();
  }
  @Override Obj onSaveInstanceState() { return saved(position()); }
  @Override void onRestoreInstanceState(Obj state) {
    if (state == null || !(state.data instanceof Saved s) || !(s.values()[0] instanceof Integer at)) { super.onRestoreInstanceState(state); return; }
    restored = at;
    vRequestLayout();
  }
}

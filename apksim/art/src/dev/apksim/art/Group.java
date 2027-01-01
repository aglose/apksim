package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import java.awt.geom.AffineTransform;
import java.util.ArrayList;
import java.util.List;

/** android.view.ViewGroup: children, measuring helpers, touch and focus routing, and drawing order. */
class Group extends Widget {
  static final String VIEW = "Landroid/view/View;", PARAMS = "Landroid/view/ViewGroup$LayoutParams;";
  boolean clipChildren = true, customDrawing, suppressed, pendingLayout, disallow, staticTransforms;
  Boolean transitionGroup;
  int layoutMode, persistentCache = 2;
  Object layoutAnimation, animationListener;
  Obj transition;
  private record Target(Widget child, int bits) {}
  private final List<Target> targets = new ArrayList<>();
  // Children that left the hierarchy but are drawn until their exit animation ends.
  List<View> leaving;

  Group(Vm vm, Obj peer) {
    super(vm, peer);
    skipDraw = true;
  }

  @Override void styled(Attrs a) {
    clipChildren = a.b(A.clipChildren, true);
    clipPadding = a.b(A.clipToPadding, true);
    addStatesFromChildren = a.b(A.addStatesFromChildren, false);
    super.styled(a);
    int focus = a.i(A.descendantFocusability, 0);
    descendantFocusability = switch (focus) { case 1 -> 0x40000; case 2 -> 0x60000; default -> 0x20000; };
    splitMotion = a.b(A.splitMotionEvents, true);
    if (a.has(A.transitionGroup)) transitionGroup = a.b(A.transitionGroup, false);
    blocksFocus = a.b(A.touchscreenBlocksFocus, false);
    if (a.b(A.animateLayoutChanges, false)) setLayoutTransition(vm.construct(LayoutTransitions.TYPE));
    int animation = a.res(A.layoutAnimation, 0);
    if (animation != 0) setLayoutAnimation(LayoutTransitions.controller(vm, (Obj) context, animation));
  }

  final List<Widget> widgets() {
    List<Widget> out = new ArrayList<>(children.size());
    for (View c : children) if (c instanceof Widget w) out.add(w);
    return out;
  }

  // ---------------------------------------------------------------- children

  void addView(View child) { vAdd(child, -1, null); }
  void addView(View child, int index) { vAdd(child, index, null); }
  void addView(View child, int w, int h) {
    Lp lp = defaultParams();
    lp.width = w;
    lp.height = h;
    vAdd(child, -1, lp);
  }
  void addView(View child, Lp lp) { vAdd(child, -1, lp); }
  private void vAdd(View child, int index, Lp lp) {
    if (child == null) throw new Vm.Thrown(new IllegalArgumentException("Cannot add a null child view to a ViewGroup"));
    if (lp == null) lp = child instanceof Widget w && w.lp != null ? w.lp : defaultParams();
    if (has("addView", "(" + VIEW + "I" + PARAMS + ")V")) up("addView", "(" + VIEW + "I" + PARAMS + ")V", child.peer, index, lp.peer);
    else addView(child, index, lp);
  }
  void addView(View child, int index, Lp lp) {
    if (child == null) throw new Vm.Thrown(new IllegalArgumentException("Cannot add a null child view to a ViewGroup"));
    vRequestLayout();
    insert(child, index, lp, false);
    invalidate();
  }
  boolean addViewInLayout(View child, int index, Lp lp) { return addViewInLayout(child, index, lp, false); }
  boolean addViewInLayout(View child, int index, Lp lp, boolean prevent) { insert(child, index, lp, prevent); return true; }

  final Lp defaultParams() {
    Object lp = vm.call(peer, "generateDefaultLayoutParams", "()" + PARAMS);
    if (lp == null) throw new Vm.Thrown(new IllegalArgumentException("generateDefaultLayoutParams() cannot return null"));
    return (Lp) ((Obj) lp).data;
  }

  private void insert(View child, int index, Lp lp, boolean prevent) {
    if (child.parent != null || child instanceof Widget w && w.attachedTo != null)
      throw new Vm.Thrown(new IllegalStateException("The specified child already has a parent. You must call removeView() on the child's parent first."));
    if (index > children.size()) throw new Vm.Thrown(new IndexOutOfBoundsException("index=" + index + " count=" + children.size()));
    if (leaving != null) leaving.remove(child);
    if (transition != null) LayoutTransitions.of(transition).adding(this, child);
    if ((int) vm.call(peer, "checkLayoutParams", "(" + PARAMS + ")Z", lp.peer) == 0)
      lp = (Lp) ((Obj) vm.call(peer, "generateLayoutParams", "(" + PARAMS + ")" + PARAMS, lp.peer)).data;
    if (child instanceof Widget w) {
      if (prevent) { w.lp = lp; w.layoutParams = lp.peer; }
      else w.setLayoutParams(lp);
    }
    children.add(index < 0 ? children.size() : index, child);
    child.parent = this;
    childDirty();
    if (child instanceof Widget w) {
      adoptFocus(w);
      if (attached) w.attach(true);
      if (w.duplicateParentState) w.vRefresh();
      w.resolveRtl();
    }
    added(child);
  }
  void added(View child) {
    String d = "(" + VIEW + ")V";
    if (has("onViewAdded", d)) up("onViewAdded", d, child.peer); else onViewAdded(child);
    if (hierarchyListener != null) vm.call(hierarchyListener, "onChildViewAdded", "(" + VIEW + VIEW + ")V", peer, child.peer);
  }
  private void removed(View child) {
    String d = "(" + VIEW + ")V";
    if (has("onViewRemoved", d)) up("onViewRemoved", d, child.peer); else onViewRemoved(child);
    if (hierarchyListener != null) vm.call(hierarchyListener, "onChildViewRemoved", "(" + VIEW + VIEW + ")V", peer, child.peer);
  }
  void onViewAdded(View child) {}
  void onViewRemoved(View child) {}
  void setOnHierarchyChangeListener(Object o) { hierarchyListener = o; }

  void removeView(View child) { if (remove(child)) { vRequestLayout(); invalidate(); } }
  void removeViewInLayout(View child) { remove(child); }
  void removeViewAt(int index) {
    if (index < 0 || index >= children.size()) throw new Vm.Thrown(new NullPointerException("no child at " + index));
    remove(children.get(index));
    vRequestLayout();
    invalidate();
  }
  void removeViews(int start, int count) { removeViewsInLayout(start, count); vRequestLayout(); invalidate(); }
  void removeViewsInLayout(int start, int count) { for (View c : List.copyOf(children.subList(start, start + count))) remove(c); }
  void removeAllViews() { removeAllViewsInLayout(); vRequestLayout(); invalidate(); }
  void removeAllViewsInLayout() { for (int i = children.size() - 1; i >= 0; i--) if (i < children.size()) remove(children.get(i)); }

  final boolean remove(View child) {
    int index = children.indexOf(child);
    if (index < 0) return false;
    Win win = attachedWin();
    boolean refocus = false;
    if (transition != null) LayoutTransitions.of(transition).removing(this, child);
    if (child instanceof Widget w) {
      cancelTarget(w);
      if (w.hasFocus()) { refocus = win != null; w.clearFocus(); }
      if (w.animation != null && !w.animation.ended || leaving != null && leaving.contains(child)) {
        if (leaving == null) leaving = new ArrayList<>();
        if (!leaving.contains(child)) leaving.add(child);
      }
      if (attached) w.attach(false);
    }
    index = children.indexOf(child);
    if (index >= 0) children.remove(index);
    child.parent = null;
    childDirty();
    removed(child);
    if (refocus && !vm.framework.windows.touchMode && getRootView() instanceof Widget root) root.requestFocus(130);
    return true;
  }
  final void left(View child) { if (leaving != null && leaving.remove(child)) vm.framework.invalidate(); }

  void detachViewFromParent(View child) { detachAt(children.indexOf(child)); }
  void detachViewFromParent(int index) { detachAt(index); }
  private void detachAt(int index) { if (index >= 0 && index < children.size()) children.remove(index).parent = null; }
  void detachViewsFromParent(int start, int count) { for (int i = 0; i < count; i++) detachAt(start); }
  void detachAllViewsFromParent() { while (!children.isEmpty()) detachAt(children.size() - 1); }
  void attachViewToParent(View child, int index, Lp lp) {
    if (child instanceof Widget w) { w.lp = lp; w.layoutParams = lp.peer; }
    children.add(index < 0 ? children.size() : index, child);
    child.parent = this;
    childDirty();
    if (child instanceof Widget w) { w.drawDirty = true; w.vInvalidate(); }
  }
  void removeDetachedView(View child, boolean animate) {
    if (child == null) return;
    if (child instanceof Widget w) {
      if (w.animation != null && animate) { if (leaving == null) leaving = new ArrayList<>(); leaving.add(child); }
      w.attach(false);
    }
    removed(child);
  }
  void startViewTransition(View child) {
    if (child.parent == this) { if (leaving == null) leaving = new ArrayList<>(); if (!leaving.contains(child)) leaving.add(child); }
  }
  void endViewTransition(View child) { left(child); }
  int getChildCount() { return children.size(); }
  View getChildAt(int i) { return i < 0 || i >= children.size() ? null : children.get(i); }
  int indexOfChild(View child) { return children.indexOf(child); }
  void bringChildToFront(View child) {
    if (!children.remove(child)) return;
    children.add(child);
    vRequestLayout();
    invalidate();
  }
  void childVisibility(Widget child, int old, int now) {
    if (transition != null) LayoutTransitions.of(transition).visibility(this, child, old, now);
  }
  void onSetLayoutParams(Widget child, Lp lp) { vRequestLayout(); }
  void setLayoutTransition(Obj t) { transition = t; }
  Obj getLayoutTransition() { return transition; }
  boolean layoutAnimationDue;
  void setLayoutAnimation(Obj c) { layoutAnimation = c; layoutAnimationDue = c != null; }
  Object getLayoutAnimation() { return layoutAnimation; }
  void setLayoutAnimationListener(Object o) { animationListener = o; }
  void scheduleLayoutAnimation() { layoutAnimationDue = layoutAnimation != null; }
  void startLayoutAnimation() { if (layoutAnimation != null) { layoutAnimationDue = true; vRequestLayout(); } }
  void suppressLayout(boolean v) {
    suppressed = v;
    if (!v && pendingLayout) { pendingLayout = false; vRequestLayout(); }
  }
  boolean isLayoutSuppressed() { return suppressed; }
  @Override void layout(int l, int t, int r, int b) {
    if (suppressed) { pendingLayout = true; return; }
    if (transition != null && LayoutTransitions.of(transition).isChangingLayout()) { LayoutTransitions.of(transition).held(this); return; }
    super.layout(l, t, r, b);
    if (transition != null) LayoutTransitions.of(transition).laidOut(this);
    if (layoutAnimationDue && !children.isEmpty()) { layoutAnimationDue = false; LayoutTransitions.start(this); }
  }
  int getLayoutMode() { return layoutMode; }
  void setLayoutMode(int v) { layoutMode = v; }

  // ---------------------------------------------------------------- layout parameters

  boolean checkLayoutParams(Lp lp) { return lp != null; }
  Lp generateDefaultLayoutParams() { Lp lp = make(); lp.width = lp.height = Lp.WRAP; return lp; }
  Lp generateLayoutParams(Obj set) { Lp lp = make(); lp.init((Obj) context, set); return lp; }
  @Hosts.Sig("(Landroid/view/ViewGroup$LayoutParams;)") Lp generateLayoutParams(Lp src) { return copy(src); }
  Lp copy(Lp src) { return src; }
  /** A new parameter object of the kind this layout reads. */
  Lp make() { return Lp.make(vm, PARAMS, Lp.class); }

  // ---------------------------------------------------------------- measuring

  static int getChildMeasureSpec(int spec, int padding, int dimension) {
    int mode = mode(spec), room = Math.max(0, size(spec) - padding);
    if (dimension >= 0) return spec(dimension, EXACTLY);
    if (mode == EXACTLY) return spec(room, dimension == Lp.MATCH ? EXACTLY : AT_MOST);
    return mode == AT_MOST ? spec(room, AT_MOST) : spec(room, 0);
  }
  void measureChildren(int w, int h) { for (Widget c : widgets()) if (c.visibility != GONE) vMeasureChild(c, w, h); }
  private void vMeasureChild(Widget c, int w, int h) {
    if (has("measureChild", "(" + VIEW + "II)V")) up("measureChild", "(" + VIEW + "II)V", c.peer, w, h); else measureChild(c, w, h);
  }
  void measureChild(View child, int w, int h) {
    if (!(child instanceof Widget c)) return;
    c.measure(getChildMeasureSpec(w, padLeft + padRight, c.lp.width), getChildMeasureSpec(h, padTop + padBottom, c.lp.height));
  }
  void measureChildWithMargins(View child, int w, int usedW, int h, int usedH) {
    if (!(child instanceof Widget c)) return;
    int mx = 0, my = 0;
    if (c.lp instanceof Lp.Margin m) { mx = m.leftMargin + m.rightMargin; my = m.topMargin + m.bottomMargin; }
    c.measure(getChildMeasureSpec(w, padLeft + padRight + mx + usedW, c.lp.width),
        getChildMeasureSpec(h, padTop + padBottom + my + usedH, c.lp.height));
  }
  final void vMeasureChildWithMargins(Widget c, int w, int usedW, int h, int usedH) {
    String d = "(" + VIEW + "IIII)V";
    if (has("measureChildWithMargins", d)) up("measureChildWithMargins", d, c.peer, w, usedW, h, usedH);
    else measureChildWithMargins(c, w, usedW, h, usedH);
  }
  boolean isMeasureWithLargestChildEnabled() { return false; }

  void offsetDescendantRectToMyCoords(View child, Obj rect) { shift(child, rect, 1); }
  void offsetRectIntoDescendantCoords(View child, Obj rect) { shift(child, rect, -1); }
  private void shift(View child, Obj rect, int sign) {
    int x = 0, y = 0;
    View v = child;
    for (; v != null && v != this; v = v.parent) {
      if (!(v instanceof Widget w)) break;
      x += w.l - w.scrollX;
      y += w.t - w.scrollY;
    }
    if (v != this) throw new Vm.Thrown(new IllegalArgumentException("parameter must be a descendant of this view"));
    vm.call(rect, "offset", "(II)V", sign * x, sign * y);
  }
  void offsetChildrenTopAndBottom(int d) { for (Widget c : widgets()) { c.t += d; c.b += d; } invalidate(); }
  boolean getChildVisibleRect(View child, Obj rect, Obj offset) { return child instanceof Widget w && w.getGlobalVisibleRect(rect, offset); }

  // ---------------------------------------------------------------- touch

  boolean onInterceptTouchEvent(Motion e) { return false; }
  private boolean vIntercept(Motion e) {
    return has("onInterceptTouchEvent", MOTION) ? (int) up("onInterceptTouchEvent", MOTION, e.peer) != 0 : onInterceptTouchEvent(e);
  }
  void requestDisallowInterceptTouchEvent(boolean v) {
    if (disallow == v) return;
    disallow = v;
    claim(v);
  }
  boolean shouldDelayChildPressedState() { return true; }
  final boolean vDelayPress() {
    return has("shouldDelayChildPressedState", "()Z") ? (int) up("shouldDelayChildPressedState", "()Z") != 0 : shouldDelayChildPressedState();
  }
  void setMotionEventSplittingEnabled(boolean v) { splitMotion = v; }
  boolean isMotionEventSplittingEnabled() { return splitMotion; }
  void setTouchscreenBlocksFocus(boolean v) { blocksFocus = v; }
  boolean getTouchscreenBlocksFocus() { return blocksFocus; }
  boolean onRequestSendAccessibilityEvent(View child, Obj e) { return true; }
  boolean requestSendAccessibilityEvent(View child, Obj e) { return true; }

  private Target target(Widget child) {
    for (Target t : targets) if (t.child == child) return t;
    return null;
  }
  private void cancelTarget(Widget child) {
    Target t = target(child);
    if (t == null) return;
    targets.remove(t);
    Motion e = Motion.make(vm, 3, vm.framework.now(), vm.framework.now(), 0, 0);
    child.vTouch(e);
  }

  /** Children from back to front: by Z, then by the custom order or the index. */
  final List<View> order() {
    int n = children.size();
    List<View> out = new ArrayList<>(n);
    boolean raised = false;
    for (int i = 0; i < n; i++) {
      int index = customDrawing ? vOrder(n, i) : i;
      View c = children.get(index);
      out.add(c);
      raised |= c instanceof Widget w && w.elev + w.tz != 0;
    }
    if (raised) out.sort((a, b) -> Float.compare(z(a), z(b)));
    return out;
  }
  private static float z(View v) { return v instanceof Widget w ? w.elev + w.tz : 0; }
  private int vOrder(int n, int i) {
    return has("getChildDrawingOrder", "(II)I") ? (int) up("getChildDrawingOrder", "(II)I", n, i) : getChildDrawingOrder(n, i);
  }
  int getChildDrawingOrder(int n, int i) { return i; }
  int getChildDrawingOrder(int i) { return customDrawing ? vOrder(children.size(), i) : i; }
  void setChildrenDrawingOrderEnabled(boolean v) { customDrawing = v; }
  boolean isChildrenDrawingOrderEnabled() { return customDrawing; }

  /** A point in this group's coordinates, moved into a child's. */
  static float[] into(Group g, Widget c, float x, float y) {
    float[] p = {x + g.scrollX - c.l, y + g.scrollY - c.t};
    if (c.moved()) try { undo(c.matrix(), p); }
    catch (java.awt.geom.NoninvertibleTransformException e) { p[0] = p[1] = Float.NaN; }
    return p;
  }

  /** Move a point back through a transform. */
  static void undo(AffineTransform t, float[] p) throws java.awt.geom.NoninvertibleTransformException {
    double[] d = {p[0], p[1]};
    t.inverseTransform(d, 0, d, 0, 1);
    p[0] = (float) d[0];
    p[1] = (float) d[1];
  }

  private boolean send(Motion e, boolean cancel, Widget child, int bits) {
    Motion own = bits == -1 ? e : e.split(bits);
    if (own == null) return false;
    int action = own.action;
    if (cancel) own.action = 3;
    boolean handled;
    if (child == null) handled = superTouch(own);
    else {
      AffineTransform t = AffineTransform.getTranslateInstance(child.l - scrollX, child.t - scrollY);
      if (child.moved()) t.concatenate(child.matrix());
      AffineTransform old = own.space;
      own.enter(t);
      handled = child.vTouch(own);
      own.space = old;
    }
    own.action = action;
    return handled;
  }
  private boolean superTouch(Motion e) { return super.dispatchTouchEvent(e); }

  @Override boolean dispatchTouchEvent(Motion e) {
    int action = e.masked();
    if (action == 0) { targets.clear(); disallow = false; stopNestedScroll(); }
    boolean intercepted = action != 0 && targets.isEmpty();
    if (!intercepted && (!disallow || action == 0)) intercepted = vIntercept(e);
    boolean canceled = action == 3, handled = false;
    Widget fresh = null;
    if (!canceled && !intercepted && (action == 0 || splitMotion && action == 5)) {
      int index = e.actionIndex(), bit = splitMotion ? 1 << e.id(index) : -1;
      for (int i = 0; i < targets.size(); i++) if (bit != -1) targets.set(i, new Target(targets.get(i).child, targets.get(i).bits & ~bit));
      targets.removeIf(t -> t.bits == 0);
      float x = e.x(index), y = e.y(index);
      List<View> order = order();
      for (int i = order.size() - 1; i >= 0; i--) {
        if (!(order.get(i) instanceof Widget c) || c.visibility != 0 && c.animation == null) continue;
        float[] p = into(this, c, x, y);
        if (!c.pointIn(p[0], p[1], 0)) continue;
        Target known = target(c);
        if (known != null) {
          targets.set(targets.indexOf(known), new Target(c, known.bits | bit));
          fresh = null;
          break;
        }
        if (send(e, false, c, bit)) {
          targets.add(new Target(c, bit));
          fresh = c;
          handled = true;
          break;
        }
      }
      if (fresh == null && !targets.isEmpty() && targets.stream().noneMatch(t -> t.bits == -1 || (t.bits & bit) != 0)) {
        Target last = targets.get(0);
        targets.set(0, new Target(last.child, last.bits | bit));
      }
    }
    if (targets.isEmpty()) handled = send(e, canceled, null, -1);
    else for (Target t : List.copyOf(targets)) {
      if (t.child == fresh) { handled = true; continue; }
      boolean stop = intercepted;
      if (send(e, stop || canceled, t.child, t.bits)) handled = true;
      if (stop) targets.removeIf(x -> x.child == t.child);
    }
    if (canceled || action == 1) { targets.clear(); disallow = false; }
    else if (action == 6) {
      int bit = 1 << e.id(e.actionIndex());
      targets.replaceAll(t -> t.bits == -1 ? t : new Target(t.child, t.bits & ~bit));
      targets.removeIf(t -> t.bits == 0);
    }
    return handled;
  }

  private <T> T inside(Widget c, Motion e, java.util.function.Supplier<T> run) {
    AffineTransform t = AffineTransform.getTranslateInstance(c.l - scrollX, c.t - scrollY);
    if (c.moved()) t.concatenate(c.matrix());
    AffineTransform old = e.space;
    e.enter(t);
    try { return run.get(); } finally { e.space = old; }
  }
  private boolean under(View child, Motion e) {
    if (!(child instanceof Widget c) || c.visibility != 0) return false;
    float[] p = into(this, c, e.x(), e.y());
    return c.pointIn(p[0], p[1], 0);
  }
  @Override boolean dispatchGenericPointerEvent(Motion e) {
    List<View> order = order();
    for (int i = order.size() - 1; i >= 0; i--)
      if (order.get(i) instanceof Widget c && under(c, e) && inside(c, e, () -> c.vGeneric(e))) return true;
    return false;
  }
  @Override boolean dispatchGenericFocusedEvent(Motion e) {
    Widget child = focused ? null : focusedChild();
    return child != null && inside(child, e, () -> child.vGeneric(e));
  }

  private List<Widget> hovering = List.of();
  private boolean hoverSelf;
  boolean onInterceptHoverEvent(Motion e) { return false; }
  private static boolean as(Motion e, int action, java.util.function.BooleanSupplier run) {
    int was = e.action;
    e.action = action;
    try { return run.getAsBoolean(); } finally { e.action = was; }
  }
  /** Tell the children the pointer enters, moves over and leaves, and this view when none of them takes it. */
  @Override boolean dispatchHoverEvent(Motion e) {
    int action = e.masked();
    boolean stop = has("onInterceptHoverEvent", MOTION) ? (int) up("onInterceptHoverEvent", MOTION, e.peer) != 0 : onInterceptHoverEvent(e);
    List<Widget> old = hovering, now = new ArrayList<>();
    boolean handled = false;
    if (!stop && action != 10) {
      List<View> order = order();
      for (int i = order.size() - 1; i >= 0 && !handled; i--) {
        if (!(order.get(i) instanceof Widget c) || !under(c, e)) continue;
        now.add(c);
        if (!old.contains(c)) handled = inside(c, e, () -> as(e, 9, () -> c.vHover(e)));
        if (action == 7) handled |= inside(c, e, () -> as(e, 7, () -> c.vHover(e)));
      }
    }
    hovering = now;
    for (Widget c : old) if (!now.contains(c) && c.parent == this) handled |= inside(c, e, () -> as(e, 10, () -> c.vHover(e)));
    boolean self = !handled && action != 10;
    if (self) {
      if (!hoverSelf) { hoverSelf = true; handled = as(e, 9, () -> superHover(e)); }
      if (action == 7) handled |= as(e, 7, () -> superHover(e));
    } else if (hoverSelf) {
      hoverSelf = false;
      handled |= as(e, 10, () -> superHover(e));
    }
    return handled;
  }
  private boolean superHover(Motion e) { return super.dispatchHoverEvent(e); }
  @Override void addTouchables(Object list) { super.addTouchables(list); for (Widget c : widgets()) vm.call(c.peer, "addTouchables", "(Ljava/util/ArrayList;)V", list); }
  void cleanupLayoutState(View child) { ((Widget) child).forceLayout = child.layoutRequested = false; }
  void setChildrenDrawingCacheEnabled(boolean v) { for (Widget c : widgets()) c.setDrawingCacheEnabled(v); }
  void updateViewLayout(View child, Lp params) { ((Widget) child).setLayoutParams(params); }
  Obj invalidateChildInParent(int[] at, Obj rect) { invalidate(); return getParent(); }

  @Override void dispatchSetPressed(boolean v) {
    for (Widget c : widgets()) if (!v || !c.clickable && !c.longClickable) c.vPressed(v);
  }
  @Override void dispatchSetSelected(boolean v) { for (Widget c : widgets()) c.vSelected(v); }
  @Override void dispatchSetActivated(boolean v) { for (Widget c : widgets()) c.vActivated(v); }
  @Override void jumpDrawablesToCurrentState() { super.jumpDrawablesToCurrentState(); for (Widget c : widgets()) c.jumpDrawablesToCurrentState(); }
  @Override void makeOptionalFitsSystemWindows() { super.makeOptionalFitsSystemWindows(); for (Widget c : widgets()) c.makeOptionalFitsSystemWindows(); }
  boolean addStatesFromChildren;
  void setAddStatesFromChildren(boolean v) { addStatesFromChildren = v; vRefresh(); }
  boolean addStatesFromChildren() { return addStatesFromChildren; }
  void childDrawableStateChanged(View child) { if (addStatesFromChildren) vRefresh(); }
  /** With addStatesFromChildren, a frame around a field looks focused, pressed or selected when the field is. */
  @Override int[] onCreateDrawableState(int extra) {
    if (!addStatesFromChildren) return super.onCreateDrawableState(extra);
    int need = 0;
    List<Widget> all = widgets();
    for (Widget c : all) {
      if (c.duplicateParentState) throw new Vm.Thrown(new IllegalStateException(
          "addStateFromChildren cannot be enabled if a child has duplicateParentState set to true"));
      need += c.getDrawableState().length;
    }
    int[] state = super.onCreateDrawableState(extra + need);
    for (Widget c : all) state = mergeDrawableStates(state, c.getDrawableState());
    return state;
  }
  void childHasTransientStateChanged(View child, boolean v) {
    if (parent == null || transients > 0) return;
    for (View c : children) if (c != child && (int) vm.call(c.peer, "hasTransientState", "()Z") != 0) return;
    vm.call(parent.peer, "childHasTransientStateChanged", "(Landroid/view/View;Z)V", peer, v ? 1 : 0); // the first or the last of them in here
  }
  /** The nearest views that matter to a screen reader, in reading order. */
  @Override void addChildrenForAccessibility(Object list) {
    if (vm.call(peer, "getAccessibilityNodeProvider", "()" + AccessNodes.PROVIDER) != null) return;
    java.util.List<Widget> read = new java.util.ArrayList<>();
    for (Widget w : widgets()) {
      if (w.visibility != 0) continue;
      int at = read.size();
      while (at > 0 && w.before(read.get(at - 1))) at--;
      read.add(at, w);
    }
    for (Widget w : read) {
      if (w.included()) vm.call(list, "add", "(Ljava/lang/Object;)Z", w.peer);
      else vm.call(w.peer, "addChildrenForAccessibility", "(Ljava/util/ArrayList;)V", list);
    }
  }

  // ---------------------------------------------------------------- keys and focus

  @Override boolean dispatchKeyEvent(Keys e) {
    if (focused) return super.dispatchKeyEvent(e);
    Widget child = focusedChild();
    return child != null && child.placed() && child.vKey(e); // a key before the first layout goes nowhere
  }
  @Override boolean dispatchKeyShortcutEvent(Keys e) {
    if (focused) return super.dispatchKeyShortcutEvent(e);
    Widget child = focusedChild();
    return child != null && child.placed() && child.vShortcut(e);
  }
  @Override boolean dispatchKeyEventPreIme(Keys e) {
    if (focused) return super.dispatchKeyEventPreIme(e);
    Widget child = focusedChild();
    if (child == null) return false;
    return child.has("dispatchKeyEventPreIme", "(" + KEY + ")Z") ? (int) child.up("dispatchKeyEventPreIme", "(" + KEY + ")Z", e.peer) != 0 : child.dispatchKeyEventPreIme(e);
  }
  final Widget focusedChild() {
    View v = findFocus();
    while (v != null && v.parent != this) v = v.parent;
    return v instanceof Widget w ? w : null;
  }
  View getFocusedChild() { return focusedChild(); }
  void requestChildFocus(View child, View focused) {
    if (descendantFocusability == 0x60000) return;
    if (parent != null) vm.call(parent.peer, "requestChildFocus", "(" + VIEW + VIEW + ")V", peer, focused == null ? null : focused.peer);
  }
  void clearChildFocus(View child) {}
  void focusableViewAvailable(View v) {}
  void recomputeViewAttributes(View v) {}
  void requestTransparentRegion(View v) {}
  boolean requestChildRectangleOnScreen(View child, Obj rect, boolean immediate) { return false; }
  int getDescendantFocusability() { return descendantFocusability; }
  void setDescendantFocusability(int v) { descendantFocusability = v; }
  @Override boolean hasFocusable() {
    if (visibility != 0) return false;
    if (super.hasFocusable()) return true;
    if (descendantFocusability == 0x60000) return false;
    for (Widget c : widgets()) if (c.hasFocusable()) return true;
    return false;
  }
  @Override boolean requestFocus(int direction, Obj rect) {
    if (descendantFocusability == 0x60000) return takeFocus(direction, rect);
    if (descendantFocusability == 0x20000) return takeFocus(direction, rect) || vDescendants(direction, rect);
    return vDescendants(direction, rect) || takeFocus(direction, rect);
  }
  private boolean vDescendants(int direction, Obj rect) {
    String d = "(ILandroid/graphics/Rect;)Z";
    return has("onRequestFocusInDescendants", d) ? (int) up("onRequestFocusInDescendants", d, direction, rect) != 0 : onRequestFocusInDescendants(direction, rect);
  }
  boolean onRequestFocusInDescendants(int direction, Obj rect) {
    boolean forward = (direction & 2) != 0;
    int n = children.size();
    for (int i = 0; i < n; i++)
      if (children.get(forward ? i : n - 1 - i) instanceof Widget c && c.visibility == 0 && c.vRequestFocus(direction, rect)) return true;
    return false;
  }
  View focusSearch(View from, int direction) {
    if (parent != null) return (View) data(vm.call(parent.peer, "focusSearch", "(" + VIEW + "I)" + VIEW, from == null ? null : from.peer, direction));
    Win win = attachedWin();
    return win == null ? null : win.nearest(this, from, direction);
  }
  static Object data(Object o) { return o == null ? null : ((Obj) o).data; }
  @Override void focusables(Object list, int direction, int mode) {
    if (visibility != 0) return;
    if (descendantFocusability != 0x40000) super.focusables(list, direction, mode);
    int before = ((List<?>) Interpreter.identity(list)).size();
    if (descendantFocusability != 0x60000) for (Widget c : widgets()) {
      if (c.visibility != 0) continue;
      String d = "(Ljava/util/ArrayList;II)V";
      if (c.has("addFocusables", d)) c.up("addFocusables", d, list, direction, mode); else c.focusables(list, direction, mode);
    }
    if (descendantFocusability == 0x40000 && ((List<?>) Interpreter.identity(list)).size() == before) super.focusables(list, direction, mode);
  }
  @Override boolean restoreDefaultFocus() {
    for (Widget c : widgets()) if (c.defaultFocus && c.requestFocus(130)) return true;
    return requestFocus(130);
  }

  // ---------------------------------------------------------------- insets and nested scrolling as a parent

  // Apps for Android 10 and earlier see insets consumed by one child withheld from its later siblings.
  @Override Obj dispatchApplyWindowInsets(Obj insets) {
    insets = super.dispatchApplyWindowInsets(insets);
    if (Insets.isConsumed(insets)) return insets;
    if (vm.framework.targetSdk() < 30) {
      for (Widget c : widgets()) {
        insets = c.vInsets(insets);
        if (Insets.isConsumed(insets)) break;
      }
    } else for (Widget c : widgets()) c.vInsets(insets);
    return insets;
  }

  int nestedAxes;
  int getNestedScrollAxes() { return nestedAxes; }
  boolean onStartNestedScroll(View child, View target, int axes) { return false; }
  void onNestedScrollAccepted(View child, View target, int axes) { nestedAxes = axes; }
  void onStopNestedScroll(View child) { stopNestedScroll(); nestedAxes = 0; }
  void onNestedScroll(View target, int cx, int cy, int ux, int uy) { dispatchNestedScroll(cx, cy, ux, uy, null); }
  void onNestedPreScroll(View target, int dx, int dy, int[] consumed) { dispatchNestedPreScroll(dx, dy, consumed, null); }
  boolean onNestedFling(View target, float vx, float vy, boolean consumed) { return dispatchNestedFling(vx, vy, consumed); }
  boolean onNestedPreFling(View target, float vx, float vy) { return dispatchNestedPreFling(vx, vy); }
  boolean onNestedPrePerformAccessibilityAction(View target, int action, Obj args) { return false; }

  // ---------------------------------------------------------------- drawing

  boolean getClipChildren() { return clipChildren; }
  void setClipChildren(boolean v) { if (clipChildren != v) { clipChildren = v; invalidate(); } }
  boolean getClipToPadding() { return clipPadding; }
  void setClipToPadding(boolean v) { if (clipPadding != v) { clipPadding = v; invalidate(); } }
  void setAlwaysDrawnWithCacheEnabled(boolean v) {}
  void setAnimationCacheEnabled(boolean v) {}
  void setPersistentDrawingCache(int v) { persistentCache = v; }
  int getPersistentDrawingCache() { return persistentCache; }
  void setStaticTransformationsEnabled(boolean v) { staticTransforms = v; }
  boolean isTransitionGroup() { return transitionGroup != null ? transitionGroup : backgroundDrawable != null || transitionName != null; }
  void setTransitionGroup(boolean v) { transitionGroup = v; }

  @Override void dispatchDraw(Obj canvas) {
    GuestCanvas c = (GuestCanvas) canvas.data;
    int count = c.saveCount();
    if (clipPadding && (padLeft | padTop | padRight | padBottom) != 0) {
      c.save();
      c.clip(new java.awt.Rectangle(scrollX + padLeft, scrollY + padTop, width - padLeft - padRight, height - padTop - padBottom), "INTERSECT");
    }
    for (View child : order()) if (child.visibility == 0 || child instanceof Widget w && (w.animation != null || w.fading)) vDrawChild(child, c);
    if (leaving != null) for (View child : List.copyOf(leaving)) if (child.parent != this) vDrawChild(child, c);
    while (c.saveCount() > count) c.restore();
  }
  private void vDrawChild(View child, GuestCanvas c) {
    String d = "(Landroid/graphics/Canvas;" + VIEW + "J)Z";
    if (has("drawChild", d)) up("drawChild", d, c.peer, child.peer, vm.framework.now()); else drawChild(c.peer, child, 0);
  }
  /** Something below changed without its own drawing being stale: show another frame. */
  void onDescendantInvalidated(View child, View target) {
    childDirty();
    vm.framework.invalidate();
    if (target instanceof Widget w) tellParents(w);
  }
  static final String DESCENDANT = "(" + VIEW + VIEW + ")V";
  private int hears; // 0 not looked up yet, 1 yes, 2 no
  final boolean hearsDescendants() {
    if (hears == 0) hears = has("onDescendantInvalidated", DESCENDANT) ? 1 : 2;
    return hears == 1;
  }
  boolean drawChild(Obj canvas, View child, long time) {
    GuestCanvas c = (GuestCanvas) canvas.data;
    return Drawing.child((Widget) child, c);
  }

  // ---------------------------------------------------------------- state

  @Override void dispatchSaveInstanceState(Obj c) {
    saveSelf(c);
    for (Widget w : widgets()) if (w.saveFromParent) w.vSave(c);
  }
  @Override void dispatchRestoreInstanceState(Obj c) {
    restoreSelf(c);
    for (Widget w : widgets()) if (w.saveFromParent) w.vRestore(c);
  }
  @Override Object getAccessibilityClassName() { return "android.view.ViewGroup"; }
  boolean showContextMenuForChild(View v) { return parent instanceof Group g && g.showContextMenuForChild(v); }
  Obj startActionModeForChild(View v, Obj callback) { return startActionModeForChild(v, callback, 0); }
  Obj startActionModeForChild(View v, Obj callback, int type) {
    if (parent != null) return (Obj) vm.call(parent.peer, "startActionModeForChild",
        "(" + VIEW + "Landroid/view/ActionMode$Callback;I)Landroid/view/ActionMode;", v.peer, callback, type);
    Win win = attachedWin();
    return win == null ? null : win.actionMode(callback, type);
  }
}

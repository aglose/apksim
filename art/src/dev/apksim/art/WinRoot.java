package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import java.util.ArrayList;
import java.util.List;

/** android.view.ViewRootImpl as an app sees it: the parent of a window's root view, and nobody's child. */
final class WinRoot implements Hosts.Attached {
  static final String TYPE = "Landroid/view/ViewRootImpl;";
  private final Win win;
  private final Obj peer;

  WinRoot(Win win) {
    this.win = win;
    peer = win.vm.allocate(TYPE);
    peer.data = this;
  }
  @Override public Obj peer() { return peer; }

  // AttachedSurfaceControl belongs to this attachment, including while its window is hidden.
  private final List<Object> listeners = new ArrayList<>();
  private Obj inputToken;

  int getBufferTransformHint() { return win.transformHint; }
  void addOnBufferTransformHintChangedListener(Object listener) {
    if (listener == null) throw new Vm.Thrown(new NullPointerException("listener"));
    if (listeners.contains(listener)) throw new Vm.Thrown(new IllegalArgumentException("previously registered listener"));
    listeners.add(listener);
  }
  void removeOnBufferTransformHintChangedListener(Object listener) {
    if (listener == null) throw new Vm.Thrown(new NullPointerException("listener"));
    listeners.remove(listener);
  }
  @Hosts.Internal void transformChanged() {
    for (Object listener : List.copyOf(listeners))
      win.vm.call(listener, "onBufferTransformHintChanged", "(I)V", win.transformHint);
  }
  @Hosts.Internal void detached() {
    listeners.clear();
    inputToken = null;
    win.touchable = null;
    win.childInsets = null;
  }
  Obj getInputTransferToken() {
    if (win.removed || !win.root.attached) throw new Vm.Thrown(new IllegalStateException("Window with no input channel"));
    if (inputToken == null) {
      inputToken = win.vm.allocate("Landroid/window/InputTransferToken;");
      inputToken.data = win.token();
    }
    return inputToken;
  }
  void setTouchableRegion(Obj region) {
    win.touchable = region == null ? null : new java.awt.geom.Area((java.awt.geom.Area) region.data);
    win.requestLayout();
  }
  void setChildBoundingInsets(Obj rect) {
    if (rect == null) throw new Vm.Thrown(new NullPointerException("insets"));
    int[] values = Rects.get(rect);
    for (int n : values) if (n < 0) throw new Vm.Thrown(new IllegalArgumentException("Negative insets"));
    win.childInsets = (values[0] | values[1] | values[2] | values[3]) == 0 ? null : values;
    win.fw.invalidate();
  }
  // The software compositor cannot attach arbitrary SurfaceControl layers.
  Obj buildReparentTransaction(Obj child) { return null; }
  boolean applyTransactionOnDraw(Obj transaction) { return false; }

  Obj getParent() { return null; }
  Obj getParentForAccessibility() { return null; }
  void requestLayout() { win.requestLayout(); }
  boolean isLayoutRequested() { return win.layoutRequested; }
  void requestFitSystemWindows() { win.insetsDirty = true; win.fw.invalidate(); }
  void onDescendantInvalidated(View child, View target) { win.fw.invalidate(); }
  void invalidateChild(View child, Obj rect) { win.fw.invalidate(); }
  Obj invalidateChildInParent(int[] at, Obj rect) { win.fw.invalidate(); return null; }
  void requestChildFocus(View child, View focused) { win.fw.invalidate(); }
  void clearChildFocus(View child) { win.fw.invalidate(); }
  void focusableViewAvailable(View v) {}
  void childDrawableStateChanged(View v) {}
  void recomputeViewAttributes(View v) { win.systemUi(); }
  void requestTransparentRegion(View v) {} // surfaces are drawn in place, without a hole in the window
  void requestDisallowInterceptTouchEvent(boolean v) {} // nothing above the window intercepts
  boolean requestChildRectangleOnScreen(View child, Obj rect, boolean immediate) { return false; }
  View focusSearch(View from, int direction) { return win.nearest(win.root, from, direction); }
  View keyboardNavigationClusterSearch(View from, int direction) { return null; }
  void bringChildToFront(View v) {}
  boolean getChildVisibleRect(View child, Obj rect, Obj offset) {
    return (int) win.vm.call(rect, "intersect", "(IIII)Z", 0, 0, win.width, win.height) != 0;
  }
  boolean showContextMenuForChild(View v) { return false; }
  boolean showContextMenuForChild(View v, float x, float y) { return false; }
  Obj startActionModeForChild(View v, Obj callback) { return null; }
  Obj startActionModeForChild(View v, Obj callback, int type) { return null; } // the window's own callback answers next
  void childHasTransientStateChanged(View v, boolean on) {}
  // Accessibility events go to services, and none is connected.
  boolean requestSendAccessibilityEvent(View child, Obj event) { return false; }
  void notifySubtreeAccessibilityStateChanged(View child, View source, int type) {}
  boolean canResolveLayoutDirection() { return true; }
  boolean isLayoutDirectionResolved() { return true; }
  int getLayoutDirection() { return win.fw.rtl() ? 1 : 0; }
  boolean canResolveTextDirection() { return true; }
  boolean isTextDirectionResolved() { return true; }
  int getTextDirection() { return 1; }
  boolean canResolveTextAlignment() { return true; }
  boolean isTextAlignmentResolved() { return true; }
  int getTextAlignment() { return 1; }
  boolean onStartNestedScroll(View child, View target, int axes) { return false; }
  void onNestedScrollAccepted(View child, View target, int axes) {}
  void onStopNestedScroll(View target) {}
  void onNestedScroll(View target, int dx, int dy, int ux, int uy) {}
  void onNestedPreScroll(View target, int dx, int dy, int[] consumed) {}
  boolean onNestedFling(View target, float vx, float vy, boolean consumed) { return false; }
  boolean onNestedPreFling(View target, float vx, float vy) { return false; }
  boolean onNestedPrePerformAccessibilityAction(View target, int action, Obj args) { return false; }
}

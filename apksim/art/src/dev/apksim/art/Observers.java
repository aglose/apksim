package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import java.util.ArrayList;
import java.util.List;

/** android.view.ViewTreeObserver. A detached view's observer is merged into its window's on attach. */
final class Observers implements Hosts.Attached {
  static final String TYPE = "Landroid/view/ViewTreeObserver;";
  private final Vm vm;
  private final Obj peer;
  boolean alive = true;
  final List<Object> layout = new ArrayList<>(), preDraw = new ArrayList<>(), draw = new ArrayList<>(), scroll = new ArrayList<>(),
      touch = new ArrayList<>(), focus = new ArrayList<>(), window = new ArrayList<>(), windowFocus = new ArrayList<>(),
      commits = new ArrayList<>(), exclusion = new ArrayList<>();
  private final List<List<Object>> all = List.of(layout, preDraw, draw, scroll, touch, focus, window, windowFocus, commits, exclusion);

  Observers(Vm vm, Obj peer) { this.vm = vm; this.peer = peer; }
  @Override public Obj peer() { return peer; }
  static Obj make(Vm vm) {
    Obj peer = vm.allocate(TYPE);
    peer.data = new Observers(vm, peer);
    return peer;
  }

  void merge(Observers from) {
    for (int i = 0; i < all.size(); i++) all.get(i).addAll(from.all.get(i));
    from.alive = false;
    for (List<Object> list : from.all) list.clear();
  }

  private void add(List<Object> list, Object o) {
    if (!alive) throw new Vm.Thrown(new IllegalStateException("This ViewTreeObserver is not alive, call getViewTreeObserver() again"));
    list.add(o);
    vm.framework.invalidate();
  }
  private void drop(List<Object> list, Object o) {
    if (!alive) throw new Vm.Thrown(new IllegalStateException("This ViewTreeObserver is not alive, call getViewTreeObserver() again"));
    list.removeIf(x -> x == o);
  }
  boolean isAlive() { return alive; }
  void addOnGlobalLayoutListener(Object o) { add(layout, o); }
  void removeOnGlobalLayoutListener(Object o) { drop(layout, o); }
  void removeGlobalOnLayoutListener(Object o) { drop(layout, o); }
  void addOnPreDrawListener(Object o) { add(preDraw, o); }
  void removeOnPreDrawListener(Object o) { drop(preDraw, o); }
  void addOnDrawListener(Object o) { add(draw, o); }
  void removeOnDrawListener(Object o) { drop(draw, o); }
  void addOnScrollChangedListener(Object o) { add(scroll, o); }
  void removeOnScrollChangedListener(Object o) { drop(scroll, o); }
  void addOnTouchModeChangeListener(Object o) { add(touch, o); }
  void removeOnTouchModeChangeListener(Object o) { drop(touch, o); }
  void addOnGlobalFocusChangeListener(Object o) { add(focus, o); }
  void removeOnGlobalFocusChangeListener(Object o) { drop(focus, o); }
  void addOnWindowAttachListener(Object o) { add(window, o); }
  void removeOnWindowAttachListener(Object o) { drop(window, o); }
  void addOnWindowFocusChangeListener(Object o) { add(windowFocus, o); }
  void removeOnWindowFocusChangeListener(Object o) { drop(windowFocus, o); }
  void registerFrameCommitCallback(Object o) { add(commits, o); }
  boolean unregisterFrameCommitCallback(Object o) { return commits.remove(o); }
  void addOnSystemGestureExclusionRectsChangedListener(Object o) { add(exclusion, o); }
  void removeOnSystemGestureExclusionRectsChangedListener(Object o) { drop(exclusion, o); }

  void dispatchOnGlobalLayout() { tell(layout, "onGlobalLayout"); }
  void dispatchOnDraw() { tell(draw, "onDraw"); }
  /** True when a listener wants the frame skipped. */
  boolean dispatchOnPreDraw() {
    boolean cancel = false;
    for (Object o : List.copyOf(preDraw)) cancel |= (int) vm.call(o, "onPreDraw", "()Z") == 0;
    return cancel;
  }
  private void tell(List<Object> list, String name) { for (Object o : List.copyOf(list)) vm.call(o, name, "()V"); }
  void scrolled() { dispatchOnScrollChanged(); }
  void dispatchOnScrollChanged() { tell(scroll, "onScrollChanged"); } // Compose calls it for its own scrolling
  void touchMode(boolean on) { for (Object o : List.copyOf(touch)) vm.call(o, "onTouchModeChanged", "(Z)V", on ? 1 : 0); }
  void focus(View old, View now) {
    for (Object o : List.copyOf(focus)) vm.call(o, "onGlobalFocusChanged", "(Landroid/view/View;Landroid/view/View;)V",
        old == null ? null : old.peer, now == null ? null : now.peer);
  }
  void attached(boolean on) { tell(window, on ? "onWindowAttached" : "onWindowDetached"); }
  void windowFocus(boolean on) { for (Object o : List.copyOf(windowFocus)) vm.call(o, "onWindowFocusChanged", "(Z)V", on ? 1 : 0); }
  void committed() {
    List<Object> done = List.copyOf(commits);
    commits.clear();
    for (Object o : done) if (o instanceof Runnable r) r.run(); else vm.call(o, "run", "()V");
  }
}

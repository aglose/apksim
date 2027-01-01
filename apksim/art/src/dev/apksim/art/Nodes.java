package dev.apksim.art;

import dev.apksim.art.Vm.Obj;

/** What platform views tell the accessibility API, and what they do when it acts on them. */
final class Nodes {
  private static final String INFO = AccessNodes.INFO;
  private Nodes() {}

  static void event(Widget w, Obj event) {
    Vm vm = w.vm;
    Beans.set(event, "className", w.getAccessibilityClassName());
    Beans.set(event, "packageName", vm.framework.context.pkg);
    Beans.set(event, "enabled", w.enabled ? 1 : 0);
    Beans.set(event, "contentDescription", w.getContentDescription());
    Beans.set(event, "source", w.peer);
    Beans.set(event, "scrollable", w.scrolls() ? 1 : 0);
  }

  static Obj create(Widget w) {
    Object info = w.vm.callStatic(INFO, "obtain", "(Landroid/view/View;)" + INFO, w.peer);
    w.vm.call(w.peer, "onInitializeAccessibilityNodeInfo", "(" + INFO + ")V", info);
    return (Obj) info;
  }

  /** The shown views of a subtree, a parent before its children and those in drawing order. */
  static void visible(Widget w, java.util.List<Widget> out) {
    if (w.visibility != 0) return;
    out.add(w);
    for (View c : w instanceof Group g ? g.order() : w.children)
      visible((Widget) c, out);
  }

  /** What the views of a subtree say about themselves, with the nodes a toolkit draws inside one of them. */
  static java.util.List<AccessNodes.Node> read(Widget root) {
    return read(root, false);
  }

  /** A deferred failure capture can outlive the window's visibility, but never its attachment. */
  static java.util.List<AccessNodes.Node> read(Widget root, boolean hiddenByWindow) {
    java.util.List<AccessNodes.Node> out = new java.util.ArrayList<>();
    read(root, out, hiddenByWindow);
    return out;
  }
  private static void read(Widget w, java.util.List<AccessNodes.Node> out, boolean hiddenByWindow) {
    if (w.visibility != 0 && !hiddenByWindow) return; // what an open drawer hides from a screen reader is on the screen all the same
    Vm vm = w.vm;
    Object provider = AccessNodes.provider(vm, w.peer, w.accessibilityDelegate);
    if (provider != null) { out.addAll(AccessNodes.read(vm, w.peer, provider)); }
    else if (w.accessibility != 2) out.add(AccessNodes.node(vm, w.peer, null, -1, (Obj) vm.call(w.peer, "createAccessibilityNodeInfo", "()" + INFO)));
    for (View c : w instanceof Group g ? g.order() : w.children)
      read((Widget) c, out, false);
  }

  /** A view's edges on the screen, cut to those of its parents. One out of sight ends before it starts, as on Android. */
  private static int[] clipped(Widget w) {
    double l = 0, t = 0, r = w.width, b = w.height;
    View v = w;
    for (; v instanceof Widget at; v = v.parent) {
      if (at.moved()) {
        var box = at.matrix().createTransformedShape(new java.awt.geom.Rectangle2D.Double(l, t, r - l, b - t)).getBounds2D();
        l = box.getMinX(); t = box.getMinY(); r = box.getMaxX(); b = box.getMaxY();
      }
      l += at.l; r += at.l; t += at.t; b += at.t;
      if (!(at.parent instanceof Widget p)) break;
      l = Math.max(0, l - p.scrollX);
      t = Math.max(0, t - p.scrollY);
      r = Math.min(p.width, r - p.scrollX);
      b = Math.min(p.height, b - p.scrollY);
    }
    if (v != null && v.parent != null) { l += v.parent.left; r += v.parent.left; t += v.parent.top; b += v.parent.top; }
    Win win = w.attachedWin();
    int x = win == null ? 0 : win.x, y = win == null ? 0 : win.y;
    return new int[]{(int) Math.round(l) + x, (int) Math.round(t) + y, (int) Math.round(r) + x, (int) Math.round(b) + y};
  }

  private static int bit(boolean v) { return v ? 1 : 0; }
  static void fill(Widget w, Obj info) {
    Vm vm = w.vm;
    int[] on = clipped(w);
    vm.call(info, "setBoundsInScreen", "(Landroid/graphics/Rect;)V", Rects.make(vm, on[0], on[1], on[2], on[3]));
    vm.call(info, "setBoundsInParent", "(Landroid/graphics/Rect;)V", Rects.make(vm, 0, 0, w.width, w.height));
    if (w.parent != null) vm.call(info, "setParent", "(Landroid/view/View;)V", w.parent.peer);
    Beans.set(info, "className", w.getAccessibilityClassName());
    Beans.set(info, "packageName", vm.framework.context.pkg);
    String name = w.id > 0 && w.id >>> 24 != 0 ? vm.resources.entryName(w.id) : null;
    if (name != null) Beans.set(info, "viewIdResourceName", (w.id >>> 24 == 1 ? "android" : vm.framework.context.pkg) + ":id/" + name);
    Object description = w.getContentDescription();
    if (description != null) Beans.set(info, "contentDescription", description);
    if (w.stateDescription != null) Beans.set(info, "stateDescription", w.stateDescription);
    if (w.paneTitle != null) Beans.set(info, "paneTitle", w.paneTitle);
    if (w.tooltip != null) Beans.set(info, "tooltipText", w.tooltip);
    Beans.set(info, "enabled", bit(w.enabled));
    // A list answers for its rows: they are what is clicked, not the list.
    Lists.Rows list = w.parent instanceof Lists.Rows r && w.enabled && r.enabled ? r : null;
    boolean row = list != null && !w.hasExplicitFocusable();
    boolean click = row || w.clickable && !(w instanceof Lists.Rows), hold = list != null && list.isLongClickable() || w.isLongClickable();
    Beans.set(info, "clickable", bit(click));
    Beans.set(info, "longClickable", bit(hold));
    Beans.set(info, "focusable", bit(w.focusable));
    Beans.set(info, "focused", bit(w.focused));
    Beans.set(info, "selected", bit(w.selected));
    Beans.set(info, "heading", bit(w.heading));
    Beans.set(info, "liveRegion", w.accessibilityLive);
    Beans.set(info, "visibleToUser", bit(w.attached && w.isShown() && w.getGlobalVisibleRect(vm.construct(Rects.TYPE))));
    int actions = 0x40 | 4 | 8; // accessibility focus, select and clear the selection, which any view may support
    if (w.enabled) {
      if (w.focusable) actions |= w.focused ? 2 : 1;
      if (click) actions |= AccessNodes.CLICK;
      if (hold) actions |= AccessNodes.LONG_CLICK;
    }
    actions |= w.accessible(info);
    if (w instanceof Text t ? !t.text.isEmpty() : description != null && !description.toString().isEmpty()) {
      actions |= 0x100 | 0x200 | 0x20000; // move by letters, words, ... and select a range
      Beans.set(info, "movementGranularities", w instanceof Text ? 31 : 11);
    }
    if (w instanceof Text t) {
      boolean hinting = t.text.isEmpty() && !t.hint.isEmpty();
      if (!t.text.isEmpty() || hinting) Beans.set(info, "text", t.password && !hinting ? "\u2022".repeat(t.text.length()) : hinting ? t.hint : t.shown);
      if (!t.hint.isEmpty()) Beans.set(info, "hintText", t.hint);
      Beans.set(info, "showingHintText", bit(hinting));
      Beans.set(info, "password", bit(t.password));
      Beans.set(info, "editable", bit(t.edit));
      if (t.edit && t.enabled) actions |= AccessNodes.SET_TEXT;
      if (t.error != null) Beans.set(info, "error", t.error);
    }
    if (vm.isInstance(w.peer, "Landroid/widget/Checkable;")) {
      Beans.set(info, "checkable", 1);
      Beans.set(info, "checked", vm.call(w.peer, "isChecked", "()Z"));
    }
    vm.call(info, "addAction", "(I)V", actions);
    if (w instanceof Group g) {
      Object near = vm.construct("Ljava/util/ArrayList;");
      vm.call(g.peer, "addChildrenForAccessibility", "(Ljava/util/ArrayList;)V", near);
      for (int i = 0, n = (int) vm.call(near, "size", "()I"); i < n; i++) vm.call(info, "addChild", "(Landroid/view/View;)V", vm.call(near, "get", "(I)Ljava/lang/Object;", i));
    }
  }

  static boolean perform(Widget w, int action, Obj args) {
    Vm vm = w.vm;
    if (action == AccessNodes.CLICK && w.parent instanceof Lists.Rows r && !w.hasExplicitFocusable()) {
      int at = r.getPositionForView(w);
      return at >= 0 && w.enabled && r.enabled && r.performItemClick(w, at, r.getItemIdAtPosition(at));
    }
    if (w.act(action, args)) return true;
    switch (action) {
      case AccessNodes.CLICK -> { return w.clickable && w.enabled && (int) vm.call(w.peer, "performClick", "()Z") != 0; }
      case AccessNodes.LONG_CLICK -> { return w.isLongClickable() && w.enabled && w.vLongClick(); }
      case 1 -> { return !w.focused && w.vRequestFocus(130, null); }
      case 2 -> { if (!w.focused) return false; w.clearFocus(); return true; }
      case 4 -> { if (w.selected) return false; w.setSelected(true); return true; }
      case 8 -> { if (!w.selected) return false; w.setSelected(false); return true; }
      case AccessNodes.SCROLL_FORWARD, AccessNodes.SCROLL_BACKWARD -> {
        int sign = action == AccessNodes.SCROLL_FORWARD ? 1 : -1;
        boolean vertical = w.canScrollVertically(sign);
        if (!vertical && !w.canScrollHorizontally(sign)) return false;
        vm.call(w.peer, "scrollBy", "(II)V", vertical ? 0 : sign * w.width, vertical ? sign * w.height : 0);
        return true;
      }
      case AccessNodes.SET_TEXT -> {
        if (!(w instanceof Text t) || !t.edit) return false;
        Object text = args == null ? null : vm.call(args, "getCharSequence", "(Ljava/lang/String;)Ljava/lang/CharSequence;", "ACTION_ARGUMENT_SET_TEXT_CHARSEQUENCE");
        vm.call(t.peer, "setText", "(Ljava/lang/CharSequence;)V", text == null ? "" : text);
        return true;
      }
      case 0x01020036 -> { Obj r = Rects.make(vm, 0, 0, w.width, w.height); return w.requestRectangleOnScreen(r, false); }
      default -> { return false; }
    }
  }
}

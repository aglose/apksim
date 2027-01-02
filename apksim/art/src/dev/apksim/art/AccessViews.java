package dev.apksim.art;

import dev.apksim.art.Vm.Obj;

/** What the framework's own AccessibilityDelegate answers for its host: the view's behaviour without a delegate. */
final class AccessViews {
  static final String DELEGATE = "Landroid/view/View$AccessibilityDelegate;";
  private static final String VIEW = "Landroid/view/View;", INFO = AccessNodes.INFO, BUNDLE = "Landroid/os/Bundle;";
  private static final String EVENT = "Landroid/view/accessibility/AccessibilityEvent;";

  private AccessViews() {}

  private static Widget host(Object v) { return (Widget) ((Obj) v).data; }

  /** The view's delegate answers a call that the platform's own View would answer. */
  static Object ask(Widget w, String name, String args, String ret, Object... a) {
    Object[] all = new Object[a.length + 1];
    all[0] = w.peer;
    System.arraycopy(a, 0, all, 1, a.length);
    return w.vm.call(w.accessibilityDelegate, name, "(" + VIEW + args + ")" + ret, all);
  }

  static Object delegate(Vm vm, String method, Object[] a) {
    switch (method) {
      case "<init>()V" -> {}
      case "onInitializeAccessibilityNodeInfo(" + VIEW + INFO + ")V" -> Nodes.fill(host(a[0]), (Obj) a[1]);
      case "onInitializeAccessibilityEvent(" + VIEW + EVENT + ")V" -> Nodes.event(host(a[0]), (Obj) a[1]);
      case "performAccessibilityAction(" + VIEW + "I" + BUNDLE + ")Z" -> { return Nodes.perform(host(a[0]), (int) a[1], (Obj) a[2]) ? 1 : 0; }
      case "getAccessibilityNodeProvider(" + VIEW + ")" + AccessNodes.PROVIDER -> { return null; }
      // Android sends events only while an accessibility service listens, and none is connected here.
      case "sendAccessibilityEvent(" + VIEW + "I)V", "sendAccessibilityEventUnchecked(" + VIEW + EVENT + ")V",
           "onPopulateAccessibilityEvent(" + VIEW + EVENT + ")V" -> {}
      case "dispatchPopulateAccessibilityEvent(" + VIEW + EVENT + ")Z" -> { return 0; }
      case "onRequestSendAccessibilityEvent(Landroid/view/ViewGroup;" + VIEW + EVENT + ")Z" -> { return 1; }
      default -> { return Platform.MISSING; }
    }
    return null;
  }
}

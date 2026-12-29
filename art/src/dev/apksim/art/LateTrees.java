package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import java.util.List;

/**
 * Views that describe what they show only while accessibility is on: Flutter answers no AccessibilityNodeProvider and
 * builds no semantics tree until then. The first command that reads the tree of such a view turns accessibility on,
 * as a screen reader's start does, and waits for the tree. It stays on, and the log says so.
 */
final class LateTrees {
  private static final String STATE = "onAccessibilityStateChanged";
  private boolean on;
  private long until; // when the wait for a tree ends

  static LateTrees of(Vm vm) { return vm.state(LateTrees.class, v -> new LateTrees()); }

  boolean on() { return on; }

  void enable(Vm vm) {
    if (on) return;
    on = true;
    for (Object listener : List.copyOf(vm.framework.context.accessibilityListeners)) vm.call(listener, STATE, "(Z)V", 1);
  }

  /** Whether a command that reads the tree has to wait for it. */
  boolean holds(Vm vm, String line) {
    if (!(line.equals("nodes") || line.startsWith("ui ") || line.startsWith("uiautomator dump") || line.startsWith("nodes ") || line.startsWith("tap-text ")) || vm.framework.finished()) return false;
    boolean waiting = false;
    for (Widget v : vm.framework.windows.views()) if (v.width > 0 && v.height > 0 && silent(vm, v)) { waiting = true; break; }
    if (!waiting) { until = 0; return false; }
    if (until == 0) {
      until = System.nanoTime() + 3_000_000_000L;
      if (!on) {
        System.err.println("[apksim] accessibility on: a view describes itself only for a screen reader");
        enable(vm);
      }
    }
    return System.nanoTime() < until;
  }

  /** A view of the app that has its own provider and nothing in it yet. */
  private static boolean silent(Vm vm, View v) {
    if (!Kit.code(v.peer.type) || !vm.hasMethod(v.peer, "getAccessibilityNodeProvider", "()" + AccessNodes.PROVIDER)) return false;
    Object provider = vm.call(v.peer, "getAccessibilityNodeProvider", "()" + AccessNodes.PROVIDER);
    return provider == null && !of(vm).on || provider != null && AccessNodes.read(vm, v.peer, provider).isEmpty();
  }
}

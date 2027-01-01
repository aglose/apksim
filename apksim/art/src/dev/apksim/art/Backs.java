package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import java.util.ArrayList;
import java.util.List;

/** android.window.OnBackInvokedDispatcher of one window or activity: callbacks by priority, newest first. */
final class Backs implements Hosts.Peer {
  static final String TYPE = "Landroid/window/OnBackInvokedDispatcher;";
  record Entry(int priority, Object callback) {}
  final List<Entry> entries = new ArrayList<>();
  Backs(Vm vm, Obj peer) {}

  static Obj make(Vm vm) {
    Obj peer = vm.allocate(TYPE);
    peer.data = new Backs(vm, peer);
    return peer;
  }
  void registerOnBackInvokedCallback(int priority, Object callback) {
    if (callback == null) throw new Vm.Thrown(new NullPointerException());
    if (priority < 0 && priority != -2) throw new Vm.Thrown(new IllegalArgumentException("Application registered OnBackInvokedCallback cannot have negative priority. Priority: " + priority));
    unregisterOnBackInvokedCallback(callback);
    int at = 0;
    while (at < entries.size() && entries.get(at).priority > priority) at++;
    entries.add(at, new Entry(priority, callback));
  }
  void unregisterOnBackInvokedCallback(Object callback) { entries.removeIf(e -> e.callback == callback); }

  /** The callback that goes first, or null. */
  Object first() { return entries.isEmpty() ? null : entries.get(0).callback; }

  /** Run the callback that goes first. False when there is none. */
  static boolean invoke(Vm vm, Obj peer) {
    Backs b = (Backs) peer.data;
    Object callback = b.first();
    if (callback == null) return false;
    // The Back key starts and finishes a gesture that never moves.
    if (vm.isInstance(callback, "Landroid/window/OnBackAnimationCallback;"))
      vm.call(callback, "onBackStarted", "(Landroid/window/BackEvent;)V", vm.construct("Landroid/window/BackEvent;", "(FFFI)V", 0, 0, 0, 2 /* EDGE_NONE */));
    vm.call(callback, "onBackInvoked", "()V");
    return true;
  }
}

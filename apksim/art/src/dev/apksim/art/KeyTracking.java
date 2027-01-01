package dev.apksim.art;

import dev.apksim.art.Vm.Obj;

/** android.view.KeyEvent.DispatcherState: which key is down and followed until its release. */
final class KeyTracking implements Hosts.Attached {
  static final String TYPE = "Landroid/view/KeyEvent$DispatcherState;";
  private final Obj peer;
  private int code;
  private Object target;
  private final java.util.Set<Integer> longPressed = new java.util.HashSet<>();

  KeyTracking(Vm vm, Obj peer) { this.peer = peer; }
  @Override public Obj peer() { return peer; }
  static KeyTracking make(Vm vm) {
    Obj peer = vm.allocate(TYPE);
    KeyTracking out = new KeyTracking(vm, peer);
    peer.data = out;
    return out;
  }

  void init() {}
  void reset() { code = 0; target = null; longPressed.clear(); }
  void reset(Object owner) { if (target == owner) { code = 0; target = null; } }
  void startTracking(Keys e, Object owner) {
    if (e.action != 0) throw new Vm.Thrown(new IllegalArgumentException("Can only start tracking on a down event"));
    code = e.code;
    target = owner;
  }
  boolean isTracking(Keys e) { return code == e.code; }
  void performedLongPress(Keys e) { longPressed.add(e.code); }
  void handleUpEvent(Keys e) {
    if (longPressed.remove(e.code)) e.flags |= 0x20 | 0x100; // canceled by its long press
    if (code == e.code) {
      e.flags |= 0x200; // the down of this press was followed
      code = 0;
      target = null;
    }
  }
}

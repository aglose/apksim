package dev.apksim.art;

import dev.apksim.art.Vm.Obj;

/** android.view.ViewAnimationUtils: a circle that uncovers or covers a view. */
final class Reveals implements Hosts.Peer {
  static { Hosts.host("Landroid/view/ViewAnimationUtils;", Reveals.class); }
  static void hosts() {}
  Reveals(Vm vm, Obj peer) {}

  static Obj createCircularReveal(Vm vm, View view, int x, int y, float from, float to) {
    if (view == null) throw new Vm.Thrown(new NullPointerException());
    Widget w = (Widget) view;
    Animators.Value v = Animators.Value.over(vm, from, to);
    v.begun = () -> { if (!w.attached) throw new Vm.Thrown(new IllegalStateException("Cannot start this animator on a detached view!")); };
    v.updated = () -> { // the values as they are, not as anybody else reads them
      float r = from + (to - from) * v.fraction;
      w.reveal = new java.awt.geom.Ellipse2D.Float(x - r, y - r, 2 * r, 2 * r);
      w.invalidate();
    };
    v.ended = () -> { w.reveal = null; w.invalidate(); };
    return v.peer;
  }
}

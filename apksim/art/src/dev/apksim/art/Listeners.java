package dev.apksim.art;

import dev.apksim.art.Vm.Obj;

/** Click handlers named in XML with android:onClick. */
final class Listeners {
  private Listeners() {}

  /** The activity behind a themed context. */
  static Obj owner(Vm vm, Obj context) {
    Obj at = context;
    while (at != null && !vm.isInstance(at, Framework.ACTIVITY) && at.data instanceof Obj base && vm.isInstance(base, "Landroid/content/Context;")) at = base;
    return at;
  }

  static Object method(Vm vm, Widget w, String name) {
    return Guest.callback("Landroid/view/View$OnClickListener;", (n, a) -> {
      for (Obj at = (Obj) w.context; at != null; at = at.data instanceof Obj base ? base : null)
        if (vm.hasMethod(at, name, "(Landroid/view/View;)V")) { vm.call(at, name, "(Landroid/view/View;)V", w.peer); return null; }
      throw new Vm.Thrown(new IllegalStateException("Could not find method " + name + "(View) in a parent or ancestor Context for android:onClick attribute defined on view " + w.peer.type));
    });
  }
}

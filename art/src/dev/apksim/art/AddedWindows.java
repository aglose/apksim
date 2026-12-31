package dev.apksim.art;

import dev.apksim.art.Vm.Obj;

/** Windows an app puts on the screen through WindowManager: Compose popups, floating views and overlays. */
final class AddedWindows {
  private static final String VIEW = "(Landroid/view/View;", LP = VIEW + "Landroid/view/ViewGroup$LayoutParams;)V";
  private AddedWindows() {}
  record LocalManager(PhoneWindow parent) {}

  static Object invoke(Vm vm, Obj manager, String method, Object[] a) {
    switch (method) {
      case "addView" + LP -> add(vm, manager, view(a[0]), a[1]);
      case "updateViewLayout" + LP -> {
        Win win = find(vm, a[0]);
        Lp.Window next = params(a[1]);
        view(a[0]).setLayoutParams(next);
        if (win.params != next) win.params.copy(next);
        win.changed();
      }
      case "removeView" + VIEW + ")V", "removeViewImmediate" + VIEW + ")V" -> vm.framework.windows.remove(find(vm, a[0]));
      default -> { return Platform.MISSING; }
    }
    return null;
  }

  private static Widget view(Object v) {
    if (v == null) throw new Vm.Thrown(new IllegalArgumentException("view must not be null"));
    return (Widget) ((Obj) v).data;
  }
  private static Lp.Window params(Object v) {
    if (!(v instanceof Obj o && o.data instanceof Lp.Window p)) throw new Vm.Thrown(new IllegalArgumentException("Params must be WindowManager.LayoutParams"));
    return p;
  }
  private static Win find(Vm vm, Object view) {
    Win win = vm.framework.windows.of(view);
    if (win == null) throw new Vm.Thrown(new IllegalArgumentException("View=" + (view == null ? null : ((Obj) view).type) + " not attached to window manager"));
    return win;
  }

  private static void add(Vm vm, Obj manager, Widget root, Object layout) {
    Lp.Window p = params(layout);
    Framework fw = vm.framework;
    if (fw.windows.of(root.peer) != null)
      throw new Vm.Thrown(new IllegalStateException("View " + root.peer.type + " has already been added to the window manager."));
    if (p.type >= 2000) throw new Vm.Thrown(Popups.badToken(vm, "permission denied for window type " + p.type)); // no overlay grant here
    // A local WindowManager supplies the parent decor's token at add time.
    // The application manager has no parent, even with an activity on screen.
    boolean sub = p.type >= 1000 && p.type < 2000;
    if (sub && p.token == null && manager.data instanceof LocalManager local) {
      PhoneWindow.Decor decor = local.parent().decor;
      if (decor != null && decor.attached) p.token = decor.getWindowToken();
    }
    Screen owner;
    if (p.token instanceof Obj token) {
      if (token.data instanceof Win parent && !parent.removed) owner = parent.owner;
      else if (token.data instanceof Screen screen && !sub && !fw.windows.of(screen).isEmpty()) owner = screen; // a sub-window needs a window
      else throw new Vm.Thrown(Popups.badToken(vm));
    } else {
      // An application window without a token takes that of the activity whose manager adds it. A sub-window has no parent then.
      if (sub || fw.stack.isEmpty()) throw new Vm.Thrown(Popups.badToken(vm));
      owner = fw.stack.element();
    }
    root.setLayoutParams(p);
    fw.windows.add(root, p, owner);
  }
}

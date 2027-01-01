package dev.apksim.art;

import dev.apksim.art.Vm.Obj;

/** ViewOutlineProvider's three ready-made providers. Each says which edge casts a view's shadow and clips it. */
final class Outlines {
  static final String TYPE = "Landroid/view/ViewOutlineProvider;";

  private Outlines() {}

  static Object call(Vm vm, Obj self, String method, Object[] a) {
    if (method.equals("<init>()V")) return null;
    if (!method.equals("getOutline(Landroid/view/View;" + Paths.OUTLINE + ")V") || self.data == null)
      throw new UnsupportedOperationException(self.type + "." + method);
    Widget w = (Widget) ((Obj) a[0]).data;
    boolean background = self.data.equals("BACKGROUND"), padded = self.data.equals("PADDED_BOUNDS");
    if (background && w.backgroundDrawable != null) {
      Drawing.bounds(vm, w.backgroundDrawable, 0, 0, w.width, w.height);
      vm.call(w.backgroundDrawable, "getOutline", "(" + Paths.OUTLINE + ")V", a[1]);
      return null;
    }
    vm.call(a[1], "setRect", "(IIII)V", padded ? w.padLeft : 0, padded ? w.padTop : 0,
        padded ? w.width - w.padRight : w.width, padded ? w.height - w.padBottom : w.height);
    // Without a background the edge clips but casts no shadow.
    if (background) vm.call(a[1], "setAlpha", "(F)V", 0);
    return null;
  }
}

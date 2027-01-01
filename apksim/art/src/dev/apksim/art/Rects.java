package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import java.util.HashMap;

/** Reading and writing android.graphics.Rect from host code. */
final class Rects {
  static final String TYPE = "Landroid/graphics/Rect;";
  private Rects() {}

  static void set(Obj rect, int l, int t, int r, int b) {
    if (rect.fields == null) rect.fields = new HashMap<>();
    rect.fields.put("left", l);
    rect.fields.put("top", t);
    rect.fields.put("right", r);
    rect.fields.put("bottom", b);
  }

  static int[] get(Obj rect) {
    if (rect == null || rect.fields == null) return new int[4];
    return new int[]{(int) rect.fields.getOrDefault("left", 0), (int) rect.fields.getOrDefault("top", 0),
        (int) rect.fields.getOrDefault("right", 0), (int) rect.fields.getOrDefault("bottom", 0)};
  }

  static Obj make(Vm vm, int l, int t, int r, int b) {
    Obj rect = vm.construct(TYPE);
    set(rect, l, t, r, b);
    return rect;
  }
}

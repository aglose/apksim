package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.TreeMap;

/** Where in its window each kind of inset lies, for WindowInsets.getBoundingRects and the frame it speaks about. */
final class InsetBounds {
  private static final String LIST = "Ljava/util/List;", SIZE = "Landroid/util/Size;";
  private InsetBounds() {}

  private static int[] frame(Vm vm, Obj self) {
    return self.fields != null && self.fields.get("frame") instanceof int[] f ? f : new int[]{vm.framework.width, vm.framework.height};
  }

  private static List<Object> bounds(Vm vm, Obj self, int types, boolean hidden) {
    int[] f = frame(vm, self);
    List<Object> out = new ArrayList<>();
    if (self.fields == null) return out;
    for (int bit = 1; bit <= 512; bit <<= 1) {
      if ((types & bit) == 0) continue;
      if (self.fields.get((hidden ? "allBounds" : "bounds") + bit) instanceof List<?> given) { out.addAll(given); continue; }
      Object inset = self.fields.get(Integer.toString(bit));
      if (inset == null && hidden) inset = self.fields.get("stable" + bit);
      if (!(inset instanceof Obj o)) continue;
      int[] e = Rects.get(o);
      if (e[0] > 0) out.add(Rects.make(vm, 0, 0, e[0], f[1]));
      if (e[1] > 0) out.add(Rects.make(vm, 0, 0, f[0], e[1]));
      if (e[2] > 0) out.add(Rects.make(vm, f[0] - e[2], 0, f[0], f[1]));
      if (e[3] > 0) out.add(Rects.make(vm, 0, f[1] - e[3], f[0], f[1]));
    }
    return out;
  }

  /** The values in a form that can be compared. */
  private static Map<String, Object> values(Obj self) {
    Map<String, Object> out = new TreeMap<>();
    if (self.fields != null) self.fields.forEach((name, value) -> {
      Object plain = value instanceof Obj o && o.type.equals(WindowEdges.EDGES) ? java.util.Arrays.toString(Rects.get(o)) : value instanceof int[] f ? java.util.Arrays.toString(f) : value;
      if (!"[0, 0, 0, 0]".equals(plain)) out.put(name, plain);
    });
    if (self.data instanceof Integer consumed && consumed != 0) out.put("consumed", consumed);
    return out;
  }

  static Object call(Vm vm, String owner, String method, Obj self, Object[] a) {
    String name = method.substring(0, method.indexOf('('));
    if (owner.equals(WindowEdges.WINDOW)) return switch (method) {
      case "getBoundingRects(I)" + LIST -> bounds(vm, self, (int) a[0], false);
      case "getBoundingRectsIgnoringVisibility(I)" + LIST -> {
        if (((int) a[0] & 8) != 0) throw new Vm.Thrown(new IllegalArgumentException("Unable to query the bounding rects for IME ignoring visibility"));
        yield bounds(vm, self, (int) a[0], true);
      }
      case "getFrame()" + SIZE -> vm.construct(SIZE, "(II)V", frame(vm, self)[0], frame(vm, self)[1]);
      case "getDisplayShape()Landroid/view/DisplayShape;" -> DeviceFacts.shape(vm);
      case "equals(Ljava/lang/Object;)Z" -> a[0] instanceof Obj o && o.type.equals(owner) && values(self).equals(values(o)) ? 1 : 0;
      case "hashCode()I" -> values(self).hashCode();
      case "toString()Ljava/lang/String;" -> "WindowInsets" + values(self);
      default -> Platform.MISSING;
    };
    if (!owner.equals(WindowEdges.BUILDER)) return Platform.MISSING;
    switch (name) {
      case "setBoundingRects", "setBoundingRectsIgnoringVisibility" -> {
        List<Object> given = new ArrayList<>();
        for (int i = 0, n = (int) vm.call(a[1], "size", "()I"); i < n; i++) given.add(vm.call(a[1], "get", "(I)Ljava/lang/Object;", i));
        for (int bit = 1; bit <= 512; bit <<= 1)
          if (((int) a[0] & bit) != 0) self.fields.put((name.equals("setBoundingRects") ? "bounds" : "allBounds") + bit, given);
        return self;
      }
      case "setFrame" -> {
        self.fields.put("frame", a.length == 2 ? new int[]{(int) a[0], (int) a[1]}
            : new int[]{(int) vm.call(a[0], "getWidth", "()I"), (int) vm.call(a[0], "getHeight", "()I")});
        return self;
      }
      default -> { return Platform.MISSING; }
    }
  }
}

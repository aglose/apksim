package dev.apksim.art;

import dev.apksim.art.Vm.Obj;

/** Android's measurement specs and gravity. */
final class Measurements {
  static final String SPEC = "Landroid/view/View$MeasureSpec;";
  static final int EXACT = 1 << 30, LIMIT = 2 << 30, MASK = 3 << 30;

  private Measurements() {}

  static int size(int spec) { return spec & ~MASK; }

  static int resolve(int desired, int spec) {
    return switch (spec & MASK) {
      case EXACT -> size(spec);
      case LIMIT -> Math.min(desired, size(spec));
      default -> desired;
    };
  }

  static int child(int spec, int padding, int value) {
    if (value >= 0) return EXACT | value;
    int available = Math.max(0, size(spec) - padding);
    if ((spec & MASK) == 0) return available;
    return available | (value == -1 ? spec & MASK : LIMIT);
  }

  private static int absolute(int gravity, int direction) {
    if ((gravity & 0x800000) == 0) return gravity;
    gravity &= ~0x800000;
    if (direction == 1 && ((gravity & 7) == 3 || (gravity & 7) == 5)) gravity ^= 6;
    return gravity;
  }

  private static int position(int flags, int start, int end, int size) {
    return switch (flags & 6) {
      case 0 -> start + (end - start - size) / 2;
      case 4 -> end - size;
      default -> start;
    };
  }

  static Object gravity(Vm vm, String method, Object[] a) {
    if (method.equals("getAbsoluteGravity(II)I")) return absolute((int) a[0], (int) a[1]);
    if (!method.equals("apply(IIILandroid/graphics/Rect;Landroid/graphics/Rect;I)V")
        && !method.equals("apply(IIILandroid/graphics/Rect;Landroid/graphics/Rect;)V"))
      throw new UnsupportedOperationException("Gravity." + method);
    int flags = absolute((int) a[0], a.length == 6 ? (int) a[5] : 0);
    Obj rect = (Obj) a[3];
    int l = Geometry.get(rect, "left"), t = Geometry.get(rect, "top");
    int r = Geometry.get(rect, "right"), b = Geometry.get(rect, "bottom");
    int w = (flags & 6) == 6 ? r - l : (int) a[1], h = (flags & 96) == 96 ? b - t : (int) a[2];
    int x = position(flags, l, r, w), y = position(flags >> 4, t, b, h);
    return vm.call(a[4], "set", "(IIII)V", (flags & 8) == 0 ? x : Math.max(l, x),
        (flags & 128) == 0 ? y : Math.max(t, y), (flags & 8) == 0 ? x + w : Math.min(r, x + w),
        (flags & 128) == 0 ? y + h : Math.min(b, y + h));
  }

  static Object spec(String method, Object[] args) {
    int value = (int) args[0];
    return switch (method) {
      case "makeMeasureSpec(II)I" -> size(value) | ((int) args[1] & MASK);
      case "getSize(I)I" -> size(value);
      case "getMode(I)I" -> value & MASK;
      case "toString(I)Ljava/lang/String;" -> "MeasureSpec: " + switch (value >>> 30) { case 0 -> "UNSPECIFIED"; case 1 -> "EXACTLY"; case 2 -> "AT_MOST"; default -> value & MASK; } + " " + size(value);
      default -> throw new UnsupportedOperationException(SPEC + "." + method);
    };
  }
}

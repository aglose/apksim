package dev.apksim.art;

/** Placement by android.view.Gravity flags. */
final class Gravity {
  private Gravity() {}

  static int absolute(int gravity, boolean rtl) {
    if ((gravity & 0x800000) == 0) return gravity;
    int side = gravity & 7;
    if (side == 3 && rtl) side = 5;
    else if (side == 5 && rtl) side = 3;
    return gravity & ~0x800007 | side;
  }

  /** The offset of size within room for one axis. Axis flags: 1 specified, 2 pull before, 4 pull after. */
  static int offset(int axis, int size, int room) {
    return switch (axis & 6) {
      case 2 -> 0;
      case 4 -> room - size;
      default -> (axis & 1) != 0 ? (room - size) / 2 : 0;
    };
  }

  static int[] apply(int gravity, int w, int h, int l, int t, int r, int b, boolean rtl) {
    gravity = absolute(gravity, rtl);
    int x = gravity & 7, y = gravity >> 4 & 7;
    if ((x & 6) == 6) w = r - l;
    if ((y & 6) == 6) h = b - t;
    int left = l + offset(x, w, r - l), top = t + offset(y, h, b - t);
    return new int[]{left, top, left + w, top + h};
  }
}

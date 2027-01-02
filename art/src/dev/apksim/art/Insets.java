package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import java.util.HashMap;

/** The WindowInsets a window receives, in the form {@link WindowEdges} reads. */
final class Insets {
  static final int STATUS = 48, NAVIGATION = 48;
  private Insets() {}

  private static void put(Obj insets, int types, int l, int t, int r, int b) {
    Obj edges = WindowEdges.edges(l, t, r, b);
    for (int bit = 1; bit <= 512; bit <<= 1) if ((types & bit) != 0) insets.fields.put(Integer.toString(bit), edges);
  }

  /** Insets of a window whose edges overlap the bars by the given amounts. {@code frame} is its size. */
  static Obj window(int top, int bottom, int ime, int hidden, int width, int[] frame) {
    return window(top, bottom, ime, hidden, width, frame, null, null);
  }

  static Obj window(int top, int bottom, int ime, int hidden, int width, int[] frame, Obj cutout, Obj[] corners) {
    Obj out = new Obj(WindowEdges.WINDOW);
    out.fields = new HashMap<>();
    if ((hidden & 1) == 0) put(out, 1, 0, top, 0, 0);
    if ((hidden & 2) == 0) put(out, 2, 0, 0, 0, bottom);
    if (ime > 0) put(out, 8, 0, 0, 0, ime);
    if (cutout != null && cutout.fields != null && cutout.fields.get("safe") instanceof int[] safe) {
      put(out, 128, safe[0], safe[1], safe[2], safe[3]);
      out.fields.put("cutout", cutout);
    }
    if (corners != null) {
      for (int i = 0; i < corners.length; i++) if (corners[i] != null) out.fields.put("corner" + i, corners[i]);
    }
    // Gesture navigation: 24dp at the sides goes back, the bars' own edges open the shade and Home.
    if (top > 0 || bottom > 0) {
      put(out, 16, width == 0 ? 0 : 48, top, width == 0 ? 0 : 48, Math.max(bottom, 64 * Integer.signum(bottom)));
      put(out, 32, 0, top, 0, Math.max(bottom, 64 * Integer.signum(bottom)));
      put(out, 64, 0, top, 0, 0);
    }
    out.fields.put("sent", true);
    out.fields.put("frame", frame);
    out.fields.put("stable1", WindowEdges.edges(0, top, 0, 0));
    out.fields.put("stable2", WindowEdges.edges(0, 0, 0, bottom));
    out.fields.put("visible", (0x2f7 & ~hidden) | (ime > 0 ? 8 : 0) | (cutout != null ? 128 : 0));
    return out;
  }

  /** The {@code insets} command: the bars and the keyboard each window was told of, as the default engine prints them. */
  static String dump(Framework fw) {
    StringBuilder b = new StringBuilder();
    for (Win w : fw.windows.all) {
      Obj i = w.insets();
      b.append(ViewTree.name(w.root)).append(' ').append(sides(type(i, 1 | 2 | 4))).append(" ime=").append(sides(type(i, 8))).append(cutoutAndCorners(i)).append("; ");
    }
    return b.length() == 0 ? "(no windows)" : b.substring(0, b.length() - 2);
  }
  private static String cutoutAndCorners(Obj insets) {
    StringBuilder b = new StringBuilder(), corners = new StringBuilder();
    if (insets.fields == null) return "";
    if (insets.fields.get("cutout") instanceof Obj c && c.fields.get("rects") instanceof int[][] rects) {
      b.append(" cutout=");
      for (int[] r : rects)
        if (r != null) b.append('[').append(r[0]).append(',').append(r[1]).append("][").append(r[2]).append(',').append(r[3]).append(']');
      b.append(" safe=").append(sides(type(insets, 128)));
    }
    for (int p = 0; p < 4; p++)
      corners.append(p > 0 ? "," : "").append(insets.fields.get("corner" + p) instanceof Obj c ? c.fields.get("radius") : 0);
    return corners.toString().equals("0,0,0,0") ? b.toString() : b + " corners=" + corners;
  }
  private static String sides(int[] v) { return "Insets{left=" + v[0] + ", top=" + v[1] + ", right=" + v[2] + ", bottom=" + v[3] + "}"; }
  static int[] type(Obj insets, int mask) {
    int[] out = new int[4];
    if (insets.fields != null) for (int bit = 1; bit <= 512; bit <<= 1)
      if ((mask & bit) != 0 && insets.fields.get(Integer.toString(bit)) instanceof Obj e) {
        int[] v = Rects.get(e);
        for (int i = 0; i < 4; i++) out[i] = Math.max(out[i], v[i]);
      }
    return out;
  }

  /**
   * Legacy system window insets: the bars and the keyboard, and in those the window manager sent the cutout too, as
   * InsetsState has them. Those set with a WindowInsets.Builder leave it out.
   */
  static int[] system(Obj insets) { return type(insets, 1 | 2 | 4 | 8 | (sent(insets) ? 128 : 0)); }
  static boolean sent(Obj insets) { return insets.fields != null && insets.fields.containsKey("sent"); }
  static Obj consumed(Vm vm, Obj insets) { return (Obj) vm.call(insets, "consumeSystemWindowInsets", "()" + WindowEdges.WINDOW); }
  static boolean isConsumed(Obj insets) { return Integer.valueOf(7).equals(insets.data); }
}

package dev.apksim.art;

import java.awt.Rectangle;

/** The content of a view that scrolls fades out at each edge there is more behind. */
final class FadingEdges {
  private FadingEdges() {}

  /** Run the drawing of a view's content, faded at the edges it asks for. The background and the bars stay whole. */
  static void around(Widget w, GuestCanvas c, Runnable content) {
    if (c.dry || !w.fadeV && !w.fadeH) { content.run(); return; }
    int left = w.scrollX + w.padLeft, top = w.scrollY + w.padTop, right = w.scrollX + w.width - w.padRight, bottom = w.scrollY + w.height - w.padBottom;
    int down = w.fadeV ? Math.min(w.fadingLength, (bottom - top) / 2) : 0, across = w.fadeH ? Math.min(w.fadingLength, (right - left) / 2) : 0;
    float[] each = {down * ask(w, w.fadeV, "Top"), down * ask(w, w.fadeV, "Bottom"), across * ask(w, w.fadeH, "Left"), across * ask(w, w.fadeH, "Right")};
    if (each[0] <= 1 && each[1] <= 1 && each[2] <= 1 && each[3] <= 1) { content.run(); return; }
    int count = c.save();
    try {
      c.saveLayer(new Rectangle(w.scrollX, w.scrollY, w.width, w.height), null, null);
      content.run();
      if (each[0] > 1) fade(c, new Rectangle(left, top, right - left, down), false, top, each[0]);
      if (each[1] > 1) fade(c, new Rectangle(left, bottom - down, right - left, down), false, bottom, -each[1]);
      if (each[2] > 1) fade(c, new Rectangle(left, top, across, bottom - top), true, left, each[2]);
      if (each[3] > 1) fade(c, new Rectangle(right - across, top, across, bottom - top), true, right, -each[3]);
    } finally { while (c.saveCount() > count) c.restore(); }
  }
  private static float ask(Widget w, boolean on, String side) {
    return on ? Math.max(0, Math.min(1, Gfx.f(w.vm.call(w.peer, "get" + side + "FadingEdgeStrength", "()F")))) : 0;
  }
  /** Take away all of what is at the edge, and nothing any more a length from it. */
  private static void fade(GuestCanvas c, Rectangle area, boolean across, float edge, float length) {
    GuestCanvas.Ink ink = new GuestCanvas.Ink(0xff000000);
    ink.xfer = new Vm.Obj("Landroid/graphics/PorterDuffXfermode;");
    ink.xfer.data = Blend.DST_OUT;
    ink.shader = new Vm.Obj("Landroid/graphics/Shader;");
    ink.shader.data = new Shading() {
      @Override int at(double x, double y) {
        double far = ((across ? x : y) - edge) / length;
        return (int) Math.round(255 * Math.max(0, Math.min(1, 1 - far))) << 24;
      }
    };
    c.draw(area, ink);
  }
}

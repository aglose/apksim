package dev.apksim.art;

import java.awt.Rectangle;
import java.awt.Shape;
import java.awt.geom.Ellipse2D;
import java.awt.geom.Rectangle2D;
import java.awt.geom.RoundRectangle2D;

/**
 * The shadows under raised rounded boxes, which nearly all are. Their darkness depends only on the distance to the
 * edge, so it is computed for each pixel instead of blurring a mask.
 */
final class Shadows {
  private Shadows() {}

  // How dark the shadow is from its outer edge inwards, in 256 steps.
  private static final int[] FADE = new int[257];
  static {
    for (int i = 0; i <= 256; i++) {
      double rest = 1 - i / 256.;
      FADE[i] = (int) Math.round(255 * Math.max(0, Math.min(1, (Math.exp(-4 * rest * rest) - .018) / .982)));
    }
  }

  /** Left, top, right, bottom and corner radius in device pixels, or null for any other shape. */
  static double[] box(Shape s, Mat t) {
    if (t.perspective() || t.getShearX() != 0 || t.getShearY() != 0 || t.getScaleX() <= 0 || Math.abs(t.getScaleX() - t.getScaleY()) > .02 * t.getScaleX()) return null;
    double radius;
    if (s instanceof Rectangle2D) radius = 0;
    else if (s instanceof RoundRectangle2D r) {
      if (Math.abs(r.getArcWidth() - r.getArcHeight()) > .5) return null;
      radius = Math.min(r.getArcWidth(), Math.min(r.getWidth(), r.getHeight())) / 2;
    } else if (s instanceof Ellipse2D e && Math.abs(e.getWidth() - e.getHeight()) < .5) radius = e.getWidth() / 2;
    else return null;
    Rectangle2D b = s.getBounds2D();
    double k = t.getScaleX(), x = t.getTranslateX(), y = t.getTranslateY();
    return new double[]{b.getMinX() * k + x, b.getMinY() * k + y, b.getMaxX() * k + x, b.getMaxY() * k + y, radius * k};
  }

  /** The box scaled about the origin, moved sideways and widened on every side. */
  static double[] grown(double[] box, double scale, double dx, double by) {
    return new double[]{box[0] * scale + dx - by, box[1] * scale - by, box[2] * scale + dx + by, box[3] * scale + by, box[4] * scale + by};
  }

  /** Darkness 0..255 over an area: nothing at the box's edge, and most of FADE at a depth of fade pixels. From Scratch. */
  static int[] mask(double[] box, double fade, double most, Rectangle area) {
    int w = area.width, h = area.height;
    int[] out = Scratch.take(w * h);
    double r = Math.min(box[4], Math.min(box[2] - box[0], box[3] - box[1]) / 2), cx = (box[0] + box[2]) / 2, cy = (box[1] + box[3]) / 2;
    double halfW = (box[2] - box[0]) / 2 - r, halfH = (box[3] - box[1]) / 2 - r, steps = 256 / Math.max(fade, .01);
    int top = (int) (256 * most), full = FADE[top];
    for (int y = 0, i = 0; y < h; y++) {
      double qy = Math.abs(area.y + y + .5 - cy) - halfH;
      for (int x = 0; x < w; x++, i++) {
        double qx = Math.abs(area.x + x + .5 - cx) - halfW;
        double depth = r - (qx > 0 && qy > 0 ? Math.sqrt(qx * qx + qy * qy) : Math.max(qx, qy));
        if (depth <= 0) continue;
        int at = (int) (depth * steps);
        out[i] = at >= top ? full : FADE[at];
      }
    }
    return out;
  }
}

package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import java.awt.Shape;
import java.awt.geom.AffineTransform;
import java.awt.geom.Path2D;
import java.awt.geom.PathIterator;
import java.awt.geom.Rectangle2D;
import java.util.Arrays;

/** android.graphics.Matrix: an affine transform for Java2D plus the perspective row Java2D lacks. */
final class Mat extends AffineTransform {
  private static final long serialVersionUID = 1;
  static final String TYPE = "Landroid/graphics/Matrix;";
  double p0, p1, p2 = 1;

  Mat() {}
  Mat(AffineTransform t) { setTransform(t); }

  @Override public void setTransform(AffineTransform t) {
    super.setTransform(t);
    if (t instanceof Mat m) { p0 = m.p0; p1 = m.p1; p2 = m.p2; }
    else { p0 = p1 = 0; p2 = 1; }
  }

  @Override public void setToIdentity() {
    super.setToIdentity();
    p0 = p1 = 0;
    p2 = 1;
  }

  boolean perspective() { return p0 != 0 || p1 != 0 || p2 != 1; }
  @Override public boolean isIdentity() { return !perspective() && super.isIdentity(); }

  double[] all() {
    return new double[]{getScaleX(), getShearX(), getTranslateX(), getShearY(), getScaleY(), getTranslateY(), p0, p1, p2};
  }

  Mat all(double... v) {
    if (v[6] == 0 && v[7] == 0 && v[8] != 1 && v[8] != 0) {
      for (int i = 0; i < 6; i++) v[i] /= v[8];
      v[8] = 1;
    }
    super.setTransform(v[0], v[3], v[1], v[4], v[2], v[5]);
    p0 = v[6];
    p1 = v[7];
    p2 = v[8];
    return this;
  }

  static double[] times(double[] a, double[] b) {
    double[] r = new double[9];
    for (int i = 0; i < 3; i++) for (int j = 0; j < 3; j++)
      r[i * 3 + j] = a[i * 3] * b[j] + a[i * 3 + 1] * b[3 + j] + a[i * 3 + 2] * b[6 + j];
    return r;
  }

  /** this = this * other: other applies to points first, as in Matrix.preConcat. */
  Mat pre(AffineTransform other) {
    if (perspective() || other instanceof Mat m && m.perspective()) return all(times(all(), new Mat(other).all()));
    super.concatenate(other);
    return this;
  }

  Mat post(AffineTransform other) {
    if (perspective() || other instanceof Mat m && m.perspective()) return all(times(new Mat(other).all(), all()));
    super.preConcatenate(other);
    return this;
  }

  // Java2D's own versions would leave the perspective row behind.
  @Override public void translate(double x, double y) {
    if (perspective()) pre(getTranslateInstance(x, y)); else super.translate(x, y);
  }
  @Override public void scale(double x, double y) {
    if (perspective()) pre(getScaleInstance(x, y)); else super.scale(x, y);
  }
  @Override public void concatenate(AffineTransform other) { pre(other); }
  @Override public void preConcatenate(AffineTransform other) { post(other); }

  Mat inverse() {
    if (!perspective()) {
      try { return new Mat(createInverse()); }
      catch (java.awt.geom.NoninvertibleTransformException e) { return null; }
    }
    double[] m = all(), r = new double[9];
    r[0] = m[4] * m[8] - m[5] * m[7];
    r[3] = m[5] * m[6] - m[3] * m[8];
    r[6] = m[3] * m[7] - m[4] * m[6];
    double det = m[0] * r[0] + m[1] * r[3] + m[2] * r[6];
    if (Math.abs(det) < 1e-18) return null;
    r[1] = m[2] * m[7] - m[1] * m[8];
    r[4] = m[0] * m[8] - m[2] * m[6];
    r[7] = m[1] * m[6] - m[0] * m[7];
    r[2] = m[1] * m[5] - m[2] * m[4];
    r[5] = m[2] * m[3] - m[0] * m[5];
    r[8] = m[0] * m[4] - m[1] * m[3];
    for (int i = 0; i < 9; i++) r[i] /= det;
    return new Mat().all(r);
  }

  double mapX(double x, double y) {
    double v = getScaleX() * x + getShearX() * y + getTranslateX();
    return perspective() ? v / w(x, y) : v;
  }

  double mapY(double x, double y) {
    double v = getShearY() * x + getScaleY() * y + getTranslateY();
    return perspective() ? v / w(x, y) : v;
  }

  private double w(double x, double y) {
    double w = p0 * x + p1 * y + p2;
    return Math.abs(w) < 1e-6 ? 1e-6 : w;
  }

  /** The shape in device space. Curves are flattened first when a perspective row bends them. */
  Shape map(Shape shape) {
    if (!perspective() && getShearX() == 0 && getShearY() == 0 && shape instanceof java.awt.geom.Rectangle2D r) {
      double x = getScaleX() * r.getX() + getTranslateX(), y = getScaleY() * r.getY() + getTranslateY();
      double w = getScaleX() * r.getWidth(), h = getScaleY() * r.getHeight();
      return new java.awt.geom.Rectangle2D.Double(w < 0 ? x + w : x, h < 0 ? y + h : y, Math.abs(w), Math.abs(h));
    }
    if (!perspective()) return isIdentity() ? shape : createTransformedShape(shape);
    Path2D out = new Path2D.Double();
    PathIterator it = shape.getPathIterator(null, .1);
    out.setWindingRule(it.getWindingRule());
    double[] p = new double[6];
    for (; !it.isDone(); it.next()) {
      int kind = it.currentSegment(p);
      if (kind == PathIterator.SEG_CLOSE) out.closePath();
      else if (kind == PathIterator.SEG_MOVETO) out.moveTo(mapX(p[0], p[1]), mapY(p[0], p[1]));
      else out.lineTo(mapX(p[0], p[1]), mapY(p[0], p[1]));
    }
    return out;
  }

  Rectangle2D bounds(Rectangle2D r) {
    if (r.isEmpty() && !perspective()) {
      double x = mapX(r.getMinX(), r.getMinY()), y = mapY(r.getMinX(), r.getMinY());
      double x2 = mapX(r.getMaxX(), r.getMaxY()), y2 = mapY(r.getMaxX(), r.getMaxY());
      return new Rectangle2D.Double(Math.min(x, x2), Math.min(y, y2), Math.abs(x2 - x), Math.abs(y2 - y));
    }
    return map(r).getBounds2D();
  }

  boolean rectStaysRect() {
    return !perspective() && (getShearX() == 0 && getShearY() == 0 || getScaleX() == 0 && getScaleY() == 0);
  }

  private static Mat around(AffineTransform t, double px, double py) {
    Mat m = new Mat(AffineTransform.getTranslateInstance(px, py));
    m.concatenate(t);
    m.translate(-px, -py);
    return m;
  }

  // Exact values at right angles, which apps compare with isIdentity or rectStaysRect.
  static AffineTransform rotation(double degrees) {
    double sin = Math.sin(Math.toRadians(degrees)), cos = Math.cos(Math.toRadians(degrees));
    if (Math.abs(sin) < 1e-7) sin = 0;
    if (Math.abs(cos) < 1e-7) cos = 0;
    return new AffineTransform(cos, sin, -sin, cos, 0, 0);
  }

  // The operation of set*, pre* and post*, e.g. "Scale" with two or four arguments.
  private static Mat operation(String name, Object[] a) {
    float[] v = new float[a.length];
    for (int i = 0; i < v.length; i++) v[i] = Gfx.f(a[i]);
    AffineTransform t = switch (name) {
      case "Translate" -> AffineTransform.getTranslateInstance(v[0], v[1]);
      case "Scale" -> AffineTransform.getScaleInstance(v[0], v[1]);
      case "Skew" -> AffineTransform.getShearInstance(v[0], v[1]);
      case "Rotate" -> rotation(v[0]);
      case "SinCos" -> new AffineTransform(v[1], v[0], -v[0], v[1], 0, 0);
      default -> null;
    };
    if (t == null) return null;
    int pivot = name.equals("Rotate") ? 1 : 2;
    return v.length > pivot ? around(t, v[pivot], v[pivot + 1]) : new Mat(t);
  }

  static Mat fit(Rectangle2D src, Rectangle2D dst, String fit) {
    if (src.isEmpty()) return null;
    Mat t = new Mat();
    double sx = dst.getWidth() / src.getWidth(), sy = dst.getHeight() / src.getHeight();
    if (!"FILL".equals(fit)) sx = sy = Math.min(sx, sy);
    double factor = "CENTER".equals(fit) ? .5 : "END".equals(fit) ? 1 : 0;
    t.translate(dst.getX() + factor * (dst.getWidth() - sx * src.getWidth()),
        dst.getY() + factor * (dst.getHeight() - sy * src.getHeight()));
    t.scale(sx, sy);
    t.translate(-src.getX(), -src.getY());
    return t;
  }

  /** Projective map from the unit square's basis to the given points, for up to four correspondences. */
  private static Mat basis(float[] p, int at, int count) {
    double x0 = p[at], y0 = p[at + 1];
    if (count == 1) return new Mat(AffineTransform.getTranslateInstance(x0, y0));
    double x1 = p[at + 2], y1 = p[at + 3];
    if (count == 2) return new Mat(new AffineTransform(x1 - x0, y1 - y0, -(y1 - y0), x1 - x0, x0, y0));
    double x2 = p[at + 4], y2 = p[at + 5];
    if (count == 3) return new Mat(new AffineTransform(x1 - x0, y1 - y0, x2 - x0, y2 - y0, x0, y0));
    // Unit square corners (0,0) (1,0) (1,1) (0,1) to the quad.
    double x3 = p[at + 6], y3 = p[at + 7];
    double sx = x0 - x1 + x2 - x3, sy = y0 - y1 + y2 - y3;
    double dx1 = x1 - x2, dx2 = x3 - x2, dy1 = y1 - y2, dy2 = y3 - y2;
    double det = dx1 * dy2 - dx2 * dy1;
    if (det == 0) return null;
    double g = (sx * dy2 - dx2 * sy) / det, h = (dx1 * sy - sx * dy1) / det;
    return new Mat().all(x1 - x0 + g * x1, x3 - x0 + h * x3, x0, y1 - y0 + g * y1, y3 - y0 + h * y3, y0, g, h, 1);
  }

  static Object invoke(Vm vm, Obj self, String method, Object[] a) {
    if (method.equals("<init>()V")) { self.data = new Mat(); return null; }
    if (method.equals("<init>(Landroid/graphics/Matrix;)V")) {
      self.data = a[0] == null ? new Mat() : new Mat((AffineTransform) Gfx.data(a[0]));
      return null;
    }
    if (self.data == null) self.data = new Mat();
    Mat t = self.data instanceof Mat m ? m : new Mat((AffineTransform) self.data);
    self.data = t;
    int paren = method.indexOf('(');
    String name = method.substring(0, paren);
    boolean floats = method.startsWith("(F", paren);
    if (floats && name.startsWith("set")) {
      Mat op = operation(name.substring(3), a);
      if (op != null) { t.setTransform(op); return null; }
    }
    if (floats && (name.startsWith("pre") || name.startsWith("post"))) {
      boolean pre = name.startsWith("pre");
      Mat op = operation(name.substring(pre ? 3 : 4), a);
      if (op != null) {
        if (pre) t.pre(op);
        else t.post(op);
        return 1;
      }
    }
    switch (method) {
      case "reset()V" -> t.setToIdentity();
      case "set(Landroid/graphics/Matrix;)V" -> {
        if (a[0] == null) t.setToIdentity();
        else t.setTransform((AffineTransform) Gfx.data(a[0]));
      }
      case "isIdentity()Z" -> { return t.isIdentity() ? 1 : 0; }
      case "isAffine()Z" -> { return t.perspective() ? 0 : 1; }
      case "rectStaysRect()Z" -> { return t.rectStaysRect() ? 1 : 0; }
      case "preConcat(Landroid/graphics/Matrix;)Z" -> { t.pre((AffineTransform) Gfx.data(a[0])); return 1; }
      case "postConcat(Landroid/graphics/Matrix;)Z" -> { t.post((AffineTransform) Gfx.data(a[0])); return 1; }
      case "setConcat(Landroid/graphics/Matrix;Landroid/graphics/Matrix;)Z" -> {
        t.setTransform(new Mat((AffineTransform) Gfx.data(a[0])).pre((AffineTransform) Gfx.data(a[1])));
        return 1;
      }
      case "setRectToRect(Landroid/graphics/RectF;Landroid/graphics/RectF;Landroid/graphics/Matrix$ScaleToFit;)Z" -> {
        Mat m = fit(Geometry.bounds((Obj) a[0]), Geometry.bounds((Obj) a[1]), (String) Gfx.data(a[2]));
        if (m == null) t.setToIdentity();
        else t.setTransform(m);
        return m == null ? 0 : 1;
      }
      case "setPolyToPoly([FI[FII)Z" -> {
        int count = (int) a[4];
        if (count < 0 || count > 4) throw new Vm.Thrown(new IllegalArgumentException());
        if (count == 0) { t.setToIdentity(); return 1; }
        Mat src = basis((float[]) a[0], (int) a[1], count), dst = basis((float[]) a[2], (int) a[3], count);
        Mat inverse = src == null ? null : src.inverse();
        if (inverse == null || dst == null) return 0;
        t.setTransform(dst.pre(inverse));
        return 1;
      }
      case "invert(Landroid/graphics/Matrix;)Z" -> {
        Mat inverse = t.inverse();
        if (inverse == null) return 0;
        if (a[0] != null) ((Obj) a[0]).data = inverse;
        return 1;
      }
      case "getValues([F)V" -> {
        float[] values = (float[]) a[0];
        if (values.length < 9) throw new Vm.Thrown(new ArrayIndexOutOfBoundsException());
        double[] all = t.all();
        for (int i = 0; i < 9; i++) values[i] = (float) all[i] + 0f; // no negative zero
      }
      case "setValues([F)V" -> {
        float[] values = (float[]) a[0];
        if (values.length < 9) throw new Vm.Thrown(new ArrayIndexOutOfBoundsException());
        double[] all = new double[9];
        for (int i = 0; i < 9; i++) all[i] = values[i];
        t.all(all);
      }
      case "mapRect(Landroid/graphics/RectF;)Z" -> {
        Geometry.set((Obj) a[0], t.bounds(Geometry.bounds((Obj) a[0])));
        return t.rectStaysRect() ? 1 : 0;
      }
      case "mapRect(Landroid/graphics/RectF;Landroid/graphics/RectF;)Z" -> {
        Geometry.set((Obj) a[0], t.bounds(Geometry.bounds((Obj) a[1])));
        return t.rectStaysRect() ? 1 : 0;
      }
      case "mapPoints([F)V" -> t.points((float[]) a[0], 0, (float[]) a[0], 0, ((float[]) a[0]).length / 2, false);
      case "mapPoints([F[F)V" -> t.points((float[]) a[1], 0, (float[]) a[0], 0, ((float[]) a[1]).length / 2, false);
      case "mapPoints([FI[FII)V" -> t.points((float[]) a[2], (int) a[3], (float[]) a[0], (int) a[1], (int) a[4], false);
      case "mapVectors([F)V" -> t.points((float[]) a[0], 0, (float[]) a[0], 0, ((float[]) a[0]).length / 2, true);
      case "mapVectors([F[F)V" -> t.points((float[]) a[1], 0, (float[]) a[0], 0, ((float[]) a[1]).length / 2, true);
      case "mapVectors([FI[FII)V" -> t.points((float[]) a[2], (int) a[3], (float[]) a[0], (int) a[1], (int) a[4], true);
      case "mapRadius(F)F" -> {
        float r = Gfx.f(a[0]);
        double x = Math.hypot(t.getScaleX() * r, t.getShearY() * r), y = Math.hypot(t.getShearX() * r, t.getScaleY() * r);
        return Gfx.bits(Math.sqrt(x * y));
      }
      case "equals(Ljava/lang/Object;)Z" -> {
        return a[0] instanceof Obj o && o.data instanceof Mat m && Arrays.equals(t.all(), m.all()) ? 1 : 0;
      }
      case "hashCode()I" -> { return Arrays.hashCode(t.all()); }
      case "toString()Ljava/lang/String;", "toShortString()Ljava/lang/String;" -> {
        double[] m = t.all();
        StringBuilder b = new StringBuilder(method.startsWith("toShort") ? "" : "Matrix{");
        for (int i = 0; i < 9; i++) b.append(i % 3 == 0 ? "[" : ", ").append((float) m[i]).append(i % 3 == 2 ? "]" : "");
        return b.append(method.startsWith("toShort") ? "" : "}").toString();
      }
      default -> throw new UnsupportedOperationException(TYPE + "." + method);
    }
    return null;
  }

  private void points(float[] src, int from, float[] dst, int to, int count, boolean vector) {
    for (int i = 0; i < count; i++) {
      double x = src[from + 2 * i], y = src[from + 2 * i + 1];
      dst[to + 2 * i] = (float) (mapX(x, y) - (vector ? mapX(0, 0) : 0));
      dst[to + 2 * i + 1] = (float) (mapY(x, y) - (vector ? mapY(0, 0) : 0));
    }
  }

  /** android.graphics.Camera: 3D rotations about the origin seen from z = -8 inches at 72 units per inch. */
  static final class Camera {
    private double[] m = {1,0,0,0, 0,1,0,0, 0,0,1,0};
    private final java.util.ArrayDeque<double[]> saved = new java.util.ArrayDeque<>();
    private float x, y, z = -8;

    private void rotate(int axis, double degrees) {
      double s = Math.sin(Math.toRadians(degrees)), c = Math.cos(Math.toRadians(degrees));
      double[] r = switch (axis) {
        case 0 -> new double[]{1,0,0,0, 0,c,-s,0, 0,s,c,0};
        case 1 -> new double[]{c,0,s,0, 0,1,0,0, -s,0,c,0};
        default -> new double[]{c,-s,0,0, s,c,0,0, 0,0,1,0};
      };
      concat(r);
    }

    private void concat(double[] b) {
      double[] r = new double[12];
      for (int i = 0; i < 3; i++) for (int j = 0; j < 4; j++)
        r[i * 4 + j] = m[i * 4] * b[j] + m[i * 4 + 1] * b[4 + j] + m[i * 4 + 2] * b[8 + j] + (j == 3 ? m[i * 4 + 3] : 0);
      m = r;
    }

    private Mat matrix() {
      // Y points up in camera space. Project onto z = 0 from the eye.
      double ex = x * 72, ey = y * 72, ez = z * 72;
      double[] row = {m[0], -m[1], m[3], -m[4], m[5], -m[7], m[8], -m[9], m[11]};
      double[] out = new double[9];
      for (int i = 0; i < 3; i++) {
        out[i] = row[i] - ex / ez * row[6 + i];
        out[3 + i] = row[3 + i] + ey / ez * row[6 + i];
        out[6 + i] = -row[6 + i] / ez + (i == 2 ? 1 : 0);
      }
      return new Mat().all(out);
    }

    static Object invoke(Vm vm, Obj self, String method, Object[] a) {
      if (method.equals("<init>()V")) { self.data = new Camera(); return null; }
      Camera c = (Camera) self.data;
      switch (method) {
        case "save()V" -> c.saved.push(c.m.clone());
        case "restore()V" -> { if (!c.saved.isEmpty()) c.m = c.saved.pop(); }
        case "translate(FFF)V" -> c.concat(new double[]{1,0,0,Gfx.f(a[0]), 0,1,0,Gfx.f(a[1]), 0,0,1,Gfx.f(a[2])});
        case "rotateX(F)V" -> c.rotate(0, Gfx.f(a[0]));
        case "rotateY(F)V" -> c.rotate(1, Gfx.f(a[0]));
        case "rotateZ(F)V" -> c.rotate(2, Gfx.f(a[0]));
        case "rotate(FFF)V" -> {
          c.rotate(0, Gfx.f(a[0]));
          c.rotate(1, Gfx.f(a[1]));
          c.rotate(2, Gfx.f(a[2]));
        }
        case "setLocation(FFF)V" -> { c.x = Gfx.f(a[0]); c.y = Gfx.f(a[1]); c.z = Gfx.f(a[2]); }
        case "getLocationX()F" -> { return Gfx.bits(c.x); }
        case "getLocationY()F" -> { return Gfx.bits(c.y); }
        case "getLocationZ()F" -> { return Gfx.bits(c.z); }
        case "getMatrix(Landroid/graphics/Matrix;)V" -> ((Obj) a[0]).data = c.matrix();
        case "applyToCanvas(Landroid/graphics/Canvas;)V" -> ((GuestCanvas) Gfx.data(a[0])).concat(c.matrix());
        case "dotWithNormal(FFF)F" -> {
          return Gfx.bits(c.m[2] * Gfx.f(a[0]) + c.m[6] * Gfx.f(a[1]) + c.m[10] * Gfx.f(a[2]));
        }
        default -> throw new UnsupportedOperationException("Landroid/graphics/Camera;." + method);
      }
      return null;
    }
  }
}

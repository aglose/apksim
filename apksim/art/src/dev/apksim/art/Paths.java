package dev.apksim.art;

import static dev.apksim.art.Gfx.bits;
import static dev.apksim.art.Gfx.data;
import static dev.apksim.art.Gfx.f;
import dev.apksim.art.Vm.Obj;
import java.awt.Rectangle;
import java.awt.Shape;
import java.awt.geom.AffineTransform;
import java.awt.geom.Arc2D;
import java.awt.geom.Area;
import java.awt.geom.Path2D;
import java.awt.geom.PathIterator;
import java.awt.geom.Point2D;
import java.awt.geom.Rectangle2D;
import java.util.ArrayList;
import java.util.List;

/** Path, PathMeasure, PathIterator, the path effects, Region and Outline. */
final class Paths {
  static final String PATH = "Landroid/graphics/Path;";
  static final String OUTLINE = "Landroid/graphics/Outline;";
  // Control point distance for a quarter circle, relative to the radius.
  private static final double K = .5522847498307936;

  /** Path geometry. Java2D has no inverse fills, so the canvas handles that flag. */
  static final class Trace extends Path2D.Float {
    private static final long serialVersionUID = 1;
    boolean inverse;
    Trace() {}
    Trace(Shape s) {
      append(s, false);
      if (s instanceof Path2D p) setWindingRule(p.getWindingRule());
      if (s instanceof Area) setWindingRule(WIND_EVEN_ODD);
      if (s instanceof Trace t) inverse = t.inverse;
    }
    Trace copy() { return new Trace(this); }
  }

  static Path2D rounded(Rectangle2D r, double rx, double ry) {
    return rounded(r, new double[]{rx, ry, rx, ry, rx, ry, rx, ry}, true);
  }
  static Path2D rounded(Rectangle2D r, float[] radii, boolean clockwise) {
    if (radii == null || radii.length < 8) throw new Vm.Thrown(new ArrayIndexOutOfBoundsException("radii[] needs 8 values"));
    double[] d = new double[8];
    for (int i = 0; i < 8; i++) d[i] = radii[i];
    return rounded(r, d, clockwise);
  }

  /** Radii are x, y pairs from the top left corner, clockwise. Corners that overlap shrink together. */
  private static Path2D rounded(Rectangle2D r, double[] c, boolean clockwise) {
    double l = r.getMinX(), t = r.getMinY(), w = r.getWidth(), h = r.getHeight(), scale = 1;
    for (int i = 0; i < 8; i += 2) if (!(c[i] > 0 && c[i + 1] > 0)) c[i] = c[i + 1] = 0;
    if (c[0] + c[2] > w) scale = Math.min(scale, w / (c[0] + c[2]));
    if (c[4] + c[6] > w) scale = Math.min(scale, w / (c[4] + c[6]));
    if (c[1] + c[7] > h) scale = Math.min(scale, h / (c[1] + c[7]));
    if (c[3] + c[5] > h) scale = Math.min(scale, h / (c[3] + c[5]));
    if (scale < 1) for (int i = 0; i < 8; i++) c[i] *= Math.max(0, scale);
    double b = t + h, e = l + w, k = 1 - K;
    Path2D p = new Path2D.Double();
    if (w <= 0 || h <= 0) return p;
    if (clockwise) {
      p.moveTo(l, b - c[7]);
      p.lineTo(l, t + c[1]);
      if (c[0] > 0) p.curveTo(l, t + c[1] * k, l + c[0] * k, t, l + c[0], t);
      p.lineTo(e - c[2], t);
      if (c[2] > 0) p.curveTo(e - c[2] * k, t, e, t + c[3] * k, e, t + c[3]);
      p.lineTo(e, b - c[5]);
      if (c[4] > 0) p.curveTo(e, b - c[5] * k, e - c[4] * k, b, e - c[4], b);
      p.lineTo(l + c[6], b);
      if (c[6] > 0) p.curveTo(l + c[6] * k, b, l, b - c[7] * k, l, b - c[7]);
    } else {
      p.moveTo(l + c[6], b);
      p.lineTo(e - c[4], b);
      if (c[4] > 0) p.curveTo(e - c[4] * k, b, e, b - c[5] * k, e, b - c[5]);
      p.lineTo(e, t + c[3]);
      if (c[2] > 0) p.curveTo(e, t + c[3] * k, e - c[2] * k, t, e - c[2], t);
      p.lineTo(l + c[0], t);
      if (c[0] > 0) p.curveTo(l + c[0] * k, t, l, t + c[1] * k, l, t + c[1]);
      p.lineTo(l, b - c[7]);
      if (c[6] > 0) p.curveTo(l, b - c[7] * k, l + c[6] * k, b, l + c[6], b);
    }
    p.closePath();
    return p;
  }

  private static Path2D oval(Rectangle2D r, boolean clockwise) {
    Path2D p = new Path2D.Double();
    double rx = r.getWidth() / 2, ry = r.getHeight() / 2, x = r.getCenterX(), y = r.getCenterY(), s = clockwise ? 1 : -1;
    p.moveTo(x + rx, y);
    p.curveTo(x + rx, y + s * ry * K, x + rx * K, y + s * ry, x, y + s * ry);
    p.curveTo(x - rx * K, y + s * ry, x - rx, y + s * ry * K, x - rx, y);
    p.curveTo(x - rx, y - s * ry * K, x - rx * K, y - s * ry, x, y - s * ry);
    p.curveTo(x + rx * K, y - s * ry, x + rx, y - s * ry * K, x + rx, y);
    p.closePath();
    return p;
  }

  static void combine(Area dest, Area other, String op) {
    switch (op) {
      case "DIFFERENCE" -> dest.subtract(other);
      case "INTERSECT" -> dest.intersect(other);
      case "UNION" -> dest.add(other);
      case "XOR" -> dest.exclusiveOr(other);
      case "REVERSE_DIFFERENCE" -> {
        other.subtract(dest);
        dest.reset();
        dest.add(other);
      }
      case "REPLACE" -> { dest.reset(); dest.add(other); }
      default -> throw new UnsupportedOperationException("region operation " + op);
    }
  }

  private static boolean clockwise(Object direction) { return !"CCW".equals(data(direction)); }

  private static Rectangle2D floats(Object[] a) {
    return new Rectangle2D.Double(f(a[0]), f(a[1]), (double) f(a[2]) - f(a[0]), (double) f(a[3]) - f(a[1]));
  }

  private static void rectangle(Path2D p, Rectangle2D r, boolean clockwise) {
    double l = r.getX(), t = r.getY(), e = l + r.getWidth(), b = t + r.getHeight();
    p.moveTo(l, t);
    if (clockwise) p.lineTo(e, t);
    else p.lineTo(l, b);
    p.lineTo(e, b);
    if (clockwise) p.lineTo(l, b);
    else p.lineTo(e, t);
    p.closePath();
  }

  static Object invoke(Vm vm, Obj self, String name, String method, Object[] a) {
    Trace path = (Trace) self.data;
    switch (name) {
      case "<init>" -> {
        if (a.length == 0 || a[0] == null) self.data = new Trace();
        else if (data(a[0]) instanceof Trace from) self.data = from.copy();
        else throw new UnsupportedOperationException(PATH + "." + method);
      }
      case "reset", "rewind" -> {
        path.reset();
        // reset keeps the fill type, rewind clears it.
        if (name.equals("rewind")) { path.setWindingRule(Path2D.WIND_NON_ZERO); path.inverse = false; }
      }
      case "set" -> self.data = ((Trace) data(a[0])).copy();
      case "isEmpty" -> { return path.getCurrentPoint() == null ? 1 : 0; }
      case "incReserve" -> {} // capacity hint
      case "setFillType" -> {
        String type = (String) data(a[0]);
        path.setWindingRule(type.endsWith("EVEN_ODD") ? Path2D.WIND_EVEN_ODD : Path2D.WIND_NON_ZERO);
        path.inverse = type.startsWith("INVERSE");
      }
      case "getFillType" -> {
        return vm.framework.graphics.constant("Landroid/graphics/Path$FillType;", (path.inverse ? "INVERSE_" : "")
            + (path.getWindingRule() == Path2D.WIND_EVEN_ODD ? "EVEN_ODD" : "WINDING"));
      }
      case "isInverseFillType" -> { return path.inverse ? 1 : 0; }
      case "toggleInverseFillType" -> path.inverse = !path.inverse;
      case "moveTo" -> path.moveTo(f(a[0]), f(a[1]));
      case "rMoveTo" -> { Point2D p = last(path); path.moveTo(p.getX() + f(a[0]), p.getY() + f(a[1])); }
      case "lineTo" -> { begin(path); path.lineTo(f(a[0]), f(a[1])); }
      case "rLineTo" -> { Point2D p = begin(path); path.lineTo(p.getX() + f(a[0]), p.getY() + f(a[1])); }
      case "quadTo" -> { begin(path); path.quadTo(f(a[0]), f(a[1]), f(a[2]), f(a[3])); }
      case "rQuadTo" -> {
        Point2D p = begin(path);
        path.quadTo(p.getX() + f(a[0]), p.getY() + f(a[1]), p.getX() + f(a[2]), p.getY() + f(a[3]));
      }
      case "conicTo", "rConicTo" -> {
        Point2D p = begin(path);
        double ox = name.equals("rConicTo") ? p.getX() : 0, oy = name.equals("rConicTo") ? p.getY() : 0;
        conic(path, p.getX(), p.getY(), ox + f(a[0]), oy + f(a[1]), ox + f(a[2]), oy + f(a[3]), f(a[4]), 0);
      }
      case "cubicTo" -> { begin(path); path.curveTo(f(a[0]), f(a[1]), f(a[2]), f(a[3]), f(a[4]), f(a[5])); }
      case "rCubicTo" -> {
        Point2D p = begin(path);
        path.curveTo(p.getX() + f(a[0]), p.getY() + f(a[1]), p.getX() + f(a[2]), p.getY() + f(a[3]), p.getX() + f(a[4]), p.getY() + f(a[5]));
      }
      case "close" -> { if (path.getCurrentPoint() != null) path.closePath(); }
      case "arcTo", "addArc" -> {
        boolean object = a[0] instanceof Obj;
        Rectangle2D r = object ? Geometry.bounds((Obj) a[0]) : floats(a);
        int i = object ? 1 : 4;
        float start = f(a[i]), sweep = f(a[i + 1]);
        if (name.equals("addArc") && Math.abs(sweep) >= 360) { path.append(oval(r, sweep > 0), false); break; }
        boolean move = name.equals("addArc") || a.length > i + 2 && (int) a[i + 2] != 0;
        if (Math.abs(sweep) >= 360) sweep = sweep % 360 == 0 ? Math.copySign(359.999f, sweep) : sweep % 360;
        path.append(new Arc2D.Double(r, -start, -sweep, Arc2D.OPEN), !move && path.getCurrentPoint() != null);
      }
      case "addRect" -> rectangle(path, a[0] instanceof Obj r ? Geometry.bounds(r) : floats(a), clockwise(a[a.length - 1]));
      case "addOval" -> path.append(oval(a[0] instanceof Obj r ? Geometry.bounds(r) : floats(a), clockwise(a[a.length - 1])), false);
      case "addCircle" -> {
        double r = f(a[2]);
        path.append(oval(new Rectangle2D.Double(f(a[0]) - r, f(a[1]) - r, 2 * r, 2 * r), clockwise(a[3])), false);
      }
      case "addRoundRect" -> {
        boolean object = a[0] instanceof Obj, clockwise = clockwise(a[a.length - 1]);
        Rectangle2D r = object ? Geometry.bounds((Obj) a[0]) : floats(a);
        int i = object ? 1 : 4;
        if (a[i] == null || a[i] instanceof float[]) path.append(rounded(r, (float[]) a[i], clockwise), false);
        else {
          float[] radii = new float[8];
          for (int k = 0; k < 8; k++) radii[k] = f(a[i + k % 2]);
          path.append(rounded(r, radii, clockwise), false);
        }
      }
      case "addPath" -> {
        Shape other = ((Trace) data(a[0])).copy();
        if (a.length == 2 && data(a[1]) instanceof Mat m) other = m.map(other);
        else if (a.length == 3) other = AffineTransform.getTranslateInstance(f(a[1]), f(a[2])).createTransformedShape(other);
        path.append(other, false);
      }
      case "transform", "offset" -> {
        Shape moved = name.equals("offset") ? AffineTransform.getTranslateInstance(f(a[0]), f(a[1])).createTransformedShape(path)
            : ((Mat) data(a[0])).map(path);
        Trace out = new Trace(moved);
        out.setWindingRule(path.getWindingRule());
        out.inverse = path.inverse;
        Object to = a.length > (name.equals("offset") ? 2 : 1) ? a[a.length - 1] : null;
        ((Obj) (to == null ? self : to)).data = out;
      }
      case "op" -> {
        Trace first = a.length == 3 ? (Trace) data(a[0]) : path, second = (Trace) data(a[a.length - 2]);
        String op = (String) data(a[a.length - 1]);
        Area area = new Area(first);
        // An inverse operand is everything outside its outline.
        if (second.inverse && op.equals("INTERSECT")) op = "DIFFERENCE";
        else if (second.inverse && op.equals("DIFFERENCE")) op = "INTERSECT";
        combine(area, new Area(second), op);
        self.data = new Trace(area);
        return 1;
      }
      case "computeBounds" -> {
        Rectangle2D b = path.getCurrentPoint() == null ? new Rectangle2D.Double() : exact(path);
        Geometry.set((Obj) a[0], b);
      }
      case "isRect" -> {
        Rectangle2D b = path.getBounds2D();
        boolean yes = path.getCurrentPoint() != null && new Area(path).equals(new Area(b)) && !b.isEmpty();
        if (yes && a[0] != null) Geometry.set((Obj) a[0], b);
        return yes ? 1 : 0;
      }
      case "isConvex" -> { return convex(path) ? 1 : 0; }
      case "setLastPoint" -> {
        Trace out = new Trace();
        out.setWindingRule(path.getWindingRule());
        List<double[]> parts = segments(path);
        if (parts.isEmpty()) path.moveTo(f(a[0]), f(a[1]));
        else {
          double[] end = parts.get(parts.size() - 1);
          if (end.length > 1) { end[end.length - 2] = f(a[0]); end[end.length - 1] = f(a[1]); }
          for (double[] p : parts) segment(out, p);
          self.data = out;
        }
      }
      case "approximate" -> { return approximate(path, f(a[0])); }
      case "getPathIterator" -> {
        Obj it = vm.allocate("Landroid/graphics/PathIterator;");
        it.data = new Steps(segments(path));
        return it;
      }
      case "getGenerationId" -> { return path.hashCode(); }
      case "interpolate" -> {
        List<double[]> x = segments(path), y = segments((Trace) data(a[0]));
        if (!compatible(x, y)) return 0;
        Trace out = new Trace();
        float t = f(a[1]);
        for (int i = 0; i < x.size(); i++) {
          double[] p = x.get(i).clone();
          for (int k = 1; k < p.length; k++) p[k] += t * (y.get(i)[k] - p[k]);
          segment(out, p);
        }
        ((Obj) a[2]).data = out;
        return 1;
      }
      case "isInterpolatable" -> { return compatible(segments(path), segments((Trace) data(a[0]))) ? 1 : 0; }
      case "toString", "hashCode", "equals", "getClass" -> { return Platform.MISSING; }
      default -> throw new UnsupportedOperationException(PATH + "." + method);
    }
    return null;
  }

  private static boolean compatible(List<double[]> x, List<double[]> y) {
    if (x.size() != y.size()) return false;
    for (int i = 0; i < x.size(); i++) if (x.get(i)[0] != y.get(i)[0]) return false;
    return true;
  }

  private static Point2D last(Path2D p) {
    Point2D at = p.getCurrentPoint();
    return at == null ? new Point2D.Double() : at;
  }

  private static Point2D begin(Path2D p) {
    if (p.getCurrentPoint() == null) p.moveTo(0, 0);
    return p.getCurrentPoint();
  }

  /** Curve bounds without the control points. Skia's computeBounds includes them, so keep that. */
  private static Rectangle2D exact(Path2D path) {
    double l = Double.MAX_VALUE, t = l, r = -l, b = -l;
    for (double[] p : segments(path)) for (int i = 1; i + 1 < p.length; i += 2) {
      l = Math.min(l, p[i]);
      r = Math.max(r, p[i]);
      t = Math.min(t, p[i + 1]);
      b = Math.max(b, p[i + 1]);
    }
    return new Rectangle2D.Double(l, t, r - l, b - t);
  }

  private static void conic(Path2D out, double x0, double y0, double x1, double y1, double x2, double y2, double w, int depth) {
    if (depth == 4 || w == 1) { out.quadTo(x1, y1, x2, y2); return; }
    double s = 1 / (1 + w), ax = (x0 + w * x1) * s, ay = (y0 + w * y1) * s, bx = (w * x1 + x2) * s, by = (w * y1 + y2) * s;
    double mx = (ax + bx) / 2, my = (ay + by) / 2, half = Math.sqrt((1 + w) / 2);
    conic(out, x0, y0, ax, ay, mx, my, half, depth + 1);
    conic(out, mx, my, bx, by, x2, y2, half, depth + 1);
  }

  /** Segments as {kind, coordinates...}. */
  private static List<double[]> segments(Shape s) {
    List<double[]> out = new ArrayList<>();
    double[] p = new double[6];
    for (PathIterator it = s.getPathIterator(null); !it.isDone(); it.next()) {
      int kind = it.currentSegment(p), n = kind == PathIterator.SEG_CLOSE ? 0 : kind == PathIterator.SEG_QUADTO ? 4
          : kind == PathIterator.SEG_CUBICTO ? 6 : 2;
      double[] seg = new double[n + 1];
      seg[0] = kind;
      System.arraycopy(p, 0, seg, 1, n);
      out.add(seg);
    }
    return out;
  }

  private static void segment(Path2D out, double[] p) {
    switch ((int) p[0]) {
      case PathIterator.SEG_MOVETO -> out.moveTo(p[1], p[2]);
      case PathIterator.SEG_LINETO -> out.lineTo(p[1], p[2]);
      case PathIterator.SEG_QUADTO -> out.quadTo(p[1], p[2], p[3], p[4]);
      case PathIterator.SEG_CUBICTO -> out.curveTo(p[1], p[2], p[3], p[4], p[5], p[6]);
      default -> out.closePath();
    }
  }

  private static boolean convex(Path2D path) {
    double sign = 0, px = 0, py = 0, dx = 0, dy = 0, firstX = 0, firstY = 0, turn = 0;
    int contours = 0;
    double[] p = new double[6];
    double startX = 0, startY = 0;
    for (PathIterator it = path.getPathIterator(null, .25); !it.isDone(); it.next()) {
      int kind = it.currentSegment(p);
      if (kind == PathIterator.SEG_MOVETO) {
        startX = px = p[0];
        startY = py = p[1];
        continue;
      }
      if (kind == PathIterator.SEG_CLOSE) { p[0] = startX; p[1] = startY; }
      double nx = p[0] - px, ny = p[1] - py;
      if (Math.abs(nx) + Math.abs(ny) < 1e-6) continue;
      if (dx == 0 && dy == 0) { contours++; firstX = nx; firstY = ny; }
      else {
        double cross = dx * ny - dy * nx;
        if (Math.abs(cross) > 1e-3) {
          if (sign != 0 && Math.signum(cross) != sign) return false;
          sign = Math.signum(cross);
        }
        turn += Math.atan2(cross, dx * nx + dy * ny);
      }
      dx = nx;
      dy = ny;
      px = p[0];
      py = p[1];
    }
    turn += Math.atan2(dx * firstY - dy * firstX, dx * firstX + dy * firstY);
    return contours <= 1 && Math.abs(turn) < 2 * Math.PI + .1;
  }

  private static float[] approximate(Path2D path, float error) {
    if (error < 0) throw new Vm.Thrown(new IllegalArgumentException("AcceptableError must be greater than or equal to 0"));
    List<double[]> points = new ArrayList<>();
    double[] p = new double[6];
    double length = 0, x = 0, y = 0;
    for (PathIterator it = path.getPathIterator(null, Math.max(1e-4, error)); !it.isDone(); it.next()) {
      int kind = it.currentSegment(p);
      if (kind == PathIterator.SEG_CLOSE) continue;
      if (kind != PathIterator.SEG_MOVETO) length += Math.hypot(p[0] - x, p[1] - y);
      points.add(new double[]{length, x = p[0], y = p[1]});
    }
    if (points.isEmpty()) return new float[]{0, 0, 0, 1, 0, 0};
    if (points.size() == 1) points.add(points.get(0).clone());
    float[] out = new float[points.size() * 3];
    for (int i = 0; i < points.size(); i++) {
      double[] q = points.get(i);
      out[3 * i] = length == 0 ? i == 0 ? 0 : 1 : (float) (q[0] / length);
      out[3 * i + 1] = (float) q[1];
      out[3 * i + 2] = (float) q[2];
    }
    return out;
  }

  /** android.graphics.PathIterator verbs: move 0, line 1, quad 2, conic 3, cubic 4, close 5, done 6. */
  private static final class Steps {
    final List<double[]> parts;
    int at;
    double x, y, startX, startY;
    Steps(List<double[]> parts) { this.parts = parts; }

    int peek() {
      if (at >= parts.size()) return 6;
      return switch ((int) parts.get(at)[0]) {
        case PathIterator.SEG_MOVETO -> 0;
        case PathIterator.SEG_LINETO -> 1;
        case PathIterator.SEG_QUADTO -> 2;
        case PathIterator.SEG_CUBICTO -> 4;
        default -> 5;
      };
    }

    int next(float[] out, int offset) {
      int verb = peek();
      if (verb == 6) return 6;
      double[] p = parts.get(at++);
      int i = offset;
      if (verb != 0 && verb != 5) { out[i++] = (float) x; out[i++] = (float) y; }
      for (int k = 1; k < p.length; k++) out[i++] = (float) p[k];
      if (p.length > 1) { x = p[p.length - 2]; y = p[p.length - 1]; }
      if (verb == 0) { startX = x; startY = y; }
      if (verb == 5) { x = startX; y = startY; }
      return verb;
    }
  }

  static Object iterator(Vm vm, Obj self, String name, String method, Object[] a) {
    Steps s = (Steps) self.data;
    switch (name) {
      case "hasNext" -> { return s.peek() == 6 ? 0 : 1; }
      case "peek" -> { return s.peek(); }
      case "next" -> {
        if (a.length == 2) return s.next((float[]) a[0], (int) a[1]);
        float[] points = new float[8];
        Obj segment = vm.allocate("Landroid/graphics/PathIterator$Segment;");
        int verb = s.next(points, 0);
        if (verb == 6) throw new Vm.Thrown(new java.util.NoSuchElementException());
        segment.data = new Object[]{verb, java.util.Arrays.copyOf(points, new int[]{2, 4, 6, 6, 8, 0}[verb])};
        return segment;
      }
      default -> throw new UnsupportedOperationException("Landroid/graphics/PathIterator;." + method);
    }
  }

  // ---- measuring ----

  /** One contour cut into short lines that remember which curve and parameter they came from. */
  static final class Contour {
    final List<double[]> curves = new ArrayList<>(); // {kind, x0, y0, ...}
    final List<double[]> lines = new ArrayList<>();  // {distance at end, x, y, curve index, t}
    boolean closed;
    double length;

    private static double[] point(double[] c, double t) {
      double u = 1 - t;
      return switch ((int) c[0]) {
        case PathIterator.SEG_QUADTO -> new double[]{u * u * c[1] + 2 * u * t * c[3] + t * t * c[5], u * u * c[2] + 2 * u * t * c[4] + t * t * c[6]};
        case PathIterator.SEG_CUBICTO -> new double[]{u * u * u * c[1] + 3 * u * u * t * c[3] + 3 * u * t * t * c[5] + t * t * t * c[7],
            u * u * u * c[2] + 3 * u * u * t * c[4] + 3 * u * t * t * c[6] + t * t * t * c[8]};
        default -> new double[]{u * c[1] + t * c[3], u * c[2] + t * c[4]};
      };
    }

    private void add(double... curve) {
      int index = curves.size(), steps = 1;
      double span = 0;
      for (int i = 3; i + 1 < curve.length; i += 2) span += Math.hypot(curve[i] - curve[i - 2], curve[i + 1] - curve[i - 1]);
      if (span == 0) return;
      if (curve[0] != PathIterator.SEG_LINETO) steps = (int) Math.min(256, Math.max(16, span / 2));
      curves.add(curve);
      double x = curve[1], y = curve[2];
      for (int i = 1; i <= steps; i++) {
        double t = i / (double) steps;
        double[] p = point(curve, t);
        length += Math.hypot(p[0] - x, p[1] - y);
        lines.add(new double[]{length, x = p[0], y = p[1], index, t});
      }
    }

    static List<Contour> of(Shape shape, boolean close) {
      List<Contour> out = new ArrayList<>();
      Contour now = null;
      double x = 0, y = 0, sx = 0, sy = 0;
      List<double[]> parts = segments(shape);
      for (int i = 0; i <= parts.size(); i++) {
        double[] p = i == parts.size() ? new double[]{PathIterator.SEG_MOVETO, 0, 0} : parts.get(i);
        int kind = (int) p[0];
        if (kind == PathIterator.SEG_MOVETO) {
          if (now != null && now.length > 0 || now != null && close && now.length > 0) {
            if (close && !now.closed) { now.add(PathIterator.SEG_LINETO, x, y, sx, sy); now.closed = true; }
            out.add(now);
          }
          now = new Contour();
          sx = x = p[1];
          sy = y = p[2];
          continue;
        }
        if (now == null) now = new Contour();
        if (kind == PathIterator.SEG_CLOSE) {
          now.add(PathIterator.SEG_LINETO, x, y, sx, sy);
          now.closed = true;
          x = sx;
          y = sy;
          continue;
        }
        double[] curve = new double[p.length + 2];
        curve[0] = kind;
        curve[1] = x;
        curve[2] = y;
        System.arraycopy(p, 1, curve, 3, p.length - 1);
        now.add(curve);
        x = p[p.length - 2];
        y = p[p.length - 1];
      }
      return out;
    }

    /** {curve index, t} at a distance. */
    private double[] locate(double distance) {
      double from = 0, t0 = 0;
      int curve = 0;
      for (double[] l : lines) {
        if (l[3] != curve) { t0 = 0; curve = (int) l[3]; }
        if (distance <= l[0]) return new double[]{curve, l[0] == from ? l[4] : t0 + (l[4] - t0) * (distance - from) / (l[0] - from)};
        from = l[0];
        t0 = l[4];
      }
      return new double[]{curves.size() - 1, 1};
    }

    /** {x, y, unit tangent x, y} at a distance. */
    double[] at(double distance) {
      double[] where = locate(distance);
      double[] c = curves.get((int) where[0]), p = point(c, where[1]);
      double a = Math.max(0, where[1] - 1e-3), b = Math.min(1, where[1] + 1e-3);
      double[] q = point(c, a), r = point(c, b);
      double dx = r[0] - q[0], dy = r[1] - q[1], n = Math.hypot(dx, dy);
      return new double[]{p[0], p[1], n == 0 ? 1 : dx / n, n == 0 ? 0 : dy / n};
    }

    private static double[] cut(double[] c, double t0, double t1) {
      double[] a = point(c, t0), b = point(c, t1);
      if (c[0] == PathIterator.SEG_LINETO) return new double[]{c[0], a[0], a[1], b[0], b[1]};
      double dt = t1 - t0;
      double[] d0 = slope(c, t0), d1 = slope(c, t1);
      if (c[0] == PathIterator.SEG_QUADTO) return new double[]{c[0], a[0], a[1], a[0] + d0[0] * dt / 2, a[1] + d0[1] * dt / 2, b[0], b[1]};
      return new double[]{c[0], a[0], a[1], a[0] + d0[0] * dt / 3, a[1] + d0[1] * dt / 3, b[0] - d1[0] * dt / 3, b[1] - d1[1] * dt / 3, b[0], b[1]};
    }

    private static double[] slope(double[] c, double t) {
      double u = 1 - t;
      if (c[0] == PathIterator.SEG_QUADTO) return new double[]{2 * u * (c[3] - c[1]) + 2 * t * (c[5] - c[3]), 2 * u * (c[4] - c[2]) + 2 * t * (c[6] - c[4])};
      return new double[]{3 * u * u * (c[3] - c[1]) + 6 * u * t * (c[5] - c[3]) + 3 * t * t * (c[7] - c[5]),
          3 * u * u * (c[4] - c[2]) + 6 * u * t * (c[6] - c[4]) + 3 * t * t * (c[8] - c[6])};
    }

    boolean segment(double start, double stop, Path2D out, boolean move) {
      start = Math.max(0, start);
      stop = Math.min(length, stop);
      if (!(start <= stop) || curves.isEmpty()) return false;
      double[] from = locate(start), to = locate(stop);
      for (int i = (int) from[0]; i <= (int) to[0]; i++) {
        double t0 = i == (int) from[0] ? from[1] : 0, t1 = i == (int) to[0] ? to[1] : 1;
        if (t1 <= t0 && !(i == (int) from[0] && from[0] == to[0])) continue;
        double[] c = cut(curves.get(i), t0, t1);
        if (move || out.getCurrentPoint() == null) out.moveTo(c[1], c[2]);
        else if (i == (int) from[0]) out.lineTo(c[1], c[2]);
        move = false;
        double[] seg = new double[c.length - 2];
        seg[0] = c[0];
        System.arraycopy(c, 3, seg, 1, seg.length - 1);
        Paths.segment(out, seg);
      }
      return true;
    }
  }

  private static final class Measure {
    List<Contour> contours = List.of();
    int index;
    Contour now() { return index < contours.size() ? contours.get(index) : null; }
  }

  static Object measure(Obj self, String name, String method, Object[] a) {
    if (name.equals("<init>")) self.data = new Measure();
    Measure m = (Measure) self.data;
    Contour now = m.now();
    switch (name) {
      case "<init>", "setPath" -> {
        m.contours = a.length == 0 || a[0] == null ? List.of() : Contour.of((Shape) data(a[0]), (int) a[1] != 0);
        m.index = 0;
      }
      case "getLength" -> { return bits(now == null ? 0 : now.length); }
      case "isClosed" -> { return now != null && now.closed ? 1 : 0; }
      case "nextContour" -> {
        if (m.index < m.contours.size()) m.index++;
        return m.index < m.contours.size() ? 1 : 0;
      }
      case "getPosTan" -> {
        if (now == null) return 0;
        double[] p = now.at(Math.min(now.length, Math.max(0, f(a[0]))));
        if (a[1] != null) { ((float[]) a[1])[0] = (float) p[0]; ((float[]) a[1])[1] = (float) p[1]; }
        if (a[2] != null) { ((float[]) a[2])[0] = (float) p[2]; ((float[]) a[2])[1] = (float) p[3]; }
        return 1;
      }
      case "getMatrix" -> {
        if (now == null) return 0;
        double[] p = now.at(Math.min(now.length, Math.max(0, f(a[0]))));
        int flags = (int) a[2];
        AffineTransform t = new AffineTransform();
        if ((flags & 1) != 0) t.translate(p[0], p[1]);
        if ((flags & 2) != 0) t.concatenate(new AffineTransform(p[2], p[3], -p[3], p[2], 0, 0));
        ((Mat) data(a[1])).setTransform(t);
        return 1;
      }
      case "getSegment" -> {
        return now != null && now.segment(f(a[0]), f(a[1]), (Path2D) data(a[2]), (int) a[3] != 0) ? 1 : 0;
      }
      default -> throw new UnsupportedOperationException("Landroid/graphics/PathMeasure;." + method);
    }
    return null;
  }

  // ---- effects ----

  private record Dash(float[] intervals, float phase) {}
  private record Corner(float radius) {}
  private record Discrete(float length, float deviation) {}
  private record Stamp(Shape shape, float advance, float phase, String style) {}
  private record Pair(Obj outer, Obj inner, boolean sum) {}

  static Object effect(Vm vm, String owner, Obj self, String method, Object[] a) {
    if (!method.startsWith("<init>(")) throw new UnsupportedOperationException(owner + "." + method);
    switch (owner) {
      case "Landroid/graphics/PathEffect;" -> {}
      case "Landroid/graphics/DashPathEffect;" -> {
        float[] intervals = ((float[]) a[0]).clone();
        if (intervals.length < 2) throw new Vm.Thrown(new ArrayIndexOutOfBoundsException());
        self.data = new Dash(intervals, f(a[1]));
      }
      case "Landroid/graphics/CornerPathEffect;" -> self.data = new Corner(f(a[0]));
      case "Landroid/graphics/DiscretePathEffect;" -> self.data = new Discrete(f(a[0]), f(a[1]));
      case "Landroid/graphics/PathDashPathEffect;" ->
          self.data = new Stamp(((Trace) data(a[0])).copy(), f(a[1]), f(a[2]), (String) data(a[3]));
      case "Landroid/graphics/ComposePathEffect;", "Landroid/graphics/SumPathEffect;" ->
          self.data = new Pair((Obj) a[0], (Obj) a[1], owner.contains("Sum"));
      default -> throw new UnsupportedOperationException(owner + "." + method);
    }
    return null;
  }

  static boolean dashed(GuestCanvas.Ink ink) { return ink.pathEffect.data instanceof Dash; }

  static Shape dash(Shape shape, GuestCanvas.Ink ink, float width) {
    Dash d = (Dash) ink.pathEffect.data;
    return ink.stroke(Math.max(width, 1e-3f)).createStrokedShape(dashes(shape, d));
  }

  private static Path2D dashes(Shape shape, Dash d) {
    Path2D out = new Path2D.Double();
    double total = 0;
    for (float v : d.intervals) total += Math.max(0, v);
    if (total <= 0) { out.append(shape, false); return out; }
    for (Contour c : Contour.of(shape, false)) {
      double at = d.phase % total;
      if (at < 0) at += total;
      int i = 0;
      while (at >= d.intervals[i] && at > 0) { at -= d.intervals[i]; i = (i + 1) % d.intervals.length; }
      double pos = 0, left = d.intervals[i] - at;
      for (int guard = 0; pos < c.length && guard < 100_000; guard++) {
        double end = Math.min(c.length, pos + left);
        if ((i & 1) == 0) c.segment(pos, end, out, true);
        pos += left;
        i = (i + 1) % d.intervals.length;
        left = d.intervals[i];
      }
    }
    return out;
  }

  /** Geometry changes that come before stroking. Dashes apply to the stroke itself. */
  static Shape effect(Shape shape, GuestCanvas.Ink ink) {
    Object e = ink.pathEffect.data;
    if (e instanceof Dash) return shape; // no effect on a fill, see outline
    if (e == null) throw new UnsupportedOperationException("path effect " + ink.pathEffect.type);
    if (e instanceof Stamp && ink.style == 0) return shape;
    Shape out = apply(shape, ink.pathEffect);
    // Stamped shapes are filled whatever the paint style says.
    if (e instanceof Stamp) {
      ink.style = 0;
      ink.pathEffect = null;
    }
    return out;
  }

  private static Shape apply(Shape shape, Obj effect) {
    Object e = effect.data;
    if (e instanceof Dash d) return dashes(shape, d);
    if (e instanceof Corner c) return corners(shape, c.radius);
    if (e instanceof Pair p) {
      if (!p.sum) return apply(p.inner == null ? shape : apply(shape, p.inner), p.outer);
      Path2D both = new Path2D.Double(apply(shape, p.outer));
      both.append(apply(shape, p.inner), false);
      return both;
    }
    if (e instanceof Discrete d) {
      var random = new java.util.Random(31);
      Path2D out = new Path2D.Double();
      for (Contour c : Contour.of(shape, false)) {
        int n = (int) Math.max(1, Math.round(c.length / Math.max(.1, d.length)));
        for (int i = 0; i <= n; i++) {
          double[] p = c.at(c.length * i / n);
          double off = (random.nextDouble() * 2 - 1) * d.deviation;
          double x = p[0] - p[3] * off, y = p[1] + p[2] * off;
          if (i == 0) out.moveTo(x, y);
          else if (i == n && c.closed) out.closePath();
          else out.lineTo(x, y);
        }
      }
      return out;
    }
    if (e instanceof Stamp s) {
      if (s.advance <= 0) return shape;
      Path2D out = new Path2D.Double(Path2D.WIND_NON_ZERO);
      for (Contour c : Contour.of(shape, false)) {
        double start = -s.phase % s.advance;
        for (double d = start < 0 ? start + s.advance : start; d <= c.length; d += s.advance) {
          double[] p = c.at(d);
          AffineTransform t = AffineTransform.getTranslateInstance(p[0], p[1]);
          if (!s.style.equals("TRANSLATE")) t.concatenate(new AffineTransform(p[2], p[3], -p[3], p[2], 0, 0));
          out.append(t.createTransformedShape(s.shape), false);
        }
      }
      return out;
    }
    throw new UnsupportedOperationException("path effect " + effect.type);
  }

  private static Shape corners(Shape shape, float radius) {
    if (radius <= 0) return shape;
    Path2D out = new Path2D.Double();
    List<double[]> parts = segments(shape);
    for (int from = 0; from < parts.size();) {
      int to = from + 1;
      while (to < parts.size() && parts.get(to)[0] != PathIterator.SEG_MOVETO) to++;
      List<double[]> points = new ArrayList<>();
      boolean lines = true, closed = false;
      for (double[] p : parts.subList(from, to)) {
        if (p[0] == PathIterator.SEG_CLOSE) closed = true;
        else if (p[0] == PathIterator.SEG_QUADTO || p[0] == PathIterator.SEG_CUBICTO) lines = false;
        else if (points.isEmpty() || points.get(points.size() - 1)[1] != p[1] || points.get(points.size() - 1)[2] != p[2]) points.add(p);
      }
      int n = points.size();
      if (closed && n > 1 && points.get(0)[1] == points.get(n - 1)[1] && points.get(0)[2] == points.get(n - 1)[2]) points.remove(--n);
      if (!lines || n < 3) for (double[] p : parts.subList(from, to)) segment(out, p);
      else for (int i = 0; i < n + (closed ? 1 : 0); i++) {
        double[] p = points.get(i % n), q = points.get((i + 1) % n), o = points.get((i + n - 1) % n);
        if (!closed && (i == 0 || i == n - 1)) {
          if (i == 0) out.moveTo(p[1], p[2]);
          else out.lineTo(p[1], p[2]);
          continue;
        }
        double a = Math.hypot(p[1] - o[1], p[2] - o[2]), b = Math.hypot(q[1] - p[1], q[2] - p[2]);
        double ka = Math.min(.5, radius / a), kb = Math.min(.5, radius / b);
        double x = p[1] + (o[1] - p[1]) * ka, y = p[2] + (o[2] - p[2]) * ka, ex = p[1] + (q[1] - p[1]) * kb, ey = p[2] + (q[2] - p[2]) * kb;
        if (i == 0) { out.moveTo(ex, ey); continue; }
        out.lineTo(x, y);
        out.quadTo(p[1], p[2], ex, ey);
        if (i == n) out.closePath();
      }
      from = to;
    }
    return out;
  }

  // ---- regions ----

  static Object region(Vm vm, Obj self, String name, String method, Object[] a) {
    String type = "Landroid/graphics/Region;";
    if (name.equals("<init>")) self.data = new Area();
    Area area = (Area) self.data;
    boolean ints = method.startsWith("(IIII", name.length());
    Area other = null;
    if (ints) other = new Area(new Rectangle((int) a[0], (int) a[1], (int) a[2] - (int) a[0], (int) a[3] - (int) a[1]));
    else if (a.length > 0 && a[0] instanceof Obj o && Geometry.rect(o.type)) other = new Area(Geometry.bounds(o));
    else if (a.length > 0 && a[0] instanceof Obj o && o.data instanceof Area x) other = new Area(x);
    switch (name) {
      case "<init>" -> { if (other != null) area.add(other); }
      case "setEmpty" -> area.reset();
      case "isEmpty" -> { return area.isEmpty() ? 1 : 0; }
      case "isRect" -> { return !area.isEmpty() && area.isRectangular() ? 1 : 0; }
      case "isComplex" -> { return !area.isEmpty() && !area.isRectangular() ? 1 : 0; }
      case "contains" -> { return area.contains((int) a[0] + .5, (int) a[1] + .5) ? 1 : 0; }
      case "quickContains" -> { return area.isRectangular() && area.getBounds().contains(other.getBounds()) ? 1 : 0; }
      case "quickReject" -> { return area.isEmpty() || !area.getBounds().intersects(other.getBounds()) ? 1 : 0; }
      case "set" -> {
        area.reset();
        area.add(other);
        return method.endsWith("Z") ? area.isEmpty() ? 0 : 1 : null;
      }
      case "setPath" -> {
        Area result = pixels(new Area((Shape) data(a[0])));
        result.intersect((Area) data(a[1]));
        self.data = result;
        return result.isEmpty() ? 0 : 1;
      }
      case "union" -> { area.add(other); return area.isEmpty() ? 0 : 1; }
      case "op" -> {
        if (a.length == 3 && !ints && data(a[1]) instanceof Area second) {
          Area result = new Area(other);
          combine(result, new Area(second), (String) data(a[2]));
          self.data = result;
          return result.isEmpty() ? 0 : 1;
        }
        combine(area, other, (String) data(a[a.length - 1]));
        return area.isEmpty() ? 0 : 1;
      }
      case "translate" -> {
        Area moved = area.createTransformedArea(AffineTransform.getTranslateInstance((int) a[0], (int) a[1]));
        ((Obj) (a.length == 3 && a[2] != null ? a[2] : self)).data = moved;
      }
      case "getBounds" -> {
        Rectangle r = area.getBounds();
        Obj out = a.length == 0 ? vm.allocate(Geometry.RECT) : (Obj) a[0];
        Geometry.set(out, r.x, r.y, r.x + r.width, r.y + r.height);
        return a.length == 0 ? out : area.isEmpty() ? 0 : 1;
      }
      case "getBoundaryPath" -> {
        Obj out = a.length == 0 ? vm.allocate(PATH) : (Obj) a[0];
        out.data = new Trace(area);
        return a.length == 0 ? out : area.isEmpty() ? 0 : 1;
      }
      case "equals" -> { return a[0] instanceof Obj o && o.data instanceof Area x && area.equals(x) ? 1 : 0; }
      case "hashCode" -> { return area.getBounds().hashCode(); }
      case "toString" -> { return "Region(" + area.getBounds() + ")"; }
      default -> throw new UnsupportedOperationException(type + "." + method);
    }
    return null;
  }

  /** The whole pixels whose centers lie in an area, one rectangle per run. */
  private static List<Rectangle> rows(Area area) {
    List<Rectangle> out = new ArrayList<>();
    if (area.isEmpty()) return out;
    if (area.isRectangular()) { out.add(area.getBounds()); return out; }
    Rectangle b = area.getBounds();
    if ((long) b.width * b.height > 16_777_216) throw new UnsupportedOperationException("region larger than a screen");
    var image = new java.awt.image.BufferedImage(b.width, b.height, java.awt.image.BufferedImage.TYPE_INT_ARGB_PRE);
    var g = image.createGraphics();
    g.translate(-b.x, -b.y);
    g.fill(area);
    g.dispose();
    int[] p = Bitmaps.pixels(image);
    List<Rectangle> open = new ArrayList<>();
    for (int y = 0; y < b.height; y++) {
      List<Rectangle> row = new ArrayList<>();
      for (int x = 0; x < b.width; x++) {
        if (p[y * b.width + x] == 0) continue;
        int start = x;
        while (x < b.width && p[y * b.width + x] != 0) x++;
        row.add(new Rectangle(b.x + start, b.y + y, x - start, 1));
      }
      boolean same = row.size() == open.size();
      for (int i = 0; same && i < row.size(); i++) same = row.get(i).x == open.get(i).x && row.get(i).width == open.get(i).width;
      if (same) for (Rectangle r : open) r.height++;
      else { out.addAll(row); open = row; }
    }
    return out;
  }

  private static Area pixels(Area area) {
    if (area.isRectangular()) return new Area(area.getBounds());
    Path2D all = new Path2D.Double();
    for (Rectangle r : rows(area)) all.append(r, false);
    return new Area(all);
  }

  static Object regions(Obj self, String name, String method, Object[] a) {
    if (name.equals("<init>")) { self.data = rows((Area) data(a[0])).iterator(); return null; }
    if (name.equals("next")) {
      var it = (java.util.Iterator<?>) self.data;
      if (!it.hasNext()) return 0;
      Geometry.set((Obj) a[0], (Rectangle) it.next());
      return 1;
    }
    throw new UnsupportedOperationException("Landroid/graphics/RegionIterator;." + method);
  }

  // ---- outlines ----

  /** Outline.data is the Shape, or null when empty. A single corner radius is kept for getRadius. */
  static Object outline(Obj self, String name, String method, Object[] a) {
    if (self.fields == null) self.fields = new java.util.HashMap<>();
    boolean ints = method.startsWith("(IIII", name.length());
    Rectangle2D r = null;
    if (ints) r = new Rectangle((int) a[0], (int) a[1], (int) a[2] - (int) a[0], (int) a[3] - (int) a[1]);
    else if (a.length > 0 && a[0] instanceof Obj o && Geometry.rect(o.type)) r = Geometry.bounds(o);
    switch (name) {
      case "<init>", "set" -> {
        self.data = a.length == 0 ? null : data(a[0]);
        if (a.length == 1 && ((Obj) a[0]).fields != null) self.fields.putAll(((Obj) a[0]).fields);
      }
      case "setEmpty" -> { self.data = null; self.fields.clear(); }
      case "isEmpty" -> { return self.data == null ? 1 : 0; }
      case "canClip" -> { return 1; } // since API 33 a path clips too
      case "setAlpha" -> self.fields.put("alpha", a[0]);
      case "getAlpha" -> { return self.fields.getOrDefault("alpha", bits(self.data == null ? 0 : 1)); }
      case "setRect" -> { self.data = r.isEmpty() ? null : r; self.fields.put("radius", 0); }
      case "setRoundRect" -> {
        float radius = f(a[a.length - 1]);
        self.fields.put("radius", bits(radius));
        self.data = r.isEmpty() ? null : radius <= 0 ? r
            : new java.awt.geom.RoundRectangle2D.Double(r.getX(), r.getY(), r.getWidth(), r.getHeight(), 2 * radius, 2 * radius);
      }
      case "setOval" -> {
        // A circle can still clip, as a round rectangle. Other ovals become paths.
        if (r.isEmpty()) self.data = null;
        else if (r.getWidth() == r.getHeight()) {
          self.fields.put("radius", bits(r.getWidth() / 2));
          self.data = new java.awt.geom.RoundRectangle2D.Double(r.getX(), r.getY(), r.getWidth(), r.getHeight(), r.getWidth(), r.getHeight());
        } else self.data = new Trace(oval(r, true));
      }
      case "setPath", "setConvexPath" -> {
        Trace p = (Trace) data(a[0]);
        self.data = p.getCurrentPoint() == null ? null : p.copy();
      }
      case "offset" -> {
        if (self.data instanceof Shape s) {
          var move = AffineTransform.getTranslateInstance((int) a[0], (int) a[1]);
          if (s instanceof java.awt.geom.RoundRectangle2D q)
            self.data = new java.awt.geom.RoundRectangle2D.Double(q.getX() + (int) a[0], q.getY() + (int) a[1], q.getWidth(), q.getHeight(),
                q.getArcWidth(), q.getArcHeight());
          else if (s instanceof Rectangle2D q) self.data = new Rectangle2D.Double(q.getX() + (int) a[0], q.getY() + (int) a[1], q.getWidth(), q.getHeight());
          else self.data = new Trace(move.createTransformedShape(s));
        }
      }
      case "getRadius" -> { return self.data instanceof Trace || self.data == null ? bits(-1) : self.fields.getOrDefault("radius", 0); }
      case "getRect" -> {
        if (!(self.data instanceof java.awt.geom.RectangularShape s)) return 0;
        Geometry.set((Obj) a[0], s.getBounds2D());
        return 1;
      }
      default -> throw new UnsupportedOperationException(OUTLINE + "." + method);
    }
    return null;
  }
}
